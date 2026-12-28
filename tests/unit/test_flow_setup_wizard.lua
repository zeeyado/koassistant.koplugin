-- Flow tests for the Setup Wizard's dialogs (docs/test_automation_plan.md
-- layer 1): the real showApiKeyDialog cut from provider_pages.lua, the wizard's
-- provider step driven through the UI recorder.
--
-- The first setup asks seven questions (B1063): the provider, privacy, the
-- language, a long press on a word, the panels' gestures, the automatic backup
-- (B1128), the icons.
--
-- The sweep of 2026-11-06: a key entry cancelled from the provider list
-- (Cancel, an empty Save, the Back key) returns to the list instead of
-- leaving the wizard.
--
-- Every question is one window (question_window.lua; its own test:
-- test_question_window). The stand-in for KOReader's dialog here takes no
-- widget, so the words under a heading stand in its title.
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

-- The page a chain stands on is drawn by KOReader's containers: here it is a
-- stand-in that the recorder keeps on its stack (the real one: the headless
-- scenario s61_setup_wizard). Put back at the end of the file.
local QuestionWindow = require("koassistant.ui.question_window")
local real_page = QuestionWindow.page
QuestionWindow.page = function(title) return { _widget = "the page", title = title } end
-- one that is up already, for a step run by itself
local function aPage()
    local page = QuestionWindow.page("a page")
    require("ui/uimanager"):show(page)
    return page
end

print("Running: test_flow_setup_wizard")
print("")

-- the real key dialog, cut from its file and bound to stubs for its upvalues
local function keyDialog()
    local src = read("koassistant/ui/provider_pages.lua")
    local s = src:find("function ProviderPages.showApiKeyDialog(self", 1, true)
    local e = src:find("\nend\n", s, true)
    local body = src:sub(s, e + 4)
    local chunk = "local ProviderPages, UIManager, InfoMessage, T, _, maskApiKey, hasFileApiKey, hasAnyApiKeys, firstKeySwitches = ...\n"
        .. "local ModelLists = require('koassistant.request.model_lists')\n" .. body
    local fn = assert(load(chunk, "=showApiKeyDialog"))
    local pages = {}
    fn(pages, require("ui/uimanager"), require("ui/widget/infomessage"), require("ffi/util").template,
        function(x) return x end,
        function(k) return k ~= "" and "****" or "" end,
        function() return false end,
        function() return false end,
        function(current, provider, configured, others) return current ~= provider and not configured and not others end)
    return pages.showApiKeyDialog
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
        testModel = function() end,
        isProviderConfigured = function() return false end,
        getCurrentProvider = function() return "anthropic" end,
        getEffectiveDefaultModel = function() return "m" end,
        showApiKeyDialog = keyDialog(),
    }
    local function run(exit)
        ui.stack = {}
        local advanced = 0
        SetupWizard.stepProvider(plugin, { force = false }, function() advanced = advanced + 1 end)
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
        testModel = function() end,
        isProviderConfigured = function(_p, id) return has_key and has_key(id) or (store.features.api_keys or {})[id] ~= nil end,
        getCurrentProvider = function() return store.features.provider or "anthropic" end,
        getCurrentModel = function() return store.features.model end,
        getEffectiveDefaultModel = function(_p, id) return id .. "-default" end,
        showApiKeyDialog = keyDialog(),
    }, store
end

TestRunner:test("From a file… in the key box: the keyboard makes way, the key found stands in the box, and Save keeps it", function()
    local ui = Recorder.install()
    local plugin, store = providerPlugin({})
    local KeyFile = require("koassistant.ui.key_file")
    local real_pick, asked = KeyFile.pick, nil
    KeyFile.pick = function(opts) asked = opts end
    plugin:showApiKeyDialog("deepseek", "DeepSeek", false, function() end)
    local box, did = ui:top(), {}
    box.onCloseKeyboard = function() did[#did + 1] = "keyboard away" end
    box.onShowKeyboard = function() did[#did + 1] = "keyboard up" end
    box.setInputText = function(w, text) w._typed = text did[#did + 1] = "the key" end
    ui:tap("From a file…")
    TestRunner:assertEqual(table.concat(did, ", "), "keyboard away", "before the picker opens")
    asked.on_cancel()
    TestRunner:assertEqual(table.concat(did, ", "), "keyboard away, keyboard up")
    TestRunner:assertTrue(ui:top() == box and box._typed == nil, "no pick changes nothing")
    TestRunner:assertEqual(asked.mask("not-a-real-key"), "****", "a list of keys shows them masked, as every other list does")
    ui:tap("From a file…")
    asked.on_key("not-a-real-key")
    TestRunner:assertEqual(table.concat(did, ", "), "keyboard away, keyboard up, keyboard away, the key, keyboard up")
    TestRunner:assertEqual(store.features.api_keys, nil, "nothing is saved before Save")
    ui:tap("Save")
    TestRunner:assertEqual(store.features.api_keys.deepseek, "not-a-real-key")
    KeyFile.pick = real_pick
    ui:restore()
end)

TestRunner:test("the wizard's key box says where a key comes from and how not to type it; Save goes straight to the test question", function()
    local ui = Recorder.install()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local plugin, store = providerPlugin({})
    local advanced = 0
    SetupWizard.stepProvider(plugin, {}, function() advanced = advanced + 1 end)
    TestRunner:assertTrue(ui:top().title:find("Connect an AI provider\n", 1, true) == 1
        and ui:top().title:find("the next window takes its API key and says where to get it", 1, true) ~= nil, ui:top().title)
    TestRunner:assertTrue(ui:has("Skip"), "a question can be passed by")
    ui:tap("DeepSeek")
    local hint = ui:top().input_hint
    TestRunner:assertTrue(hint:find("Where to get one: platform.deepseek.com\n", 1, true) ~= nil, "the address, as it is typed: " .. hint)
    TestRunner:assertTrue(hint:find("Long to type? From a file… reads it from a text file", 1, true) ~= nil and ui:texts()[1] == "From a file…",
        "and the button that spares typing")
    ui:type("not-a-real-key")
    ui:tap("Save")
    -- (one window, not a notice under the next question)
    TestRunner:assertEqual(#ui.stack, 1, "one window is up")
    TestRunner:assertTrue(ui:top().title:find("AI provider\nDeepSeek API key saved.", 1, true) == 1
        and ui:top().title:find("A few small requests show whether it works.", 1, true) ~= nil, "it says what was done: " .. ui:top().title)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Test Model | Continue")
    TestRunner:assertEqual(store.features.provider, "deepseek", "the first key picks its provider")
    TestRunner:assertEqual(store.features.model, "deepseek-default")
    -- the test's own window comes over this one, which stays for a second try
    local tested
    plugin.testModel = function(_p, id, model) tested = id .. ": " .. tostring(model) end
    ui:tap("Test Model")
    TestRunner:assertEqual(tested, "deepseek: deepseek-default", "the model in use")
    TestRunner:assertTrue(ui:has("Continue"), "still there after a test")
    store.features.provider, store.features.model = "gemini", "another-one"
    ui:tap("Test Model")
    TestRunner:assertEqual(tested, "deepseek: deepseek-default", "where another provider answers: the one it would start with")
    store.features.provider, store.features.model = "deepseek", "deepseek-default"
    ui:tap("Continue")
    TestRunner:assertEqual(advanced, 1)
    TestRunner:assertEqual(ui:top(), nil)
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "provider"), "DeepSeek", "what the last window says of it")

    -- the topic menu later: Clear in that box takes the key away and comes back to the list, and nothing reads as set
    SetupWizard.stepProvider(plugin, { force = true, single = true }, function() advanced = advanced + 1 end)
    TestRunner:assertTrue(ui:top().title:find("AI provider\nConnected: DeepSeek.", 1, true) == 1, ui:top().title)
    TestRunner:assertEqual(ui:texts()[1], "Keep as it is", "first of all")
    ui:tap("DeepSeek")
    ui:tap("Clear")
    TestRunner:assertEqual(store.features.api_keys.deepseek, nil)
    local list
    for _i, w in ipairs(ui.stack) do
        if type(w.title) == "string" and w.title:find("Connect an AI provider", 1, true) == 1 then list = w end
    end
    TestRunner:assertTrue(list ~= nil, "the provider list again, with nothing connected")
    TestRunner:assertTrue(ui:has("Back", list) and not ui:has("Skip", list), "from the menu the way out leads back to it")
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "provider"), "not set")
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

TestRunner:test("Ollama needs no key: it is picked at once, and its window has the row that sets its address", function()
    local ui = Recorder.install()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local plugin, store = providerPlugin({ model = "another-one" })
    local asked, advanced = 0, 0
    plugin.showOllamaServerManager = function() asked = asked + 1 end
    SetupWizard.stepProvider(plugin, {}, function() advanced = advanced + 1 end)
    ui:tap("Ollama (local)")
    TestRunner:assertEqual(store.features.provider, "ollama")
    TestRunner:assertEqual(store.features.model, nil, "another provider's model goes")
    TestRunner:assertTrue(ui:top().title:find("Ollama needs no API key.", 1, true) ~= nil
        and ui:top().title:find("localhost:11434", 1, true) ~= nil, "it says where it is looked for: " .. ui:top().title)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Set its address… | Test Model | Continue")
    ui:tap("Set its address…")
    TestRunner:assertEqual(asked, 1)
    TestRunner:assertTrue(ui:has("Continue"), "the window waits under it")
    ui:tap("Continue")
    TestRunner:assertEqual(advanced, 1)
    ui:restore()

    -- every other built-in provider stands one tap further, and Back comes from there
    ui = Recorder.install()
    SetupWizard.stepProvider((providerPlugin({})), {}, function() end)
    local first = table.concat(ui:texts(), " | ")
    ui:tap("Other providers…")
    TestRunner:assertTrue(ui:has("groq") and not ui:has("DeepSeek"), "the others: " .. table.concat(ui:texts(), " | "))
    ui:tap("Back")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), first, "the first list again")
    ui:tap("Other providers…")
    ui:tapOutside()
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), first, "by a tap beside it too")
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
        local advanced = { 0 }
        SetupWizard.stepProvider(plugin, {}, function() advanced[1] = advanced[1] + 1 end)
        return ui, store, plugin, advanced
    end
    -- one key: its provider is the one in use, no question
    local ui, store, plugin, advanced = run({ deepseek = "stand-in", anthropic = "YOUR_ANTHROPIC_API_KEY" }, {})
    TestRunner:assertEqual(ui:top(), nil, "nothing asked")
    TestRunner:assertEqual(store.features.provider, "deepseek")
    TestRunner:assertEqual(store.features.model, "deepseek-default")
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "provider"), "DeepSeek", "and the last window says it")
    TestRunner:assertEqual(advanced[1], 1)
    ui:restore()
    -- several: which one answers
    ui, store, plugin, advanced = run({ deepseek = "stand-in", openrouter = "stand-in" }, {})
    TestRunner:assertTrue(ui:top().title:find("Your apikeys.lua has keys for these. Which one should answer?", 1, true) ~= nil, ui:top().title)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "DeepSeek | openrouter")
    TestRunner:assertEqual(advanced[1], 0, "it waits for the answer")
    ui:tap("openrouter")
    TestRunner:assertEqual(store.features.provider, "openrouter")
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "provider"), "openrouter and 1 more")
    TestRunner:assertEqual(advanced[1], 1)
    ui:restore()
    -- the main provider's own key among them: nothing to pick, nothing written
    ui, store, plugin, advanced = run({ anthropic = "stand-in", deepseek = "stand-in" }, {})
    TestRunner:assertEqual(ui:top(), nil)
    TestRunner:assertEqual(store.features.provider, nil)
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "provider"), "Anthropic and 1 more")
    TestRunner:assertEqual(advanced[1], 1)
    ui:restore()
    lfs.attributes, _G.dofile = before.attributes, before.dofile
