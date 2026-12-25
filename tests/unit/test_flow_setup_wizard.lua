-- Flow tests for the Setup Wizard's dialogs (docs/test_automation_plan.md
-- layer 1): the real showApiKeyDialog cut from main.lua, the wizard's
-- provider step driven through the UI recorder.
--
-- The first setup asks six questions (B1063): the provider, privacy, the
-- language, a long press on a word, the panels' gestures, the icons.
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

-- No test here reads the real keys file: the provider probe looks for one at
-- the last screen and in the question about a long-pressed word too. (A test
-- that wants one puts its own function over this.)
local lfs_stub = require("libs/libkoreader-lfs")
local real_attributes = lfs_stub.attributes
lfs_stub.attributes = function(path, ...)
    if tostring(path):match("apikeys%.lua$") then return nil end
    return real_attributes(path, ...)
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

-- The provider step of a first setup, driven to its end (B1063)
local function providerPlugin(features, has_key)
    local store = { features = features or {} }
    return {
        settings = {
            readSetting = function(_s, k) return store[k] end,
            saveSetting = function(_s, k, v) store[k] = v end,
            flush = function() end,
        },
        getProviderDisplayName = function(_p, id) return ({ anthropic = "Anthropic", deepseek = "DeepSeek", ollama = "Ollama" })[id] or id end,
        updateConfigFromSettings = function() end,
        testProvider = function() end,
        isProviderConfigured = function(_p, id) return has_key and has_key(id) or (store.features.api_keys or {})[id] ~= nil end,
        getCurrentProvider = function() return store.features.provider or "anthropic" end,
        getEffectiveDefaultModel = function(_p, id) return id .. "-default" end,
        showApiKeyDialog = keyDialog(),
    }, store
end

