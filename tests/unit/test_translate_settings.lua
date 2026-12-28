-- The translation language is ONE control, and every door runs the reader's
-- Translate.
--
-- Settings showed a switch ("Translate to Primary Language") and, under it, a
-- list whose first row was that same choice. Unticking the switch alone
-- changed nothing (the stored language was still the "follow" value), and
-- the list, the Settings row and the resolver each spelled the rule: a stored
-- language whose switch had never been written was ticked in the list while
-- translations went into the primary language. Now there is the list alone,
-- and one rule (SystemPrompts.translationFollowsPrimary) that the resolver,
-- the row's label and the list's ticks all read. The list is main.lua's own
-- buildTranslationLanguageMenu, cut from the source and run on a stand-in.
--
-- And Translate Page and the Translate row of a window's selection popup ran
-- the shipped Translate whatever the reader had set in the action's editor
-- (a stronger model, a behavior), where the highlight menu and the bypass ran
-- the edited one (B438).
--
-- Run: lua tests/unit/test_translate_settings.lua  (or lua tests/run_tests.lua --unit)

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
print("  The translation language, and whose Translate runs")
print(string.rep("=", 50))

local SystemPrompts = require("koassistant.prompts.system_prompts")
local Schema = require("koassistant.ui.settings_schema")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local function source(rel)
    local handle = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local text = handle:read("*a")
    handle:close()
    return text
end
local main_src = source("main.lua")
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end

-- a plugin as the Settings rows and the list see it
local function plugin(features, methods)
    local store = { features = features }
    local p = {
        settings = {
            readSetting = function(_self, key) return store[key] end,
            saveSetting = function(_self, key, value) store[key] = value end,
            flush = function() end,
        },
        getEffectivePrimaryLanguage = function() return "English" end,
        getCombinedLanguages = function() return { "English", "French", "German" } end,
        getLanguageDisplay = function(_self, lang) return lang end,
    }
    for name, fn in pairs(methods or {}) do p[name] = fn end
    return p, store
end

local function row(id, items)
    for _idx, item in ipairs(items or Schema.items) do
        if item.id == id then return item end
        local below = item.items and row(id, item.items)
        if below then return below end
    end
    return nil
end

-- The stored states a reader can be in: what was written by the list, by the
-- old switch alone, or never.
local STATES = {
    { name = "nothing stored",                           f = {},                                                                       follows = true },
    { name = "the list's Follow Answers row",            f = { translation_use_primary = true, translation_language = "__PRIMARY__" }, follows = true },
    { name = "a language picked in the list",            f = { translation_use_primary = false, translation_language = "French" },     follows = false },
    { name = "the old switch unticked, nothing picked",  f = { translation_use_primary = false, translation_language = "__PRIMARY__" }, follows = true },
    { name = "a language stored, the switch never",      f = { translation_language = "French" },                                      follows = true },
    { name = "the switch ticked over a stored language", f = { translation_use_primary = true, translation_language = "French" },      follows = true },
    { name = "an empty language",                        f = { translation_use_primary = false, translation_language = "" },           follows = true },
}

TestRunner:test("one rule says whether translations follow the primary language, and the resolver reads it", function()
    for _idx, state in ipairs(STATES) do
        TestRunner:assertEqual(SystemPrompts.translationFollowsPrimary(state.f), state.follows, state.name)
        local config = { user_languages = "English, German" }
        for k, v in pairs(state.f) do config[k] = v end
        TestRunner:assertEqual(SystemPrompts.getEffectiveTranslationLanguage(config),
            state.follows and "English" or "French", state.name .. ": what a translation uses")
    end
    TestRunner:assertEqual(SystemPrompts.translationFollowsPrimary(nil), true, "no settings at all")
end)

