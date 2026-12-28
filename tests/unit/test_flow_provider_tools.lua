-- Flow test (docs/test_automation_plan.md, layer 1): Fetch models and Test
-- provider send their requests off the UI loop, behind a waiting message
-- (B709, #126). Both used to send them while the loop stood still: nothing
-- could move on screen, a device that sleeps a few seconds after the last
-- screen update stopped mid-request until a touch, and nothing could be
-- stopped.
--
-- main.lua's own functions (and provider_pages.lua's for what the menu shows),
-- cut from the source and run on a stand-in plugin with the dialogs recorded (tests/lib/ui_recorder.lua) and the fetch
-- replaced: every request is held until the test answers it, which is what
-- lets it see the message that is up meanwhile and tap it.
--
-- Run: lua tests/unit/test_flow_provider_tools.lua  (or lua tests/run_tests.lua --unit)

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
local json = require("json")

print("")
print(string.rep("=", 50))
print("  Flow Tests: Fetch models and Test provider")
print(string.rep("=", 50))

local BaseHandler = require("koassistant.api.base")
local RateLimits = require("koassistant.request.rate_limits")
local ModelOverrides = require("koassistant.request.model_overrides")
local saved_user, saved_derived = ModelOverrides._user, ModelOverrides._derived
ModelOverrides._setUserForTests(false)     -- no custom_models.lua from disk
ModelOverrides._setDerivedForTests(false)  -- no learned capabilities from disk

