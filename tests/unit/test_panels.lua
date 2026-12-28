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
        .. cut("buildHighlightBypassActionMenu") .. cut("buildDictionaryBypassActionMenu"), "=main.lua (cut)"))(
        Lists, ActionService, UIManager, require("ui/widget/notification"), require("ffi/util").template,
        require("koassistant.core.gettext"))
end

-- A plugin whose methods are recorded: `calls` holds what was asked, in order.
-- `answers` = what a method gives back
local function plugin(o)
    o = o or {}
    shown, koreader = {}, o.koreader or {}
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
            if Lists[name] then return Lists[name](p) end
            if name:find("^build.*Menu$") or name == "quickLanguageItems" then return {} end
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
        "action:xray action:recap action:book_info action:summarize_full_document action:main_points action:analyze_highlights "
        .. "action:extract_insights action:key_arguments action:discussion_questions action:quiz "
        .. "action:suggest_from_library translate_page select_from_page line:1 new_book_chat continue_last_chat general_chat "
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
    TestRunner:assertEqual(words(), "Continue Last Chat | General Chat/Action | Quick Settings…")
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

TestRunner:test("the words on a tile: name and value, a sign before them, and the three that need no name beside theirs", function()
    -- (the ones that Quick Settings shipped with before, and that can stand on any panel)
    local function shows(features, answers)
        features.panels = arranged(QS, { "provider", "model", "behavior", "domain", "h_bypass", "d_bypass", "language",
            "translation_language", "dictionary_language", "web_search" }).panels
        Panels.show(plugin{ features = features, answers = answers }, QS)
    end
    shows({ selected_behavior = "claude_style_full" })
    TestRunner:assertTrue(words():find("^Provider: Anthropic | Model: claude%-sonnet%-5%-6 | Behavior: ") ~= nil, words())
    TestRunner:assertTrue(words():find("| Domain: None |", 1, true) ~= nil, words())
    TestRunner:assertTrue(words():find("| H.Bypass: Off | D.Bypass: Off |", 1, true) ~= nil, words())
    TestRunner:assertTrue(words():find("| Answer Language: English | Translate: English ↵ | Dictionary: English ↵T |", 1, true) ~= nil, words())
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
    -- the three that lead to a window of their own say so, or say the value most ask about
    -- (no language set, and none known from KOReader's: the AI is told English)
    Panels.show(plugin{ answers = { getEffectivePrimaryLanguage = false } }, QS)
    TestRunner:assertTrue(words():find("| Language: English | Dictionary: English ↵T | Translate: English ↵ | D.Bypass: Off | H.Bypass: Off "
        .. "| Text Selection: Default | Privacy & Data |", 1, true) ~= nil and words():find("| Browse… |", 1, true) ~= nil, words())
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

TestRunner:test("Chat History is every book's in Quick Settings and the open book's in Quick Actions", function()
    local p = plugin{ book = BOOK, features = arranged(QS, { "chat_history" }) }
    Panels.show(p, QS)
    button("^Chat History$").callback()
    TestRunner:assertEqual(p.args.showChatHistory[1].all_books, true)
    Panels.show(p, QA)
    button("^Chat History$").callback()
    TestRunner:assertEqual(called(p, "onKOAssistantChatHistory"), 1)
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
                -- (one of them says what is so now in its sentence's place)
                TestRunner:assertEqual(w.title, (tile.title or tile.name) .. "\n" .. (tile.now and tile.now() or tile.about), id)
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
    TestRunner:assertEqual(rowsOf(), "Provider: Anthropic ▾ / Reasoning: Default ▾ / Test Model / Providers & Keys…" .. FOOT)
    button("^Provider: ").callback()
    TestRunner:assertEqual(#shown, 1, "the panel alone under the list")
    TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], "Provider")
    p.args.showQuickSettingsPopup[4]()
    TestRunner:assertEqual(#shown, 2, "the window is back")
    button("^Reasoning: ").callback()
    p.args.showReasoningQuickPopup[1]()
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
end)

TestRunner:test("a long press on Provider: the page of the one in use, and the page with them all", function()
    local p = plugin{ features = arranged(QS, { "provider" }), answers = { getProviderDisplayName = "Anthropic", getCurrentProvider = "anthropic" } }
    Panels.show(p, QS)
    hold("^Provider: ")
    TestRunner:assertEqual(rowsOf(), "Anthropic Settings… / Providers & Keys…" .. FOOT)
    button("^Anthropic Settings…$").callback()
    TestRunner:assertEqual(#shown, 0, "it opens in the place of both")
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "koassistant_provider:anthropic")
    p.args.onKOAssistantSettings[2]()
    hold("^Provider: ")
    button("^Providers & Keys…$").callback()
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "api_keys")
end)

TestRunner:test("a long press on Reasoning: how much for every model, and this one's own", function()
    local p, store = plugin()
    Panels.show(p, QS)
    hold("^Reasoning: ")
    TestRunner:assertEqual(rowsOf(), "○ Minimal + ● Default + ○ Maximum / This Model: Follow global (Default) ▾" .. FOOT)
    button("Maximum$").callback()
    TestRunner:assertEqual(store.features.reasoning_prefs.stance, "maximum")
    TestRunner:assertTrue(rowsOf():find("^○ Minimal %+ ○ Default %+ ● Maximum / This Model: Follow global %(.-%) ▾") ~= nil, rowsOf())
    button("^This Model: ").callback()
    TestRunner:assertEqual(p.args.showReasoningQuickPopup[4], "model", "its picker, on this model")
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
    open("^Chat History$", "^General Chats$")
    TestRunner:assertEqual(p.args.showChatHistoryForFile[1], "__GENERAL_CHATS__")
    open("^Chat History$", "^Starred Chats$")
    TestRunner:assertEqual(p.args.showChatHistory[1].starred, true)
    open("^Notebooks$", "^This Book's Notebook$")
    TestRunner:assertEqual(called(p, "onKOAssistantNotebook"), 1)
    open("^Artifacts$", "^Generated Images$")
    TestRunner:assertEqual(called(p, "showImageBrowser"), 1)
    open("^Continue Last Chat$", "^Last Saved Chat$")
    TestRunner:assertEqual(called(p, "onKOAssistantContinueLast"), 1)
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

-- ── A tile with a window of its own: the three that stand for several ───────

-- How the window that a tap opens ends
local TAP_FOOT = " / == / All Settings… + Close"

-- The window of Text Selection as shipped, up to its foot
local SELECTION = "Dictionary Bypass: Off + Quick Define ▾ / Highlight Bypass: Off + Translate ▾"
    .. " / KOReader's Dictionary in the Popup: Off / Select from Page on Long-Press: Off ▾ / Short Selections as a Word: Off ▾"
local SHIPPED_SELECTION = "Default: KOReader's dictionary for a single word, its highlight menu for more."
    .. " A bypass runs an action at once instead."

-- The panel with the window of its tile over it
local function openSelection(o)
    local p, store = plugin(o)
    Panels.show(p, QS)
    button("^Text Selection: ").callback()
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
    hold("^Text Selection: Default$")
    TestRunner:assertEqual(rowsOf(), SELECTION .. FOOT)
    button("^All Settings…$").callback()
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "highlight_settings")
    TestRunner:assertEqual(#shown, 0)
end)

TestRunner:test("a bypass in that window: a switch that keeps its action, and the tile says that one is on", function()
    for _idx, one in ipairs({
        { kind = "dictionary", row = "Dictionary Bypass", sync = "syncDictionaryBypass", ships = "Quick Define", list = "buildDictionaryBypassActionMenu" },
        { kind = "highlight", row = "Highlight Bypass", sync = "syncHighlightBypass", ships = "Translate", list = "buildHighlightBypassActionMenu" },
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
        pick(p, "Explain")
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_action"], "explain")
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_enabled"], true)
        TestRunner:assertTrue(rowsOf():find(one.row .. ": On + Explain ▾", 1, true) ~= nil, rowsOf())
        button("^Close$").callback()
        UIManager:close(shown[1].buttons and shown[2] or shown[1]) -- (the notice that names the action)
        TestRunner:assertEqual(#shown, 1, "the panel, drawn again")
        -- off again: the action is still the reader's
        button("^Text Selection: Bypass$").callback()
        button("^" .. one.row .. ": On$").callback()
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_enabled"], false)
        TestRunner:assertEqual(store.features[one.kind .. "_bypass_action"], "explain")
        TestRunner:assertTrue(rowsOf():find(one.row .. ": Off + Explain ▾", 1, true) ~= nil, rowsOf())
        button("^Close$").callback()
        button("^Text Selection: Default$")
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
        "KOReader is set to its dictionary for a single word and to \"Select and highlight\" for more. A bypass runs an action at once instead.")
    TestRunner:assertEqual(says{ highlight_action_on_single_word = true },
        "KOReader is set to \"Ask with popup dialog\", for a single word too. A bypass runs an action at once instead.")
    -- the one choice that stops every long press, a single word's too
    local on = { dictionary_bypass_enabled = true, dictionary_bypass_action = "explain" }
    for _idx, single_word in ipairs({ false, true }) do
        TestRunner:assertEqual(says({ default_highlight_action = "nothing", highlight_action_on_single_word = single_word }, on,
            { _longPressBlocks = true }), "KOReader is set to \"Do nothing\" on a long press: no text is selected, and no bypass runs.")
    end
    TestRunner:assertTrue(rowsOf():find("^Dictionary Bypass: On %+ Explain ▾ / Highlight Bypass: Off %+ ") ~= nil, rowsOf())
    button("^Close$").callback()
    button("^Text Selection: Bypass %(not running%)$")
end)

TestRunner:test("Select from Page on Long-Press: this book's own where the open one has pages, for all books elsewhere", function()
    local BookSettings = require("koassistant.books.book_settings")
    local PageHold = require("koassistant.ui.page_hold")
    local kept_picker, asked = BookSettings.showPageHoldPicker, nil
    BookSettings.showPageHoldPicker = function(o) asked = o end
    local p, store = openSelection{ book = BOOK }
    button("^Select from Page on Long%-Press: Off ▾$").callback()
    TestRunner:assertTrue(asked.plugin == p and asked.ui == nil, "an EPUB has pages of text: for all books alone")
    store.features.page_hold = PageHold.CHOICES[2].value
    asked.on_close()
    TestRunner:assertTrue(rowsOf():find(" / Select from Page on Long-Press: " .. PageHold.CHOICES[2].label .. " ▾ / ", 1, true) ~= nil,
        rowsOf())
    -- a PDF
    p = plugin{ book = "/books/a scan.pdf" }
    p.ui.document.info = { has_pages = true }
    p.ui.paging = {}
    Panels.show(p, QS)
    button("^Text Selection: ").callback()
    button("^Select from Page on Long%-Press: ").callback()
    BookSettings.showPageHoldPicker = kept_picker
    TestRunner:assertTrue(asked.ui == p.ui, "this book beside all books")
end)

TestRunner:test("Language: one tile for the three, each with its list; the settings of two of them one tap away", function()
    local p, store = plugin()
    Panels.show(p, QS)
    button("^Language: English$").callback()
    TestRunner:assertEqual(top().title, "Language\nThe languages the AI writes in.")
    TestRunner:assertEqual(rowsOf(), "Answers: English ▾ / Translations: English ▾ / Dictionary: English ▾"
        .. " / == / Translate Settings… + Dictionary Settings… / All Settings… + Close")
    for _idx, one in ipairs({ { "^Answers: ", "Primary Language", "quickLanguageItems" },
        { "^Translations: ", "Translation Language", "buildTranslationLanguageMenu" },
        { "^Dictionary: ", "Dictionary Language", "buildDictionaryLanguageMenu" } }) do
        button(one[1]).callback()
        TestRunner:assertEqual(p.args.showQuickSettingsPopup[1], one[2])
        TestRunner:assertEqual(called(p, one[3]), 1, one[3])
        TestRunner:assertEqual(#shown, 1, "in the window's place")
        -- (what a pick in the second one does; the dictionary follows it)
        if one[2] == "Translation Language" then
            store.features.translation_language, store.features.translation_use_primary = "Dutch", false
        end
        p.args.showQuickSettingsPopup[4]()
        TestRunner:assertEqual(#shown, 2, "and back")
    end
    TestRunner:assertTrue(rowsOf():find("^Answers: English ▾ / Translations: Dutch ▾ / Dictionary: Dutch ▾ / ") ~= nil, rowsOf())
    button("^Dictionary Settings…$").callback()
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "dictionary_settings")
    TestRunner:assertEqual(#shown, 0, "a whole page takes the place of both")
    p.args.onKOAssistantSettings[2]()
    TestRunner:assertEqual(top().title, "Quick Settings")
    button("^Language: ").callback()
    button("^Translate Settings…$").callback()
    TestRunner:assertEqual(p.args.onKOAssistantSettings[1], "translate_settings")
    -- with a book open its own languages are there too; a long press has them, and the tile's place
    p = plugin{ book = BOOK, ds = { readSetting = function(_self, key)
        if key == require("koassistant.books.book_settings").KEY_RESPONSE_LANG then return "French" end
    end } }
    Panels.show(p, QS)
    hold("^Language: French %(book%)$")
    TestRunner:assertEqual(rowsOf(), "Answers: French (book) ▾ / Translations: English ▾ / Dictionary: English ▾ / Language for This Book…" .. FOOT)
end)

TestRunner:test("Browse…: the lists of what is saved, each by its own tile's name, sign and tap", function()
    local p = plugin{ features = { enable_emoji_panel_icons = true } }
    Panels.show(p, QS)
    button("Browse…$").callback()
    TestRunner:assertEqual(top().title, "Browse")
    TestRunner:assertEqual(rowsOf(), "\u{1F4DC} Chat History / \u{1F4D3} Notebooks / \u{1F4E6} Artifacts"
        .. " / \u{1F5BC}\u{FE0F} Generated Images / \u{1F5C2}\u{FE0F} Groups / == / Close")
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
    -- the long press explains it
    Panels.show(p, QS)
    hold("Browse…$")
    TestRunner:assertEqual(top().title, "Browse\nLists of what you have saved.")
    TestRunner:assertEqual(rowsOf(), "Move + Remove from Panel / Close")
end)

TestRunner:test("a gesture for one of the three: its window with no panel under it, and what was changed is said", function()
    local p, store = plugin()
    PanelTiles.run(p, "languages")
    TestRunner:assertEqual(#shown, 1)
    button("^Answers: ").callback()
    store.features.primary_language = "Dutch"
    p.getEffectivePrimaryLanguage = function() return "Dutch" end
    p.args.showQuickSettingsPopup[4]()
    TestRunner:assertTrue(rowsOf():find("^Answers: Dutch ▾") ~= nil, rowsOf())
    button("^Close$").callback()
    TestRunner:assertEqual(#shown, 1)
    TestRunner:assertEqual(top().text, "Language: Dutch")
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
