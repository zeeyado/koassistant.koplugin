-- The selection menu's action rows as a list the reader ticks and orders (B824).
--
-- Text selected inside a window (a chat, an X-Ray page, KOReader's dictionary,
-- text viewers and footnote popups) gets a menu. Its action rows were a tick
-- list in name order, with Translate fixed in front. They are one of the list
-- managers now: a tap ticks an action, a hold moves it, the menu icon leads to
-- every other manager and back, and Reset to defaults is the list's start:
-- following the Minimal Popup's actions, Translate first. The first row says
-- whether the list still follows, and takes it back there.
-- Driven here through the manager's real code and the action service's real
-- list functions; the menu's own rows are in test_window_selection.lua.
--
-- Run: lua tests/unit/test_flow_selection_menu_manager.lua  (or lua tests/run_tests.lua --unit)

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
print("  The selection menu's actions: one list to tick and order")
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
local ActionService = require("koassistant.prompts.action_service")

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end

-- The actions a reader has, as the service lists them (by name)
local ACTIONS = {
    { id = "ask", text = "Ask about it", context = "highlight", requires_input = true, enabled = true },
    { id = "dictionary", text = "Dictionary", context = "highlight", dictionary_view = true, enabled = true },
    { id = "explain", text = "Explain", context = "highlight", enabled = true },
    { id = "xray_lookup", text = "Look up in X-Ray", context = "highlight", local_handler = "xray_lookup", enabled = true },
    { id = "model_switch", text = "Model", context = "highlight", menu_button = true, local_handler = "model_switch", enabled = true },
    { id = "quick_define", text = "Quick Define", context = "highlight", compact_view = true, enabled = true },
    { id = "quick_explain", text = "Quick Explain", context = "highlight", enabled = true },
    { id = "simplify", text = "Simplify", context = "highlight", enabled = true },
    { id = "translate", text = "Translate", context = "highlight", translate_view = true, enabled = true },
}

local function world(features)
    local data = { features = features or {} }
    local flushed, synced = 0, 0
    local settings = {
        readSetting = function(_s, k) return data[k] end,
        saveSetting = function(_s, k, v) data[k] = v end,
        flush = function() flushed = flushed + 1 end,
    }
    local service = setmetatable({
        settings = settings,
        getAction = function(_s, _ctx, id)
            for _i, a in ipairs(ACTIONS) do if a.id == id then return a end end
            return nil
        end,
        getAllActions = function() return ACTIONS end,
    }, { __index = ActionService })
    local plugin = {
        settings = settings,
        action_service = service,
        updateConfigFromSettings = function() synced = synced + 1 end,
    }
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
    local pm = PromptsManager:new(plugin)
    return pm, data, function() return flushed, synced end
