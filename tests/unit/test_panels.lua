-- The panels (koassistant/ui/panels.lua) and their tiles
-- (koassistant/ui/panel_tiles.lua): which tiles each panel holds and in which
-- order, what is left out with no book open, the words on a tile, what a tap
-- and a long press do, and who is told when the panel is closed.
--
-- The panel's window is stood in (its rows are read, its buttons run); the
-- plugin's own methods are recorded by name; the action service is the real one.
--
-- Run: lua tests/unit/test_panels.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

-- What the panels' modules load of KOReader's, stood in for this file alone and
-- given back at its end, with the plugin's modules that were loaded meanwhile
local kept_modules, loaded_before = {}, {}
for name in pairs(package.loaded) do loaded_before[name] = true end
local function standIn(name, module)
    kept_modules[name] = package.loaded[name] or false
    package.loaded[name] = module
end
standIn("docsettings", {
    getSidecarDir = function() return "/nowhere" end,
    isHashLocationEnabled = function() return false end,
})
standIn("koassistant.ui.prompts_manager", { new = function(cls) return cls end })

local UIManager = require("ui/uimanager")
local ActionService = require("koassistant.prompts.action_service")
local Constants = require("koassistant.core.constants")
local PanelTiles = require("koassistant.ui.panel_tiles")
local Panels = require("koassistant.ui.panels")

local function read(rel)
    local h = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = h:read("*a")
    h:close()
    return s
end

-- ── Stand-ins ───────────────────────────────────────────────────────────────

local shown = {}
local ActionCache = require("koassistant.artifacts.action_cache")
local real = { show = UIManager.show, close = UIManager.close, new = Panels.Window.new,
    results = ActionCache.getAvailableArtifactsWithPinned }
