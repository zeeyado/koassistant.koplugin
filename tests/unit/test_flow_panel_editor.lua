-- Flow tests (docs/test_automation_plan.md, layer 1): arranging a panel and
-- making one (koassistant/ui/panel_editor.lua, B501), as a reader goes through
-- it: the gear, the lists a tile is picked from, the list that sorts them, a
-- line, the page with all panels, a new panel with its name, its tiles and its
-- gesture, its new name and its end.
--
-- The panels, the tiles, the store, the gestures, the action service and the
-- ordering lists' engine are the real ones, main.lua's methods and the page
-- builder of list_rows.lua are cut from the source; KOReader's windows are
-- recorded (tests/lib/ui_recorder.lua), its list is a stand-in that keeps its
-- rows, its title and the page it is on, and so are its list of actions and its
-- plugin for gestures, on a touch screen.
--
-- Run: lua tests/unit/test_flow_panel_editor.lua  (or lua tests/run_tests.lua --unit)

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
local Recorder = require("ui_recorder")

print("")
print(string.rep("=", 50))
print("  Arranging a panel: the gear, the lists, the page with all panels")
print(string.rep("=", 50))

-- ------------------------------------------------------- what it stands in for
-- (the plugin's modules that earlier files loaded hold those files' windows)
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
standIn("mime", { b64 = function(text) return text end, unb64 = function(text) return text end })
local ListRows = {
    install = function() end, updateItems = function() end,
    perPage = function() return 8 end,
}
standIn("koassistant.ui.list_rows", ListRows)
-- KOReader's list of actions: its own functions, and what is registered, by its name
local List = require("koreader_list")
local dispatcher = List.new(List.FUNCTIONS)
local registered = {}
function dispatcher:registerAction(name, value) registered[name] = registered[name] or value end
function dispatcher:removeAction(name) registered[name] = nil end
function dispatcher:menuTextFunc(entry)
    local name = next(entry)
    return registered[name] and registered[name].title or "Unknown item"
