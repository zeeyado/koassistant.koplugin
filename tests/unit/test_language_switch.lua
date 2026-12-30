-- The AI response language row of a sending window's gear (B893,
-- koassistant/ui/language_switch.lua): shown when Your Languages holds two or
-- more, under the model row; its list is Follow, then each of Your Languages;
-- a pick is the chat's alone and is kept with it (control_state.language,
-- restored by Continue).
--
-- Run: lua tests/unit/test_language_switch.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/koassistant/api/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local LanguageSwitch = require("koassistant.ui.language_switch")
local ModelSwitch = require("koassistant.ui.model_switch")
local Languages = require("koassistant.core.languages")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  The AI response language row (B893)")
print(string.rep("=", 50))

local THREE = { interaction_languages = { "Norwegian (Bokmål)", "English", "Arabic" }, primary_language = "English" }

TestRunner:test("the choices are Your Languages, once each; the row needs two", function()
    TestRunner:assertEqual(table.concat(LanguageSwitch.choices(THREE), "|"), "Norwegian (Bokmål)|English|Arabic")
    TestRunner:assertEqual(table.concat(LanguageSwitch.choices({ user_languages = "English, German, English" }), "|"),
        "English|German", "the old comma list, a language once")
    TestRunner:assertTrue(LanguageSwitch.offered(THREE), "three: offered")
    TestRunner:assertTrue(not LanguageSwitch.offered({ interaction_languages = { "English" } }), "one: not offered")
    TestRunner:assertTrue(not LanguageSwitch.offered({}), "none set: not offered")
    TestRunner:assertTrue(not LanguageSwitch.offered({ interaction_languages = { "English" },
        additional_languages = { "German" } }), "Additional Languages do not count")
end)

TestRunner:test("the row names the language the chat is answered in, and (this chat) for a pick", function()
    TestRunner:assertEqual(LanguageSwitch.rowText("Arabic", nil, THREE),
        "AI response language: " .. Languages.getDisplay("Arabic"), "following the book")
    TestRunner:assertEqual(LanguageSwitch.rowText(nil, nil, THREE),
        "AI response language: " .. Languages.getDisplay("English"), "following, nothing known: the global language")
    TestRunner:assertEqual(LanguageSwitch.rowText("Arabic", "English", THREE),
        "AI response language: " .. Languages.getDisplay("English") .. " (this chat)", "a pick")
end)

TestRunner:test("the Follow row says whose language it follows", function()
    TestRunner:assertEqual(LanguageSwitch.followText("Arabic", THREE),
        "Follow book (" .. Languages.getDisplay("Arabic") .. ")", "a book answered in another language")
    TestRunner:assertEqual(LanguageSwitch.followText("English", THREE),
        "Follow global (" .. Languages.getDisplay("English") .. ")", "the global language")
    TestRunner:assertEqual(LanguageSwitch.followText(nil, THREE),
        "Follow global (" .. Languages.getDisplay("English") .. ")", "nothing known")
end)