TestRunner:test("Settings has the list alone: no switch beside it, the row never greyed", function()
    TestRunner:assertEqual(row("translation_use_primary"), nil, "the switch is gone")
    local list = row("translation_language")
    TestRunner:assertTrue(list ~= nil, "the list's row")
    TestRunner:assertEqual(list.depends_on, nil, "nothing greys it")
    TestRunner:assertEqual(list.callback, "buildTranslationLanguageMenu")
    -- the key the list writes still has no default of its own: unset reads as follow
    TestRunner:assertEqual(Schema.getDefaults()["features.translation_use_primary"], nil)
end)

TestRunner:test("the row names the language a translation uses, under one name", function()
    local list = row("translation_language")
    for _idx, state in ipairs(STATES) do
        local expected = state.follows and "Translation Language: Follow Answers (English)" or "Translation Language: French"
        TestRunner:assertEqual(list.text_func(plugin(state.f)), expected, state.name)
    end
end)

TestRunner:test("the dictionary's row has the same name everywhere and says what it follows", function()
    local dict = row("dictionary_language")
    TestRunner:assertEqual(dict.text_func(plugin({})), "Dictionary Language: Follow Translation (English)")
    TestRunner:assertEqual(dict.text_func(plugin({ translation_use_primary = false, translation_language = "French" })),
        "Dictionary Language: Follow Translation (French)", "the translation language a lookup follows")
    TestRunner:assertEqual(dict.text_func(plugin({ dictionary_language = "__FOLLOW_TRANSLATION__", translation_language = "French" })),
        "Dictionary Language: Follow Translation (English)", "a stored language whose switch was never written is not used")
    TestRunner:assertEqual(dict.text_func(plugin({ dictionary_language = "__FOLLOW_PRIMARY__", translation_use_primary = false,
        translation_language = "French" })), "Dictionary Language: Follow Answers (English)")
    TestRunner:assertEqual(dict.text_func(plugin({ dictionary_language = "German" })), "Dictionary Language: German")
    local schema_src = source("koassistant/ui/settings_schema.lua")
    TestRunner:assertEqual(schema_src:find('_("Response Language', 1, true), nil, "the old name")
    TestRunner:assertEqual(schema_src:find('_("Translation Target', 1, true), nil, "the old name")
end)