end)

TestRunner:test("the privacy question: a preset goes straight on, and Block everything says what its name does not", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    for _i, case in ipairs({
        { answer = "● Default (Ask)", preset = "default" }, { answer = "○ Allow everything", preset = "full" },
        { answer = "○ Block everything", preset = "minimal", says = true },
    }) do
        local ui = Recorder.install()
        local plugin = providerPlugin({})
        local applied
        plugin.applyPrivacyPresetQuietly = function(_p, preset) applied = preset end
        local advanced = 0
        SetupWizard.stepPrivacy(plugin, {}, function() advanced = advanced + 1 end)
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "● Default (Ask) | ○ Allow everything | ○ Block everything | Skip",
            "what is set now is marked")
        TestRunner:assertTrue(ui:top().title:find("Privacy\nSome actions use more than the words you select", 1, true) == 1, ui:top().title)
        ui:tap(case.answer)
        TestRunner:assertEqual(applied, case.preset)
        if case.says then
            local note = ui:top()
            TestRunner:assertTrue(note ~= nil and note.title:find("Everything is blocked\nYour question, the text you select and the book information (Title & author) still go with a request.", 1, true) == 1,
                "what still goes: " .. tostring(note and note.title))
            TestRunner:assertTrue(note.title:find("spoiler protection does not know where you are", 1, true) ~= nil, "and what stops working")
            TestRunner:assertEqual(advanced, 0)
            ui:tap("Continue")
        end
        TestRunner:assertEqual(ui:top(), nil, case.answer .. ": no window after it")
        TestRunner:assertEqual(advanced, 1, case.answer)
        ui:restore()
    end
    -- passed by: nothing is written, and it can come again
    local ui = Recorder.install()
    local plugin, store = providerPlugin({})
    plugin.applyPrivacyPresetQuietly = function() error("no preset was picked") end
    SetupWizard.stepPrivacy(plugin, {}, function() end)
    ui:tap("Skip")
    TestRunner:assertEqual(next(store.features), nil)
    -- an update check: what is new, and that nothing of theirs was changed
    SetupWizard.stepPrivacy(plugin, { update = true, force = true }, function() end)
    TestRunner:assertTrue(ui:top().title:find("Privacy\nNew: KOAssistant asks you the first time", 1, true) == 1
        and ui:top().title:find("Your books' own settings and your trusted providers are as they were.", 1, true) ~= nil, ui:top().title)
    ui:restore()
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

-- The question about the selection menu (B795): one answer writes the switch and the stamp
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

TestRunner:test("the question about the selection menu: asked once, each answer writes the switch and the stamp", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local ui = Recorder.install()
    local plugin, stored = selectionPlugin({})
    local went_on = 0
    SetupWizard.stepSelection(plugin, {}, function() went_on = went_on + 1 end)
    local box = ui:top()
    TestRunner:assertTrue(box ~= nil and box.title:find("Selection menu\n", 1, true) == 1, "the question is shown")
    TestRunner:assertTrue(box.title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "),
        "○ In KOReader's windows too (recommended) | ● Only in KOAssistant's windows | Skip",
        "the question names the answer most readers will want; the default itself stays off (B826)")
    TestRunner:assertTrue(box.title:find("Copy, Dictionary, Wikipedia, Translate and your actions", 1, true) ~= nil
        and box.title:find("KOReader's dictionary window, text viewers and footnotes can have it too", 1, true) ~= nil,
        "and says what the menu gives, and where")
    ui:tap("○ In KOReader's windows too (recommended)")
    TestRunner:assertEqual(stored.features.enhance_text_selection, true)
    TestRunner:assertEqual(stored.features._selection_menu_decided, true)
    TestRunner:assertEqual(went_on, 1, "the chain goes on, once")
    -- answered: the chain passes it by; forced (the update check, the topic menu) it shows the state
    SetupWizard.stepSelection(plugin, {}, function() went_on = went_on + 1 end)
    TestRunner:assertEqual(went_on, 2, "not asked again")
    SetupWizard.stepSelection(plugin, { force = true }, function() went_on = went_on + 1 end)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "),
        "● In KOReader's windows too (recommended) | ○ Only in KOAssistant's windows | Skip")
    ui:tap("○ Only in KOAssistant's windows")
    TestRunner:assertEqual(stored.features.enhance_text_selection, false)
    TestRunner:assertEqual(went_on, 3)
    ui:restore()

    ui = Recorder.install()
    local later, later_stored = selectionPlugin({})
    local passed = 0
    SetupWizard.stepSelection(later, {}, function() passed = passed + 1 end)
    ui:tap("Skip")
    TestRunner:assertEqual(later_stored.features.enhance_text_selection, nil, "Skip writes nothing")
    TestRunner:assertEqual(later_stored.features._selection_menu_decided, nil, "and is asked again another time")
    TestRunner:assertEqual(passed, 1)
    ui:restore()
end)