-- ------------------------------------------------------------------ the fetch
-- Every request is held: { url, opts, done, cancelled }. answer(i, ...) hands
-- request i its answer, as the fetch does on the UI loop: an answer with a reader
-- of its own (opts.read_body) is read in the child, and what the reader made of it
-- comes over the pipe (as JSON) in the body's place. unread(i, ...) = the child
-- could not read it: the body comes as it is.
local sent = {}
local saved_async, saved_sync, saved_key = BaseHandler.fetchAsync, BaseHandler.fetchInSubprocess, BaseHandler.getApiKey
BaseHandler.fetchAsync = function(url, opts, on_done)
    local req = { url = url, opts = opts or {}, done = on_done }
    sent[#sent + 1] = req
    return function() req.cancelled = true end
end
BaseHandler.fetchInSubprocess = function() error("a request was sent while the loop waits") end
BaseHandler.getApiKey = function() return "unit-test-key" end  -- never the keys file
local function unread(i, code, body, kept)
    local req = assert(sent[i], "no request " .. tostring(i))
    assert(not req.cancelled, "request " .. i .. " was stopped: the fetch never answers it")
    req.done(code, body, kept)
end
local function answer(i, code, body, kept)
    local req = assert(sent[i], "no request " .. tostring(i))
    local read = req.opts.read_body and code == 200 and req.opts.read_body(body)
    if type(read) ~= "table" then return unread(i, code, body, kept) end
    assert(not req.cancelled, "request " .. i .. " was stopped: the fetch never answers it")
    req.done(code, "", kept, (json.decode(json.encode(read))))
end
-- What a request of Test provider asks
local function askedBy(req)
    local body = json.decode(req.opts.body)
    local last = body.messages[#body.messages]
    if body.stream then return "stream" end
    if last.role == "tool" then return "found" end
    if body.tool_choice == "required" then return "made" end
    if body.tools then return "free" end
    if body.max_tokens > 1000000 then return "long" end
    if type(last.content) == "table" then return "picture" end
    if body.reasoning_effort == "no-such-level" then return "levels" end
    if body.reasoning_effort == "none" then return "off" end
    if body.reasoning_effort then return "level" end
    return last.content:find("300 pages", 1, true) and "easy" or last.content:find("1/2026", 1, true) and "hard" or "ok"
end

-- ------------------------------------------------------------------ the plugin
local ui = Recorder.install()
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")

local function source(rel)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local main_src, pages_src = source("main.lua"), source("koassistant/ui/provider_pages.lua")
-- A method of the plugin, from its first line to the "end" at the margin
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end
-- The same of the menus and their windows, which take the plugin first
local function cutPage(name)
    local s = assert(pages_src:find("\nfunction ProviderPages." .. name .. "(self", 1, true), "provider_pages.lua has no " .. name)
    local e = assert(pages_src:find("\nend\n", s, true))
    return pages_src:sub(s + 1, e + 4)
end
local chunk = table.concat({
    "local UIManager, InfoMessage, Notification, T, _, logger, configuration, NetworkMgr, Screen, SettingsSchema = ...",
    "local AskGPT = {}",
    "local ProviderPages = AskGPT",
    cut("modelListRequest"), cut("readModelList"), cut("parseModelList"), cut("fetchProviderModels"),
    cut("fetchModelListAsync"), cut("startFetchModels"), cut("pickableModels"), cut("testProvider"),
    cut("providerSupportsTest"),
    cut("keepStatedFacts"), cut("readStatedFacts"), cut("refreshStatedFacts"),
    cut("showFetchedModelsPicker"), cutPage("showRefusedSettings"), cut("showProviderTestReport"),
    cut("reasoningModels"), cut("reasoningCapableProviders"),
    "return AskGPT",
}, "\n")
local wifi_on = true
local configuration = {}  -- configuration.lua, as main.lua holds it
local AskGPT = assert(load(chunk, "=main.lua (cut)"))(UIManager, InfoMessage, Notification, T, _, logger, configuration,
    { isWifiOn = function() return wifi_on end },
    { getWidth = function() return 1072 end, getHeight = function() return 1448 end },
    require("koassistant.ui.settings_schema"))

local STUB = { id = "custom_stub", name = "Stub", base_url = "http://127.0.0.1:1/v1/chat/completions",
    default_model = "stub-model", api_key_required = false }
local reports, pickers
-- `at` = { id, base_url, model, custom_models }: the plugin as a built-in provider at
-- that address (the stub server of the reader's own by default)
local function plugin(at)
    reports, pickers = {}, {}
    return setmetatable({
        settings = { readSetting = function() return { provider = "anthropic" } end },
        getProviderDescriptor = function()
            if at then
                return { id = at.id, name = at.id, base_url = at.base_url, default_model = at.model, is_custom = false }
            end
            return { id = STUB.id, name = STUB.name, base_url = STUB.base_url,
                default_model = STUB.default_model, is_custom = true }
        end,
        providerSupportsTest = function() return true end,
        getCustomProviders = function() return { STUB } end,
        getCustomProvider = function() return not at and STUB or nil end,
        getCustomModels = function() return at and at.custom_models or {} end,
        showProviderTestReport = function(_self, provider, model, results, closing)
            reports[#reports + 1] = { provider = provider, model = model, results = results, closing = closing }
        end,
        showFetchedModelsPicker = function(_self, provider_id, ids, _filter, _on_change, facts)
            pickers[#pickers + 1] = { provider = provider_id, ids = ids, facts = facts }
        end,
    }, { __index = AskGPT })
end
local function reset()
    for i = #sent, 1, -1 do sent[i] = nil end
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
end
-- The reader's tap on a waiting message: KOReader closes it and runs its
-- dismiss_callback (as on any close of an InfoMessage)
local function tapMessage(w)
    UIManager:close(w)
    if w.dismiss_callback then w.dismiss_callback() end
end
local function topText()
    local w = ui:top()
    return w and tostring(w.text) or "nothing"
end

-- ------------------------------------------------------------------ Fetch models
TestRunner:test("Fetch models: the list is asked for off the loop, behind a message, then the picker", function()
    reset()
    local p = plugin()
    p:startFetchModels("custom_stub")
    TestRunner:assertEqual(#sent, 1, "one request, handed to the fetch that does not hold the loop")
    TestRunner:assertEqual(sent[1].url, "http://127.0.0.1:1/v1/models", "the provider's list endpoint")
    TestRunner:assertEqual(sent[1].opts.headers and sent[1].opts.headers["Authorization"], "Bearer unit-test-key")
    TestRunner:assertTrue(topText():find("^Fetching model list") ~= nil, "a waiting message is up meanwhile: " .. topText())
    TestRunner:assertEqual(#pickers, 0, "nothing else yet")
    answer(1, 200, '{"data":[{"id":"zeta"},{"id":"alpha"},{"id":"alpha"}]}')
    TestRunner:assertEqual(#ui.stack, 0, "the message is closed")
    TestRunner:assertFalse(sent[1].cancelled, "and that close is not a tap: the fetch is not stopped")
    TestRunner:assertEqual(#pickers, 1, "the picker opens")
    TestRunner:assertEqual(table.concat(pickers[1].ids, ","), "alpha,zeta", "with the ids sorted, each once")
end)

TestRunner:test("Fetch models: a tap on the message stops the fetch", function()
    reset()
    local p = plugin()
    p:startFetchModels("custom_stub")
    tapMessage(ui:top())
    TestRunner:assertTrue(sent[1].cancelled, "the request is stopped")
    TestRunner:assertEqual(#ui.stack, 0, "nothing is left on screen")
    TestRunner:assertEqual(#pickers, 0)
end)

TestRunner:test("Fetch models: a list that cannot be fetched says why", function()
    reset()
    local p = plugin()
    p:startFetchModels("custom_stub")
    answer(1, 401, '{"error":"no"}')
    TestRunner:assertTrue(topText():find("Could not fetch models: HTTP 401", 1, true) ~= nil, topText())
    TestRunner:assertTrue(topText():find("did not accept your API key", 1, true) ~= nil, "a key was sent: " .. topText())
    TestRunner:assertTrue(topText():find("region", 1, true) == nil, "a server of the reader's own has no region")
    reset()
    local real_key = BaseHandler.getApiKey
    BaseHandler.getApiKey = function() return nil end
    p:startFetchModels("custom_stub")
    BaseHandler.getApiKey = real_key
    answer(1, 401, '{"error":"no"}')
    TestRunner:assertTrue(topText():find("needs an API key", 1, true) ~= nil, "no key was sent: " .. topText())
    reset()
    p:startFetchModels("custom_stub")
    answer(1, nil, "connection refused")
    TestRunner:assertTrue(topText():find("Network error: connection refused", 1, true) ~= nil, topText())
    reset()
    p.getProviderDescriptor = function() return { id = "x", base_url = "" } end
    p:startFetchModels("x")
    TestRunner:assertEqual(#sent, 0, "a provider with no address sends nothing")
    TestRunner:assertTrue(topText():find("Could not fetch models", 1, true) ~= nil, topText())
end)

TestRunner:test("the fetch that waits (Ollama's installed models) reads the same request and answer", function()
    reset()
    local p = plugin()
    local asked
    BaseHandler.fetchInSubprocess = function(url, opts)
        asked = { url = url, timeout = opts.timeout }
        return 200, '{"data":[{"id":"b"},{"id":"a"}]}'
    end
    local ids = p:fetchProviderModels("custom_stub", { timeout = 3 })
    BaseHandler.fetchInSubprocess = function() error("a request was sent while the loop waits") end
    TestRunner:assertEqual(asked.url, "http://127.0.0.1:1/v1/models")
    TestRunner:assertEqual(asked.timeout, 3)
    TestRunner:assertEqual(table.concat(ids, ","), "a,b")
end)

-- A key made for another region is refused as a wrong key is (B614): both
-- tools go to the region of the settings, and say which that is
local QWEN = { id = "qwen", base_url = "https://dashscope-intl.aliyuncs.com/compatible-mode/v1/chat/completions",
    model = "qwen4-max" }
local REGION = "(Qwen Region: International)"

TestRunner:test("Fetch models and Test provider name the region on a refused key", function()
    reset()
    local p = plugin(QWEN)
    p:startFetchModels("qwen")
    answer(1, 401, '{"error":{"message":"Invalid API-key provided."}}')
    TestRunner:assertTrue(topText():find(REGION, 1, true) ~= nil, "Fetch models: " .. topText())
    TestRunner:assertTrue(topText():find("Settings → Model & Keys → Provider Settings", 1, true) ~= nil, "with the place")
    reset()
    p:startFetchModels("qwen")
    answer(1, 500, "")
    TestRunner:assertTrue(topText():find("Region", 1, true) == nil, "not on a server's fault: " .. topText())
    reset()
    p:testProvider("qwen")
    answer(1, 401, '{"error":{"message":"Invalid API-key provided."}}')
    TestRunner:assertTrue(reports[1].results[1].detail:find("auth failed (HTTP 401)", 1, true) ~= nil, reports[1].results[1].detail)
    TestRunner:assertTrue(reports[1].results[1].detail:find(REGION, 1, true) ~= nil, "Test provider: " .. reports[1].results[1].detail)
end)

TestRunner:test("with an address of the reader's own in configuration.lua neither names a region", function()
    local ConfigHelper = require("koassistant.core.config_helper")
    local own = { qwen = { base_url = "http://127.0.0.1:9/v1/chat/completions" } }
    ConfigHelper.setFileProviderSettings(own)
    configuration.provider_settings = own
    local ok, err = pcall(function()
        reset()
        local p = plugin(QWEN)
        p:startFetchModels("qwen")
        answer(1, 401, "{}")
        TestRunner:assertTrue(topText():find("Region", 1, true) == nil, "Fetch models: " .. topText())
        reset()
        p:testProvider("qwen")
        TestRunner:assertEqual(sent[1].url, own.qwen.base_url, "the test goes to that address")
        answer(1, 401, "{}")
        TestRunner:assertTrue(reports[1].results[1].detail:find("Region", 1, true) == nil, "Test provider: " .. reports[1].results[1].detail)
    end)
    ConfigHelper.setFileProviderSettings(nil)
    configuration.provider_settings = nil
    if not ok then error(err, 0) end
end)

-- Runs `fn` with the record's file in a folder of this run's own
local function withStore(fn)
    local saved = package.loaded["datastorage"]
    local dir = string.format("%s/koa_flow_model_facts_%d_%d", os.getenv("TMPDIR") or "/tmp", os.time(), math.random(1, 1e9))
    os.execute('mkdir -p "' .. dir .. '"')
    package.loaded["datastorage"] = { getSettingsDir = function() return dir end }
    ModelOverrides._setDerivedForTests(false)
    local ok, err = pcall(fn)
    os.remove(dir .. "/koassistant_model_caps.lua")
    os.remove(dir)
    package.loaded["datastorage"] = saved
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end

-- ------------------------------------------------------------------ Test provider
-- What is asked and what the answers mean is test_provider_probe's; here, that the
-- requests go out one at a time behind one message for each thing that is tried, and
-- what becomes of what was found.
local function said(words, usage)
    return json.encode({ choices = { { message = { role = "assistant", content = words }, finish_reason = "stop" } }, usage = usage })
end
local CALL = '{"choices":[{"message":{"role":"assistant","content":null,"tool_calls":[{"id":"c1","type":"function",'
    .. '"function":{"name":"ping","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}'
-- A model that reasons unless it is told "none", with two levels, reads pictures,
-- calls tools and writes 4,096 tokens at most
local MODEL = {
    easy = { 200, said("145", { completion_tokens = 150, completion_tokens_details = { reasoning_tokens = 140 } }) },
    hard = { 200, said("5", { completion_tokens = 300, completion_tokens_details = { reasoning_tokens = 290 } }) },
    stream = { 200, 'data: {"choices":[{"delta":{"content":"ok"}}]}\n\ndata: [DONE]\n\n' },
    free = { 200, CALL }, made = { 200, CALL }, found = { 200, said("It answered with Solvane.") },
    levels = { 400, '{"error":{"message":"Invalid value: \'no-such-level\'. Supported values are: \'none\', \'low\', and \'high\'."}}' },
    level = { 200, said("ok") }, off = { 200, said("145", { completion_tokens = 3 }) },
    long = { 400, '{"error":{"message":"max_tokens: 10000000 > 4096, which is the maximum allowed number of output tokens"}}' },
    picture = { 200, said("MARET 4739") },
}
-- Answers request i as that model would; returns what it asked
local function serve(i, kept)
    local what = askedBy(assert(sent[i], "no request " .. i))
    answer(i, MODEL[what][1], MODEL[what][2], kept)
    return what
end
local function lineOf(report, label)
    for _idx, line in ipairs(report.results) do
        if line.label == label then return line end
    end
    error("no line " .. label)
end

TestRunner:test("Test provider: one request at a time, one message for each thing that is tried", function()
    reset()
    RateLimits.forget("custom_stub", "stub-model")
    withStore(function()
        local p = plugin()
        p:testProvider("custom_stub")
        local order, messages, i = {}, {}, 0
        while #reports == 0 do
            i = i + 1
            TestRunner:assertEqual(#sent, i, "request " .. i .. " is out, the next one is not")
            TestRunner:assertEqual(#ui.stack, 1, "one message, alone on screen")
            TestRunner:assertEqual(sent[i].opts.method, "POST")
            TestRunner:assertEqual(sent[i].opts.keep_headers, RateLimits.safeFields,
                "the answer's rate limit headers are asked back from the fetch")
            if messages[#messages] ~= topText() then messages[#messages + 1] = topText() end
            order[i] = serve(i, i == 1 and { limit_tokens = "8000" } or nil)
        end
        TestRunner:assertEqual(table.concat(order, " "),
            "easy stream levels level level off off free made found long picture", "what was asked, in order")
        TestRunner:assertEqual(#messages, 6, "a message for each thing, not for each request")
        local shown = 0
        for _idx, w in ipairs(ui.shown) do
            if tostring(w.text):find("^Testing ") then shown = shown + 1 end
        end
        TestRunner:assertEqual(shown, 6, "which stays up between them (no flash)")
        TestRunner:assertTrue(messages[1]:find("^Testing 1/6: Answers") ~= nil, messages[1])
        TestRunner:assertTrue(messages[6]:find("^Testing 6/6: Pictures") ~= nil, messages[6])
        TestRunner:assertEqual(#ui.stack, 0, "the last message is closed")
        local r = reports[1]
        TestRunner:assertEqual(r.model, "stub-model")
        for _idx, line in ipairs(r.results) do
            TestRunner:assertEqual(line.ok, true, line.label .. ": " .. tostring(line.detail))
        end
        TestRunner:assertEqual(lineOf(r, "Answers").detail, '"145"')
        local known = RateLimits.known("custom_stub", "stub-model")
        TestRunner:assertEqual(known and known.limit_tokens, 8000, "the plan's allowance, from the headers the fetch kept")
        RateLimits.forget("custom_stub", "stub-model")
        -- what it found is kept for this exact model, without a question
        ModelOverrides._setDerivedForTests(nil)  -- (the next read loads the file)
        local tested = ModelOverrides.tested("custom_stub", "stub-model")
        TestRunner:assertTrue(tested ~= nil, "kept, in the file too")
        TestRunner:assertEqual(tested.max_output, 4096)
        TestRunner:assertEqual(tested.wire, "effort")
        TestRunner:assertEqual(table.concat(tested.efforts, ","), "low,high")
        TestRunner:assertTrue(r.closing:find("keeps this", 1, true) ~= nil, tostring(r.closing))
    end)
end)

TestRunner:test("Test provider: the report in the reader's words", function()
    reset()
    withStore(function()
        local p = plugin()
        p.showProviderTestReport = AskGPT.showProviderTestReport
        p:testProvider("custom_stub")
        for i = 1, 12 do serve(i) end
        TestRunner:assertEqual(topText(), table.concat({
            "Test results: Stub",
            "Model tested: stub-model",
            "",
            '✓ Answers: "145"',
            "✓ Streaming",
            "✓ Reasoning: can be turned off (low, high)",
            "✓ Text Search",
            "✓ Longest answer: 4,096 tokens",
            "✓ Pictures",
            "",
            "KOAssistant keeps this for this model and asks it accordingly from now on.",
        }, "\n"))
        TestRunner:assertEqual(ui:top().timeout, nil, "it stays until it is tapped")
        tapMessage(ui:top())
        TestRunner:assertEqual(#ui.stack, 0, "and there is nothing to decide")
    end)
end)

TestRunner:test("Test provider: a refused key ends it at the first step, and nothing is kept", function()
    reset()
    withStore(function()
        local p = plugin()
        p:testProvider("custom_stub")
        answer(1, 401, '{"error":{"message":"bad key"}}')
        TestRunner:assertEqual(#sent, 1, "nothing more is sent")
        TestRunner:assertEqual(#reports, 1)
        TestRunner:assertEqual(reports[1].results[1].ok, false)
        TestRunner:assertTrue(reports[1].results[1].detail:find("auth failed (HTTP 401)", 1, true) ~= nil, reports[1].results[1].detail)
        TestRunner:assertEqual(reports[1].closing, nil, "nothing follows from it")
        TestRunner:assertEqual(ModelOverrides.tested("custom_stub", "stub-model"), nil)
        TestRunner:assertEqual(#ui.stack, 0)
    end)
end)

TestRunner:test("Test provider: a tap on the message stops the test, and nothing is kept", function()
    reset()
    withStore(function()
        local p = plugin()
        p:testProvider("custom_stub")
        serve(1)
        serve(2)
        TestRunner:assertTrue(topText():find("^Testing 3/6: ") ~= nil, topText())
        serve(3)  -- (the second request behind this message)
        tapMessage(ui:top())
        TestRunner:assertTrue(sent[4].cancelled, "the running request is stopped")
        TestRunner:assertEqual(#sent, 4, "nothing more is sent")
        TestRunner:assertEqual(#reports, 0, "and there is no report")
        TestRunner:assertEqual(ModelOverrides.tested("custom_stub", "stub-model"), nil)
        TestRunner:assertEqual(#ui.stack, 0)
    end)
end)

TestRunner:test("Test provider: the pause of a busy server is waited for behind the message, and a tap ends it", function()
    reset()
    local waiting, stopped = {}, {}
    local real_in, real_un = UIManager.scheduleIn, UIManager.unschedule
    UIManager.scheduleIn = function(_um, seconds, fn) waiting[#waiting + 1] = { seconds = seconds, fn = fn } end
    UIManager.unschedule = function(_um, fn) stopped[#stopped + 1] = fn end
    local ok, err = pcall(withStore, function()
        local p = plugin()
        p:testProvider("custom_stub")
        waiting = {}
        answer(1, 429, '{"error":{"message":"Rate limit reached. Please try again in 6s"}}')
        TestRunner:assertEqual(#sent, 1, "not sent again yet")
        TestRunner:assertEqual(waiting[1] and waiting[1].seconds, 6, "in the time the server named")
        TestRunner:assertTrue(topText():find("^Testing 1/6: ") ~= nil, "the message is still up: " .. topText())
        waiting[1].fn()
        TestRunner:assertEqual(#sent, 2, "then the same question once more")
        TestRunner:assertEqual(askedBy(sent[2]), "easy")
        serve(2)
        waiting = {}
        answer(3, 429, '{"error":{"message":"Rate limit reached. Please try again in 6s"}}')
        tapMessage(ui:top())
        TestRunner:assertEqual(stopped[#stopped], waiting[1].fn, "a tap during the pause takes the request off")
        TestRunner:assertEqual(#sent, 3)
        TestRunner:assertEqual(#reports, 0)
    end)
    UIManager.scheduleIn, UIManager.unschedule = real_in, real_un
    if not ok then error(err, 0) end
end)

TestRunner:test("Test provider: a request that cannot be sent is a line of the report, never a silent stop", function()
    reset()
    withStore(function()
        local p = plugin()
        p:testProvider("custom_stub")
        local real = BaseHandler.fetchAsync
        BaseHandler.fetchAsync = function()
            BaseHandler.fetchAsync = real
            error("no such socket")
        end
        serve(1)
        TestRunner:assertEqual(#sent, 2, "the second sent nothing; the third is out")
        TestRunner:assertEqual(askedBy(sent[2]), "levels")
        TestRunner:assertTrue(topText():find("^Testing 3/6: ") ~= nil, topText())
        while #reports == 0 do serve(#sent) end
        local second = lineOf(reports[1], "Streaming")
        TestRunner:assertEqual(second.ok, false)
        TestRunner:assertTrue(second.detail:find("test error", 1, true) ~= nil and second.detail:find("no such socket", 1, true) ~= nil,
            second.detail)
    end)
end)

-- The Setup Wizard offers it at whatever provider a new reader picked: at Claude, Gemini,
-- Perplexity and Ollama its button used to say that the test does not cover them
TestRunner:test("Test provider: every provider has it but the OpenAI Subscription", function()
    local ConfigHelper = require("koassistant.core.config_helper")
    local function has(id, url)
        url = url or ConfigHelper.chatUrl(id, {})
        return AskGPT.providerSupportsTest({ getProviderDescriptor = function()
            return url and { id = id, base_url = url } or nil
        end }, id)
    end
    TestRunner:assertEqual(has("custom_lab", "http://127.0.0.1:1/api"), true, "a server of the reader's own, whatever its address")
    for _idx, provider in ipairs(require("koassistant.request.model_lists").getAllProviders()) do
        TestRunner:assertEqual(has(provider), provider ~= "openai_codex", provider)
    end
    for _idx, choice in ipairs(require("koassistant.ui.setup_wizard").PROVIDER_CHOICES) do
        TestRunner:assertEqual(has(choice.id), true, "the Setup Wizard's " .. choice.id)
    end
    TestRunner:assertEqual(has("gone"), false, "a provider that is no more")
end)

TestRunner:test("Test provider at Ollama: no key is asked for, and it is asked in its own format", function()
    reset()
    withStore(function()
        local real_key = BaseHandler.getApiKey
        BaseHandler.getApiKey = function() return nil end
        local ok, err = pcall(function()
            local p = plugin({ id = "ollama", base_url = "http://localhost:11434/api/chat", model = "qwen2.5:0.5b" })
            p:testProvider("ollama")
            TestRunner:assertEqual(#sent, 1, topText())
            while #reports == 0 do
                local body = json.decode(sent[#sent].opts.body)
                TestRunner:assertTrue(#sent < 8, "a run ends")
                TestRunner:assertEqual(sent[#sent].url, "http://localhost:11434/api/chat")
                TestRunner:assertEqual(body.stream, false, "a whole answer")
                local last, message = body.messages[#body.messages], { role = "assistant", content = "145" }
                if last.role == "tool" then
                    message.content = "It answered with Solvane."
                elseif body.tools then
                    message = { role = "assistant", content = "",
                        tool_calls = { { ["function"] = { name = "ping", arguments = { ping = "page" } } } } }
                end
                answer(#sent, 200, json.encode({ model = "qwen2.5:0.5b", message = message, done = true, done_reason = "stop" }))
            end
        end)
        BaseHandler.getApiKey = real_key
        if not ok then error(err, 0) end
    end)
    TestRunner:assertEqual(#reports[1].results, 2, "Answers and Text Search")
    TestRunner:assertEqual(reports[1].results[1].ok, true, tostring(reports[1].results[1].detail))
    TestRunner:assertEqual(reports[1].results[2].ok, true, tostring(reports[1].results[2].detail))
    reset()
    local no_key = plugin({ id = "gemini", base_url = "http://127.0.0.1:1/v1beta/models", model = "gemini-4-hydrogen" })
    local real_key = BaseHandler.getApiKey
    BaseHandler.getApiKey = function() return nil end
    no_key:testProvider("gemini")
    BaseHandler.getApiKey = real_key
    TestRunner:assertEqual(#sent, 0, "the others do need one")
    TestRunner:assertTrue(topText():find("No API key configured", 1, true) ~= nil, topText())
end)

TestRunner:test("Test provider: a model the plugin has tried keeps the plugin's settings", function()
    reset()
    withStore(function()
        local p = plugin(QWEN)
        p:testProvider("qwen")
        while #reports == 0 do serve(#sent) end
        TestRunner:assertEqual(#reports[1].results, 3, "answers, streaming, Text Search")
        TestRunner:assertTrue(reports[1].closing:find("stay as they are", 1, true) ~= nil, tostring(reports[1].closing))
        TestRunner:assertEqual(ModelOverrides.tested("qwen", "qwen4-max"), nil, "nothing is kept")
    end)
end)

-- ------------------------------------------------------------------ what a list states (B953)
-- The answers are the providers' own, cut from their lists (tests/fixtures/model_lists/)
local function fixtureText(name)
    local f = assert(io.open(PLUGIN_DIR .. "/tests/fixtures/model_lists/" .. name, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end
local OPENROUTER = { id = "openrouter", base_url = "http://127.0.0.1:1/openrouter/v1/chat/completions" }
local ANTHROPIC = { id = "anthropic", base_url = "http://127.0.0.1:1/anthropic/v1/messages" }
local OPENCODE = { id = "opencode", base_url = "http://127.0.0.1:1/opencode/v1/chat/completions" }

local function notices()
    local out = {}
    for _idx, w in ipairs(ui.shown) do
        if w._widget == "ui/widget/notification" then out[#out + 1] = tostring(w.text) end
    end
    return out
end

TestRunner:test("Fetch models: what the list states goes to the picker, and a tap keeps it for the model added", function()
    reset()
    withStore(function()
        local p = plugin(OPENROUTER)
        p:startFetchModels("openrouter")
        TestRunner:assertEqual(sent[1].url, "http://127.0.0.1:1/openrouter/v1/models", "the list, at the provider's address")
        answer(1, 200, fixtureText("openrouter.json"))
        local facts = pickers[1] and pickers[1].facts
        TestRunner:assertTrue(type(facts) == "table", "the picker is handed what the list states")
        TestRunner:assertEqual(facts["anthropic/claude-opus-5.6"].can_disable, false, "per model")
        -- the real picker, on the same list
        local saved_models = {}
        p.showFetchedModelsPicker = AskGPT.showFetchedModelsPicker
        p.getProviderDisplayName = function() return "OpenRouter" end
        p.saveCustomModel = function(_self, _provider, id)
            if saved_models[id] then return false, "already there" end
            saved_models[id] = true
            return true
        end
        reset()
        p:showFetchedModelsPicker("openrouter", pickers[1].ids, "nemotron", nil, facts)
        ui:tap("nvidia/nemotron-3-ultra-550b-a55b")
        TestRunner:assertEqual(#sent, 0, "the list is in hand: nothing is fetched for the tap")
        local kept = ModelOverrides.stated("openrouter", "nvidia/nemotron-3-ultra-550b-a55b")
        TestRunner:assertTrue(kept ~= nil, "what the list states of it is kept")
        TestRunner:assertEqual(kept.tools, true, "its tools")
        TestRunner:assertEqual(table.concat(kept.efforts, ","), "medium,high", "its levels")
        TestRunner:assertEqual(ModelOverrides.stated("openrouter", "moonshotai/kimi-k3"), nil,
            "and of no model the reader did not add")
    end)
end)

TestRunner:test("Fetch models: Add all keeps what the list states of the models it added", function()
    reset()
    withStore(function()
        local p = plugin(OPENROUTER)
        local decoded = json.decode(fixtureText("openrouter.json"))
        local ids, facts = p:parseModelList({ url = "x", provider = "openrouter" }, 200, fixtureText("openrouter.json"))
        TestRunner:assertEqual(#ids, #decoded.data, "every id of the list")
        p.showFetchedModelsPicker = AskGPT.showFetchedModelsPicker
        p.getProviderDisplayName = function() return "OpenRouter" end
        -- one of the two is there already: it is not added again
        p.saveCustomModel = function(_self, _provider, id) return id ~= "google/gemini-3.7-flash" end
        p:showFetchedModelsPicker("openrouter", ids, "gemini-3.", nil, facts)
        ui:tap("Add all (2)")
        TestRunner:assertTrue(ModelOverrides.stated("openrouter", "google/gemini-3.5-flash") ~= nil, "the one it added")
        TestRunner:assertEqual(ModelOverrides.stated("openrouter", "google/gemini-3.7-flash"), nil,
            "not the one that was there")
    end)
end)

TestRunner:test("a server the reader added: its list is read too, and kept at once for the models they have", function()
    reset()
    withStore(function()
        local p = plugin()
        p.getCustomModels = function() return { "beta" } end
        p:startFetchModels("custom_stub")
        answer(1, 200, '{"data":[{"id":"alpha","supports_tools":true},{"id":"beta","context_length":9000},'
            .. '{"id":"stub-model","context_length":8000,"supports_tools":false}]}')
        TestRunner:assertEqual(pickers[1].facts.alpha.tools, true, "the picker has what the list states")
        TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "stub-model").context, 8000,
            "the provider's default model")
        TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "beta").context, 9000, "a model they had added")
        TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "alpha"), nil, "the others when they are added")
        TestRunner:assertTrue(p:keepStatedFacts("custom_stub", pickers[1].facts, { "alpha" }), "as the picker does")
        TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "alpha").tools, true)
        TestRunner:assertEqual(#notices(), 0, "nothing is said of it")
    end)
end)

TestRunner:test("a provider known from its documentation: its own models are kept from its list at once", function()
    reset()
    withStore(function()
        local ModelLists = require("koassistant.request.model_lists")
        local p = plugin({ id = "novita", base_url = "http://127.0.0.1:1/openai/v1/chat/completions" })
        p:startFetchModels("novita")
        answer(1, 200, fixtureText("novita.json"))
        local kept = 0
        for _idx, id in ipairs(ModelLists.novita) do
            if ModelOverrides.stated("novita", id) then kept = kept + 1 end
        end
        TestRunner:assertTrue(kept > 0, "the models of ours that the list names")
        TestRunner:assertTrue(ModelOverrides.stated("novita", "deepseek/deepseek-v4-pro").tools, "with what it says")
    end)
end)

TestRunner:test("a list with no reader hands the picker nothing, and a tap keeps nothing", function()
    reset()
    withStore(function()
        local p = plugin({ id = "openai", base_url = "http://127.0.0.1:1/openai/v1/chat/completions" })
        p:startFetchModels("openai")
        answer(1, 200, '{"data":[{"id":"alpha","context_length":5,"supports_tools":true}]}')
        TestRunner:assertEqual(pickers[1].facts, nil, "a provider whose models were tried")
        TestRunner:assertFalse(p:keepStatedFacts("openai", nil, { "alpha" }), "nothing to keep")
        TestRunner:assertEqual(ModelOverrides.stated("openai", "alpha"), nil)
    end)
end)

TestRunner:test("a list too large to be read in the child is read here", function()
    reset()
    withStore(function()
        local p = plugin()
        p:startFetchModels("custom_stub")
        TestRunner:assertTrue(type(sent[1].opts.read_body) == "function", "the premise: the child is asked to read it")
        unread(1, 200, '{"data":[{"id":"b","context_length":8000},{"id":"a"}]}')
        TestRunner:assertEqual(table.concat(pickers[1].ids, ","), "a,b", "the same ids")
        TestRunner:assertEqual(pickers[1].facts.b.context, 8000, "and what is stated")
        reset()
        p:startFetchModels("custom_stub")
        unread(1, 200, "<html>")
        TestRunner:assertTrue(topText():find("Could not parse the model list response", 1, true) ~= nil, topText())
        reset()
        p:startFetchModels("custom_stub")
        answer(1, 200, '{"data":[]}')
        TestRunner:assertTrue(topText():find("No models found in the response", 1, true) ~= nil, topText())
    end)
end)

TestRunner:test("three lists are asked for in their own way, at their own address alone", function()
    local function urlOf(id, base, model)
        reset()
        plugin({ id = id, base_url = base }):fetchModelListAsync(id, function() end)
        local req = sent[1]
        return req.url, req.opts.headers and req.opts.headers["Authorization"]
    end
    local url, key = urlOf("cerebras", "https://api.cerebras.ai/v1/chat/completions")
    TestRunner:assertEqual(url, "https://api.cerebras.ai/public/v1/models", "Cerebras: the list that says more")
    TestRunner:assertEqual(key, nil, "which is public: no key goes there")
    url, key = urlOf("cerebras", "http://127.0.0.1:1/v1/chat/completions")
    TestRunner:assertEqual(url, "http://127.0.0.1:1/v1/models", "an address of the reader's own: its list")
    TestRunner:assertEqual(key, "Bearer unit-test-key")
    TestRunner:assertEqual(urlOf("nebius", "https://host/v1/chat/completions"), "https://host/v1/models?verbose=true",
        "Nebius: with what it leaves out otherwise")
    TestRunner:assertEqual(urlOf("featherless", "https://host/v1/chat/completions"),
        "https://host/v1/models?per_page=1000", "Featherless: more than fifty")
    TestRunner:assertEqual(urlOf("vercel", "https://host/v1/chat/completions"), "https://host/v1/models", "the others")
    reset()
end)

TestRunner:test("a pick of a model the plugin does not list reads its one entry, once, and says so", function()
    reset()
    withStore(function()
        local p = plugin(OPENROUTER)
        p:readStatedFacts("openrouter", "anthropic/claude-opus-5.7")
        TestRunner:assertEqual(#sent, 1, "one request")
        TestRunner:assertEqual(sent[1].url, "http://127.0.0.1:1/openrouter/v1/model/anthropic/claude-opus-5.7",
            "the address of that one model, at the provider's address")
        TestRunner:assertEqual(sent[1].opts.redirect, false, "which follows no redirect (it carries the key)")
        TestRunner:assertEqual(sent[1].opts.method, nil, "a read")
        TestRunner:assertEqual(#ui.stack, 0, "nothing on screen meanwhile")
        answer(1, 200, fixtureText("openrouter_one.json"))
        local kept = ModelOverrides.stated("openrouter", "anthropic/claude-opus-5.7")
        TestRunner:assertTrue(kept ~= nil, "kept under the id the reader picked")
        TestRunner:assertEqual(kept.can_disable, false, "what the entry states")
        TestRunner:assertEqual(table.concat(notices(), "|"), "Model capabilities detected", "one short notice")
        reset()
        p:readStatedFacts("openrouter", "anthropic/claude-opus-5.7")
        TestRunner:assertEqual(#sent, 0, "a model with a record is not asked about again")
    end)
end)

TestRunner:test("a pick: Anthropic's own address, the key in its header", function()
    reset()
    withStore(function()
        local p = plugin(ANTHROPIC)
        p:readStatedFacts("anthropic", "claude-opus-5-7")
        TestRunner:assertEqual(sent[1].url, "http://127.0.0.1:1/anthropic/v1/models/claude-opus-5-7",
            "under the list, without the list's page size")
        TestRunner:assertEqual(sent[1].opts.headers and sent[1].opts.headers["x-api-key"], "unit-test-key")
        answer(1, 200, fixtureText("anthropic_one.json"))
        local kept = ModelOverrides.stated("anthropic", "claude-opus-5-7")
        TestRunner:assertEqual(kept and kept.can_disable, false, "the entry, whatever id it answers with")
        TestRunner:assertEqual(kept and kept.max_output, 128000)
    end)
end)

TestRunner:test("a pick: a provider with no address for one model is asked for its list, and the exact row is read", function()
    reset()
    withStore(function()
        local p = plugin(OPENCODE)
        p:readStatedFacts("opencode", "kimi-k3.1-pro")
        TestRunner:assertEqual(sent[1].url, "http://127.0.0.1:1/opencode/v1/models", "the list")
        answer(1, 200, fixtureText("opencode.json"))
        local kept = ModelOverrides.stated("opencode", "kimi-k3.1-pro")
        TestRunner:assertEqual(kept and kept.default_effort, "max", "its own row")
        reset()
        p:readStatedFacts("opencode", "kimi-k9")
        answer(1, 200, fixtureText("opencode.json"))
        TestRunner:assertEqual(ModelOverrides.stated("opencode", "kimi-k9"), nil,
            "a model the list lacks: nothing, never a row its name starts like")
        TestRunner:assertEqual(#notices(), 0, "and no notice")
    end)
end)

TestRunner:test("a pick on a server nobody has asked: the model's own address, then the list", function()
    reset()
    withStore(function()
        local p = plugin()
        p:readStatedFacts("custom_stub", "stub-model")
        TestRunner:assertEqual(sent[1].url, "http://127.0.0.1:1/v1/models/stub-model", "where OpenAI has it")
        TestRunner:assertEqual(sent[1].opts.redirect, false, "which follows no redirect (it carries the key)")
        answer(1, 404, '{"detail":"Not Found"}')
        TestRunner:assertEqual(#sent, 2, "it is not there: the list")
        TestRunner:assertEqual(sent[2].url, "http://127.0.0.1:1/v1/models")
        TestRunner:assertEqual(sent[2].opts.redirect, false)
        TestRunner:assertEqual(#ui.stack, 0, "nothing on screen meanwhile")
        answer(2, 200, '{"data":[{"id":"other","context_length":1},{"id":"stub-model","context_length":32000,'
            .. '"supports_tools":true}]}')
        TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "stub-model").context, 32000, "its exact row")
        TestRunner:assertEqual(table.concat(notices(), "|"), "Model capabilities detected", "one short notice")
        -- an address that answers with a bare entry (OpenAI's own shape): the list may say more
        reset()
        p:readStatedFacts("custom_stub", "lab/bare")
        answer(1, 200, '{"id":"lab/bare","object":"model","created":1,"owned_by":"lab"}')
        TestRunner:assertEqual(#sent, 2, "an entry that says nothing: the list")
        answer(2, 200, '{"data":[{"id":"lab/bare","context_length":64000}]}')
        TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "lab/bare").context, 64000)
        -- where the address is known to answer, it is the one request
        reset()
        plugin({ id = "vercel", base_url = "https://host/v1/chat/completions" })
            :readStatedFacts("vercel", "moonshotai/kimi-k3")
        TestRunner:assertEqual(sent[1].url, "https://host/v1/models/moonshotai/kimi-k3")
        answer(1, 200, (json.encode(json.decode(fixtureText("vercel.json")).data[1])))
        TestRunner:assertEqual(#sent, 1)
        TestRunner:assertEqual(ModelOverrides.stated("vercel", "moonshotai/kimi-k3").can_disable, false)
        -- and where there is none, the list
        reset()
        plugin({ id = "deepinfra", base_url = "https://host/v1/chat/completions" })
            :readStatedFacts("deepinfra", "openai/gpt-oss-120b")
        TestRunner:assertEqual(sent[1].url, "https://host/v1/models")
        reset()
    end)
end)

TestRunner:test("a server that says nothing of a model: kept as such, asked again at a pick and never by itself", function()
    withStore(function()
        local p = plugin()
        local function asks(opts)
            reset()
            p:readStatedFacts("custom_stub", "m", opts)
            return #sent
        end
        TestRunner:assertEqual(asks({ quiet = true }), 1, "nothing known: asked by itself")
        answer(1, 404, "no such address")
        answer(2, 200, '{"data":[{"id":"m","object":"model"}]}')
        TestRunner:assertEqual(#ui.shown, 0, "without a word")
        local kept = ModelOverrides.stated("custom_stub", "m")
        TestRunner:assertTrue(kept ~= nil and kept.at ~= nil, "a record")
        TestRunner:assertEqual(next(kept, next(kept)), nil, "that holds its date alone")
        TestRunner:assertEqual(asks({ quiet = true }), 0, "never again by itself")
        TestRunner:assertEqual(asks(), 1, "a pick asks: the server may say more by now")
        answer(1, 200, '{"id":"m","max_model_len":4096}')
        TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "m").context, 4096)
        TestRunner:assertEqual(asks(), 0, "and then no more")
        -- a server with no list at all (404 at both) is one that says nothing
        reset()
        p:readStatedFacts("custom_stub", "n", { quiet = true })
        answer(1, 404, "")
        answer(2, 404, "")
        TestRunner:assertTrue(ModelOverrides.stated("custom_stub", "n") ~= nil, "kept as such")
    end)
end)

TestRunner:test("a server that could not be asked is asked another time", function()
    for _idx, case in ipairs({ { nil, "connection refused" }, { 500, "oops" }, { 401, '{"error":"key"}' },
            { 429, "slow down" }, { 200, "<html>" } }) do
        reset()
        withStore(function()
            local p = plugin()
            p:readStatedFacts("custom_stub", "m", { quiet = true })
            answer(1, 404, "")
            answer(2, case[1], case[2])
            TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "m"), nil, tostring(case[1]) .. ": no record")
            TestRunner:assertEqual(#ui.shown, 0, "nothing shown")
        end)
    end
    -- no network at the first address: the second is not tried
    reset()
    withStore(function()
        plugin():readStatedFacts("custom_stub", "m", { quiet = true })
        answer(1, nil, "connection refused")
        TestRunner:assertEqual(#sent, 1)
    end)
end)

TestRunner:test("read by itself: what the list states is kept without a word", function()
    reset()
    withStore(function()
        plugin(OPENROUTER):readStatedFacts("openrouter", "anthropic/claude-opus-5.7", { quiet = true })
        answer(1, 200, fixtureText("openrouter_one.json"))
        TestRunner:assertTrue(ModelOverrides.stated("openrouter", "anthropic/claude-opus-5.7") ~= nil, "kept")
        TestRunner:assertEqual(#ui.shown, 0, "nobody picked it just now: no notice")
    end)
end)

TestRunner:test("a pick asks nothing for a model we have tried, a provider without a reader, or no model", function()
    reset()
    withStore(function()
        local ModelLists = require("koassistant.request.model_lists")
        plugin(OPENROUTER):readStatedFacts("openrouter", ModelLists.openrouter[1])
        plugin(ANTHROPIC):readStatedFacts("anthropic", ModelLists.anthropic[1])
        plugin(OPENROUTER):readStatedFacts("openrouter", "")
        plugin(OPENROUTER):readStatedFacts("openrouter", nil)
        plugin({ id = "openai", base_url = "http://127.0.0.1:1/openai/v1/chat/completions" })
            :readStatedFacts("openai", "gpt-9")
        TestRunner:assertEqual(#sent, 0, "no request")
        wifi_on = false
        local ok, err = pcall(function()
            plugin(OPENROUTER):readStatedFacts("openrouter", "newlab/model-1")
            TestRunner:assertEqual(#sent, 0, "Wi-Fi off: nothing is asked")
        end)
        wifi_on = true
        if not ok then error(err, 0) end
        plugin(OPENROUTER):readStatedFacts("openrouter", "newlab/model-1")
        TestRunner:assertEqual(#sent, 1, "and the next pick, with Wi-Fi on, asks")
        -- a model on our list of a provider nobody has tried is asked about like any other
        reset()
        plugin({ id = "novita", base_url = "https://host/v1/chat/completions" })
            :readStatedFacts("novita", ModelLists.novita[1])
        TestRunner:assertEqual(#sent, 1, "a docs-based provider's own model")
    end)
end)

TestRunner:test("a pick: an answer that cannot be read changes nothing and says nothing", function()
    for _idx, case in ipairs({
        { 404, '{"error":{"message":"Model not found"}}', "the provider does not know the id" },
        { nil, "connection refused", "no network" },
        { 200, "<html>", "an answer that is no JSON" },
        { 200, '{"data":{"id":"x"}}', "an entry that states nothing" },
        { 200, "", "an empty answer" },
    }) do
        reset()
        withStore(function()
            local p = plugin(OPENROUTER)
            p:readStatedFacts("openrouter", "newlab/model-1")
            answer(1, case[1], case[2])
            TestRunner:assertEqual(ModelOverrides.stated("openrouter", "newlab/model-1"), nil, case[3] .. ": no record")
            TestRunner:assertEqual(#ui.shown, 0, case[3] .. ": nothing shown")
        end)
    end
end)

TestRunner:test("Refresh model capabilities: the list again, kept for the custom models it names", function()
    reset()
    withStore(function()
        local p = plugin(OPENROUTER)
        p:refreshStatedFacts("openrouter", { "moonshotai/kimi-k3", "newlab/gone", "meta-llama/llama-3.3-70b-instruct" })
        TestRunner:assertEqual(#sent, 1, "one request: the list")
        TestRunner:assertEqual(sent[1].url, "http://127.0.0.1:1/openrouter/v1/models")
        TestRunner:assertEqual(sent[1].opts.redirect, false, "which follows no redirect")
        TestRunner:assertTrue(topText():find("^Fetching model list") ~= nil, "behind the message that moves: " .. topText())
        answer(1, 200, fixtureText("openrouter.json"))
        TestRunner:assertEqual(#ui.stack, 1, "the message is closed, the result is up")
        TestRunner:assertEqual(topText(), "Capabilities updated for 2 of 3 model(s)", "how many the list named")
        TestRunner:assertTrue(ModelOverrides.stated("openrouter", "moonshotai/kimi-k3") ~= nil)
        TestRunner:assertEqual(ModelOverrides.stated("openrouter", "meta-llama/llama-3.3-70b-instruct").reasoning, false)
        TestRunner:assertEqual(ModelOverrides.stated("openrouter", "newlab/gone"), nil, "a model the list lacks keeps none")
        reset()
        p:refreshStatedFacts("openrouter", { "moonshotai/kimi-k3" })
        answer(1, 503, "busy")
        TestRunner:assertTrue(topText():find("Could not fetch models: HTTP 503", 1, true) ~= nil,
            "a list that cannot be fetched says why: " .. topText())
        reset()
        p:refreshStatedFacts("openrouter", { "moonshotai/kimi-k3" })
        tapMessage(ui:top())
        TestRunner:assertTrue(sent[1].cancelled, "a tap on the message stops it")
        TestRunner:assertEqual(#ui.stack, 0, "and nothing is shown")
    end)
end)

TestRunner:test("the models a reader can pick, and the ones nobody has tried", function()
    local ModelLists = require("koassistant.request.model_lists")
    local p = plugin()
    p.getCustomModels = function() return { "mine", "stub-model", "mine" } end
    TestRunner:assertEqual(table.concat(p:pickableModels("custom_stub"), ","), "mine,stub-model",
        "a server of theirs: what they added and its default, each once")
    TestRunner:assertEqual(#p:pickableModels("custom_stub", true), 2, "none of them tried")
    local own = plugin({ id = "openrouter", base_url = "x", custom_models = { "newlab/m1" } })
    TestRunner:assertEqual(#own:pickableModels("openrouter"), #ModelLists.openrouter + 1, "ours and theirs")
    TestRunner:assertEqual(table.concat(own:pickableModels("openrouter", true), ","), "newlab/m1", "ours were tried")
    local docs = plugin({ id = "novita", base_url = "x", custom_models = { "newlab/m1" } })
    TestRunner:assertEqual(#docs:pickableModels("novita", true), #ModelLists.novita + 1,
        "a provider known from its documentation: ours were not")
end)

TestRunner:test("the reasoning pages: the reader's own servers and models too, where there is something to set", function()
    reset()
    withStore(function()
        local p = plugin()
        p.getCustomModels = function(_self, id) return id == "custom_stub" and { "thinker", "plain" }
            or id == "openrouter" and { "newlab/m1" } or {} end
        p.getCustomProvider = function(_self, id) return id == "custom_stub" and STUB or nil end
        local function has(list, id)
            for _idx, name in ipairs(list) do
                if name == id then return true end
            end
            return false
        end
        local providers = p:reasoningCapableProviders()
        TestRunner:assertFalse(has(providers, "custom_stub"), "nothing known of its models: nothing to set")
        for _idx, id in ipairs(providers) do
            TestRunner:assertTrue(#p:reasoningModels(id) > 0, id .. " has a model to set")
        end
        TestRunner:assertTrue(has(providers, "anthropic"), "the built-in ones as before")
        ModelOverrides.recordStated("custom_stub", { thinker = { reasoning = true, efforts = { "low", "high" } },
            plain = { reasoning = false } })
        providers = p:reasoningCapableProviders()
        TestRunner:assertEqual(providers[#providers], "custom_stub", "the reader's own server, last")
        TestRunner:assertEqual(table.concat(p:reasoningModels("custom_stub"), ","), "thinker",
            "with the one model there is something to set for")
        TestRunner:assertTrue(has(p:reasoningModels("openrouter"), "newlab/m1"), "a model they added to one of ours")
    end)
end)

TestRunner:test("neither flow holds the loop for a request", function()
    -- the list's fetch is one function: Fetch models and Refresh model
    -- capabilities both go through it
    for _idx, name in ipairs({ "fetchModelListAsync", "testProvider" }) do
        local body = cut(name)
        TestRunner:assertTrue(body:find("fetchAsync", 1, true) ~= nil, name .. " hands its requests to the fetch off the loop")
        TestRunner:assertTrue(body:find("fetchInSubprocess", 1, true) == nil and body:find("fetchProviderModels", 1, true) == nil,
            name .. " sends none while the loop waits")
        TestRunner:assertTrue(body:find('require("koassistant.ui.waiting").message{', 1, true) ~= nil,
            name .. " waits behind the message that moves")
    end
    for _idx, name in ipairs({ "startFetchModels", "refreshStatedFacts" }) do
        local body = cut(name)
        TestRunner:assertTrue(body:find("self:fetchModelListAsync(", 1, true) ~= nil, name .. " asks through the one fetch")
        TestRunner:assertTrue(body:find("fetchInSubprocess", 1, true) == nil and body:find("fetchProviderModels", 1, true) == nil,
            name .. " sends none while the loop waits")
    end
    -- a model's own entry, read at a pick: off the loop too, and behind no
    -- message (the pick itself is done; a failure says nothing)
    local read = cut("readStatedFacts")
    TestRunner:assertTrue(read:find("fetchAsync", 1, true) ~= nil, "readStatedFacts asks off the loop")
    TestRunner:assertTrue(read:find("fetchInSubprocess", 1, true) == nil and read:find("fetchProviderModels", 1, true) == nil,
        "and never while the loop waits")
end)

-- ------------------------------------------------------------------ what refusals taught (B953)
-- A provider's refusal of a setting is kept per model (ModelOverrides.learned,
-- tests/unit/test_setting_refusal.lua). The provider's model menu lists what
-- was kept and forgets it: the one way back in the app.
TestRunner:test("Forget refused settings: what was learned, in words, and a question before it is forgotten", function()
    reset()
    withStore(function()
        ModelOverrides.recordLearned("openrouter", "newlab/reasoner-1", { can_disable = false, efforts = { "low", "high" } })
        ModelOverrides.recordLearned("openrouter", "newlab/reasoner-1", { forced_tool = false })
        ModelOverrides.recordLearned("openrouter", "another/model", { temperature = false })
        ModelOverrides.recordLearned("openrouter", "third/model", { reasoning_param = false, can_disable = false })
        ModelOverrides.recordLearned("openrouter", "fourth/model", { no_efforts = { "xhigh", "max" } })
        ModelOverrides.recordLearned("openrouter", "fifth/model", { pictures = false })
        ModelOverrides.recordLearned("openrouter", "sixth/model", { pictures = true })
        ModelOverrides.recordLearned("anthropic", "claude-haiku-5-5", { can_disable = false })
        local p = plugin(OPENROUTER)
        local changed = 0
        p:showRefusedSettings("openrouter", function() changed = changed + 1 end)
        local box = ui:top()
        TestRunner:assertEqual(box and box._widget, "ui/widget/confirmbox", "a question")
        TestRunner:assertEqual(box.text, table.concat({
            "A provider refused a setting for these models. KOAssistant now sends them what they accept:",
            "",
            "another/model",
            "• Takes no temperature",
            "fifth/model",
            "• Reads no pictures",
            "fourth/model",
            "• Lacks the reasoning level: xhigh, max",
            "newlab/reasoner-1",
            "• Always reasons: Off sends its lowest level",
            "• Reasoning levels: low, high",
            "• Picks for itself whether to search the text",
            "sixth/model",
            "• Is sent pictures, as you chose",
            "third/model",
            "• Takes no reasoning setting",
            "",
            "Forget this? The next request tries the settings again.",
        }, "\n"), "each model by its id, each lesson a line; this provider's alone")
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Forget | Cancel")
        TestRunner:assertTrue(not box.text:find("\226\128\148", 1, true), "no em dash")
        -- Cancel (KOReader closes the box itself) changes nothing
        ui:tap("Cancel")
        UIManager:close(box)
        TestRunner:assertEqual(#ModelOverrides.learnedModels("openrouter"), 6, "Cancel keeps every lesson")
        TestRunner:assertEqual(changed, 0, "and the menu is not built again")
        TestRunner:assertEqual(#notices(), 0, "nothing is said")
        -- Forget
        p:showRefusedSettings("openrouter", function() changed = changed + 1 end)
        box = ui:top()
        ui:tap("Forget")
        UIManager:close(box)
        TestRunner:assertEqual(#ModelOverrides.learnedModels("openrouter"), 0, "forgotten for the provider's models")
        TestRunner:assertEqual(ModelOverrides.learned("anthropic", "claude-haiku-5-5").can_disable, false,
            "another provider's lesson stays")
        TestRunner:assertEqual(changed, 1, "the menu is built again: the row leaves")
        TestRunner:assertEqual(table.concat(notices(), " | "), "Forgotten. The next request tries the settings again.")
        ModelOverrides._setDerivedForTests(nil)  -- the next read loads the file
        TestRunner:assertEqual(#ModelOverrides.learnedModels("openrouter"), 0, "forgotten in the file too")
        TestRunner:assertEqual(#ModelOverrides.learnedModels("anthropic"), 1, "where the other one still is")
        -- nothing learned: nothing to ask
        reset()
        p:showRefusedSettings("openrouter")
        TestRunner:assertEqual(#ui.shown, 0, "no lesson, no question")
    end)
end)

-- What this lesson does (the running count of a Claude 5.6 model's thinking, asked
-- for no more) is test_setting_refusal's; here, that the reader can see it and take
-- it back like the others.
TestRunner:test("Forget refused settings: a model that no longer sends a running count of its thinking", function()
    reset()
    withStore(function()
        ModelOverrides.recordLearned("anthropic", "claude-sonnet-5-6", { thinking_count = false })
        plugin(OPENROUTER):showRefusedSettings("anthropic")
        TestRunner:assertTrue(ui:top().text:find(
            "claude-sonnet-5-6\n• Sends no running count of its thinking\n\nForget this?", 1, true) ~= nil, ui:top().text)
        ui:tap("Forget")
        TestRunner:assertEqual(ModelOverrides.learned("anthropic", "claude-sonnet-5-6"), nil, "forgotten")
    end)
end)

TestRunner:test("Forget refused settings: a long list names six models and counts the rest", function()
    reset()
    withStore(function()
        for i = 1, 8 do
            ModelOverrides.recordLearned("openrouter", "lab/model-" .. i, { temperature = false })
        end
        plugin(OPENROUTER):showRefusedSettings("openrouter")
        local text = ui:top().text
        TestRunner:assertTrue(text:find("lab/model-6\n• Takes no temperature\nand 2 more\n\nForget this?", 1, true) ~= nil,
            "six named, the rest counted: " .. text)
        TestRunner:assertTrue(text:find("lab/model-7", 1, true) == nil, "the seventh is not named")
        local _n, line_count = text:gsub("\n", "\n")
        TestRunner:assertTrue(line_count + 1 <= 17, "which keeps the question on one screen: " .. (line_count + 1) .. " lines")
    end)
end)

TestRunner:test("the model menu lists the model a server of the reader's own was set up with", function()
    -- the list's own lines of buildModelMenu
    local block = cutPage("buildModelMenu"):match("\n(  local all_models = {}\n.-)\n  if provider == \"ollama\" then\n    %-%- Keep the SELECTED")
    TestRunner:assertTrue(block ~= nil, "buildModelMenu has the list's block, before Ollama's own")
    local build = assert(load("local is_custom_provider, system_default, custom_models, models = ...\n" .. block
        .. "\nreturn all_models", "=the list (cut)"))
    local function rows(...)
        local out = {}
        for i, m in ipairs(build(...)) do out[i] = (m.is_custom and "* " or "") .. m.name end
        return table.concat(out, ", ")
    end
    TestRunner:assertEqual(rows(true, "llama-at-home", { "lab/b" }, {}), "llama-at-home, * lab/b",
        "after another model was added there is a way back to it")
    TestRunner:assertEqual(rows(true, "llama-at-home", {}, {}), "llama-at-home", "and it is there from the start")
    TestRunner:assertEqual(rows(true, "lab/b", { "lab/a", "lab/b" }, {}), "* lab/a, * lab/b", "added too: one row, where it was")
    TestRunner:assertEqual(rows(true, "", { "lab/a" }, {}), "* lab/a", "none was typed in")
    TestRunner:assertEqual(rows(false, "gpt", { "mine" }, { "gpt", "mini" }), "* mine, gpt, mini", "a built-in provider's as before")
end)

TestRunner:test("the model menu shows the row while there is a lesson, and only then", function()
    -- the row's own lines of buildModelMenu, run on a stand-in menu
    local body = cutPage("buildModelMenu")
    local row = body:match("\n(    local taught = #require%(\"koassistant%.request%.model_overrides\"%)%.learnedModels%(provider%)\n"
        .. ".-\n    end)\n    %-%- Tier GUI")
    TestRunner:assertTrue(row ~= nil, "buildModelMenu has the row's block, before Model tiers")
    local build = assert(load("local items, provider, self_ref, menuRefresher, T, _ = ...\n" .. row, "=the row (cut)"))
    local function rowsFor(provider)
        local items, asked = {}, {}
        build(items, provider, { showRefusedSettings = function(_self, id, refresh) asked[#asked + 1] = { id, refresh } end },
            function(menu) return "refresh of " .. tostring(menu) end, T, _)
        return items, asked
    end
    withStore(function()
        TestRunner:assertEqual(#rowsFor("openrouter"), 0, "nothing learned: no row")
        ModelOverrides.recordLearned("openrouter", "newlab/reasoner-1", { can_disable = false })
        ModelOverrides.recordLearned("openrouter", "claude-listed", { temperature = false })
        local items, asked = rowsFor("openrouter")
        TestRunner:assertEqual(#items, 1, "one row")
        TestRunner:assertEqual(items[1].text, "Forget refused settings (2)...", "which counts the models")
        TestRunner:assertEqual(items[1].keep_menu_open, true, "the menu stays open under the question")
        items[1].callback("the menu")
        TestRunner:assertEqual(asked[1][1], "openrouter", "the question is about this provider")
        TestRunner:assertEqual(asked[1][2], "refresh of the menu", "and a forget builds the menu again")
        TestRunner:assertEqual(#rowsFor("anthropic"), 0, "another provider's menu has none")
    end)
end)

-- everything replaced goes back: one Lua process runs the whole suite
BaseHandler.fetchAsync, BaseHandler.fetchInSubprocess, BaseHandler.getApiKey = saved_async, saved_sync, saved_key
ModelOverrides._user, ModelOverrides._derived = saved_user, saved_derived
ui:restore()

return TestRunner:summary()
