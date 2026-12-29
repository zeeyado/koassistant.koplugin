-- The Anki file's columns as a list the reader ticks, orders and names (B789).
--
-- The file had eight fixed columns and one box for the first three names. A
-- reader with a note type of their own has other field names in another
-- order, and nobody could add what the record keeps (what answered, the day)
-- without changing every reader's file. Settings → Saving & Exporting → File for
-- Anki → Anki Columns is one list for all books, on the list managers' screen: a tap
-- ticks a column, a hold moves or names it, the menu resets. Driven here
-- through the manager's real code; koassistant/chat/anki_export.lua's rules
-- are in test_anki_export.lua.
--
-- Run: lua tests/unit/test_flow_anki_columns.lua  (or lua tests/run_tests.lua --unit)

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
print("  The Anki file's columns: one list to tick, order and name")
print(string.rep("=", 50))

-- The list window is KOReader's Menu: a stand-in that keeps its rows and title
local MENU = "ui/widget/menu"
local saved_menu = package.loaded[MENU]
package.loaded[MENU] = {
    new = function(_cls, o)
        o = o or {}
        o.title_bar = { left_button = { image = { dimen = { x = 0, y = 0, w = 10, h = 10 } } } }
        o.switchItemTable = function(self, title, items) self.title, self.item_table = title, items end
        return o
    end,
    extend = function(_cls, o) return o or {} end,
}
local UIManager = require("ui/uimanager")
local saved_tick = rawget(UIManager, "nextTick")
UIManager.nextTick = function(_um, fn) fn() end

local PM = "koassistant.ui.prompts_manager"
local saved_pm = package.loaded[PM]
package.loaded[PM] = nil
local ui = Recorder.install()
local PromptsManager = require(PM)
local AnkiExport = require("koassistant.chat.anki_export")

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end

local function world(features)
    local data = { features = features or {} }
    local flushed = 0
    local plugin = {
        settings = {
            readSetting = function(_s, k) return data[k] end,
            saveSetting = function(_s, k, v) data[k] = v end,
            flush = function() flushed = flushed + 1 end,
        },
        updateConfigFromSettings = function() end,
    }
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
    local pm = PromptsManager:new(plugin)
    return pm, data, function() return flushed end
