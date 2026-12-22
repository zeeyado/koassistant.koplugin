-- Flow test (docs/test_automation_plan.md, layer 1): Fetch models and Test
-- provider send their requests off the UI loop, behind a waiting message
-- (B709, #126). Both used to send them while the loop stood still: nothing
-- could move on screen, a device that sleeps a few seconds after the last
-- screen update stopped mid-request until a touch, and nothing could be
-- stopped.
--
-- main.lua's own functions, cut from the source and run on a stand-in plugin
-- with the dialogs recorded (tests/lib/ui_recorder.lua) and the fetch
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
-- request i its answer, as the fetch does on the UI loop.
local sent = {}
local saved_async, saved_sync, saved_key = BaseHandler.fetchAsync, BaseHandler.fetchInSubprocess, BaseHandler.getApiKey
BaseHandler.fetchAsync = function(url, opts, on_done)
    local req = { url = url, opts = opts or {}, done = on_done }
    sent[#sent + 1] = req
    return function() req.cancelled = true end
end
BaseHandler.fetchInSubprocess = function() error("a request was sent while the loop waits") end
BaseHandler.getApiKey = function() return "unit-test-key" end  -- never the keys file
local function answer(i, code, body, kept)
    local req = assert(sent[i], "no request " .. tostring(i))
    assert(not req.cancelled, "request " .. i .. " was stopped: the fetch never answers it")
    req.done(code, body, kept)
end
local function probeOf(req)
    local body = json.decode(req.opts.body)
    if body.stream then return "stream" end
    if body.tool_choice == "required" then return "forced_tools" end
    if body.tools then return "tools" end
    if body.reasoning_effort or body.reasoning then return "effort" end
    return "plain"
end

-- ------------------------------------------------------------------ the plugin
local ui = Recorder.install()
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")

local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end
-- A method of the plugin, from its first line to the "end" at the margin
local function cut(name)
    local s = main_src:find("\nfunction AskGPT:" .. name .. "(", 1, true)
    assert(s, "main.lua has no AskGPT:" .. name)
    local e = assert(main_src:find("\nend\n", s, true))
    return main_src:sub(s + 1, e + 4)
end
local chunk = table.concat({
    "local UIManager, InfoMessage, Notification, T, _, logger, configuration, NetworkMgr = ...",
    "local AskGPT = {}",
    cut("modelListRequest"), cut("parseModelList"), cut("fetchProviderModels"),
    cut("fetchModelListAsync"), cut("startFetchModels"), cut("testProvider"),
    cut("keepStatedFacts"), cut("readStatedFacts"), cut("refreshStatedFacts"),
    cut("showFetchedModelsPicker"), cut("showRefusedSettings"),
    "return AskGPT",
}, "\n")
local wifi_on = true
local configuration = {}  -- configuration.lua, as main.lua holds it
local AskGPT = assert(load(chunk, "=main.lua (cut)"))(UIManager, InfoMessage, Notification, T, _, logger, configuration,
    { isWifiOn = function() return wifi_on end })

local STUB = { id = "custom_stub", name = "Stub", base_url = "http://127.0.0.1:1/v1/chat/completions",
    default_model = "stub-model", api_key_required = false }
local reports, pickers
-- `at` = { id, base_url, model }: the plugin as a built-in provider at that address
-- (the stub server of the reader's own by default)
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
        getCustomProvider = function() return STUB end,
        getCustomModels = function() return {} end,
        showProviderTestReport = function(_self, provider, model, results, caps)
            reports[#reports + 1] = { provider = provider, model = model, results = results, caps = caps }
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
    TestRunner:assertTrue(topText():find("Settings → Advanced → Provider Settings", 1, true) ~= nil, "with the place")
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

-- ------------------------------------------------------------------ Test provider
TestRunner:test("Test provider: five steps, one at a time, each behind its own message", function()
    reset()
    RateLimits.forget("custom_stub", "stub-model")
    local p = plugin()
    p:testProvider("custom_stub")
    local order = {}
    for step = 1, 5 do
        TestRunner:assertEqual(#sent, step, "step " .. step .. ": its request is out, the next one is not")
        TestRunner:assertTrue(topText():find("^Testing " .. step .. "/5: ") ~= nil, "its message is up: " .. topText())
        TestRunner:assertEqual(#ui.stack, 1, "alone on screen")
        TestRunner:assertEqual(sent[step].opts.method, "POST")
        TestRunner:assertEqual(sent[step].opts.keep_headers, RateLimits.safeFields,
            "the answer's rate limit headers are asked back from the fetch")
        order[step] = probeOf(sent[step])
        local body = order[step] == "stream" and 'data: {"choices":[{"delta":{"content":"pong"}}]}\n\ndata: [DONE]\n\n'
            or '{"choices":[{"message":{"role":"assistant","content":"pong"},"finish_reason":"stop"}]}'
        answer(step, 200, body, step == 1 and { limit_tokens = "8000" } or nil)
    end
    TestRunner:assertEqual(table.concat(order, " "), "plain stream tools forced_tools effort", "the steps in order")
    TestRunner:assertEqual(#ui.stack, 0, "the last message is closed")
    TestRunner:assertEqual(#reports, 1, "one report")
    local r = reports[1]
    TestRunner:assertEqual(r.model, "stub-model")
    TestRunner:assertEqual(#r.results, 5)
    for i, result in ipairs(r.results) do
        TestRunner:assertEqual(result.ok, true, "step " .. i .. " passes: " .. tostring(result.detail))
    end
    TestRunner:assertTrue(r.results[1].detail:find('answered "pong"', 1, true) ~= nil, r.results[1].detail)
    TestRunner:assertTrue(r.caps.tools == true and r.caps.reasoning == true, "what it found, for Record")
    local known = RateLimits.known("custom_stub", "stub-model")
    TestRunner:assertEqual(known and known.limit_tokens, 8000, "the plan's allowance, from the headers the fetch kept")
    RateLimits.forget("custom_stub", "stub-model")
end)

TestRunner:test("Test provider: a refused key ends it at the first step", function()
    reset()
    local p = plugin()
    p:testProvider("custom_stub")
    answer(1, 401, '{"error":{"message":"bad key"}}')
    TestRunner:assertEqual(#sent, 1, "no later step is sent")
    TestRunner:assertEqual(#reports, 1)
    TestRunner:assertEqual(reports[1].results[1].ok, false)
    TestRunner:assertTrue(reports[1].results[1].detail:find("auth failed (HTTP 401)", 1, true) ~= nil, reports[1].results[1].detail)
    TestRunner:assertEqual(#ui.stack, 0)
end)

TestRunner:test("Test provider: tools refused, so the forced step is not sent", function()
    reset()
    local p = plugin()
    p:testProvider("custom_stub")
    answer(1, 200, '{"choices":[{"message":{"role":"assistant","content":"pong"}}]}')
    answer(2, 200, "data: {}\n\n")
    answer(3, 400, '{"error":{"message":"tools are not supported"}}')
    TestRunner:assertEqual(#sent, 4, "the fourth request is the effort step's")
    TestRunner:assertEqual(probeOf(sent[4]), "effort")
    TestRunner:assertTrue(topText():find("^Testing 5/5: ") ~= nil, topText())
    answer(4, 400, '{"error":{"message":"unknown parameter"}}')
    local results = reports[1].results
    TestRunner:assertEqual(#results, 5, "the skipped step is still a line of the report")
    TestRunner:assertEqual(results[3].ok, false)
    TestRunner:assertTrue(results[3].detail:find("tools are not supported", 1, true) ~= nil, results[3].detail)
    TestRunner:assertEqual(results[4].ok, nil, "skipped")
    TestRunner:assertTrue(results[4].detail:find("skipped", 1, true) ~= nil, tostring(results[4].detail))
    TestRunner:assertEqual(results[5].ok, false)
    TestRunner:assertTrue(reports[1].caps.tools == nil and reports[1].caps.reasoning == nil, "nothing to record")
end)

TestRunner:test("Test provider: a forced call refused takes the tools finding back", function()
    reset()
    local p = plugin()
    p:testProvider("custom_stub")
    answer(1, 200, '{"choices":[{"message":{"role":"assistant","content":"pong"}}]}')
    answer(2, 200, "data: {}\n\n")
    answer(3, 200, "{}")
    answer(4, 400, '{"error":{"message":"tool_choice required is not supported"}}')
    answer(5, 200, "{}")
    TestRunner:assertEqual(reports[1].results[4].ok, false)
    TestRunner:assertEqual(reports[1].caps.tools, nil, "Record must not grant tools")
    TestRunner:assertEqual(reports[1].caps.reasoning, true)
end)

TestRunner:test("Test provider: a tap on a step's message stops the test", function()
    reset()
    local p = plugin()
    p:testProvider("custom_stub")
    answer(1, 200, '{"choices":[{"message":{"role":"assistant","content":"pong"}}]}')
    TestRunner:assertTrue(topText():find("^Testing 2/5: ") ~= nil, topText())
    tapMessage(ui:top())
    TestRunner:assertTrue(sent[2].cancelled, "the running request is stopped")
    TestRunner:assertEqual(#sent, 2, "no further step")
    TestRunner:assertEqual(#reports, 0, "and no report")
    TestRunner:assertEqual(#ui.stack, 0)
end)

TestRunner:test("Test provider: a step that cannot be built is a line of the report, never a silent stop", function()
    reset()
    local p = plugin()
    local ProviderProbe = require("koassistant.api.provider_probe")
    local real = ProviderProbe.request
    local calls = 0
    ProviderProbe.request = function(...)
        calls = calls + 1
        if calls == 2 then error("no such step") end
        return real(...)
    end
    local ok, err = pcall(function()
        p:testProvider("custom_stub")
        answer(1, 200, '{"choices":[{"message":{"role":"assistant","content":"pong"}}]}')
    end)
    ProviderProbe.request = real
    TestRunner:assertTrue(ok, "the test goes on: " .. tostring(err))
    TestRunner:assertEqual(#sent, 2, "the second step sent nothing; the third is out")
    TestRunner:assertEqual(probeOf(sent[2]), "tools")
    TestRunner:assertTrue(topText():find("^Testing 3/5: ") ~= nil, topText())
    answer(2, 200, "{}")
    answer(3, 200, "{}")
    answer(4, 200, "{}")
    local second = reports[1].results[2]
    TestRunner:assertEqual(second.ok, false)
    TestRunner:assertTrue(second.detail:find("test error", 1, true) ~= nil and second.detail:find("no such step", 1, true) ~= nil,
        second.detail)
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

TestRunner:test("a list with no reader hands the picker nothing, and a tap keeps nothing", function()
    reset()
    withStore(function()
        local p = plugin()
        p:startFetchModels("custom_stub")
        answer(1, 200, '{"data":[{"id":"alpha","max_tokens":5,"capabilities":{"tools":{"supported":true}}}]}')
        TestRunner:assertEqual(pickers[1].facts, nil, "a server of the reader's own: its list is not read for facts")
        TestRunner:assertFalse(p:keepStatedFacts("custom_stub", nil, { "alpha" }), "nothing to keep")
        TestRunner:assertEqual(ModelOverrides.stated("custom_stub", "alpha"), nil)
    end)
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

TestRunner:test("a pick asks nothing for a listed model, a provider without a reader, or no model", function()
    reset()
    withStore(function()
        local ModelLists = require("koassistant.request.model_lists")
        plugin(OPENROUTER):readStatedFacts("openrouter", ModelLists.openrouter[1])
        plugin(ANTHROPIC):readStatedFacts("anthropic", ModelLists.anthropic[1])
        plugin():readStatedFacts("custom_stub", "stub-model")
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

-- What this lesson does (the reasoning's short lines while a Claude 5.6 model
-- thinks, asked for no more) is test_setting_refusal's; here, that the reader
-- can see it and take it back like the others.
TestRunner:test("Forget refused settings: a model that no longer sends its reasoning's lines while it thinks", function()
    reset()
    withStore(function()
        ModelOverrides.recordLearned("anthropic", "claude-sonnet-5-6", { titles = false })
        plugin(OPENROUTER):showRefusedSettings("anthropic")
        TestRunner:assertTrue(ui:top().text:find(
            "claude-sonnet-5-6\n• Shows its reasoning only once it is done\n\nForget this?", 1, true) ~= nil, ui:top().text)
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

TestRunner:test("the model menu shows the row while there is a lesson, and only then", function()
    -- the row's own lines of buildModelMenu, run on a stand-in menu
    local body = cut("buildModelMenu")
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