TestRunner:test("the wizard's key box says where a key comes from and how not to type it; Save goes straight to the test question", function()
    local ui = Recorder.install()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local plugin, store = providerPlugin({})
    local ctx, advanced = { results = {} }, 0
    SetupWizard.stepProvider(plugin, ctx, function() advanced = advanced + 1 end)
    TestRunner:assertTrue(ui:top().title:find("CONNECT A PROVIDER\n", 1, true) == 1
        and ui:top().title:find("the next window takes its API key and says where to get it", 1, true) ~= nil, ui:top().title)
    ui:tap("DeepSeek")
    local hint = ui:top().input_hint
    TestRunner:assertTrue(hint:find("Where to get one: platform.deepseek.com\n", 1, true) ~= nil, "the address, as it is typed: " .. hint)
    TestRunner:assertTrue(hint:find("apikeys.lua.sample in koreader/plugins/koassistant.koplugin says how", 1, true) ~= nil, "and the file that spares typing")
    ui:type("not-a-real-key")
    ui:tap("Save")
    -- (one window, not a notice under the next question)
    TestRunner:assertEqual(#ui.stack, 1, "one window is up")
    TestRunner:assertTrue(ui:top().title:find("DeepSeek API key saved.", 1, true) == 1
        and ui:top().title:find("Test the connection now? (one tiny request)", 1, true) ~= nil, "it says what was done: " .. ui:top().title)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Test provider | Continue")
    TestRunner:assertEqual(store.features.provider, "deepseek", "the first key picks its provider")
    TestRunner:assertEqual(store.features.model, "deepseek-default")
    ui:tap("Continue")
    TestRunner:assertEqual(advanced, 1)
    TestRunner:assertEqual(table.concat(ctx.results, "|"), "Provider: DeepSeek")

    -- the topic menu later: Clear in that box takes the key away and comes back to the list, and nothing reads as set
    ctx = { results = {}, force = true, single = true }
    SetupWizard.stepProvider(plugin, ctx, function() advanced = advanced + 1 end)
    TestRunner:assertTrue(ui:top().title:find("Connected: DeepSeek.", 1, true) ~= nil, ui:top().title)
    ui:tap("DeepSeek")
    ui:tap("Clear")
    TestRunner:assertEqual(store.features.api_keys.deepseek, nil)
    local list
    for _i, w in ipairs(ui.stack) do
        if type(w.title) == "string" and w.title:find("CONNECT A PROVIDER", 1, true) then list = w end
    end
    TestRunner:assertTrue(list ~= nil, "the provider list again, with nothing connected")
    TestRunner:assertEqual(#ctx.results, 0)
    TestRunner:assertEqual(advanced, 1, "the step has not gone on")
    ui:restore()

    -- outside the wizard the box still says it saved, in a notice, and tells its caller nothing was cleared
    ui = Recorder.install()
    plugin = providerPlugin({})
    local told
    plugin:showApiKeyDialog("anthropic", "Anthropic", false, function(message) told = message end)
    ui:type("not-a-real-key")
    ui:tap("Save")
    TestRunner:assertEqual(ui:top()._widget, "ui/widget/infomessage")
    TestRunner:assertEqual(told, ui:top().text, "the caller gets the notice's words")
    ui:restore()
end)

TestRunner:test("a key put into apikeys.lua before the first start: the question about the provider is passed by, or asks which one", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local lfs = require("libs/libkoreader-lfs")
    local before = { attributes = lfs.attributes, dofile = dofile }
    local keys = {}
    lfs.attributes = function(path, ...)
        if tostring(path):match("apikeys%.lua$") then return "file" end
        return before.attributes(path, ...)
    end
    _G.dofile = function(path, ...)
        if tostring(path):match("apikeys%.lua$") then return keys end
        return before.dofile(path, ...)
    end
    local function run(file_keys, features)
        keys = file_keys
        local ui = Recorder.install()
        local plugin, store = providerPlugin(features, function(id)
            return type(keys[id]) == "string" and not keys[id]:find("^YOUR_") or (features.api_keys or {})[id] ~= nil
        end)
        local ctx, advanced = { results = {} }, { 0 }
        SetupWizard.stepProvider(plugin, ctx, function() advanced[1] = advanced[1] + 1 end)
        return ui, store, ctx, advanced
    end
    -- one key: its provider is the one in use, no question
    local ui, store, ctx, advanced = run({ deepseek = "stand-in", anthropic = "YOUR_ANTHROPIC_API_KEY" }, {})
    TestRunner:assertEqual(ui:top(), nil, "nothing asked")
    TestRunner:assertEqual(store.features.provider, "deepseek")
    TestRunner:assertEqual(store.features.model, "deepseek-default")
    TestRunner:assertEqual(table.concat(ctx.results, "|"), "Provider: DeepSeek", "and the summary says it")
    TestRunner:assertEqual(advanced[1], 1)
    ui:restore()
    -- several: which one answers
    ui, store, ctx, advanced = run({ deepseek = "stand-in", openrouter = "stand-in" }, {})
    TestRunner:assertTrue(ui:top().title:find("Your apikeys.lua has keys for these. Which one should answer?", 1, true) ~= nil, ui:top().title)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "DeepSeek | openrouter")
    TestRunner:assertEqual(advanced[1], 0, "it waits for the answer")
    ui:tap("openrouter")
    TestRunner:assertEqual(store.features.provider, "openrouter")
    TestRunner:assertEqual(advanced[1], 1)
    ui:restore()
    -- the main provider's own key among them: nothing to pick, nothing written
    ui, store, ctx, advanced = run({ anthropic = "stand-in", deepseek = "stand-in" }, {})
    TestRunner:assertEqual(ui:top(), nil)
    TestRunner:assertEqual(store.features.provider, nil)
    TestRunner:assertEqual(#ctx.results, 0)
    TestRunner:assertEqual(advanced[1], 1)
    ui:restore()
    lfs.attributes, _G.dofile = before.attributes, before.dofile
end)

TestRunner:test("the privacy question: a preset goes straight on, and Block everything says what its name does not", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    for _i, case in ipairs({
        { answer = "Default (Ask)", preset = "default" }, { answer = "Allow everything", preset = "full" },
        { answer = "Block everything", preset = "minimal", says = true },
    }) do
        local ui = Recorder.install()
        local plugin = providerPlugin({})
        local applied
        plugin.applyPrivacyPresetQuietly = function(_p, preset) applied = preset end
        local ctx, advanced = { results = {} }, 0
        SetupWizard.stepPrivacy(plugin, ctx, function() advanced = advanced + 1 end)
        ui:tap(case.answer)
        TestRunner:assertEqual(applied, case.preset)
        TestRunner:assertEqual(ctx.results[1], "Privacy: " .. case.answer)
        if case.says then
            local note = ui:top()
            TestRunner:assertTrue(note ~= nil and note.text:find("Your question, the text you select and the book info (Title & author) still go with a request.", 1, true) ~= nil,
                "what still goes: " .. tostring(note and note.text))
            TestRunner:assertTrue(note.text:find("spoiler protection does not know where you are", 1, true) ~= nil, "and what stops working")
            TestRunner:assertEqual(advanced, 0)
            note.dismiss_callback()
        else
            TestRunner:assertEqual(ui:top(), nil, case.answer .. ": no window after it")
        end
        TestRunner:assertEqual(advanced, 1, case.answer)
        ui:restore()
    end
    -- the door in main.lua: the same writer as the settings' preset row, without its popup
    local src = read("main.lua")
    TestRunner:assertTrue(src:find("function AskGPT:applyPrivacyPresetQuietly(preset)\n  applyPrivacyPreset(self, preset, nil, true)\nend", 1, true) ~= nil)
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
        getProviderDisplayName = function(_p, id) return id end,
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
TestRunner:test("the last screen offers Quick Settings and the wizard's other topics, not a general chat", function()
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
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "More choices… | Open Quick Settings | Done")
        TestRunner:assertEqual(box.title:find("Nothing answers yet", 1, true) ~= nil, face.update == nil,
            "what to do first: said after a first setup alone")
        TestRunner:assertTrue(box.title:find("Settings → Setup Wizard runs any part of this again.", 1, true) ~= nil, box.title)
        TestRunner:assertTrue(type(stored.features._wizard_version) == "string", "the version's stamp is written")
        TestRunner:assertEqual(stored.features._wizard_new_install, nil, "and the install is no new one any more")
        ui:tap("Open Quick Settings")
        TestRunner:assertEqual(opened, 1, "the panel opens")
        TestRunner:assertEqual(chats, 0, "and no chat")
        TestRunner:assertTrue(ui:top() ~= box, "the last screen is closed")
        ui:restore()
    end
    -- More choices…: every topic with what is set, the two the first setup left out among them
    local more = Recorder.install()
    local set_up = selectionPlugin({ _wizard_new_install = true, api_keys = { anthropic = "stand-in" } })
    set_up.ui = { document = {}, gestures = { settings = { data = {} } } }
    SetupWizard.stepFinish(set_up, { results = {}, mark_complete = true })
    TestRunner:assertTrue(more:top().title:find("Try it: select a sentence on the page (long-press and drag) and tap Explain.", 1, true) ~= nil,
        "with a provider and a book open: " .. more:top().title)
    more:tap("More choices…")
    TestRunner:assertEqual(table.concat(more:texts(), " | "), "Connection: ✓ anthropic | Privacy: not set | Language: not set"
        .. " | Long press on a word: not set | Text selection: not set | Button marks: not set | Gestures: not set | Icons: not set"
        .. " | Run everything | Close", "the topics in the wizard's order")
    more:restore()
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
    TestRunner:assertTrue(src:find('"language", "dictionary", "selection", "marks", "gestures", "icons"', 1, true) ~= nil,
        "the probe inspector lists it, in the chain's order")
    TestRunner:assertTrue(src:find('elseif name == "selection" then', 1, true) ~= nil, "probeRaw answers it")
    TestRunner:assertEqual(table.concat(SetupWizard.UPDATE_STEPS["0.26.0"] or {}, ","), "selection")
    TestRunner:assertTrue(src:find("selection = _(", 1, true) ~= nil, "the update note has its line")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.25.0", "0.26.0-dev", SetupWizard.UPDATE_STEPS), "update")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.26.0", "0.26.0-dev", SetupWizard.UPDATE_STEPS), "none", "once")
    -- the registry knows the stamp
    local registry = read("koassistant/storage/storage_registry.lua")
    TestRunner:assertTrue(registry:find('"_selection_menu_decided"', 1, true) ~= nil)
end)