end
local function rows(pm)
    local out = {}
    for i, item in ipairs(pm.anki_columns_menu.item_table) do
        if i > 1 then out[#out + 1] = item.text end
    end
    return table.concat(out, " / ")
end
local function row(pm, id)
    for _i, item in ipairs(pm.anki_columns_menu.item_table) do
        if item.column_id == id then return item end
    end
    error("no row for the column " .. tostring(id))
end
local function hold(pm, id)
    pm.anki_columns_menu.onMenuHold(pm.anki_columns_menu, row(pm, id))
end

TestRunner:test("the list: every column, the file's ones ticked and numbered, each saying what it holds", function()
    local pm = world()
    local closed = 0
    pm:showAnkiColumnsManager(function() closed = closed + 1 end)
    local menu = pm.anki_columns_menu
    TestRunner:assertEqual(menu.title, "Anki Columns (8 in the file)")
    TestRunner:assertEqual(#menu.item_table, 12, "a line of help and eleven columns")
    TestRunner:assertTrue(menu.item_table[1].dim == true and menu.item_table[1].column_id == nil, "the help line is no column")
    TestRunner:assertEqual(rows(pm), "✓ [1] ID / ✓ [2] Front / ✓ [3] Back / ✓ [4] Book / ✓ [5] Chapter / ✓ [6] Page / ✓ [7] Kind / ✓ [8] Tags /   Model /   Saved /   Headword")
    TestRunner:assertEqual(row(pm, "front").mandatory, "the highlighted text")
    TestRunner:assertEqual(row(pm, "model").mandatory, "what answered")
    TestRunner:assertEqual(menu.close_callback ~= nil, true, "closing it tells the Settings row")
    local had, drawn = package.loaded["koassistant.ui.list_rows"], nil
    package.loaded["koassistant.ui.list_rows"] = { updateItems = function(m) drawn = m end }
    menu:updateItems()
    package.loaded["koassistant.ui.list_rows"] = had
    TestRunner:assertTrue(drawn == menu, "what a column holds is cut where its row has no room for it (test_list_rows)")
end)

TestRunner:test("a tap ticks a column into the file and out again; the last one stays", function()
    local pm, data, flushed = world()
    pm:showAnkiColumnsManager()
    row(pm, "model").callback()
    TestRunner:assertEqual(pm.anki_columns_menu.title, "Anki Columns (9 in the file)")
    TestRunner:assertTrue(rows(pm):find("✓ [9] Model", 1, true) ~= nil, rows(pm))
    TestRunner:assertEqual(type(data.features.anki_columns), "table", "stored")
    TestRunner:assertEqual(flushed(), 1)
    row(pm, "model").callback()
    TestRunner:assertEqual(data.features.anki_columns, nil, "back at the columns as shipped: nothing stored")
    -- the last column of a file cannot be unticked
    local one, one_data = world({ anki_columns = { { id = "front", name = "Front", on = true } } })
    one:showAnkiColumnsManager()
    row(one, "front").callback()
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertEqual(ui:top().text, "The file needs at least one column.")
    TestRunner:assertEqual(one_data.features.anki_columns[1].on, true)
end)

TestRunner:test("a hold: the arrows move the column, and stay up for the next move", function()
    local pm, data = world()
    pm:showAnkiColumnsManager()
    hold(pm, "back")
    TestRunner:assertTrue(row(pm, "back").bold == true, "the held row is marked")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "↑ | ↓ | Rename…")
    ui:tap("↑")
    TestRunner:assertTrue(rows(pm):find("✓ [1] ID / ✓ [2] Back / ✓ [3] Front", 1, true) ~= nil, rows(pm))
    TestRunner:assertEqual(data.features.anki_columns[2].id, "back")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "↑ | ↓ | Rename…", "the arrows again, for the same column")
    ui:tap("↑")
    TestRunner:assertTrue(rows(pm):find("✓ [1] Back / ✓ [2] ID", 1, true) ~= nil, rows(pm))
    -- at the top the up arrow is off
    local up
    for _i, b in ipairs(ui:top().buttons[1]) do if b.text == "↑" then up = b end end
    TestRunner:assertEqual(up.enabled, false)
    ui:tapOutside()
    TestRunner:assertTrue(row(pm, "back").bold ~= true, "a tap outside takes the mark off")
end)