-- The last window (B826; the maintainer, 2026-12-02: "should we be offering to
-- open a general chat after it? seems strange? maybe should offer to show
-- quick settings panel instead?")
TestRunner:test("the last window offers Quick Settings and the wizard's other topics, not a general chat", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    for _i, face in ipairs({ { mark_complete = true }, { update = true } }) do
        local ui = Recorder.install()
        local plugin, stored = selectionPlugin({})
        local opened, chats = 0, 0
        plugin.onKOAssistantAISettings = function() opened = opened + 1 end
        plugin.onKOAssistantGeneralChat = function() chats = chats + 1 end
        local ctx = { topics = { "provider", "privacy" }, mark_complete = face.mark_complete, update = face.update, page = aPage() }
        SetupWizard.stepFinish(plugin, ctx)
        local box = ui:top()
        TestRunner:assertTrue(box ~= nil and box.title:find(face.update and "Update check complete\n" or "Setup complete\n", 1, true) == 1,
            "the last window is shown")
        TestRunner:assertTrue(box.title:find("• AI provider: not set\n• Privacy: Default (Ask)\n", 1, true) ~= nil,
            "what each topic of this chain is set to now: " .. box.title)
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "More choices… | Open Quick Settings | Done")
        TestRunner:assertEqual(box.title:find("Nothing answers yet", 1, true) ~= nil, face.update == nil,
            "what to do first: said after a first setup alone")
        TestRunner:assertTrue(box.title:find("Settings → Setup Wizard changes any of this later.", 1, true) ~= nil, box.title)
        TestRunner:assertTrue(type(stored.features._wizard_version) == "string", "the version's stamp is written")
        TestRunner:assertEqual(stored.features._wizard_new_install, nil, "and the install is no new one any more")
        ui:tap("Open Quick Settings")
        TestRunner:assertEqual(opened, 1, "the panel opens")
        TestRunner:assertEqual(chats, 0, "and no chat")
        TestRunner:assertEqual(#ui.stack, 0, "the last window is closed, and the page behind it")
        ui:restore()
    end
    -- the other ways out close the page too: Done, and a tap beside the window
    for _i, way in ipairs({ "Done", "beside" }) do
        local ui = Recorder.install()
        SetupWizard.stepFinish((selectionPlugin({})), { topics = {}, page = aPage() })
        if way == "Done" then ui:tap("Done") else ui:tapOutside() end
        TestRunner:assertEqual(#ui.stack, 0, way)
        ui:restore()
    end
    -- More choices…: every topic with what is set, the two the first setup left out among them
    local more = Recorder.install()
    local set_up = selectionPlugin({ _wizard_new_install = true, api_keys = { anthropic = "stand-in" } })
    set_up.ui = { document = {}, gestures = { settings = { data = {} } } }
    SetupWizard.stepFinish(set_up, { topics = {}, mark_complete = true, page = aPage() })
    TestRunner:assertTrue(more:top().title:find("Try it: select a sentence on the page (long-press and drag) and tap Explain.", 1, true) ~= nil,
        "with a provider and a book open: " .. more:top().title)
    TestRunner:assertTrue(more:top().title:find("Quick Settings has more tiles than you may need. Long-press one to move or remove it.", 1, true) ~= nil,
        "said beside the button that opens it: " .. more:top().title)
    more:tap("More choices…")
    TestRunner:assertEqual(#more.stack, 1, "the topics stand over the reader's own page")
    TestRunner:assertEqual(table.concat(more:texts(), " | "), "AI provider: ✓ anthropic | Privacy: not set | Language: not set"
        .. " | Long press on a word: not set | Selection menu: not set | Button marks: not set | Gestures: not set | Automatic backup: not set"
        .. " | Icons: not set | Run everything | Close", "the topics in the wizard's order")
    more:restore()
    -- a single topic run from the menu has no last window
    local ui = Recorder.install()
    local plugin = selectionPlugin({})
    local went_on = 0
    SetupWizard.stepFinish(plugin, { single = true }, function() went_on = went_on + 1 end)
    TestRunner:assertEqual(went_on, 1)
    TestRunner:assertEqual(ui:top(), nil)
    ui:restore()
end)

TestRunner:test("what each topic is set to, in the words of its own window", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local saved_state = SetupWizard.readFontState
    local font = "installed"
    SetupWizard.readFontState = function() return font end
    local saved_reader = rawget(_G, "G_reader_settings")
    local locale
    _G.G_reader_settings = { readSetting = function(_s, key) return key == "language" and locale or nil end }
    local function state(features, key) return SetupWizard.stateOf((selectionPlugin(features)), key) end
    TestRunner:assertEqual(state({}, "privacy"), "Default (Ask)")
    -- the languages by their own names; with none set, the one KOReader is in
    TestRunner:assertEqual(state({ interaction_languages = { "German", "French" } }, "language"), "Deutsch, Fran\u{E7}ais")
    TestRunner:assertEqual(state({ user_languages = "English, Arabic" }, "language"), "English, Arabic")
    TestRunner:assertEqual(state({}, "language"), "not set")
    locale = "de"
    TestRunner:assertEqual(state({}, "language"), "Deutsch (auto)")
    -- the icons: what a reader sees, not what was stored
    TestRunner:assertEqual(state({}, "icons"), "off")
    TestRunner:assertEqual(state({ enable_emoji_icons = false }, "icons"), "off")
    TestRunner:assertEqual(state({ enable_emoji_icons = true }, "icons"), "on")
    TestRunner:assertEqual(state({ _wizard_font_pending_confirm = true }, "icons"), "on after a restart")
    font = "restart"
    TestRunner:assertEqual(state({ enable_emoji_icons = true }, "icons"), "on after a restart")
    SetupWizard.readFontState = saved_state

    -- the two panels are two lines, each with its gestures; the mode is named where it is not the panel's own
    local ui = Recorder.install()
    local plugin = selectionPlugin({})
    plugin.ui = { gestures = { settings = { data = {
        gesture_reader = { tap_right_bottom_corner = { koassistant_quick_actions = true } },
        gesture_fm = { tap_right_bottom_corner = { koassistant_quick_actions = true } },
    } } } }
    SetupWizard.stepFinish(plugin, { topics = { "gestures" }, page = aPage() })
    TestRunner:assertTrue(ui:top().title:find("• Quick Settings: not set\n", 1, true) ~= nil, ui:top().title)
    local line = ui:top().title:match("• Quick Actions: ([^\n]*)")
    TestRunner:assertTrue(line ~= nil and select(2, line:gsub("[Tt]ap bottom%-right corner", "")) == 2
        and select(2, line:gsub("%(", "")) == 1, "one with its mode, one without: " .. tostring(line))
    ui:restore()
    _G.G_reader_settings = saved_reader
end)

TestRunner:test("the step about the selection menu: its probe, its place in the chain, the topic menu and this release's update check", function()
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
    TestRunner:assertEqual(select(2, src:gsub('key = "selection"', "")), 1, "CHAIN lists the step, and the topic menu is made from it")
    TestRunner:assertTrue(src:find("selection = true", 1, true) ~= nil, "PROBED lists it")
    TestRunner:assertTrue(src:find('"language", "dictionary", "selection", "marks", "gestures", "backup", "icons"', 1, true) ~= nil,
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
    local went_on = 0
    local function step(c) SetupWizard.stepDictionary(plugin, c, function() went_on = went_on + 1 end) end
    step({})
    local title = ui:top().title
    TestRunner:assertTrue(title:find("Long press on a word\nWhat should it bring up?\n", 1, true) == 1, "the question: " .. title)
    TestRunner:assertTrue(title:find("KOReader's dictionary sends nothing to an AI.", 1, true) ~= nil, "it says what stays on the reader")
    TestRunner:assertTrue(title:find("An AI answer (Quick Define) explains the word as it is used there. Each word is one request, with its sentence.", 1, true) ~= nil,
        "and what the other answer sends, by the action's own name")
    TestRunner:assertTrue(title:find("No dictionary is in use", 1, true) == nil and title:find("connect an AI provider first", 1, true) == nil,
        "nothing about what is missing where nothing is")
    TestRunner:assertTrue(title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "),
        "● KOReader's dictionary window | ○ The dictionary in a small popup | ○ An AI answer | Skip", "with what it brings up now marked")
    ui:tap("○ The dictionary in a small popup")
    TestRunner:assertEqual(stored.features.dictionary_in_popup, true)
    TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, false)
    TestRunner:assertEqual(stored.features._dictionary_popup_decided, true)
    TestRunner:assertEqual(went_on, 1, "the chain goes on, once")
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "dictionary"), "the dictionary in a small popup")
    TestRunner:assertEqual(#calls, 0, "the bypass was off: nothing to switch")
    -- answered: a chain passes it by; forced (the topic menu, Run everything) it shows the state
    step({})
    TestRunner:assertEqual(went_on, 2, "not asked again")
    step({ force = true })
    TestRunner:assertTrue(ui:has("● The dictionary in a small popup") and ui:has("○ An AI answer"), table.concat(ui:texts(), " | "))
    ui:tap("○ An AI answer")
    TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, true)
    TestRunner:assertEqual(stored.features.dictionary_in_popup, true, "the popup stays on for the words that still go to the dictionary")
    TestRunner:assertEqual(table.concat(calls, " | "), "the bypass is true | KOReader's long press: dictionary",
        "it works at once, and a KOReader setting that would keep it from coming is named")
    TestRunner:assertEqual(went_on, 3, "one answer, one step on")
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "dictionary"), "an AI answer (Quick Define)")
    step({ force = true })
    TestRunner:assertEqual(table.concat(ui:texts(), " | "),
        "○ KOReader's dictionary window | ○ The dictionary in a small popup | ● An AI answer | Skip", "one is picked, whatever the popup's switch says")
    ui:tap("○ KOReader's dictionary window")
    TestRunner:assertEqual(stored.features.dictionary_bypass_enabled, false)
    TestRunner:assertEqual(stored.features.dictionary_in_popup, false)
    TestRunner:assertEqual(calls[3], "the bypass is false", "switched back at once")
    TestRunner:assertEqual(#calls, 3)
    TestRunner:assertEqual(went_on, 4)
    ui:restore()

    -- passed by, by its button and by a tap outside
    for _i, way in ipairs({ "button", "outside" }) do
        ui = Recorder.install()
        local later, later_stored = dictionaryPlugin({}, 1)
        local passed = 0
        SetupWizard.stepDictionary(later, {}, function() passed = passed + 1 end)
        if way == "button" then ui:tap("Skip") else ui:tapOutside() end
        TestRunner:assertEqual(next(later_stored.features), nil, way .. ": writes nothing")
        TestRunner:assertEqual(passed, 1, way)
        ui:restore()
    end
end)

TestRunner:test("the question about a long-pressed word leaves out what this install cannot have, and says what it needs", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local KEY = { anthropic = "stand-in" }
    local NONE = "No dictionary is in use in KOReader yet: its Search menu adds one (Settings, then Dictionary settings)."
    local CONNECT = "For an AI answer, connect an AI provider first."
    local STAYS, ASKS, WITH = "KOReader's dictionary sends nothing to an AI.", "Each word is one request", ", with its sentence."
    for _i, case in ipairs({
        { features = {}, n = 0, rows = "● KOReader's dictionary window | Back", says = { NONE, CONNECT }, not_says = { STAYS, ASKS } },
        { features = {}, n = nil, rows = "● KOReader's dictionary window | Back", says = { NONE, CONNECT }, not_says = { STAYS, ASKS } },
        { features = {}, n = 1, rows = "● KOReader's dictionary window | ○ The dictionary in a small popup | Back",
            says = { STAYS, CONNECT }, not_says = { NONE, ASKS } },
        { features = { api_keys = KEY }, n = 0, rows = "● KOReader's dictionary window | ○ An AI answer | Back",
            says = { NONE, ASKS, WITH }, not_says = { CONNECT, STAYS } },
        -- the sentence is named only where it goes along
        { features = { api_keys = KEY, dictionary_context_mode = "none" }, n = 1, says = { ASKS .. "." }, not_says = { WITH, "as it is used there" } },
        { features = { api_keys = KEY, nearby_text_sharing = "never" }, n = 1, says = { ASKS .. "." }, not_says = { WITH, "as it is used there" } },
        -- the reader's own pick for that action
        { features = { api_keys = KEY, dictionary_bypass_action = "dictionary" }, n = 1, says = { "An AI answer (Dictionary) explains" }, not_says = {} },
    }) do
        local ui = Recorder.install()
        SetupWizard.stepDictionary(dictionaryPlugin(case.features, case.n), { force = true, single = true }, function() end)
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
    TestRunner:assertEqual(select(2, src:gsub('key = "dictionary"', "")), 1, "CHAIN lists the step, and the topic menu is made from it")
    TestRunner:assertTrue(src:find("dictionary = true", 1, true) ~= nil, "PROBED lists it")
    TestRunner:assertTrue(src:find('elseif name == "dictionary" then', 1, true) ~= nil, "probeRaw answers it")
    TestRunner:assertEqual(table.concat(SetupWizard.UPDATE_STEPS["0.27.0"] or {}, ","), "dictionary,panels,backup")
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
    -- (its other question, the automatic backup, is answered here)
    local STEPS, BACKUP = SetupWizard.UPDATE_STEPS, "weekly"
    local function face(plugin, last)
        return SetupWizard.faceFor(true, true, last, "0.27.0-dev", STEPS, function(key) return SetupWizard.applies(plugin, key, true) end)
    end
    TestRunner:assertEqual(face((dictionaryPlugin({ auto_backup = BACKUP }, 1)), "0.26.0"), "update")
    TestRunner:assertEqual(face((dictionaryPlugin({ auto_backup = BACKUP }, 0)), "0.26.0"), "none", "no dictionary: no note about nothing")
    TestRunner:assertEqual(face((dictionaryPlugin({ auto_backup = BACKUP, dictionary_in_popup = true }, 1)), "0.26.0"), "none",
        "the popup on already")
    TestRunner:assertEqual(face((dictionaryPlugin({}, 1)), "0.27.0"), "none", "once")
    TestRunner:assertEqual(face((dictionaryPlugin({ auto_backup = BACKUP }, 0)), "0.25.0"), "update", "an older release's step still asks")
    TestRunner:assertTrue(SetupWizard.applies((dictionaryPlugin({}, 0)), "selection", true), "no other step is held back")
end)

