-- The plugin's own Settings window (koassistant/ui/settings_window.lua): KOReader's menu
-- with our settings alone, the open page's name in its bar, opened on whatever a door asks
-- for by its id. A door in the plugin names a page ("All Settings…" of a panel, a long
-- press, a picker): the window finds every page there is, however deep it lies.
--
-- KOReader's menu is a stand-in that goes in and out of lists as KOReader's does (what it
-- draws is the headless scenario's, s10_settings_walk).
--
-- Run: lua tests/unit/test_settings_window.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  Unit Tests: the plugin's Settings window")
print(string.rep("=", 50))

local eq = function(got, want, what) TestRunner:assertEqual(got, want, what) end
local truthy = function(got, what) TestRunner:assertTrue(got, what) end

-- The widgets it is made of, and what they were last told to draw
local NAMES = {
    "ui/widget/container/centercontainer", "ui/widget/touchmenu", "ui/widget/textwidget", "ui/font",
    "device", "ui/uimanager", "koassistant.ui.settings_window",
    -- (the pictures' code asks for LuaSocket's mime, which a plain Lua has not)
    "mime", "koassistant.images.image_generator", "koassistant.images.image_options",
}
local kept = {}
for _idx, name in ipairs(NAMES) do kept[name] = package.loaded[name] end
package.loaded["koassistant.ui.settings_window"] = nil
package.loaded.mime = kept.mime or { b64 = function(s) return s end, unb64 = function(s) return s end }

local shown = {}
package.loaded["ui/uimanager"] = setmetatable({
    show = function(_self, widget) shown[#shown + 1] = widget end,
    close = function(_self, widget)
        for i = #shown, 1, -1 do if shown[i] == widget then table.remove(shown, i) end end
    end,
}, { __index = kept["ui/uimanager"] })
package.loaded["device"] = setmetatable({ screen = {
    getWidth = function() return 600 end, getHeight = function() return 800 end,
    getSize = function() return { w = 600, h = 800 } end,
} }, { __index = kept["device"] })
package.loaded["ui/font"] = { getFace = function(_self, name) return name end }
package.loaded["ui/widget/container/centercontainer"] = { new = function(_cls, o) return o end }
local names, painted = {}, {}
package.loaded["ui/widget/textwidget"] = { new = function(_cls, o)
    names[#names + 1] = o
    o.getSize = function(self) return { w = math.min(10 * #self.text, self.max_width), h = 20 } end
    o.free = function(self) self.freed = true end
    o.paintTo = function(self, _bb, x, y) painted[#painted + 1] = { text = self.text, x = x, y = y, freed = self.freed } end
    return o
end }

local TouchMenu = {}
TouchMenu.__index = TouchMenu
package.loaded["ui/widget/touchmenu"] = { new = function(_cls, o)
    setmetatable(o, TouchMenu)
    o.item_table_stack, o.drawn = {}, 0
    o.bar = {
        icon_widgets = { { getSize = function() return { w = 60, h = 40 } end } },
        dimen = { h = 44 },
        paintTo = function() painted[#painted + 1] = { text = "the bar" } end,
    }
    o.item_table = o.tab_item_table[1]
    o:updateItems(1)
    return o
end }
function TouchMenu:updateItems() self.drawn = self.drawn + 1 end
function TouchMenu:onMenuSelect(item)
    local list = item.sub_item_table or item.sub_item_table_func and item.sub_item_table_func()
    if list then
        table.insert(self.item_table_stack, self.item_table)
        self.item_table.parent_id = item.menu_item_id
        self.item_table = list
        self:updateItems(1)
    elseif item.callback then
        item.callback(self)
    end
end
function TouchMenu:backToUpperMenu()
    self.item_table = table.remove(self.item_table_stack)
    self:updateItems(1)
end

local Schema = require("koassistant.ui.settings_schema")
local SettingsWindow = require("koassistant.ui.settings_window")

-- A plugin whose every list has one row: what a door opens is told by the window, not by it
local ran = {}
local function plugin(features)
    local store = { features = features or {} }
    return setmetatable({
        settings = {
            data = store,
            readSetting = function(_self, key) return store[key] end,
            saveSetting = function(_self, key, value) store[key] = value end,
            flush = function() end,
        },
    }, { __index = function(_self, name)
        return function() ran[#ran + 1] = name return { { text = "one row" } } end
    end })
end

local function screens(items, out)
    out = out or {}
    for _idx, item in ipairs(items) do
        if item.items then
            out[#out + 1] = item
            screens(item.items, out)
        end
    end
    return out
end

print("\n  [The way to a page]")

TestRunner:test("every page is found, as deep as it lies: each row of the way stands in the list before it", function()
    local all = screens(Schema.settings)
    truthy(#all >= 50, "pages: " .. #all)
    local deepest = 0
    for _idx, page in ipairs(all) do
        local way = SettingsWindow.wayTo(page.id)
        eq(way[#way], page.id)
        deepest = math.max(deepest, #way)
        local list = Schema.settings
        for _i, id in ipairs(way) do
            local found
            for _j, item in ipairs(list) do if item.id == id then found = item end end
            truthy(found ~= nil and found.items ~= nil, page.id .. ": " .. id)
            list = found.items
        end
    end
    eq(deepest, 2)
end)

TestRunner:test("a list opens, a row that runs something is tapped, a switch or a number shows the page it stands on", function()
    local function way(id) return table.concat(SettingsWindow.wayTo(id), " ") end
    eq(way("translate_engine"), "translate_settings translate_engine", "a list of choices")
    eq(way("translation_language"), "translate_settings translation_language", "a list made when asked")
    eq(way("search_settings"), "search_settings", "Search Settings… of a panel: the box to type in")
    eq(way("translate_use_context"), "translate_settings", "a switch")
    eq(way("recap_reminder_days"), "reading_and_library recap_reminder", "a number at the end of a list")
    eq(way("dictionary_bypass_action"), "highlight_settings dictionary_bypass", "a setting another row stands for")
    eq(way(Schema.providerRow("custom_lab")), "model_and_keys api_keys koassistant_provider:custom_lab", "a provider's own page")
    eq(way("qwen_region"), "model_and_keys api_keys koassistant_provider:qwen qwen_region", "what one provider alone has: on its page")
    eq(way("test_connection"), "model_and_keys test_connection", "a row that runs something")
    eq(way("no_such_page"), "", "none of ours: the first page")
    eq(way(nil), "")
end)

print("\n  [The window]")

-- The words painted into the bar at the next drawing
local function name(menu)
    painted = {}
    menu.bar:paintTo({}, 0, 5)
    eq(painted[1].text, "the bar", "KOReader's own drawing first")
    eq(painted[2].freed, nil, "a live widget")
    return painted[2].text, painted[2]
end

TestRunner:test("it holds the settings alone, two pages of ten, under its own name", function()
    shown = {}
    local menu = SettingsWindow.show(plugin())
    eq(#shown, 1)
    eq(shown[1][1], menu)
    eq(menu.width, 600)
    eq(menu.item_table.icon, "appbar.settings")
    eq(#menu.item_table, 20)
    eq(menu.item_table[1].menu_item_id, "search_settings", "nothing of what a tap opens")
    local text, at = name(menu)
    eq(text, "KOAssistant Settings")
    eq(at.x, math.floor((600 - 10 * #text) / 2), "in the middle")
    eq(at.y, 5 + 12)
    eq(names[#names].max_width, 480, "with room for the gear on both sides")
end)

TestRunner:test("the bar says which page is open: a page, a list of choices, a list made when asked, and back", function()
    local menu = SettingsWindow.show(plugin(), "translate_answer")
    eq((name(menu)), "Answer Display")
    menu:backToUpperMenu()
    eq((name(menu)), "Translate")
    menu:backToUpperMenu()
    eq((name(menu)), "KOAssistant Settings")
    menu = SettingsWindow.show(plugin(), "translate_engine")
    eq((name(menu)), "Translate With")
    menu = SettingsWindow.show(plugin({ translation_use_primary = false }), "dictionary_bypass")
    eq((name(menu)), "Dictionary Bypass", "without its value")
    menu = SettingsWindow.show(plugin({ enable_chapter_quiz = true }), "chapter_quiz_menu")
    eq((name(menu)), "Chapter Quiz")
    -- a list inside a plugin's own list has no name of its own: the row it was opened from
    menu.item_table = { { text = "deeper" } }
    menu.item_table_stack[#menu.item_table_stack + 1] = { page_title = "Models" }
    menu:updateItems(1)
    eq((name(menu)), "Models")
    for i = 1, #names - 1 do truthy(names[i].freed or names[i].text ~= "", "each name is freed when the next one comes") end
end)

-- (main.lua's own function, cut from the source: a key saved, a server added, a tier picked
-- and a language ticked all draw their page's rows anew through it)
TestRunner:test("a page whose rows are drawn anew keeps its name", function()
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = f:read("*a")
    f:close()
    local from = assert(src:find("\nfunction AskGPT:refreshTouchMenu(", 1, true))
    local upto = select(2, assert(src:find("\nend\n", from, true)))
    local AskGPT = assert(load("local AskGPT = {}\n" .. src:sub(from + 1, upto) .. "\nreturn AskGPT", "=main.lua (cut)"))()
    local function anew(menu, rows) AskGPT:refreshTouchMenu(menu, function() return rows end) end
    local menu = SettingsWindow.show(plugin(), "api_keys")
    eq((name(menu)), "Providers & Keys")
    anew(menu, { { text = "Anthropic [set]" } })
    eq(menu.item_table[1].text, "Anthropic [set]")
    eq((name(menu)), "Providers & Keys", "not the name of the page above it")
    anew(menu, { { text = "Anthropic" } })
    eq((name(menu)), "Providers & Keys", "the second time too")
    menu:backToUpperMenu()
    eq((name(menu)), "Model & Keys")
    -- a list inside a plugin's own list has none of its own, before and after
    menu = SettingsWindow.show(plugin(), "provider_model")
    local above = (name(menu))
    eq(above, "Model")
    menu.item_table_stack[#menu.item_table_stack + 1] = menu.item_table
    menu.item_table = { { text = "a model" } }
    menu:updateItems(1)
    eq((name(menu)), above)
    anew(menu, { { text = "another model" } })
    eq((name(menu)), above)
    AskGPT:refreshTouchMenu(nil, function() error("nothing to draw") end)
end)

TestRunner:test("a door that names a row to run runs it over its page; what this window does not hold leaves it on the first one", function()
    ran = {}
    local menu = SettingsWindow.show(plugin(), "search_settings")
    eq(table.concat(ran, " "), "searchSettings")
    eq((name(menu)), "KOAssistant Settings")
    menu = SettingsWindow.show(plugin(), "book_hub")
    eq((name(menu)), "KOAssistant Settings", "what a tap opens is in KOReader's menu alone")
    eq(#ran, 1, "and nothing ran")
end)

TestRunner:test("the caller is told once the window is gone", function()
    shown = {}
    local told
    local menu = SettingsWindow.show(plugin(), "minimal_popup_settings", function() told = #shown end)
    eq(told, nil)
    menu.close_callback()
    eq(told, 0, "after it was closed")
    SettingsWindow.show(plugin()).close_callback()
    eq(#shown, 0, "nobody to tell")
end)

for _idx, each in ipairs(NAMES) do package.loaded[each] = kept[each] end

print("")
print(string.rep("-", 50))
TestRunner:summary()
return TestRunner.failed == 0