end
local function rows(pm)
    local out = {}
    for i, item in ipairs(pm.selection_menu_manager.item_table) do
        if i > 1 then out[#out + 1] = item.text end
    end
    return table.concat(out, " / ")
end
local function row(pm, id)
    for _i, item in ipairs(pm.selection_menu_manager.item_table) do
        if (id == "follow" and item.follow_row == "popup") or (id == "follow_highlight" and item.follow_row == "highlight")
            or (item.action and item.action.id == id) then
            return item
        end
    end
    error("no row for " .. tostring(id))
end
local function hold(pm, id)
    pm.selection_menu_manager.onMenuHold(pm.selection_menu_manager, row(pm, id))
end
local function stored(data)
    local list = data.features.selection_menu_actions
    return type(list) == "table" and table.concat(list, " ") or tostring(list)
end
-- the reader's own order for a list that still follows the Minimal Popup's (B858)
local function order(data)
    local list = data.features.selection_menu_order
    return type(list) == "table" and table.concat(list, " ") or tostring(list)
end

TestRunner:test("the list as shipped: it follows the Minimal Popup's actions, Translate first", function()
    local pm = world()
    pm:showSelectionMenuManager()
    local menu = pm.selection_menu_manager
    TestRunner:assertEqual(menu.title, "Selection Menu (5 enabled)")
    TestRunner:assertTrue(menu.item_table[1].dim == true and menu.item_table[1].action == nil, "the help line is no action")
    TestRunner:assertEqual(rows(pm),
        "✓ Follow the Minimal Popup's actions /   Follow the highlight menu's actions / ✓ [1] Translate / ✓ [2] Quick Define / ✓ [3] Quick Explain / ✓ [4] Simplify / ✓ [5] Chat/Action /   Dictionary /   Explain",
        "what can be a row: no action that wants typed words, no local action, no button that is no action; the chat row last")
    -- the popup's list as the reader has it
    local pm2 = world({ minimal_popup_actions = { "explain" } })
    pm2:showSelectionMenuManager()
    TestRunner:assertEqual(rows(pm2),
        "✓ Follow the Minimal Popup's actions /   Follow the highlight menu's actions / ✓ [1] Translate / ✓ [2] Explain / ✓ [3] Chat/Action /   Dictionary /   Quick Define /   Quick Explain /   Simplify")
end)

TestRunner:test("a tap ticks an action in and out; the first change makes the list the menu's own", function()
    local pm, data, counts = world()
    pm:showSelectionMenuManager()
    row(pm, "explain").callback()
    TestRunner:assertEqual(stored(data), "translate quick_define quick_explain simplify explain", "it starts from what the menu showed")
    TestRunner:assertEqual(pm.selection_menu_manager.title, "Selection Menu (6 enabled)")
    TestRunner:assertTrue(rows(pm):find("  Follow the Minimal Popup's actions /   Follow the highlight menu's actions / ✓ [1] Translate", 1, true) ~= nil, rows(pm))
    TestRunner:assertTrue(rows(pm):find("✓ [5] Explain / ✓ [6] Chat/Action", 1, true) ~= nil,
        "an action added goes before the chat row, which stays last: " .. rows(pm))
    local flushed, synced = counts()
    TestRunner:assertEqual(flushed, 1, "stored")
    TestRunner:assertEqual(synced, 1, "and the plugin's configuration follows")
    -- Translate is the reader's to take off
    row(pm, "translate").callback()
    TestRunner:assertEqual(stored(data), "quick_define quick_explain simplify explain")
    TestRunner:assertTrue(rows(pm):find("  Translate", 1, true) ~= nil, rows(pm))
    -- a change in the Minimal Popup's list no longer reaches this menu
    data.features.minimal_popup_actions = { "dictionary" }
    pm:_refreshSelectionMenu()
    TestRunner:assertTrue(rows(pm):find("✓ [1] Quick Define / ✓ [2] Quick Explain / ✓ [3] Simplify / ✓ [4] Explain", 1, true) ~= nil, rows(pm))
end)

TestRunner:test("a hold: the arrows move the action, and stay up for the next move", function()
    local pm, data = world()
    pm:showSelectionMenuManager()
    hold(pm, "quick_explain")
    TestRunner:assertTrue(row(pm, "quick_explain").bold == true, "the held row is marked")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "↑ | ↓")
    ui:tap("↑")
    -- (the maintainer, 2026-12-08: "should follow minimal popup stay checked even
    -- if you reorganize them, as long as you dont remove or add?")
    TestRunner:assertEqual(stored(data), "nil", "moving a row adds and removes nothing: the list still follows")
    TestRunner:assertEqual(order(data), "translate quick_explain quick_define simplify", "the order is the reader's")
    TestRunner:assertTrue(rows(pm):find("✓ Follow the Minimal Popup's actions /   Follow the highlight menu's actions / ✓ [1] Translate / ✓ [2] Quick Explain / ✓ [3] Quick Define", 1, true) ~= nil, rows(pm))
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "↑ | ↓", "the arrows again, for the same action")
    ui:tap("↑")
    TestRunner:assertEqual(order(data), "quick_explain translate quick_define simplify")
    TestRunner:assertEqual(stored(data), "nil")
    local up
    for _i, b in ipairs(ui:top().buttons[1]) do if b.text == "↑" then up = b end end
    TestRunner:assertEqual(up.enabled, false, "at the top the up arrow is off")
    ui:tapOutside()
    TestRunner:assertTrue(row(pm, "quick_explain").bold ~= true, "a tap outside takes the mark off")
    -- a hold on an action that is not in the menu says how to add it
    hold(pm, "explain")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertTrue(ui:top().text:find("Tap to add to the selection menu.", 1, true) ~= nil)
    ui:tapOutside()

    -- the list still follows: what the Minimal Popup's list gains or loses shows here, in the reader's order
    local service = pm.plugin.action_service
    data.features.minimal_popup_actions = { "translate", "quick_define", "quick_explain", "dictionary" }
    TestRunner:assertEqual(table.concat((service:getSelectionMenuActions()), " "),
        "quick_explain translate quick_define dictionary chat_about", "an action the popup's list gained comes after the ordered ones")
    data.features.minimal_popup_actions = { "translate", "quick_explain" }
    TestRunner:assertEqual(table.concat((service:getSelectionMenuActions()), " "), "quick_explain translate chat_about",
        "one it lost is gone, the order kept for when it comes back")
    data.features.minimal_popup_actions = nil
    local _list, following = service:getSelectionMenuActions()
    TestRunner:assertEqual(following, "popup")
    -- adding or removing an action makes the list the menu's own, in the order shown; the kept order goes
    pm:showSelectionMenuManager()
    row(pm, "explain").callback()
    TestRunner:assertEqual(stored(data), "quick_explain translate quick_define simplify explain", "the menu's own list from here on")
    TestRunner:assertEqual(order(data), "nil", "an own list carries its order")
    TestRunner:assertTrue(rows(pm):find("  Follow the Minimal Popup's actions", 1, true) ~= nil, rows(pm))
    -- a move in an own list is stored in the list
    hold(pm, "explain")
    ui:tap("↑")
    TestRunner:assertEqual(stored(data), "quick_explain translate quick_define explain simplify")
    TestRunner:assertEqual(order(data), "nil")
    ui:tapOutside()
    -- back to following (Reset to defaults too): the default order again
    service:setSelectionMenuActions(nil)
    TestRunner:assertEqual(table.concat((service:getSelectionMenuActions()), " "), "translate quick_define quick_explain simplify chat_about")
    -- the key is registered
    local registry = require("koassistant.storage.storage_registry")
    local found = false
    for _i, key in ipairs(registry.SETTINGS_SUBKEYS.preferences) do found = found or key == "selection_menu_order" end
    TestRunner:assertTrue(found, "selection_menu_order is in the storage registry")
end)