TestRunner:test("a hold, Rename: the box, a name the file cannot carry refused in it, then saved", function()
    local pm, data = world()
    pm:showAnkiColumnsManager()
    hold(pm, "front")
    ui:tap("Rename…")
    local box = ui:top()
    TestRunner:assertEqual(box._widget, "ui/widget/inputdialog")
    TestRunner:assertEqual(box.title, "Column Name: Front")
    TestRunner:assertEqual(box.input, "Front")
    TestRunner:assertTrue(box.description:find("This column holds the highlighted text.", 1, true) ~= nil, box.description)
    -- another column's name
    ui:type("Back", box)
    ui:tap("Save", box)
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertTrue(ui:top().text:find("Another column has this name", 1, true) ~= nil)
    TestRunner:assertEqual(ui.stack[#ui.stack - 1], box, "the box stays open under the notice")
    TestRunner:assertEqual(data.features.anki_columns, nil, "nothing stored")
    -- an empty one
    ui:type("   ", box)
    ui:tap("Save", box)
    TestRunner:assertTrue(ui:top().text:find("cannot be empty", 1, true) ~= nil)
    -- a field name of the reader's own
    ui:type(" phrase ", box)
    ui:tap("Save", box)
    TestRunner:assertEqual(data.features.anki_columns[2].name, "phrase")
    TestRunner:assertTrue(rows(pm):find("✓ [2] phrase", 1, true) ~= nil, rows(pm))
    TestRunner:assertEqual(row(pm, "front").mandatory, "the highlighted text", "what it holds is still said")
    for _i, w in ipairs(ui.stack) do TestRunner:assertTrue(w ~= box, "the box is closed") end
    -- Default gives the column its own name back
    hold(pm, "front")
    ui:tap("Rename…")
    TestRunner:assertEqual(ui:top().input, "phrase")
    ui:tap("Default")
    TestRunner:assertEqual(data.features.anki_columns, nil, "the columns as shipped again")
end)

TestRunner:test("the three names of the setting before the list are the list's first change", function()
    local pm, data = world({ anki_column_names = "NoteRef, phrase, english" })
    pm:showAnkiColumnsManager()
    TestRunner:assertTrue(rows(pm):find("✓ [1] NoteRef / ✓ [2] phrase / ✓ [3] english / ✓ [4] Book", 1, true) ~= nil, rows(pm))
    row(pm, "saved").callback()
    TestRunner:assertEqual(data.features.anki_column_names, nil, "the older setting is folded into the list")
    TestRunner:assertEqual(data.features.anki_columns[1].name, "NoteRef")
    TestRunner:assertEqual(data.features.anki_columns[3].name, "english")
    local file = {}
    for i, column in ipairs(AnkiExport.fileColumns(data.features)) do file[i] = column.name end
    TestRunner:assertEqual(table.concat(file, "|"), "NoteRef|phrase|english|Book|Chapter|Page|Kind|Tags|Saved")
end)

TestRunner:test("the menu: Reset to defaults asks, then puts the shipped columns back", function()
    local pm, data = world({ anki_columns = {
        { id = "back", name = "english", on = true }, { id = "front", name = "phrase", on = true },
    } })
    pm:showAnkiColumnsManager()
    local first = pm.anki_columns_menu
    first.onLeftButtonTap()
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Reset to defaults")
    TestRunner:assertEqual(type(ui:top().anchor), "function", "the menu hangs from its icon")
    ui:tap("Reset to defaults")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
    TestRunner:assertTrue(data.features.anki_columns ~= nil, "nothing reset before the answer")
    ui:tap("OK")
    TestRunner:assertEqual(data.features.anki_columns, nil)
    TestRunner:assertTrue(pm.anki_columns_menu ~= first, "the list is shown again")
    TestRunner:assertEqual(pm.anki_columns_menu.title, "Anki Columns (8 in the file)")
end)

TestRunner:test("the door: one row of the page File for Anki, named after the file's columns", function()
    local Schema = require("koassistant.ui.settings_schema")
    local function find(id, items)
        for _idx, item in ipairs(items or Schema.items) do
            if item.id == id then return item end
            local below = item.items and find(id, item.items)
            if below then return below end
        end
    end
    local door = find("anki_columns")
    TestRunner:assertTrue(door ~= nil, "the row")
    TestRunner:assertEqual(find("anki_column_names"), nil, "the box for three names is gone")
    TestRunner:assertEqual(door.callback, "showAnkiColumns")
    TestRunner:assertEqual(door.keep_menu_open, true)
    local function label(features)
        return door.text_func({ settings = { readSetting = function() return features end } })
    end
    TestRunner:assertEqual(label({}), "Anki Columns: ID, Front, Back +5")
    TestRunner:assertEqual(label({ anki_column_names = "NoteRef, phrase, english" }), "Anki Columns: NoteRef, phrase, english +5")
    TestRunner:assertEqual(label({ anki_columns = { { id = "front", name = "Front", on = true }, { id = "back", name = "Back", on = true } } }),
        "Anki Columns: Front, Back")
    local main = source("main.lua")
    TestRunner:assertTrue(main:find("function AskGPT:showAnkiColumns(touchmenu_instance)", 1, true) ~= nil, "main.lua has the row's function")
    TestRunner:assertTrue(main:find("showAnkiColumnNames", 1, true) == nil, "and the old box's is gone")
    local registry = source("koassistant/storage/storage_registry.lua")
    TestRunner:assertTrue(registry:find('"anki_columns",', 1, true) ~= nil, "the new key is registered")
end)

print("")
print("  [The buttons on an X-Ray entry's page: the same kind of list (B943)]")

local Constants = require("koassistant.core.constants")
local function buttonRows(pm)
    local out = {}
    for _i, item in ipairs(pm.entry_buttons_menu.item_table) do
        if item.button_id then out[#out + 1] = item.text end
    end
    return table.concat(out, " / ")
end
local function buttonRow(pm, id)
    for _i, item in ipairs(pm.entry_buttons_menu.item_table) do
        if item.button_id == id then return item end
    end
    error("no row for the button " .. tostring(id))
end

TestRunner:test("the reader of the setting: the shipped four, the reader's own order, nothing unknown or twice", function()
    TestRunner:assertEqual(table.concat(Constants.xrayEntryButtons(nil), " "), "connections appearances history chat")
    TestRunner:assertEqual(table.concat(Constants.xrayEntryButtons({}), " "), "connections appearances history chat")
    TestRunner:assertEqual(#Constants.xrayEntryButtons({ xray_entry_buttons = {} }), 0, "none is a choice")
    TestRunner:assertEqual(table.concat(Constants.xrayEntryButtons(
        { xray_entry_buttons = { "chat", "gone", "wiki", "chat" } }), " "), "chat wiki")
    local a = Constants.xrayEntryButtons({})
    a[1] = "changed"
    TestRunner:assertEqual(Constants.xrayEntryButtons({})[1], "connections", "a list of the caller's own")
    TestRunner:assertEqual(Constants.xrayConnectionNames({ xray_entry_connections = "names" }), true)
    TestRunner:assertEqual(Constants.xrayConnectionNames({ xray_entry_connections = "button" }), false)
    TestRunner:assertEqual(Constants.xrayConnectionNames({}), false, "one button as shipped")
    TestRunner:assertEqual(Constants.xrayConnectionNames(nil), false)
end)

TestRunner:test("the list: the page's buttons ticked and numbered, then the others, each saying what it is for", function()
    local pm = world()
    local closed = 0
    pm:showEntryButtonsManager(function() closed = closed + 1 end)
    local menu = pm.entry_buttons_menu
    TestRunner:assertEqual(menu.title, "Entry Page Buttons (4 on the page)")
    TestRunner:assertEqual(#menu.item_table, #Constants.XRAY_ENTRY_BUTTON_IDS + 2, "a line of help, the buttons, a closing line")
    TestRunner:assertTrue(menu.item_table[1].dim == true and menu.item_table[1].button_id == nil, "the help line is no button")
    TestRunner:assertEqual(menu.item_table[#menu.item_table].text, "What is not ticked is under More… on the page")
    TestRunner:assertEqual(buttonRows(pm), "✓ [1] Connections / ✓ [2] Mentions / ✓ [3] History / ✓ [4] Chat about this"
        .. " /   AI Wiki /   Illustrate /   Pictures /   Your highlights /   → Group")
    TestRunner:assertEqual(buttonRow(pm, "history").mandatory, "what changed in the entry")
    TestRunner:assertEqual(menu.close_callback ~= nil, true, "closing it tells whoever opened it")
end)

TestRunner:test("a tap puts a button on the page, as its last, and takes it off again; none is a choice", function()
    local pm, data, flushed = world()
    pm:showEntryButtonsManager()
    buttonRow(pm, "wiki").callback()
    TestRunner:assertEqual(pm.entry_buttons_menu.title, "Entry Page Buttons (5 on the page)")
    TestRunner:assertTrue(buttonRows(pm):find("✓ [5] AI Wiki", 1, true) ~= nil, buttonRows(pm))
    TestRunner:assertEqual(table.concat(data.features.xray_entry_buttons, " "), "connections appearances history chat wiki")
    TestRunner:assertEqual(flushed(), 1)
    buttonRow(pm, "connections").callback()
    TestRunner:assertEqual(table.concat(data.features.xray_entry_buttons, " "), "appearances history chat wiki")
    TestRunner:assertTrue(buttonRows(pm):find("✓ [1] Mentions", 1, true) ~= nil, buttonRows(pm))
    for _i, id in ipairs({ "appearances", "history", "chat", "wiki" }) do buttonRow(pm, id).callback() end
    TestRunner:assertEqual(#data.features.xray_entry_buttons, 0, "an empty list is stored: no button on the page")
    TestRunner:assertEqual(pm.entry_buttons_menu.title, "Entry Page Buttons (0 on the page)")
end)

TestRunner:test("a hold moves a button of the page; one that is not on the page has nowhere to move", function()
    local pm, data = world()
    pm:showEntryButtonsManager()
    local menu = pm.entry_buttons_menu
    menu.onMenuHold(menu, buttonRow(pm, "chat"))
    TestRunner:assertTrue(buttonRow(pm, "chat").bold == true, "the held row is marked")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "↑ | ↓ | To the Top | To the End")
    ui:tap("↑")
    TestRunner:assertEqual(table.concat(data.features.xray_entry_buttons, " "), "connections appearances chat history")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "↑ | ↓ | To the Top | To the End", "the arrows again, for the same button")
    ui:tapOutside()
    TestRunner:assertTrue(buttonRow(pm, "chat").bold ~= true, "a tap outside takes the mark off")
    local shown = #ui.shown
    menu.onMenuHold(menu, buttonRow(pm, "wiki"))
    menu.onMenuHold(menu, menu.item_table[1])
    TestRunner:assertEqual(#ui.shown, shown, "no arrows for a button that is not on the page, nor for the help line")
end)

TestRunner:test("the menu: Reset to defaults asks, then puts the shipped buttons back", function()
    local pm, data = world({ xray_entry_buttons = { "wiki" } })
    pm:showEntryButtonsManager()
    local first = pm.entry_buttons_menu
    TestRunner:assertEqual(first.title, "Entry Page Buttons (1 on the page)")
    first.onLeftButtonTap()
    -- (with the rows that lead to the other lists of buttons: test_window_buttons.lua)
    TestRunner:assertTrue(ui:has("Window Buttons →") and ui:has("Reset to defaults"), table.concat(ui:texts(), " | "))
    TestRunner:assertEqual(type(ui:top().anchor), "function", "the menu hangs from its icon")
    ui:tap("Reset to defaults")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
    TestRunner:assertEqual(#data.features.xray_entry_buttons, 1, "nothing reset before the answer")
    ui:tap("OK")
    TestRunner:assertEqual(table.concat(data.features.xray_entry_buttons, " "), "connections appearances history chat")
    TestRunner:assertTrue(pm.entry_buttons_menu ~= first, "the list is shown again")
    TestRunner:assertEqual(pm.entry_buttons_menu.title, "Entry Page Buttons (4 on the page)")
end)

TestRunner:test("the doors: two rows of the X-Ray's settings, one key registered", function()
    local Schema = require("koassistant.ui.settings_schema")
    local function find(id, items)
        for _idx, item in ipairs(items or Schema.items) do
            if item.id == id then return item end
            local below = item.items and find(id, item.items)
            if below then return below end
        end
    end
    local door = find("xray_entry_buttons")
    TestRunner:assertTrue(door ~= nil, "the row")
    TestRunner:assertEqual(door.callback, "showXrayEntryButtons")
    TestRunner:assertEqual(door.keep_menu_open, true)
    local function label(item, features)
        return require("koassistant.ui.settings_manager"):createMenuItem({
            settings = { data = { features = features }, readSetting = function() return features end } }, item, Schema).text_func()
    end
    TestRunner:assertEqual(label(door, {}), "Entry Page Buttons: 4")
    TestRunner:assertEqual(label(door, { xray_entry_buttons = { "chat" } }), "Entry Page Buttons: 1")
    local how = find("xray_entry_connections")
    TestRunner:assertEqual(how.default, "button", "one button as shipped: nobody's page changes by a stored value")
    TestRunner:assertEqual(label(how, {}), "Entry Page Connections: One button")
    TestRunner:assertEqual(label(how, { xray_entry_connections = "names" }), "Entry Page Connections: Name buttons")
    TestRunner:assertEqual(Schema:getItemById("xray_connection_buttons").default, 9, "the number of name boxes keeps its default")
    TestRunner:assertEqual(how.foot[1], "xray_connection_buttons", "it stands at the end of that row's list")
    local main = source("main.lua")
    TestRunner:assertTrue(main:find("function AskGPT:showXrayEntryButtons(touchmenu_instance)", 1, true) ~= nil,
        "the row's method exists")
    local registry = source("koassistant/storage/storage_registry.lua")
    TestRunner:assertTrue(registry:find('"xray_entry_buttons",', 1, true) ~= nil, "the new key is registered")
end)

-- everything replaced goes back: one Lua process runs the whole suite
ui:restore()
UIManager.nextTick = saved_tick
package.loaded[MENU] = saved_menu
package.loaded[PM] = saved_pm

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
