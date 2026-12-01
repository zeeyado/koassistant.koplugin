-- A Settings screen as a quick panel (koassistant/ui/quick_panel.lua, B807;
-- the maintainer, 2026-12-01: "long press more qs tiles for more settings,
-- incl translate and dict ... quick access in a nice and organized unified ux
-- way to these settings"), and the panels' own help (B808: "add help/info
-- button to gear in QS/QA panel").
--
-- The panel's dials ARE the Settings rows. Here: every row of Translate
-- Settings and Dictionary Settings becomes a dial with words of its own (run
-- on the real schema), what a tap on each kind of dial does (a stand-in for
-- the dialog and the list popup), the groups, the foot, the help texts and
-- their length, and the wiring in main.lua.
--
-- Run: lua tests/unit/test_quick_panel.lua  (or lua tests/run_tests.lua --unit)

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

local UIManager = require("ui/uimanager")
local Schema = require("koassistant.ui.settings_schema")
local QuickPanel = require("koassistant.ui.quick_panel")

local function read(rel)
    local h = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = h:read("*a")
    h:close()
    return s
end

-- a plugin as the Settings rows see it; the lists a row builds when asked are
-- stood in (they are main.lua's)
local function plugin(features)
    local store = { features = features or {} }
    local p = {
        opened = {},
        lists = {},
        settings = {
            data = store,  -- the Settings rows read and write the file's own table
            readSetting = function(_self, key) return store[key] end,
            saveSetting = function(_self, key, value) store[key] = value end,
            flush = function() end,
        },
        updateConfigFromSettings = function() end,
        getEffectivePrimaryLanguage = function() return "English" end,
        getCombinedLanguages = function() return { "English", "French" } end,
        getLanguageDisplay = function(_self, lang) return lang end,
        syncDictionaryBypass = function() end,
        syncHighlightBypass = function() end,
        warnIfLongPressBlocks = function() end,
        _longPressBlocks = function() return false end,
        patchDictionarySelectionSave = function() end,
    }
    function p:showQuickSettingsPopup(title, items, close_on_select, on_close)
        self.lists[#self.lists + 1] = { title = title, items = items, close_on_select = close_on_select, on_close = on_close }
    end
    function p:onKOAssistantSettings(open_id) self.opened[#self.opened + 1] = open_id or "top" end
    -- any list a row asks the plugin for by name: one ticked choice
    return setmetatable(p, { __index = function(_t, name)
        if type(name) == "string" and name:find("^build") then
            return function()
                return { { text = "A choice", checked_func = function() return true end, callback = function() end, radio = true } }
            end
        end
        if type(name) == "string" and name:find("^toggle") then
            return function() store.features._toggled = (store.features._toggled or 0) + 1 end
        end
    end }), store
end

-- the dialog and the notices, stood in
local shown, closed = {}, {}
local real_show, real_close = UIManager.show, UIManager.close
UIManager.show = function(_self, w) shown[#shown + 1] = w end
UIManager.close = function(_self, w) closed[#closed + 1] = w end
local function reset() shown, closed = {}, {} end

local function buttonsOf(dialog)
    local out = {}
    for _i, row in ipairs(dialog.buttons) do
        for _j, b in ipairs(row) do out[#out + 1] = b end
    end
    return out
end
local function find(dialog, pattern)
    for _i, b in ipairs(buttonsOf(dialog)) do
        if b.text and b.text:find(pattern) then return b end
    end
end

TestRunner:test("every row of Translate Settings and Dictionary Settings is a dial with words of its own", function()
    for _i, screen_id in ipairs({ "translate_settings", "dictionary_settings" }) do
        local p = plugin()
        local groups, screen = QuickPanel.groups(p, screen_id)
        TestRunner:assertTrue(groups ~= nil and #groups >= 3, screen_id .. " has its groups")
        local rows, headers = 0, 0
        for _j, item in ipairs(screen.items) do
            if item.type == "header" then headers = headers + 1 else rows = rows + 1 end
        end
        local dials = 0
        for _j, group in ipairs(groups) do
            for _k, entry in ipairs(group) do
                dials = dials + 1
                local text = QuickPanel.dialText(entry.item, entry.menu_item)
                TestRunner:assertTrue(type(text) == "string" and #text > 3, screen_id .. ": " .. entry.item.id .. " has words")
                if entry.item.type == "toggle" then
                    TestRunner:assertTrue(text:find(": Off$") ~= nil or text:find(": On$") ~= nil,
                        entry.item.id .. " says whether it is on (" .. text .. ")")
                elseif entry.item.type ~= "action" then
                    TestRunner:assertTrue(text:find(" ▾$") ~= nil, entry.item.id .. " opens a list or a number (" .. text .. ")")
                end
            end
        end
        TestRunner:assertEqual(dials, rows, screen_id .. ": every row of the screen is in the panel")
        TestRunner:assertEqual(#groups, headers + (screen.items[1].type == "header" and 0 or 1),
            screen_id .. ": one group per heading (and the rows before the first)")
    end
    TestRunner:assertEqual(QuickPanel.groups(plugin(), "no_such_screen"), nil)
end)

TestRunner:test("a dial's words: a switch, a list by its value, a long value cut", function()
    local toggle = { type = "toggle" }
    TestRunner:assertEqual(QuickPanel.dialText(toggle, { text = "Enable Streaming", checked_func = function() return true end }),
        "Enable Streaming: On")
    TestRunner:assertEqual(QuickPanel.dialText(toggle, { text = "Enable Streaming", checked_func = function() return false end }),
        "Enable Streaming: Off")
    local dropdown = { type = "dropdown" }
    TestRunner:assertEqual(QuickPanel.dialText(dropdown, { text_func = function() return "Translate With: AI model" end }),
        "Translate With: AI model ▾")
    local long = QuickPanel.dialText(dropdown, { text_func = function()
        return "Note Content: " .. string.rep("a very long value ", 4)
    end })
    TestRunner:assertTrue(long:find("…", 1, true) ~= nil and long:find(" ▾$") ~= nil and #long < 60, "cut: " .. long)
    -- a radio row names itself alone: its value is the ticked choice
    TestRunner:assertEqual(QuickPanel.dialText({ type = "radio" }, { text = "Hide Original",
        sub_item_table = { { text = "Never" }, { text = "Always", checked_func = function() return true end } } }),
        "Hide Original: Always ▾")
    TestRunner:assertEqual(QuickPanel.dialText({ type = "action" }, { text_func = function() return "Auto-save: On" end }),
        "Auto-save: On", "a row that runs something keeps its own words")
end)

TestRunner:test("the panel: the groups apart, two dials to a row, the screen's name, the way to the whole screen, Close", function()
    reset()
    local p = plugin()
    local closed_cb = 0
    local dialog = QuickPanel.show(p, "translate_settings", { on_close = function() closed_cb = closed_cb + 1 end })
    TestRunner:assertTrue(dialog ~= nil and shown[1] == dialog, "shown")
    TestRunner:assertEqual(dialog.title, "Translate Settings", "titled as its screen")
    local separators, widest = 0, 0
    for _i, row in ipairs(dialog.buttons) do
        if #row == 0 then separators = separators + 1 end
        widest = math.max(widest, #row)
    end
    TestRunner:assertEqual(widest, 2, "two dials to a row at most")
    local groups = QuickPanel.groups(p, "translate_settings")
    TestRunner:assertEqual(separators, #groups, "a double line between the groups and one above the foot")
    local foot = dialog.buttons[#dialog.buttons]
    TestRunner:assertEqual(foot[1].text .. " | " .. foot[2].text, "All Settings… | Close")
    foot[1].callback()
    TestRunner:assertEqual(p.opened[1], "translate_settings", "All Settings… opens the Settings window on this screen")
    foot[2].callback()
    TestRunner:assertEqual(closed_cb, 1, "Close tells the caller")
    TestRunner:assertTrue(dialog.tap_close_callback ~= nil, "and so does a tap outside")
end)

TestRunner:test("a tap on a switch flips it and draws the panel again; a list opens in the list popup", function()
    reset()
    local p, store = plugin({ translate_use_context = false })
    local dialog = QuickPanel.show(p, "translate_settings")
    local context = find(dialog, "^Include Surrounding Context: Off")
    TestRunner:assertTrue(context ~= nil, "the switch reads Off")
    context.callback()
    TestRunner:assertEqual(store.features.translate_use_context, true, "the setting is written, as the Settings row writes it")
    TestRunner:assertTrue(closed[1] == dialog and #shown == 2, "the panel is drawn again")
    TestRunner:assertTrue(find(shown[2], "^Include Surrounding Context: On") ~= nil, "with the new value")
    -- a list: the quick list popup, the Settings row's own choices; a pick draws the panel again
    local engine = find(shown[2], "^Translate With: AI model")
    TestRunner:assertTrue(engine ~= nil, "Translate With reads its value")
    engine.callback()
    local list = p.lists[1]
    TestRunner:assertEqual(list.title, "Translate With")
    TestRunner:assertEqual(#list.items, 2, "AI model and Google Translate")
    TestRunner:assertEqual(list.close_on_select, true, "one pick closes it")
    list.items[2].callback()
    TestRunner:assertEqual(store.features.translate_engine, "machine", "the pick is the Settings row's")
    list.on_close()
    TestRunner:assertEqual(#shown, 3, "and the panel is drawn again")
    TestRunner:assertTrue(find(shown[3], "^Translate With: Google Translate") ~= nil)
    -- once per panel: a row's own code and the tap may both ask
    list.on_close()
    TestRunner:assertEqual(#shown, 3, "a panel is drawn again once")
end)

TestRunner:test("a held dial shows its row's help; a row that runs something runs the row's own code", function()
    reset()
    local p, store = plugin()
    local dialog = QuickPanel.show(p, "translate_settings")
    local engine = find(dialog, "^Translate With")
    TestRunner:assertTrue(engine.hold_callback ~= nil, "a row with help has a hold")
    engine.hold_callback()
    TestRunner:assertTrue(type(shown[2].text) == "string" and shown[2].text:find("Google", 1, true) ~= nil, "the help is the row's own")
    local auto = find(dialog, "^Auto%-save Translations as Notes")
    TestRunner:assertTrue(auto ~= nil, "the auto-save row is there")
    auto.callback()
    TestRunner:assertEqual(store.features._toggled, 1, "its own function ran")
    TestRunner:assertEqual(#shown, 3, "and the panel is drawn again")
end)

TestRunner:test("the caller's own rows stand above the foot (the open book's values)", function()
    reset()
    local ran = 0
    local dialog = QuickPanel.show(plugin(), "dictionary_settings", {
        rows = function() return { { text = "This Book's Languages…", callback = function() ran = ran + 1 end } } end,
    })
    local n = #dialog.buttons
    TestRunner:assertEqual(dialog.buttons[n - 1][1].text, "This Book's Languages…")
    TestRunner:assertEqual(#dialog.buttons[n - 2], 0, "under the double line")
    dialog.buttons[n - 1][1].callback()
    TestRunner:assertEqual(ran, 1)
end)

TestRunner:test("how a panel is used: a few sentences each, and a row of the gear that shows them", function()
    for _i, which in ipairs({ "settings", "actions" }) do
        local text = QuickPanel.helpText(which)
        TestRunner:assertTrue(#text > 80 and #text < 420, which .. ": short (" .. #text .. " bytes)")
        TestRunner:assertTrue(text:find("Tap", 1, true) ~= nil and text:find("Hold", 1, true) ~= nil and text:find("gear", 1, true) ~= nil,
            which .. ": a tap, a hold and the gear")
        TestRunner:assertTrue(text:find("\226\128\148", 1, true) == nil, which .. ": no em dash")
    end
    TestRunner:assertTrue(QuickPanel.helpText("settings") ~= QuickPanel.helpText("actions"))
    reset()
    local closed_menu = 0
    local row = QuickPanel.helpRow("settings", function() closed_menu = closed_menu + 1 end)
    TestRunner:assertEqual(row[1].text, "How to Use This Panel")
    row[1].callback()
    TestRunner:assertEqual(closed_menu, 1, "the gear menu closes first")
    TestRunner:assertEqual(shown[1].text, QuickPanel.helpText("settings"))
end)

TestRunner:test("the wiring: the two tiles' hold, the gears' help rows, the Settings window on a screen", function()
    local main = read("main.lua")
    TestRunner:assertTrue(main:find('hold_callback = holdPanel("translate_settings")', 1, true) ~= nil,
        "a hold on the Translate tile opens Translate Settings' panel")
    TestRunner:assertTrue(main:find('hold_callback = holdPanel("dictionary_settings")', 1, true) ~= nil,
        "a hold on the Dictionary tile opens Dictionary Settings' panel")
    local _s, help_rows = main:gsub('require%("koassistant%.ui%.quick_panel"%)%.helpRow%(', "")
    TestRunner:assertEqual(help_rows, 2, "the Quick Settings gear and the Quick Actions gear")
    TestRunner:assertTrue(main:find("function AskGPT:onKOAssistantSettings(open_id)", 1, true) ~= nil
        and main:find("main_menu:onMenuSelect(open_item)", 1, true) ~= nil, "the Settings window opens on a named screen")
    -- both screens are top-level rows of the schema, which is what that opening needs
    for _i, screen_id in ipairs({ "translate_settings", "dictionary_settings" }) do
        local top = false
        for _j, item in ipairs(Schema.items) do
            if item.id == screen_id then top = true end
        end
        TestRunner:assertTrue(top, screen_id .. " is a top-level screen")
    end
    -- one copy of the list-popup shaping
    local image = read("koassistant/images/image_options.lua")
    TestRunner:assertTrue(image:find('require("koassistant.ui.quick_panel").popupItems(items)', 1, true) ~= nil,
        "the picture popup shapes its lists through the same function")
end)

UIManager.show, UIManager.close = real_show, real_close

return TestRunner:summary()
