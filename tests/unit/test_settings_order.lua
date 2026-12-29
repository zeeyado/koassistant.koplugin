-- The Settings menu's order (B1077; koassistant/ui/settings_order.lua): every row of the
-- schema has one home, a page is one screen, a door leads to a row that stands elsewhere,
-- and whatever in the code names a page or a path names one there is.
--
-- And the rows that stand for more than one stored setting ("Show Highlighted Text" for two switches,
-- "Image Model" for six lists): on one of their choices whatever is stored, and a pick
-- writes what the older rows wrote. No stored key and no default changed with the order.
--
-- Run: lua tests/unit/test_settings_order.lua  (or lua tests/run_tests.lua --unit)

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
print("  Unit Tests: the Settings menu's order")
print(string.rep("=", 50))

local Schema = require("koassistant.ui.settings_schema")
local SettingsOrder = require("koassistant.ui.settings_order")
local SettingsManager = require("koassistant.ui.settings_manager")

local eq = function(got, want, what) TestRunner:assertEqual(got, want, what) end
local truthy = function(got, what) TestRunner:assertTrue(got, what) end

-- Every row the schema has, in its own order
local function rowsOf(list, out)
    out = out or {}
    for _idx, item in ipairs(list) do
        if item.id then out[#out + 1] = item else rowsOf(item.items, out) end
    end
    return out
end
-- Every page of the menu with its rows, the first level's list too
local pages = {}
local function walk(items, page, depth)
    pages[#pages + 1] = { page = page, items = items, depth = depth }
    for _idx, item in ipairs(items) do
        if item.items then walk(item.items, item, depth + 1) end
    end
end
walk(Schema.items, nil, 0)

local function files()
    local pipe = assert(io.popen("cd '" .. PLUGIN_DIR .. "' && find koassistant main.lua -name '*.lua'"))
    local out = {}
    for path in pipe:lines() do
        local handle = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
        out[#out + 1] = { path = path, text = handle:read("*a") }
        handle:close()
    end
    pipe:close()
    truthy(#out > 100, "the plugin's files were read")
    return out
end

print("\n  [Where a row stands]")

TestRunner:test("every row of the schema has one home: on one page, or in the list of the row that stands for it", function()
    local homes = {}
    local function home(id, where) homes[id] = homes[id] or {} table.insert(homes[id], where) end
    for _idx, one in ipairs(pages) do
        for _i, item in ipairs(one.items) do
            if not item.door then
                home(item.id, one.page and one.page.id or "the first level")
                for _j, row in ipairs(item.foot_rows or {}) do home(row.id, "the end of " .. item.id) end
            end
        end
    end
    local rows = rowsOf(Schema.rows)
    truthy(#rows > 250, "the rows: " .. #rows)
    for _idx, row in ipairs(rows) do
        local where = homes[row.id] or {}
        if Schema.holder[row.id] then
            eq(#where, 0, row.id .. " is changed on " .. Schema.holder[row.id].id .. ", and stands nowhere itself")
        else
            eq(#where, 1, row.id .. " stands on: " .. table.concat(where, ", "))
        end
    end
end)

TestRunner:test("a page is one screen of ten rows; Privacy & Data alone is longer; the first level is what opens, then two pages of settings", function()
    for _idx, one in ipairs(pages) do
        local id = one.page and one.page.id
        if id and id ~= "privacy_data" then
            truthy(#one.items >= 2 and #one.items <= 10, id .. " has " .. #one.items .. " rows")
        end
        if id then truthy(one.depth <= 2, id .. " is a page inside a page of the first level at the most") end
    end
    eq(#Schema:getItemById("privacy_data").items, 14, "the eight kinds together, and what belongs to them")
    eq(#SettingsOrder.OPEN, 10)
    eq(#Schema.settings, 20)
    eq(#Schema.items, 30)
    for i, item in ipairs(Schema.settings) do eq(Schema.items[10 + i], item, "the settings follow what opens") end
end)

TestRunner:test("signs stand on the first level alone, on every row of it, and no two pages have the same", function()
    local seen = {}
    for _idx, one in ipairs(pages) do
        for _i, item in ipairs(one.items) do
            if one.page then
                eq(item.emoji, nil, item.id .. " stands inside a page")
            else
                truthy(type(item.emoji) == "string" and item.emoji ~= "", item.id .. " has its sign")
                if item.items then
                    eq(seen[item.emoji], nil, item.id .. " has the sign of " .. tostring(seen[item.emoji]))
                    seen[item.emoji] = item.id
                end
            end
        end
    end
end)

TestRunner:test("a door is the same row again, on another page than its home", function()
    local doors = 0
    for _idx, one in ipairs(pages) do
        local on_page = {}
        for _i, item in ipairs(one.items) do
            eq(on_page[item.id], nil, item.id .. " twice on one page")
            on_page[item.id] = true
            if item.door then
                doors = doors + 1
                local row = Schema:getItemById(item.id)
                truthy(row ~= item and not row.door, item.id)
                -- (the wiki's Settings Reference says where its home is)
                truthy(type(row.name or row.text) == "string", item.id .. " has a name of its own")
                for key, value in pairs(row) do
                    -- (a page puts a line under its own copy)
                    if key ~= "separator" then eq(item[key], value, item.id .. ": " .. key) end
                end
                local above = Schema.above[item.id]
                truthy(above[#above] ~= one.page, item.id .. " has its home here")
            end
        end
    end
    truthy(doors >= 10, "doors: " .. doors)
end)

TestRunner:test("a short panel holds rows of its own page, in groups, and few of them", function()
    local panels = 0
    for _idx, one in ipairs(pages) do
        if one.page and one.page.quick then
            panels = panels + 1
            local on_page, many = {}, 0
            local function note(items)
                for _i, item in ipairs(items) do
                    on_page[item.id] = true
                    if item.items then note(item.items) end
                end
            end
            note(one.items)
            for _g, group in ipairs(one.page.quick) do
                truthy(#group > 0, one.page.id)
                for _i, id in ipairs(group) do
                    many = many + 1
                    truthy(on_page[id], id .. " stands on " .. one.page.id)
                end
            end
            truthy(many <= 6, one.page.id .. " has " .. many)
        end
    end
    eq(panels, 4, "Text from the picture of a page, the dictionary, Translate, the Minimal Popup")
    -- a window of its own in the panel's place, over the page's rows
    local page = Schema:getItemById("xray_settings_menu")
    eq(page.quick, nil)
    eq(type(require(page.window).show), "function")
end)

print("\n  [What names a place in the settings]")

TestRunner:test("a path is made of the menu's own words; a row that is changed on another one is there", function()
    eq(Schema.pathOf("dictionary_answer"), "Settings → Dictionary → Answer Display")
    eq(Schema.pathOf("dictionary_text_mode"), "Settings → Dictionary → Answer Display → " .. Schema:getItemById("dictionary_text_mode").text)
    eq(Schema.pathOf("dictionary_bypass_action"), "Settings → Text Selection → Dictionary Bypass", "a part of a joined row")
    eq(Schema.pathOf("long_highlight_threshold"), "Settings → Answer Windows → Show Highlighted Text → Long Highlight Threshold", "a row at the end of a list")
    eq(Schema.pathOf("gestures_screen"), "Settings → Menus & Buttons → Gestures", "without the dots of a row that opens something")
    eq(Schema.pathOf("setup_wizard"), "Settings → Setup Wizard")
    eq(Schema.pathOf("api_keys", "Groq"), "Settings → Model & Keys → Providers & Keys → Groq", "a row that no schema has")
end)

TestRunner:test("what one provider alone has stands on that provider's page, and away from it carries the provider's name", function()
    local ModelLists = require("koassistant.request.model_lists")
    local many = 0
    for _idx, row in ipairs(rowsOf(Schema.rows)) do
        eq(row.provider, row.id:match("^(%a+)_region$") or row.provider, row.id .. " is one provider's")
        if row.provider then
            many = many + 1
            eq(Schema.above[row.id][1].id, "model_and_keys", row.id)
            local listed = false
            for _i, one in ipairs(Schema:getItemById("api_keys").foot_rows) do listed = listed or one == row end
            truthy(listed, row.id .. " is known by the row Providers & Keys")
            local name = ModelLists.providerName(row.provider)
            truthy(ModelLists.providerKind(row.provider) ~= nil, row.id .. ": " .. row.provider .. " is a provider")
            eq(Schema.pathOf(row.id), "Settings → Model & Keys → Providers & Keys → " .. name .. " → " .. row.text)
            eq(row.quick_text, name .. " " .. row.text, row.id .. " among the rows of a panel")
        end
    end
    eq(many, 5)
end)

TestRunner:test("whatever the code sends a reader to is there, and has a name that needs no settings to be read", function()
    local paths, screens = {}, {}
    for _idx, file in ipairs(files()) do
        if file.path ~= "koassistant/ui/settings_order.lua" and file.path ~= "koassistant/ui/settings_schema.lua" then
            for _i, call in ipairs({ 'pathOf%("([%w_]+)"[,%)]', 'settingPath%("([%w_]+)"[,%)]' }) do
                for id in file.text:gmatch(call) do paths[id] = file.path end
            end
            for _i, call in ipairs({ 'onKOAssistantSettings%("([%w_]+)"', 'settings = "([%w_]+)",', 'settingsDoor%("([%w_]+)"',
                    'QuickPanel%.show%([%w_]+, "([%w_]+)"', 'panel = "([%w_]+)",' }) do
                for id in file.text:gmatch(call) do
                    -- (a gesture's name is no page's)
                    if not id:find("^koassistant_") then screens[id] = file.path end
                end
            end
        end
    end
    local many = 0
    for id, path in pairs(paths) do
        many = many + 1
        local item = Schema.holder[id] or Schema.by_id[id]
        truthy(item ~= nil, path .. " names " .. id)
        local way = { item }
        for _i, page in ipairs(Schema.above[item.id] or {}) do way[#way + 1] = page end
        for _i, row in ipairs(way) do
            truthy(type(row.name or row.text) == "string", id .. ": " .. row.id .. " has a name of its own")
        end
    end
    truthy(many >= 12, "paths: " .. many)
    many = 0
    for id, path in pairs(screens) do
        many = many + 1
        truthy(Schema.by_id[id] ~= nil, path .. " opens " .. id)
    end
    truthy(many >= 8, "screens: " .. many)
end)

TestRunner:test("no text on a screen names a page that is gone", function()
    local gone = { "Display Settings", "Chat & Export", "Saved Answers & Anki", "Highlight Settings", "AI Language Settings",
        "Quick Answer Preset", "Advanced → Image Generation", "Provider Settings", "API Keys & Auth", "Test Connection",
        "Test provider", "Add custom provider", "Manage custom providers", "Fetch models" }
    for _idx, file in ipairs(files()) do
        for text in file.text:gmatch('_%("(.-)"%)') do
            for _i, words in ipairs(gone) do
                eq(text:find(words, 1, true), nil, file.path .. ": " .. words)
            end
        end
    end
end)

print("\n  [Rows that stand for several settings]")

-- A plugin as the rows see it: what is stored, and who was told of a change
local function plugin(features)
    local store = { features = features or {} }
    return {
        settings = {
            data = store,
            readSetting = function(_self, key) return store[key] end,
            saveSetting = function(_self, key, value) store[key] = value end,
            flush = function() end,
        },
        updated = 0,
        updateConfigFromSettings = function(self) self.updated = self.updated + 1 end,
    }, store.features
end

-- Every value a part of a joined row can have had: nothing stored, on and off, each choice
local function valuesOf(row)
    local values = { "nothing" }
    if row.type == "toggle" then values[2], values[3] = true, false end
    for _idx, option in ipairs(row.options or {}) do values[#values + 1] = option.value end
    return values
end

-- Runs fn with every state the parts of a joined row can be in
local function everyState(row, fn)
    local function go(i, stored)
        if i > #row.of then return fn(stored) end
        for _idx, value in ipairs(valuesOf(Schema:getItemById(row.of[i]))) do
            local longer = {}
            for k, v in pairs(stored) do longer[k] = v end
            if value ~= "nothing" then longer[row.of[i]] = value end
            go(i + 1, longer)
        end
    end
    go(1, {})
end

local function joined()
    local out = {}
    for _id, row in pairs(Schema.by_id) do
        if row.of and row.options then out[#out + 1] = row end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

TestRunner:test("whatever is stored, the row is on one of its choices, and each choice is a state of its own", function()
    local ids = {}
    for _idx, row in ipairs(joined()) do
        ids[#ids + 1] = row.id
        local reached = {}
        everyState(row, function(stored)
            local p = plugin(stored)
            local option = SettingsManager:currentOption(p, row, Schema)
            truthy(option ~= nil, row.id .. " is on none of its choices")
            reached[option] = true
        end)
        for _i, option in ipairs(row.options) do truthy(reached[option], row.id .. ": a choice nobody can be on") end
    end
    eq(table.concat(ids, " "), "auto_save exact_hits passive_marking recap_reminder show_quote upcoming_entities")
end)

TestRunner:test("a pick writes the settings behind it and nothing else, whatever was stored; the others keep their values", function()
    for _idx, row in ipairs(joined()) do
        everyState(row, function(stored)
            for i, option in ipairs(row.options) do
                local features = {}
                for k, v in pairs(stored) do features[k] = v end
                local p, now = plugin(features)
                local menu_item = SettingsManager:createMenuItem(p, row, Schema)
                local choice = menu_item.sub_item_table[i]
                local before = {}
                for _j, id in ipairs(row.of) do before[id] = SettingsManager:valueOf(p, Schema:getItemById(id)) end
                local told = {}
                local kept = {}
                for _j, id in ipairs(row.of) do
                    local part = Schema:getItemById(id)
                    kept[id] = part.on_change
                    if part.on_change then part.on_change = function(value) told[id] = { value } end end
                end
                choice.callback()
                for _j, id in ipairs(row.of) do Schema:getItemById(id).on_change = kept[id] end
                truthy(choice.checked_func(), row.id .. ": the pick is the choice it is on")
                for _j, id in ipairs(row.of) do
                    local value = SettingsManager:valueOf(p, Schema:getItemById(id))
                    local want = option.set[id]
                    if want == nil then want = before[id] end
                    eq(value, want, row.id .. " → " .. id)
                    eq(told[id] ~= nil, kept[id] ~= nil and value ~= before[id], id .. " is told when it changed")
                    if value == before[id] then eq(now[id], stored[id], id .. " is not written for nothing") end
                end
                eq(p.updated, 1)
            end
        end)
    end
end)

TestRunner:test("each row says its name and its value; as shipped it says what the older rows were on", function()
    local shipped = {}
    for _idx, row in ipairs(joined()) do
        shipped[#shipped + 1] = SettingsManager:createMenuItem(plugin(), row, Schema).text_func()
    end
    eq(table.concat(shipped, " | "), table.concat({
        "Auto-save Chats: All chats", "Open Entries As: Footnote panel", "Underline Names: After 10 unseen pages",
        "Recap Reminder: Off", "Show Highlighted Text: Only when short", "Names from Later Pages: Name only",
    }, " | "))
    local p = plugin({ enable_recap_reminder = true, recap_reminder_days = 1 })
    eq(SettingsManager:createMenuItem(p, Schema:getItemById("recap_reminder"), Schema).text_func(), "Recap Reminder: After 1 day")
end)

TestRunner:test("the row of one choice stands at the end of the list, under a line, and is grayed out beside the others", function()
    local p, features = plugin()
    local quote = SettingsManager:createMenuItem(p, Schema:getItemById("show_quote"), Schema)
    local list = quote.sub_item_table
    eq(#list, 4)
    eq(list[3].separator, true)
    eq(list[4].text_func(), "Long Highlight Threshold: 280")
    eq(list[4].opens_dialog, true, "a popup of this list makes room for its box")
    eq(list[4].enabled_func(), true, "Only when short")
    list[1].callback()
    eq(list[4].enabled_func(), false, "Always")
    eq(features.hide_long_highlights, false)
    list[3].callback()
    eq(list[4].enabled_func(), false, "Never")
end)

TestRunner:test("a switch that says the opposite of what is stored: on as shipped is off, a tap stores the other", function()
    for _idx, id in ipairs({ "dictionary_disable_auto_save", "translate_disable_auto_save" }) do
        local row = Schema:getItemById(id)
        eq(row.default, true, "the stored setting is the old one")
        local p, features = plugin()
        local item = SettingsManager:createMenuItem(p, row, Schema)
        eq(item.checked_func(), false, id .. ": not saved as shipped")
        item.callback()
        eq(features[id], false)
        eq(item.checked_func(), true)
        item.callback()
        eq(features[id], true)
        eq(item.checked_func(), false)
    end
end)

-- (the pictures' code asks for LuaSocket's mime, which a plain Lua has not)
local PICTURES = { "mime", "koassistant.images.image_generator", "koassistant.images.image_options" }
TestRunner:test("the image model's row is the picked provider's: its model, its list; none while nobody draws", function()
    local kept = {}
    for _idx, name in ipairs(PICTURES) do kept[name] = package.loaded[name] end
    package.loaded.mime = kept.mime or { b64 = function(s) return s end, unb64 = function(s) return s end }
    local ran, why = pcall(function()
        local row = Schema:getItemById("image_gen_model")
        local p, features = plugin({ provider = "anthropic", image_gen_provider = "xai" })
        local item = SettingsManager:createMenuItem(p, row, Schema)
        truthy(item.enabled_func())
        truthy(item.text_func():find("^Model: Default %("), item.text_func())
        local list = item.sub_item_table_func()
        truthy(#list >= 2, "xAI's models")
        list[2].callback()
        eq(features.image_gen_model_xai, Schema:getItemById("image_gen_model_xai").options[2].value)
        eq(features.image_gen_model_openai, nil, "the others keep theirs")
        features.image_gen_provider = "openai"
        truthy(item.text_func():find("^Model: Default %("), "another provider, its own model")
        features.image_gen_provider = nil
        eq(item.enabled_func(), false, "Anthropic draws nothing")
        eq(item.text_func(), "Model: None")
        eq(#item.sub_item_table_func(), 0)
    end)
    for _idx, name in ipairs(PICTURES) do package.loaded[name] = kept[name] end
    if not ran then error(why, 0) end
end)

TestRunner:test("a row with a box: a tap on the box turns the first of its settings over, a tap on the name opens the list", function()
    local with_box = {}
    for _idx, id in ipairs({ "dictionary_bypass", "highlight_bypass" }) do
        local row = Schema:getItemById(id)
        eq(Schema:getItemById(row.of[1]).type, "toggle", id .. ": the box is a switch")
        local p, now = plugin({ [row.of[2]] = "explain" })
        p.bypassLabel = function() return "a name" end
        p[row.callback] = function() return { { text = "a list" } } end
        p.warnIfLongPressBlocks = function(_self, kind) p.asked = (p.asked or "") .. kind .. " " end
        local menu_item = SettingsManager:createMenuItem(p, row, Schema)
        eq(menu_item.checked_func(), false, id .. ": off as shipped")
        eq(menu_item.callback, nil, id .. ": the name does nothing but open the list")
        eq(menu_item.sub_item_table_func()[1].text, "a list")
        -- (KOReader's menu calls it with nothing, and draws itself again)
        menu_item.checkmark_callback()
        eq(now[row.of[1]], true)
        eq(menu_item.checked_func(), true)
        eq(p.asked, id:match("^%a+") .. " ", "a long press that does nothing in KOReader is said here too")
        menu_item.checkmark_callback()
        eq(now[row.of[1]], false)
        eq(menu_item.checked_func(), false)
        eq(now[row.of[2]], "explain", id .. ": the action stays")
        eq(p.updated, 2, "each counts at once")
    end
    -- no other row has one: a box beside a short list would say one thing twice
    local function walk(items)
        for _idx, item in ipairs(items) do
            if item.box and not item.door then with_box[#with_box + 1] = item.id end
            if item.items then walk(item.items) end
        end
    end
    walk(Schema.settings)
    eq(table.concat(with_box, " "), "dictionary_bypass highlight_bypass")
end)

TestRunner:test("what a grayed-out row needs is said by the row a reader sees", function()
    local needs = Schema.needsOf(Schema:getItemById("long_highlight_threshold"))
    eq(#needs, 1, "two stored settings, one row")
    eq(needs[1].row.id, "show_quote")
    eq(needs[1].option.label, "Only when short")
    needs = Schema.needsOf(Schema:getItemById("recap_reminder_days"))
    eq(needs[1].row.id, "recap_reminder")
    truthy(needs[1].option ~= nil and type(needs[1].option.label) == "function", "After … days")
    needs = Schema.needsOf(Schema:getItemById("web_search_effort"))
    eq(needs[1].row.id, "enable_web_search")
    eq(needs[1].value, true, "a plain switch")
    eq(#Schema.needsOf(Schema:getItemById("enable_web_search")), 0)
end)

TestRunner:test("no default changed with the order", function()
    local defaults = Schema.getDefaults()
    for path, value in pairs({
        ["features.auto_save_all_chats"] = true, ["features.auto_save_chats"] = true,
        ["features.hide_highlighted_text"] = false, ["features.hide_long_highlights"] = true,
        ["features.dictionary_disable_auto_save"] = true, ["features.translate_disable_auto_save"] = true,
        ["features.dictionary_bypass_enabled"] = false, ["features.highlight_bypass_enabled"] = false,
        ["features.xray_marking"] = true, ["features.xray_marking_density"] = "10",
        ["features.enable_recap_reminder"] = false, ["features.recap_reminder_days"] = 7,
    }) do
        eq(defaults[path], value, path)
    end
end)

print("")
print(string.rep("-", 50))
TestRunner:summary()
return TestRunner.failed == 0