TestRunner:test("the first row: unticked by a tap with the same rows kept, ticked again after a question", function()
    local pm, data = world()
    pm:showSelectionMenuManager()
    row(pm, "follow").callback()
    TestRunner:assertEqual(stored(data), "translate quick_define quick_explain simplify", "the same rows, the menu's own from here on")
    TestRunner:assertTrue(rows(pm):find("  Follow the Minimal Popup's actions", 1, true) ~= nil, rows(pm))
    row(pm, "explain").callback()
    -- back to following: the reader's own order goes, so it asks
    row(pm, "follow").callback()
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
    TestRunner:assertTrue(ui:top().text:find("Follow the Minimal Popup's actions again?", 1, true) ~= nil)
    TestRunner:assertEqual(stored(data), "translate quick_define quick_explain simplify explain", "nothing changes before the answer")
    ui:tap("OK")
    TestRunner:assertEqual(data.features.selection_menu_actions, nil, "nothing stored: it follows")
    TestRunner:assertTrue(rows(pm):find("✓ Follow the Minimal Popup's actions /   Follow the highlight menu's actions / ✓ [1] Translate / ✓ [2] Quick Define / ✓ [3] Quick Explain",
        1, true) ~= nil, rows(pm))
    -- a hold on the row says what it means
    hold(pm, "follow")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertTrue(ui:top().text:find("Translate and whatever the Minimal Popup's own list holds", 1, true) ~= nil)
end)