-- The two pages have one shape (B785, B1077): what a lookup or a translation does first, then
-- the pages Answer Display and Notes & Saving, by those names on both.
TestRunner:test("Dictionary and Translate are laid out alike: the rows that decide, then the same two pages; Text Mode kept its key", function()
    local function pages(id)
        local names, rows = {}, 0
        for _idx, item in ipairs(row(id).items) do
            if item.items then names[#names + 1] = item.text else rows = rows + 1 end
        end
        return table.concat(names, " | "), rows
    end
    TestRunner:assertEqual((pages("dictionary_settings")), "Answer Display | KOReader's Dictionary | Notes & Saving")
    TestRunner:assertEqual((pages("translate_settings")), "Answer Display | Notes & Saving")
    TestRunner:assertEqual(row("dictionary_settings").items[1].id, "dictionary_language", "the language first")
    TestRunner:assertEqual(row("translate_settings").items[1].id, "translate_engine", "who translates first")
    local text_mode = row("dictionary_text_mode", row("dictionary_answer").items)
    TestRunner:assertEqual(text_mode.path, "features.dictionary_text_mode")
    TestRunner:assertEqual(text_mode.default, false)
end)

-- The rows about selecting, keeping and Anki (B796): a row that changes what a touch does
-- stands with its feature. No key and no default changed. (That a second door is the same
-- row: test_settings_order.)
TestRunner:test("what a touch on text does is one page, with a second door where it is about a word; no key and no default changed", function()
    local function stands(id, on)
        return row(id, row(on).items) ~= nil
    end
    for _idx, id in ipairs({ "dictionary_bypass", "highlight_bypass", "short_selection_words", "select_from_page_settings" }) do
        TestRunner:assertTrue(stands(id, "highlight_settings"), id)
    end
    TestRunner:assertTrue(stands("dictionary_bypass", "dictionary_settings") and stands("short_selection_words", "dictionary_settings"))
    TestRunner:assertTrue(stands("auto_note_actions", "saving_and_exporting") and stands("auto_note_actions", "dictionary_saving"),
        "Auto-save Answers as Notes: with what is saved, and with the dictionary's notes")
    TestRunner:assertTrue(stands("show_note_in_dictionary", "menus_and_buttons") and stands("show_note_in_dictionary", "dictionary_saving"),
        "Show +Note: with the window's other buttons too")
    TestRunner:assertFalse(stands("dict_selection_saves_note", "menus_and_buttons"), "what a touch does is no button")
    TestRunner:assertTrue(stands("dict_selection_saves_note", "dictionary_saving"))
    local defaults = Schema.getDefaults()
    TestRunner:assertEqual(defaults["features.kept_answer_popup"], true)
    TestRunner:assertEqual(defaults["features.dict_selection_saves_note"], false)
    TestRunner:assertEqual(defaults["features.short_selection_words"], 1)
    TestRunner:assertEqual(defaults["features.show_note_in_dictionary"], true)
    TestRunner:assertEqual(defaults["features.dictionary_bypass_vocab_add"], true)
end)

-- main.lua's lists, cut and run
local shown = {}
local custom_box = main_src:find("\nlocal function showAddCustomLanguageDialog(", 1, true)
local chunk = table.concat({
    "local UIManager, Notification, T, _, getLanguageDisplay, REGULAR_LANGUAGES, CLASSICAL_LANGUAGES = ...",
    "local AskGPT = {}",
    cut("buildTranslationLanguageMenu"),
    cut("buildDictionaryLanguageMenu"),
    cut("refreshTouchMenu"),
    main_src:sub(custom_box + 1, main_src:find("\nend\n", custom_box, true) + 4),
    cut("buildInteractionLanguagesSubmenu"),
    cut("buildAdditionalLanguagesSubmenu"),
    "return AskGPT",
}, "\n")
local AskGPT = assert(load(chunk, "=main.lua (cut)"))(
    { show = function(_self, widget) shown[#shown + 1] = widget end, close = function() end },
    { new = function(_self, o) return o end }, T, _, function(lang) return lang end,
    { { id = "English", display = "English" }, { id = "French", display = "Français" } }, { "Latin" })

local function ticked(items)
    local names = {}
    for _idx, item in ipairs(items) do
        if item.radio and item.checked_func() then names[#names + 1] = item.text end
    end
    return table.concat(names, " + ")
end
local function tap(items, text)
    for _idx, item in ipairs(items) do
        if item.text == text then return item.callback() end
    end
    error("no row " .. text)
end

TestRunner:test("the list ticks what a translation uses, in every stored state", function()
    for _idx, state in ipairs(STATES) do
        local features = {}
        for k, v in pairs(state.f) do features[k] = v end
        local p = plugin(features, { buildTranslationLanguageMenu = AskGPT.buildTranslationLanguageMenu })
        local items = p:buildTranslationLanguageMenu()
        TestRunner:assertEqual(ticked(items), state.follows and "Follow Answers (English)" or "French", state.name)
    end
end)

TestRunner:test("a pick in the list is the whole change: the language, then back to following", function()
    local p, store = plugin({}, { buildTranslationLanguageMenu = AskGPT.buildTranslationLanguageMenu })
    local items = p:buildTranslationLanguageMenu()
    tap(items, "French")
    TestRunner:assertEqual(store.features.translation_language, "French")
    TestRunner:assertEqual(store.features.translation_use_primary, false)
    TestRunner:assertEqual(ticked(items), "French", "one row ticked")
    TestRunner:assertEqual(SystemPrompts.getEffectiveTranslationLanguage(store.features), "French")
    TestRunner:assertEqual(row("translation_language").text_func(p), "Translation Language: French", "and the row says it")
    tap(items, "Follow Answers (English)")
    TestRunner:assertEqual(store.features.translation_language, "__PRIMARY__")
    TestRunner:assertEqual(store.features.translation_use_primary, true)
    TestRunner:assertEqual(ticked(items), "Follow Answers (English)")
    TestRunner:assertEqual(SystemPrompts.translationFollowsPrimary(store.features), true)
end)

-- "Custom..." closes the list it is picked from and opens a box to type in: what the list
-- was opened from (a menu, the panels' Languages) is told however the box is left
TestRunner:test("Custom...: a typed language is stored, and every way out of its box leads back", function()
    local kept_box, typed = package.loaded["ui/widget/inputdialog"], nil
    package.loaded["ui/widget/inputdialog"] = { new = function(_self, o)
        o.getInputText = function() return typed end
        o.onShowKeyboard = function() end
        return o
    end }
    local ok, err = pcall(function()
        for name, key in pairs({ buildTranslationLanguageMenu = "translation_language", buildDictionaryLanguageMenu = "dictionary_language" }) do
            local p, store = plugin({}, { [name] = AskGPT[name], updateConfigFromSettings = function() end })
            local items, back = p[name](p), 0
            local custom = items[#items]
            TestRunner:assertTrue(custom.text == "Custom..." and custom.opens_dialog and custom.keep_menu_open, name)
            -- @param way "close" (Cancel, Back) or the text of a button
            local function leave(way, text)
                typed = text
                custom.callback({ updateItems = function() back = back + 1 end })
                for _idx, b in ipairs(shown[#shown].buttons[1]) do
                    if b.id == way or b.text == way then b.callback() end
                end
            end
            leave("close", "Frisian")
            TestRunner:assertEqual(store.features[key], nil, name .. ": nothing is stored")
            TestRunner:assertEqual(back, 1, name .. ": Cancel leads back")
            leave("Save", "")
            TestRunner:assertEqual(store.features[key], nil)
            TestRunner:assertEqual(back, 2)
            leave("Save", "Frisian")
            TestRunner:assertEqual(store.features[key], "Frisian")
            TestRunner:assertEqual(back, 3)
        end
    end)
    package.loaded["ui/widget/inputdialog"] = kept_box
    if not ok then error(err, 0) end
end)

-- The same of the box in the two lists of the reader's own languages, which the panels open as well
TestRunner:test("Add Custom Language...: a typed one is ticked, and every way out of its box leads back to a list with it", function()
    local kept_box, typed = package.loaded["ui/widget/inputdialog"], nil
    package.loaded["ui/widget/inputdialog"] = { new = function(_self, o)
        o.getInputText = function() return typed end
        o.onShowKeyboard = function() end
        return o
    end }
    local ok, err = pcall(function()
        for name, key in pairs({ buildInteractionLanguagesSubmenu = "interaction_languages",
                buildAdditionalLanguagesSubmenu = "additional_languages" }) do
            local p, store = plugin({}, { [name] = AskGPT[name], refreshTouchMenu = AskGPT.refreshTouchMenu,
                updateConfigFromSettings = function() end })
            local add
            for _idx, item in ipairs(p[name](p)) do
                if item.text == "Add Custom Language..." then add = item end
            end
            TestRunner:assertTrue(add.opens_dialog and add.keep_menu_open, name)
            local menu, back = {}, 0
            function menu.updateItems() back = back + 1 end
            local function leave(way, text)
                typed = text
                add.callback(menu)
                for _idx, b in ipairs(shown[#shown].buttons[1]) do
                    if b.id == way or b.text == way then b.callback() end
                end
            end
            leave("close", "Frisian")
            TestRunner:assertEqual(store.features[key], nil, name .. ": nothing is stored")
            TestRunner:assertEqual(back, 1, name .. ": Cancel leads back")
            leave("Add", "Frisian")
            TestRunner:assertEqual(table.concat(store.features[key], ", "), "Frisian")
            TestRunner:assertEqual(back, 2, name .. ": told once")
            local row_there
            for _idx, item in ipairs(menu.item_table) do row_there = row_there or item.text == "Frisian" and item.checked_func() end
            TestRunner:assertEqual(row_there, true, name .. ": the list has it, ticked")
            leave("Add", "Frisian")
            TestRunner:assertEqual(#store.features[key], 1, name .. ": once is enough")
            TestRunner:assertEqual(back, 3)
        end
    end)
    package.loaded["ui/widget/inputdialog"] = kept_box
    if not ok then error(err, 0) end
end)

TestRunner:test("nobody but the rule compares the stored switch", function()
    local list = assert(io.popen('cd "' .. PLUGIN_DIR .. '" && ls main.lua && find koassistant -name "*.lua" | LC_ALL=C sort'))
    local others = {}
    for rel in list:lines() do
        if rel ~= "koassistant/prompts/system_prompts.lua" and source(rel):find("translation_use_primary%s*[=~]=") then
            others[#others + 1] = rel
        end
    end
    list:close()
    TestRunner:assertEqual(table.concat(others, ", "), "", "a second spelling of the rule")
end)

-- Whose Translate runs. The service's copy carries what the reader set in the
-- action's editor; the two doors that took the shipped table now ask it.
TestRunner:test("the action service hands out Translate with the reader's edits", function()
    local ActionService = require("koassistant.prompts.action_service")
    local Actions = require("koassistant.prompts.actions")
    local data = { builtin_action_overrides = { ["highlight:translate"] = { provider = "anthropic", model = "a-stronger-model" } } }
    local service = ActionService:new({
        readSetting = function(_self, key) return data[key] end,
        saveSetting = function(_self, key, value) data[key] = value end,
        flush = function() end,
    })
    service.Actions = Actions
    local edited = service:getAction("highlight", "translate")
    TestRunner:assertTrue(edited ~= nil, "Translate is one of the highlight actions the service loads")
    TestRunner:assertEqual(edited.model, "a-stronger-model")
    TestRunner:assertEqual(edited.translate_view, true, "still the translate window's action")
    TestRunner:assertEqual(Actions.special.translate.model, nil, "the shipped table has no such pin")
end)

TestRunner:test("Translate Page and the selection popup's Translate ask the service first", function()
    -- main.lua's one lookup of the reader's Translate, which Translate Page
    -- and KOReader's own Translate taken over both ask
    local lookup = cut("_translateAction")
    local ask = 'action_service:getAction("highlight", "translate")'
    local at = lookup:find(ask, 1, true)
    TestRunner:assertTrue(at ~= nil, "the lookup reads the reader's Translate")
    local shipped = lookup:find("Actions.special.translate", 1, true)
    TestRunner:assertTrue(shipped ~= nil and shipped > at, "the shipped one only after it, as the fallback")
    for _i, name in ipairs({ "translateCurrentPage", "_takeOverTranslate" }) do
        local body = cut(name)
        TestRunner:assertTrue(body:find("self:_translateAction()", 1, true) ~= nil, name .. " asks the lookup")
        TestRunner:assertTrue(body:find("Actions.special", 1, true) == nil, name .. " reads no shipped table itself")
    end
    -- the selection popup's Translate row (one of the menu's action rows)
    local viewer = source("koassistant/ui/chatgptviewer.lua")
    local from = assert(viewer:find("function ChatGPTViewer.selectionActionRows(", 1, true), "the selection popup's action rows")
    local body = viewer:sub(from, assert(viewer:find("\nend\n", from, true)))
    local v_at = body:find('service:getAction("highlight", "translate")', 1, true)
    TestRunner:assertTrue(v_at ~= nil, "the selection popup's Translate reads it too")
    local v_shipped = body:find('require("koassistant.prompts.actions").getById("translate")', 1, true)
    TestRunner:assertTrue(v_shipped ~= nil and v_shipped > v_at, "the shipped one only as the fallback")
end)

return TestRunner:summary()
