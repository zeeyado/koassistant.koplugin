-- The panels (koassistant/ui/panels.lua) and their tiles
-- (koassistant/ui/panel_tiles.lua): which tiles each panel ships with, what is
-- left out with no book open, the words on a tile, what a tap and a long press
-- do, how a tile gets a new place, a setting and an action on either panel, and
-- who is told when the panel is closed. What is kept of a panel is
-- test_panel_store.lua's, the lists that arrange one test_flow_panel_editor.lua's.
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
-- given back at its end, with the plugin's modules (those that earlier files
-- loaded may hold those files' stand-ins)
local kept_modules, loaded_before = {}, {}
for name, module in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") then kept_modules[name] = module end
end
for name in pairs(kept_modules) do package.loaded[name] = nil end
for name in pairs(package.loaded) do loaded_before[name] = true end
local function standIn(name, module)
    kept_modules[name] = package.loaded[name] or false
    package.loaded[name] = module
end
-- KOReader's util, whole enough for the copy a tile is moved on: in the suite an earlier
-- file's stand-in can still be there, and it has no tableDeepCopy
local function deepCopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = deepCopy(v) end
    return copy
end
standIn("util", setmetatable({ tableDeepCopy = deepCopy }, {
    __index = function() return function() return nil end end,
}))
standIn("docsettings", {
    getSidecarDir = function() return "/nowhere" end,
    isHashLocationEnabled = function() return false end,
})
standIn("koassistant.ui.prompts_manager", { new = function(cls) return cls end })
-- (a model's own page: test_model_page.lua)
local ModelPage = { show = function(...) return ... end }
standIn("koassistant.ui.model_page", ModelPage)
standIn("mime", { b64 = function(text) return text end, unb64 = function(text) return text end })
-- KOReader's own functions, for the tiles that are one of them
local List = require("koreader_list")
local dispatcher = List.new(List.FUNCTIONS)
standIn("dispatcher", dispatcher)
-- (KOReader's number picker runs its callback and then closes itself)
standIn("ui/widget/spinwidget", { new = function(_cls, o) return o end })

-- (no touch screen, so that no window speaks of gestures: those are
-- test_flow_panel_editor.lua's)
local Device = require("device")
local kept_touch = Device.isTouchDevice
Device.isTouchDevice = function() return false end

-- KOReader's own settings, as a test sets them (what it does with a long press)
local koreader = {}
local kept_reader_settings = rawget(_G, "G_reader_settings")
_G.G_reader_settings = {
    readSetting = function(_self, key) return koreader[key] end,
    isTrue = function(_self, key) return koreader[key] == true end,
    nilOrTrue = function(_self, key) return koreader[key] ~= false end,
    has = function(_self, key) return koreader[key] ~= nil end,
    saveSetting = function(_self, key, value) koreader[key] = value end,
}

local UIManager = require("ui/uimanager")
local ActionService = require("koassistant.prompts.action_service")
local Constants = require("koassistant.core.constants")
local PanelStore = require("koassistant.ui.panel_store")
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
local real = { show = UIManager.show, close = UIManager.close, tick = UIManager.nextTick, dirty = UIManager.setDirty,
    windows = rawget(UIManager, "_window_stack"),
    new = Panels.Window.new,
    results = ActionCache.getAvailableArtifactsWithPinned }
-- the open book has no saved results unless a test says so
ActionCache.getAvailableArtifactsWithPinned = function() return {} end
UIManager.show = function(_self, w) shown[#shown + 1] = w end
UIManager.close = function(_self, w)
    for i = #shown, 1, -1 do
        if shown[i] == w then table.remove(shown, i) end
    end
    if w.onCloseWidget then w:onCloseWidget() end
end
UIManager.nextTick = function(_self, run) run() end
UIManager.setDirty = function() end
-- the window as its caller fills it, without the widgets it would lay out
Panels.Window.new = function(cls, o) return setmetatable(o, { __index = cls }) end
local function top() return shown[#shown] end

-- main.lua's own two lists of the actions a bypass can run
local Lists = {}
do
    local main = read("main.lua")
    local function cut(name)
        local s = assert(main:find("\nfunction AskGPT:" .. name .. "(", 1, true), name)
        return main:sub(s, (assert(main:find("\nend\n", s, true))) + 4)
    end
    assert(load("local AskGPT, ActionService, UIManager, Notification, T, _ = ...\n"
        .. cut("_bypassActionItems") .. cut("longPressActionItems")
        .. "function AskGPT:buildHighlightBypassActionMenu() return AskGPT._bypassActionItems(self, 'highlight') end\n"
        .. "function AskGPT:buildDictionaryBypassActionMenu() return AskGPT._bypassActionItems(self, 'dictionary') end",
        "=main.lua (cut)"))(
        Lists, ActionService, UIManager, require("ui/widget/notification"), require("ffi/util").template,
        require("koassistant.core.gettext"))
end

-- A plugin whose methods are recorded: `calls` holds what was asked, in order.
-- `answers` = what a method gives back
local function plugin(o)
    o = o or {}
    shown, koreader = {}, o.koreader or {}
    local store = { features = require("plain_words")(o.features) }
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
            if Lists[name] then return Lists[name](p) end
            if name:find("^build.*Menu$") then return {} end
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

-- A list as AskGPT:showQuickSettingsPopup is handed it, the picked one marked; and a
-- tap on one of its rows: it closes and says so, but for one that leads on
local function listed(p)
    local out = {}
    for i, item in ipairs(p.args.showQuickSettingsPopup[2]) do
        out[i] = (item.checked_func and item.checked_func() and "● " or "") .. item.text
    end
    return table.concat(out, " | ")
end
local function pick(p, text)
    local items, on_close = p.args.showQuickSettingsPopup[2], p.args.showQuickSettingsPopup[4]
    for _idx, item in ipairs(items) do
        if item.text == text then
            item.callback()
            if not item.opens_dialog then on_close() end
            return
        end
    end
    error("no choice " .. text .. " among: " .. listed(p), 2)
end

local BOOK = "/books/a novel.epub"
local QS = "quick_settings"
local QA = "quick_actions"

-- A panel the reader has arranged, as the settings keep it
local function arranged(id, tiles, left)
    return { panels = { { id = id, tiles = tiles, seen = PanelStore.shipped(id), left = left } } }
end
-- What the settings keep of a panel, in a line
local function kept(p, id)
    local out = {}
    for i, entry in ipairs(PanelStore.tiles(p.settings.data.features, id)) do out[i] = PanelStore.idOf(entry) end
    return table.concat(out, " ")
end

-- ── What a panel holds ──────────────────────────────────────────────────────

TestRunner:test("Quick Settings as shipped: its tiles and their order", function()
    TestRunner:assertEqual(kept(plugin(), QS),
        "model extended_thinking behavior domain web_search book_tools quick_answer spoiler minimal_popup languages "
        .. "dictionary_language translation_language d_bypass h_bypass long_press text_extraction line:1 general_chat "
        .. "continue_last_chat library_actions browse background_tasks quick_actions more_settings")
end)

TestRunner:test("Quick Actions as shipped: the actions, then the other tiles", function()
    TestRunner:assertEqual(kept(plugin(), QA),
        "action:xray action:recap action:summarize_full_document action:main_points action:analyze_highlights "
        .. "action:extract_insights action:key_arguments action:discussion_questions action:quiz "
        .. "action:suggest_from_library translate_page select_from_page line:1 new_book_chat book_last_chat general_chat "
        .. "book_chats notebook view_caches background_tasks book_group book_overview book_settings ai_quick_settings")
end)

-- Every tile of our own there is, on a panel as shipped or not: { { id, tile }, ... }
local function everyTile(p)
    local out, seen = {}, {}
    local function add(id)
        if not seen[id] and not PanelStore.isLine(id) then out[#out + 1] = { id = id, tile = PanelTiles.get(p, id) } end
        seen[id] = true
    end
    for _idx, id in ipairs({ QS, QA }) do
        for _j, tile_id in ipairs(PanelStore.shipped(id)) do add(tile_id) end
    end
    for _idx, kind in ipairs({ "setting", "page", "panel" }) do
        for _j, tile in ipairs(PanelTiles.groups(p, kind)[1].tiles) do add(tile.id) end
    end
    return out
end

TestRunner:test("every tile a panel ships with is there, and every one has its name and its tap", function()
    local p = plugin()
    local missing, seen = {}, 0
    for _idx, one in ipairs(everyTile(p)) do
        seen = seen + 1
        local tile = one.tile
        if not (tile and tile.id == one.id and type(tile.name) == "string" and type(tile.tap) == "function") then
            missing[#missing + 1] = one.id
        end
    end
    TestRunner:assertTrue(seen >= 50, "tiles walked: " .. seen)
    TestRunner:assertEqual(table.concat(missing, ", "), "", "ids without a whole tile")
    TestRunner:assertTrue(PanelTiles.get(p, "no_such_tile") == nil, "an id nobody knows")
    TestRunner:assertTrue(PanelTiles.get(p, "action:no_such_action") == nil, "an action that is gone")
    TestRunner:assertTrue(PanelTiles.get(p, "setting:no_such_setting") == nil, "a setting that is gone")
end)

-- ── What shows ──────────────────────────────────────────────────────────────

TestRunner:test("Quick Settings with no book open: the tiles that need one are left out", function()
    local p = plugin()
    Panels.show(p, QS)
    TestRunner:assertEqual(top().title, "Quick Settings")
    TestRunner:assertTrue(words():find("Quick Actions", 1, true) == nil, words())
    TestRunner:assertTrue(words():find("Background tasks", 1, true) == nil, "nothing runs behind the page: " .. words())
    TestRunner:assertEqual(#buttons(), 21)
    -- with one
    Panels.show(plugin{ book = BOOK }, QS)
    TestRunner:assertEqual(#buttons(), 22)
    TestRunner:assertTrue(words():find("Quick Actions…", 1, true) ~= nil, words())
end)

TestRunner:test("Quick Actions with no book open: the tiles that need none; and what a panel says that shows nothing", function()
    Panels.show(plugin(), QA)
    TestRunner:assertEqual(top().title, "Quick Actions")
    TestRunner:assertEqual(words(), "General Chat/Action | Quick Settings…")
    -- (its sign beside an action's name is the web's)
    local p = plugin{ features = arranged(QA, { "action:recap", "action:general:news_update", "notebook" }) }
    Panels.show(p, QA)
    TestRunner:assertTrue(words():find("^News Update") ~= nil and #buttons() == 1, words())
    button("^News Update").callback()
    TestRunner:assertEqual(p.args.executeGeneralAction[1], "news_update", "a general action runs without a book")
    -- every tile of it is about a book
    Panels.show(plugin{ features = arranged(QA, { "action:recap", "notebook" }) }, QA)
    TestRunner:assertEqual(words(), "These tiles need an open book.")
    TestRunner:assertEqual(buttons()[1].enabled, false)
    TestRunner:assertTrue(top().left_icon_tap_callback ~= nil, "its gear is there")
    -- none at all
    Panels.show(plugin{ book = BOOK, features = arranged(QA, {}) }, QA)
    TestRunner:assertEqual(words(), "Add a Tile…")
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

TestRunner:test("the words on a tile: name and value, a sign before them, the three that need no name beside theirs, a group's dots", function()
    -- (the ones that Quick Settings shipped with before, and that can stand on any panel)
    local function shows(features, answers)
        features.panels = arranged(QS, { "provider", "model", "behavior", "domain", "h_bypass", "d_bypass", "languages",
            "translation_language", "dictionary_language", "web_search" }).panels
        Panels.show(plugin{ features = features, answers = answers }, QS)
    end
    shows({ selected_behavior = "claude_style_full" })
    TestRunner:assertTrue(words():find("^Provider: Anthropic | Model: claude%-sonnet%-5%-6 | Behavior: ") ~= nil, words())
    TestRunner:assertTrue(words():find("| Domain: None |", 1, true) ~= nil, words())
    TestRunner:assertTrue(words():find("| H.Bypass: Off | D.Bypass: Off |", 1, true) ~= nil, words())
    TestRunner:assertTrue(words():find("| Language: English | Translate: English ↵ | Dictionary: English ↵T |", 1, true) ~= nil, words())
    shows({ enable_emoji_panel_icons = true })
    TestRunner:assertTrue(words():find("^\u{1F517} Anthropic | \u{1F916} claude%-sonnet%-5%-6 | \u{1F3AD} ") ~= nil, words())
    TestRunner:assertTrue(words():find("\u{1F310} Web Search: Off", 1, true) ~= nil, words())
    -- (a language that is stored and not in use is not named: SystemPrompts.translationFollowsPrimary)
    shows({ translation_language = "French", translation_use_primary = true })
    TestRunner:assertTrue(words():find("| Translate: English ↵ | Dictionary: English ↵T |", 1, true) ~= nil, words())
    shows({ translation_language = "French", translation_use_primary = false, dictionary_language = "__FOLLOW_PRIMARY__" })
    TestRunner:assertTrue(words():find("| Translate: French | Dictionary: English ↵ |", 1, true) ~= nil, words())
    -- a bypass that is on while KOReader's own setting stops it
    shows({ highlight_bypass_enabled = true }, { _longPressBlocks = true })
    TestRunner:assertTrue(words():find("| H.Bypass: On (not running) |", 1, true) ~= nil, words())
    -- a group of values has dots and sums none of them up
    -- (no language set, and none known from KOReader's: the AI is told English)
    Panels.show(plugin{ answers = { getEffectivePrimaryLanguage = false } }, QS)
    TestRunner:assertTrue(words():find("| Language: English | Dictionary: English ↵T | Translate: English ↵ | D.Bypass: Off | H.Bypass: Off "
        .. "| Text Selection… | Privacy & Data |", 1, true) ~= nil and words():find("| Browse… |", 1, true) ~= nil, words())
end)

-- The rows of a panel, "==" for a line
local function rowsOf(w)
    local out = {}
    for _idx, row in ipairs((w or top()).buttons) do
        local cells = {}
        for _j, b in ipairs(row) do cells[#cells + 1] = require("ui_recorder").words(b) end
        out[#out + 1] = #row == 0 and "==" or table.concat(cells, " + ")
    end
    return table.concat(out, " / ")
end

TestRunner:test("lines: a line ends its row, and none stands first, last or under another", function()
    local function drawn(tiles, left)
        Panels.show(plugin{ features = arranged(QS, tiles, left) }, QS)
        return rowsOf()
    end
    TestRunner:assertEqual(drawn({ "general_chat", "manage_actions", "line:1", "chat_history", "line:2", "book_groups", "library_actions" }),
        "General Chat/Action + Manage Actions / == / Chat History / == / Groups + Library Chat/Action")
    TestRunner:assertEqual(top().buttons[3][1].align, "center", "alone in its row it stands in the middle")
    TestRunner:assertEqual(drawn({ "line:1", "general_chat", "line:2", "line:3", "chat_history", "line:4" }),
        "General Chat/Action / == / Chat History")
    -- (what stands under it does not show without a book)
    TestRunner:assertEqual(drawn({ "general_chat", "line:1", "notebook", "line:2", "chat_history" }),
        "General Chat/Action / == / Chat History")
end)

TestRunner:test("two to a row; at the left, a last one alone stands in the middle", function()
    Panels.show(plugin(), QS)
    local rows = top().buttons
    TestRunner:assertEqual(#rows, 12)
    TestRunner:assertEqual(#rows[1], 2)
    TestRunner:assertEqual(rows[1][1].align, "left", "Quick Settings is at the left as shipped")
    TestRunner:assertEqual(#rows[9], 0, "a line between what is set and what is opened")
    TestRunner:assertEqual(#rows[12], 1)
    TestRunner:assertEqual(rows[12][1].align, "center")
    Panels.show(plugin{ features = { panels = { { id = QS, left = false } } } }, QS)
    TestRunner:assertTrue(top().buttons[1][1].align == nil)
    TestRunner:assertTrue(top().buttons[12][1].align == nil)
    Panels.show(plugin{ book = BOOK }, QA)
    TestRunner:assertTrue(top().buttons[1][1].align == nil, "Quick Actions is not")
    Panels.show(plugin{ book = BOOK, features = { panels = { { id = QA, left = true } } } }, QA)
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
    button("^Text Search: On").callback()
    TestRunner:assertEqual(store.features.enable_book_tools, false)
    button("^Text Search: Off").callback()
    TestRunner:assertEqual(store.features.enable_book_tools, true, "on again, and the reader's own")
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
    local p, store = plugin{ features = arranged(QS, { "h_bypass", "d_bypass" }) }
    Panels.show(p, QS)
    button("^H%.Bypass: Off").callback()
    TestRunner:assertEqual(store.features.highlight_bypass_enabled, true)
    TestRunner:assertEqual(called(p, "syncHighlightBypass"), 1)
    TestRunner:assertEqual(p.args.warnIfLongPressBlocks[1], "highlight")
    TestRunner:assertEqual(#shown, 0, "the panel waits for the notice")
    p.args.warnIfLongPressBlocks[2]()
    button("^H%.Bypass: On").callback()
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

TestRunner:test("Model: its list begins with the provider, whose list leads back to that one's models", function()
    local answers = { getProviderDisplayName = "Anthropic" }
    local p = plugin{ answers = answers }
    Panels.show(p, QS)
    button("^Model: ").callback()
    TestRunner:assertEqual(listed(p), "Provider: Anthropic ▾")
    pick(p, "Provider: Anthropic ▾")
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Provider")
    TestRunner:assertEqual(called(p, "buildProviderMenu"), 1)
    -- (another one was picked)
    p.getProviderDisplayName = function() return "OpenAI" end
    p.args.showQuickSettingsPopup[4]()
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1] .. ": " .. listed(p), "Model: Provider: OpenAI ▾")
    TestRunner:assertEqual(#shown, 0, "one list at a time")
    p.args.showQuickSettingsPopup[4]()
    TestRunner:assertEqual(top().title, "Quick Settings", "and from there back to the panel")
end)

TestRunner:test("Chat History is every book's, This Book's Chats and its last one the open book's: Quick Actions comes with those two", function()
    local p = plugin{ book = BOOK, features = arranged(QS, { "chat_history" }), answers = { documentHasChats = true } }
    Panels.show(p, QS)
    button("^Chat History$").callback()
    TestRunner:assertEqual(p.args.showChatHistory[1].all_books, true)
    Panels.show(p, QA)
    TestRunner:assertTrue(words():find("Chat History", 1, true) == nil and words():find("Continue Last Chat", 1, true) == nil, words())
    button("^This Book's Chats$").callback()
    TestRunner:assertEqual(called(p, "onKOAssistantChatHistory"), 1)
    Panels.show(p, QA)
    button("^This Book's Last Chat$").callback()
    TestRunner:assertEqual(called(p, "continueLastBookChat"), 1)
    TestRunner:assertEqual(#shown, 0, "the panel closed first")
end)

local function hold(pattern) button(pattern).hold_callback() end
-- How the window of a long press ends: what it does to the tile, then its foot
local FOOT = " / == / Move + Remove from Panel / All Settings… + Close"
local BARE = " / == / Move + Remove from Panel / Close"

-- The pages the Settings window opens by their id (AskGPT:onKOAssistantSettings:
-- a row of the menu, or one inside such a row)
local function settingsPage(id)
    for _idx, item in ipairs(require("koassistant.ui.settings_schema").items) do
        if item.id == id then return item end
        for _j, child in ipairs(type(item.items) == "table" and item.items or {}) do
            if child.id == id then return child end
        end
    end
end

TestRunner:test("every tile has a long press: its name, one sentence, its page where it has one, Close", function()
    local kept = ActionCache.getAvailableArtifactsWithPinned
    ActionCache.getAvailableArtifactsWithPinned = function() return { {} } end
    local seen, sentences = 0, {}
    for _idx, open_book in ipairs({ false, BOOK }) do
        local p = plugin{ book = open_book or nil, answers = { _inBookGroup = true, featurePanelRows = false } }
        for _j, one in ipairs(everyTile(p)) do
            local id, tile = one.id, one.tile
            if not tile.hold and (open_book or tile.needs ~= "book") then
                shown = {}
                PanelTiles.hold(tile, { plugin = p, ui = open_book and p.ui or nil, features = p.settings.data.features,
                    close = function() end, reopen = function() end, redraw = function() end })
                local w = top()
                TestRunner:assertTrue(w ~= nil and #shown == 1, id .. ": one window")
                -- (some say more there: what is so now, or what the signs in it mean)
                local now = tile.now
                if type(now) == "function" then now = now() end
                TestRunner:assertEqual(w.title, (tile.title or tile.name) .. "\n" .. (now or tile.about), id)
                local about = tile.about
                TestRunner:assertTrue(#about >= 20 and #about <= 110 and about:find("%.$") ~= nil, id .. ": one short sentence (" .. about .. ")")
                TestRunner:assertTrue(about:find("\226\128\148", 1, true) == nil, id .. ": no em dash")
                sentences[about] = sentences[about] or id
                TestRunner:assertEqual(sentences[about], id, "a sentence of its own")
                local rows = rowsOf(w)
                local page = tile.panel or tile.settings
                local foot = "Move %+ Remove from Panel / " .. ((page or tile.page) and "All Settings… %+ Close$" or "Close$")
                TestRunner:assertTrue(rows:find("^" .. foot) ~= nil or rows:find(" / == / " .. foot) ~= nil, id .. ": " .. rows)
                if page then TestRunner:assertTrue(settingsPage(page) ~= nil, id .. ": no page " .. page) end
                TestRunner:assertTrue(#w.buttons <= 13, id .. ": short (" .. #w.buttons .. ")")
                seen = seen + 1
            end
        end
    end
    ActionCache.getAvailableArtifactsWithPinned = kept
    TestRunner:assertTrue(seen >= 65, "windows looked at: " .. seen)
end)

TestRunner:test("a long press stands over the panel, which shows the new value once it is closed", function()
    local p, store = plugin()
    local closed = 0
    Panels.show(p, QS, function() closed = closed + 1 end)
    local panel = top()
    hold("^Web Search: Off")
    TestRunner:assertEqual(#shown, 2, "the panel stays under it")
    TestRunner:assertEqual(rowsOf(), "○ On + ● Off / Search Depth: Standard ▾" .. FOOT)
    button("^○ On$").callback()
    TestRunner:assertEqual(store.features.enable_web_search, true)
    TestRunner:assertEqual(shown[1], panel, "the panel waits")
    TestRunner:assertEqual(rowsOf(), "● On + ○ Off / Search Depth: Standard ▾" .. FOOT)
    button("^Close$").callback()
    TestRunner:assertEqual(#shown, 1)
    button("^Web Search: On")
    -- a look changes nothing, and draws nothing again
    panel = top()
    hold("^Web Search: On")
    top().tap_close_callback()
    TestRunner:assertEqual(shown[1], panel)
    TestRunner:assertEqual(closed, 0, "nobody was told that the panel closed")
end)

TestRunner:test("a long press on Model: what goes with it, each with its value; a picker stands in its place and comes back", function()
    local p = plugin()
    Panels.show(p, QS)
    hold("^Model: ")
    TestRunner:assertEqual(rowsOf(), "Model: claude-sonnet-5-6 ▾ / Provider: Anthropic ▾ / Reasoning: Default ▾ / About This Model… / Test Model"
        .. " / Providers & Keys…" .. FOOT)
    button("^Provider: ").callback()
    TestRunner:assertEqual(#shown, 1, "the panel alone under the list")
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Provider")
    p.args.showQuickSettingsPopup[4]()
    TestRunner:assertEqual(#shown, 2, "the window is back")
    button("^Reasoning: ").callback()
    p.args.showReasoningQuickPopup[1]()
    local opened
    ModelPage.show = function(...) opened = { ... } end
    button("^About This Model…$").callback()
    TestRunner:assertEqual(#shown, 1, "its page takes the window's place")
    TestRunner:assertTrue(opened[1] == p and opened[2] == "anthropic" and opened[3] == "claude-sonnet-5-6", "the model in use")
    opened[4].on_close()
    TestRunner:assertEqual(#shown, 2, "and the window is back after it")
    -- its keys and its page open in the place of both, and closing them brings the panel back
    button("^Providers & Keys…$").callback()
    TestRunner:assertEqual(#shown, 0)
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "api_keys")
    p.args.onKOAssistantSettings[2]()
    TestRunner:assertEqual(top().title, "Quick Settings")
    hold("^Model: ")
    button("^All Settings…$").callback()
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "model_and_keys")
    TestRunner:assertEqual(#shown, 0)
    -- a server of the reader's own that has no model yet has none to tell of
    p = plugin{ answers = { getCurrentProvider = "custom_home", getCurrentModel = "default", getProviderDisplayName = "Home" } }
    Panels.show(p, QS)
    hold("^Model: ")
    TestRunner:assertTrue(rowsOf():find("About This Model", 1, true) == nil and rowsOf():find("/ Test Model /", 1, true) ~= nil, rowsOf())
end)

TestRunner:test("a long press on Provider: the page of the one in use, and the page with them all", function()
    local p = plugin{ features = arranged(QS, { "provider" }), answers = { getProviderDisplayName = "Anthropic", getCurrentProvider = "anthropic" } }
    Panels.show(p, QS)
    hold("^Provider: ")
    TestRunner:assertEqual(rowsOf(), "Provider: Anthropic ▾ / Anthropic Settings… / Providers & Keys…" .. FOOT)
    button("^Anthropic Settings…$").callback()
    TestRunner:assertEqual(#shown, 0, "it opens in the place of both")
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "koassistant_provider:anthropic")
    p.args.onKOAssistantSettings[2]()
    hold("^Provider: ")
    button("^Providers & Keys…$").callback()
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "api_keys")
end)

TestRunner:test("Reasoning: a tap opens its picker, and so does the first row of its long press", function()
    local p = plugin()
    Panels.show(p, QS)
    button("^Reasoning: Default$").callback()
    TestRunner:assertEqual(#shown, 0, "in the panel's place")
    -- (nothing but the way back is handed on: the picker itself knows which of its tabs counts)
    TestRunner:assertEqual(#p.args.showReasoningQuickPopup, 1)
    p.args.showReasoningQuickPopup[1]()
    hold("^Reasoning: ")
    TestRunner:assertEqual(rowsOf(), "Reasoning: Default ▾ / Other Models…" .. FOOT)
    p.args.showReasoningQuickPopup = nil
    button("^Reasoning: Default ▾$").callback()
    TestRunner:assertEqual(#p.args.showReasoningQuickPopup, 1)
    TestRunner:assertEqual(#shown, 1, "over the panel, in the window's place")
    p.args.showReasoningQuickPopup[1]()
    TestRunner:assertEqual(#shown, 2, "and back")
    button("^Other Models…$").callback()
    p.args.showReasoningModelBrowser[1]()
    TestRunner:assertEqual(#shown, 2, "from there too")
end)

TestRunner:test("a long press on a bypass: on or off, and the action it runs", function()
    local p, store = plugin{ features = arranged(QS, { "d_bypass" }) }
    Panels.show(p, QS)
    hold("^D%.Bypass: ")
    TestRunner:assertEqual(top().title:match("^[^\n]+"), "Dictionary Bypass", "its whole name")
    TestRunner:assertTrue(rowsOf():find("^○ On %+ ● Off / Bypass Action: .- ▾ / == / Move %+ Remove from Panel / All Settings… %+ Close$") ~= nil, rowsOf())
    button("^○ On$").callback()
    TestRunner:assertEqual(store.features.dictionary_bypass_enabled, true)
    TestRunner:assertEqual(p.args.warnIfLongPressBlocks[1], "dictionary", "what stops it is said here too")
    button("^Bypass Action: ").callback()
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Bypass Action")
end)

TestRunner:test("with a book open: its own value beside the one for all, and its own pages", function()
    local book = {}
    local ds = {
        readSetting = function(_self, key) return book[key] end,
        saveSetting = function(_self, key, value) book[key] = value end,
        flush = function() end,
    }
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local resolve = SafeDocSettings.resolve
    SafeDocSettings.resolve = function() return ds end
    local ok, err = pcall(function()
        local p, store = plugin{ book = BOOK, ds = ds }
        Panels.show(p, QS)
        hold("^Spoiler Protection: On")
        TestRunner:assertEqual(rowsOf(), "For this book + [Global] / ● On + ○ Off" .. FOOT)
        button("^For this book$").callback()
        TestRunner:assertEqual(rowsOf(), "[For this book] + Global / ● Follow global (On) / ○ On + ○ Off" .. FOOT)
        button("^○ Off$").callback()
        button("^Close$").callback()
        button("^Spoiler Protection: Off %(book%)")
        hold("^Domain: ")
        TestRunner:assertEqual(rowsOf(), "[For this book] + Global / Domain: Follow global (None) ▾ / Type: Automatic ▾"
            .. " / Background: not set ▾" .. FOOT)
        button("^Global$").callback()
        TestRunner:assertEqual(rowsOf(), "For this book + [Global] / Domain: None ▾ / Type: Automatic ▾" .. FOOT)
        button("^Type: ").callback()
        TestRunner:assertEqual(top().title:match("^[^\n]+"), "Type")
        TestRunner:assertEqual(#shown, 2, "its picker over the panel")
        button("^○ Paper$").callback()
        TestRunner:assertEqual(store.features.work_type, "paper")
        TestRunner:assertEqual(rowsOf(), "For this book + [Global] / Domain: None ▾ / Type: Paper ▾" .. FOOT,
            "back on the tab it was opened from")
        button("^For this book$").callback()
        TestRunner:assertTrue(rowsOf():find("Type: Follow global (Paper) ▾", 1, true) ~= nil, rowsOf())
        shown = {}
        Panels.show(p, QA)
        hold("^Book Settings$")
        TestRunner:assertEqual(rowsOf(), "Type: Follow global (Paper) ▾ / Domain: Follow global (None) ▾ / Background: not set ▾"
            .. " / Spoiler protection: Off ▾ / Language for This Book… / == / Move + Remove from Panel / All Settings… + Close",
            "this book alone, so without the tabs")
        button("^All Settings…$").callback()
        TestRunner:assertEqual(called(p, "onKOAssistantBookSettings"), 1)
        TestRunner:assertEqual(#shown, 0)
    end)
    SafeDocSettings.resolve = resolve
    if not ok then error(err, 0) end
end)

TestRunner:test("the pages: a long press leads to the parts of what a tap opens whole", function()
    local pages = { "chat_history", "browse_notebooks", "browse_artifacts", "continue_last_chat", "more_settings" }
    local p = plugin{ book = BOOK, features = arranged(QS, pages) }
    local function open(tile, row)
        Panels.show(p, QS)
        hold(tile)
        button(row).callback()
        TestRunner:assertEqual(#shown, 0, row .. " opens in the place of both")
    end
    open("^Chat History$", "^This Book's Chats$")
    TestRunner:assertEqual(called(p, "onKOAssistantChatHistory"), 1)
    TestRunner:assertEqual(called(p, "showChatHistory"), 0)
    open("^Chat History$", "^General Chats$")
    TestRunner:assertEqual(p.args.showChatHistoryForFile[1], "__GENERAL_CHATS__")
    open("^Chat History$", "^Starred Chats$")
    TestRunner:assertEqual(p.args.showChatHistory[1].starred, true)
    open("^Notebooks$", "^This Book's Notebook$")
    TestRunner:assertEqual(called(p, "onKOAssistantNotebook"), 1)
    open("^Artifacts$", "^Generated Images$")
    TestRunner:assertEqual(called(p, "showImageBrowser"), 1)
    open("^More Settings", "^Search Settings…$")
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "search_settings")
    -- no book open: nothing of a book's
    Panels.show(plugin{ features = arranged(QS, pages) }, QS)
    hold("^Chat History$")
    TestRunner:assertEqual(rowsOf(), "General Chats / Starred Chats" .. BARE)
    button("^Close$").callback()
    hold("^Artifacts$")
    TestRunner:assertEqual(rowsOf(), "Generated Images" .. BARE)
end)

TestRunner:test("Continue Last Chat: which one is a choice in its window, and the open book's has a tile beside it (B1144, B1145)", function()
    local tiles = { "continue_last_chat", "book_last_chat", "book_chats" }
    local p, store = plugin{ book = BOOK, features = arranged(QS, tiles), answers = { documentHasChats = true } }
    Panels.show(p, QS)
    button("^Continue Last Chat$").callback()
    TestRunner:assertEqual(called(p, "onKOAssistantContinueLastOpened"), 1)
    Panels.show(p, QS)
    hold("^Continue Last Chat$")
    TestRunner:assertEqual(rowsOf(), "● Last opened + ○ Last saved / This Book's Last Chat" .. FOOT, "as it comes: the one that was open last")
    button("^○ Last saved$").callback()
    TestRunner:assertEqual(store.features.continue_last_chat, "saved")
    TestRunner:assertEqual(rowsOf(), "○ Last opened + ● Last saved / This Book's Last Chat" .. FOOT)
    TestRunner:assertEqual(called(p, "onKOAssistantContinueLastOpened"), 1, "a long press opens no chat")
    -- the setting has no tile of its own beside this one
    local item = require("koassistant.ui.settings_schema"):getItemById("continue_last_chat")
    TestRunner:assertEqual(PanelTiles.idOfSetting(item), "continue_last_chat")
    button("^This Book's Last Chat$").callback()
    TestRunner:assertEqual(called(p, "continueLastBookChat"), 1)
    TestRunner:assertEqual(#shown, 0)
    -- the open book's two lead to each other's list and to the one of all books
    Panels.show(p, QS)
    hold("^This Book's Last Chat$")
    TestRunner:assertEqual(rowsOf(), "This Book's Chats / Continue Last Chat" .. FOOT)
    button("^Close$").callback()
    hold("^This Book's Chats$")
    TestRunner:assertEqual(rowsOf(), "Chat History" .. BARE)
    button("^Chat History$").callback()
    TestRunner:assertEqual(p.args.showChatHistory[1].all_books, true)
end)

TestRunner:test("the open book's two chat tiles are gray while it has no chat, their long press open all the same; with no book they are not there", function()
    local tiles = { "book_last_chat", "book_chats", "continue_last_chat" }
    local p = plugin{ book = BOOK, features = arranged(QS, tiles) }
    Panels.show(p, QS)
    TestRunner:assertEqual(p.args.documentHasChats[1], BOOK, "asked of the open book")
    for _idx, name in ipairs({ "^This Book's Last Chat$", "^This Book's Chats$" }) do
        local tile = button(name)
        TestRunner:assertEqual(tile.enabled, false, name)
        TestRunner:assertEqual(tile.allow_hold_when_disabled, true)
    end
    hold("^This Book's Last Chat$")
    TestRunner:assertTrue(top().title:find("Goes on with your last chat about this book.", 1, true) ~= nil, top().title)
    button("^Close$").callback()
    hold("^Continue Last Chat$")
    local row = button("^This Book's Last Chat$")
    TestRunner:assertTrue(row.enabled == false and row.allow_hold_when_disabled, "as a row of another window too")
    Panels.show(plugin{ features = arranged(QS, tiles) }, QS)
    TestRunner:assertEqual(words(), "Continue Last Chat")
    hold("^Continue Last Chat$")
    TestRunner:assertEqual(rowsOf(), "● Last opened + ○ Last saved" .. FOOT)
end)

TestRunner:test("a tile the reader adds has the sign of its kind: a setting its Settings page's, a function of KOReader's its own (B1146)", function()
    local functions = require("koassistant.ui.koreader_functions").list().sections[1].functions
    local entry = PanelStore.functionEntry(functions[1].id, true)
    local p, store = plugin{ book = BOOK, features = arranged(QS, { "setting:show_quote", "setting:auto_save", "setting:gemini_safety",
        entry, "action:recap", "translate_page" }) }
    Panels.show(p, QS)
    TestRunner:assertTrue(words():find("^Show Highlighted Text: ") ~= nil, "none while the panels show no signs: " .. words())
    store.features.enable_emoji_panel_icons = true
    Panels.show(p, QS)
    local menu = {}
    for _idx, item in ipairs(require("koassistant.ui.settings_schema").items) do menu[item.id] = item.emoji end
    local function begins(pattern, sign)
        local text = button(pattern).text
        TestRunner:assertEqual(text:sub(1, #Constants.getEmojiText(sign, "", true)), Constants.getEmojiText(sign, "", true), text)
    end
    begins("Show Highlighted Text: ", menu.answer_windows)
    begins("Auto%-save Chats: ", menu.saving_and_exporting)
    begins("Content Filter: ", menu.model_and_keys)
    begins(functions[1].name, Constants.SIGNS.koreader)
    TestRunner:assertTrue(button("^Recap") ~= nil and button("^Translate Page") ~= nil, "an action has its marks alone")
    -- every row of the Settings that can be a tile stands under a page with a sign
    for _idx, item in ipairs(require("koassistant.ui.settings_schema").items) do
        if item.type == "submenu" and item.items then
            TestRunner:assertTrue(type(item.emoji) == "string", item.id)
        end
    end
end)

-- ── A tile with a window of its own: the three that stand for several ───────

-- How the window that a tap opens ends
local TAP_FOOT = " / == / All Settings… + Close"

-- The window of Text Selection as shipped, up to its foot
local SELECTION = "Dictionary Bypass: Off + Quick Define ▾ / Highlight Bypass: Off + Translate ▾"
    .. " / Long-press on text: Ask with popup dialog ▾"
    .. " / Read Pages as Images: Off ▾ / Look Up Short Selections: Off ▾"
local SHIPPED_SELECTION = "Default: KOReader's dictionary for a single word, its highlight menu for more."
    .. " A bypass that is on runs its action instead."

-- The panel with the window of its tile over it
local function openSelection(o)
    local p, store = plugin(o)
    Panels.show(p, QS)
    button("^Text Selection…$").callback()
    return p, store
end

TestRunner:test("Text Selection: a tap shows both bypasses and what else selecting text does, and a long press the same", function()
    local p = openSelection()
    local panel = shown[1]
    TestRunner:assertEqual(#shown, 2, "over the panel")
    TestRunner:assertEqual(top().title, "Text Selection\n" .. SHIPPED_SELECTION)
    TestRunner:assertEqual(rowsOf(), SELECTION .. TAP_FOOT)
    button("^Close$").callback()
    TestRunner:assertTrue(top() == panel, "a look draws nothing again")
    hold("^Text Selection…$")
    TestRunner:assertEqual(rowsOf(), SELECTION .. FOOT)
    button("^All Settings…$").callback()
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "highlight_settings")
    TestRunner:assertEqual(#shown, 0)
end)

TestRunner:test("a bypass in that window: a switch that keeps its action, and the bypass's own tile says that it is on", function()
    for _idx, one in ipairs({
        { kind = "dictionary", tile = "D%.Bypass", row = "Dictionary Bypass", sync = "syncDictionaryBypass", ships = "Quick Define", list = "buildDictionaryBypassActionMenu" },
        { kind = "highlight", tile = "H%.Bypass", row = "Highlight Bypass", sync = "syncHighlightBypass", ships = "Translate", list = "buildHighlightBypassActionMenu" },
    }) do
        local p, store = openSelection()
        button("^" .. one.row .. ": Off$").callback()
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_enabled"], true)
        TestRunner:assertEqual(called(p, one.sync), 1, "put to work")
        TestRunner:assertEqual(p.args.warnIfLongPressBlocks[1], one.kind, "what keeps it from running is said")
        p.args.warnIfLongPressBlocks[2]()
        TestRunner:assertTrue(rowsOf():find(one.row .. ": On + " .. one.ships .. " ▾", 1, true) ~= nil, rowsOf())
        -- its action: picked beside it, with nothing turned over
        button("^" .. one.ships .. " ▾$").callback()
        TestRunner:assertEqual(called(p, one.list), 1, one.list)
        -- (Chat/Action over a line, then the actions; none of the menu's other buttons)
        local names, first = {}, p.args.showQuickSettingsPopup[2]
        for _i, item in ipairs(first) do names[item.text] = item end
        TestRunner:assertTrue(first[1].text == "Chat/Action" and first[1].separator and not first[2].separator)
        for _i, ran in ipairs({ "Translate", "Quick Define", "Dictionary" }) do TestRunner:assertTrue(names[ran] ~= nil, ran) end
        for _i, no_action in ipairs({ "Model", "Quick Answer", "Select from Page Image", "Add to Notebook", "Chat" }) do
            TestRunner:assertEqual(names[no_action], nil, no_action)
        end
        pick(p, "Explain")
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_action"], "explain")
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_enabled"], true)
        TestRunner:assertTrue(rowsOf():find(one.row .. ": On + Explain ▾", 1, true) ~= nil, rowsOf())
        button("^Close$").callback()
        UIManager:close(shown[1].buttons and shown[2] or shown[1]) -- (the notice that names the action)
        TestRunner:assertEqual(#shown, 1, "the panel, drawn again")
        button("^" .. one.tile .. ": On$")
        -- off again: the action is still the reader's
        button("^Text Selection…$").callback()
        button("^" .. one.row .. ": On$").callback()
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_enabled"], false)
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_action"], "explain")
        TestRunner:assertTrue(rowsOf():find(one.row .. ": Off + Explain ▾", 1, true) ~= nil, rowsOf())
        button("^Close$").callback()
        button("^" .. one.tile .. ": Off$")
        button("^Text Selection…$")
    end
    -- KOReader's own setting stops it: the window waits for the answer, and says what is so by then
    local p = openSelection{ koreader = { default_highlight_action = "nothing" } }
    TestRunner:assertTrue(top().title:find("no text is selected, and no bypass runs", 1, true) ~= nil, top().title)
    button("^Highlight Bypass: Off$").callback()
    TestRunner:assertEqual(#shown, 1, "only the panel under it: the notice stands alone")
    koreader.default_highlight_action = "ask" -- (its Change It)
    p.args.warnIfLongPressBlocks[2]()
    TestRunner:assertEqual(#shown, 2)
    TestRunner:assertEqual(top().title, "Text Selection\n" .. SHIPPED_SELECTION)
    TestRunner:assertTrue(rowsOf():find("Highlight Bypass: On + Translate ▾", 1, true) ~= nil, rowsOf())
end)

TestRunner:test("Text Selection: its sentence says what KOReader is set to, in the words of KOReader's own menu", function()
    local function says(koreader, features, answers)
        openSelection{ koreader = koreader, features = features, answers = answers }
        return (top().title:gsub("^Text Selection\n", ""))
    end
    TestRunner:assertEqual(says{}, SHIPPED_SELECTION)
    TestRunner:assertEqual(says{ default_highlight_action = "select" },
        "KOReader is set to its dictionary for a single word and to \"Select and highlight\" for more. A bypass that is on runs its action instead.")
    TestRunner:assertEqual(says{ highlight_action_on_single_word = true },
        "KOReader is set to \"Ask with popup dialog\", for a single word too. A bypass that is on runs its action instead.")
    -- the one choice that stops every long press, a single word's too
    local on = { dictionary_bypass_enabled = true, dictionary_bypass_action = "explain" }
    for _idx, single_word in ipairs({ false, true }) do
        TestRunner:assertEqual(says({ default_highlight_action = "nothing", highlight_action_on_single_word = single_word }, on,
            { _longPressBlocks = true }), "KOReader is set to \"Do nothing\" on a long-press: no text is selected, and no bypass runs.")
    end
    TestRunner:assertTrue(rowsOf():find("^Dictionary Bypass: On %+ Explain ▾ / Highlight Bypass: Off %+ ") ~= nil, rowsOf())
    button("^Close$").callback()
    button("^D%.Bypass: On %(not running%)$")
end)

TestRunner:test("Text Selection: KOReader's own setting, picked in its row, and the sentence says it", function()
    local p = openSelection()
    button("^Long%-press on text: Ask with popup dialog ▾$").callback()
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Long-press on text")
    TestRunner:assertEqual(listed(p), "● Ask with popup dialog | Do nothing | Highlight | Select and highlight | Add note"
        .. " | Translate | Wikipedia | Dictionary | Fulltext search", "KOReader's nine, in its order")
    pick(p, "Translate")
    TestRunner:assertEqual(koreader.default_highlight_action, "translate")
    TestRunner:assertEqual(top().title, "Text Selection\nKOReader is set to its dictionary for a single word and to \"Translate\" for more."
        .. " A bypass that is on runs its action instead.")
    button("^Long%-press on text: Translate ▾$").callback()
    pick(p, "Do nothing")
    TestRunner:assertTrue(top().title:find("no text is selected, and no bypass runs", 1, true) ~= nil, top().title)
    TestRunner:assertEqual(called(p, "warnIfLongPressBlocks"), 0, "their own pick: nothing to ask")
end)

TestRunner:test("Read Pages as Images: this book's own where the open one has pages, for all books elsewhere", function()
    local BookSettings = require("koassistant.books.book_settings")
    local PageHold = require("koassistant.ui.page_hold")
    local kept_picker, asked = BookSettings.showPageHoldPicker, nil
    BookSettings.showPageHoldPicker = function(o) asked = o end
    local p, store = openSelection{ book = BOOK }
    button("^Read Pages as Images: Off ▾$").callback()
    TestRunner:assertTrue(asked.plugin == p and asked.ui == nil, "an EPUB has pages of text: for all books alone")
    store.features.page_hold = PageHold.CHOICES[2].value
    asked.on_close()
    TestRunner:assertTrue(rowsOf():find(" / Read Pages as Images: " .. PageHold.CHOICES[2].label .. " ▾ / ", 1, true) ~= nil,
        rowsOf())
    -- a PDF
    p = plugin{ book = "/books/a scan.pdf" }
    p.ui.document.info = { has_pages = true }
    p.ui.paging = {}
    Panels.show(p, QS)
    button("^Text Selection…$").callback()
    button("^Read Pages as Images: ").callback()
    BookSettings.showPageHoldPicker = kept_picker
    TestRunner:assertTrue(asked.ui == p.ui, "this book beside all books")
end)

TestRunner:test("Language: a tap lists the languages of the answers alone, a long press has all three, each with its list", function()
    local p, store = plugin()
    Panels.show(p, QS)
    button("^Language: English$").callback()
    TestRunner:assertEqual(#shown, 0, "in the panel's place")
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Answer Language")
    TestRunner:assertEqual(called(p, "buildPrimaryLanguageMenu"), 1)
    p.args.showQuickSettingsPopup[4]()
    hold("^Language: English$")
    TestRunner:assertEqual(top().title, "Language\nThe languages the AI writes in. ↵ follows Answers, ↵T follows Translations.")
    TestRunner:assertEqual(rowsOf(), "Answers: English ▾ / Translations: English ↵ ▾ / Dictionary: English ↵T ▾"
        .. " / Answer in the Book's Language: Off" .. FOOT)
    for _idx, one in ipairs({ { "^Answers: ", "Answer Language", "buildPrimaryLanguageMenu", 2 },
        { "^Translations: ", "Translation Language", "buildTranslationLanguageMenu", 1 },
        { "^Dictionary: ", "Dictionary Language", "buildDictionaryLanguageMenu", 1 } }) do
        button(one[1]).callback()
        TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], one[2])
        TestRunner:assertEqual(called(p, one[3]), one[4], one[3])
        TestRunner:assertEqual(#shown, 1, "in the window's place")
        -- (what a pick in the second one does; the dictionary follows it)
        if one[2] == "Translation Language" then
            store.features.translation_language, store.features.translation_use_primary = "Dutch", false
        end
        p.args.showQuickSettingsPopup[4]()
        TestRunner:assertEqual(#shown, 2, "and back")
    end
    TestRunner:assertTrue(rowsOf():find("^Answers: English ▾ / Translations: Dutch ▾ / Dictionary: Dutch ↵T ▾ / ") ~= nil, rowsOf())
    button("^Answer in the Book's Language: Off$").callback()
    TestRunner:assertEqual(store.features.answer_in_book_language, true, "a switch: turned over in place")
end)

TestRunner:test("the answers' list leads to the languages it is made of, and those back to it", function()
    -- one language, as the wizard leaves it
    local names = { "English" }
    local p, store = plugin{ features = { interaction_languages = names } }
    function Lists.buildPrimaryLanguageMenu()
        local items = {}
        for i, name in ipairs(names) do
            items[i] = { text = name, radio = true, checked_func = function() return i == 1 end, callback = function() end }
        end
        return items
    end
    function Lists.buildInteractionLanguagesSubmenu()
        return { { text = "French", checked_func = function() return names[2] ~= nil end, callback = function()
            names[2] = "French"
            store.features.interaction_languages = names
        end } }
    end
    local ok, err = pcall(function()
        Panels.show(p, QS)
        button("^Language: English$").callback()
        TestRunner:assertEqual(listed(p), "Your Languages: English ▾ | ● English")
        pick(p, "Your Languages: English ▾")
        TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Your Languages")
        TestRunner:assertEqual(p.args.showQuickSettingsPopup[3], false, "boxes to tick: it stays until it is closed")
        pick(p, "French")
        TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Answer Language", "closed, the answers' list is back")
        TestRunner:assertEqual(listed(p), "Your Languages: English, French ▾ | ● English | French", "with the new one in it")
        TestRunner:assertEqual(#shown, 0)
        p.args.showQuickSettingsPopup[4]()
        TestRunner:assertEqual(#shown, 1, "and that one leads to the panel")
    end)
    Lists.buildPrimaryLanguageMenu, Lists.buildInteractionLanguagesSubmenu = nil, nil
    if not ok then error(err, 0) end
end)

TestRunner:test("a language of the open book's own: the tile names it, and its list is the book's", function()
    local BookSettings = require("koassistant.books.book_settings")
    local kept_screen, asked = BookSettings.showLanguageConfig, nil
    BookSettings.showLanguageConfig = function(o) asked = o end
    local own = {}
    local p, store = plugin{ book = BOOK, ds = { readSetting = function(_self, key) return own[key] end } }
    local ok, err = pcall(function()
        for _idx, one in ipairs({
            { tile = "Language", row = "Answers", key = BookSettings.KEY_RESPONSE_LANG, for_all = "Answer Language" },
            { tile = "Translate", row = "Translations", key = BookSettings.KEY_TRANSLATION_LANG, for_all = "Translation Language" },
            { tile = "Dictionary", row = "Dictionary", key = BookSettings.KEY_DICTIONARY_LANG, for_all = "Dictionary Language" },
        }) do
            local function look(from, open)
                asked, p.args.showQuickSettingsPopup, shown = nil, nil, {}
                Panels.show(p, QS)
                if from == "row" then hold("^Language: ") end
                button(open).callback()
                return asked, p.args.showQuickSettingsPopup
            end
            -- nothing of its own: the list for all books
            local book, all = look("tile", "^" .. one.tile .. ": English")
            TestRunner:assertTrue(book == nil and all[1] == one.for_all, one.tile)
            own[one.key] = "French"
            for _j, from in ipairs({ "tile", "row" }) do
                local name = from == "tile" and one.tile or one.row
                book, all = look(from, "^" .. name .. ": French %(book%)" .. (from == "row" and " ▾" or "") .. "$")
                TestRunner:assertTrue(all == nil and book ~= nil, name .. " (" .. from .. ")")
                TestRunner:assertEqual(book.only, one.key, "the list of that one alone")
                TestRunner:assertTrue(book.ui == p.ui)
                local n = #shown
                book.on_close()
                TestRunner:assertEqual(#shown, n + 1, "and back to the " .. from)
            end
            own[one.key] = nil
        end
        -- Answer in the Book's Language: the book is answered in its own, which is what the tile shows
        store.features.answer_in_book_language = true
        store.features.interaction_languages = { "English", "German" }
        p.ui.doc_props = { language = "de" }
        asked, shown = nil, {}
        Panels.show(p, QS)
        button("^Language: German %(book%)$").callback()
        TestRunner:assertEqual(asked and asked.only, BookSettings.KEY_RESPONSE_LANG)
        -- the long press has the door to all the book's languages too
        shown = {}
        Panels.show(p, QS)
        hold("^Language: ")
        TestRunner:assertEqual(rowsOf(), "Answers: German (book) ▾ / Translations: English ↵ ▾ / Dictionary: English ↵T ▾"
            .. " / Answer in the Book's Language: On / Language for This Book…" .. FOOT)
        button("^Language for This Book…$").callback()
        TestRunner:assertTrue(asked.only == nil, "the whole screen")
    end)
    BookSettings.showLanguageConfig = kept_screen
    if not ok then error(err, 0) end
end)

local BROWSE = "\u{1F4DC} Chat History / \u{1F4D3} Notebooks / \u{1F4E6} Artifacts"
    .. " / \u{1F5BC}\u{FE0F} Generated Images / \u{1F5C2}\u{FE0F} Groups"

TestRunner:test("Browse…: the lists of what is saved, each by its own tile's name, sign and tap; a long press shows them too", function()
    local p = plugin{ features = { enable_emoji_panel_icons = true } }
    Panels.show(p, QS)
    button("Browse…$").callback()
    TestRunner:assertEqual(top().title, "Browse\nLists of what you have saved.")
    TestRunner:assertEqual(rowsOf(), BROWSE .. " / == / Close")
    button("^Close$").callback()
    for _idx, one in ipairs({ { "Chat History$", "showChatHistory" }, { "Notebooks$", "onKOAssistantBrowseNotebooks" },
        { "Artifacts$", "onKOAssistantBrowseArtifacts" }, { "Generated Images$", "showImageBrowser" },
        { "Groups$", "showBookGroupsManager" } }) do
        Panels.show(p, QS)
        button("Browse…$").callback()
        button(one[1]).callback()
        TestRunner:assertEqual(called(p, one[2]), 1, one[2])
        TestRunner:assertEqual(#shown, 0, one[1] .. " takes the place of both")
    end
    TestRunner:assertEqual(p.args.showChatHistory[1].all_books, true)
    Panels.show(p, QS)
    hold("Browse…$")
    TestRunner:assertEqual(top().title, "Browse\nLists of what you have saved.")
    TestRunner:assertEqual(rowsOf(), BROWSE .. BARE)
end)

TestRunner:test("a row of Browse… has the long press of its tile, which can stand on the panel by itself", function()
    local p = plugin{ book = BOOK }
    Panels.show(p, QS)
    local panel = top()
    button("^Browse…$").callback()
    local browse = top()
    button("^Chat History$").hold_callback()
    TestRunner:assertEqual(#shown, 3, "over the window it stands in")
    TestRunner:assertEqual(top().title, "Chat History (All Books)\nYour saved chats. A tap opens the chats of all books.")
    TestRunner:assertEqual(rowsOf(), "This Book's Chats / General Chats / Starred Chats / == / Add to Quick Settings / Close")
    button("^Close$").callback()
    TestRunner:assertTrue(top() == browse and #shown == 2, "back to the lists")
    -- what opens from it takes the place of all three
    button("^Chat History$").hold_callback()
    button("^Starred Chats$").callback()
    TestRunner:assertEqual(#shown, 0)
    TestRunner:assertEqual(p.args.showChatHistory[1].starred, true)
    -- on the panel
    Panels.show(p, QS)
    panel = top()
    button("^Browse…$").callback()
    button("^Chat History$").hold_callback()
    button("^Add to Quick Settings$").callback()
    TestRunner:assertTrue(kept(p, QS):find(" more_settings chat_history$") ~= nil, kept(p, QS))
    TestRunner:assertEqual(top().text, "Added to Quick Settings")
    TestRunner:assertTrue(#shown == 2 and shown[1] ~= panel and words(shown[1]):find("Chat History", 1, true) ~= nil,
        "the panel again, with it")
    UIManager:close(top())
    button("^Browse…$").callback()
    button("^Chat History$").hold_callback()
    TestRunner:assertTrue(rowsOf():find("Add to", 1, true) == nil, "it is there: " .. rowsOf())
    -- with no panel (a gesture opened the lists) there is none to put it on
    shown = {}
    PanelTiles.run(p, "browse")
    TestRunner:assertEqual(#shown, 1)
    button("^Groups$").hold_callback()
    TestRunner:assertEqual(rowsOf(), "New Group… / == / Close")
end)

TestRunner:test("a gesture for a tile: its list or its window with no panel under it, and a value that changed is said", function()
    local p, store = plugin()
    PanelTiles.run(p, "languages")
    TestRunner:assertEqual(#shown, 0)
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Answer Language")
    store.features.primary_language = "Dutch"
    p.getEffectivePrimaryLanguage = function() return "Dutch" end
    p.args.showQuickSettingsPopup[4]()
    TestRunner:assertEqual(#shown, 1)
    TestRunner:assertEqual(top().text, "Language: Dutch")
    shown = {}
    PanelTiles.run(p, "long_press")
    TestRunner:assertEqual(#shown, 1)
    TestRunner:assertEqual(rowsOf(), SELECTION .. TAP_FOOT)
    button("^Highlight Bypass: Off$").callback()
    p.args.warnIfLongPressBlocks[2]()
    TestRunner:assertTrue(rowsOf():find("Highlight Bypass: On", 1, true) ~= nil, rowsOf())
    button("^Close$").callback()
    TestRunner:assertEqual(#shown, 0, "the window has shown it")
end)

-- ── The rule every tile keeps (panel_tiles.lua's head) ──────────────────────

-- What `run` opens: the plugin's own list or picker, by its method, else the window that
-- stands there then
local function whatOpens(p, run)
    local before = #p.calls
    run()
    for i = before + 1, #p.calls do
        local name = p.calls[i]
        if name:find("^build.*Menu$") or name == "showReasoningQuickPopup" then return name end
    end
    return top() and top().title or "nothing"
end

TestRunner:test("the words on a tile promise what a tap does: a value is turned over or its values listed, dots open a window, a name goes there", function()
    local seen = { switch = 0, choice = 0, group = 0, panel = 0, page = 0 }
    for _idx, open_book in ipairs({ false, BOOK }) do
        for _j, one in ipairs(everyTile(plugin{ book = open_book or nil })) do
            local id, tile = one.id, one.tile
            if open_book or tile.needs ~= "book" then
                local p = plugin{ book = open_book or nil, features = arranged(QS, { id }),
                    answers = { featurePanelRows = false, _inBookGroup = true } }
                local ctx = PanelTiles.context(p, QS)
                ctx.close, ctx.dialog = function() ctx.closed = true end, function() end
                ctx.reopen, ctx.redraw = function() end, function() ctx.drawn = true end
                local words_on_it = PanelTiles.words(tile, ctx)
                local dots = words_on_it:find("…$") ~= nil
                local function first() return top().buttons[top().buttons[1].tabs and 2 or 1][1] end
                if tile.value then
                    TestRunner:assertTrue(not dots and words_on_it:find(tile.name .. ": ", 1, true) == 1, id .. ": " .. words_on_it)
                    TestRunner:assertTrue(not tile.window, id)
                    local opened = whatOpens(p, function() tile.tap(ctx) end)
                    if words_on_it:find(": On") or words_on_it:find(": Off") then
                        seen.switch = seen.switch + 1
                        TestRunner:assertTrue(PanelTiles.words(tile, PanelTiles.context(p, QS)) ~= words_on_it, id .. " is turned over")
                        TestRunner:assertTrue(opened == "nothing" or top().text ~= nil and top().buttons == nil,
                            id .. ": nothing opens but a notice (" .. opened .. ")")
                    else
                        seen.choice = seen.choice + 1
                        TestRunner:assertTrue(ctx.closed and opened ~= "nothing", id .. " lists its values: " .. opened)
                        -- its window's first row opens the same list (or, where the window is a
                        -- Settings page's short panel, one of its rows)
                        shown = {}
                        PanelTiles.hold(tile, ctx)
                        local same = false
                        if tile.panel then
                            for _k = 1, #top().buttons do
                                local row = (top().buttons[_k] or {})[1]
                                if row and row.text:find(" ▾$") and not same then
                                    same = whatOpens(p, row.callback) == opened
                                    shown = {}
                                    PanelTiles.hold(tile, ctx)
                                end
                            end
                        else
                            TestRunner:assertTrue(first().text:find(" ▾$") ~= nil, id .. ": " .. first().text)
                            local by_row = whatOpens(p, first().callback)
                            same = by_row == opened
                            TestRunner:assertEqual(by_row, opened, id .. ": the row opens what a tap opens")
                        end
                        TestRunner:assertTrue(same, id .. ": its window has the list a tap opens")
                    end
                elseif dots then
                    if tile.window then
                        seen.group = seen.group + 1
                        tile.tap(ctx)
                        local tapped = rowsOf()
                        TestRunner:assertTrue(not ctx.closed, id .. ": over the panel")
                        shown = {}
                        PanelTiles.hold(tile, ctx)
                        TestRunner:assertEqual((rowsOf():gsub("Move %+ Remove from Panel / ", "")), tapped,
                            id .. ": a long press adds what is about the tile, and nothing else")
                    else
                        seen.panel = seen.panel + 1
                        TestRunner:assertTrue(tile.panel_id ~= nil or id == "more_settings", id .. ": a panel, or the Settings")
                    end
                else
                    seen.page = seen.page + 1
                    TestRunner:assertTrue(words_on_it:find(": ", 1, true) == nil, id .. ": " .. words_on_it)
                    TestRunner:assertTrue(type(tile.tap) == "function" and not tile.window and not tile.on, id)
                end
            end
        end
    end
    TestRunner:assertTrue(seen.switch >= 14 and seen.choice >= 16 and seen.group >= 4 and seen.panel >= 3 and seen.page >= 20,
        ("switches %d, choices %d, groups %d, panels %d, pages %d"):format(seen.switch, seen.choice, seen.group, seen.panel, seen.page))
end)

-- The open book's settings: `own` = what it holds itself, `from` = what it has from its
-- group or its folder ({ value, layer, source })
local function bookWith(own, from)
    return {
        readSetting = function(self, key) return (self:lookup(key)) end,
        lookup = function(_self, key)
            if own[key] ~= nil then return own[key], "own" end
            local one = from[key]
            if one then return one[1], one[2], one[3] end
        end,
        saveSetting = function(_self, key, value) own[key] = value end,
        delSetting = function(_self, key) own[key] = nil end,
        flush = function() end,
    }
end
-- `run` while that book is the open one
local function withBook(ds, run)
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local resolve = SafeDocSettings.resolve
    SafeDocSettings.resolve = function() return ds end
    local ok, err = pcall(run)
    SafeDocSettings.resolve = resolve
    if not ok then error(err, 0) end
end

TestRunner:test("a switch with a book open: a tap turns over what the tile shows, and opens its window where the book does not say it itself", function()
    local BookSettings = require("koassistant.books.book_settings")
    for _idx, one in ipairs({
        { name = "Web Search", key = BookSettings.KEY_WEB_SEARCH, field = "enable_web_search" },
        { name = "Text Search", key = BookSettings.KEY_TOOLS, field = "enable_book_tools" },
        { name = "Quick Answer", key = BookSettings.KEY_QUICK_ANSWER, field = "quick_answer_default" },
        { name = "Spoiler Protection", key = BookSettings.KEY_SPOILER_FREE, field = "spoiler_free_chat" },
    }) do
        local own, from = { [one.key] = true }, {}
        local ds = bookWith(own, from)
        withBook(ds, function()
            local p, store = plugin{ book = BOOK, ds = ds }
            Panels.show(p, QS)
            button("^" .. one.name .. ": On %(book%)$").callback()
            TestRunner:assertEqual(own[one.key], false, one.name .. ": the book's own")
            TestRunner:assertEqual(store.features[one.field], nil, one.name .. ": the one for all books is left alone")
            TestRunner:assertEqual(#shown, 1, "the panel alone, no notice")
            button("^" .. one.name .. ": Off %(book%)$").callback()
            TestRunner:assertEqual(own[one.key], true)
            -- what the book has from its group or its folder: its window, on the book's tab, says where from
            for _j, layer in ipairs({ "group", "folder" }) do
                own[one.key], from[one.key] = nil, { false, layer, "/books" }
                Panels.show(p, QS)
                button("^" .. one.name .. ": Off %(" .. layer .. "%)$").callback()
                TestRunner:assertEqual(#shown, 2, one.name .. ": its window over the panel")
                TestRunner:assertTrue(rowsOf():find("^%[For this book%] %+ Global / ") ~= nil, rowsOf())
                TestRunner:assertTrue(rowsOf():find("Remove from Panel", 1, true) == nil, "what a tap opens says nothing of the tile's place")
                TestRunner:assertTrue(own[one.key] == nil and store.features[one.field] == nil, "nothing was written")
                -- a pick in it is the book's own
                button("^○ On$").callback()
                TestRunner:assertEqual(own[one.key], true)
                button("^Close$").callback()
                TestRunner:assertEqual(#shown, 1)
                button("^" .. one.name .. ": On %(book%)$")
            end
        end)
    end
end)

TestRunner:test("Spoiler Protection of a finished book: a tap opens the window, which says why", function()
    local own = { summary = { status = "complete" } }
    local ds = bookWith(own, {})
    withBook(ds, function()
        local p, store = plugin{ book = BOOK, ds = ds }
        Panels.show(p, QS)
        button("^Spoiler Protection: Off %(book finished%)$").callback()
        TestRunner:assertTrue(top().title:find("Off here by itself: this book is marked finished. Pick On for this book to keep it on.", 1, true) ~= nil,
            top().title)
        TestRunner:assertTrue(rowsOf():find("^%[For this book%] %+ Global / ● Follow global %(On%) / ○ On %+ ○ Off / ") ~= nil, rowsOf())
        TestRunner:assertEqual(store.features.spoiler_free_chat, nil)
        -- what the line says to pick does it, and the line goes
        button("^○ On$").callback()
        TestRunner:assertTrue(rowsOf():find("● On + ○ Off", 1, true) ~= nil, rowsOf())
        TestRunner:assertTrue(top().title:find("marked finished", 1, true) == nil, top().title)
        button("^Close$").callback()
        TestRunner:assertTrue(button("^Spoiler Protection: On %(book%)$") ~= nil, rowsOf())
    end)
end)

TestRunner:test("Domain: a tap opens the domains alone, for the open book; a pick brings the panel back", function()
    local BookSettings = require("koassistant.books.book_settings")
    -- (never the domain files of whoever runs this in their own plugin folder)
    local DomainLoader = require("koassistant.prompts.domain_loader")
    local load = DomainLoader.load
    DomainLoader.load = function() return {} end
    local own = {}
    local ds = bookWith(own, {})
    withBook(ds, function()
        local p, store = plugin{ book = BOOK, ds = ds,
            features = { custom_domains = { { id = "history", name = "History", context = "Answer as a historian." } } } }
        Panels.show(p, QS)
        button("^Domain: None$").callback()
        TestRunner:assertEqual(#shown, 1, "in the panel's place")
        TestRunner:assertEqual(rowsOf(), "[For this book] + Global / ● Follow global (None) / ○ None / ○ Synthesis / ○ History (custom) / Close",
            "the domains and nothing else")
        button("^○ History %(custom%)$").callback()
        TestRunner:assertEqual(own[BookSettings.KEY_DOMAIN], "history")
        TestRunner:assertEqual(top().title, "Quick Settings")
        button("^Domain: History %(book%)$").callback()
        button("^Global$").callback()
        button("^○ Synthesis$").callback()
        TestRunner:assertEqual(store.features.selected_domain, "synthesis")
        button("^Domain: History %(book%)$")
    end)
    DomainLoader.load = load
end)

TestRunner:test("Type: on no panel as shipped; a tap opens the types, for the open book; the tile says what it is and whose", function()
    local BookSettings = require("koassistant.books.book_settings")
    local p, store = plugin{ features = arranged(QS, { "text_type" }) }
    for _idx, id in ipairs({ QS, QA }) do
        for _j, tile in ipairs(PanelStore.shipped(id)) do TestRunner:assertTrue(tile ~= "text_type", id) end
    end
    -- with no book open: what every text is
    Panels.show(p, QS)
    button("^Type: Automatic$").callback()
    TestRunner:assertEqual(#shown, 1, "in the panel's place")
    TestRunner:assertTrue(rowsOf():find("For this book", 1, true) == nil, rowsOf())
    button("^○ Article$").callback()
    TestRunner:assertEqual(store.features.work_type, "article")
    button("^Type: Article$")
    -- with one: the book's own
    local own = {}
    local ds = bookWith(own, {})
    withBook(ds, function()
        p, store = plugin{ book = BOOK, ds = ds, features = arranged(QS, { "text_type" }) }
        store.features.work_type = "article"
        store.features.enable_emoji_panel_icons = true
        Panels.show(p, QS)
        TestRunner:assertTrue(words():find("📰 Type: Article", 1, true) ~= nil, words())
        button("Type: Article$").callback()
        TestRunner:assertTrue(rowsOf():find("^%[For this book%] %+ Global / ● Follow global %(Article%)") ~= nil, rowsOf())
        button("^○ Paper$").callback()
        TestRunner:assertEqual(own[BookSettings.KEY_TYPE], "paper")
        TestRunner:assertEqual(store.features.work_type, "article", "the one for all books stays")
        TestRunner:assertEqual(top().title, "Quick Settings")
        TestRunner:assertTrue(words():find("🔬 Type: Paper (book)", 1, true) ~= nil, words())
        -- a long press: the Domain tile's window with the Type first
        hold("Type: Paper")
        TestRunner:assertEqual(rowsOf(), "[For this book] + Global / Type: Paper ▾ / Domain: Follow global (None) ▾"
            .. " / Background: not set ▾" .. FOOT)
        -- a book that nobody gave a Type and whose file says what it is
        own[BookSettings.KEY_TYPE], store.features.work_type = nil, nil
        own.doc_props = { identifiers = "isbn:9780141439518" }
        shown = {}
        Panels.show(p, QS)
        TestRunner:assertTrue(words():find("📖 Type: Automatic (Book)", 1, true) ~= nil, words())
    end)
end)

-- ── A panel under a window that came by itself ──────────────────────────────

TestRunner:test("the panel under the Setup Wizard: drawn again when that is over, and never two of them", function()
    local p, store = plugin{ book = BOOK }
    local closed = 0
    Panels.show(p, QA, function() closed = closed + 1 end)
    local first = top()
    TestRunner:assertTrue(words():find("\u{1F4D3} Notebook", 1, true) == nil, words())
    store.features.enable_emoji_panel_icons = true
    Panels.refresh()
    TestRunner:assertTrue(top() ~= first and #shown == 1, "drawn again, once")
    TestRunner:assertTrue(words():find("\u{1F4D3} Notebook", 1, true) ~= nil, words())
    TestRunner:assertEqual(closed, 0, "the reader has not closed it")
    -- the setup's last window can open Quick Settings over it
    Panels.show(p, QS)
    TestRunner:assertEqual(#shown, 1, "in its place")
    TestRunner:assertEqual(top().title, "Quick Settings")
    top():onClose()
    TestRunner:assertEqual(#shown, 0)
    Panels.refresh()
    TestRunner:assertEqual(#shown, 0, "none open: none comes")
end)

TestRunner:test("an action: a tap runs it, a long press opens its own window with that panel's place", function()
    local ActionHold = require("koassistant.ui.action_hold")
    local kept_show, held = ActionHold.show, nil
    ActionHold.show = function(_plugin, action, opts) held = { action = action, opts = opts } end
    local p = plugin{ book = BOOK }
    Panels.show(p, QA)
    button("^Recap").callback()
    TestRunner:assertEqual(p.args.executeBookLevelAction[1], "recap")
    TestRunner:assertEqual(#shown, 0)
    Panels.show(p, QA)
    button("^Recap").hold_callback()
    ActionHold.show = kept_show
    TestRunner:assertEqual(held.action.id, "recap")
    TestRunner:assertEqual(held.opts.surface, "panel")
    TestRunner:assertEqual(held.opts.ctx.panel .. " " .. held.opts.ctx.tile, QA .. " action:recap", "which of the two it is on")
    TestRunner:assertEqual(#shown, 1, "the panel stays under it")
    held.opts.run("variant", "label", true)
    TestRunner:assertEqual(table.concat({ p.args.executeBookLevelAction[1], p.args.executeBookLevelAction[2],
        p.args.executeBookLevelAction[3], tostring(p.args.executeBookLevelAction[4]) }, " "), "recap variant label true")
    TestRunner:assertEqual(#shown, 0)
    -- it is moved as every other tile is
    Panels.show(p, QA)
    ActionHold.show = function(_plugin, action, opts) held = { action = action, opts = opts } end
    hold("^Recap")
    ActionHold.show = kept_show
    held.opts.move()
    TestRunner:assertEqual(top().title, "Tap a new position")
    TestRunner:assertEqual(#shown, 1, "in the panel's place")
    button("^X%-Ray").callback()
    button("^Done$").callback()
    TestRunner:assertTrue(kept(p, QA):find("^action:recap action:xray ") ~= nil, kept(p, QA))
end)

-- ── A new place on the panel, and off it ────────────────────────────────────

local FEW = { "general_chat", "manage_actions", "chat_history", "book_groups", "library_actions" }

-- How the panel ends while a tile is moved
local MOVING = " / == / Cancel + To the End + Done"

TestRunner:test("Move: a tap on another tile shows the panel with the tile there, as often as wanted; Done keeps it", function()
    local p = plugin{ features = arranged(QS, FEW) }
    local before = table.concat(FEW, " ")
    local closed = 0
    Panels.show(p, QS, function() closed = closed + 1 end)
    hold("^Groups$")
    button("^Move$").callback()
    TestRunner:assertEqual(#shown, 1, "one panel, and no window over it")
    TestRunner:assertEqual(top().title, "Tap a new position")
    TestRunner:assertTrue(top().left_icon_tap_callback == nil, "no gear meanwhile")
    TestRunner:assertEqual(rowsOf(), "General Chat/Action + Manage Actions / Chat History + Groups / Library Chat/Action" .. MOVING)
    local function marked()
        local out = {}
        for _idx, b in ipairs(buttons()) do
            if b.background ~= nil then out[#out + 1] = b.text .. (b.font_bold and "" or " (not bold)") end
        end
        return table.concat(out, ", ")
    end
    TestRunner:assertEqual(marked(), "Groups", "the one that moves is marked, and no other")
    TestRunner:assertTrue(button("^Manage Actions$").hold_callback == nil, "a long press asks nothing now")
    button("^Groups$").callback()
    TestRunner:assertEqual(#shown, 1, "a tap on itself does nothing")
    -- where it would stand is shown, and nothing is kept yet
    button("^Manage Actions$").callback()
    TestRunner:assertEqual(#shown, 1)
    TestRunner:assertEqual(top().title, "Tap a new position")
    TestRunner:assertEqual(rowsOf(), "General Chat/Action + Groups / Manage Actions + Chat History / Library Chat/Action" .. MOVING)
    TestRunner:assertEqual(marked(), "Groups")
    TestRunner:assertEqual(kept(p, QS), before)
    button("^To the End$").callback()
    TestRunner:assertEqual(rowsOf(), "General Chat/Action + Manage Actions / Chat History + Library Chat/Action / Groups" .. MOVING)
    button("^General Chat/Action$").callback()
    TestRunner:assertEqual(rowsOf(), "Groups + General Chat/Action / Manage Actions + Chat History / Library Chat/Action" .. MOVING)
    TestRunner:assertEqual(kept(p, QS), before)
    button("^Done$").callback()
    TestRunner:assertEqual(top().title, "Quick Settings")
    TestRunner:assertEqual(rowsOf(), "Groups + General Chat/Action / Manage Actions + Chat History / Library Chat/Action")
    TestRunner:assertEqual(kept(p, QS), "book_groups general_chat manage_actions chat_history library_actions")
    -- one that stood before the other gets its place too
    hold("^Groups$")
    button("^Move$").callback()
    button("^Chat History$").callback()
    button("^Done$").callback()
    TestRunner:assertEqual(kept(p, QS), "general_chat manage_actions chat_history book_groups library_actions")
    TestRunner:assertEqual(#shown, 1)
    TestRunner:assertEqual(closed, 0, "nobody was told that the panel closed")
    top():onClose()
    TestRunner:assertEqual(closed, 1, "and the one that is back knows who to tell")
end)

TestRunner:test("Move given up: Cancel and X leave the panel as it was, and Done with nothing tapped writes nothing", function()
    local p, store = plugin()
    for _idx, way in ipairs({ "^Cancel$", "X", "^Done$" }) do
        Panels.show(p, QS)
        local as_it_was = rowsOf()
        hold("^Web Search: ")
        button("^Move$").callback()
        if way ~= "^Done$" then
            button("^Behavior: ").callback()
            TestRunner:assertTrue(rowsOf():find("^Model: [^/]+ / Web Search: Off %+ Behavior: ") ~= nil, rowsOf())
        end
        if way == "X" then top():onClose() else button(way).callback() end
        TestRunner:assertEqual(top().title, "Quick Settings", way)
        TestRunner:assertEqual(#shown, 1, way)
        TestRunner:assertEqual(rowsOf(), as_it_was, way)
        TestRunner:assertTrue(store.features.panels == nil, way .. ": a panel nobody arranged stays one, and takes what a release adds")
    end
end)

TestRunner:test("a separator: the panel asks for the tile under it, and shows it there", function()
    local p = plugin{ features = arranged(QS, FEW) }
    Panels.show(p, QS, nil, "line:1")
    TestRunner:assertEqual(top().title, "Tap the tile under the separator")
    TestRunner:assertEqual(rowsOf():match(" / == / (.*)$"), "Cancel + Done", "at the end one would not show")
    button("^Library Chat/Action$").callback()
    TestRunner:assertEqual(rowsOf(), "General Chat/Action + Manage Actions / Chat History + Groups / == / Library Chat/Action / == / Cancel + Done")
    button("^Chat History$").callback()
    TestRunner:assertEqual(rowsOf(), "General Chat/Action + Manage Actions / == / Chat History + Groups / Library Chat/Action / == / Cancel + Done")
    TestRunner:assertEqual(kept(p, QS), table.concat(FEW, " "))
    button("^Done$").callback()
    TestRunner:assertEqual(kept(p, QS), "general_chat manage_actions line:1 chat_history book_groups library_actions")
    TestRunner:assertEqual(rowsOf(), "General Chat/Action + Manage Actions / == / Chat History + Groups / Library Chat/Action")
end)

TestRunner:test("Remove from Panel: it is gone from this one alone, and a line says so", function()
    local p = plugin{ features = arranged(QS, FEW) }
    Panels.show(p, QS)
    hold("^Groups$")
    button("^Remove from Panel$").callback()
    TestRunner:assertEqual(kept(p, QS), "general_chat manage_actions chat_history library_actions")
    TestRunner:assertEqual(top().text, "Removed from Quick Settings")
    TestRunner:assertEqual(shown[1].title, "Quick Settings", "the panel under it, drawn again")
    TestRunner:assertTrue(words(shown[1]):find("Groups", 1, true) == nil)
    TestRunner:assertEqual(#shown, 2)
end)

-- ── Any setting, and any action, on either panel ────────────────────────────

TestRunner:test("a switch of the Settings menu as a tile: its name and value, a tap turns it over, a long press explains it", function()
    local p, store = plugin{ features = arranged(QA, { "setting:show_debug_in_chat", "ai_quick_settings" }) }
    Panels.show(p, QA)
    local name = require("koassistant.ui.settings_schema"):getItemById("show_debug_in_chat").text
    TestRunner:assertEqual(words(), name .. ": Off | Quick Settings…", "the menu's own name")
    button(": Off$").callback()
    TestRunner:assertEqual(store.features.show_debug_in_chat, true)
    TestRunner:assertEqual(words(), name .. ": On | Quick Settings…", "drawn again in place")
    TestRunner:assertEqual(#shown, 1)
    hold(": On$")
    TestRunner:assertEqual(rowsOf(), "● On + ○ Off" .. FOOT)
    TestRunner:assertTrue(top().title:find("^" .. name .. "\n.") ~= nil, top().title)
    button("^All Settings…$").callback()
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "debug_settings", "the page it is on")
end)

TestRunner:test("a list and a number of the Settings menu as tiles: the list opens in the panel's place, the number over it", function()
    local p, store = plugin{ features = arranged(QA, { "setting:chat_window_size", "setting:quiz_question_count" }) }
    Panels.show(p, QA)
    TestRunner:assertTrue(words():find("^Window Size: .- | Question Count: %d+$") ~= nil, words())
    button("^Window Size: ").callback()
    TestRunner:assertEqual(#shown, 0)
    local asked = p.args.showQuickSettingsPopup
    TestRunner:assertEqual(asked[1], "Window Size")
    TestRunner:assertTrue(#asked[2] >= 2, "its choices")
    asked[2][#asked[2]].callback()
    asked[4]()
    TestRunner:assertEqual(top().title, "Quick Actions", "every exit of the list shows the panel again")
    TestRunner:assertTrue(words():find("^Window Size: " .. asked[2][#asked[2]].text, 1) ~= nil, words())
    button("^Question Count: ").callback()
    TestRunner:assertEqual(#shown, 2, "its picker stands over the panel")
    local spin = top()
    spin.value = 12
    spin.callback(spin)
    UIManager:close(spin)
    TestRunner:assertEqual(store.features.quiz_question_count, 12)
    TestRunner:assertEqual(#shown, 1)
    TestRunner:assertTrue(words():find("Question Count: 12$") ~= nil, words())
end)

TestRunner:test("a setting that does nothing until another is on: grey, and its long press names that one", function()
    local tiles = arranged(QA, { "setting:stream_poll_interval", "setting:enable_streaming" })
    tiles.enable_streaming = false
    local p, store = plugin{ features = tiles }
    Panels.show(p, QA)
    TestRunner:assertEqual(button("^Stream Poll Interval").enabled, false)
    TestRunner:assertTrue(button("^Stream Poll Interval").allow_hold_when_disabled, "it can be held all the same")
    hold("^Stream Poll Interval")
    TestRunner:assertTrue(top().title:find("Turn on Enable Streaming first.", 1, true) ~= nil, top().title)
    button("^Close$").callback()
    button("^Enable Streaming: Off$").callback()
    TestRunner:assertEqual(store.features.enable_streaming, true)
    TestRunner:assertEqual(button("^Stream Poll Interval").enabled, true)
    hold("^Stream Poll Interval")
    TestRunner:assertTrue(top().title:find("first.", 1, true) == nil, top().title)
end)

-- Every value of the Settings menu, as a tile: what a reader meets on the panel
-- and behind a long press, for each of them
TestRunner:test("every setting there is makes a whole tile: a name, words, a tap, one sentence, its page", function()
    local p = plugin{ book = BOOK, answers = { featurePanelRows = false } }
    local seen, bad, names = 0, {}, {}
    local function walk(page)
        for _idx, row in ipairs(PanelTiles.settingsPage(p, page).rows) do
            if row.page then
                TestRunner:assertTrue(#row.name > 0 and #row.holds > 0, "a page with its name and what it holds")
                walk(row.page)
            else
                local tile = row.tile
                if not names[tile.id] then
                    seen = seen + 1
                    local whole = PanelTiles.nameOf(tile)
                    names[tile.id] = whole
                    local ctx = PanelTiles.context(p, QA)
                    if type(whole) ~= "string" or whole == "" then bad[#bad + 1] = tile.id .. ": no name" end
                    if type(tile.tap) ~= "function" then bad[#bad + 1] = tile.id .. ": no tap" end
                    if PanelTiles.words(tile, ctx):find("nil", 1, true) then bad[#bad + 1] = tile.id .. ": " .. PanelTiles.words(tile, ctx) end
                    local about = tile.about or ""
                    if #about < 10 or #about > 300 then bad[#bad + 1] = tile.id .. ": sentence of " .. #about .. " (" .. about .. ")" end
                    if about:find("\226\128\148", 1, true) then bad[#bad + 1] = tile.id .. ": an em dash" end
                    local settings = tile.panel or tile.settings
                    if not settings then bad[#bad + 1] = tile.id .. ": no page" end
                end
            end
        end
    end
    walk()
    TestRunner:assertEqual(table.concat(bad, "; "), "")
    TestRunner:assertTrue(seen >= 180, "settings walked: " .. seen)
    -- no two of them read alike in a list
    local by_name, twice = {}, {}
    for id, name in pairs(names) do
        if by_name[name] then twice[#twice + 1] = name .. " (" .. by_name[name] .. ", " .. id .. ")" end
        by_name[name] = id
    end
    TestRunner:assertEqual(table.concat(twice, "; "), "", "two settings of one name")
    -- told apart by the page
    TestRunner:assertEqual(names["setting:web_search_effort"] .. " | " .. names["setting:tool_lookup_effort"],
        "Search Depth (Web Search) | Search Depth (Text Search)")
    TestRunner:assertEqual(names["setting:show_koa_suffix_in_highlight"], "(KOA) Mark (Highlight Menu)")
    TestRunner:assertEqual(names["setting:enable_streaming"], "Enable Streaming", "its page is in its name")
    -- in few enough words for a tile: a page with a long name has a shorter one
    TestRunner:assertEqual(names["setting:enable_book_text_extraction"] .. " | " .. names["setting:trusted_book_text"]
        .. " | " .. names["setting:dictionary_note_content"] .. " | " .. names["setting:note_content"],
        "Book text (Privacy & Data) | Book text (Trusted Providers) | Note Content (Dictionary) | Note Content (Chats)")
    for id, name in pairs(names) do
        TestRunner:assertTrue(#name <= 48, id .. ": " .. name)
        TestRunner:assertTrue(select(2, name:gsub("%(", "")) == select(2, name:gsub("%)", "")), "a bracket left open: " .. name)
    end
end)

-- ── KOReader's own functions as tiles ───────────────────────────────────────

local function own(id, value) return PanelStore.functionEntry(id, value == nil and true or value) end
-- (the windows KOReader has open, from the bottom)
local function windows(...)
    UIManager._window_stack = {}
    for i, widget in ipairs({ ... }) do UIManager._window_stack[i] = { widget = widget } end
end

TestRunner:test("KOReader's own functions stand on a panel with KOReader's words, each where it can do something", function()
    local function shows(p)
        Panels.show(p, QS)
        return words()
    end
    local features = arranged(QS, { own("night_mode"), own("set_night_mode", false), own("toc"), own("folder_up"),
        own("file_search"), own("h_page_margins", { 10, 10 }), own("toggle_reflow"), own("toggle_wifi"), own("profile_exec_gone") })
    local p = plugin{ book = BOOK, features = features }
    TestRunner:assertEqual(shows(p), "Toggle night mode | Set night mode: off | Table of contents | File search | L/R Margins: 10 / 10")
    p.ui.paging = {}
    TestRunner:assertEqual(shows(p), "Toggle night mode | Set night mode: off | Table of contents | File search | Toggle reflow", "in a PDF")
    TestRunner:assertEqual(shows(plugin{ features = features }),
        "Toggle night mode | Set night mode: off | Folder up | File search", "in the file browser")
    TestRunner:assertEqual(#PanelStore.tiles(p.settings.data.features, QS), 9,
        "one this device has not, and a profile that is gone, stay in the list")
    TestRunner:assertEqual(PanelTiles.get(p, own("profile_exec_gone")), nil)
    TestRunner:assertEqual(PanelTiles.kindOf(PanelTiles.get(p, own("toc"))), "KOReader")
end)

TestRunner:test("a tap on one: the panel closes, then KOReader does it; under a page of ours it cannot, and a line says so", function()
    local p = plugin{ book = BOOK, features = arranged(QS, { own("set_night_mode", false), own("toc") }) }
    dispatcher.executed = {}
    Panels.show(p, QS, function() error("the reader has not closed it") end)
    windows(p.ui)
    button("^Set night mode").callback()
    TestRunner:assertEqual(#shown, 0, "the panel is gone")
    TestRunner:assertEqual(#dispatcher.executed .. " " .. tostring(dispatcher.executed[1].set_night_mode), "1 false")
    Panels.show(p, QS)
    windows(p.ui, { name = "Chat History" })
    button("^Table of contents$").callback()
    TestRunner:assertEqual(#dispatcher.executed, 1, "nothing was run")
    TestRunner:assertTrue(top().text:find("^KOReader's own functions work over a book or the file browser") ~= nil, top().text)
end)

TestRunner:test("a long press on one: its sentence, another value where it has one, and no gesture: KOReader gives it that", function()
    Device.isTouchDevice = function() return true end
    local ok, err = pcall(function()
        local p, store = plugin{ book = BOOK, features = arranged(QS, { own("toc"), own("set_night_mode", true), own("set_frontlight", 7) }) }
        dispatcher.boxes = {}
        Panels.show(p, QS)
        button("^Table of contents$").hold_callback()
        TestRunner:assertEqual(top().title:match("^[^\n]*"), "Table of contents")
        TestRunner:assertTrue(top().title:find("One of KOReader's functions, or another plugin's.", 1, true) ~= nil, top().title)
        TestRunner:assertEqual(words(), "Move | Remove from Panel | Close")
        button("^Close$").callback()
        -- a list of values takes the panel's place
        button("^Set night mode: on$").hold_callback()
        TestRunner:assertEqual(words(), "Another Value… | Move | Remove from Panel | Close")
        button("^Another Value…$").callback()
        TestRunner:assertEqual(#shown, 0, "the window and the panel are gone")
        TestRunner:assertEqual(p.args.showQuickSettingsPopup[1] .. ": " .. listed(p), "Set night mode: ● on | off")
        pick(p, "off")
        TestRunner:assertEqual(kept(p, QS), "koreader:toc=true koreader:set_night_mode=false koreader:set_frontlight=7", "in the same place")
        TestRunner:assertEqual(words(), "Table of contents | Set night mode: off | Set frontlight brightness: 7", "the panel again")
        -- a number is asked in KOReader's box, over the window
        button("^Set frontlight").hold_callback()
        button("^Another Value…$").callback()
        TestRunner:assertEqual(dispatcher.boxes[1].now, 7)
        TestRunner:assertEqual(words(), "Another Value… | Move | Remove from Panel | Close", "at its Cancel the window is still there")
        dispatcher.boxes[1].ok(12)
        TestRunner:assertEqual(words(), "Table of contents | Set night mode: off | Set frontlight brightness: 12")
        TestRunner:assertEqual(#shown, 1, "the panel alone")
        -- and off the panel
        button("^Table of contents$").hold_callback()
        button("^Remove from Panel$").callback()
        TestRunner:assertEqual(kept(p, QS), "koreader:set_night_mode=false koreader:set_frontlight=12")
        TestRunner:assertEqual(store.features.panels[1].tiles[1].run.set_night_mode, false)
    end)
    Device.isTouchDevice = function() return false end
    if not ok then error(err, 0) end
end)

TestRunner:test("main.lua's two names are doors to the one way", function()
    local main = read("main.lua")
    TestRunner:assertTrue(main:find('require("koassistant.ui.panels").show(self, "quick_settings", on_close_callback)', 1, true) ~= nil)
    TestRunner:assertTrue(main:find('require("koassistant.ui.panels").show(self, "quick_actions")', 1, true) ~= nil)
end)

UIManager.show, UIManager.close, UIManager.nextTick, UIManager.setDirty = real.show, real.close, real.tick, real.dirty
UIManager._window_stack = real.windows
Panels.Window.new = real.new
ActionCache.getAvailableArtifactsWithPinned = real.results
Device.isTouchDevice = kept_touch
_G.G_reader_settings = kept_reader_settings
for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") and not loaded_before[name] then package.loaded[name] = nil end
end
for name, module in pairs(kept_modules) do package.loaded[name] = module or nil end

return TestRunner:summary()
