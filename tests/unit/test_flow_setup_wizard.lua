-- Flow tests for the Setup Wizard's dialogs (docs/test_automation_plan.md
-- layer 1): the real showApiKeyDialog cut from main.lua, the wizard's
-- provider step driven through the UI recorder.
--
-- The sweep of 2026-11-06: a key entry cancelled from the provider list
-- (Cancel, an empty Save, the Back key) returns to the list instead of
-- leaving the wizard; a single-topic Icons install asks KOReader's own
-- restart question (no chain to resume).
--
-- Run: lua tests/unit/test_flow_setup_wizard.lua  (or lua tests/run_tests.lua --unit)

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
local plugin_dir = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")

local function read(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

print("Running: test_flow_setup_wizard")
print("")

-- the real key dialog, cut from main.lua and bound to stubs for its upvalues
local function keyDialog()
    local src = read("main.lua")
    local s = src:find("function AskGPT:showApiKeyDialog", 1, true)
    local e = src:find("\nend\n", s, true)
    local body = src:sub(s, e + 4)
    local chunk = "local AskGPT, UIManager, InfoMessage, T, _, maskApiKey, hasFileApiKey, hasAnyApiKeys, firstKeySwitches = ...\n" .. body
    local fn = assert(load(chunk, "=showApiKeyDialog"))
    local AskGPT = {}
    fn(AskGPT, require("ui/uimanager"), require("ui/widget/infomessage"), require("ffi/util").template,
        function(x) return x end,
        function(k) return k ~= "" and "****" or "" end,
        function() return false end,
        function() return false end,
        function(current, provider, configured, others) return current ~= provider and not configured and not others end)
    return AskGPT.showApiKeyDialog
end

TestRunner:test("a key entry cancelled from the wizard's provider list comes back to the list", function()
    local ui = Recorder.install()
    local lfs = require("libs/libkoreader-lfs")
    local real_attr = lfs.attributes
    lfs.attributes = function(path, ...)
        if tostring(path):match("apikeys%.lua$") then return nil end
        return real_attr(path, ...)
    end
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local store = { features = {} }
    local plugin = {
        settings = {
            readSetting = function(_s, k) return store[k] end,
            saveSetting = function(_s, k, v) store[k] = v end,
            flush = function() end,
        },
        getProviderDisplayName = function(_p, id) return id end,
        updateConfigFromSettings = function() end,
        testProvider = function() end,
        isProviderConfigured = function() return false end,
        getCurrentProvider = function() return "anthropic" end,
        getEffectiveDefaultModel = function() return "m" end,
        showApiKeyDialog = keyDialog(),
    }
    local function run(exit)
        ui.stack = {}
        local advanced = 0
        SetupWizard.stepProvider(plugin, { force = false, results = {} }, function() advanced = advanced + 1 end)
        local list = ui:top()
        TestRunner:assertTrue(list and list._widget == "ui/widget/buttondialog", "the provider list")
        ui:tap("Anthropic")
        TestRunner:assertEqual(ui:top()._widget, "ui/widget/inputdialog", exit .. ": the key dialog")
        if exit == "cancel" then
            ui:tap("Cancel")
        elseif exit == "empty save" then
            ui:type("")
            ui:tap("Save")
        else
            -- the Back key: InputDialog's close button (id "close")
            local w = ui:top()
            for _i, row in ipairs(w.buttons) do
                for _j, b in ipairs(row) do if b.id == "close" then b.callback() end end
            end
        end
        local top = ui:top()
        TestRunner:assertTrue(top and top._widget == "ui/widget/buttondialog" and ui:has("Anthropic"),
            exit .. ": the provider list is back (top: " .. tostring(top and top._widget) .. ")")
        TestRunner:assertEqual(advanced, 0, exit .. ": the step did not advance")
    end
    run("cancel")
    run("empty save")
    run("back")
    lfs.attributes = real_attr
    ui:restore()
end)

TestRunner:test("the key just saved is the key in use, an added one and one replacing a picked file key (#125)", function()
    local ui = Recorder.install()
    local Base = require("koassistant.api.base")
    local saved_apikeys = package.loaded["apikeys"]
    local OLD, NEW = "old-test-not-a-real-key-0000-1111", "new-test-not-a-real-key-2222-3333"
    local FILE = "file-test-not-a-real-key-4444-5555"
    local store = { features = {} }
    local plugin = {
        settings = {
            readSetting = function(_s, k) return store[k] end,
            saveSetting = function(_s, k, v) store[k] = v end,
            flush = function() end,
        },
        updateConfigFromSettings = function() end,
        isProviderConfigured = function() return true end,
        getCurrentProvider = function() return "gemini" end,
        getEffectiveDefaultModel = function() return "m" end,
        showApiKeyDialog = keyDialog(),
    }
    local function save(append, text)
        ui.stack = {}
        plugin:showApiKeyDialog("gemini", "Gemini", false, nil, append)
        local dlg = ui:top()
        TestRunner:assertEqual(dlg and dlg._widget, "ui/widget/inputdialog", "the key window")
        TestRunner:assertTrue(type(dlg.input_hint) == "string" and dlg.input_hint:find("\n\n", 1, true) ~= nil,
            "the hint carries the note on copying under its first line")
        ui:type(text)
        ui:tap("Save")
    end
    -- the key list's Add API key...: an app key in use, nothing picked
    package.loaded["apikeys"] = {}
    store.features = { api_keys = { gemini = { { key = OLD } } } }
    save(true, NEW)
    TestRunner:assertEqual(Base.getApiKey("gemini", plugin.settings), NEW, "the added key is in use")
    TestRunner:assertEqual(#store.features.api_keys.gemini, 2, "the old key is kept in the list")
    -- a key typed over an app key while a file key was picked in the list
    package.loaded["apikeys"] = { gemini = FILE }
    store.features = { api_keys = { gemini = OLD }, api_key_selected = { gemini = Base.keyFingerprint(FILE) } }
    save(false, NEW)
    TestRunner:assertEqual(Base.getApiKey("gemini", plugin.settings), NEW, "the saved key wins over the picked file key")
    package.loaded["apikeys"] = saved_apikeys
    ui:restore()
end)

TestRunner:test("a single-topic Icons install asks KOReader's own restart question", function()
    local src = read("koassistant/ui/setup_wizard.lua")
    local a = src:find("local function restartThen()", 1, true)
    local body = src:sub(a, a + 700)
    TestRunner:assertTrue(body:find("if not ctx or ctx.single or not Device:canRestart() then", 1, true) ~= nil,
        "outside the chain, a single topic or no restart: askForRestart")
end)

-- The text-selection question (B795): one answer writes the switch and the stamp
local function selectionPlugin(features)
    local stored = { features = features or {} }
    return {
        settings = {
            readSetting = function(_self, key) return stored[key] end,
            saveSetting = function(_self, key, value) stored[key] = value end,
            flush = function() end,
        },
        updateConfigFromSettings = function() end,
    }, stored
end

TestRunner:test("the text-selection question: asked once, each answer writes the switch and the stamp", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local ui = Recorder.install()
    local plugin, stored = selectionPlugin({})
    local ctx, went_on = { results = {} }, 0
    SetupWizard.stepSelection(plugin, ctx, function() went_on = went_on + 1 end)
    local box = ui:top()
    TestRunner:assertTrue(box ~= nil and box.title:find("TEXT SELECTION", 1, true) ~= nil, "the question is shown")
    TestRunner:assertTrue(box.title:find("The menu is off there now.", 1, true) ~= nil, box.title)
    TestRunner:assertTrue(box.title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Turn it on (recommended) | Leave it off | Decide later",
        "the question names the answer most readers will want; the default itself stays off (B826)")
    TestRunner:assertTrue(box.title:find("footnote popups", 1, true) ~= nil and box.title:find("right where you are", 1, true) ~= nil,
        "and says what the menu gives")
    ui:tap("Turn it on (recommended)")
    TestRunner:assertEqual(stored.features.enhance_text_selection, true)
    TestRunner:assertEqual(stored.features._selection_menu_decided, true)
    TestRunner:assertEqual(went_on, 1, "the chain goes on, once")
    TestRunner:assertEqual(#ctx.results, 1)
    -- answered: the chain passes it by; forced (the update check, the topic menu) it shows the state
    SetupWizard.stepSelection(plugin, { results = {} }, function() went_on = went_on + 1 end)
    TestRunner:assertEqual(went_on, 2, "not asked again")
    SetupWizard.stepSelection(plugin, { results = {}, force = true }, function() went_on = went_on + 1 end)
    TestRunner:assertTrue(ui:top().title:find("The menu is on there now.", 1, true) ~= nil)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Keep it on | Turn it off | Decide later")
    ui:tap("Turn it off")
    TestRunner:assertEqual(stored.features.enhance_text_selection, false)
    TestRunner:assertEqual(went_on, 3)
    ui:restore()

    ui = Recorder.install()
    local later, later_stored = selectionPlugin({})
    local passed = 0
    SetupWizard.stepSelection(later, { results = {} }, function() passed = passed + 1 end)
    ui:tap("Decide later")
    TestRunner:assertEqual(later_stored.features.enhance_text_selection, nil, "Decide later writes nothing")
    TestRunner:assertEqual(later_stored.features._selection_menu_decided, nil, "and is asked again another time")
    TestRunner:assertEqual(passed, 1)
    ui:restore()
end)

-- The last screen (B826; the maintainer, 2026-12-02: "should we be offering to
-- open a general chat after it? seems strange? maybe should offer to show
-- quick settings panel instead?")
TestRunner:test("the last screen offers Quick Settings, not a general chat", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    for _i, face in ipairs({ { mark_complete = true }, { update = true } }) do
        local ui = Recorder.install()
        local plugin, stored = selectionPlugin({})
        local opened, chats = 0, 0
        plugin.onKOAssistantAISettings = function() opened = opened + 1 end
        plugin.onKOAssistantGeneralChat = function() chats = chats + 1 end
        local ctx = { results = { "Provider: one" }, mark_complete = face.mark_complete, update = face.update }
        SetupWizard.stepFinish(plugin, ctx)
        local box = ui:top()
        TestRunner:assertTrue(box ~= nil and box.title:find(face.update and "UPDATE CHECK COMPLETE" or "SETUP COMPLETE", 1, true) ~= nil,
            "the last screen is shown")
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Open Quick Settings | Done")
        TestRunner:assertTrue(type(stored.features._wizard_version) == "string", "the version's stamp is written")
        ui:tap("Open Quick Settings")
        TestRunner:assertEqual(opened, 1, "the panel opens")
        TestRunner:assertEqual(chats, 0, "and no chat")
        TestRunner:assertTrue(ui:top() ~= box, "the last screen is closed")
        ui:restore()
    end
    -- a single topic run from the menu has no last screen
    local ui = Recorder.install()
    local plugin = selectionPlugin({})
    local went_on = 0
    SetupWizard.stepFinish(plugin, { results = {}, single = true }, function() went_on = went_on + 1 end)
    TestRunner:assertEqual(went_on, 1)
    TestRunner:assertEqual(ui:top(), nil)
    ui:restore()
end)

TestRunner:test("the text-selection step: its probe, its place in the chain, the topic menu and this release's update check", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local decided, detail = SetupWizard.probeSelectionF({})
    TestRunner:assertFalse(decided, "never asked")
    TestRunner:assertEqual(detail, "in KOAssistant's windows only")
    TestRunner:assertFalse((SetupWizard.probeSelectionF({ enhance_text_selection = false })),
        "a stored off is the schema's default after a reset, not an answer")
    TestRunner:assertTrue((SetupWizard.probeSelectionF({ enhance_text_selection = false, _selection_menu_decided = true })))
    local on, on_detail = SetupWizard.probeSelectionF({ enhance_text_selection = true })
    TestRunner:assertTrue(on, "turned on by hand in the settings: nothing left to ask")
    TestRunner:assertEqual(on_detail, "also in KOReader's windows")
    local src = read("koassistant/ui/setup_wizard.lua")
    TestRunner:assertEqual(select(2, src:gsub('key = "selection"', "")), 2, "CHAIN and the topic menu list the step")
    TestRunner:assertTrue(src:find("selection = true", 1, true) ~= nil, "PROBED lists it")
    TestRunner:assertTrue(src:find('"marks", "selection", "dictionary", "gestures"', 1, true) ~= nil, "the probe inspector lists it")
    TestRunner:assertTrue(src:find('elseif name == "selection" then', 1, true) ~= nil, "probeRaw answers it")
    TestRunner:assertEqual(table.concat(SetupWizard.UPDATE_STEPS["0.26.0"] or {}, ","), "selection")
    TestRunner:assertTrue(src:find("selection = _(", 1, true) ~= nil, "the update note has its line")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.25.0", "0.26.0-dev", SetupWizard.UPDATE_STEPS), "update")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.26.0", "0.26.0-dev", SetupWizard.UPDATE_STEPS), "none", "once")
    -- the registry knows the stamp
    local registry = read("koassistant/storage/storage_registry.lua")
    TestRunner:assertTrue(registry:find('"_selection_menu_decided"', 1, true) ~= nil)
end)

-- KOReader's dictionaries in the Minimal Popup (B1009; the maintainer,
-- 2026-12-22, asked whether the wizard should ask once: "yes")
-- A plugin whose KOReader has `n` dictionaries in use (nil: it does not say)
local function dictionaryPlugin(features, n)
    local plugin, stored = selectionPlugin(features)
    if n then
        plugin.ui = { dictionary = { getNumberOfDictionaries = function() return n + 1, n, 1 end } }
    end
    return plugin, stored
end

TestRunner:test("the dictionary question: asked once, each answer writes the switch and the stamp", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local ui = Recorder.install()
    local plugin, stored = dictionaryPlugin({}, 2)
    local ctx, went_on = { results = {} }, 0
    SetupWizard.stepDictionary(plugin, ctx, function() went_on = went_on + 1 end)
    local box = ui:top()
    TestRunner:assertTrue(box ~= nil and box.title:find("DICTIONARY\n", 1, true) == 1, "the question is shown")
    TestRunner:assertTrue(box.title:find("no AI is asked and nothing is sent", 1, true) ~= nil, "it says nothing leaves the reader")
    TestRunner:assertTrue(box.title:find("KOReader's window is in use now.", 1, true) ~= nil, "and what is used now: " .. box.title)
    TestRunner:assertTrue(box.title:find("no dictionary in use", 1, true) == nil and box.title:find("Bypass", 1, true) == nil,
        "nothing about a missing dictionary or the bypass where neither holds")
    TestRunner:assertTrue(box.title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Use the small popup | Keep KOReader's window | Decide later")
    ui:tap("Use the small popup")
    TestRunner:assertEqual(stored.features.dictionary_in_popup, true)
    TestRunner:assertEqual(stored.features._dictionary_popup_decided, true)
    TestRunner:assertEqual(went_on, 1, "the chain goes on, once")
    TestRunner:assertEqual(table.concat(ctx.results, "|"), "Dictionary: in the small popup")
    -- answered: a chain passes it by; forced (the topic menu, Run everything) it shows the state
    SetupWizard.stepDictionary(plugin, { results = {} }, function() went_on = went_on + 1 end)
    TestRunner:assertEqual(went_on, 2, "not asked again")
    SetupWizard.stepDictionary(plugin, { results = {}, force = true }, function() went_on = went_on + 1 end)
    TestRunner:assertTrue(ui:top().title:find("The small popup is in use now.", 1, true) ~= nil)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Keep the small popup | Use KOReader's window | Decide later")
    ui:tap("Use KOReader's window")
    TestRunner:assertEqual(stored.features.dictionary_in_popup, false)
    TestRunner:assertEqual(went_on, 3)
    ui:restore()

    ui = Recorder.install()
    local later, later_stored = dictionaryPlugin({}, 1)
    local passed = 0
    SetupWizard.stepDictionary(later, { results = {} }, function() passed = passed + 1 end)
    ui:tap("Decide later")
    TestRunner:assertEqual(later_stored.features.dictionary_in_popup, nil, "Decide later writes nothing")
    TestRunner:assertEqual(later_stored.features._dictionary_popup_decided, nil)
    TestRunner:assertEqual(passed, 1)
    ui:restore()
end)

TestRunner:test("the dictionary question from the topic menu says why nothing would show", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    for _i, case in ipairs({
        { features = {}, n = 0, says = "KOReader has no dictionary in use yet.", not_says = "Bypass" },
        { features = {}, n = nil, says = "KOReader has no dictionary in use yet.", not_says = "Bypass" },
        { features = { dictionary_bypass_enabled = true }, n = 2, says = "Bypass KOReader Dictionary is on now: a long-press runs your Bypass Action instead", not_says = "no dictionary in use" },
        { features = { dictionary_bypass_enabled = true }, n = 0, says = "KOReader has no dictionary in use yet.", not_says = "Bypass" },
    }) do
        local ui = Recorder.install()
        local plugin = dictionaryPlugin(case.features, case.n)
        SetupWizard.stepDictionary(plugin, { results = {}, force = true, single = true }, function() end)
        local title = ui:top().title
        TestRunner:assertTrue(title:find(case.says, 1, true) ~= nil, _i .. ": " .. title)
        TestRunner:assertTrue(title:find(case.not_says, 1, true) == nil, _i .. ", one reason: " .. title)
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Use the small popup | Keep KOReader's window | Decide later",
            "and can be answered all the same")
        ui:restore()
    end
end)

TestRunner:test("the dictionary step: its probe, its place in the chain, the topic menu, the update check and the registry", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local decided, detail = SetupWizard.probeDictionaryF({})
    TestRunner:assertFalse(decided, "never asked")
    TestRunner:assertEqual(detail, "in KOReader's window")
    TestRunner:assertFalse((SetupWizard.probeDictionaryF({ dictionary_in_popup = false })),
        "a stored off is the schema's default after a reset, not an answer")
    TestRunner:assertTrue((SetupWizard.probeDictionaryF({ dictionary_in_popup = false, _dictionary_popup_decided = true })))
    local on, on_detail = SetupWizard.probeDictionaryF({ dictionary_in_popup = true })
    TestRunner:assertTrue(on, "turned on by hand in the settings: nothing left to ask")
    TestRunner:assertEqual(on_detail, "in the Minimal Popup")
    local src = read("koassistant/ui/setup_wizard.lua")
    TestRunner:assertEqual(select(2, src:gsub('key = "dictionary"', "")), 2, "CHAIN and the topic menu list the step")
    TestRunner:assertTrue(src:find("dictionary = true", 1, true) ~= nil, "PROBED lists it")
    TestRunner:assertTrue(src:find('elseif name == "dictionary" then', 1, true) ~= nil, "probeRaw answers it")
    TestRunner:assertEqual(table.concat(SetupWizard.UPDATE_STEPS["0.27.0"] or {}, ","), "dictionary")
    TestRunner:assertTrue(src:find("dictionary = _(", 1, true) ~= nil, "the update note has its line")
    -- the switch is the one the settings and the popup read, off as shipped
    local Schema = require("koassistant.ui.settings_schema")
    local row = Schema:getItemById("dictionary_in_popup")
    TestRunner:assertTrue(row ~= nil and row.path == "features.dictionary_in_popup" and row.default == false, "off as shipped")
    local registry = read("koassistant/storage/storage_registry.lua")
    TestRunner:assertTrue(registry:find('"_dictionary_popup_decided"', 1, true) ~= nil, "the registry knows the stamp")
end)

TestRunner:test("the dictionary question is asked only where its answer can be seen", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    TestRunner:assertTrue(SetupWizard.dictionaryAsks({}, 1), "a dictionary in use, a long-press that goes to it")
    TestRunner:assertFalse(SetupWizard.dictionaryAsks({}, 0), "no dictionary in use")
    TestRunner:assertFalse(SetupWizard.dictionaryAsks({}, nil), "KOReader does not say")
    TestRunner:assertFalse(SetupWizard.dictionaryAsks({ dictionary_bypass_enabled = true }, 3), "a long-press runs an action")
    TestRunner:assertTrue(SetupWizard.dictionaryAsks({ dictionary_in_popup = true }, 1), "Run everything shows it to a reader who uses the popup")
    TestRunner:assertFalse(SetupWizard.dictionaryAsks({ dictionary_in_popup = true }, 1, true), "an update check does not: nothing new for them")
    TestRunner:assertEqual(SetupWizard.dictionariesInUse((dictionaryPlugin({}, 4))), 4, "the ones in use, not the installed ones")
    TestRunner:assertEqual(SetupWizard.dictionariesInUse((dictionaryPlugin({}, nil))), nil)
    TestRunner:assertEqual(SetupWizard.dictionariesInUse({ ui = { dictionary = { getNumberOfDictionaries = function() error("no list") end } } }), nil)
    -- the face of an update to this release: the note comes only where the question does
    local STEPS = SetupWizard.UPDATE_STEPS
    local function face(plugin, last)
        return SetupWizard.faceFor(true, true, last, "0.27.0-dev", STEPS, function(key) return SetupWizard.applies(plugin, key, true) end)
    end
    TestRunner:assertEqual(face((dictionaryPlugin({}, 1)), "0.26.0"), "update")
    TestRunner:assertEqual(face((dictionaryPlugin({}, 0)), "0.26.0"), "none", "no dictionary: no note about nothing")
    TestRunner:assertEqual(face((dictionaryPlugin({ dictionary_in_popup = true }, 1)), "0.26.0"), "none", "the popup on already")
    TestRunner:assertEqual(face((dictionaryPlugin({}, 1)), "0.27.0"), "none", "once")
    TestRunner:assertEqual(face((dictionaryPlugin({}, 0)), "0.25.0"), "update", "an older release's step still asks")
    TestRunner:assertTrue(SetupWizard.applies(dictionaryPlugin({}, 0), "selection", true), "no other step is held back")
end)

-- The update check on a version that lists no step of its own (B947), and the
-- steps it asks beyond the listed ones (B946). The wizard's own functions run;
-- the probes and the steps are stand-ins that say what was asked.
local function updateCheck(features, configured, version)
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local saved = {}
    for _i, name in ipairs({ "thisVersion", "probe", "stepProvider", "stepPrivacy", "stepLanguage", "stepIcons",
        "stepMarks", "stepSelection", "stepDictionary", "stepGestures", "stepFinish" }) do
        saved[name] = SetupWizard[name]
    end
    local asked = {}
    SetupWizard.thisVersion = function() return version end
    SetupWizard.probe = function(_plugin, name) return configured[name] == true end
    for _i, key in ipairs({ "Provider", "Privacy", "Language", "Icons", "Marks", "Selection", "Dictionary", "Gestures", "Finish" }) do
        SetupWizard["step" .. key] = function(_plugin, ctx, next_step)
            asked[#asked + 1] = key:lower() .. (ctx.force and " (forced)" or "")
            if next_step then next_step() end
        end
    end
    local plugin, stored = selectionPlugin(features)
    return SetupWizard, plugin, stored, asked, function()
        for name, fn in pairs(saved) do SetupWizard[name] = fn end
    end
end

TestRunner:test("a version with no step of its own: the note names what the skipped release asked and what is not set, and Check now asks exactly that", function()
    local ui = Recorder.install()
    local SetupWizard, plugin, stored, asked, restore = updateCheck({ _wizard_version = "0.25.0" },
        { provider = true, privacy = true, language = true, gestures = true }, "0.26.1")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.25.0", "0.26.1", SetupWizard.UPDATE_STEPS), "update")
    SetupWizard.runUpdate(plugin)
    local note = ui:top()
    TestRunner:assertTrue(note ~= nil and note.title:find("KOAssistant was updated to v0.26.1.", 1, true) ~= nil, "the note names this version")
    TestRunner:assertTrue(note.title:find("\u{2022} Text selection: KOAssistant's selection menu", 1, true) ~= nil,
        "and the step of the release that was skipped: " .. note.title)
    TestRunner:assertTrue(note.title:find("\u{2022} Icons: not set", 1, true) ~= nil
        and note.title:find("\u{2022} Button marks: not set", 1, true) ~= nil, "and the steps this install has not set (B946)")
    TestRunner:assertTrue(note.title:find("Language: not set", 1, true) == nil and note.title:find("Privacy: not set", 1, true) == nil
        and note.title:find("Text selection: not set", 1, true) == nil, "a step that is set, or listed already, gets no such line")
    TestRunner:assertTrue(note.title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Check now | Later")
    ui:tap("Check now")
    TestRunner:assertEqual(stored.features._wizard_version, "0.26.1", "the stamp is this version")
    TestRunner:assertEqual(table.concat(asked, " > "), "icons > marks > selection (forced) > finish",
        "the listed step forced, the unset ones on their own probe, nothing else")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, stored.features._wizard_version, "0.26.1", SetupWizard.UPDATE_STEPS), "none",
        "and the note does not come again")
    restore()
    ui:restore()

    -- Later stamps too, and asks nothing
    ui = Recorder.install()
    SetupWizard, plugin, stored, asked, restore = updateCheck({ _wizard_version = "0.25.0" }, { provider = true }, "0.26.1")
    SetupWizard.runUpdate(plugin)
    ui:tap("Later")
    TestRunner:assertEqual(stored.features._wizard_version, "0.26.1")
    TestRunner:assertEqual(#asked, 0)
    restore()
    ui:restore()

    -- a reader two listed releases behind is asked both releases' steps
    ui = Recorder.install()
    SetupWizard, plugin, stored, asked, restore = updateCheck({ _wizard_version = "0.23.0" },
        { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true, gestures = true }, "0.26.1")
    SetupWizard.runUpdate(plugin)
    local both = ui:top().title
    TestRunner:assertTrue(both:find("Privacy: every kind of data", 1, true) ~= nil and both:find("Emoji icons: a check", 1, true) ~= nil
        and both:find("The panels' gestures:", 1, true) ~= nil and both:find("Text selection: KOAssistant's", 1, true) ~= nil,
        "the note carries both releases' lines: " .. both)
    TestRunner:assertTrue(both:find("not set", 1, true) == nil, "and nothing reads as not set")
    ui:tap("Check now")
    TestRunner:assertEqual(table.concat(asked, " > "),
        "privacy (forced) > icons (forced) > selection (forced) > gestures (forced) > finish", "in the chain's order")
    restore()
    ui:restore()
end)

TestRunner:test("the update check of 0.27.0: the dictionary's line and its question, only with a dictionary to show", function()
    local all_set = { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true, gestures = true }
    local function run(features, n, version)
        local ui = Recorder.install()
        local SetupWizard, plugin, stored, asked, restore = updateCheck(features, all_set, version or "0.27.0")
        plugin.ui = { dictionary = { getNumberOfDictionaries = function() return n, n, 0 end } }
        SetupWizard.runUpdate(plugin)
        local title = ui:top().title
        ui:tap("Check now")
        restore()
        ui:restore()
        return title, table.concat(asked, " > "), stored
    end
    local title, asked, stored = run({ _wizard_version = "0.26.0" }, 2)
    TestRunner:assertTrue(title:find("KOAssistant was updated to v0.27.0.", 1, true) ~= nil
        and title:find("\u{2022} Dictionary: KOReader's definitions can show in a small popup beside the word.", 1, true) ~= nil, title)
    TestRunner:assertTrue(title:find("not set", 1, true) == nil, "said once, not again as not set: " .. title)
    TestRunner:assertEqual(asked, "dictionary (forced) > finish")
    TestRunner:assertEqual(stored.features._wizard_version, "0.27.0", "and stamped")
    -- two releases skipped, no dictionary: the older release's question alone
    title, asked = run({ _wizard_version = "0.25.0" }, 0)
    TestRunner:assertTrue(title:find("Text selection: ", 1, true) ~= nil and title:find("Dictionary", 1, true) == nil, title)
    TestRunner:assertEqual(asked, "selection (forced) > finish")
    -- the bypass on: a long-press never reaches the dictionary
    title, asked = run({ _wizard_version = "0.25.0", dictionary_bypass_enabled = true }, 2)
    TestRunner:assertTrue(title:find("Dictionary", 1, true) == nil, title)
    TestRunner:assertEqual(asked, "selection (forced) > finish")
end)

TestRunner:test("a chain asks the dictionary question in its place, and passes it by where nothing would show", function()
    local function chain(features, n, opts)
        local ui = Recorder.install()
        local SetupWizard, plugin, _stored, asked, restore = updateCheck(features, {}, "0.27.0")
        local saved_welcome, saved_restore = SetupWizard.stepWelcome, SetupWizard.stepRestore
        SetupWizard.stepWelcome = function(_plugin, _ctx, next_step) next_step() end
        SetupWizard.stepRestore = function(_plugin, _ctx, next_step) next_step() end
        plugin.ui = { dictionary = { getNumberOfDictionaries = function() return n, n, 0 end } }
        SetupWizard.runChain(plugin, opts)
        SetupWizard.stepWelcome, SetupWizard.stepRestore = saved_welcome, saved_restore
        restore()
        ui:restore()
        return table.concat(asked, " > ")
    end
    TestRunner:assertEqual(chain({}, 1, { mark_complete = true }),
        "provider > privacy > language > icons > marks > selection > dictionary > gestures > finish", "a new reader's chain")
    TestRunner:assertEqual(chain({}, 0, { mark_complete = true }),
        "provider > privacy > language > icons > marks > selection > gestures > finish", "no dictionary in KOReader yet")
    TestRunner:assertTrue(chain({ dictionary_in_popup = true }, 1, { force = true }):find("selection (forced) > dictionary (forced) > gestures (forced)", 1, true) ~= nil,
        "Run everything shows it, the popup on or not")
end)

TestRunner:test("a check cut by the font's restart keeps its steps", function()
    local ui = Recorder.install()
    local UIManager = require("ui/uimanager")
    local saved_tick = rawget(UIManager, "nextTick")
    UIManager.nextTick = function(_um, fn) fn() end
    local SetupWizard, plugin, stored, asked, restore = updateCheck(
        { _wizard_version = "0.26.1", _wizard_resume = { update = true, mark_complete = true, steps = { "selection" } } },
        { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true, gestures = true }, "0.26.1")
    TestRunner:assertTrue(SetupWizard.resumePending(plugin), "the start is taken")
    TestRunner:assertEqual(stored.features._wizard_resume, nil, "the record is used once")
    TestRunner:assertEqual(table.concat(asked, " > "), "selection (forced) > finish",
        "the stamp is this version's already, so the steps come from the record, from the icons step on")
    restore()
    UIManager.nextTick = saved_tick
    ui:restore()
    local src = read("koassistant/ui/setup_wizard.lua")
    TestRunner:assertTrue(src:find("steps = ctx.steps }", 1, true) ~= nil, "the record is written with the chain's steps")
end)

TestRunner:test("the icons question in an update check: Keep off is a stored answer, asked once", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local saved_state = SetupWizard.readFontState
    SetupWizard.readFontState = function() return "missing" end
    local ui = Recorder.install()
    local plugin, stored = selectionPlugin({})
    local went_on = 0
    SetupWizard.stepIcons(plugin, { update = true, results = {} }, function() went_on = went_on + 1 end)
    local box = ui:top()
    TestRunner:assertTrue(box ~= nil and tostring(box.text):find("Emoji icons are off. Turn them on?", 1, true) ~= nil, "the question is shown")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Turn on | Keep off")
    ui:tap("Keep off")
    TestRunner:assertEqual(stored.features.enable_emoji_icons, false, "an explicit off: the probe reads it as decided")
    TestRunner:assertEqual(stored.features.enable_emoji_panel_icons, nil, "the other two switches are not touched")
    TestRunner:assertEqual(went_on, 1, "the check goes on, once")
    ui:restore()
    -- a reader who has the icons on is not asked this, and nothing is written over their switch
    ui = Recorder.install()
    local on_plugin, on_stored = selectionPlugin({ enable_emoji_panel_icons = true })
    SetupWizard.readFontState = function() return "installed" end
    SetupWizard.stepIcons(on_plugin, { update = true, results = {} }, function() went_on = went_on + 1 end)
    TestRunner:assertEqual(ui:top(), nil, "icons on and the font there: no question")
    TestRunner:assertEqual(on_stored.features.enable_emoji_icons, nil)
    TestRunner:assertEqual(went_on, 2)
    SetupWizard.readFontState = saved_state
    ui:restore()
end)

-- Quick: Fresh start and the wizard it offers (B519). The reset writes every
-- setting's shipped value, so a step that only looks whether its setting is
-- there took itself for answered: "Run the wizard" showed the welcome and then
-- the last screen. The reset's own function runs here (cut from main.lua, with
-- the language step), and the wizard's real steps with their real probes.
local function freshStart(features)
    local src = read("main.lua")
    local function cut(name)
        local s = assert(src:find("\nfunction AskGPT:" .. name .. "(", 1, true), name)
        return src:sub(s, (assert(src:find("\nend\n", s, true))) + 4)
    end
    local Languages = require("koassistant.core.languages")
    local plugin, stored = selectionPlugin(features)
    plugin.settings.delSetting = function(_self, key) stored[key] = nil end
    assert(load("local AskGPT, UIManager, ButtonDialog, SettingsSchema, StorageRegistry, Languages, getLanguageDisplay, T, _ = ...\n"
        .. cut("quickResetFreshStart") .. cut("showWizardLanguagePicker"), "=main.lua"))(plugin, require("ui/uimanager"),
        require("ui/widget/buttondialog"), require("koassistant.ui.settings_schema"), require("koassistant.storage.storage_registry"),
        Languages, Languages.getDisplay, require("ffi/util").template, function(x) return x end)
    for _i, name in ipairs({ "resetCustomActions", "resetActionEdits", "resetActionMenus" }) do plugin[name] = function() end end
    plugin.getProviderDisplayName = function(_self, id) return id end
    -- KOReader's own gestures stay through a Fresh start, and it has a dictionary
    plugin.ui = {
        dictionary = { getNumberOfDictionaries = function() return 1, 1, 0 end },
        gestures = { settings = { data = { gesture_fm = {},
            gesture_reader = { tap_right_bottom_corner = { koassistant_quick_actions = true } } } } },
    }

    local lfs = require("libs/libkoreader-lfs")
    local UIManager, Device = require("ui/uimanager"), require("device")
    local put_back = { attributes = lfs.attributes, nextTick = rawget(UIManager, "nextTick"), broadcast = rawget(UIManager, "broadcastEvent"),
        reader = rawget(_G, "G_reader_settings"), event = package.loaded["ui/event"], backups = package.loaded["koassistant.storage.backup_manager"],
        desktop = rawget(Device, "isDesktop"), restart = rawget(Device, "canRestart") }
    -- (no key file is read, and the font is there already, so nothing is copied)
    lfs.attributes = function(path, ...)
        if tostring(path):match("apikeys%.lua$") then return nil end
        if tostring(path):match("NotoEmoji%-Regular%.ttf$") then return "file" end
        return put_back.attributes(path, ...)
    end
    UIManager.nextTick = function(_um, fn) fn() end
    local restarts = 0
    UIManager.broadcastEvent = function() restarts = restarts + 1 end
    package.loaded["ui/event"] = { new = function(_cls, name) return name end }
    package.loaded["koassistant.storage.backup_manager"] = { new = function() return { listBackups = function() return {} end } end }
    Device.isDesktop, Device.canRestart = function() return true end, function() return true end
    local koreader = {}
    _G.G_reader_settings = { readSetting = function(_self, key, default) return koreader[key] == nil and default or koreader[key] end,
        saveSetting = function(_self, key, value) koreader[key] = value end }

    local ui = Recorder.install()
    -- a window answered: KOReader's boxes and messages close before their answer runs
    local function answer(names)
        local w = ui:top()
        if w._widget ~= "ui/widget/buttondialog" then UIManager:close(w) end
        if w._widget == "ui/widget/infomessage" then return w.dismiss_callback() end
        for _i, name in ipairs(names) do
            if ui:has(name, w) then return ui:tap(name, w) end
        end
        error("no answer for: " .. tostring(w.title or w.text))
    end
    -- the windows that come, by their first line, until the last one
    local function walk(names)
        local seen = {}
        while ui:top() and #seen < 20 do
            local w = ui:top()
            seen[#seen + 1] = tostring(w.title or w.text):match("^[^\n]*")
            if seen[#seen] == "SETUP COMPLETE" then break end
            answer(names)
            if restarts > 0 then break end
        end
        return table.concat(seen, " > ")
    end
    return { plugin = plugin, stored = stored, ui = ui, answer = answer, walk = walk,
        restarted = function() restarts, ui.stack = 0, {} end,
        restore = function()
            ui:restore()
            lfs.attributes = put_back.attributes
            UIManager.nextTick, UIManager.broadcastEvent = put_back.nextTick, put_back.broadcast
            package.loaded["ui/event"], package.loaded["koassistant.storage.backup_manager"] = put_back.event, put_back.backups
            Device.isDesktop, Device.canRestart = put_back.desktop, put_back.restart
            _G.G_reader_settings = put_back.reader
        end }
end

-- what a reader who keeps everything answers
local KEEP = { "Keep as it is", "Decide later", "Skip", "Done" }

TestRunner:test("after a Fresh start, Run the wizard goes through every topic, and what was kept stays (B519)", function()
    local run = freshStart({ api_keys = { openai = "stand-in" }, interaction_languages = { "English", "French" },
        user_languages = "English, French", _selection_menu_decided = true, enhance_text_selection = true })
    run.plugin:quickResetFreshStart()
    local offer = run.ui:top()
    TestRunner:assertTrue(offer.text:find("Fresh start complete", 1, true) == 1, offer.text)
    TestRunner:assertTrue(offer.text:find("every topic again", 1, true) ~= nil, "the offer says what comes")
    run.answer({ "Run the wizard" })
    TestRunner:assertEqual(run.walk(KEEP), "Welcome to KOAssistant! > CONNECTION > PRIVACY & DATA > LANGUAGE > ICONS > BUTTON MARKS"
        .. " > TEXT SELECTION > DICTIONARY > OPEN IT FAST > SETUP COMPLETE")
    local f = run.stored.features
    TestRunner:assertEqual(table.concat(f.interaction_languages, ","), "English,French", "both languages")
    TestRunner:assertEqual(f.api_keys.openai, "stand-in", "the key")
    TestRunner:assertEqual(run.stored.setup_wizard_completed, true, "and the wizard is done")
    run.restore()

    -- Later: nothing is asked
    run = freshStart({ api_keys = { openai = "stand-in" } })
    run.plugin:quickResetFreshStart()
    local later = run.ui:top()
    TestRunner:assertEqual(table.concat(run.ui:texts(later), " | "), "Run the wizard | Later")
    TestRunner:assertEqual(later.cancel_callback, nil, "Later runs nothing")
    run.restore()
end)

TestRunner:test("a wizard that asks everything goes on asking after the font's restart", function()
    local run = freshStart({ api_keys = { openai = "stand-in" }, interaction_languages = { "English" } })
    run.plugin:quickResetFreshStart()
    run.answer({ "Run the wizard" })
    local install = { "Install", "Restart now" }
    for _i, name in ipairs(KEEP) do install[#install + 1] = name end
    TestRunner:assertEqual(run.walk(install), "Welcome to KOAssistant! > CONNECTION > PRIVACY & DATA > LANGUAGE > ICONS"
        .. " > Emoji font installed and registered. After the restart, the wizard shows a quick glyph test to confirm it works."
        .. " > Restart KOReader now to load the font? The remaining steps continue after the restart.")
    -- the next start
    run.restarted()
    TestRunner:assertTrue(require("koassistant.ui.setup_wizard").resumePending(run.plugin), "the start is taken")
    TestRunner:assertEqual(run.walk({ "Yes, enable", "Decide later", "Done" }),
        "EMOJI DISPLAY TEST > BUTTON MARKS > TEXT SELECTION > DICTIONARY > OPEN IT FAST > SETUP COMPLETE", "the remaining steps")
    TestRunner:assertEqual(run.stored.features.enable_emoji_icons, true)
    TestRunner:assertEqual(run.stored.setup_wizard_completed, true)
    run.restore()
end)

TestRunner:test("the language step with languages set names them and offers to keep them; a pick takes their place", function()
    local run = freshStart({ interaction_languages = { "English", "French" }, user_languages = "English, French" })
    local went_on = 0
    local function step()
        run.ui.stack = {}
        run.plugin:showWizardLanguagePicker(function() went_on = went_on + 1 end)
        return run.ui:top()
    end
    local box = step()
    TestRunner:assertEqual(box.title:match("^LANGUAGE\n([^\n]*)\n"), "Your Languages: English, Fran\u{E7}ais", box.title)
    TestRunner:assertTrue(box.title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(run.ui:texts()[1], "Keep as it is", "first of all")
    run.ui:tap("Keep as it is")
    TestRunner:assertEqual(went_on, 1)
    TestRunner:assertEqual(table.concat(run.stored.features.interaction_languages, ","), "English,French", "nothing is changed")
    TestRunner:assertEqual(run.ui:top(), nil, "and the step is closed")
    step()
    run.ui:tap("Deutsch")
    TestRunner:assertEqual(went_on, 2)
    TestRunner:assertEqual(table.concat(run.stored.features.interaction_languages, ","), "German")
    TestRunner:assertEqual(run.stored.features.user_languages, "German")
    -- an install from before the list keeps them as one text
    run.stored.features = { user_languages = "English, Arabic" }
    TestRunner:assertTrue(step().title:find("Your Languages: English, Arabic", 1, true) ~= nil and run.ui:has("Keep as it is"))
    -- none set: the picker of a first run
    for _i, none in ipairs({ {}, { interaction_languages = {}, user_languages = "" } }) do
        run.stored.features = none
        TestRunner:assertEqual(step().title, "Choose your AI language")
        TestRunner:assertFalse(run.ui:has("Keep as it is"), "nothing to keep")
    end
    run.restore()
end)

TestRunner:test("the selection menu's switch is read at each selection: no restart, and KOReader's own when off", function()
    local src = read("main.lua")
    local s = assert(src:find("\nfunction AskGPT:patchTextSelectionHandlers()", 1, true))
    local e = assert(src:find("\nend\n", s, true))
    local body = src:sub(s, e)
    TestRunner:assertEqual(body:find("if features.enhance_text_selection ~= true then return end", 1, true), nil,
        "the patch is installed whatever the switch says")
    TestRunner:assertEqual(select(2, body:gsub("switchOn%(%)", "")), 6,
        "its helper, a read in each of the four patched functions (the footnote popup's since B825), and the selection fix's")
    TestRunner:assertTrue(body:find("if not switchOn() or not (reader_ui and reader_ui.dictionary) then\n        return orig_args(text, hold_duration)", 1, true) ~= nil,
        "KOReader's footnote popup: its own answer to a selection when off")
    TestRunner:assertTrue(body:find("if not switchOn() then return orig_args(text, hold_duration) end", 1, true) ~= nil,
        "KOReader's dictionary window: its own answer to a selection when off")
    TestRunner:assertTrue(body:find("return orig_tv_handleTextSelection(self, text, hold_duration, start_idx, end_idx, to_source_index_func)", 1, true) ~= nil,
        "KOReader's text viewer: its own when off")
    local Schema = read("koassistant/ui/settings_schema.lua")
    local a = assert(Schema:find('id = "enhance_text_selection"', 1, true))
    local row = Schema:sub(a, a + 1400)
    TestRunner:assertEqual(row:find("restart", 1, true), nil, "the Settings row no longer asks for a restart")
end)

return TestRunner:summary()
