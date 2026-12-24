-- The toolbar's buttons as the reader's own list (B744): the row under the
-- box where the reader types (the session chips and Send), the list that sets
-- it, and the Reply box, which has its chips in the same order and Send on the
-- same side. The rule itself (order, chips that come later, Send that never
-- goes): test_session_chips_registry.lua. This file runs the list's screen
-- through the plugin's real code, the two rows of the Reply box, and the input
-- window's own walk, cut from its source.
--
-- Run: lua tests/unit/test_toolbar_buttons.lua  (or lua tests/run_tests.lua --unit)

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
print("  The toolbar's buttons: which ones, in which order, and Send's side")
print(string.rep("=", 50))

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end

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
-- (loaded here, over the stand-ins, and unloaded again at the end)
local MODULES = { "koassistant.ui.prompts_manager" }
local saved_modules = {}
for _idx, name in ipairs(MODULES) do
    saved_modules[name] = package.loaded[name]
    package.loaded[name] = nil
end
local ui = Recorder.install()
local Constants = require("koassistant.core.constants")
local PromptsManager = require("koassistant.ui.prompts_manager")

local SHIPPED = "domain web_search book_tools quick scope attach spoiler send"

local function world(features)
    local data = { features = features or {} }
    local flushed, handed_on = 0, 0
    local plugin = {
        settings = {
            readSetting = function(_s, k) return data[k] end,
            saveSetting = function(_s, k, v) data[k] = v end,
            flush = function() flushed = flushed + 1 end,
        },
        updateConfigFromSettings = function() handed_on = handed_on + 1 end,
    }
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    return PromptsManager:new(plugin), data, function() return flushed, handed_on end
end
local function menuOf(pm) return pm.toolbar_buttons_menu end
local function listRows(pm)
    local out = {}
    for _i, item in ipairs(menuOf(pm).item_table) do
        if item.button_id then out[#out + 1] = item.text end
    end
    return table.concat(out, " / ")
end
local function listRow(pm, id)
    for _i, item in ipairs(menuOf(pm).item_table) do
        if item.button_id == id then return item end
    end
    error("no row for the button " .. tostring(id))
end
local function stored(data)
    local f = data.features
    return table.concat(f.session_chips, " "), table.concat(f._dismissed_session_chips, " ")
end

print("")
print("  [The list]")

TestRunner:test("as shipped: every chip and Send ticked and numbered, what each is for, a closing line", function()
    local pm = world()
    local closed = 0
    pm:showToolbarButtonsManager(function() closed = closed + 1 end)
    local menu = menuOf(pm)
    TestRunner:assertEqual(menu.title, "Toolbar Buttons (8 shown)")
    TestRunner:assertEqual(#menu.item_table, 8 + 2, "a line of help, the buttons, a closing line: one page of an e-reader")
    TestRunner:assertEqual(menu.item_table[1].text, "✓ = shown | Tap = toggle | Hold = move | ☰ = navigate")
    TestRunner:assertEqual(menu.item_table[10].text, "The Reply box has the same order, Send on the same side")
    TestRunner:assertEqual(listRows(pm), "✓ [1] Domain / ✓ [2] Web search / ✓ [3] Text search / ✓ [4] Quick controls"
        .. " / ✓ [5] Scope & context / ✓ [6] Attach / ✓ [7] Spoiler protection / ✓ [8] Send")
    for _idx, id in ipairs(Constants.toolbarIds()) do
        local what = listRow(pm, id).mandatory
        TestRunner:assertTrue(type(what) == "string" and what ~= "" and #what <= 32, "what is " .. id .. " for?")
    end
    menu.close_callback()
    TestRunner:assertEqual(closed, 1, "closing it tells whoever opened it")
end)

TestRunner:test("Emoji Menu Icons: each chip's name has the sign the button itself shows", function()
    local pm = world({ enable_emoji_icons = true })
    pm:showToolbarButtonsManager()
    TestRunner:assertEqual(listRow(pm, "web_search").text, "✓ [2] \u{1F310} Web search")
    TestRunner:assertEqual(listRow(pm, "send").text, "✓ [8] Send")
    -- the sign in the list is the one in the button's own label
    local dialogs = source("koassistant/ui/dialogs.lua")
    local defs = assert(dialogs:find("local chip_defs = {", 1, true))
    local upto = assert(dialogs:find("local send_button", defs, true))
    local builders = dialogs:sub(defs, upto)
    -- (Attach's label is a function of its own)
    local attach = dialogs:match("local function attachChipLabel%(.-\nend")
    for _idx, id in ipairs(Constants.SESSION_CHIP_IDS) do
        local from = id == "attach" and 1 or assert(builders:find("\n            " .. id .. " = function()", 1, true), id)
        local text = id == "attach" and attach or builders:sub(from)
        local next_one = id ~= "attach" and text:find("\n            [%l_]+ = function%(%)", 3)
        if next_one then text = text:sub(1, next_one) end
        -- (the Web button's words are made by a function above)
        if id == "web_search" then text = dialogs:match("local function getWebToggleText%(.-\n    end") or text end
        -- (Text Search's by the function its two buttons share)
        if id == "book_tools" then
            TestRunner:assertTrue(text:find("BookToolRunner.buttonLabel(", 1, true) ~= nil, "the shared words")
            text = assert(source("koassistant/tools/book_tool_runner.lua"):match("function BookToolRunner%.buttonLabel%(.-\nend"))
        end
        local sign, escaped = Constants.SESSION_CHIP_SIGNS[id], ""
        for _p, code in utf8.codes(sign) do escaped = escaped .. string.format("\\u{%X}", code) end
        TestRunner:assertTrue(text:find(sign, 1, true) ~= nil or text:find(escaped, 1, true) ~= nil,
            "the button " .. id .. " shows another sign than the list")
    end
end)

TestRunner:test("a tap hides a button and remembers it, in one write; a second tap brings it back before Send", function()
    local pm, data, writes = world()
    pm:showToolbarButtonsManager()
    listRow(pm, "web_search").callback()
    TestRunner:assertEqual(menuOf(pm).title, "Toolbar Buttons (7 shown)")
    local shown, off = stored(data)
    TestRunner:assertEqual(shown, "domain book_tools quick scope attach spoiler send")
    TestRunner:assertEqual(off, "web_search", "or a later version would bring it back")
    local flushed, handed_on = writes()
    TestRunner:assertEqual(flushed, 1)
    TestRunner:assertEqual(handed_on, 1, "the running plugin has it")
    TestRunner:assertTrue(listRows(pm):find("✓ %[7%] Send /   Web search$") ~= nil, "the unticked ones stand under the others")
    listRow(pm, "web_search").callback()
    shown, off = stored(data)
    TestRunner:assertEqual(shown, "domain book_tools quick scope attach spoiler web_search send")
    TestRunner:assertEqual(off, "")
end)

TestRunner:test("with Send in front, a chip that comes back goes to the end", function()
    local pm, data = world({ session_chips = { "send", "domain" },
        _dismissed_session_chips = { "web_search", "book_tools", "quick", "scope", "attach", "spoiler" } })
    pm:showToolbarButtonsManager()
    listRow(pm, "attach").callback()
    TestRunner:assertEqual((stored(data)), "send domain attach")
end)

TestRunner:test("Send cannot be hidden: a tap says why and stores nothing", function()
    local pm, data, writes = world()
    pm:showToolbarButtonsManager()
    listRow(pm, "send").callback()
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertEqual(ui:top().text, "Send stays: it sends what you typed. Hold it to move it.")
    TestRunner:assertEqual(data.features.session_chips, nil)
    TestRunner:assertEqual((writes()), 0)
end)

TestRunner:test("a hold moves a button, Send too; one that is hidden has nowhere to move", function()
    local pm, data = world()
    pm:showToolbarButtonsManager()
    local menu = menuOf(pm)
    menu.onMenuHold(menu, listRow(pm, "send"))
    ui:tap("\u{2191}")
    local shown, off = stored(data)
    TestRunner:assertEqual(shown, "domain web_search book_tools quick scope attach send spoiler")
    TestRunner:assertEqual(off, "", "a move hides nothing")
    for _step = 1, 6 do ui:tap("\u{2191}") end
    TestRunner:assertEqual((stored(data)), "send domain web_search book_tools quick scope attach spoiler")
    TestRunner:assertEqual(listRow(pm, "send").text, "✓ [1] Send")
    TestRunner:assertTrue(Constants.toolbarSendFirst(data.features.session_chips, data.features._dismissed_session_chips))
    ui:tapOutside()
    listRow(pm, "attach").callback()
    local before = #ui.shown
    menu.onMenuHold(menu, listRow(pm, "attach"))
    TestRunner:assertEqual(#ui.shown, before)
end)

TestRunner:test("Reset to defaults asks, then stores \"as shipped\" and forgets what was hidden", function()
    local pm, data = world({ session_chips = { "send", "domain" }, _dismissed_session_chips = { "web_search", "book_tools",
        "quick", "scope", "attach", "spoiler" } })
    pm:showToolbarButtonsManager()
    TestRunner:assertEqual(menuOf(pm).title, "Toolbar Buttons (2 shown)")
    menuOf(pm).onLeftButtonTap()
    ui:tap("Reset to defaults")
    TestRunner:assertEqual(ui:top().text,
        "Reset the toolbar's buttons to defaults?\n\nThis restores which buttons are shown and their order.")
    ui:tap("OK")
    TestRunner:assertEqual(data.features.session_chips, false, "false: a key taken out stays in the running plugin")
    TestRunner:assertEqual(#data.features._dismissed_session_chips, 0)
    TestRunner:assertEqual(menuOf(pm).title, "Toolbar Buttons (8 shown)")
end)

TestRunner:test("opened from a window, the chips that window has no use for say so", function()
    local pm = world()
    pm:showToolbarButtonsManager(nil, { scope = true, spoiler = true, book_tools = false })
    TestRunner:assertEqual(listRow(pm, "scope").mandatory, "not in this window")
    TestRunner:assertEqual(listRow(pm, "spoiler").mandatory, "not in this window")
    TestRunner:assertEqual(listRow(pm, "book_tools").mandatory, "look things up in the text")
end)

print("")
print("  [The Reply box]")

local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
local function reply(chips, saved, dismissed)
    local has = {}
    for id in chips:gmatch("%S+") do has[id] = { name = id } end
    local rows = ChatGPTViewer.replyRows(has, { name = "close" }, { name = "send" }, saved, dismissed)
    local lines = {}
    for i, one in ipairs(rows) do
        local names = {}
        for j, button in ipairs(one) do names[j] = button.name end
        lines[i] = table.concat(names, " ")
    end
    return table.concat(lines, " | "), rows
end

TestRunner:test("as shipped: Web, Text, Quick, Attach, then Close and Send", function()
    local line, rows = reply("web_search book_tools quick attach")
    TestRunner:assertEqual(line, "web_search book_tools quick attach | close send")
    TestRunner:assertEqual(rows[1][1].font_size, 16)
    line, rows = reply("web_search quick attach")
    TestRunner:assertEqual(line, "web_search quick attach | close send", "a chat with nothing to search has no Text")
    TestRunner:assertEqual(rows[1][1].font_size, 18, "three have more room")
    TestRunner:assertEqual(rows[2][1].font_size, nil)
end)

TestRunner:test("the toolbar's order, and Send on the side it has there", function()
    TestRunner:assertEqual((reply("web_search book_tools quick attach",
        { "send", "attach", "scope", "spoiler", "quick", "domain", "web_search", "book_tools" })),
        "attach quick web_search book_tools | send close")
    TestRunner:assertEqual((reply("web_search book_tools quick attach",
        { "attach", "scope", "spoiler", "quick", "domain", "web_search", "send", "book_tools" })),
        "attach quick web_search book_tools | close send")
end)

TestRunner:test("a chip hidden in the toolbar stays in the Reply box", function()
    local off = { "domain", "web_search", "book_tools", "scope", "attach", "spoiler" }
    TestRunner:assertEqual((reply("web_search book_tools quick attach", { "quick", "send" }, off)),
        "web_search book_tools quick attach | close send")
    -- (what is shown decides Send's side: here it is the first of two)
    TestRunner:assertEqual((reply("web_search book_tools quick attach", { "send", "quick" }, off)),
        "web_search book_tools quick attach | send close")
end)

TestRunner:test("the box asks for the list as it is now, and its gear has the list's row", function()
    local text = source("koassistant/ui/chatgptviewer.lua")
    local from = assert(text:find("function ChatGPTViewer:askAnotherQuestion()", 1, true))
    local body = text:sub(from, assert(text:find("\nend\n", from, true)))
    TestRunner:assertTrue(body:find('current_instance:_setting("session_chips"),\n        current_instance:_setting("_dismissed_session_chips")),', 1, true) ~= nil)
    TestRunner:assertTrue(body:find("web_search = web_btn, book_tools = tools_btn, quick = quick_btn, attach = attach_btn", 1, true) ~= nil,
        "each chip under the id the list has for it")
    TestRunner:assertTrue(body:find(":showToolbarButtonsManager(", 1, true) ~= nil)
end)

print("")
print("  [The input window]")

-- The window's own walk, cut from its source: what the row holds comes from
-- the reader's list alone
local dialogs = source("koassistant/ui/dialogs.lua")
local reader = assert(dialogs:match("(local function toolbarButtons%(plugin, features%).-\nend\n)"), "the reader of the list")
local walk = assert(dialogs:match("(        chip_defs%[Constants%.TOOLBAR_SEND%] = .-)        local n_controls = #top_chip_row"), "the walk")
local function inputRow(features, builds, settings)
    local chunk = "local Constants, plugin, configuration, chip_defs, send_button = ...\nlocal on_row = {}\n" .. reader .. walk
        .. "\nreturn top_chip_row"
    local chip_defs = {}
    for _idx, id in ipairs(Constants.SESSION_CHIP_IDS) do
        chip_defs[id] = function()
            if builds and not builds[id] then return nil end
            return { name = id }
        end
    end
    local plugin = settings and { settings = { readSetting = function(_s, k) return k == "features" and settings or nil end } }
    local made = assert((loadstring or load)(chunk))(Constants, plugin, { features = features }, chip_defs, { name = "send" })
    local names = {}
    for i, button in ipairs(made) do names[i] = button.name end
    return table.concat(names, " ")
end

TestRunner:test("the row is the reader's list, Send where they put it", function()
    TestRunner:assertEqual(inputRow({}), SHIPPED)
    TestRunner:assertEqual(inputRow({ session_chips = { "send", "attach", "domain" },
        _dismissed_session_chips = { "web_search", "book_tools", "quick", "scope", "spoiler" } }), "send attach domain")
end)

TestRunner:test("a chip this chat has no use for takes no place", function()
    TestRunner:assertEqual(inputRow({}, { domain = true, web_search = true, quick = true, attach = true }),
        "domain web_search quick attach send", "a general chat")
end)

TestRunner:test("the settings as they are now, whatever the window's own copy says", function()
    TestRunner:assertEqual(inputRow({ session_chips = { "domain" } }, nil,
        { session_chips = { "send", "quick" }, _dismissed_session_chips = { "domain", "web_search", "book_tools", "scope",
            "attach", "spoiler" } }), "send quick")
end)

TestRunner:test("one list: the old one is gone, the gear's row opens the shared screen and the window is built again", function()
    TestRunner:assertEqual(dialogs:find("showSessionChipsManager", 1, true), nil)
    local from = assert(dialogs:find('text = _("Toolbar Buttons…"), callback = function()', 1, true))
    local body = dialogs:sub(from, assert(dialogs:find("            end }})", from, true)))
    TestRunner:assertTrue(body:find(":showToolbarButtonsManager(function()", 1, true) ~= nil)
    TestRunner:assertTrue(body:find("refreshInputDialog()", 1, true) ~= nil)
    -- the three chips a window can lack are the ones whose builder answers nil
    for _idx, id in ipairs({ "book_tools", "scope", "spoiler" }) do
        TestRunner:assertTrue(body:find("\n                    " .. id .. " = not ", 1, true) ~= nil, id)
    end
end)

print("")
print("  [Settings]")

TestRunner:test("a row of its own under Menus & Buttons, the last of the Input dialogs' group", function()
    local Schema = require("koassistant.ui.settings_schema")
    local function find(id, items)
        for _idx, item in ipairs(items or Schema.items) do
            if item.id == id then return item, _idx, items end
            local below, at, list = nil, nil, nil
            if item.items then below, at, list = find(id, item.items) end
            if below then return below, at, list end
        end
    end
    local door, at, list = find("toolbar_buttons")
    TestRunner:assertEqual(list, find("menus_and_buttons").items, "on the Menus & Buttons screen")
    TestRunner:assertEqual(list[at - 1].id, "input_dialog_actions")
    TestRunner:assertEqual(list[at - 1].separator, nil)
    TestRunner:assertEqual(door.separator, true)
    TestRunner:assertEqual(list[at + 1].type, "header")
    TestRunner:assertEqual(door.keep_menu_open, true)
    local function label(features)
        return door.text_func({ settings = { readSetting = function() return features end } })
    end
    TestRunner:assertEqual(label({}), "Toolbar Buttons: 8")
    TestRunner:assertEqual(label({ session_chips = { "send" }, _dismissed_session_chips = { "domain", "web_search",
        "book_tools", "quick", "scope", "attach", "spoiler" } }), "Toolbar Buttons: 1")
    TestRunner:assertEqual(door.callback, "showToolbarButtons")
    TestRunner:assertTrue(source("main.lua"):find("function AskGPT:showToolbarButtons(touchmenu_instance)", 1, true) ~= nil,
        "the row's method exists")
end)

-- Put back what was there: one process runs every test file
ui:restore()
for _idx, name in ipairs(MODULES) do package.loaded[name] = saved_modules[name] end
package.loaded[MENU] = saved_menu
UIManager.nextTick = saved_tick

TestRunner:summary()
return TestRunner.failed == 0