-- the open book has no saved results unless a test says so
ActionCache.getAvailableArtifactsWithPinned = function() return {} end
UIManager.show = function(_self, w) shown[#shown + 1] = w end
UIManager.close = function(_self, w)
    for i = #shown, 1, -1 do
        if shown[i] == w then table.remove(shown, i) end
    end
end
-- the window as its caller fills it, without the widgets it would lay out
Panels.Window.new = function(cls, o) return setmetatable(o, { __index = cls }) end
local function top() return shown[#shown] end

-- A plugin whose methods are recorded: `calls` holds what was asked, in order.
-- `answers` = what a method gives back
local function plugin(o)
    o = o or {}
    shown = {}
    local store = { features = o.features or {} }
    for k, v in pairs(o.settings or {}) do store[k] = v end
    local p = { calls = {}, args = {} }
    p.settings = {
        data = store,
        readSetting = function(_self, key) return store[key] end,
        saveSetting = function(_self, key, value) store[key] = value end,
        delSetting = function(_self, key) store[key] = nil end,
        flush = function() end,
    }
    p.action_service = ActionService:new(p.settings)
    p.action_service:init()
    if o.book then p.ui = { document = { file = o.book } } else p.ui = {} end
    local answers = {
        getCurrentProvider = "anthropic", getCurrentModel = "claude-sonnet-5-6",
        getProviderDisplayName = "Anthropic", getEffectivePrimaryLanguage = "English",
        _longPressBlocks = false, _inBookGroup = false,
    }
    for k, v in pairs(o.answers or {}) do answers[k] = v end
    return setmetatable(p, { __index = function(_t, name)
        if type(name) ~= "string" or name:sub(1, 2) == "__" then return nil end
        return function(_self, ...)
            p.calls[#p.calls + 1] = name
            p.args[name] = { ... }
            if name == "getLanguageDisplay" then return (...) end
            if name == "_openBookDS" then return o.ds end
            return answers[name]
        end
    end }), store
end

local function called(p, name)
    local n = 0
    for _idx, c in ipairs(p.calls) do
        if c == name then n = n + 1 end
    end
    return n
end

local function buttons(w)
    local out = {}
    for _idx, row in ipairs((w or top()).buttons) do
        for _j, b in ipairs(row) do out[#out + 1] = b end
    end
    return out
end
local function words(w)
    local out = {}
    for _idx, b in ipairs(buttons(w)) do out[#out + 1] = b.text end
    return table.concat(out, " | ")
end
local function button(pattern, w)
    for _idx, b in ipairs(buttons(w)) do
        if b.text:find(pattern) then return b end
    end
    error("no tile " .. pattern .. " among: " .. words(w), 2)
end

local BOOK = "/books/a novel.epub"
local QS = "quick_settings"
local QA = "quick_actions"

-- ── What a panel holds ──────────────────────────────────────────────────────

TestRunner:test("Quick Settings as shipped: its tiles and their order", function()
    TestRunner:assertEqual(table.concat(Panels.tiles(plugin(), QS), " "),
        "provider model behavior domain extended_thinking web_search book_tools quick_answer spoiler minimal_popup "
        .. "h_bypass d_bypass language translation_language dictionary_language text_extraction chat_history "
        .. "browse_notebooks browse_artifacts background_tasks book_groups library_actions general_chat "
        .. "continue_last_chat manage_actions quick_actions more_settings")
end)

TestRunner:test("Quick Actions as shipped: the actions, then the other tiles", function()
    TestRunner:assertEqual(table.concat(Panels.tiles(plugin(), QA), " "),
        "action:xray action:recap action:book_info action:summarize_full_document action:main_points action:analyze_highlights "
        .. "action:extract_insights action:key_arguments action:discussion_questions action:quiz "
        .. "action:suggest_from_library translate_page select_from_page new_book_chat continue_last_chat general_chat "
        .. "book_chats notebook view_caches background_tasks book_group book_overview book_settings ai_quick_settings")
end)

TestRunner:test("arranged by the reader: their order, without what they took off", function()
    local p = plugin{
        features = { qs_show_provider = false, qs_show_chat_history = false, qa_show_notebook = false, _qs_layout_v2 = true },
        settings = {
            qs_items_order = { "web_search", "model", "provider" },
            qa_utilities_order = { "book_settings", "chat_history" },
            quick_actions_list = { "recap", "xray" },
            _dismissed_quick_actions = { "book_info", "summarize_full_document", "main_points", "analyze_highlights", "extract_insights",
                "key_arguments", "discussion_questions", "quiz", "suggest_from_library" },
        },
    }
    local qs = table.concat(Panels.tiles(p, QS), " ")
    TestRunner:assertTrue(qs:find("^web_search model behavior domain ") ~= nil, qs)
    TestRunner:assertTrue(qs:find("provider", 1, true) == nil and qs:find("chat_history", 1, true) == nil, qs)
    local qa = table.concat(Panels.tiles(p, QA), " ")
    TestRunner:assertTrue(qa:find("^action:recap action:xray book_settings book_chats translate_page ") ~= nil, qa)
    TestRunner:assertTrue(qa:find("notebook", 1, true) == nil, qa)
end)

TestRunner:test("every id either panel can hold has its tile, and every tile its name and its tap", function()
    local p = plugin()
    local missing, seen = {}, 0
    for _idx, id in ipairs({ QS, QA }) do
        for _j, tile_id in ipairs(Panels.tiles(p, id)) do
            seen = seen + 1
            local tile = PanelTiles.get(p, tile_id)
            if not (tile and tile.id == tile_id and type(tile.name) == "string" and type(tile.tap) == "function") then
                missing[#missing + 1] = tile_id
            end
        end
    end
    TestRunner:assertTrue(seen >= 45, "tiles walked: " .. seen)
    TestRunner:assertEqual(table.concat(missing, ", "), "", "ids without a whole tile")
    TestRunner:assertTrue(PanelTiles.get(p, "no_such_tile") == nil, "an id nobody knows")
    TestRunner:assertTrue(PanelTiles.get(p, "action:no_such_action") == nil, "an action that is gone")
end)

-- ── What shows ──────────────────────────────────────────────────────────────

TestRunner:test("Quick Settings with no book open: the tiles that need one are left out", function()
    local p = plugin()
    Panels.show(p, QS)
    TestRunner:assertEqual(top().title, "Quick Settings")
    TestRunner:assertTrue(words():find("Quick Actions", 1, true) == nil, words())
    TestRunner:assertTrue(words():find("Background tasks", 1, true) == nil, "nothing runs behind the page: " .. words())
    TestRunner:assertEqual(#buttons(), 25)
    -- with one
    Panels.show(plugin{ book = BOOK }, QS)
    TestRunner:assertEqual(#buttons(), 26)
    TestRunner:assertTrue(words():find("Quick Actions...", 1, true) ~= nil, words())
end)

TestRunner:test("Quick Actions needs an open book, and says so", function()
    Panels.show(plugin(), QA)
    TestRunner:assertTrue(top().buttons == nil, "no panel")
    TestRunner:assertEqual(top().text, "Quick Actions is only available while reading a book.")
end)

TestRunner:test("Quick Actions: what comes and goes shows only while there is something", function()
    local kept = ActionCache.getAvailableArtifactsWithPinned
    Panels.show(plugin{ book = BOOK }, QA)
    TestRunner:assertTrue(words():find("View Artifacts", 1, true) == nil and words():find("Group Hub", 1, true) == nil, words())
    ActionCache.getAvailableArtifactsWithPinned = function(file)
        TestRunner:assertEqual(file, BOOK, "asked about the open book")
        return { {} }
    end
    local p = plugin{ book = BOOK, answers = { _inBookGroup = true } }
    Panels.show(p, QA)
    ActionCache.getAvailableArtifactsWithPinned = kept
    TestRunner:assertTrue(words():find("Notebook | ", 1, true) ~= nil and words():find("View Artifacts | ", 1, true) ~= nil
        and words():find("Group Hub | ", 1, true) ~= nil, words())
    -- the list of results stands over the panel, which it is handed
    local panel = top()
    button("^View Artifacts$").callback()
    TestRunner:assertEqual(top(), panel, "the panel stays")
    TestRunner:assertEqual(p.args.viewCache[1], panel)
    -- the group's page takes its place
    button("^Group Hub$").callback()
    TestRunner:assertEqual(p.args.openGroupHubFor[1], BOOK)
    TestRunner:assertEqual(#shown, 0, "the panel closed first")
end)

TestRunner:test("the words on a tile: name and value, a sign before them, and the three that need no name beside theirs", function()
    Panels.show(plugin{ features = { selected_behavior = "claude_style_full" } }, QS)
    TestRunner:assertTrue(words():find("^Provider: Anthropic | Model: claude%-sonnet%-5%-6 | Behavior: ") ~= nil, words())
    TestRunner:assertTrue(words():find("| Domain: None |", 1, true) ~= nil, words())
    TestRunner:assertTrue(words():find("| H.Bypass: OFF | D.Bypass: OFF |", 1, true) ~= nil, words())
    TestRunner:assertTrue(words():find("| Language: English | Translate: English ↵ | Dictionary: English ↵T |", 1, true) ~= nil, words())
    Panels.show(plugin{ features = { enable_emoji_panel_icons = true } }, QS)
    TestRunner:assertTrue(words():find("^\u{1F517} Anthropic | \u{1F916} claude%-sonnet%-5%-6 | \u{1F3AD} ") ~= nil, words())
    TestRunner:assertTrue(words():find("\u{1F310} Web Search: Off", 1, true) ~= nil, words())
    -- a bypass that is on while KOReader's own setting stops it
    Panels.show(plugin{ features = { highlight_bypass_enabled = true }, answers = { _longPressBlocks = true } }, QS)
    TestRunner:assertTrue(words():find("| H.Bypass: ON (not running) |", 1, true) ~= nil, words())
end)

TestRunner:test("two to a row; at the left, a last one alone stands in the middle", function()
    Panels.show(plugin(), QS)
    local rows = top().buttons
    TestRunner:assertEqual(#rows, 13)
    TestRunner:assertEqual(#rows[1], 2)
    TestRunner:assertEqual(rows[1][1].align, "left", "Quick Settings is at the left as shipped")
    TestRunner:assertEqual(#rows[13], 1)
    TestRunner:assertEqual(rows[13][1].align, "center")
    Panels.show(plugin{ features = { qs_left_align = false } }, QS)
    TestRunner:assertTrue(top().buttons[1][1].align == nil)
    TestRunner:assertTrue(top().buttons[13][1].align == nil)
    Panels.show(plugin{ book = BOOK }, QA)
    TestRunner:assertTrue(top().buttons[1][1].align == nil, "Quick Actions is not")
    Panels.show(plugin{ book = BOOK, features = { qa_left_align = true } }, QA)
    TestRunner:assertEqual(top().buttons[1][1].align, "left")
end)

-- ── What a tap and a long press do ──────────────────────────────────────────

TestRunner:test("a switch: a tap turns it over for all books and the panel shows the new value", function()
    local p, store = plugin()
    Panels.show(p, QS)
    local first = top()
    button("^Web Search: Off").callback()
    TestRunner:assertEqual(store.features.enable_web_search, true)
    TestRunner:assertTrue(top() ~= first and #shown == 1, "drawn again, once")
    button("^Web Search: On")
    button("^Text Search: Off").callback()
    TestRunner:assertEqual(store.features.enable_book_tools, true)
    button("^Quick Answer: Off").callback()
    TestRunner:assertEqual(store.features.quick_answer_default, true)
    button("^Spoiler Protection: On").callback()
    TestRunner:assertEqual(store.features.spoiler_free_chat, false)
    button("^Minimal Popup: On").callback()
    TestRunner:assertEqual(store.features.minimal_popup_mode, "off")
    TestRunner:assertEqual(store.features._minimal_popup_prev_mode, Constants.DEFAULT_MINIMAL_POPUP_MODE)
    button("^Minimal Popup: Off").callback()
    TestRunner:assertEqual(store.features.minimal_popup_mode, Constants.DEFAULT_MINIMAL_POPUP_MODE, "its view is back")
    TestRunner:assertEqual(#shown, 1, "still one panel")
end)

TestRunner:test("a bypass: turned on it is put to work, and what stops it is said before the panel is back", function()
    local p, store = plugin()
    Panels.show(p, QS)
    button("^H%.Bypass: OFF").callback()
    TestRunner:assertEqual(store.features.highlight_bypass_enabled, true)
    TestRunner:assertEqual(called(p, "syncHighlightBypass"), 1)
    TestRunner:assertEqual(p.args.warnIfLongPressBlocks[1], "highlight")
    TestRunner:assertEqual(#shown, 0, "the panel waits for the notice")
    p.args.warnIfLongPressBlocks[2]()
    button("^H%.Bypass: ON").callback()
    TestRunner:assertEqual(store.features.highlight_bypass_enabled, false)
    TestRunner:assertEqual(called(p, "warnIfLongPressBlocks"), 1, "turned off: nothing to say")
    TestRunner:assertEqual(#shown, 1)
end)

TestRunner:test("a tile that opens something closes the panel first, and is handed the way back", function()
    local p = plugin()
    local closed = 0
    Panels.show(p, QS, function() closed = closed + 1 end)
    button("^Model: ").callback()
    TestRunner:assertEqual(#shown, 0)
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Model")
    p.args.showQuickSettingsPopup[4]()
    TestRunner:assertEqual(top().title, "Quick Settings", "closing the list brings the panel back")
    TestRunner:assertEqual(closed, 0, "the reader has not closed the panel")
    -- and the one that is back still knows who to tell
    top():onClose()
    TestRunner:assertEqual(closed, 1)
    TestRunner:assertEqual(#shown, 0)
end)

TestRunner:test("Chat History is every book's in Quick Settings and the open book's in Quick Actions", function()
    local p = plugin{ book = BOOK }
    Panels.show(p, QS)
    button("^Chat History$").callback()
    TestRunner:assertEqual(p.args.showChatHistory[1].all_books, true)
    Panels.show(p, QA)
    button("^Chat History$").callback()
    TestRunner:assertEqual(called(p, "onKOAssistantChatHistory"), 1)
end)

TestRunner:test("a long press: the pickers that are there today; a book's own only with a book open", function()
    local p = plugin()
    Panels.show(p, QS)
    TestRunner:assertTrue(button("^Domain: ").hold_callback == nil, "no book: nothing of a book's")
    TestRunner:assertTrue(button("^Language: ").hold_callback == nil)
    button("^Translate: ").hold_callback()
    TestRunner:assertEqual(p.args.showFeaturePanel[1], "translate_settings")
    TestRunner:assertEqual(#shown, 0)
    p.args.showFeaturePanel[2].on_close()
    TestRunner:assertEqual(top().title, "Quick Settings")
    button("^D%.Bypass: ").hold_callback()
    TestRunner:assertEqual(p.args.showBypassQuickPick[1], "dictionary")
    Panels.show(plugin{ book = BOOK }, QS)
    TestRunner:assertTrue(button("^Domain: ").hold_callback ~= nil)
    TestRunner:assertTrue(button("^Language: ").hold_callback ~= nil)
end)

TestRunner:test("an action: a tap runs it, a long press opens its menu with that panel's place", function()
    local ActionHold = require("koassistant.ui.action_hold")
    local kept, held = ActionHold.show, nil
    ActionHold.show = function(_plugin, action, opts) held = { action = action, opts = opts } end
    local p = plugin{ book = BOOK }
    Panels.show(p, QA)
    button("^Recap").callback()
    TestRunner:assertEqual(p.args.executeBookLevelAction[1], "recap")
    TestRunner:assertEqual(#shown, 0)
    Panels.show(p, QA)
    button("^Recap").hold_callback()
    ActionHold.show = kept
    TestRunner:assertEqual(held.action.id, "recap")
    TestRunner:assertEqual(held.opts.surface, "quick_actions")
    TestRunner:assertEqual(#shown, 1, "the panel stays under it")
    held.opts.run("variant", "label", true)
    TestRunner:assertEqual(table.concat({ p.args.executeBookLevelAction[1], p.args.executeBookLevelAction[2],
        p.args.executeBookLevelAction[3], tostring(p.args.executeBookLevelAction[4]) }, " "), "recap variant label true")
    TestRunner:assertEqual(#shown, 0)
end)

-- ── The gear, and the doors ─────────────────────────────────────────────────

TestRunner:test("the gear: what arranges each panel, how its words stand, how it is used", function()
    local p, store = plugin{ book = BOOK }
    Panels.show(p, QS)
    top().left_icon_tap_callback()
    TestRunner:assertEqual(words(), "Sort Items | Align Buttons ✓ | How to Use This Panel")
    button("^Align Buttons").callback()
    TestRunner:assertEqual(store.features.qs_left_align, false)
    TestRunner:assertEqual(#shown, 1, "the menu closed, the panel drawn again")
    TestRunner:assertTrue(top().buttons[1][1].align == nil)
    Panels.show(p, QA)
    top().left_icon_tap_callback()
    TestRunner:assertEqual(words(), "Panel Actions | Panel Utilities | Align Buttons | How to Use This Panel")
    button("^Align Buttons").callback()
    TestRunner:assertEqual(store.features.qa_left_align, true)
end)

TestRunner:test("main.lua's two names are doors to the one way", function()
    local main = read("main.lua")
    TestRunner:assertTrue(main:find('require("koassistant.ui.panels").show(self, "quick_settings", on_close_callback)', 1, true) ~= nil)
    TestRunner:assertTrue(main:find('require("koassistant.ui.panels").show(self, "quick_actions")', 1, true) ~= nil)
end)

UIManager.show, UIManager.close, Panels.Window.new = real.show, real.close, real.new
ActionCache.getAvailableArtifactsWithPinned = real.results
for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") and not loaded_before[name] then package.loaded[name] = nil end
end
for name, module in pairs(kept_modules) do package.loaded[name] = module or nil end

return TestRunner:summary()