-- The update check on a version that lists no step of its own (B947), and the
-- steps it asks beyond the listed ones (B946). The wizard's own functions run;
-- the probes and the steps are stand-ins that say what was asked.
local function updateCheck(features, configured, version)
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local saved = {}
    for _i, name in ipairs({ "thisVersion", "probe", "stepProvider", "stepPrivacy", "stepLanguage", "stepIcons",
        "stepMarks", "stepSelection", "stepDictionary", "stepPanels", "stepGestures", "stepBackup", "stepFinish" }) do
        saved[name] = SetupWizard[name]
    end
    local asked = {}
    SetupWizard.thisVersion = function() return version end
    SetupWizard.probe = function(_plugin, name) return configured[name] == true end
    for _i, key in ipairs({ "Provider", "Privacy", "Language", "Icons", "Marks", "Selection", "Dictionary", "Panels", "Gestures",
        "Backup", "Finish" }) do
        SetupWizard["step" .. key] = function(_plugin, ctx, next_step)
            asked[#asked + 1] = key:lower() .. (ctx.force and " (forced)" or "") .. " " .. ctx.step.at .. "/" .. ctx.step.of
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
        { provider = true, privacy = true, language = true, gestures = true, backup = true }, "0.26.1")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, "0.25.0", "0.26.1", SetupWizard.UPDATE_STEPS), "update")
    SetupWizard.runUpdate(plugin)
    local note = ui:top()
    TestRunner:assertTrue(note ~= nil and note.title:find("KOAssistant was updated to v0.26.1\n", 1, true) == 1, "the note names this version")
    TestRunner:assertTrue(note.title:find("\u{2022} Selection menu: KOAssistant's menu in KOReader's own windows too", 1, true) ~= nil,
        "and the step of the release that was skipped: " .. note.title)
    TestRunner:assertTrue(note.title:find("\u{2022} Icons: not set", 1, true) ~= nil
        and note.title:find("\u{2022} Button marks: not set", 1, true) ~= nil, "and the steps this install has not set (B946)")
    TestRunner:assertTrue(note.title:find("Language: not set", 1, true) == nil and note.title:find("Privacy: not set", 1, true) == nil
        and note.title:find("Selection menu: not set", 1, true) == nil, "a step that is set, or listed already, gets no such line")
    TestRunner:assertTrue(note.title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Check now | Later")
    ui:tap("Check now")
    TestRunner:assertEqual(stored.features._wizard_version, "0.26.1", "the stamp is this version")
    TestRunner:assertEqual(table.concat(asked, " > "), "selection (forced) 1/3 > marks 2/3 > icons 3/3 > finish 3/3",
        "the listed step forced, the unset ones on their own probe, nothing else")
    TestRunner:assertEqual(SetupWizard.faceFor(true, true, stored.features._wizard_version, "0.26.1", SetupWizard.UPDATE_STEPS), "none",
        "and the note does not come again")
    restore()
    ui:restore()

    -- Later stamps too, and asks nothing; so does a tap beside the note
    for _i, way in ipairs({ "Later", "beside" }) do
        ui = Recorder.install()
        SetupWizard, plugin, stored, asked, restore = updateCheck({ _wizard_version = "0.25.0" }, { provider = true }, "0.26.1")
        SetupWizard.runUpdate(plugin)
        if way == "Later" then ui:tap("Later") else ui:tapOutside() end
        TestRunner:assertEqual(stored.features._wizard_version, "0.26.1", way)
        TestRunner:assertEqual(#asked, 0, way)
        TestRunner:assertEqual(#ui.stack, 0, way)
        restore()
        ui:restore()
    end

    -- a reader two listed releases behind is asked both releases' steps
    ui = Recorder.install()
    SetupWizard, plugin, stored, asked, restore = updateCheck({ _wizard_version = "0.23.0" },
        { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true, gestures = true, backup = true },
        "0.26.1")
    SetupWizard.runUpdate(plugin)
    local both = ui:top().title
    TestRunner:assertTrue(both:find("Privacy: the first action that needs your data asks you first", 1, true) ~= nil
        and both:find("Icons: small icons in KOAssistant's menus", 1, true) ~= nil
        and both:find("Gestures: any KOReader gesture can open the two panels", 1, true) ~= nil
        and both:find("Selection menu: KOAssistant's", 1, true) ~= nil,
        "the note carries both releases' lines: " .. both)
    TestRunner:assertTrue(both:find("not set", 1, true) == nil, "and nothing reads as not set")
    ui:tap("Check now")
    TestRunner:assertEqual(table.concat(asked, " > "),
        "privacy (forced) 1/4 > selection (forced) 2/4 > gestures (forced) 3/4 > icons (forced) 4/4 > finish 4/4", "in the chain's order")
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
    -- (the automatic backup, new in this release too, is answered here; its own test is below)
    local title, asked, stored = run({ _wizard_version = "0.26.0", auto_backup = "off" }, 2)
    TestRunner:assertTrue(title:find("KOAssistant was updated to v0.27.0\n", 1, true) == 1
        and title:find("\u{2022} Long press on a word: the dictionary in a small popup beside the word", 1, true) ~= nil, title)
    TestRunner:assertTrue(title:find("not set", 1, true) == nil, "said once, not again as not set: " .. title)
    TestRunner:assertEqual(asked, "dictionary (forced) 1/1 > finish 1/1")
    TestRunner:assertEqual(stored.features._wizard_version, "0.27.0", "and stamped")
    -- two releases skipped, no dictionary: the older release's question alone
    title, asked = run({ _wizard_version = "0.25.0", auto_backup = "off" }, 0)
    TestRunner:assertTrue(title:find("Selection menu: ", 1, true) ~= nil and title:find("Long press on a word", 1, true) == nil, title)
    TestRunner:assertEqual(asked, "selection (forced) 1/1 > finish 1/1")
    -- the bypass on: a long-press never reaches the dictionary
    title, asked = run({ _wizard_version = "0.25.0", auto_backup = "off", dictionary_bypass_enabled = true }, 2)
    TestRunner:assertTrue(title:find("Long press on a word", 1, true) == nil, title)
    TestRunner:assertEqual(asked, "selection (forced) 1/1 > finish 1/1")
end)

-- ── The tiles of Quick Settings, after the update that brought other ones ───

-- A plugin of a reader who had arranged Quick Settings before v0.27, as the update leaves it
local function arrangedPlugin(features)
    features = features or {}
    features.qs_show_book_tools = false
    local plugin, stored = selectionPlugin(features)
    require("koassistant.ui.panel_store").adoptOldLists(plugin.settings, features)
    return plugin, stored
end

TestRunner:test("the question about Quick Settings' new tiles: theirs or the new ones, once", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local PanelStore = require("koassistant.ui.panel_store")
    local ui = Recorder.install()
    local plugin, stored = arrangedPlugin()
    TestRunner:assertTrue(PanelStore.isArranged(stored.features, "quick_settings"), "the update kept the list")
    local theirs = #PanelStore.tiles(stored.features, "quick_settings")
    local went_on = 0
    local function step(c) SetupWizard.stepPanels(plugin, c, function() went_on = went_on + 1 end) end
    step({})
    local title = ui:top().title
    TestRunner:assertTrue(title:find("Quick Settings\n", 1, true) == 1 and title:find("You had arranged yours, so it is as you left it.", 1, true) ~= nil, title)
    TestRunner:assertTrue(title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertTrue(title:find("Long-press a tile to move or remove it.", 1, true) ~= nil, title)
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "● Keep mine | ○ Use the new tiles | Skip")
    ui:tap("● Keep mine")
    TestRunner:assertEqual(#PanelStore.tiles(stored.features, "quick_settings"), theirs, "nothing of theirs is touched")
    TestRunner:assertEqual(stored.features._panels_decided, true)
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "panels"), "your own tiles")
    step({})
    TestRunner:assertEqual(went_on, 2, "answered: a chain passes it by")
    -- from the list of topics, once more
    step({ force = true, single = true })
    ui:tap("○ Use the new tiles")
    TestRunner:assertEqual(went_on, 3)
    TestRunner:assertFalse(PanelStore.isArranged(stored.features, "quick_settings"))
    TestRunner:assertEqual(#PanelStore.tiles(stored.features, "quick_settings"), #PanelStore.shipped("quick_settings"), "the new set, whole")
    TestRunner:assertEqual(SetupWizard.stateOf(plugin, "panels"), "the new tiles")
    ui:restore()

    -- passed by, by its button and by a tap outside
    for _i, way in ipairs({ "button", "outside" }) do
        ui = Recorder.install()
        local later, later_stored = arrangedPlugin()
        local passed = 0
        SetupWizard.stepPanels(later, {}, function() passed = passed + 1 end)
        if way == "button" then ui:tap("Skip") else ui:tapOutside() end
        TestRunner:assertEqual(later_stored.features._panels_decided, nil, way)
        TestRunner:assertTrue(PanelStore.isArranged(later_stored.features, "quick_settings"), way)
        TestRunner:assertEqual(passed, 1, way)
        ui:restore()
    end
end)

TestRunner:test("that question comes to readers whose own list was kept, after the update and in the list of topics, and to nobody else", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local PanelStore = require("koassistant.ui.panel_store")
    local plugin, stored = arrangedPlugin()
    TestRunner:assertTrue(SetupWizard.applies(plugin, "panels", true))
    TestRunner:assertFalse(SetupWizard.applies(plugin, "panels", false), "no part of a first setup or of Run everything")
    TestRunner:assertFalse(SetupWizard.applies((selectionPlugin({})), "panels", true), "a list nobody touched follows by itself")
    -- (arranged in v0.27 itself: made of the new tiles)
    local since = selectionPlugin({ panels = { { id = "quick_settings", tiles = { "model" }, seen = PanelStore.shipped("quick_settings") } } })
    TestRunner:assertFalse(SetupWizard.applies(since, "panels", true))
    -- the list of topics
    local function topics(p)
        local ui = Recorder.install()
        SetupWizard.showTopicMenu(p)
        local out = table.concat(ui:texts(), " | ")
        ui:restore()
        return out
    end
    TestRunner:assertTrue(topics(plugin):find(" | Quick Settings: your own tiles | ", 1, true) ~= nil, topics(plugin))
    TestRunner:assertTrue(topics((selectionPlugin({}))):find("Quick Settings: ", 1, true) == nil, topics((selectionPlugin({}))))
    PanelStore.reset(stored.features, "quick_settings")
    TestRunner:assertTrue(topics(plugin):find("Quick Settings: ", 1, true) == nil, "the new set taken: nothing left to ask")
    -- the note after the update, and what Check now asks
    local all_set = { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true, gestures = true }
    local function note(arranged)
        local ui = Recorder.install()
        local Wizard, p, kept, asked, restore = updateCheck({ _wizard_version = "0.26.0", auto_backup = "off" }, all_set, "0.27.0")
        p.ui = { dictionary = { getNumberOfDictionaries = function() return 1, 1, 0 end } }
        if arranged then
            kept.features.qs_show_book_tools = false
            PanelStore.adoptOldLists(p.settings, kept.features)
        end
        Wizard.runUpdate(p)
        local title = ui:top().title
        ui:tap("Check now")
        restore()
        ui:restore()
        return title, table.concat(asked, " > ")
    end
    local title, asked = note(true)
    TestRunner:assertTrue(title:find("\u{2022} Quick Settings: a new, shorter set of tiles; yours was kept", 1, true) ~= nil, title)
    TestRunner:assertEqual(asked, "dictionary (forced) 1/2 > panels (forced) 2/2 > finish 2/2")
    title, asked = note(false)
    TestRunner:assertTrue(title:find("Quick Settings", 1, true) == nil, title)
    TestRunner:assertEqual(asked, "dictionary (forced) 1/1 > finish 1/1")
    -- a wizard's question that was answered: known to the registry, and an answer that
    -- comes with a backup spares it
    local Registry, stamps = require("koassistant.storage.storage_registry"), {}
    for _idx, key in ipairs(Registry.SETTINGS_SUBKEYS.internal) do
        if key:match("_decided$") then
            stamps[key] = true
            TestRunner:assertEqual(Registry.kindOf(key), "answer", key)
        end
    end
    TestRunner:assertTrue(stamps._panels_decided, "the registry knows the stamp")
end)

-- ── The automatic backup (B1128) ───────────────────────────────────────────

-- What a pick there begins is cloud_backup.lua's: how often it was asked for
local function withLooks(fn)
    local UIManager = require("ui/uimanager")
    local kept, tick = package.loaded["koassistant.storage.cloud_backup"], rawget(UIManager, "nextTick")
    local looks = {}
    UIManager.nextTick = function(_um, f) f() end
    package.loaded["koassistant.storage.cloud_backup"] = { look = function(plugin) looks[#looks + 1] = plugin end }
    local ok, err = pcall(fn, looks)
    package.loaded["koassistant.storage.cloud_backup"], UIManager.nextTick = kept, tick
    if not ok then error(err, 0) end
end

TestRunner:test("the question about the automatic backup: an answer is a pick of the row in Settings, and nothing is on without one", function()
    withLooks(function(looks)
        local SetupWizard = require("koassistant.ui.setup_wizard")
        local ui = Recorder.install()
        local plugin, stored = selectionPlugin({})
        local on_disk = "nothing"
        plugin.settings.flush = function() on_disk = stored.features.auto_backup end
        local went_on = 0
        local function step(ctx) SetupWizard.stepBackup(plugin, ctx, function() went_on = went_on + 1 end) end
        step({})
        local title = ui:top().title
        TestRunner:assertTrue(title:find("Automatic backup\n", 1, true) == 1, title)
        TestRunner:assertTrue(title:find("on this device, without your API keys", 1, true) ~= nil, "where they are, and what is not in them: " .. title)
        TestRunner:assertTrue(title:find("\u{2014}", 1, true) == nil, "no em dash")
        TestRunner:assertEqual(table.concat(ui:texts(), " | "),
            "○ Weekly (recommended) | ○ Daily | ○ Monthly | ● No automatic backup | Skip", "off is what holds")
        ui:tap("○ Weekly (recommended)")
        TestRunner:assertEqual(stored.features.auto_backup, "weekly")
        TestRunner:assertEqual(on_disk, "weekly", "written at once")
        TestRunner:assertTrue(#looks == 1 and looks[1] == plugin, "the first one is made right away, as after a pick in Settings")
        TestRunner:assertEqual(went_on, 1, "the next question comes")
        TestRunner:assertEqual(SetupWizard.stateOf(plugin, "backup"), "Weekly", "in the words of the row")
        step({})
        TestRunner:assertEqual(went_on, 2, "answered: a chain passes it by")
        -- from the list of topics: what holds is marked, and it can go off
        step({ force = true, single = true })
        TestRunner:assertEqual(table.concat(ui:texts(), " | "),
            "● Weekly (recommended) | ○ Daily | ○ Monthly | ○ No automatic backup | Back")
        ui:tap("○ No automatic backup")
        TestRunner:assertEqual(stored.features.auto_backup, "off")
        TestRunner:assertEqual(#looks, 1, "nothing is made")
        TestRunner:assertEqual(SetupWizard.stateOf(plugin, "backup"), "Off")
        step({})
        TestRunner:assertEqual(went_on, 4, "no is an answer too")
        for _i, how in ipairs({ "Daily", "Monthly" }) do
            step({ force = true })
            ui:tap("○ " .. how)
            TestRunner:assertEqual(stored.features.auto_backup, how:lower())
        end
        ui:restore()
        -- passed by, by its button and by a tap outside: nothing is stored, and it is asked another time
        for _i, way in ipairs({ "button", "outside" }) do
            ui = Recorder.install()
            local later, later_stored = selectionPlugin({})
            local passed = 0
            SetupWizard.stepBackup(later, {}, function() passed = passed + 1 end)
            if way == "button" then ui:tap("Skip") else ui:tapOutside() end
            TestRunner:assertEqual(next(later_stored.features), nil, way)
            TestRunner:assertEqual(passed, 1, way)
            ui:restore()
        end
        TestRunner:assertEqual(#looks, 3)
    end)
end)

TestRunner:test("that question after an update: named and asked once, of nobody who has picked something, and a settings reset asks again", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local Schema = require("koassistant.ui.settings_schema")
    local all_set = { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true, gestures = true }
    local ui = Recorder.install()
    local Wizard, plugin, stored, asked, restore = updateCheck({ _wizard_version = "0.26.1" }, all_set, "0.27.0")
    TestRunner:assertEqual(Wizard.faceFor(true, true, "0.26.1", "0.27.0", Wizard.UPDATE_STEPS,
        function(key) return Wizard.applies(plugin, key, true) end), "update", "a reader without a dictionary too")
    Wizard.runUpdate(plugin)
    local title = ui:top().title
    TestRunner:assertTrue(title:find("\u{2022} Automatic backup: KOAssistant can back up your data once a week", 1, true) ~= nil, title)
    TestRunner:assertTrue(title:find("not set", 1, true) == nil, "said once: " .. title)
    ui:tap("Check now")
    TestRunner:assertEqual(table.concat(asked, " > "), "backup (forced) 1/1 > finish 1/1")
    TestRunner:assertEqual(stored.features.auto_backup, nil, "the update itself turns nothing on")
    restore()
    ui:restore()
    for _i, how in ipairs({ "off", "daily" }) do
        TestRunner:assertFalse(SetupWizard.applies((selectionPlugin({ auto_backup = how })), "backup", true), "picked: " .. how)
        TestRunner:assertTrue(SetupWizard.applies((selectionPlugin({ auto_backup = how })), "backup", false), "Run everything asks it all the same")
    end
    -- a stored value is a pick: a reset must not leave one there
    local fresh = Schema.applyDefaults({ auto_backup = "weekly" }, {})
    TestRunner:assertEqual(fresh.auto_backup, nil)
    local decided, detail = SetupWizard.probeBackupF(fresh)
    TestRunner:assertFalse(decided)
    TestRunner:assertEqual(detail, "Off", "and it is off")
end)

TestRunner:test("the first setup asks seven questions, a long-pressed word only where there is a choice; Run everything asks them all", function()
    local function chain(features, n, opts, configured)
        local ui = Recorder.install()
        local SetupWizard, plugin, _stored, asked, restore = updateCheck(features, configured or {}, "0.27.0")
        local saved_welcome = SetupWizard.stepWelcome
        SetupWizard.stepWelcome = function(_plugin, ctx, next_step)
            asked[#asked + 1] = ctx.step.at .. "/" .. ctx.step.of
            next_step()
        end
        plugin.ui = { dictionary = { getNumberOfDictionaries = function() return n, n, 0 end } }
        SetupWizard.runChain(plugin, opts)
        SetupWizard.stepWelcome = saved_welcome
        restore()
        ui:restore()
        return table.concat(asked, " > ")
    end
    TestRunner:assertEqual(chain({}, 1, { mark_complete = true }),
        "0/7 > provider 1/7 > privacy 2/7 > language 3/7 > dictionary 4/7 > gestures 5/7 > backup 6/7 > icons 7/7 > finish 7/7",
        "a new reader's chain: nothing about button marks or the selection menu, the icons last")
    TestRunner:assertEqual(chain({ api_keys = { anthropic = "stand-in" } }, 0, { mark_complete = true }),
        "0/7 > provider 1/7 > privacy 2/7 > language 3/7 > dictionary 4/7 > gestures 5/7 > backup 6/7 > icons 7/7 > finish 7/7",
        "a provider and no dictionary: an AI answer or not")
    -- (the strip counts on a provider while it is still being asked about: most readers connect one)
    TestRunner:assertEqual(chain({}, 0, { mark_complete = true }),
        "0/7 > provider 1/7 > privacy 2/6 > language 3/6 > gestures 4/6 > backup 5/6 > icons 6/6 > finish 6/6", "neither: nothing to choose")
    -- what is answered already is passed by, and not counted
    TestRunner:assertEqual(chain({}, 1, { mark_complete = true }, { provider = true, language = true }),
        "0/5 > provider 0/5 > privacy 1/5 > language 1/5 > dictionary 2/5 > gestures 3/5 > backup 4/5 > icons 5/5 > finish 5/5",
        "a step whose question is answered passes by itself")
    TestRunner:assertEqual(chain({ dictionary_in_popup = true }, 1, { force = true }),
        "0/9 > provider (forced) 1/9 > privacy (forced) 2/9 > language (forced) 3/9 > dictionary (forced) 4/9 > selection (forced) 5/9"
            .. " > marks (forced) 6/9 > gestures (forced) 7/9 > backup (forced) 8/9 > icons (forced) 9/9 > finish (forced) 9/9",
        "Run everything: every question, answered before or not")
end)

TestRunner:test("a chain stands on a page of its own: it comes first, goes with the last window, and never outlasts a chain that broke", function()
    local ui = Recorder.install()
    local SetupWizard, plugin, _stored, asked, restore = updateCheck({}, {}, "0.27.0")
    local finish = SetupWizard.stepFinish
    local at_finish
    SetupWizard.stepFinish = function(p, ctx, next_step)
        at_finish = ui.stack[1]
        return finish(p, ctx, next_step)
    end
    local welcome = SetupWizard.stepWelcome
    SetupWizard.stepWelcome = function(_p, _ctx, next_step) next_step() end
    SetupWizard.runChain(plugin, { mark_complete = true })
    TestRunner:assertEqual(ui.shown[1]._widget, "the page", "before the first question")
    TestRunner:assertEqual(ui.shown[1].title, "KOAssistant Setup Wizard")
    TestRunner:assertTrue(at_finish == ui.shown[1], "it stands until the end")
    TestRunner:assertEqual(#ui.stack, 0, "no step is left: the page goes")
    -- a step that fails is passed by, the last one too
    local logger = require("koassistant.core.logger")
    local warned, saved_warn = 0, logger.warn
    logger.warn = function() warned = warned + 1 end
    SetupWizard.stepPrivacy = function() error("broken") end
    SetupWizard.stepFinish = function() error("broken") end
    asked[1] = nil
    SetupWizard.runChain(plugin, { mark_complete = true })
    logger.warn = saved_warn
    TestRunner:assertEqual(warned, 2, "both are said in the log")
    TestRunner:assertEqual(#ui.stack, 0, "and nobody is left before an empty page")
    SetupWizard.stepWelcome = welcome
    restore()
    ui:restore()
end)

TestRunner:test("a check cut by the font's restart keeps its steps, its topics and how far it was", function()
    local ui = Recorder.install()
    local UIManager = require("ui/uimanager")
    local saved_tick = rawget(UIManager, "nextTick")
    UIManager.nextTick = function(_um, fn) fn() end
    local SetupWizard, plugin, stored, asked, restore = updateCheck(
        { _wizard_version = "0.26.1", _wizard_resume = { update = true, mark_complete = true, steps = { "privacy", "icons" },
            topics = { "privacy", "icons" }, asked = 1 } },
        { provider = true, privacy = true, language = true, icons = true, marks = true, selection = true, gestures = true }, "0.26.1")
    local kept
    local finish = SetupWizard.stepFinish
    SetupWizard.stepFinish = function(p, ctx, next_step)
        kept = table.concat(ctx.topics, "|")
        return finish(p, ctx, next_step)
    end
    TestRunner:assertTrue(SetupWizard.resumePending(plugin), "the start is taken")
    TestRunner:assertEqual(stored.features._wizard_resume, nil, "the record is used once")
    TestRunner:assertEqual(table.concat(asked, " > "), "icons (forced) 2/2 > finish 2/2",
        "the stamp is this version's already, so the steps come from the record, from the icons step on")
    TestRunner:assertEqual(kept, "privacy|icons", "and the last window names what was set before the restart too, each once")
    restore()
    -- a record of the version before this one had its lines as sentences: nothing of it is shown, nothing breaks
    SetupWizard, plugin, stored, asked, restore = updateCheck(
        { _wizard_resume = { update = false, mark_complete = true, results = { "Privacy: Default (Ask)" } } }, {}, "0.27.0")
    TestRunner:assertTrue(SetupWizard.resumePending(plugin))
    TestRunner:assertEqual(table.concat(asked, " > "), "icons 1/1 > finish 1/1")
    restore()
    UIManager.nextTick = saved_tick
    ui:restore()
    local src = read("koassistant/ui/setup_wizard.lua")
    TestRunner:assertTrue(src:find("steps = ctx.steps, topics = ctx.topics,", 1, true) ~= nil, "the record is written with the chain's steps and topics")
end)

TestRunner:test("the icons question: No icons is a stored answer, a tap beside it too the first time; icons that are on can go off", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local saved_state = SetupWizard.readFontState
    local font = "missing"
    SetupWizard.readFontState = function() return font end
    local went_on = 0
    local function step(features, ctx)
        local ui = Recorder.install()
        local plugin, stored = selectionPlugin(features)
        SetupWizard.stepIcons(plugin, ctx, function() went_on = went_on + 1 end)
        return ui, stored
    end
    local ui, stored = step({}, { update = true })
    TestRunner:assertTrue(ui:top() ~= nil and ui:top().title:find("Icons\nSmall icons like these can mark KOAssistant's menus, buttons and panels. They need an emoji font (860 KB), and KOReader has to restart for it.", 1, true) == 1,
        "the question is shown, with what it costs")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "○ Show icons | ● No icons")
    ui:tap("● No icons")
    for _i, key in ipairs({ "enable_emoji_icons", "enable_emoji_panel_icons", "enable_data_access_indicators" }) do
        TestRunner:assertEqual(stored.features[key], false, key .. ": an explicit off: the probe reads it as decided")
    end
    TestRunner:assertEqual(went_on, 1, "the check goes on, once")
    ui:restore()
    -- a tap beside the window: an answer while nothing was decided, none over a stored choice
    ui, stored = step({}, {})
    ui:tapOutside()
    TestRunner:assertEqual(stored.features.enable_emoji_icons, false)
    ui:restore()
    font = "installed"
    ui, stored = step({ enable_emoji_icons = true, enable_emoji_panel_icons = false }, { force = true })
    TestRunner:assertEqual(ui:top().title:match("Small icons.*"), "Small icons like these can mark KOAssistant's menus, buttons and panels.",
        "with the font there, nothing about a font")
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "● Show icons | ○ No icons | Empty boxes? Install the font again")
    ui:tapOutside()
    TestRunner:assertEqual(stored.features.enable_emoji_icons, true, "what they had stays")
    TestRunner:assertEqual(stored.features.enable_emoji_panel_icons, false)
    ui:restore()
    ui, stored = step({ enable_emoji_icons = true }, { force = true, single = true })
    TestRunner:assertTrue(ui:has("Back"), "from the topic menu there is a way back to it")
    ui:tap("○ No icons")
    TestRunner:assertEqual(stored.features.enable_emoji_icons, false, "off again")
    ui:restore()
    -- a reader who has the icons on is not asked in an update check, and nothing is written over their switch
    went_on = 0
    ui, stored = step({ enable_emoji_panel_icons = true }, { update = true })
    TestRunner:assertEqual(ui:top(), nil, "icons on and the font there: no question")
    TestRunner:assertEqual(stored.features.enable_emoji_icons, nil)
    TestRunner:assertEqual(went_on, 1)
    ui:restore()
    -- nor does such a check count them, or name them in its note
    local function applies(features) return SetupWizard.applies((selectionPlugin(features)), "icons", true) end
    TestRunner:assertFalse(applies({ enable_emoji_icons = true }), "on, and the font there")
    TestRunner:assertTrue(applies({}), "off")
    TestRunner:assertTrue(applies({ enable_emoji_icons = true, _wizard_font_pending_confirm = true }), "the look after an install is owed")
    font = "missing"
    TestRunner:assertTrue(applies({ enable_emoji_icons = true }), "on without a font")
    -- the look after the restart: a no writes no switch, a yes all three
    font = "installed"
    ui, stored = step({ _wizard_font_pending_confirm = true }, { force = true, single = true })
    TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Yes, turn the icons on | No")
    TestRunner:assertEqual(ui:top().modal, true, "the answer to what brought it goes beneath it")
    ui:tap("No")
    TestRunner:assertEqual(next(stored.features), nil, "the look is done, the icons stay as they were")
    ui:restore()
    ui, stored = step({ _wizard_font_pending_confirm = true }, { force = true, single = true })
    ui:tap("Yes, turn the icons on")
    TestRunner:assertTrue(stored.features.enable_emoji_icons and stored.features.enable_emoji_panel_icons
        and stored.features.enable_data_access_indicators)
    TestRunner:assertEqual(stored.features._wizard_font_pending_confirm, nil)
    ui:restore()
    SetupWizard.readFontState = saved_state
end)

-- Quick: Fresh start and the wizard it offers (B519). The reset writes every
-- setting's shipped value, so a step that only looks whether its setting is
-- there took itself for answered: "Run the wizard" showed the welcome and then
-- the last window. The reset's own function runs here (cut from main.lua), and
-- the wizard's real steps with their real probes.
local function freshStart(features)
    local src = read("main.lua")
    local function cut(name)
        local s = assert(src:find("\nfunction AskGPT:" .. name .. "(", 1, true), name)
        return src:sub(s, (assert(src:find("\nend\n", s, true))) + 4)
    end
    local plugin, stored = selectionPlugin(features)
    plugin.settings.delSetting = function(_self, key) stored[key] = nil end
    assert(load("local AskGPT, UIManager, ButtonDialog, SettingsSchema, StorageRegistry, T, _ = ...\n"
        .. cut("quickResetFreshStart"), "=main.lua"))(plugin, require("ui/uimanager"),
        require("ui/widget/buttondialog"), require("koassistant.ui.settings_schema"), require("koassistant.storage.storage_registry"),
        require("ffi/util").template, function(x) return x end)
    for _i, name in ipairs({ "resetCustomActions", "resetActionEdits", "resetActionMenus" }) do plugin[name] = function() end end
    -- KOReader's own gestures stay through a Fresh start, and it has a dictionary
    plugin.ui = {
        dictionary = { getNumberOfDictionaries = function() return 1, 1, 0 end },
        gestures = { settings = { data = { gesture_fm = {},
            gesture_reader = { tap_right_bottom_corner = { koassistant_quick_actions = true } } } } },
    }

    local lfs = require("libs/libkoreader-lfs")
    local UIManager, Device, Font = require("ui/uimanager"), require("device"), require("ui/font")
    local run = { plugin = plugin, stored = stored, backups = {}, koreader = {} }
    local put_back = { fallbacks = Font.fallbacks, attributes = lfs.attributes, nextTick = rawget(UIManager, "nextTick"), broadcast = rawget(UIManager, "broadcastEvent"),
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
    package.loaded["koassistant.storage.backup_manager"] = { new = function() return { listBackups = function() return run.backups end } end }
    Device.isDesktop, Device.canRestart = function() return true end, function() return true end
    Font.fallbacks = {}
    local koreader = run.koreader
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
            run.last = w
            seen[#seen + 1] = tostring(w.title or w.text):match("^[^\n]*")
            if seen[#seen] == "Setup complete" then break end
            answer(names)
            if restarts > 0 then break end
        end
        return table.concat(seen, " > ")
    end
    run.ui, run.answer, run.walk = ui, answer, walk
    run.restarts = function() return restarts end
    -- KOReader's next start: it reads its list of fonts then
    run.restarted = function()
        restarts, ui.stack = 0, {}
        Font.fallbacks = {}
        for _i, path in ipairs(koreader.font_ui_fallbacks or {}) do Font.fallbacks[_i] = path end
    end
    run.restore = function()
        ui:restore()
        lfs.attributes = put_back.attributes
        UIManager.nextTick, UIManager.broadcastEvent = put_back.nextTick, put_back.broadcast
        package.loaded["ui/event"], package.loaded["koassistant.storage.backup_manager"] = put_back.event, put_back.backups
        Device.isDesktop, Device.canRestart = put_back.desktop, put_back.restart
        Font.fallbacks = put_back.fallbacks
        _G.G_reader_settings = put_back.reader
    end
    return run
end

-- what a reader who keeps everything answers
local KEEP = { "Start", "Keep as it is", "Keep as they are", "● No icons", "Skip" }
-- the windows of a wizard that asks everything, from the first to the icons
local ASKED = "Welcome to KOAssistant > AI provider > Privacy > Language > Long press on a word > Selection menu"
    .. " > Button marks > Open it with a gesture > Automatic backup > Icons"

TestRunner:test("after a Fresh start, Run the wizard asks every question, and what was kept stays (B519)", function()
    local run = freshStart({ api_keys = { openai = "stand-in" }, interaction_languages = { "English", "French" },
        user_languages = "English, French", _selection_menu_decided = true, enhance_text_selection = true })
    run.plugin:quickResetFreshStart()
    local offer = run.ui:top()
    TestRunner:assertTrue(offer.text:find("Fresh start complete", 1, true) == 1, offer.text)
    TestRunner:assertTrue(offer.text:find("every question again", 1, true) ~= nil, "the offer says what comes")
    run.answer({ "Run the wizard" })
    TestRunner:assertEqual(run.walk(KEEP), ASKED .. " > Setup complete")
    local f = run.stored.features
    TestRunner:assertEqual(table.concat(f.interaction_languages, ","), "English,French", "both languages")
    TestRunner:assertEqual(f.api_keys.openai, "stand-in", "the key")
    TestRunner:assertEqual(run.stored.setup_wizard_completed, true, "and the wizard is done")
    TestRunner:assertTrue(run.ui:top().title:find("• Language: English, Fran\u{E7}ais\n", 1, true) ~= nil, run.ui:top().title)
    run.ui:tap("Done")
    TestRunner:assertEqual(#run.ui.stack, 0, "nothing is left on the screen")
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
    local install = { "○ Show icons", "Restart now" }
    for _i, name in ipairs(KEEP) do install[#install + 1] = name end
    TestRunner:assertEqual(run.walk(install), ASKED .. " > Icons", "one window about the font, and it is the last question")
    TestRunner:assertTrue(run.last.title:find("Icons\nThe emoji font is installed. KOReader has to restart to use it; the setup then goes on from here.", 1, true) == 1,
        run.last.title)
    -- the next start
    run.restarted()
    TestRunner:assertTrue(require("koassistant.ui.setup_wizard").resumePending(run.plugin), "the start is taken")
    TestRunner:assertTrue(run.ui:top().title:find("Icons\n📄", 1, true) == 1
        and run.ui:top().title:find("Do you see small pictures here, and no empty boxes?", 1, true) ~= nil, run.ui:top().title)
    TestRunner:assertEqual(run.walk({ "Yes, turn the icons on" }), "Icons > Setup complete", "the look at the icons ends it")
    local summary = run.ui:top().title
    TestRunner:assertTrue(summary:find("• Language: English\n", 1, true) ~= nil and summary:find("• Icons: on\n", 1, true) ~= nil,
        "the last window names what was set before the restart too: " .. summary)
    TestRunner:assertTrue(summary:find("after a restart", 1, true) == nil and summary:find("Restart KOReader to finish", 1, true) == nil,
        "and asks for no restart that has been")
    TestRunner:assertEqual(run.stored.features.enable_emoji_icons, true)
    TestRunner:assertEqual(run.stored.setup_wizard_completed, true)
    run.restore()
end)

TestRunner:test("the emoji font where KOReader cannot restart itself (Android, a Mac), and from its topic alone", function()
    local Device = require("device")
    local install = { "○ Show icons" }
    for _i, name in ipairs(KEEP) do install[#install + 1] = name end
    -- the setup: its last window follows Show icons, and asks for the restart
    local run = freshStart({ api_keys = { openai = "stand-in" }, interaction_languages = { "English" } })
    Device.canRestart = function() return false end
    run.plugin:quickResetFreshStart()
    run.answer({ "Run the wizard" })
    TestRunner:assertEqual(run.walk(install), ASKED .. " > Setup complete", "no window between Show icons and the last one")
    TestRunner:assertTrue(run.ui:top().title:find("• Icons: on after a restart\n", 1, true) ~= nil
        and run.ui:top().title:find("\nRestart KOReader to finish.\n", 1, true) ~= nil, run.ui:top().title)
    run.restore()
    -- where it can, Restart later goes on now and the last window asks for it too
    run = freshStart({ api_keys = { openai = "stand-in" }, interaction_languages = { "English" } })
    run.plugin:quickResetFreshStart()
    run.answer({ "Run the wizard" })
    table.insert(install, "Restart later")
    TestRunner:assertEqual(run.walk(install), ASKED .. " > Icons > Setup complete")
    TestRunner:assertTrue(run.ui:top().title:find("\nRestart KOReader to finish.\n", 1, true) ~= nil, run.ui:top().title)
    TestRunner:assertEqual(run.stored.features._wizard_resume, nil, "nothing is left to resume")
    TestRunner:assertEqual(run.stored.features._wizard_font_pending_confirm, true, "the look at the icons waits for the next start")
    run.restore()
    -- the topic alone: one window, and the topic menu comes back. A restart from it brings the look alone, no chain
    for _i, case in ipairs({ { can = false, rows = "OK", tap = "OK", words = "Restart KOReader to use it." },
        { can = true, rows = "Restart now | Restart later", tap = "Restart later", words = "KOReader has to restart to use it." },
        { can = true, rows = "Restart now | Restart later", tap = "Restart now", restarts = true } }) do
        run = freshStart({})
        Device.canRestart = function() return case.can end
        local went_on = 0
        require("koassistant.ui.setup_wizard").stepIcons(run.plugin, { force = true, single = true },
            function() went_on = went_on + 1 end)
        run.answer({ "○ Show icons" })
        local title = run.ui:top().title
        TestRunner:assertTrue(title:find("Icons\nThe emoji font is installed. " .. (case.words or ""), 1, true) == 1, title)
        TestRunner:assertTrue(title:find("the setup then goes on", 1, true) == nil, "there is no setup to go on")
        TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), case.rows)
        run.ui:tap(case.tap)
        TestRunner:assertEqual(run.restarts(), case.restarts and 1 or 0)
        TestRunner:assertEqual(went_on, case.restarts and 0 or 1, "the topic menu comes back")
        TestRunner:assertEqual(run.stored.features._wizard_resume, nil, "no chain to resume")
        run.restarted()
        TestRunner:assertTrue(require("koassistant.ui.setup_wizard").resumePending(run.plugin), "the next start brings the look")
        TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Yes, turn the icons on | No")
        run.ui:tap("Yes, turn the icons on")
        TestRunner:assertEqual(#run.ui.stack, 0, "and no last window after it")
        run.restore()
    end
end)

-- The setup comes up over the first thing of ours that is opened, often a panel: that
-- one was drawn before anything was set (B1111). (What refresh does: test_panels.)
TestRunner:test("a panel that stands under the setup is drawn again: when the setup is over, and after each answer from the list of topics", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local kept_panels, run, drawn = package.loaded["koassistant.ui.panels"], nil, {}
    package.loaded["koassistant.ui.panels"] = { refresh = function()
        drawn[#drawn + 1] = #run.ui.stack .. " over it, icons " .. tostring(run.stored.features.enable_emoji_panel_icons)
    end }
    local ok, err = pcall(function()
        -- the look at the icons alone, with the first thing opened after the font's restart
        run = freshStart({})
        SetupWizard.stepIcons(run.plugin, { force = true, single = true }, function() end)
        run.answer({ "○ Show icons" })
        run.ui:tap("Restart later")
        run.restarted()
        TestRunner:assertTrue(SetupWizard.resumePending(run.plugin))
        TestRunner:assertEqual(#drawn, 0, "not while it asks")
        run.ui:tap("Yes, turn the icons on")
        TestRunner:assertEqual(table.concat(drawn, "; "), "0 over it, icons true")
        run.restore()
        -- the end of a setup, by each way out of its last window
        for _i, way in ipairs({ "Done", "beside", "Open Quick Settings", "More choices…" }) do
            run, drawn = freshStart({}), {}
            local opened_after
            run.plugin.onKOAssistantAISettings = function() opened_after = #drawn end
            SetupWizard.stepFinish(run.plugin, { topics = {}, page = aPage() })
            TestRunner:assertEqual(#drawn, 0)
            if way == "beside" then run.ui:tapOutside() else run.ui:tap(way) end
            TestRunner:assertEqual(#drawn, 1, way)
            -- (KOReader closes a window after it has run what a tap beside it does)
            TestRunner:assertTrue(drawn[1]:find(way == "beside" and "^1 over it" or "^0 over it") ~= nil, way .. ": " .. drawn[1])
            if way == "Open Quick Settings" then TestRunner:assertEqual(opened_after, 1, "before the other panel comes") end
            run.restore()
        end
        -- a topic answered from the list, which comes back over the panel
        run, drawn = freshStart({}), {}
        SetupWizard.showTopicMenu(run.plugin)
        for _i, text in ipairs(run.ui:texts()) do
            if text:find("^Icons: ") then run.ui:tap(text) break end
        end
        run.answer({ "● No icons" })
        TestRunner:assertEqual(table.concat(drawn, "; "), "0 over it, icons false")
        TestRunner:assertTrue(run.ui:has("Run everything"), "the topics are back")
        run.restore()
    end)
    package.loaded["koassistant.ui.panels"] = kept_panels
    if not ok then error(err, 0) end
end)

TestRunner:test("the Emoji Font row in Settings: the offer, the restart, the look; never a setup that was not started", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    -- no font: the offer, with the words for icons that are off
    local run = freshStart({})
    SetupWizard.showFontRow(run.plugin)
    TestRunner:assertTrue(run.ui:top().title:find("Emoji font\nKOAssistant's icons need an emoji font, and KOReader has none.", 1, true) == 1, run.ui:top().title)
    TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Install the font | Not now")
    run.ui:tap("Install the font")
    TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Restart now | Restart later")
    TestRunner:assertTrue(run.ui:top().title:find("Emoji font\nThe emoji font is installed.", 1, true) == 1, run.ui:top().title)
    run.ui:tap("Restart later")
    TestRunner:assertEqual(#run.ui.stack, 0)
    -- installed, not loaded yet: the restart alone
    SetupWizard.showFontRow(run.plugin)
    TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Restart now | Restart later")
    run.ui:tap("Restart later")
    -- loaded: the look; with the icons on already, a no copies the font again
    run.restarted()
    run.stored.features._wizard_font_pending_confirm = nil
    SetupWizard.showFontRow(run.plugin)
    TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Yes, turn the icons on | No")
    run.ui:tap("Yes, turn the icons on")
    TestRunner:assertEqual(run.stored.features.enable_emoji_icons, true)
    SetupWizard.showFontRow(run.plugin)
    TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Yes | No, install the font again")
    run.ui:tap("Yes")
    TestRunner:assertEqual(#run.ui.stack, 0, "no last window of a setup")
    TestRunner:assertEqual(run.stored.features._wizard_resume, nil)
    run.restore()

    -- icons on without a font: offered once, with the row for later
    run = freshStart({ enable_emoji_icons = true })
    TestRunner:assertFalse(SetupWizard.maybeOfferFont(run.plugin), "not before the setup is done")
    run.stored.setup_wizard_completed = true
    TestRunner:assertTrue(SetupWizard.maybeOfferFont(run.plugin))
    TestRunner:assertEqual(run.ui:top().modal, true, "it too comes by itself")
    TestRunner:assertTrue(run.ui:top().title:find("KOAssistant's icons are on, but KOReader has no font for them: they show as empty boxes.", 1, true) ~= nil
        and run.ui:top().title:find("\nLater: Settings → Menus & Buttons → Emoji & Icons → Emoji Font.", 1, true) ~= nil, run.ui:top().title)
    run.ui:tap("Not now")
    TestRunner:assertFalse(SetupWizard.maybeOfferFont(run.plugin), "once")
    run.restore()
end)

TestRunner:test("the language step with languages set names them and offers to keep them; a pick takes their place", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local run = freshStart({ interaction_languages = { "English", "French" }, user_languages = "English, French" })
    local went_on = 0
    local function step(ctx)
        run.ui.stack = {}
        SetupWizard.stepLanguage(run.plugin, ctx or { force = true }, function() went_on = went_on + 1 end)
        return run.ui:top()
    end
    local box = step()
    TestRunner:assertTrue(box.title:find("Language\nYour Languages: English, Fran\u{E7}ais. Keep this, or pick one to use instead.", 1, true) == 1, box.title)
    TestRunner:assertTrue(box.title:find("\u{2014}", 1, true) == nil, "no em dash")
    TestRunner:assertEqual(run.ui:texts()[1], "Keep as it is", "first of all")
    run.ui:tap("Keep as it is")
    TestRunner:assertEqual(went_on, 1)
    TestRunner:assertEqual(table.concat(run.stored.features.interaction_languages, ","), "English,French", "nothing is changed")
    TestRunner:assertEqual(run.ui:top(), nil, "and the step is closed")
    step({})
    TestRunner:assertEqual(went_on, 2, "a chain that respects what is set does not ask")
    step()
    run.ui:tap("Deutsch")
    TestRunner:assertEqual(went_on, 3)
    TestRunner:assertEqual(table.concat(run.stored.features.interaction_languages, ","), "German")
    TestRunner:assertEqual(run.stored.features.user_languages, "German")
    -- an install from before the list keeps them as one text
    run.stored.features = { user_languages = "English, Arabic" }
    TestRunner:assertTrue(step().title:find("Your Languages: English, Arabic.", 1, true) ~= nil and run.ui:has("Keep as it is"))
    -- none set: KOReader's own language first, the others behind it (English where it tells none)
    for _i, case in ipairs({ { none = {}, first = "English" }, { none = { interaction_languages = {}, user_languages = "" }, locale = "de", first = "Deutsch", id = "German" } }) do
        run.stored.features = case.none
        run.koreader.language = case.locale
        TestRunner:assertTrue(step({}).title:find("Language\nWhich language should the AI answer in?", 1, true) == 1, run.ui:top().title)
        TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), case.first .. " | Another language… | Skip")
        run.ui:tap("Another language…")
        TestRunner:assertFalse(run.ui:has("Keep as it is"), "nothing to keep")
        TestRunner:assertTrue(run.ui:has("Fran\u{E7}ais") and run.ui:has("Back"))
        run.ui:tap("Back")
        TestRunner:assertEqual(run.ui:texts()[1], case.first, "the question again")
        local before = went_on
        run.ui:tap(case.first)
        TestRunner:assertEqual(went_on, before + 1, "one tap")
        TestRunner:assertEqual(table.concat(run.stored.features.interaction_languages, ","), case.id or "English")
    end
    run.restore()
end)

TestRunner:test("the first window: a start, or the backup that is on the device, named by its day", function()
    local SetupWizard = require("koassistant.ui.setup_wizard")
    local run = freshStart({})
    local went_on, restores = 0, 0
    run.plugin.showRestoreBackupDialog = function() restores = restores + 1 end
    local function step(ctx)
        run.ui.stack = {}
        SetupWizard.stepWelcome(run.plugin, ctx, function() went_on = went_on + 1 end)
        return run.ui:top()
    end
    local box = step({})
    TestRunner:assertTrue(box.title:find("Welcome to KOAssistant\nA few short questions set it up.", 1, true) == 1, box.title)
    TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Start")
    run.ui:tap("Start")
    TestRunner:assertEqual(went_on, 1)
    -- a restore point the plugin made by itself is no backup of the reader's
    run.backups = { { is_restore_point = true, time = 1 }, { time = os.time({ year = 2026, month = 12, day = 1, hour = 10 }) } }
    box = step({ page = nil })
    TestRunner:assertTrue(box.title:find("\nThere is a backup from 2026-12-01 on this device.", 1, true) ~= nil, box.title)
    TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Restore the backup… | Set up fresh")
    run.ui:tap("Set up fresh")
    TestRunner:assertEqual(went_on, 2)
    -- the restore has its own windows: the setup ends there, its page too
    local page = aPage()
    box = step({ page = page })
    table.insert(run.ui.stack, 1, page)
    run.ui:tap("Restore the backup…")
    TestRunner:assertEqual(restores, 1)
    TestRunner:assertEqual(went_on, 2, "nothing is asked behind it")
    TestRunner:assertEqual(#run.ui.stack, 0)
    -- with a provider connected nobody is starting over; a topic and an update check have no first window
    run.stored.features = { api_keys = { anthropic = "stand-in" } }
    step({})
    TestRunner:assertEqual(table.concat(run.ui:texts(), " | "), "Start")
    step({ single = true })
    step({ update = true })
    TestRunner:assertEqual(went_on, 4)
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

QuestionWindow.page = real_page

return TestRunner:summary()
