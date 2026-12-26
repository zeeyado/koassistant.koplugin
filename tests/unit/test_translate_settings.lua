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
    { name = "the list's Follow Primary row",            f = { translation_use_primary = true, translation_language = "__PRIMARY__" }, follows = true },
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
        local expected = state.follows and "Translation Language: Follow Primary (English)" or "Translation Language: French"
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
        translation_language = "French" })), "Dictionary Language: Follow Primary (English)")
    TestRunner:assertEqual(dict.text_func(plugin({ dictionary_language = "German" })), "Dictionary Language: German")
    local schema_src = source("koassistant/ui/settings_schema.lua")
    TestRunner:assertEqual(schema_src:find('_("Response Language', 1, true), nil, "the old name")
    TestRunner:assertEqual(schema_src:find('_("Translation Target', 1, true), nil, "the old name")
end)

-- The two screens' layout (B785): the same headings in the same order, each
-- row under the one it belongs to. A key keeps its row whatever screen
-- or group shows it.
TestRunner:test("Dictionary Settings and Translate Settings are grouped under the same headings; no row lost, one changed screens", function()
    local function layout(id)
        local out, groups = {}, {}
        for _idx, item in ipairs(row(id).items) do
            if item.type == "header" then
                groups[#groups + 1] = item.text
                out[#out + 1] = "[" .. item.text .. "]"
            else
                out[#out + 1] = item.id
            end
        end
        return table.concat(out, " "), groups
    end
    local dict, dict_groups = layout("dictionary_settings")
    TestRunner:assertEqual(table.concat(dict_groups, " | "), "Starting a lookup | What is sent | The answer | Keeping")
    TestRunner:assertEqual(dict, table.concat({
        "dictionary_language",
        "[Starting a lookup]", "dictionary_bypass_enabled", "dictionary_bypass_action", "dictionary_short_selection_words",
        "[What is sent]", "dictionary_context_mode", "dictionary_context_chars",
        "[The answer]", "dictionary_show_excerpt", "dictionary_enable_streaming", "dictionary_text_mode",
        -- (KOReader's own dictionary in the Minimal Popup, B832; its headword, B895;
        -- the dictionary's name at the popup's foot, B921; its row of buttons
        -- and the door to their list, B1009)
        "dictionary_in_popup", "dict_popup_headword", "dict_popup_name", "dict_popup_row", "dictionary_popup_buttons",
        "[Keeping]", "dictionary_auto_note", "dictionary_show_note", "dict_selection_saves_note", "dict_note_headword",
        "dictionary_note_content", "dictionary_copy_content", "dictionary_disable_auto_save", "dictionary_bypass_vocab_add",
    }, " "))
    local translate, translate_groups = layout("translate_settings")
    -- Translate's first group: who translates (B785), into which language,
    -- and whether KOReader's own Translate is shown in the plugin's windows.
    -- No heading closes a page (the page rule below)
    TestRunner:assertEqual(table.concat(translate_groups, " | "),
        "Translator and language | What is sent | The answer | Keeping")
    TestRunner:assertEqual(translate, table.concat({
        "[Translator and language]", "translate_engine", "translation_language", "translate_takeover_koreader",
        "[What is sent]", "translate_use_context",
        "[The answer]", "translate_enable_streaming", "translate_hide_highlight_mode", "translate_long_highlight_threshold", "translate_hide_full_page",
        "[Keeping]", "translate_auto_note", "translate_note_content", "translate_copy_content", "translate_disable_auto_save",
    }, " "))
    -- a group ends with a line under its last row; the last group needs none.
    -- And no header is the last row of a page of ten (KOReader's menu on an
    -- e-reader's screen): a heading alone at a page's foot names nothing.
    for _i, id in ipairs({ "dictionary_settings", "translate_settings", "highlight_settings", "saved_answers_settings" }) do
        local items = row(id).items
        for i = 10, #items, 10 do
            TestRunner:assertTrue(items[i].type ~= "header", id .. ": row " .. i .. " closes a page and is a header")
        end
        for i, item in ipairs(items) do
            local next_item = items[i + 1]
            if next_item and next_item.type == "header" then
                TestRunner:assertEqual(item.separator, true, id .. ": a line closes the group that ends with " .. tostring(item.id))
            elseif item.type ~= "header" then
                TestRunner:assertEqual(item.separator, nil, id .. ": no line inside a group, after " .. tostring(item.id))
            end
        end
    end
    -- Text Mode for Dictionary: one row, in Dictionary Settings now, its key and default as they were
    local text_mode = row("dictionary_text_mode")
    TestRunner:assertEqual(text_mode.path, "features.dictionary_text_mode")
    TestRunner:assertEqual(text_mode.default, false)
    TestRunner:assertEqual(row("dictionary_text_mode", row("display_settings").items), nil, "no longer under Display Settings")
    -- the door to the list of answers saved automatically: the list's own builder
    TestRunner:assertEqual(row("dictionary_auto_note").callback, row("auto_note_actions").callback)
    TestRunner:assertEqual(row("dictionary_auto_note").path, nil, "a second door, not a second value")
end)

-- Where the rows about selecting, keeping and Anki live (B796): a row that
-- changes what a touch does stands with its feature, and what is kept of an
-- answer has a section of its own. No key and no default changed.
TestRunner:test("Highlight Settings under two headings, Saved Answers & Anki its own section, the second doors", function()
    local function layout(id)
        local out = {}
        for _idx, item in ipairs(row(id).items) do
            out[#out + 1] = item.type == "header" and ("[" .. item.text .. "]") or item.id
        end
        return table.concat(out, " ")
    end
    TestRunner:assertEqual(layout("highlight_settings"), table.concat({
        "[What is sent]", "highlight_context_mode", "highlight_context_direction", "spoiler_context_limit",
        "highlight_context_paragraphs", "highlight_context_chars",
        "[Selecting text]", "highlight_bypass_enabled", "highlight_bypass_action", "short_selection_words", "select_from_page_settings",
    }, " "))
    TestRunner:assertEqual(layout("select_from_page_settings"), "page_hold picture_model")
    TestRunner:assertEqual(layout("saved_answers_settings"), table.concat({
        "auto_note_actions", "kept_answer_popup",
        "[File for Anki]", "anki_export_actions", "anki_columns", "anki_export_all",
    }, " "))
    -- the section is a top-level row with its icon, right after Highlight Settings
    for i, top in ipairs(Schema.items) do
        if top.id == "saved_answers_settings" then
            TestRunner:assertEqual(Schema.items[i - 1].id, "highlight_settings")
            TestRunner:assertTrue(type(top.emoji) == "string" and top.emoji ~= "", "its icon")
        end
    end
    -- the rows kept their keys and defaults
    local defaults = Schema.getDefaults()
    TestRunner:assertEqual(defaults["features.kept_answer_popup"], true)
    TestRunner:assertEqual(defaults["features.dict_selection_saves_note"], false)
    TestRunner:assertEqual(defaults["features.short_selection_words"], 1)
    TestRunner:assertEqual(defaults["features.show_note_in_dictionary"], true)
    TestRunner:assertEqual(defaults["features.dictionary_bypass_vocab_add"], true)
    -- Selecting Part of a Definition Saves It: one row, with the dictionary's other keeping rows
    TestRunner:assertEqual(row("dict_selection_saves_note", row("menus_and_buttons").items), nil, "no longer under Menus & Buttons")
    TestRunner:assertTrue(row("dict_selection_saves_note", row("dictionary_settings").items) ~= nil)
    -- a second door is the same key, the same choices and the same question as its row
    local short, short_door = row("short_selection_words"), row("dictionary_short_selection_words")
    TestRunner:assertEqual(short_door.path, short.path)
    TestRunner:assertEqual(short_door.default, short.default)
    TestRunner:assertEqual(short_door.options, short.options, "one list of choices")
    TestRunner:assertEqual(short_door.on_change, short.on_change, "one question when turned on")
    TestRunner:assertEqual(short_door.text, short.text)
    local note, note_door = row("show_note_in_dictionary"), row("dictionary_show_note")
    TestRunner:assertTrue(row("show_note_in_dictionary", row("menus_and_buttons").items) ~= nil, "Show +Note stays with the popup's other buttons")
    TestRunner:assertEqual(note_door.path, note.path)
    TestRunner:assertEqual(note_door.default, note.default)
    TestRunner:assertEqual(note_door.text, note.text)
    TestRunner:assertEqual(note_door.depends_on.id, note.depends_on.id, "greyed with the popup's buttons, as its row is")
    -- each door says where its row is
    TestRunner:assertTrue(short_door.help_text:find("The same setting as Highlight Settings", 1, true) ~= nil)
    TestRunner:assertTrue(note_door.help_text:find("The same switch as Menus & Buttons", 1, true) ~= nil)
    -- no id twice in the whole menu
    local seen = {}
    local function walk(items)
        for _idx, item in ipairs(items) do
            if item.id then
                TestRunner:assertEqual(seen[item.id], nil, "the id " .. tostring(item.id) .. " twice")
                seen[item.id] = true
            end
            if item.items then walk(item.items) end
        end
    end
    walk(Schema.items)
end)

-- main.lua's list, cut and run
local shown = {}
local chunk = table.concat({
    "local UIManager, Notification, T, _, getLanguageDisplay = ...",
    "local AskGPT = {}",
    cut("buildTranslationLanguageMenu"),
    cut("buildDictionaryLanguageMenu"),
    "return AskGPT",
}, "\n")
local AskGPT = assert(load(chunk, "=main.lua (cut)"))(
    { show = function(_self, widget) shown[#shown + 1] = widget end, close = function() end },
    { new = function(_self, o) return o end }, T, _, function(lang) return lang end)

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
        TestRunner:assertEqual(ticked(items), state.follows and "Follow Primary (English)" or "French", state.name)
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
    tap(items, "Follow Primary (English)")
    TestRunner:assertEqual(store.features.translation_language, "__PRIMARY__")
    TestRunner:assertEqual(store.features.translation_use_primary, true)
    TestRunner:assertEqual(ticked(items), "Follow Primary (English)")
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