-- The list can follow the highlight menu instead (B904): its actions that
-- can be a row here, in its order. Neither row ticked = the menu's own list.
TestRunner:test("the second row: the list follows the highlight menu's actions, in its order", function()
    local pm, data = world()
    local service = pm.plugin.action_service
    -- the highlight menu as the reader has it: a button that is no action, an
    -- action that wants typed words and a local one among its entries
    data.highlight_menu_actions = { "model_switch", "explain", "ask", "translate", "xray_lookup", "dictionary" }
    service.getHighlightMenuActions = function() return data.highlight_menu_actions end
    pm:showSelectionMenuManager()
    -- from one followed list to the other with nothing of the reader's to drop: at once
    local shown = #ui.shown
    row(pm, "follow_highlight").callback()
    TestRunner:assertEqual(#ui.shown, shown, "no question: nothing of the reader's is dropped")
    TestRunner:assertEqual(data.features.selection_menu_follows, "highlight")
    TestRunner:assertEqual(stored(data), "nil", "no list of its own: it follows")
    TestRunner:assertEqual(rows(pm),
        "  Follow the Minimal Popup's actions / ✓ Follow the highlight menu's actions / ✓ [1] Explain / ✓ [2] Translate / ✓ [3] Dictionary / ✓ [4] Chat/Action /   Quick Define /   Quick Explain /   Simplify",
        "the highlight menu's order, only what can be a row, the chat row last")
    local list, following = service:getSelectionMenuActions()
    TestRunner:assertEqual(following, "highlight")
    TestRunner:assertEqual(table.concat(list, " "), "explain translate dictionary chat_about")
    TestRunner:assertEqual(table.concat(data.highlight_menu_actions, " "), "model_switch explain ask translate xray_lookup dictionary",
        "the highlight menu's own list is not written to")
    -- the highlight menu changes: this menu follows
    data.highlight_menu_actions = { "dictionary", "quick_explain", "explain" }
    pm:_refreshSelectionMenu()
    TestRunner:assertTrue(rows(pm):find("✓ [1] Dictionary / ✓ [2] Quick Explain / ✓ [3] Explain / ✓ [4] Chat/Action /   Quick Define /   Simplify /   Translate", 1, true) ~= nil, rows(pm))
    -- a move keeps it following: the order is the reader's
    hold(pm, "explain")
    ui:tap("↑")
    ui:tapOutside()
    TestRunner:assertEqual(order(data), "dictionary explain quick_explain")
    TestRunner:assertEqual(data.features.selection_menu_follows, "highlight", "still following")
    TestRunner:assertEqual(stored(data), "nil")
    TestRunner:assertTrue(rows(pm):find("✓ Follow the highlight menu's actions / ✓ [1] Dictionary / ✓ [2] Explain / ✓ [3] Quick Explain", 1, true) ~= nil, rows(pm))
    -- to the Minimal Popup's list now: the reader's order goes, so it asks
    row(pm, "follow").callback()
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
    TestRunner:assertTrue(ui:top().text:find("Follow the Minimal Popup's actions again?", 1, true) ~= nil)
    TestRunner:assertEqual(data.features.selection_menu_follows, "highlight", "nothing changes before the answer")
    ui:tap("OK")
    TestRunner:assertEqual(data.features.selection_menu_follows, nil)
    TestRunner:assertEqual(order(data), "nil")
    TestRunner:assertTrue(rows(pm):find("✓ Follow the Minimal Popup's actions /   Follow the highlight menu's actions / ✓ [1] Translate / ✓ [2] Quick Define / ✓ [3] Quick Explain", 1, true) ~= nil, rows(pm))
    -- and back to the highlight menu's, with no order kept: at once
    row(pm, "follow_highlight").callback()
    TestRunner:assertEqual(data.features.selection_menu_follows, "highlight")
    -- a tap on the ticked row: the same rows, the menu's own from here on, following nothing
    row(pm, "follow_highlight").callback()
    TestRunner:assertEqual(stored(data), "dictionary quick_explain explain", "the same rows, as the menu's own list")
    TestRunner:assertEqual(data.features.selection_menu_follows, nil, "an own list follows nothing")
    TestRunner:assertTrue(rows(pm):find("  Follow the Minimal Popup's actions /   Follow the highlight menu's actions / ✓ [1] Dictionary", 1, true) ~= nil, rows(pm))
    -- from an own list to the highlight menu's: the list goes, so it asks, in its own words
    row(pm, "follow_highlight").callback()
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
    TestRunner:assertTrue(ui:top().text:find("Follow the highlight menu's actions?", 1, true) ~= nil)
    TestRunner:assertTrue(ui:top().text:find("Your own selection and order for this menu are dropped", 1, true) ~= nil)
    ui:tap("OK")
    TestRunner:assertEqual(data.features.selection_menu_follows, "highlight")
    TestRunner:assertEqual(stored(data), "nil")
    -- adding an action while it follows the highlight menu: the menu's own list, from what it showed
    row(pm, "quick_define").callback()
    TestRunner:assertEqual(stored(data), "dictionary quick_explain explain quick_define")
    TestRunner:assertEqual(data.features.selection_menu_follows, nil)
    TestRunner:assertEqual(table.concat(data.highlight_menu_actions, " "), "dictionary quick_explain explain",
        "the highlight menu itself is untouched")
    -- a hold on the row says what it means
    hold(pm, "follow_highlight")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertTrue(ui:top().text:find("the highlight menu's actions in its order", 1, true) ~= nil)
    ui:tapOutside()
    -- Reset to defaults is the shipped state: the Minimal Popup's
    service:setSelectionMenuFollows("highlight")
    service:setSelectionMenuActions(nil)
    local _l, back = service:getSelectionMenuActions()
    TestRunner:assertEqual(back, "popup")
    TestRunner:assertEqual(data.features.selection_menu_follows, nil)
    -- the key is registered
    local registry = require("koassistant.storage.storage_registry")
    local found = false
    for _i, key in ipairs(registry.SETTINGS_SUBKEYS.preferences) do found = found or key == "selection_menu_follows" end
    TestRunner:assertTrue(found, "selection_menu_follows is in the storage registry")
end)

-- "Chat/Action" (B824 step 3) is a row of the menu and no action. It is
-- on unless switched off, and its tick is a switch of its own (the
-- maintainer, 2026-12-04: it "wont interfere with checking or unchecking
-- Follow the Minimal popup"); the list only says where it stands.
TestRunner:test("Chat about this: a switch of its own, last until it is moved, and the list keeps following", function()
    local pm, data = world()
    pm:showSelectionMenuManager()
    -- off: the list still follows, nothing of the list is stored
    row(pm, "chat_about").callback()
    TestRunner:assertEqual(data.features.selection_menu_chat, false, "its own switch")
    TestRunner:assertEqual(data.features.selection_menu_actions, nil, "the list still follows the Minimal Popup's")
    TestRunner:assertTrue(rows(pm):find("✓ Follow the Minimal Popup's actions /   Follow the highlight menu's actions / ✓ [1] Translate / ✓ [2] Quick Define / ✓ [3] Quick Explain / ✓ [4] Simplify /   Chat/Action", 1, true) ~= nil, rows(pm))
    TestRunner:assertEqual(pm.selection_menu_manager.title, "Selection Menu (4 enabled)")
    -- a hold on it while it is off says what it is
    hold(pm, "chat_about")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertTrue(ui:top().text:find("Opens the input window on the selected text", 1, true) ~= nil)
    ui:tapOutside()
    -- on again: the key is cleared, the list still follows
    row(pm, "chat_about").callback()
    TestRunner:assertEqual(data.features.selection_menu_chat, nil, "on is the default: nothing stored")
    TestRunner:assertEqual(data.features.selection_menu_actions, nil)
    -- moved: the row stands where the reader put it, and the list still follows (B858)
    hold(pm, "chat_about")
    ui:tap("↑")
    TestRunner:assertEqual(order(data), "translate quick_define quick_explain chat_about simplify", "its place is in the reader's order once it is moved")
    TestRunner:assertEqual(stored(data), "nil", "the list itself still follows the Minimal Popup's")
    TestRunner:assertTrue(rows(pm):find("✓ [4] Chat/Action / ✓ [5] Simplify", 1, true) ~= nil, rows(pm))
    ui:tapOutside()
    -- back to the end: the order is stored without it again
    hold(pm, "chat_about")
    ui:tap("↓")
    TestRunner:assertEqual(order(data), "translate quick_define quick_explain simplify", "at the end it is stored nowhere: it stands there anyway")
    ui:tapOutside()
    data.features.selection_menu_order = nil
    -- the service's list is what the menu reads
    local service = pm.plugin.action_service
    TestRunner:assertEqual(table.concat((service:getSelectionMenuActions()), " "), "translate quick_define quick_explain simplify chat_about")
    data.features.selection_menu_chat = false
    TestRunner:assertEqual(table.concat((service:getSelectionMenuActions()), " "), "translate quick_define quick_explain simplify")
    -- an own list stored before the row existed gets it last
    data.features.selection_menu_chat = nil
    data.features.selection_menu_actions = { "explain", "translate" }
    TestRunner:assertEqual(table.concat((service:getSelectionMenuActions()), " "), "explain translate chat_about")
    -- the key is registered
    local registry = require("koassistant.storage.storage_registry")
    local found = false
    for _i, key in ipairs(registry.SETTINGS_SUBKEYS.preferences) do found = found or key == "selection_menu_chat" end
    TestRunner:assertTrue(found, "selection_menu_chat is in the storage registry")
end)

TestRunner:test("the menu icon: every manager and this one's place, then Reset to defaults", function()
    local pm, data = world({ selection_menu_actions = { "explain" } })
    pm:showSelectionMenuManager()
    pm.selection_menu_manager.onLeftButtonTap()
    local texts = table.concat(ui:texts(), " | ")
    TestRunner:assertTrue(texts:find("Dictionary Popup → | Selection Menu | Input Dialog Actions →", 1, true) ~= nil, texts)
    TestRunner:assertTrue(texts:find("Reset to defaults", 1, true) ~= nil, texts)
    ui:tap("Reset to defaults")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
    ui:tap("OK")
    TestRunner:assertEqual(data.features.selection_menu_actions, nil, "the list as shipped follows the Minimal Popup's")
    -- every other manager's menu leads here
    local src = source("koassistant/ui/prompts_manager.lua")
    TestRunner:assertTrue(src:find('{ group = 2, field = "selection_menu_manager", label = _("Selection Menu"), show = function(leave) self_ref:showSelectionMenuManager(leave) end },',
        1, true) ~= nil, "one of the reader popups' managers, in the loop every manager's menu shows")
end)

TestRunner:test("the resets know this menu: its own row among the menus' resets, and the reset of every action menu", function()
    local pm, data = world({ selection_menu_actions = { "explain" } })
    local resets = 0
    pm.plugin.resetSelectionMenuActions = function() resets = resets + 1 end
    pm.refreshMenu = function() end
    pm:showResetMenusDialog()
    local texts = table.concat(ui:texts(), " | ")
    TestRunner:assertTrue(texts:find("Reset Dictionary Popup | Reset Selection Menu | Reset File Browser Actions | Reset Quick Settings | Reset Quick Actions | ", 1, true) ~= nil, texts)
    ui:tap("Reset Selection Menu")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/confirmbox")
    TestRunner:assertTrue(ui:top().text:find("follows the Minimal Popup's actions again", 1, true) ~= nil)
    TestRunner:assertEqual(resets, 0, "nothing before the answer")
    ui:tap("OK")
    TestRunner:assertEqual(resets, 1)
    TestRunner:assertEqual(stored(data), "explain", "(the plugin's own function does the write)")
    -- that function, and the reset of every action menu, clear the list through the service
    local main = source("main.lua")
    local a = assert(main:find("function AskGPT:resetSelectionMenuActions(touchmenu_instance)", 1, true))
    TestRunner:assertTrue(main:sub(a, a + 200):find("self.action_service:setSelectionMenuActions(nil)", 1, true) ~= nil)
    local b = assert(main:find("function AskGPT:resetActionMenus(silent)", 1, true))
    local c = assert(main:find("\nend\n", b, true))
    TestRunner:assertTrue(main:sub(b, c):find("self.action_service:setSelectionMenuActions(nil)", 1, true) ~= nil,
        "Reset All Menus and Quick: Actions only take it back to following too")
end)

TestRunner:test("the wiring: the Settings row opens the manager; the menu and the manager read one list", function()
    local schema = source("koassistant/ui/settings_schema.lua")
    local a = assert(schema:find('id = "selection_menu_actions",', 1, true))
    local b = assert(schema:find("separator = true,", a, true))
    local row_src = schema:sub(a, b)
    TestRunner:assertTrue(row_src:find('type = "action",', 1, true) ~= nil)
    TestRunner:assertTrue(row_src:find('callback = "showSelectionMenuManager",', 1, true) ~= nil)
    TestRunner:assertTrue(row_src:find("keep_menu_open = true,", 1, true) ~= nil, "a manager opens over the Settings menu")
    local main = source("main.lua")
    TestRunner:assertTrue(main:find("function AskGPT:showSelectionMenuManager()", 1, true) ~= nil)
    -- one reader of the stored list: the service, which the menu asks too
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    TestRunner:assertTrue(viewer:find("list = service:getSelectionMenuActions()", 1, true) ~= nil)
    for _i, file in ipairs({ "main.lua", "koassistant/ui/chatgptviewer.lua", "koassistant/ui/prompts_manager.lua",
            "koassistant/ui/settings_schema.lua" }) do
        TestRunner:assertTrue(source(file):find("features.selection_menu_actions", 1, true) == nil
            and source(file):find("f.selection_menu_actions", 1, true) == nil,
            file .. " reads the list through the action service")
    end
    local registry = source("koassistant/storage/storage_registry.lua")
    TestRunner:assertTrue(registry:find('"selection_menu_actions",', 1, true) ~= nil, "the key is registered")
end)

-- everything replaced goes back: one Lua process runs the whole suite
ui:restore()
UIManager.nextTick = saved_tick
package.loaded[MENU] = saved_menu
package.loaded[PM] = saved_pm

print("")
print(string.format("Results: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