-- What a long press on a word brings up (B1009, B1063): KOReader's dictionary in
-- its own window or in the small popup, or an AI answer at once.
-- A plugin whose KOReader has `n` dictionaries in use (nil: it does not say);
-- calls = what an answer asks of the plugin besides storing it
local function dictionaryPlugin(features, n)
    local plugin, stored = selectionPlugin(features)
    local calls = {}
    plugin.syncDictionaryBypass = function()
        calls[#calls + 1] = "the bypass is " .. tostring(stored.features.dictionary_bypass_enabled)
    end
    plugin.warnIfLongPressBlocks = function(_p, kind, after)
        calls[#calls + 1] = "KOReader's long press: " .. kind
        after()
    end
    if n then
        plugin.ui = { dictionary = { getNumberOfDictionaries = function() return n + 1, n, 1 end } }
    end
    return plugin, stored, calls
end

TestRunner:test("the question about a long-pressed word: each answer writes what it stands for, once", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local ui = Recorder.install()
    local plugin, stored, calls = dictionaryPlugin({ api_keys = { anthropic = "stand-in" } }, 2)
    local ctx, went_on = { results = {} }, 0
    local function step(c) SetupWizard.stepDictionary(plugin, c, function() went_on = went_on + 1 end) end
    step(ctx)
    local title = ui:top().title
    TestRunner:assertTrue(title:find("LONG PRESS ON A WORD\nWhat should it bring up?\n", 1, true) == 1, "the question: " .. title)
    TestRunner:assertTrue(title:find("in its own window or in a small popup beside the word. Nothing is sent to an AI.", 1, true) ~= nil,
        "it says what stays on the reader")
    TestRunner:assertTrue(title:find("An AI answer at once: Quick Define explains the word as it is used there. Each word is one request to your AI provider, with its sentence.", 1, true) ~= nil,
        "and what the other answer sends, by the action's own name")
    TestRunner:assertTrue(title:find("Now: KOReader's dictionary window.", 1, true) ~= nil, "and what it brings up now")
    TestRunner:assertTrue(title:find("None is in use", 1, true) == nil and title:find("connect an AI provider first", 1, true) == nil,
        "nothing about what is missing where nothing is")
    TestRunner:assertTrue(title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "),
        "KOReader's dictionary window | The dictionary in a small popup | An AI answer | Decide later")
    ui:tap("The dictionary in a small popup")
    TestRunner:assertEqual(stored.features.dictionary_in_popup, true)
    TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, false)
    TestRunner:assertEqual(stored.features._dictionary_popup_decided, true)
    TestRunner:assertEqual(went_on, 1, "the chain goes on, once")
    TestRunner:assertEqual(table.concat(ctx.results, "|"), "Long press on a word: the dictionary in a small popup")
    TestRunner:assertEqual(#calls, 0, "the bypass was off: nothing to switch")
    -- answered: a chain passes it by; forced (the topic menu, Run everything) it shows the state
    step({ results = {} })
    TestRunner:assertEqual(went_on, 2, "not asked again")
    step({ results = {}, force = true })
    TestRunner:assertTrue(ui:top().title:find("Now: the dictionary in a small popup.", 1, true) ~= nil, ui:top().title)
    ctx = { results = {}, force = true }
    step(ctx)
    ui:tap("An AI answer")
    TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, true)
    TestRunner:assertEqual(stored.features.dictionary_in_popup, true, "the popup stays on for the words that still go to the dictionary")
    TestRunner:assertEqual(table.concat(calls, " | "), "the bypass is true | KOReader's long press: dictionary",
        "it works at once, and a KOReader setting that would keep it from coming is named")
    TestRunner:assertEqual(went_on, 3, "one answer, one step on")
    TestRunner:assertEqual(ctx.results[1], "Long press on a word: an AI answer (Quick Define)")
    step({ results = {}, force = true })
    TestRunner:assertTrue(ui:top().title:find("Now: an AI answer (Quick Define).", 1, true) ~= nil, ui:top().title)
    ui:tap("KOReader's dictionary window")
    TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, false)
    TestRunner:assertEqual(stored.features.dictionary_in_popup, false)
    TestRunner:assertEqual(calls[3], "the bypass is false", "switched back at once")
    TestRunner:assertEqual(#calls, 3)
    TestRunner:assertEqual(went_on, 4)
    ui:restore()

    -- Decide later, by its button and by a tap outside
    for _i, leave in ipairs({ "button", "outside" }) do
        ui = Recorder.install()
        local later, later_stored = dictionaryPlugin({}, 1)
        local passed = 0
        SetupWizard.stepDictionary(later, { results = {} }, function() passed = passed + 1 end)
        if leave == "button" then ui:tap("Decide later") else ui:tapOutside() end
        TestRunner:assertEqual(next(later_stored.features), nil, leave .. ": writes nothing")
        TestRunner:assertEqual(passed, 1, leave)
        ui:restore()
    end
end)

TestRunner:test("the question about a long-pressed word leaves out what this install cannot have, and says what it needs", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local KEY = { anthropic = "stand-in" }
    local NONE, CONNECT = "None is in use yet: KOReader's Search menu adds one (Settings, then Dictionary settings).",
        "For that, connect an AI provider first."
    local ASKS, WITH = "Each word is one request to your AI provider", ", with its sentence."
    for _i, case in ipairs({
        { features = {}, n = 0, rows = "KOReader's dictionary window | Decide later", says = { NONE, CONNECT }, not_says = { "small popup", ASKS } },
        { features = {}, n = nil, rows = "KOReader's dictionary window | Decide later", says = { NONE, CONNECT }, not_says = { "small popup", ASKS } },
        { features = {}, n = 1, rows = "KOReader's dictionary window | The dictionary in a small popup | Decide later",
            says = { "small popup beside the word", CONNECT }, not_says = { NONE, ASKS } },
        { features = { api_keys = KEY }, n = 0, rows = "KOReader's dictionary window | An AI answer | Decide later",
            says = { NONE, ASKS, WITH }, not_says = { CONNECT, "small popup" } },
        -- the sentence is named only where it goes along
        { features = { api_keys = KEY, dictionary_context_mode = "none" }, n = 1, says = { ASKS .. "." }, not_says = { WITH, "as it is used there" } },
        { features = { api_keys = KEY, nearby_text_sharing = "never" }, n = 1, says = { ASKS .. "." }, not_says = { WITH, "as it is used there" } },
        -- the reader's own pick for that action
        { features = { api_keys = KEY, dictionary_bypass_action = "dictionary" }, n = 1, says = { "An AI answer at once: Dictionary explains" }, not_says = {} },
    }) do
        local ui = Recorder.install()
        SetupWizard.stepDictionary(dictionaryPlugin(case.features, case.n), { results = {}, force = true, single = true }, function() end)
        local title = ui:top().title
        for _j, text in ipairs(case.says) do
            TestRunner:assertTrue(title:find(text, 1, true) ~= nil, _i .. " says: " .. text .. "\n" .. title)
        end
        for _j, text in ipairs(case.not_says) do
            TestRunner:assertTrue(title:find(text, 1, true) == nil, _i .. " does not say: " .. text .. "\n" .. title)
        end
        if case.rows then TestRunner:assertEqual(table.concat(ui:texts(), " | "), case.rows, tostring(_i)) end
        ui:restore()
    end
end)

TestRunner:test("the long-press step: its probe, its place in the chain, the topic menu, the update check and the registry", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local decided, detail = SetupWizard.probeDictionaryF({})
    TestRunner:assertFalse(decided, "never asked")
    TestRunner:assertEqual(detail, "KOReader's dictionary window")
    TestRunner:assertFalse((SetupWizard.probeDictionaryF({ dictionary_in_popup = false, dictionary_bypass_enabled = false })),
        "a stored off is the schema's default after a reset, not an answer")
    TestRunner:assertTrue((SetupWizard.probeDictionaryF({ dictionary_in_popup = false, _dictionary_popup_decided = true })))
    local on, on_detail = SetupWizard.probeDictionaryF({ dictionary_in_popup = true })
    TestRunner:assertTrue(on, "turned on by hand in the settings: nothing left to ask")
    TestRunner:assertEqual(on_detail, "the dictionary in a small popup")
    -- the bypass on: a word goes to the action, whatever the popup's switch says
    for _i, popup in ipairs({ true, false }) do
        local ai, ai_detail = SetupWizard.probeDictionaryF({ dictionary_bypass_enabled = true, dictionary_in_popup = popup }, "Quick Define")
        TestRunner:assertTrue(ai)
        TestRunner:assertEqual(ai_detail, "an AI answer (Quick Define)")
    end
    TestRunner:assertEqual(select(2, SetupWizard.probeDictionaryF({ dictionary_bypass_enabled = true })), "an AI answer",
        "its action is gone: no name")
    local src = read("koassistant/ui/setup_wizard.lua")
    TestRunner:assertEqual(select(2, src:gsub('key = "dictionary"', "")), 2, "CHAIN and the topic menu list the step")
    TestRunner:assertTrue(src:find("dictionary = true", 1, true) ~= nil, "PROBED lists it")
    TestRunner:assertTrue(src:find('elseif name == "dictionary" then', 1, true) ~= nil, "probeRaw answers it")
    TestRunner:assertEqual(table.concat(SetupWizard.UPDATE_STEPS["0.27.0"] or {}, ","), "dictionary")
    TestRunner:assertTrue(src:find("dictionary = _(", 1, true) ~= nil, "the update note has its line")
    -- the switches are the ones the settings and the dictionary door read, off as shipped
    local Schema = require("koassistant.ui.settings_schema")
    for _i, key in ipairs({ "dictionary_in_popup", "dictionary_bypass_enabled" }) do
        local row = Schema:getItemById(key)
        TestRunner:assertTrue(row ~= nil and row.path == "features." .. key and row.default == false, key .. ": off as shipped")
    end
    local registry = read("koassistant/storage/storage_registry.lua")
    TestRunner:assertTrue(registry:find('"_dictionary_popup_decided"', 1, true) ~= nil, "the registry knows the stamp")
end)

TestRunner:test("the question about a long-pressed word comes only where there is something to choose", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local BYPASS, POPUP = { dictionary_bypass_enabled = true }, { dictionary_in_popup = true }
    -- the first setup and Run everything: a dictionary in use, or a provider for the answer
    TestRunner:assertTrue(SetupWizard.dictionaryAsks({}, 1, false, false), "a dictionary in use")
    TestRunner:assertTrue(SetupWizard.dictionaryAsks({}, 0, false, true), "a provider")
    TestRunner:assertFalse(SetupWizard.dictionaryAsks({}, 0, false, false), "neither: one answer is no question")
    TestRunner:assertFalse(SetupWizard.dictionaryAsks({}, nil, false, false), "nor where KOReader does not say")
    TestRunner:assertTrue(SetupWizard.dictionaryAsks(BYPASS, 3, false, true), "the bypass on: shown, with what it is set to")
    TestRunner:assertTrue(SetupWizard.dictionaryAsks(POPUP, 1, false, false), "as is the popup")
    -- an update check: about what is new, the popup, where a word goes to KOReader's dictionary
    TestRunner:assertTrue(SetupWizard.dictionaryAsks({}, 1, true, true))
    TestRunner:assertFalse(SetupWizard.dictionaryAsks({}, 0, true, true), "no dictionary: nothing new to see")
    TestRunner:assertFalse(SetupWizard.dictionaryAsks(BYPASS, 3, true, true), "a long-press runs an action")
    TestRunner:assertFalse(SetupWizard.dictionaryAsks(POPUP, 1, true, true), "the popup on already")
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
    TestRunner:assertTrue(SetupWizard.applies((dictionaryPlugin({}, 0)), "selection", true), "no other step is held back")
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
    TestRunner:assertEqual(table.concat(asked, " > "), "selection (forced) > marks > icons > finish",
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
        "privacy (forced) > selection (forced) > gestures (forced) > icons (forced) > finish", "in the chain's order")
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
        and title:find("\u{2022} Long press on a word: KOReader's definition can come up in a small popup beside the word.", 1, true) ~= nil, title)
    TestRunner:assertTrue(title:find("not set", 1, true) == nil, "said once, not again as not set: " .. title)
    TestRunner:assertEqual(asked, "dictionary (forced) > finish")
    TestRunner:assertEqual(stored.features._wizard_version, "0.27.0", "and stamped")
    -- two releases skipped, no dictionary: the older release's question alone
    title, asked = run({ _wizard_version = "0.25.0" }, 0)
    TestRunner:assertTrue(title:find("Text selection: ", 1, true) ~= nil and title:find("Long press on a word", 1, true) == nil, title)
    TestRunner:assertEqual(asked, "selection (forced) > finish")
    -- the bypass on: a long-press never reaches the dictionary
    title, asked = run({ _wizard_version = "0.25.0", dictionary_bypass_enabled = true }, 2)
    TestRunner:assertTrue(title:find("Long press on a word", 1, true) == nil, title)
    TestRunner:assertEqual(asked, "selection (forced) > finish")
end)