-- The list as it is shown, a pick and the notice, with the screen stood in
local function harness(features, picked, follows, say)
    local UIManager = require("ui/uimanager")
    local state = { shown = {}, closed = 0, picks = {}, done = 0 }
    local real_show, real_close = UIManager.show, UIManager.close
    UIManager.show = function(_self, w) state.shown[#state.shown + 1] = w end
    UIManager.close = function() state.closed = state.closed + 1 end
    local plugin = { settings = { readSetting = function() return features end } }
    local spec = {
        picked = function() return state.picked end,
        follows = function() return follows end,
        pick = function(language)
            state.picks[#state.picks + 1] = language or "follow"
            state.picked = language
        end,
        say = say,
    }
    state.picked = picked
    local row = LanguageSwitch.row(plugin, spec, function() state.done = state.done + 1 end)
    return state, row, function() UIManager.show, UIManager.close = real_show, real_close end
end

local function texts(dialog)
    local out = {}
    for _i, r in ipairs(dialog.buttons) do out[#out + 1] = r[1].text end
    return out
end

TestRunner:test("the list: Follow first, then each language; the one in effect is marked", function()
    local state, row, restore = harness(THREE, nil, "Arabic")
    row.callback()
    local dialog = state.shown[1]
    local t = texts(dialog)
    TestRunner:assertEqual(dialog.title, "AI response language", "its title")
    TestRunner:assertEqual(#t, 4, "Follow and three languages")
    TestRunner:assertEqual(t[1], "\u{25CF} Follow book (" .. Languages.getDisplay("Arabic") .. ")", "Follow, marked")
    TestRunner:assertEqual(t[2], "\u{25CB} " .. Languages.getDisplay("Norwegian (Bokmål)"), "then Your Languages")
    -- a pick: the chat's, then the menu closes
    dialog.buttons[3][1].callback()
    TestRunner:assertEqual(table.concat(state.picks, " "), "English", "the pick")
    TestRunner:assertEqual(state.done, 1, "the gear closes")
    TestRunner:assertEqual(#state.shown, 1, "no notice in the input window")
    restore()
end)

TestRunner:test("a chat with a pick: the pick is marked; Follow takes it away; the same row changes nothing", function()
    local state, row, restore = harness(THREE, "English", "Arabic", true)
    TestRunner:assertTrue(row.text:find("(this chat)", 1, true) ~= nil, "the row says it")
    row.callback()
    local t = texts(state.shown[1])
    TestRunner:assertEqual(t[1]:sub(1, 3), "\u{25CB}", "Follow not marked")
    TestRunner:assertEqual(t[3], "\u{25CF} " .. Languages.getDisplay("English"), "the pick marked")
    state.shown[1].buttons[3][1].callback()
    TestRunner:assertEqual(#state.picks, 0, "the marked row: nothing to change")
    row.callback()
    state.shown[#state.shown].buttons[1][1].callback()
    TestRunner:assertEqual(state.picks[1], "follow", "Follow: the pick goes")
    TestRunner:assertTrue(state.shown[#state.shown].text ~= nil, "an open chat gets a notice")
    restore()
end)

TestRunner:test("one language: no row", function()
    local _state, row, restore = harness({ interaction_languages = { "English" } }, nil, "English")
    TestRunner:assertEqual(row, nil)
    restore()
end)

-- ModelSwitch.gearRows places it
local function gear(features, language)
    local plugin = {
        settings = { readSetting = function() return require("plain_words")(features) end },
        getCurrentProvider = function() return "anthropic" end,
        getCurrentModel = function() return "mine" end,
    }
    return ModelSwitch.gearRows(plugin, { language = language })
end

TestRunner:test("gearRows: the model, the language, then Quick Settings", function()
    local spec = { picked = function() return nil end, follows = function() return "English" end, pick = function() end }
    local rows = gear(THREE, spec)
    TestRunner:assertEqual(#rows, 3, "three rows")
    TestRunner:assertEqual(rows[1][1].text, "Model: mine", "the model first")
    TestRunner:assertTrue(rows[2][1].text:find("^AI response language: ") ~= nil, "the language under it")
    TestRunner:assertEqual(rows[3][1].text, "Quick Settings", "Quick Settings last")
    TestRunner:assertEqual(#gear({ interaction_languages = { "English" } }, spec), 2, "one language: no row")
    TestRunner:assertEqual(#gear(THREE, nil), 2, "a window that asks for none: no row")
end)

-- Kept with the chat: captureControlState and Continue's restore
TestRunner:test("the pick is saved with the chat and Continue puts it back", function()
    local CHM = require("koassistant.chat.chat_history_manager")
    local cs = CHM.captureControlState({ features = { _session_language = "English" } })
    TestRunner:assertEqual(cs and cs.language, "English", "saved")
    TestRunner:assertEqual(CHM.captureControlState({ features = { _session_language = "" } }), nil, "an empty pick: nothing")
    local fh = assert(io.open(PLUGIN_DIR .. "/koassistant/chat/chat_history_dialog.lua", "r"))
    local src = fh:read("*a")
    fh:close()
    TestRunner:assertTrue(src:find("config.features._session_language = cs.language", 1, true) ~= nil,
        "Continue restores it on the chat's own copy")
    local clear = src:find("config.features._session_language = nil", 1, true)
    local copy = src:find("Private per-resume copy", 1, true)
    TestRunner:assertTrue(clear ~= nil and copy ~= nil and clear < copy,
        "the shared table loses another chat's pick before the copy")
end)

-- Where the input window's pick lives: on the shared config through the
-- dialog's life, taken by the dispatch, gone at a fresh open, the close and
-- every other entry (as Send book information)
TestRunner:test("the input window's pick ends where the dialog's other switches end", function()
    local function read(rel)
        local f = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
        local s = f:read("*a")
        f:close()
        return s
    end
    local dialogs, main = read("koassistant/ui/dialogs.lua"), read("main.lua")
    local Dialogs = require("koassistant.ui.dialogs")
    local listed = false
    for _i, k in ipairs(Dialogs.DISPATCH_TRANSIENTS.entry) do
        if k == "_session_language" then listed = true end
    end
    TestRunner:assertTrue(listed, "the dispatch takes it from the source config")
    local _n, closes = dialogs:gsub("configuration%.features%._session_book_info = nil\n%s*configuration%.features%._session_language = nil", "")
    TestRunner:assertEqual(closes, 2, "both closes of the dialog")
    TestRunner:assertTrue(dialogs:find("shared_features._session_language = nil", 1, true) ~= nil, "the typed Send's copy")
    TestRunner:assertTrue(main:find("features._session_book_info = nil\n  features._session_language = nil", 1, true) ~= nil,
        "every other entry's scrub")
end)

return TestRunner:summary()