end
function dispatcher._removeFromOrder() end
standIn("dispatcher", dispatcher)
local Device = require("device")
local kept_touch = Device.isTouchDevice
local touch = true
Device.isTouchDevice = function() return touch end
-- (none of KOReader's own switches is on)
local kept_reader_settings = rawget(_G, "G_reader_settings")
_G.G_reader_settings = {
    readSetting = function() return nil end, saveSetting = function() end, flush = function() end,
    isTrue = function() return false end, isFalse = function() return false end,
}
-- KOReader's list: its rows, its title, and which page of eight it shows
local PER_PAGE = 8
local Menu = {
    new = function(_cls, o) return o end,
    extend = function(_cls, o) return o or {} end,
    title_bar = { left_button = { image = { dimen = { x = 0, y = 0, w = 10, h = 10 } } } },
    perpage = PER_PAGE,
    _recalculateDimen = function() end,
    onMenuChoice = function(_self, item) if item.callback then item.callback() end return true end,
    switchItemTable = function(self, title, items, at)
        self.title, self.item_table = title or self.title, items
        if at == nil then self.page = 1
        elseif at >= 0 then self.page = math.ceil(at / PER_PAGE) end
        self.page = math.max(1, math.min(self.page or 1, math.ceil(#items / PER_PAGE)))
    end,
}
standIn("ui/widget/menu", Menu)
local ui = Recorder.install({ "ui/widget/menu" })
local as_recorded = Menu.new
Menu.new = function(cls, o)
    local menu = as_recorded(cls, o)
    menu.paths, menu.page = {}, 1
    return menu
end
local UIManager = require("ui/uimanager")
local kept_tick = rawget(UIManager, "nextTick")
UIManager.nextTick = function(_um, run) run() end

local ActionCache = require("koassistant.artifacts.action_cache")
ActionCache.getAvailableArtifactsWithPinned = function() return {} end
local ActionService = require("koassistant.prompts.action_service")
local PanelEditor = require("koassistant.ui.panel_editor")
local PanelStore = require("koassistant.ui.panel_store")
local PanelTiles = require("koassistant.ui.panel_tiles")
local Panels = require("koassistant.ui.panels")
local kept_window = Panels.Window.new
-- a panel as its caller fills it, without the widgets it would lay out
Panels.Window.new = function(cls, o)
    o.title_bar = { left_button = { image = { dimen = { x = 1, y = 1, w = 10, h = 10 } } } }
    return setmetatable(o, { __index = cls })
end

-- main.lua's own, and the builder of a full page, cut from the source
local AskGPT
do
    local function cutter(file, class)
        local f = assert(io.open(PLUGIN_DIR .. "/" .. file, "r"))
        local src = f:read("*a")
        f:close()
        return function(name)
            local s = assert(src:find("\nfunction " .. class .. name .. "(", 1, true), name)
            return src:sub(s + 1, assert(src:find("\nend\n", s, true)) + 4)
        end
    end
    local cut = cutter("main.lua", "AskGPT:")
    AskGPT = assert((loadstring or load)("local UIManager, Notification, PanelStore, T, _ = ...\nlocal AskGPT = {}\n"
        .. cut("resetPanel") .. cut("showPanels") .. cut("onKOAssistantPanel") .. cut("showGesturesScreen") .. cut("actionGestureEvent")
        .. "return AskGPT"))(UIManager, require("ui/widget/notification"), PanelStore,
        require("ffi/util").template, function(text) return text end)
    assert((loadstring or load)("local ListRows, TEXT_SIZE, RIGHT_SIZE = ...\n" .. cutter("koassistant/ui/list_rows.lua", "ListRows.")("page")))(ListRows)
end

-- ----------------------------------------------------------------- the fixture
local BOOK = "/books/a novel.epub"
local QS, QA = "quick_settings", "quick_actions"

-- A plugin on an open book; what it is asked besides is answered or let be
local function world(features, custom)
    ui.stack, ui.shown = {}, {}
    for name in pairs(registered) do registered[name] = nil end
    local store = { features = require("plain_words")(features), custom_actions = custom }
    local p = { ui = { document = { file = BOOK }, gestures = {
        ges_mode = "gesture_reader",
        settings = { data = { gesture_reader = {}, gesture_fm = {} }, flush = function() end },
    } } }
    p.settings = {
        data = store,
        readSetting = function(_self, key) return store[key] end,
        saveSetting = function(_self, key, value) store[key] = value end,
        delSetting = function(_self, key) store[key] = nil end,
        flush = function() end,
    }
    p.action_service = ActionService:new(p.settings)
    p.action_service:init()
    local answers = {
        getCurrentProvider = "anthropic", getCurrentModel = "claude-sonnet-5-6", getProviderDisplayName = "Anthropic",
        getEffectivePrimaryLanguage = "English", _longPressBlocks = false, _inBookGroup = false,
    }
    p.asked = {}
    return setmetatable(p, { __index = function(_t, name)
        if AskGPT[name] then return AskGPT[name] end
        if type(name) ~= "string" or name:sub(1, 2) == "__" then return nil end
        return function(_self, ...)
            p.asked[name] = { ... }
            if name == "getLanguageDisplay" then return (...) end
            return answers[name]
        end
    end }), store
end

-- A panel the reader arranged with today's version
local function arranged(id, ...) return { panels = { { id = id, tiles = { ... }, seen = PanelStore.shipped(id) } } } end

local function tiles(p, id)
    local out = {}
    for i, entry in ipairs(PanelStore.tiles(p.settings.data.features, id)) do out[i] = PanelStore.idOf(entry) end
    return table.concat(out, " ")
end

-- The rows of a menu or of a panel on top: "=" a double line, in brackets a grey one
local function rows(w)
    local out = {}
    for i, row in ipairs((w or ui:top()).buttons) do
        local cells = {}
        for j, b in ipairs(row) do cells[j] = b.enabled == false and "(" .. b.text .. ")" or b.text end
        out[i] = #row == 0 and "=" or table.concat(cells, " + ")
    end
    return table.concat(out, " / ")
end
local function gear() ui:top().left_icon_tap_callback() end

-- The page on top, its rows and a tap on one
local function page()
    local w = ui:top()
    TestRunner:assertEqual(w and w._widget, "ui/widget/menu", "a page is on top")
    return w
end
local function names()
    local out = {}
    for i, item in ipairs(page().item_table) do
        out[i] = item.list_row and item.list_row.heading and "[" .. item.text .. "]" or item.text
    end
    return table.concat(out, " | ")
end
local function row(name)
    for _idx, item in ipairs(page().item_table) do
        -- (its tick, its place and what stands before them left out)
        if item.text:gsub("^✓ ", ""):gsub("^%[%d+%] ", ""):gsub("^\u{2003} ", ""):gsub("^%s+", "") == name then return item end
    end
    error("no row " .. name .. " in: " .. names(), 2)
end
local function tap(name)
    local w = page()
    w:onMenuSelect(row(name))
end
local function holdRow(name)
    local w = page()
    w:onMenuHold(row(name))
end
-- A page closed as KOReader closes it: it goes, then tells
local function close()
    local w = page()
    UIManager:close(w)
    if w.close_callback then w.close_callback() end
end

-- KOReader's short notices stand over everything for two seconds, then they are gone
local function noticesGone()
    for i = #ui.stack, 1, -1 do
        if ui.stack[i]._widget == "ui/widget/notification" then table.remove(ui.stack, i) end
    end
end

local TICK, BLANK = "✓ ", "\u{2003} "

-- -------------------------------------------------------------------- the gear
TestRunner:test("the gear: what arranges the panel, the way to all of them, how it is used", function()
    local p, store = world()
    Panels.show(p, QS)
    local panel = ui:top()
    gear()
    TestRunner:assertEqual(rows(), "Add a Tile… / Arrange Tiles… / Align Left ✓ / Gesture… / = / All Panels… / How to Use This Panel")
    TestRunner:assertEqual(ui:top().anchor(), panel.title_bar.left_button.image.dimen, "it hangs from the gear")
    ui:tap("Align Left ✓")
    TestRunner:assertEqual(#ui.stack, 1, "the menu closed, the panel drawn again")
    TestRunner:assertTrue(ui:top().buttons[1][1].align == nil, "in the middle")
    TestRunner:assertEqual(PanelStore.isLeft(store.features, QS), false)
    gear()
    ui:tap("Align Left")
    TestRunner:assertEqual(ui:top().buttons[1][1].align, "left")
    gear()
    ui:tap("How to Use This Panel")
    TestRunner:assertEqual(ui:top().text, PanelEditor.HELP)
    TestRunner:assertEqual(#ui.stack, 2, "over the panel")
end)

TestRunner:test("how a panel is used: a few sentences, a tap, a long press and the gear among them", function()
    local text = PanelEditor.HELP
    TestRunner:assertTrue(#text > 150 and #text < 620, #text .. " bytes")
    TestRunner:assertTrue(text:find("Tap", 1, true) ~= nil and text:find("Hold", 1, true) ~= nil and text:find("gear", 1, true) ~= nil)
    TestRunner:assertTrue(text:find("more tiles than you may need: remove", 1, true) ~= nil, "that there are many on purpose")
    TestRunner:assertTrue(text:find("\226\128\148", 1, true) == nil, "no em dash")
end)

-- -------------------------------------------------------------------- a new tile
TestRunner:test("a setting onto Quick Actions: gear, kind, the list with a tick, and the panel has it", function()
    local p = world(arranged(QA, "action:recap", "notebook"))
    local told = 0
    Panels.show(p, QA, function() told = told + 1 end)
    gear()
    ui:tap("Add a Tile…")
    TestRunner:assertEqual(rows(), "Setting… / Action… / KOAssistant Function… / KOReader Function… / Another Panel… / Separator")
    TestRunner:assertEqual(#ui.stack, 2, "the panel is under the question")
    ui:tap("Setting…")
    TestRunner:assertEqual(#ui.stack, 1, "the page has the screen to itself")
    TestRunner:assertEqual(page().title .. " / " .. page().subtitle, "Settings / Tiles for Quick Actions")
    TestRunner:assertTrue(names():find("^" .. BLANK .. "Provider | " .. BLANK .. "Model | ") ~= nil, names())
    TestRunner:assertTrue(names():find(BLANK .. "Highlight Bypass | " .. BLANK .. "Dictionary Bypass", 1, true) ~= nil, "whole names: " .. names())
    TestRunner:assertTrue(names():find("| Any Other Setting…$") ~= nil, names())
    TestRunner:assertEqual(row("Web Search").list_row.right, "Off", "what it is set to")
    TestRunner:assertEqual(row("Web Search").list_row.detail, PanelTiles.get(p, "web_search").about)
    tap("Web Search")
    TestRunner:assertEqual(row("Web Search").text, TICK .. "Web Search", "on the panel, and the list stays")
    TestRunner:assertEqual(tiles(p, QA), "action:recap notebook web_search", "last")
    tap("Text Search")
    tap("Web Search")
    TestRunner:assertEqual(row("Web Search").text, BLANK .. "Web Search", "a second tap takes it off")
    TestRunner:assertEqual(tiles(p, QA), "action:recap notebook book_tools")
    holdRow("Web Search")
    TestRunner:assertEqual(ui:top().text, PanelTiles.get(p, "web_search").about, "a long press reads it whole")
    UIManager:close(ui:top())
    close()
    TestRunner:assertEqual(ui:top().title, "Quick Actions", "the panel again")
    TestRunner:assertTrue(rows():find("Text Search: On", 1, true) ~= nil, rows())
    TestRunner:assertEqual(told, 0, "the reader has not closed it")
    ui:top():onClose()
    TestRunner:assertEqual(told, 1)
end)

TestRunner:test("any other setting: the pages of the Settings menu in their order, and back to the row one came from", function()
    local p = world(arranged(QS, "model"))
    PanelEditor.pick(p, QS, "setting", function() end)
    page().page = 2
    tap("Any Other Setting…")
    TestRunner:assertEqual(page().title, "Any Other Setting")
    TestRunner:assertEqual(page().page, 1, "a new level starts at its top")
    TestRunner:assertEqual(#page().paths, 1, "and has a way back")
    TestRunner:assertEqual(row("Menus & Buttons").list_row.right, "▸")
    TestRunner:assertTrue(#row("Menus & Buttons").list_row.detail > 20, "what is on it")
    page().page = 2
    tap("Menus & Buttons")
    TestRunner:assertEqual(page().title, "Menus & Buttons")
    TestRunner:assertTrue(names():find("^Highlight Menu | Dictionary Window | Chat/Action Window | ") ~= nil, names())
    tap("Chat/Action Window")
    TestRunner:assertEqual(page().title, "Chat/Action Window")
    TestRunner:assertTrue(names():find(BLANK .. "Show Group button", 1, true) ~= nil, names())
    page().onReturn()
    TestRunner:assertEqual(page().title, "Menus & Buttons")
    page().onReturn()
    TestRunner:assertEqual(page().title .. " " .. page().page, "Any Other Setting 2", "where it was left")
    -- a tick on the second page of a level leaves the reader there
    page().page = 1
    tap("Answer Windows")
    page().page = 2
    tap("Latest Reply on New Page")
    TestRunner:assertEqual(page().page, 2)
    TestRunner:assertEqual(row("Latest Reply on New Page").text, TICK .. "Latest Reply on New Page")
    TestRunner:assertEqual(tiles(p, QS), "model setting:chat_exchange_page_breaks")
    page().onReturn()
    TestRunner:assertEqual(page().title .. " " .. page().page, "Any Other Setting 1")
    page().page = 2
    page().onReturn()
    TestRunner:assertEqual(page().title .. " " .. page().page, "Settings 2")
    TestRunner:assertEqual(#page().paths, 0)
    -- one of ours that is a row of the menu too is one tile, whichever list it is picked in
    tap("Any Other Setting…")
    tap("Language")
    local seen = names()
    TestRunner:assertTrue(seen:find("Answer in", 1, true) ~= nil, seen)
end)

TestRunner:test("what a page of the Settings menu runs stands there too, where a tile runs it: Sync Now (#118)", function()
    local p = world(arranged(QS, "model"))
    PanelEditor.pick(p, QS, "setting", function() end)
    tap("Any Other Setting…")
    TestRunner:assertTrue(names():find("Chat History", 1, true) == nil, "what the menu's first page opens is in KOAssistant Function…: " .. names())
    TestRunner:assertTrue(row("Backup, Sync & Reset").list_row.detail:find("Sync Now", 1, true) ~= nil, row("Backup, Sync & Reset").list_row.detail)
    tap("Backup, Sync & Reset")
    TestRunner:assertTrue(names():find("Create Backup", 1, true) == nil, "no tile runs it: " .. names())
    tap("Sync Between Devices")
    TestRunner:assertTrue(names():find("^" .. BLANK .. "Sync Now | ") ~= nil, names())
    tap("Sync Now")
    TestRunner:assertEqual(tiles(p, QS), "model sync_now")
    -- the same tile, by the same name, in the other list
    PanelEditor.pick(p, QS, "page", function() end)
    TestRunner:assertEqual(row("Sync Now").text, TICK .. "Sync Now")
end)

TestRunner:test("actions: about the book and general ones under their headings, each kept by its id", function()
    local p = world(arranged(QS, "model"), {
        { id = "ui_1", text = "My Own", context = "book", prompt = "About {title}" },
    })
    PanelEditor.pick(p, QS, "action", function() end)
    TestRunner:assertEqual(page().title .. " / " .. page().subtitle, "Actions / Tiles for Quick Settings")
    TestRunner:assertTrue(names():find("^%[About the open book%] | ") ~= nil and names():find("| [General] | ", 1, true) ~= nil, names())
    TestRunner:assertTrue(names():find("Explain", 1, true) == nil, "one about a passage has nothing to run on: " .. names())
    TestRunner:assertTrue(names():find("Compare", 1, true) == nil, "nor one about several: " .. names())
    tap("My Own")
    tap("Recap")
    tap("News Update")
    TestRunner:assertEqual(tiles(p, QS), "model action:ui_1 action:recap action:general:news_update")
    tap("Recap")
    TestRunner:assertEqual(tiles(p, QS), "model action:ui_1 action:general:news_update")
end)

TestRunner:test("an action of custom_actions.lua with no id of its own is kept with its name, and found by it at another place", function()
    local at = "config_2"
    local p, store = world(arranged(QS, "model"))
    local file_action = { text = "Grammar Check", context = "book", prompt = "x", source = "config" }
    p.action_service = setmetatable({
        getAllActions = function(_s, context)
            return context == "book" and { { id = at, text = file_action.text, context = "book" } } or {}
        end,
        getAction = function(_s, _context, id)
            if id == at then return { id = at, text = file_action.text, context = "book" } end
            if id == "config_2" or id == "config_1" then return { id = id, text = "Another One", context = "book" } end
        end,
    }, { __index = p.action_service })
    PanelEditor.pick(p, QS, "action", function() end)
    tap("Grammar Check")
    local entry = store.features.panels[1].tiles[2]
    TestRunner:assertEqual(entry.id .. " " .. entry.name, "action:config_2 Grammar Check")
    -- a line was added above it in the file: the same action, one place further up
    at = "config_1"
    TestRunner:assertEqual(PanelTiles.get(p, entry).name, "Grammar Check")
    PanelEditor.pick(p, QS, "action", function() end)
    TestRunner:assertEqual(row("Grammar Check").text, TICK .. "Grammar Check", "ticked, it is the one on the panel")
    tap("Grammar Check")
    TestRunner:assertEqual(tiles(p, QS), "model", "and a tap takes that one off")
end)

TestRunner:test("pages, chats and the other panel; what comes and goes says so", function()
    local p = world(arranged(QA, "notebook"))
    PanelEditor.pick(p, QA, "page", function() end)
    TestRunner:assertEqual(page().title, "KOAssistant's Functions")
    TestRunner:assertEqual(row("Notebook").text, TICK .. "Notebook")
    TestRunner:assertEqual(row("Notebook").list_row.right, "in a book")
    TestRunner:assertEqual(row("Background tasks").list_row.right, "comes and goes")
    TestRunner:assertEqual(row("Artifacts").list_row.right, nil)
    -- the ☰: the other lists, the list that sorts, and the settings as on every page of ours
    page().onLeftButtonTap()
    TestRunner:assertEqual(rows(), "Setting… / Action… / (KOAssistant Function…) / KOReader Function… / Another Panel… / = / Arrange Tiles… / = / Quick Settings")
    ui:tap("Another Panel…")
    TestRunner:assertEqual(#ui.stack, 1, "one page in place of the other")
    TestRunner:assertEqual(page().title .. ": " .. names(), "Other Panels: " .. BLANK .. "Quick Settings", "never itself")
    tap("Quick Settings")
    TestRunner:assertEqual(tiles(p, QA), "notebook ai_quick_settings")
end)

TestRunner:test("KOReader's own functions: its sections, what is in one, and a value to pick where one has values", function()
    local p, store = world(arranged(QS, "model"))
    local told = 0
    PanelEditor.pick(p, QS, "koreader", function() told = told + 1 end)
    TestRunner:assertEqual(page().title .. ": " .. names(), "KOReader's Functions: General | Device | Screen and lights"
        .. " | File browser | Reader | Reflowable documents | Fixed layout documents")
    TestRunner:assertEqual(row("Screen and lights").list_row.right .. " " .. row("Screen and lights").list_row.detail,
        "▸ Toggle night mode, Set night mode, Set frontlight brightness", "what is in it")
    -- one that takes no value: a tick
    tap("Reader")
    TestRunner:assertEqual(page().title .. ": " .. names(), "Reader: " .. BLANK .. "Table of contents")
    tap("Table of contents")
    TestRunner:assertEqual(names(), TICK .. "Table of contents")
    TestRunner:assertEqual(tiles(p, QS), "model koreader:toc=true")
    holdRow("Table of contents")
    TestRunner:assertEqual(ui:top().text, "One of KOReader's functions, or another plugin's.")
    UIManager:close(ui:top())
    page().onReturn()
    TestRunner:assertEqual(page().title, "KOReader's Functions")
    -- a list of values: a level of its own, more than one can be picked
    tap("Screen and lights")
    TestRunner:assertEqual(names(), BLANK .. "Toggle night mode | " .. BLANK .. "Set night mode | " .. BLANK .. "Set frontlight brightness")
    tap("Set night mode")
    TestRunner:assertEqual(page().title .. ": " .. names() .. " " .. #page().paths, "Set night mode: " .. BLANK .. "on | " .. BLANK .. "off 2")
    tap("off")
    TestRunner:assertEqual(names(), BLANK .. "on | " .. TICK .. "off")
    page().onReturn()
    TestRunner:assertEqual(names(), BLANK .. "Toggle night mode | " .. BLANK .. "Set night mode | " .. TICK .. "Set night mode: off | "
        .. BLANK .. "Set frontlight brightness",
        "what is on the panel of it stands under it")
    -- a number: KOReader's box over the page
    dispatcher.boxes = {}
    tap("Set frontlight brightness")
    TestRunner:assertEqual(tiles(p, QS), "model koreader:toc=true koreader:set_night_mode=false", "nothing before its OK")
    dispatcher.boxes[1].ok(12)
    tap("Set frontlight brightness")
    dispatcher.boxes[2].ok(20)
    TestRunner:assertEqual(names(), BLANK .. "Toggle night mode | " .. BLANK .. "Set night mode | " .. TICK .. "Set night mode: off | "
        .. BLANK .. "Set frontlight brightness | " .. TICK .. "Set frontlight brightness: 12 | " .. TICK .. "Set frontlight brightness: 20", "one function, two tiles")
    tap("Set frontlight brightness: 12")
    TestRunner:assertEqual(tiles(p, QS), "model koreader:toc=true koreader:set_night_mode=false koreader:set_frontlight=20", "a tap takes one off")
    TestRunner:assertEqual(store.features.panels[1].tiles[4].run.set_frontlight, 20)
    -- a list KOReader has nothing in: said, and the page stays
    page().onReturn()
    tap("General")
    tap("Load dictionary preset")
    TestRunner:assertEqual(ui:top().text, "KOReader has nothing to pick here yet.")
    noticesGone()
    TestRunner:assertEqual(page().title, "General")
    close()
    TestRunner:assertEqual(told, 1)
    -- and in the list that sorts
    PanelEditor.sort(p, QS, function() end)
    TestRunner:assertEqual(page().title, "Quick Settings (4 tiles)")
    TestRunner:assertEqual(row("Set night mode: off").mandatory, "KOReader")
    tap("Set night mode: off")
    TestRunner:assertEqual(tiles(p, QS), "model koreader:toc=true koreader:set_frontlight=20")
    tap("Set night mode: off")
    TestRunner:assertEqual(store.features.panels[1].tiles[4].run.set_night_mode, false, "put back with its value")
end)

TestRunner:test("an empty panel starts with its first tile, and has no use for a separator", function()
    local p = world(arranged(QA))
    Panels.show(p, QA)
    TestRunner:assertEqual(rows(), "Add a Tile…")
    ui:tap("Add a Tile…")
    TestRunner:assertEqual(rows(), "Setting… / Action… / KOAssistant Function… / KOReader Function… / Another Panel…")
end)

TestRunner:test("a separator: the panel asks for the tile under it, and shows it there until Done", function()
    local p = world(arranged(QA, "action:recap", "notebook", "book_overview"))
    Panels.show(p, QA)
    gear()
    ui:tap("Add a Tile…")
    ui:tap("Separator")
    TestRunner:assertEqual(#ui.stack, 1)
    TestRunner:assertEqual(ui:top().title, "Tap the tile under the separator")
    ui:tap("Notebook")
    ui:tap("Book Hub")
    TestRunner:assertEqual(tiles(p, QA), "action:recap notebook book_overview", "not yet")
    TestRunner:assertTrue(rows():find("Notebook / = / Book Hub", 1, true) ~= nil, rows())
    ui:tap("Done")
    TestRunner:assertEqual(tiles(p, QA), "action:recap notebook line:1 book_overview")
    TestRunner:assertTrue(rows():find("Notebook / = / Book Hub", 1, true) ~= nil, rows())
    -- one more, given up
    gear()
    ui:tap("Add a Tile…")
    ui:tap("Separator")
    ui:tap("Notebook")
    ui:tap("Cancel")
    TestRunner:assertEqual(tiles(p, QA), "action:recap notebook line:1 book_overview")
    TestRunner:assertEqual(ui:top().title .. " " .. #ui.stack, "Quick Actions 1")
end)

-- --------------------------------------------------------------------- the order
TestRunner:test("Arrange Tiles…: a tap takes a tile out and puts it back, a long press moves it", function()
    local p = world(arranged(QS, "provider", "model", "line:1", "web_search"))
    Panels.show(p, QS)
    gear()
    ui:tap("Arrange Tiles…")
    TestRunner:assertEqual(#ui.stack, 1, "the page has the screen to itself")
    TestRunner:assertEqual(page().title, "Quick Settings (3 tiles)", "a line is no tile")
    TestRunner:assertEqual(names():find("✓ = in the panel | Tap = toggle | Hold = move | ☰ = navigate | Add a Tile… | ✓ [1] Provider | ✓ [2] Model | "
        .. "✓ [3] ────── | ✓ [4] Web Search |   Reasoning |   Behavior | ", 1, true), 1,
        "what it ships with stands under them, not ticked: " .. names())
    TestRunner:assertEqual(select(2, names():gsub("──────", "")), 1, "but for the line it ships with: " .. names())
    TestRunner:assertEqual(row("Web Search").mandatory, "setting")
    tap("Model")
    TestRunner:assertEqual(tiles(p, QS), "provider line:1 web_search")
    TestRunner:assertEqual(page().title, "Quick Settings (2 tiles)")
    tap("Model")
    TestRunner:assertEqual(tiles(p, QS), "provider line:1 web_search model", "back, as its last")
    holdRow("Model")
    TestRunner:assertEqual(rows(), "↑ + (↓) / To the Top / (To the End)")
    ui:tap("↑")
    TestRunner:assertEqual(tiles(p, QS), "provider line:1 model web_search")
    TestRunner:assertEqual(rows(), "↑ + ↓ / To the Top / To the End", "the arrows stay for the next step")
    ui:tap("To the Top")
    TestRunner:assertEqual(tiles(p, QS), "model provider line:1 web_search")
    ui:tap("To the End")
    TestRunner:assertEqual(tiles(p, QS), "provider line:1 web_search model")
    ui:tapOutside()
    close()
    TestRunner:assertEqual(ui:top().title, "Quick Settings", "closing the list brings the panel back")
    TestRunner:assertTrue(rows():find("^Provider: Anthropic / = / Web Search: Off %+ Model: ") ~= nil, rows())
end)

TestRunner:test("sorting: a tile that is not as shipped can be put back too, and adding opens over the list", function()
    local p = world(arranged(QA, "action:general:news_update", "notebook"))
    PanelEditor.sort(p, QA, function() end)
    tap("News Update")
    TestRunner:assertEqual(tiles(p, QA), "notebook")
    tap("News Update")
    TestRunner:assertEqual(tiles(p, QA), "notebook action:general:news_update")
    tap("Add a Tile…")
    TestRunner:assertEqual(rows(), "Setting… / Action… / KOAssistant Function… / KOReader Function… / Another Panel… / Separator")
    ui:tap("Action…")
    TestRunner:assertEqual(#ui.stack, 2, "over the list that sorts")
    tap("Recap")
    close()
    TestRunner:assertEqual(page().title, "Quick Actions (3 tiles)", "which has the new one at once")
    -- a line comes in as the last, with its arrows
    tap("Add a Tile…")
    ui:tap("Separator")
    TestRunner:assertEqual(tiles(p, QA), "notebook action:general:news_update action:recap line:1")
    TestRunner:assertEqual(rows(), "↑ + (↓) / To the Top / (To the End)")
    ui:tap("↑")
    TestRunner:assertEqual(tiles(p, QA), "notebook action:general:news_update line:1 action:recap")
end)

TestRunner:test("sorting: the ☰ leads to the lists of the other menus, and Reset asks first", function()
    local p = world(arranged(QA, "notebook"))
    PanelEditor.sort(p, QA, function() end)
    page().onLeftButtonTap()
    TestRunner:assertTrue(rows():find("Panels →", 1, true) ~= nil and rows():find("Reset to defaults", 1, true) ~= nil, rows())
    ui:tap("Reset to defaults")
    TestRunner:assertEqual(ui:top().text, PanelEditor.resetText(QA))
    TestRunner:assertEqual(tiles(p, QA), "notebook", "nothing before the answer")
    ui:tap("OK")
    TestRunner:assertEqual(PanelStore.isArranged(p.settings.data.features, QA), false)
end)

TestRunner:test("an action that is turned off is on no list, and keeps its place", function()
    local p, store = world(arranged(QA, "action:recap", "notebook", "book_overview"))
    p.action_service:setActionEnabled("book", "recap", false)
    TestRunner:assertTrue(PanelTiles.get(p, "action:recap") == nil)
    PanelEditor.sort(p, QA, function() end)
    TestRunner:assertEqual(page().title, "Quick Actions (2 tiles)")
    holdRow("Book Hub")
    ui:tap("To the Top")
    TestRunner:assertEqual(PanelStore.idOf(store.features.panels[1].tiles[1]), "action:recap")
    TestRunner:assertEqual(tiles(p, QA), "action:recap book_overview notebook")
end)

-- --------------------------------------------------------------- the page of all
TestRunner:test("All Panels…: every panel with what it holds; a tap opens one over the page, a long press arranges it", function()
    local p = world(arranged(QA, "notebook"))
    local told = 0
    Panels.show(p, QS, function() told = told + 1 end)
    gear()
    ui:tap("All Panels…")
    TestRunner:assertEqual(#ui.stack, 1, "the panel makes room")
    TestRunner:assertEqual(page().title .. ": " .. names(), "Panels: New Panel… | Quick Settings | Quick Actions")
    TestRunner:assertEqual(row("Quick Settings").list_row.right, #PanelStore.shipped(QS) - 1 .. " tiles", "its line is none")
    TestRunner:assertEqual(row("Quick Actions").list_row.right, "1 tile")
    TestRunner:assertEqual(row("Quick Actions").list_row.detail, "No gesture yet")
    tap("Quick Actions")
    TestRunner:assertEqual(ui:top().title, "Quick Actions")
    TestRunner:assertEqual(#ui.stack, 2, "over the page")
    ui:top():onClose()
    holdRow("Quick Actions")
    TestRunner:assertEqual(ui:top().title, "Quick Actions")
    TestRunner:assertTrue(ui:top().anchor == nil, "a list row's menu stands in the middle")
    TestRunner:assertEqual(rows(), "Open / = / Add a Tile… / Arrange Tiles… / Align Left / Gesture…")
    ui:tap("Add a Tile…")
    ui:tap("KOAssistant Function…")
    tap("Book Hub")
    close()
    TestRunner:assertEqual(page().title, "Panels")
    TestRunner:assertEqual(row("Quick Actions").list_row.right, "2 tiles", "counted again")
    holdRow("Quick Actions")
    ui:tap("Align Left")
    TestRunner:assertEqual(PanelStore.isLeft(p.settings.data.features, QA), true)
    holdRow("Quick Actions")
    TestRunner:assertTrue(rows():find("Align Left ✓", 1, true) ~= nil, rows())
    ui:tapOutside()
    -- a separator from here: the panel asks for its place, then the page is back
    holdRow("Quick Actions")
    ui:tap("Add a Tile…")
    ui:tap("Separator")
    TestRunner:assertEqual(ui:top().title, "Tap the tile under the separator")
    ui:tap("Book Hub")
    ui:tap("Done")
    TestRunner:assertEqual(tiles(p, QA), "notebook line:1 book_overview")
    ui:top():onClose()
    close()
    TestRunner:assertEqual(ui:top().title, "Quick Settings", "the page came from this panel")
    TestRunner:assertEqual(told, 0)
end)

TestRunner:test("the page of all panels is one of the lists that say what stands where: its ☰ leads to the others", function()
    local p = world()
    p:showPanels()
    page().onLeftButtonTap()
    local seen = rows()
    TestRunner:assertTrue(seen:find("^Manage Actions → / = / Highlight Menu Buttons → / ") ~= nil and seen:find("/ (Panels) /", 1, true) ~= nil, seen)
    TestRunner:assertTrue(seen:find("/ How to Use a Panel / = / Quick Settings$") ~= nil, seen)
    ui:tap("How to Use a Panel")
    TestRunner:assertEqual(ui:top().text, PanelEditor.HELP)
end)

-- --------------------------------------------------- a panel of the reader's own
-- The panels there are, as the reader reads them
local function own(p)
    for _idx, panel in ipairs(PanelStore.all(p.settings.data.features)) do
        if panel.own then return panel.id, panel.name end
    end
end
local function bound(p, section, slot)
    local names_there = {}
    for name in pairs(p.ui.gestures.settings.data[section][slot] or {}) do names_there[#names_there + 1] = name end
    return table.concat(names_there, " ")
end

TestRunner:test("New Panel…: a name, one page with its tiles by what they are and its gesture, then the panel itself", function()
    local p = world()
    p:showPanels()
    tap("New Panel…")
    TestRunner:assertEqual(ui:top().title .. ": " .. rows(), "New Panel: Cancel + Next")
    ui:type(" Evening ")
    ui:tap("Next")
    local id, name = own(p)
    TestRunner:assertEqual(name, "Evening", "without the spaces around it")
    TestRunner:assertEqual(page().title .. ": " .. names(),
        "New Panel: Evening: Settings | Actions | KOAssistant's Functions | KOReader's Functions | Other Panels | Gesture | Done")
    TestRunner:assertEqual(row("Settings").list_row.right, "▸")
    tap("Settings")
    TestRunner:assertEqual(page().title .. " / " .. page().subtitle, "Settings / Tiles for Evening")
    tap("Web Search")
    close()
    TestRunner:assertEqual(row("Settings").list_row.right, "1 selected")
    tap("Actions")
    tap("Recap")
    tap("News Update")
    -- (the ☰ leads to the other lists, and the way back stays this page)
    page().onLeftButtonTap()
    ui:tap("KOAssistant Function…")
    tap("Notebook")
    close()
    TestRunner:assertEqual(row("Actions").list_row.right .. ", " .. row("KOAssistant's Functions").list_row.right, "2 selected, 1 selected")
    -- its gesture, a row like the others: looked at and left, then picked
    TestRunner:assertEqual(row("Gesture").list_row.right .. ", " .. row("Gesture").list_row.detail, "▸, Opens the panel.")
    tap("Gesture")
    TestRunner:assertEqual(ui:top().title:match("^[^\n]*"), "Evening (reader)", "a gesture for the place the reader is in")
    ui:tapOutside()
    TestRunner:assertEqual(page().title .. ", " .. row("Gesture").list_row.right, "New Panel: Evening, ▸")
    tap("Gesture")
    ui:tap("Tap corner: 4 of 4 free")
    ui:tap("Tap top-left corner")
    TestRunner:assertEqual(ui:top().text, "Gesture assigned: Tap top-left corner")
    noticesGone()
    TestRunner:assertEqual(page().title .. ", " .. row("Gesture").list_row.right, "New Panel: Evening, Tap top-left corner (reader)",
        "back on the page, which says it")
    TestRunner:assertEqual(bound(p, "gesture_reader", "tap_top_left_corner"), "koassistant_panel_" .. id)
    local entry = registered["koassistant_panel_" .. id]
    TestRunner:assertEqual(entry.title .. " " .. entry.event .. " " .. tostring(entry.arg == id) .. " " .. tostring(entry.general),
        "KOAssistant: Evening KOAssistantPanel true true", "in KOReader's own list, for a book and for the file browser")
    -- one that is there can be taken off again, or get company
    tap("Gesture")
    TestRunner:assertEqual(rows(), "Remove: Tap top-left corner (reader) / Add a gesture (reader)… / Add a gesture (file browser)… / Back")
    ui:tap("Back")
    TestRunner:assertEqual(row("Done").list_row.detail, "Shows the panel.")
    tap("Done")
    TestRunner:assertEqual(ui:top().title .. ": " .. rows(), "Evening: Web Search: Off + Recap / News Update + Notebook",
        "with no question after it")
    ui:top():onClose()
    TestRunner:assertEqual(page().title .. ": " .. names(), "Panels: New Panel… | Quick Settings | Quick Actions | Evening")
    TestRunner:assertEqual(row("Evening").list_row.right .. ", " .. row("Evening").list_row.detail, "4 tiles, Tap top-left corner (reader)")
    -- and by its gesture
    close()
    p:onKOAssistantPanel(id)
    TestRunner:assertEqual(ui:top().title, "Evening")
end)

TestRunner:test("a panel's name: none typed takes the one that stands there in grey, and no two panels have one name", function()
    local p = world()
    p:showPanels()
    tap("New Panel…")
    ui:tap("Cancel")
    TestRunner:assertEqual(own(p), nil, "given up, nothing is there")
    tap("New Panel…")
    TestRunner:assertEqual(ui:top().input_hint, "Panel 1")
    ui:type("Quick Actions")
    ui:tap("Next")
    TestRunner:assertEqual(ui:top().text, "Another panel has this name.")
    TestRunner:assertEqual(own(p), nil)
    noticesGone()
    TestRunner:assertEqual(ui:top().title, "New Panel", "the box is still there, with what was typed")
    ui:type("  ")
    ui:tap("Next")
    TestRunner:assertEqual(select(2, own(p)), "Panel 1")
    close()
    TestRunner:assertEqual(ui:top().title .. ": " .. rows(), "Panel 1: Add a Tile…", "nothing on it: it starts with its first tile")
    ui:top():onClose()
    tap("New Panel…")
    TestRunner:assertEqual(ui:top().input_hint, "Panel 2")
end)

-- A panel of the reader's own, and Quick Actions with a tile that opens it
local function withOwn()
    local p = world(arranged(QA, "notebook"))
    local features = p.settings.data.features
    local id = PanelStore.create(features, "Evening")
    PanelStore.put(features, id, "action:recap")
    PanelStore.put(features, QA, PanelStore.panelId(id))
    p.ui.gestures.settings.data.gesture_reader.tap_top_left_corner = { ["koassistant_panel_" .. id] = true }
    require("koassistant.ui.gesture_targets").registerAll(p)
    return p, id
end

TestRunner:test("its gear has two rows more: Rename…, and Delete Panel…, which asks first and frees the gesture", function()
    local p, id = withOwn()
    local target = "koassistant_panel_" .. id
    TestRunner:assertEqual(registered[target].title, "KOAssistant: Evening", "there from the start")
    local told = 0
    Panels.show(p, id, function() told = told + 1 end)
    gear()
    TestRunner:assertEqual(rows(), "Add a Tile… / Arrange Tiles… / Align Left / Gesture… / Rename… / Delete Panel… / = / All Panels… / How to Use This Panel")
    ui:tap("Rename…")
    TestRunner:assertEqual(ui:top().title .. ", " .. ui:top().input .. ": " .. rows(), "Rename Panel, Evening: Cancel + Save")
    ui:tap("Save")
    TestRunner:assertEqual(ui:top().title, "Evening", "its own name is not taken")
    gear()
    ui:tap("Rename…")
    ui:type("Night")
    ui:tap("Save")
    TestRunner:assertEqual(#ui.stack .. " " .. ui:top().title, "1 Night", "drawn again under its new name")
    TestRunner:assertEqual(registered[target].title, "KOAssistant: Night", "in KOReader's list too")
    TestRunner:assertEqual(bound(p, "gesture_reader", "tap_top_left_corner"), target, "and its gesture is the same")
    TestRunner:assertEqual(PanelTiles.get(p, PanelStore.panelId(id)).name, "Night…")
    gear()
    ui:tap("Delete Panel…")
    TestRunner:assertEqual(ui:top().text, "Delete the panel Night?\n\nWhat its tiles change or open stays as it is.\n\n"
        .. "Its gestures are free again: Tap top-left corner (reader).")
    ui:tap("Cancel")
    TestRunner:assertEqual(PanelStore.name(p.settings.data.features, id), "Night", "not before the answer")
    ui:tap("Delete", ui:top())
    TestRunner:assertEqual(PanelStore.name(p.settings.data.features, id), nil)
    TestRunner:assertEqual(tiles(p, QA), "notebook")
    TestRunner:assertEqual(bound(p, "gesture_reader", "tap_top_left_corner"), "")
    TestRunner:assertEqual(registered[target], nil)
    TestRunner:assertEqual(told, 1, "closed, as by its X")
    -- something else of KOReader's can still name it
    p:onKOAssistantPanel(id)
    TestRunner:assertEqual(ui:top().text, "This panel no longer exists.")
end)

TestRunner:test("deleted on the page of all panels, it does not come back when the page is closed", function()
    local p, id = withOwn()
    local told = 0
    Panels.show(p, id, function() told = told + 1 end)
    gear()
    ui:tap("All Panels…")
    holdRow("Evening")
    TestRunner:assertEqual(rows(), "Open / = / Add a Tile… / Arrange Tiles… / Align Left / Gesture… / Rename… / Delete Panel…")
    ui:tap("Delete Panel…")
    ui:tap("Delete")
    ui.stack = { ui.stack[1] }
    TestRunner:assertEqual(page().title .. ": " .. names(), "Panels: New Panel… | Quick Settings | Quick Actions")
    TestRunner:assertEqual(row("Quick Actions").list_row.right, "1 tile", "the tile that opened it went with it")
    close()
    TestRunner:assertEqual(#ui.stack .. " " .. told, "0 1", "what the panel stood on")
end)

TestRunner:test("one of the reader's own sorts like any other, and has nothing to be reset to", function()
    local p, id = withOwn()
    PanelEditor.sort(p, id, function() end)
    TestRunner:assertEqual(page().title, "Evening (1 tile)")
    TestRunner:assertTrue(names():find("| ✓ %[1%] Recap$") ~= nil, names())
    page().onLeftButtonTap()
    TestRunner:assertTrue(rows():find("Reset", 1, true) == nil, rows())
    ui:tapOutside()
    -- what can stand on it: the two that come with the plugin; and it can stand on them
    PanelEditor.pick(p, id, "panel", function() end)
    TestRunner:assertEqual(page().title .. ": " .. names(), "Other Panels: " .. BLANK .. "Quick Settings | " .. BLANK .. "Quick Actions")
    PanelEditor.pick(p, QA, "panel", function() end)
    TestRunner:assertEqual(names(), BLANK .. "Quick Settings | " .. TICK .. "Evening", "in the order of the page with all panels")
end)

-- ------------------------------------------------------------------- its gesture
TestRunner:test("Gesture… in the gear: what it has can be removed, and one is added for a book or for the file browser", function()
    local p = world()
    local data = p.ui.gestures.settings.data
    data.gesture_reader.tap_right_bottom_corner = { koassistant_ai_settings = true }
    Panels.show(p, QS)
    gear()
    ui:tap("Gesture…")
    TestRunner:assertEqual(ui:top().title .. ": " .. rows(), "Gestures for: Quick Settings: Remove: Tap bottom-right corner (reader) / "
        .. "Add a gesture (reader)… / Add a gesture (file browser)… / Back")
    ui:tap("Add a gesture (file browser)…")
    -- (its own icons stand in the top corners there)
    ui:tap("Tap corner: 2 of 2 free")
    TestRunner:assertEqual(rows(), "(Tap top-left corner (in a book only)) / (Tap top-right corner (in a book only)) / "
        .. "Tap bottom-left corner / Tap bottom-right corner / Back", "greyed out (in brackets), and why")
    ui:tap("Tap bottom-left corner")
    TestRunner:assertEqual(bound(p, "gesture_fm", "tap_left_bottom_corner"), "koassistant_ai_settings", "under the name it always had")
    TestRunner:assertEqual(ui.stack[1].title .. " " .. #ui.stack, "Quick Settings 2", "back on the panel, a word about it on top")
    -- the page of all panels says it, and says it again after a change
    ui.stack = {}
    p:showPanels()
    TestRunner:assertEqual(row("Quick Settings").list_row.detail, "Tap bottom-left corner (file browser), Tap bottom-right corner (reader)")
    holdRow("Quick Settings")
    ui:tap("Gesture…")
    ui:tap("Remove: Tap bottom-left corner (file browser)")
    noticesGone()
    TestRunner:assertEqual(row("Quick Settings").list_row.detail, "Tap bottom-right corner (reader)")
    -- one for a book alone is offered no other place
    holdRow("Quick Actions")
    ui:tap("Gesture…")
    TestRunner:assertEqual(rows(), "Add a gesture (reader)… / Back")
end)

TestRunner:test("the page Gestures: all that can have one, under headings, with what each has; what is gone can be taken off", function()
    local p = withOwn()
    local data = p.ui.gestures.settings.data
    data.gesture_fm.tap_right_bottom_corner = { koassistant_ai_settings = true }
    data.gesture_reader.spread_gesture = { koassistant_tile_web_search = true }
    data.gesture_reader.pinch_gesture = { koassistant_action_book_gone_long_ago = true }
    data.gesture_fm.two_finger_tap_bottom_left_corner = { koassistant_tile_sync_now = true }
    p:showGesturesScreen()
    TestRunner:assertEqual(page().title, "Gestures")
    local seen = names()
    TestRunner:assertTrue(seen:find("^%[Panels%] | Quick Settings | Quick Actions | Evening | %[KOAssistant's Functions%] | Chat History | ") ~= nil, seen)
    TestRunner:assertTrue(seen:find("| [Settings] | Toggle Dictionary Bypass | Toggle Highlight Bypass | Web Search | [Actions] | ", 1, true) ~= nil, seen)
    TestRunner:assertTrue(seen:find("| %[No Longer There%] | Something that no longer exists$") ~= nil, seen)
    TestRunner:assertEqual(row("Quick Settings").list_row.detail, "Tap bottom-right corner (file browser)")
    TestRunner:assertEqual(row("Web Search").list_row.detail, "Spread (reader)")
    TestRunner:assertEqual(row("Continue Last Chat").list_row.detail, "No gesture")
    TestRunner:assertEqual(select(2, seen:gsub("Sync Now", "")), 1, "always there, and once, whatever gesture it has")
    tap("Something that no longer exists")
    TestRunner:assertEqual(rows(), "Remove: Pinch (reader) / Back", "nothing can be added to it")
    ui:tap("Remove: Pinch (reader)")
    noticesGone()
    TestRunner:assertTrue(names():find("No Longer There", 1, true) == nil, "gone from the page: " .. names())
    tap("Continue Last Chat")
    ui:tap("Add a gesture (reader)…")
    ui:tapOutside()
    TestRunner:assertEqual(ui:top().title, "Gestures for: Continue Last Chat", "none picked: back where it was asked for")
    ui:tap("Back")
    TestRunner:assertEqual(page().title, "Gestures")
    page().onLeftButtonTap()
    TestRunner:assertEqual(rows(), "All Panels… / = / Quick Settings")
    ui:tap("All Panels…")
    TestRunner:assertEqual(page().title, "Panels")
end)

TestRunner:test("a gesture from a long press on a tile, and on an action's: it stands in the window from then on", function()
    local p = world(arranged(QS, "web_search", "action:recap"))
    Panels.show(p, QS)
    local ctx = PanelTiles.context(p, QS)
    ctx.redraw, ctx.reopen, ctx.close = function() end, function() end, function() end
    PanelTiles.hold(PanelTiles.get(p, "web_search"), ctx)
    TestRunner:assertTrue(rows():find("/ = / Move + Remove from Panel / Gesture… + All Settings… + Close", 1, true) ~= nil, rows())
    ui:tap("Gesture…")
    TestRunner:assertEqual(ui:top().title, "Gestures for: Web Search")
    ui:tap("Add a gesture (reader)…")
    ui:tap("Spread and pinch: 2 of 2 free")
    ui:tap("Pinch")
    noticesGone()
    TestRunner:assertEqual(registered.koassistant_tile_web_search.title, "KOAssistant: Web Search", "in KOReader's list with its first gesture")
    TestRunner:assertTrue(ui:top().text:find("\nGesture: Pinch (reader)", 1, true) ~= nil, tostring(ui:top().text))
    ui:tap("Close")
    -- the same for an action, which is ticked for KOReader's list with it
    p.settings.data.features.gesture_actions = {}
    PanelTiles.hold(PanelTiles.get(p, "action:recap"), ctx)
    ui:tap("Gesture…")
    ui:tap("Add a gesture (reader)…")
    ui:tap("Spread and pinch: 1 of 2 free")
    ui:tap("Spread")
    noticesGone()
    TestRunner:assertTrue(ui:top().title:find("Gesture: Spread (reader)", 1, true) ~= nil, ui:top().title)
    TestRunner:assertEqual(p.settings.data.features.gesture_actions["book:recap"], true)
    TestRunner:assertEqual(registered.koassistant_action_book_recap.event, "KOAssistantAction_book_recap", "and works at once")
end)

TestRunner:test("no touch screen: nothing speaks of gestures, and a new panel asks for none", function()
    touch = false
    local ok, err = pcall(function()
        local p = world()
        p:showPanels()
        TestRunner:assertEqual(row("New Panel…").list_row.detail, "Any settings, actions and functions.")
        TestRunner:assertEqual(row("Quick Settings").list_row.detail, nil)
        holdRow("Quick Settings")
        TestRunner:assertTrue(rows():find("Gesture", 1, true) == nil, rows())
        ui:tapOutside()
        tap("New Panel…")
        ui:type("Evening")
        ui:tap("Next")
        TestRunner:assertEqual(row("Done").list_row.detail, "Shows the panel.")
        tap("Actions")
        tap("Recap")
        close()
        tap("Done")
        TestRunner:assertEqual(ui:top().title .. ": " .. rows(), "Evening: Recap")
    end)
    touch = true
    if not ok then error(err, 0) end
end)

-- ------------------------------------------------------------------- put back
Device.isTouchDevice = kept_touch
_G.G_reader_settings = kept_reader_settings
UIManager.nextTick = kept_tick
Panels.Window.new = kept_window
ui:restore()
for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") and not loaded_before[name] then package.loaded[name] = nil end
end
for name, module in pairs(kept_modules) do package.loaded[name] = module or nil end

TestRunner:summary()
return TestRunner.failed == 0