TestRunner:test("the first setup asks six questions, a long-pressed word only where there is a choice; Run everything asks them all", function()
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
        "provider > privacy > language > dictionary > gestures > icons > finish",
        "a new reader's chain: nothing about button marks or text selection, the icons last")
    TestRunner:assertEqual(chain({ api_keys = { anthropic = "stand-in" } }, 0, { mark_complete = true }),
        "provider > privacy > language > dictionary > gestures > icons > finish", "a provider and no dictionary: an AI answer or not")
    TestRunner:assertEqual(chain({}, 0, { mark_complete = true }),
        "provider > privacy > language > gestures > icons > finish", "neither: nothing to choose")
    TestRunner:assertEqual(chain({ dictionary_in_popup = true }, 1, { force = true }),
        "provider (forced) > privacy (forced) > language (forced) > dictionary (forced) > selection (forced) > marks (forced)"
            .. " > gestures (forced) > icons (forced) > finish (forced)",
        "Run everything: every question, answered before or not")
end)

TestRunner:test("a check cut by the font's restart keeps its steps", function()
    local ui = Recorder.install()
    local UIManager = require("ui/uimanager")
    local saved_tick = rawget(UIManager, "nextTick")
    UIManager.nextTick = function(_um, fn) fn() end
    local SetupWizard, plugin, stored, asked, restore = updateCheck(
        { _wizard_version = "0.26.1", _wizard_resume = { update = true, mark_complete = true, steps = { "privacy", "icons" },
            results = { "Privacy: Default (Ask)" } } },
        { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true, gestures = true }, "0.26.1")
    local kept
    local finish = SetupWizard.stepFinish
    SetupWizard.stepFinish = function(p, ctx, next_step)
        kept = table.concat(ctx.results, "|")
        return finish(p, ctx, next_step)
    end
    TestRunner:assertTrue(SetupWizard.resumePending(plugin), "the start is taken")
    TestRunner:assertEqual(stored.features._wizard_resume, nil, "the record is used once")
    TestRunner:assertEqual(table.concat(asked, " > "), "icons (forced) > finish",
        "the stamp is this version's already, so the steps come from the record, from the icons step on")
    TestRunner:assertEqual(kept, "Privacy: Default (Ask)", "and the summary names what was set before the restart too")
    restore()
    UIManager.nextTick = saved_tick
    ui:restore()
    local src = read("koassistant/ui/setup_wizard.lua")
    TestRunner:assertTrue(src:find("steps = ctx.steps, results = results }", 1, true) ~= nil, "the record is written with the chain's steps and results")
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
-- the windows of a wizard that asks everything, from the provider to the gestures
local ASKED = "Welcome to KOAssistant! > CONNECTION > PRIVACY & DATA > LANGUAGE > LONG PRESS ON A WORD > TEXT SELECTION"
    .. " > BUTTON MARKS > OPEN IT FAST > ICONS"

TestRunner:test("after a Fresh start, Run the wizard goes through every topic, and what was kept stays (B519)", function()
    local run = freshStart({ api_keys = { openai = "stand-in" }, interaction_languages = { "English", "French" },
        user_languages = "English, French", _selection_menu_decided = true, enhance_text_selection = true })
    run.plugin:quickResetFreshStart()
    local offer = run.ui:top()
    TestRunner:assertTrue(offer.text:find("Fresh start complete", 1, true) == 1, offer.text)
    TestRunner:assertTrue(offer.text:find("every topic again", 1, true) ~= nil, "the offer says what comes")
    run.answer({ "Run the wizard" })
    TestRunner:assertEqual(run.walk(KEEP), ASKED .. " > SETUP COMPLETE")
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
    TestRunner:assertEqual(run.walk(install), ASKED
        .. " > The emoji font is installed. Restart KOReader now to load it? The setup then ends with a quick look at the icons.",
        "one window about the font, and it is the last question")
    -- the next start
    run.restarted()
    TestRunner:assertTrue(require("koassistant.ui.setup_wizard").resumePending(run.plugin), "the start is taken")
    TestRunner:assertEqual(run.walk({ "Yes, enable" }), "EMOJI DISPLAY TEST > SETUP COMPLETE", "the look at the icons ends it")
    local summary = run.ui:top().title
    TestRunner:assertTrue(summary:find("• Language: English", 1, true) ~= nil and summary:find("• Emoji icons enabled", 1, true) ~= nil,
        "the summary names what was set before the restart too: " .. summary)
    TestRunner:assertTrue(summary:find("restart pending", 1, true) == nil and summary:find("Restart KOReader to finish", 1, true) == nil,
        "and asks for no restart that has been")
    TestRunner:assertEqual(run.stored.features.enable_emoji_icons, true)
    TestRunner:assertEqual(run.stored.setup_wizard_completed, true)
    run.restore()
end)

TestRunner:test("the emoji font where KOReader cannot restart itself (Android, a Mac), and from its topic alone", function()
    local UIManager = require("ui/uimanager")
    local Device = require("device")
    local put_back, asked = rawget(UIManager, "askForRestart"), 0
    UIManager.askForRestart = function() asked = asked + 1 end
    local install = { "Install" }
    for _i, name in ipairs(KEEP) do install[#install + 1] = name end
    -- the setup: its last window follows Install, and asks for the restart
    local run = freshStart({ api_keys = { openai = "stand-in" }, interaction_languages = { "English" } })
    Device.canRestart = function() return false end
    run.plugin:quickResetFreshStart()
    run.answer({ "Run the wizard" })
    TestRunner:assertEqual(run.walk(install), ASKED .. " > SETUP COMPLETE", "no window between Install and the last one")
    TestRunner:assertTrue(run.ui:top().title:find("Restart KOReader to finish", 1, true) ~= nil, run.ui:top().title)
    TestRunner:assertEqual(asked, 0, "KOReader's own note does not cover it")
    run.restore()
    -- the topic alone: its own words, then KOReader's question where it can restart
    for _i, can in ipairs({ true, false }) do
        run = freshStart({})
        Device.canRestart = function() return can end
        asked = 0
        local went_on = 0
        require("koassistant.ui.setup_wizard").stepIcons(run.plugin, { force = true, single = true, results = {} },
            function() went_on = went_on + 1 end)
        run.answer({ "Install" })
        TestRunner:assertTrue(run.ui:top().text:find("The emoji font is installed. Restart KOReader to load it.", 1, true) == 1,
            tostring(run.ui:top().text))
        run.answer({})
        TestRunner:assertEqual(asked, can and 1 or 0, "KOReader's question, canRestart " .. tostring(can))
        TestRunner:assertEqual(went_on, 1, "and the topic menu comes back")
        run.restore()
    end
    UIManager.askForRestart = put_back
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

TestRunner:test("the first start of a new install brings the welcome, also with a key in the file already", function()
    -- the seed of a new install writes the mark, the wizard reads and clears it, the registry knows it
    local main_src = read("main.lua")
    local seed = main_src:match("_koa_mark_same_name_migrated = true,(.-)\n    }\n") or ""
    TestRunner:assertTrue(seed:find("_wizard_new_install = true,", 1, true) ~= nil, "in the fresh-install seed")
    local registry = read("koassistant/storage/storage_registry.lua")
    TestRunner:assertTrue(registry:find('"_wizard_new_install"', 1, true) ~= nil)
    local SetupWizard = require("koassistant.ui.setup_wizard")
    for _i, case in ipairs({ { mark = true, face = "fresh" }, { mark = nil, face = "update" } }) do
        local plugin = dictionaryPlugin({ api_keys = { anthropic = "stand-in" }, _wizard_new_install = case.mark }, 1)
        TestRunner:assertEqual(SetupWizard.face(plugin), case.face,
            case.mark and "a new install with a key" or "an install from before the mark with a key: its update check, as before")
    end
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
