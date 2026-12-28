-- Unit tests for reasoning/thinking request injection and response parsing
-- Tests that reasoning parameters are correctly injected into request bodies
-- and that reasoning content is correctly extracted from responses.
-- No API calls.
--
-- Run: lua tests/run_tests.lua --unit

-- Setup paths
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

    return plugin_dir, tests_dir
end

setupPaths()

-- Load mocks BEFORE any plugin modules
require("mock_koreader")

-- Test framework
local TestRunner = {
    passed = 0,
    failed = 0,
    current_suite = "",
}

function TestRunner:suite(name)
    self.current_suite = name
    print(string.format("\n  [%s]", name))
end

function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("    \226\156\147 %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("    \226\156\151 %s", name))
        print(string.format("      Error: %s", tostring(err)))
    end
end

function TestRunner:assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "Assertion failed", tostring(expected), tostring(actual)))
    end
end

function TestRunner:assertTrue(value, msg)
    if not value then
        error(string.format("%s: expected true", msg or "Assertion failed"))
    end
end

function TestRunner:assertFalse(value, msg)
    if value then
        error(string.format("%s: expected false, got %s", msg or "Assertion failed", tostring(value)))
    end
end

function TestRunner:assertNil(value, msg)
    if value ~= nil then
        error(string.format("%s: expected nil, got %s", msg or "Assertion failed", tostring(value)))
    end
end

function TestRunner:assertNotNil(value, msg)
    if value == nil then
        error(string.format("%s: expected non-nil value", msg or "Assertion failed"))
    end
end

function TestRunner:summary()
    print("")
    print(string.rep("-", 50))
    local total = self.passed + self.failed
    if self.failed == 0 then
        print(string.format("  All %d tests passed!", total))
    else
        print(string.format("  %d/%d tests passed, %d failed", self.passed, total, self.failed))
    end
    return self.failed == 0
end

-- Load modules
local ModelConstraints = require("koassistant.request.model_constraints")
local ResponseParser = require("response_parser")
local _ = require("koassistant.core.gettext")

print("")
print(string.rep("=", 50))
print("  Unit Tests: Reasoning Request Injection & Parsing")
print(string.rep("=", 50))

--------------------------------------------------------------------------------
-- Test: Handler customizeRequestBody() — reasoning parameter injection
--------------------------------------------------------------------------------

TestRunner:suite("DeepSeek thinking injection")

local DeepSeekHandler = require("deepseek")

TestRunner:test("deepseek-v4-pro supports thinking capability", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("deepseek", "deepseek-v4-pro", "thinking"),
        "deepseek-v4-pro should support thinking"
    )
end)

TestRunner:test("deepseek-v4-flash supports thinking capability", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("deepseek", "deepseek-v4-flash", "thinking"),
        "deepseek-v4-flash should support thinking"
    )
end)

TestRunner:test("deepseek non-thinking model is excluded", function()
    TestRunner:assertFalse(
        ModelConstraints.supportsCapability("deepseek", "some-other-model", "thinking"),
        "unknown model should not support thinking"
    )
end)

TestRunner:suite("OpenRouter reasoning injection")

local OpenRouterHandler = require("openrouter")

TestRunner:test("adds reasoning object when config present", function()
    local body = { model = "anthropic/claude-sonnet-4.5", messages = {} }
    local config = {
        api_params = { openrouter_reasoning = { effort = "high" } },
        features = {},
    }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertNotNil(result.reasoning, "reasoning should be set")
    TestRunner:assertEqual(result.reasoning.effort, "high", "effort level")
end)

TestRunner:test("no reasoning object when config absent", function()
    local body = { model = "anthropic/claude-sonnet-4.5", messages = {} }
    local config = { api_params = {}, features = {} }
    local result = OpenRouterHandler:customizeRequestBody(body, config)
    TestRunner:assertNil(result.reasoning, "reasoning should not be set")
end)

TestRunner:suite("OpenCode reasoning injection (probed 2026-09-05)")

local OpencodeHandler = require("opencode")

TestRunner:test("opencode puts the resolved effort on reasoning_effort", function()
    local body = { model = "deepseek-v4-flash", messages = {} }
    local result = OpencodeHandler:customizeRequestBody(body,
        { api_params = { opencode_reasoning = { effort = "low" } }, features = {} })
    TestRunner:assertEqual(result.reasoning_effort, "low", "effort on the wire")
end)

TestRunner:test("opencode: Minimal stance disables deepseek-v4-flash with 'none', cannot disable GLM", function()
    local d = ModelConstraints.resolveReasoning("opencode", "deepseek-v4-flash", { global_stance = "minimal" })
    local params = {}
    ModelConstraints.applyReasoningParams("opencode", params, d)
    TestRunner:assertEqual(params.opencode_reasoning and params.opencode_reasoning.effort, "none",
        "deepseek-v4-flash off = reasoning_effort none")
    local g = ModelConstraints.resolveReasoning("opencode", "glm-5.3-flash", { global_stance = "minimal" })
    local gp = {}
    ModelConstraints.applyReasoningParams("opencode", gp, g)
    TestRunner:assertEqual(gp.opencode_reasoning and gp.opencode_reasoning.effort, "minimal",
        "GLM-5.3 cannot disable: Minimal = its lowest level (minimal since 2026-10-20), never 'none' (rejected upstream)")
    local older = ModelConstraints.resolveReasoning("opencode", "glm-5.2", { global_stance = "minimal" })
    TestRunner:assertEqual(older.effort, "low", "the glm- family entry still gives the older ids low")
end)

TestRunner:test("opencode Zen facts of 2026-10-20: the default, kimi-k3's ladder, the DeepSeek minimal", function()
    local ModelLists = require("koassistant.request.model_lists")
    TestRunner:assertEqual(ModelLists.opencode[1], "deepseek-v4.1-flash",
        "the Zen default is deepseek-v4.1-flash (deepseek-v4-flash is off on a new workspace)")
    TestRunner:assertEqual(ModelLists._retired.opencode_go["deepseek-v4-flash"], "deepseek-v4.1-flash",
        "Go: deepseek-v4-flash left the catalog, retired to v4.1-flash")
    local k = ModelConstraints.getReasoningProfile("opencode", "kimi-k3")
    TestRunner:assertEqual(table.concat(k.options, ","), "low,high,max",
        "kimi-k3 on Zen: low/high/max only (minimal, medium, xhigh refused)")
    local kmax = ModelConstraints.resolveReasoning("opencode", "kimi-k3", { global_stance = "maximum" })
    TestRunner:assertEqual(kmax.effort, "max", "kimi-k3 Maximum = max")
    local d = ModelConstraints.getReasoningProfile("opencode", "deepseek-v4.1-flash")
    TestRunner:assertEqual(d.options[1], "minimal", "deepseek-v4.1-flash takes minimal (2026-10-20)")
end)

TestRunner:test("opencode_go: its own facts (glm-5.3-flash ladder low/high/max, kimi-k3 off = none)", function()
    local g = ModelConstraints.resolveReasoning("opencode_go", "glm-5.3-flash", { global_stance = "minimal" })
    local gp = {}
    ModelConstraints.applyReasoningParams("opencode_go", gp, g)
    TestRunner:assertEqual(gp.opencode_reasoning and gp.opencode_reasoning.effort, "low", "Go GLM flash Minimal = low")
    local m = ModelConstraints.resolveReasoning("opencode_go", "glm-5.3-flash", { global_stance = "maximum" })
    TestRunner:assertEqual(m.effort, "max", "Go GLM flash Maximum = max (medium/xhigh rejected there)")
    local k = ModelConstraints.resolveReasoning("opencode_go", "kimi-k3", { global_stance = "minimal" })
    local kp = {}
    ModelConstraints.applyReasoningParams("opencode_go", kp, k)
    TestRunner:assertEqual(kp.opencode_reasoning and kp.opencode_reasoning.effort, "none", "Go kimi-k3 Minimal = off via none")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("opencode_go", "kimi-k3", "tools"), "kimi-k3 tools granted on Go")
    TestRunner:assertFalse(ModelConstraints.supportsCapability("opencode_go", "kimi-k2.6", "tools"), "kimi-k2.6 NO tools on Go (forced calls rejected)")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("opencode", "qwen3.8-max", "tools"), "qwen3.8-max tools on Zen (forced calls accepted there)")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("opencode_go", "qwen3.8-max", "no_forced_tool_choice"),
        "qwen3.8-max on Go: tools asked with auto (forced calls rejected there, B368)")
    local opt = ModelConstraints.resolveReasoning("opencode_go", "deepseek-v4.1-flash", { global_stance = "maximum" })
    TestRunner:assertEqual(opt.axis, "none", "opt-in unprobed id on Go: axis none")
end)

TestRunner:suite("A2Agent reasoning injection (probed 2026-09-27)")

local A2agentHandler = require("a2agent")

local function a2agentWire(model, stance)
    local d = ModelConstraints.resolveReasoning("a2agent", model, { global_stance = stance })
    local params = {}
    ModelConstraints.applyReasoningParams("a2agent", params, d)
    return A2agentHandler:customizeRequestBody({ model = model, messages = {} },
        { api_params = params, features = {} })
end

TestRunner:test("a2agent: off is thinking disabled, never effort 'none'", function()
    for _idx, model in ipairs({ "deepseek-v4-flash", "deepseek-v4-pro", "kimi-k3", "qwen3.8-flash", "MiniMax-M3" }) do
        local body = a2agentWire(model, "minimal")
        TestRunner:assertEqual(body.thinking and body.thinking.type, "disabled", model .. " Minimal = thinking disabled")
        TestRunner:assertNil(body.reasoning_effort, model .. " off sends no reasoning_effort")
    end
end)

TestRunner:test("a2agent: effort models send the level, GLM cannot turn off", function()
    TestRunner:assertEqual(a2agentWire("qwen3.8-max", "maximum").reasoning_effort, "max", "qwen Maximum = max")
    TestRunner:assertEqual(a2agentWire("glm-5.3-flash", "minimal").reasoning_effort, "low",
        "GLM Minimal = lowest level (every disable is refused upstream)")
    TestRunner:assertNil(a2agentWire("glm-5.3", "minimal").thinking, "GLM never gets thinking disabled")
end)

TestRunner:test("a2agent: binary on sends enabled only where reasoning is not the default", function()
    local flash = a2agentWire("deepseek-v4-flash", "maximum")
    TestRunner:assertNil(flash.thinking, "deepseek-v4-flash reasons by default (recheck 2026-11-06, it was recorded off): Maximum sends nothing")
    TestRunner:assertNil(a2agentWire("MiniMax-M3", "maximum").thinking,
        "MiniMax-M3 on = nothing sent (thinking enabled is refused)")
    TestRunner:assertNil(a2agentWire("deepseek-v4-pro", "maximum").thinking, "deepseek-v4-pro reasons by default")
end)

TestRunner:test("a2agent: unprobed ids send nothing; kimi-k3 temperature forced; qwen tools ask with auto", function()
    local d = ModelConstraints.resolveReasoning("a2agent", "glm-5", { global_stance = "maximum" })
    TestRunner:assertEqual(d.axis, "none", "unprobed id: axis none")
    local params = ModelConstraints.apply("a2agent", "kimi-k3", { temperature = 0.7 })
    TestRunner:assertEqual(params.temperature, 1.0, "kimi-k3 accepts only 0, 0.6 and 1.0")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("a2agent", "qwen3.8-max", "no_forced_tool_choice"),
        "qwen refuses forced tool calls while thinking: gather rounds ask with auto (B368)")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("a2agent", "deepseek-v4-flash", "tools"), "deepseek tools granted")
end)

TestRunner:suite("NanoGPT reasoning injection (measured 2026-12-24)")

local NanogptHandler = require("nanogpt")

local function nanogptWire(model, layers)
    local d = ModelConstraints.resolveReasoning("nanogpt", model, layers)
    local params = {}
    ModelConstraints.applyReasoningParams("nanogpt", params, d)
    local body = NanogptHandler:customizeRequestBody({ model = model, messages = {} },
        { api_params = params, features = {} })
    return body, params
end

TestRunner:test("nanogpt: every listed model's Maximum is max, and nothing is sent unasked", function()
    for _idx, model in ipairs(require("koassistant.request.model_lists").nanogpt) do
        TestRunner:assertEqual(nanogptWire(model, { global_stance = "maximum" }).reasoning_effort, "max",
            model .. ": Maximum")
        local body = nanogptWire(model, { global_stance = "default" })
        TestRunner:assertNil(body.reasoning_effort, model .. ": no level by default")
        TestRunner:assertNil(body.reasoning, model .. ": no switch by default")
    end
end)

TestRunner:test("nanogpt: the models that always think get their lowest level for an off", function()
    for _idx, model in ipairs({ "z-ai/glm-5.3-flash", "z-ai/glm-5.4", "anthropic/claude-sonnet-5.6" }) do
        for _j, layers in ipairs({ { global_stance = "minimal" }, { action_override = { force = "off" } } }) do
            local body = nanogptWire(model, layers)
            TestRunner:assertEqual(body.reasoning_effort, "low", model .. ": the lowest level")
            TestRunner:assertNil(body.reasoning, model .. ": never the switch it ignores")
        end
    end
end)

TestRunner:test("nanogpt: a real off goes out the way each model takes it", function()
    local haiku, params = nanogptWire("anthropic/claude-haiku-5.5", { global_stance = "minimal" })
    TestRunner:assertEqual(haiku.reasoning and haiku.reasoning.enabled, false, "Haiku 5.5: the bare switch")
    TestRunner:assertNil(haiku.reasoning_effort, "Haiku 5.5 refuses none")
    TestRunner:assertFalse(ModelConstraints.reasoningDisplayEnabled(params), "shown as off")
    for _idx, model in ipairs({ "openai/gpt-6.1-terra", "deepseek/deepseek-v4.1-flash-1214" }) do
        local body = nanogptWire(model, { global_stance = "minimal" })
        TestRunner:assertEqual(body.reasoning_effort, "none", model .. ": effort none")
        TestRunner:assertNil(body.reasoning, model .. ": no switch beside it")
    end
end)

TestRunner:test("nanogpt: a level a model lacks goes to the next one below, an unlisted model gets nothing", function()
    TestRunner:assertEqual(nanogptWire("z-ai/glm-5.3-flash",
        { action_override = { force = "on", effort = "medium" } }).reasoning_effort, "low", "GLM has no medium")
    TestRunner:assertEqual(nanogptWire("anthropic/claude-haiku-5.5",
        { action_override = { force = "on", effort = "medium" } }).reasoning_effort, "medium", "Haiku has one")
    local body = nanogptWire("moonshotai/kimi-k3", { global_stance = "maximum" })
    TestRunner:assertNil(body.reasoning_effort, "not measured: no level")
    TestRunner:assertNil(body.reasoning, "not measured: no switch")
end)

TestRunner:test("nanogpt: the listed models look things up; Sonnet 5.6 is asked with auto", function()
    for _idx, model in ipairs(require("koassistant.request.model_lists").nanogpt) do
        TestRunner:assertTrue(ModelConstraints.supportsCapability("nanogpt", model, "tools"), model .. ": tools")
        local built = NanogptHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
            provider = "nanogpt", model = model, api_key = "test-key", system = { text = "sys" },
            api_params = {}, features = { enable_streaming = false },
            tools = { mode = "ANY", specs = { { name = "search_text", description = "Search.",
                parameters = { type = "object", properties = {} } } } } })
        TestRunner:assertEqual(built.body.tool_choice,
            model == "anthropic/claude-sonnet-5.6" and "auto" or "required", model .. ": the gather round")
        -- its docs: such a mark takes the request out of the monthly plan
        TestRunner:assertNil(require("json").encode(built.body):find("cache_control", 1, true),
            model .. ": no cache mark")
    end
end)

TestRunner:test("opencode: an unprobed id sends nothing", function()
    local d = ModelConstraints.resolveReasoning("opencode", "gpt-5.6-luna", { global_stance = "maximum" })
    local params = {}
    ModelConstraints.applyReasoningParams("opencode", params, d)
    TestRunner:assertEqual(params.opencode_reasoning, nil, "no profile = no reasoning params")
end)

TestRunner:suite("Requesty reasoning injection")

local RequestyHandler = require("requesty")

TestRunner:test("adds reasoning object when config present", function()
    local body = { model = "openai/gpt-5.5", messages = {} }
    local config = {
        api_params = { requesty_reasoning = { effort = "high" } },
        features = {},
    }
    local result = RequestyHandler:customizeRequestBody(body, config)
    TestRunner:assertNotNil(result.reasoning, "reasoning should be set")
    TestRunner:assertEqual(result.reasoning.effort, "high", "effort level")
end)

TestRunner:test("no reasoning object when config absent", function()
    local body = { model = "openai/gpt-5.5", messages = {} }
    local config = { api_params = {}, features = {} }
    local result = RequestyHandler:customizeRequestBody(body, config)
    TestRunner:assertNil(result.reasoning, "reasoning should not be set")
end)

TestRunner:suite("Groq reasoning injection")

local GroqHandler = require("groq")

TestRunner:test("adds reasoning_effort for supported model", function()
    local body = { model = "qwen/qwen3-32b", messages = {} }
    local config = { api_params = { groq_reasoning = { effort = "high" } } }
    local result = GroqHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.reasoning_effort, "high", "reasoning_effort")
end)

TestRunner:test("adds include_reasoning for GPT-OSS models", function()
    local body = { model = "openai/gpt-oss-120b", messages = {} }
    local config = { api_params = { groq_reasoning = { effort = "medium" } } }
    local result = GroqHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.reasoning_effort, "medium", "reasoning_effort")
    TestRunner:assertTrue(result.include_reasoning, "include_reasoning for GPT-OSS")
end)

TestRunner:test("no reasoning for unsupported model", function()
    local body = { model = "llama-3.3-70b-versatile", messages = {} }
    local config = { api_params = { groq_reasoning = { effort = "high" } } }
    local result = GroqHandler:customizeRequestBody(body, config)
    TestRunner:assertNil(result.reasoning_effort, "should not add reasoning_effort")
end)

TestRunner:suite("Mistral reasoning injection (B894)")

local MistralHandler = require("mistral")

TestRunner:test("Mistral Large 4: Minimal sends low, Default nothing, Maximum high; Magistral and Medium nothing", function()
    local function wire(model, stance)
        local d = ModelConstraints.resolveReasoning("mistral", model, { global_stance = stance })
        local api_params = {}
        ModelConstraints.applyReasoningParams("mistral", api_params, d)
        local body = MistralHandler:customizeRequestBody({ model = model, messages = {} }, { api_params = api_params })
        return body.reasoning_effort
    end
    for _i, model in ipairs({ "mistral-large-4", "mistral-large-latest" }) do
        TestRunner:assertEqual(wire(model, "minimal"), "low", model .. ": it cannot stop, Minimal is low")
        TestRunner:assertNil(wire(model, "default"), model .. ": Default sends nothing")
        TestRunner:assertEqual(wire(model, "maximum"), "high", model .. ": Maximum is high")
    end
    for _i, model in ipairs({ "magistral-medium-latest", "mistral-medium-latest", "mistral-small-latest" }) do
        TestRunner:assertNil(wire(model, "minimal"), model .. ": no control, nothing sent")
    end
    -- never "none": Mistral refuses it for Large 4
    local prof = ModelConstraints.getReasoningProfile("mistral", "mistral-large-4")
    TestRunner:assertEqual(prof.can_disable, false, "Large 4 cannot be switched off")
end)

TestRunner:test("Mistral: a level on a model without the control is not sent", function()
    local body = MistralHandler:customizeRequestBody({ model = "mistral-small-latest", messages = {} },
        { api_params = { mistral_reasoning = { effort = "low" } } })
    TestRunner:assertNil(body.reasoning_effort, "no reasoning_effort for a model that takes none")
end)

TestRunner:suite("Together reasoning injection")

local TogetherHandler = require("together")

TestRunner:test("adds reasoning_effort for R1", function()
    local body = { model = "deepseek-ai/DeepSeek-V4-Pro", messages = {} }
    local config = { api_params = { together_reasoning = { effort = "low" } } }
    local result = TogetherHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.reasoning_effort, "low", "reasoning_effort")
end)

TestRunner:test("no reasoning for unsupported model", function()
    local body = { model = "meta-llama/Llama-4-Scout", messages = {} }
    local config = { api_params = { together_reasoning = { effort = "high" } } }
    local result = TogetherHandler:customizeRequestBody(body, config)
    TestRunner:assertNil(result.reasoning_effort, "should not add reasoning_effort")
end)

TestRunner:suite("Fireworks reasoning injection")

local FireworksHandler = require("fireworks")

TestRunner:test("adds reasoning_effort for Qwen3", function()
    local body = { model = "accounts/fireworks/models/qwen3p8-max", messages = {} }
    local config = { api_params = { fireworks_reasoning = { effort = "medium" } } }
    local result = FireworksHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.reasoning_effort, "medium", "reasoning_effort")
end)

TestRunner:suite("xAI reasoning injection")

local XAIHandler = require("xai")

TestRunner:test("adds reasoning_effort for grok-4.3", function()
    local body = { model = "grok-4.3", messages = {} }
    local config = { api_params = { xai_reasoning = { effort = "low" } } }
    local result = XAIHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.reasoning_effort, "low", "reasoning_effort")
end)

TestRunner:test("no reasoning for grok-4 (not in capability list)", function()
    local body = { model = "grok-4", messages = {} }
    local config = { api_params = { xai_reasoning = { effort = "high" } } }
    local result = XAIHandler:customizeRequestBody(body, config)
    TestRunner:assertNil(result.reasoning_effort, "should not add reasoning_effort")
end)

TestRunner:suite("Z.AI thinking injection")

local ZaiHandler = require("zai")

TestRunner:test("adds thinking when config present", function()
    local body = { model = "glm-5-turbo", messages = {}, temperature = 0.7 }
    local config = { api_params = { zai_thinking = { type = "enabled" } } }
    local result = ZaiHandler:customizeRequestBody(body, config)
    TestRunner:assertNotNil(result.thinking, "thinking should be set")
    TestRunner:assertEqual(result.thinking.type, "enabled", "thinking type")
end)

TestRunner:test("forces temperature=1.0 when thinking enabled", function()
    local body = { model = "glm-5", messages = {}, temperature = 0.7 }
    local config = { api_params = { zai_thinking = { type = "enabled" } } }
    local result = ZaiHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.temperature, 1.0, "temperature should be forced to 1.0")
end)

TestRunner:test("preserves temperature when thinking disabled", function()
    local body = { model = "glm-4.7-flash", messages = {}, temperature = 0.5 }
    local config = { api_params = { zai_thinking = { type = "disabled" } } }
    local result = ZaiHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.temperature, 0.5, "temperature should be preserved")
end)

TestRunner:test("no thinking when config absent", function()
    local body = { model = "glm-5-turbo", messages = {}, temperature = 0.7 }
    local config = { api_params = {} }
    local result = ZaiHandler:customizeRequestBody(body, config)
    TestRunner:assertNil(result.thinking, "thinking should not be set")
    TestRunner:assertEqual(result.temperature, 0.7, "temperature unchanged")
end)

TestRunner:test("forces temp=1.0 even from high temperature", function()
    local body = { model = "glm-4.7", messages = {}, temperature = 1.8 }
    local config = { api_params = { zai_thinking = { type = "enabled" } } }
    local result = ZaiHandler:customizeRequestBody(body, config)
    TestRunner:assertEqual(result.temperature, 1.0, "should override any temperature to 1.0")
end)

TestRunner:suite("Perplexity reasoning injection")

local PerplexityHandler = require("perplexity")

-- Agent API (B078): a resolver effort rides a typed preset as reasoning.effort;
-- the retired Sonar reasoning ids that carry the profiles land on Sonar
local function perplexityBody(model, api_params, features)
    return PerplexityHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        model = model, api_key = "k", api_params = api_params or {}, features = features or {},
    }).body
end

TestRunner:test("a resolver effort rides a typed preset as reasoning.effort", function()
    local body = perplexityBody("low", { perplexity_reasoning = { effort = "high" } })
    TestRunner:assertEqual(body.preset, "low", "typed preset")
    TestRunner:assertEqual(body.reasoning and body.reasoning.effort, "high", "reasoning.effort")
    TestRunner:assertNil(body.reasoning_effort, "no chat-wire reasoning_effort")
end)

TestRunner:test("a retired reasoning id lands on Sonar, which gets no effort", function()
    local body = perplexityBody("sonar-reasoning-pro", { perplexity_reasoning = { effort = "high" } })
    TestRunner:assertEqual(body.model, "perplexity/sonar", "retired id mapped")
    TestRunner:assertNil(body.reasoning, "Sonar does not reason; the preset keeps its own effort")
end)

TestRunner:test("no effort sent without a resolver decision", function()
    TestRunner:assertNil(perplexityBody("fast").reasoning, "preset keeps its tuned effort")
end)

TestRunner:test("no effort on the web-off Sonar model", function()
    local body = perplexityBody("sonar-reasoning-pro", { perplexity_reasoning = { effort = "high" } },
        { enable_web_search = false })
    TestRunner:assertEqual(body.model, "perplexity/sonar", "web off goes to the direct model")
    TestRunner:assertNil(body.reasoning, "a direct model gets no preset effort")
end)

--------------------------------------------------------------------------------
-- Test: Response Parser — reasoning extraction
--------------------------------------------------------------------------------

TestRunner:suite("Response Parser: Mistral structured content")

TestRunner:test("extracts thinking from structured content blocks", function()
    local response = {
        choices = { {
            message = {
                content = {
                    { type = "thinking", thinking = { { type = "text", text = "Let me think..." } } },
                    { type = "text", text = "The answer is 42." },
                },
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "mistral")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertEqual(content, "The answer is 42.", "content")
    TestRunner:assertEqual(reasoning, "Let me think...", "reasoning")
end)

-- A gateway hands the answer on as it came (B1034: OpenCode Zen's Mistral Large 4,
-- 2026-12-23). The shared parser serves OpenCode, the community set and the reader's
-- own servers.
TestRunner:test("the shared parser reads an answer in parts too", function()
    local function answer(content, more)
        local message = more or {}
        message.content = content
        return { choices = { { finish_reason = "stop", message = message } } }
    end
    local parts = {
        { type = "thinking", thinking = { { type = "text", text = "One." }, { type = "text", text = "Two." } } },
        { type = "text", text = "The answer" }, { type = "text", text = "is 42." },
    }
    for _i, parser in ipairs({ "openai", "mistral" }) do
        local ok, content, reasoning = ResponseParser:parseResponse(answer(parts), parser)
        TestRunner:assertTrue(ok, parser .. " succeeds")
        TestRunner:assertEqual(content, "The answer\nis 42.", parser .. ": every part of the text")
        TestRunner:assertEqual(reasoning, "One.\nTwo.", parser .. ": what it thought")
        ok, content = ResponseParser:parseResponse(answer({ { type = "text", text = "Plain." }, "odd", { type = "text" } }), parser)
        TestRunner:assertTrue(ok, parser .. " succeeds")
        TestRunner:assertEqual(content, "Plain.", parser .. ": what is no text is passed over")
    end
    local ok, content, reasoning = ResponseParser:parseResponse(answer(parts, { reasoning_content = "Said apart." }), "openai")
    TestRunner:assertTrue(ok, "succeeds")
    TestRunner:assertEqual(content, "The answer\nis 42.", "the text")
    TestRunner:assertEqual(reasoning, "Said apart.", "a field of its own comes first")
    -- cut short: the notice stands under a list's text as under any other
    local cut = answer(parts)
    cut.choices[1].finish_reason = "length"
    ok, content = ResponseParser:parseResponse(cut, "openai")
    TestRunner:assertTrue(ok and ResponseParser.isIncomplete(content), "a cut answer says so")
end)

TestRunner:test("handles string content (non-Magistral)", function()
    local response = {
        choices = { {
            message = { content = "Simple response." },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "mistral")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertEqual(content, "Simple response.", "content")
    TestRunner:assertNil(reasoning, "no reasoning for non-Magistral")
end)

TestRunner:suite("Response Parser: OpenRouter reasoning")

TestRunner:test("extracts message.reasoning field", function()
    local response = {
        choices = { {
            message = {
                content = "The answer.",
                reasoning = "I thought about this carefully.",
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "openrouter")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertEqual(content, "The answer.", "content")
    TestRunner:assertEqual(reasoning, "I thought about this carefully.", "reasoning")
end)

TestRunner:test("nil reasoning when not present", function()
    local response = {
        choices = { {
            message = { content = "No reasoning." },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "openrouter")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertNil(reasoning, "no reasoning")
end)

TestRunner:suite("Response Parser: xAI reasoning_content")

TestRunner:test("extracts reasoning_content from grok-4.3", function()
    local response = {
        choices = { {
            message = {
                content = "Result.",
                reasoning_content = "Mini reasoning.",
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "xai")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertEqual(content, "Result.", "content")
    TestRunner:assertEqual(reasoning, "Mini reasoning.", "reasoning")
end)

TestRunner:suite("Response Parser: Passive reasoning_content extraction")

TestRunner:test("Qwen extracts reasoning_content", function()
    local response = {
        choices = { {
            message = {
                content = "Qwen answer.",
                reasoning_content = "Qwen thinking.",
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "qwen")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertEqual(reasoning, "Qwen thinking.", "reasoning")
end)

TestRunner:test("Kimi extracts reasoning_content", function()
    local response = {
        choices = { {
            message = {
                content = "Kimi answer.",
                reasoning_content = "Kimi thinking.",
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "kimi")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertEqual(reasoning, "Kimi thinking.", "reasoning")
end)

TestRunner:test("Doubao extracts reasoning_content", function()
    local response = {
        choices = { {
            message = {
                content = "Doubao answer.",
                reasoning_content = "Doubao thinking.",
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "doubao")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertEqual(reasoning, "Doubao thinking.", "reasoning")
end)

TestRunner:test("Qwen returns nil reasoning when not present", function()
    local response = {
        choices = { {
            message = { content = "Simple answer." },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "qwen")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertNil(reasoning, "no reasoning")
end)

TestRunner:suite("Response Parser: Think tag extraction")

TestRunner:test("Groq extracts <think> tags from R1 responses", function()
    local response = {
        choices = { {
            message = {
                content = "<think>Reasoning here.</think>The actual answer.",
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "groq")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertEqual(content, "The actual answer.", "content after tag removal")
    TestRunner:assertEqual(reasoning, "Reasoning here.", "extracted reasoning")
end)

TestRunner:test("Together extracts <think> tags", function()
    local response = {
        choices = { {
            message = {
                content = "<think>Deep thought.</think>Answer.",
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "together")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertNotNil(reasoning, "should extract reasoning")
end)

TestRunner:test("Fireworks extracts <think> tags", function()
    local response = {
        choices = { {
            message = {
                content = "<Think>Thinking process.</Think>Response text.",
            },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "fireworks")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertNotNil(reasoning, "should extract reasoning")
end)

TestRunner:test("SambaNova's thinking: its own field, and <think> tags", function()
    local key = require("koassistant.api.sambanova"):getResponseParserKey()
    for _idx, message in ipairs({ { content = "<think>Some thinking.</think>Final output." },
            { content = "Final output.", reasoning = "Some thinking." } }) do
        local ok, content, reasoning = ResponseParser:parseResponse({ choices = { { message = message } } }, key)
        TestRunner:assertTrue(ok, "should succeed")
        TestRunner:assertEqual(content, "Final output.")
        TestRunner:assertEqual(reasoning, "Some thinking.")
    end
end)

TestRunner:test("Perplexity extracts <think> tags a direct model writes", function()
    local response = {
        status = "completed",
        output = { {
            type = "message", role = "assistant", status = "completed",
            content = { { type = "output_text", text = "<think>Sonar reasoning.</think>Web-grounded answer." } },
        } },
    }
    local ok, content, reasoning = ResponseParser:parseResponse(response, "perplexity")
    TestRunner:assertTrue(ok, "should succeed")
    TestRunner:assertNotNil(reasoning, "should extract reasoning")
    TestRunner:assertTrue(content:find("Web%-grounded"), "content should remain")
end)

--------------------------------------------------------------------------------
-- Test: Model capability checks
--------------------------------------------------------------------------------

TestRunner:suite("Model capability checks for new providers")

-- Verify all new capability entries resolve correctly
local capability_checks = {
    { "deepseek", "deepseek-v4-flash", "thinking", true },
    { "deepseek", "deepseek-v4-pro", "thinking", true },
    { "groq", "openai/gpt-oss-120b", "reasoning", true },
    { "groq", "qwen/qwen3-32b", "reasoning", true },
    { "groq", "llama-3.3-70b", "reasoning", false },
    { "together", "deepseek-ai/DeepSeek-V4-Pro", "reasoning", true },
    { "together", "Qwen/Qwen3-235B-A22B", "reasoning", true },
    { "together", "Qwen/Qwen3.5-397B-A17B", "reasoning", true },
    { "together", "meta-llama/Llama-4-Maverick", "reasoning", false },
    { "fireworks", "accounts/fireworks/models/deepseek-v4p1-flash", "reasoning", true },
    { "fireworks", "accounts/fireworks/models/llama-v3p3-70b", "reasoning", false },
    { "xai", "grok-4.3", "reasoning", true },
    { "xai", "grok-4.20-0309-reasoning", "reasoning", false },   -- refuses reasoningEffort (2026-09-29)
    { "xai", "grok-4.20-0309-non-reasoning", "reasoning", false },
    { "perplexity", "sonar-reasoning-pro", "reasoning", true },
    { "perplexity", "sonar-deep-research", "reasoning", true },
    { "perplexity", "sonar", "reasoning", false },
    { "perplexity", "sonar-pro", "reasoning", false },
    { "mistral", "magistral-medium", "thinking", true },
    { "mistral", "magistral-small", "thinking", true },
    { "mistral", "mistral-large-latest", "thinking", true },   -- an alias of Large 4 (Mistral's list, 2026-12-08)
    { "mistral", "mistral-large-4", "reasoning", true },       -- reasoning_effort low..high (B894, 2026-12-16)
    { "mistral", "mistral-large-latest", "reasoning", true },
    { "mistral", "magistral-medium", "reasoning", false },     -- no control
    { "mistral", "mistral-medium-latest", "thinking", false },
    -- Z.AI thinking capabilities
    { "zai", "glm-5.1", "thinking", true },
    { "zai", "glm-5-turbo", "thinking", true },
    { "zai", "glm-5", "thinking", true },
    { "zai", "glm-4.7", "thinking", true },
    { "zai", "glm-4.7-flash", "thinking", true },
    { "zai", "glm-4-plus", "thinking", false },
}

for _idx, check in ipairs(capability_checks) do
    local provider, model, cap, expected = check[1], check[2], check[3], check[4]
    TestRunner:test(string.format("%s/%s supports %s = %s", provider, model, cap, tostring(expected)), function()
        local result = ModelConstraints.supportsCapability(provider, model, cap)
        if expected then
            TestRunner:assertTrue(result, "should support capability")
        else
            TestRunner:assertFalse(result, "should not support capability")
        end
    end)
end

--------------------------------------------------------------------------------
-- Test: Reasoning defaults
--------------------------------------------------------------------------------

TestRunner:suite("Reasoning defaults for new providers")

TestRunner:test("OpenRouter defaults to high effort", function()
    TestRunner:assertEqual(ModelConstraints.reasoning_defaults.openrouter.effort, "high", "default effort")
end)

TestRunner:test("xAI has low/medium/high effort options", function()
    local opts = ModelConstraints.reasoning_defaults.xai.effort_options
    TestRunner:assertEqual(#opts, 3, "should have 3 options")
    TestRunner:assertEqual(opts[1], "low", "first option")
    TestRunner:assertEqual(opts[2], "medium", "second option")
    TestRunner:assertEqual(opts[3], "high", "third option")
end)

TestRunner:test("all effort providers default to high", function()
    local providers = { "openrouter", "requesty", "groq", "together", "fireworks", "perplexity", "opencode", "opencode_go", "a2agent", "nanogpt" }
    for _idx, p in ipairs(providers) do
        TestRunner:assertEqual(ModelConstraints.reasoning_defaults[p].effort, "high",
            p .. " should default to high")
    end
end)

--------------------------------------------------------------------------------
-- Test: Provider categorization (always-on vs toggleable)
--------------------------------------------------------------------------------

TestRunner:suite("Provider reasoning categories")

-- Always-on models should have reasoning capability but NOT be in reasoning_gated
TestRunner:test("OpenAI gpt-5.5 is reasoning-capable but not gated (category)", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("openai", "gpt-5.5", "reasoning"),
        "gpt-5.5 should have reasoning capability"
    )
    TestRunner:assertFalse(
        ModelConstraints.supportsCapability("openai", "gpt-5.5", "reasoning_gated"),
        "gpt-5.5 should NOT be gated"
    )
end)

TestRunner:test("OpenAI gpt-5.4-nano is reasoning-capable and gated", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("openai", "gpt-5.4-nano", "reasoning"),
        "gpt-5.4-nano should have reasoning capability"
    )
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("openai", "gpt-5.4-nano", "reasoning_gated"),
        "gpt-5.4-nano should be gated"
    )
end)

TestRunner:test("OpenAI gpt-5.5 is reasoning-capable but not gated", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("openai", "gpt-5.5", "reasoning"),
        "gpt-5.5 should have reasoning capability"
    )
    TestRunner:assertFalse(
        ModelConstraints.supportsCapability("openai", "gpt-5.5", "reasoning_gated"),
        "gpt-5.5 should NOT be gated (reasons by default)"
    )
end)

TestRunner:test("OpenAI gpt-5.4 IS gated (toggleable)", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("openai", "gpt-5.4", "reasoning_gated"),
        "gpt-5.4 should be gated"
    )
end)

TestRunner:test("xAI grok-4.3 is always-on reasoning", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("xai", "grok-4.3", "reasoning"),
        "grok-4.3 should have reasoning"
    )
end)

TestRunner:test("Perplexity sonar-reasoning-pro is always-on reasoning", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("perplexity", "sonar-reasoning-pro", "reasoning"),
        "sonar-reasoning-pro should have reasoning"
    )
end)

TestRunner:test("Mistral magistral has thinking but is always-on (no toggle)", function()
    TestRunner:assertTrue(
        ModelConstraints.supportsCapability("mistral", "magistral-medium", "thinking"),
        "magistral should have thinking capability"
    )
end)

--------------------------------------------------------------------------------
-- Test: Reasoning RESOLVER (resolveReasoning / applyReasoningParams / parseActionReasoning)
--------------------------------------------------------------------------------

TestRunner:suite("Reasoning profiles")

TestRunner:test("getReasoningProfile returns matching profile for known model", function()
    local p = ModelConstraints.getReasoningProfile("deepseek", "deepseek-v4-pro")
    TestRunner:assertEqual(p.axis, "binary", "deepseek axis")
    TestRunner:assertEqual(p.default_state, "on", "deepseek default on")
end)

TestRunner:test("getReasoningProfile prefix-matches dated model ids", function()
    local p = ModelConstraints.getReasoningProfile("anthropic", "claude-opus-4-8-20260115")
    TestRunner:assertEqual(p.axis, "adaptive_effort", "opus axis via prefix")
    TestRunner:assertTrue(p.needs_no_sampling, "opus needs_no_sampling")
end)

TestRunner:test("getReasoningProfile returns passthrough (none) for unknown model", function()
    local p = ModelConstraints.getReasoningProfile("openai", "totally-unknown-model")
    TestRunner:assertEqual(p.axis, "none", "unknown -> none")
    TestRunner:assertFalse(p.can_disable, "unknown not disableable")
end)

TestRunner:test("OpenRouter universal profile matches any model", function()
    local p = ModelConstraints.getReasoningProfile("openrouter", "anthropic/claude-sonnet-4.5")
    TestRunner:assertEqual(p.axis, "effort", "openrouter axis")
end)

TestRunner:suite("resolveReasoning: global stance")

TestRunner:test("Minimal turns DeepSeek V4 OFF (explicit disable, not send_nothing)", function()
    local d = ModelConstraints.resolveReasoning("deepseek", "deepseek-v4-pro", { global_stance = "minimal" })
    TestRunner:assertEqual(d.mode, "off", "mode off")
    TestRunner:assertFalse(d.send_nothing, "must emit explicit disable")
    local params = {}
    ModelConstraints.applyReasoningParams("deepseek", params, d)
    TestRunner:assertNotNil(params.deepseek_thinking, "deepseek_thinking set")
    TestRunner:assertEqual(params.deepseek_thinking.type, "disabled", "type disabled")
end)

TestRunner:test("Default stance leaves DeepSeek natural (send_nothing, no param)", function()
    local d = ModelConstraints.resolveReasoning("deepseek", "deepseek-v4-pro", { global_stance = "default" })
    TestRunner:assertTrue(d.send_nothing, "send_nothing")
    local params = {}
    ModelConstraints.applyReasoningParams("deepseek", params, d)
    TestRunner:assertNil(params.deepseek_thinking, "no thinking param -> model default")
end)

TestRunner:test("Maximum on Opus 4.8 -> max effort, needs_no_sampling", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-opus-4-8", { global_stance = "maximum" })
    TestRunner:assertEqual(d.mode, "on", "on")
    TestRunner:assertEqual(d.effort, "max", "max effort")
    TestRunner:assertTrue(d.needs_no_sampling, "needs_no_sampling")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertEqual(params.thinking.type, "adaptive", "adaptive thinking")
    TestRunner:assertEqual(params.output_config.effort, "max", "output_config effort")
end)

TestRunner:test("Maximum on Sonnet 4.6 -> max effort, needs_temp_1", function()
    -- max is accepted (a hand request 2026-12-22); the row stopped at high until then
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-4-6", { global_stance = "maximum" })
    TestRunner:assertEqual(d.effort, "max", "max effort")
    TestRunner:assertTrue(d.needs_temp_1, "needs_temp_1")
    TestRunner:assertFalse(d.needs_no_sampling, "sonnet keeps sampling params")
end)

TestRunner:test("Maximum on Sonnet 5 -> max effort, needs_no_sampling (NOT needs_temp_1)", function()
    -- Sonnet 5 is a Sonnet that behaves like Opus 4.7/4.8 for sampling: rejects
    -- temperature/top_p/top_k (needs_no_sampling), and supports the full effort ladder
    -- incl. xhigh/max. It must NOT set needs_temp_1 (unlike Sonnet 4.6).
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5", { global_stance = "maximum" })
    TestRunner:assertEqual(d.mode, "on", "on")
    TestRunner:assertEqual(d.effort, "max", "max effort supported on Sonnet 5")
    TestRunner:assertTrue(d.needs_no_sampling, "needs_no_sampling")
    TestRunner:assertFalse(d.needs_temp_1, "must NOT force temp=1.0 (sampling is stripped)")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertEqual(params.thinking.type, "adaptive", "adaptive thinking")
    TestRunner:assertEqual(params.output_config.effort, "max", "output_config effort")
end)

TestRunner:test("Default stance on Sonnet 5 -> send_nothing but natural state is ON", function()
    -- Unlike the Opus family (default off), Sonnet 5's API default is adaptive-ON.
    -- Default stance still sends nothing (model runs its own default), but the reported
    -- mode is "on" so the UI truthfully shows it thinks by default.
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5", { global_stance = "default" })
    TestRunner:assertTrue(d.send_nothing, "default stance emits nothing")
    TestRunner:assertEqual(d.mode, "on", "natural state reported as on")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertNil(params.thinking, "send_nothing -> no thinking param emitted")
end)

TestRunner:test("Minimal on Sonnet 5 -> explicit disable param (not omission)", function()
    -- Because Sonnet 5 thinks by default, an off decision must emit thinking={type=disabled},
    -- NOT rely on omission (which would still think). Distinct from the Opus family.
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5", { global_stance = "minimal" })
    TestRunner:assertEqual(d.mode, "off", "minimal disables")
    TestRunner:assertFalse(d.send_nothing, "must emit an explicit disable")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertNotNil(params.thinking, "explicit disable param emitted")
    TestRunner:assertEqual(params.thinking.type, "disabled", "thinking type disabled")
end)

TestRunner:test("Opus 5 mirrors Sonnet 5 shape (probed 2026-07-25)", function()
    -- Adaptive ON at API default, disable accepted, rejects sampling, ladder to max,
    -- 128K output cap. Verified live: temperature 400s ("deprecated for this model"),
    -- bare request returns a thinking block, thinking=disabled returns 200.
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-opus-5", { global_stance = "maximum" })
    TestRunner:assertEqual(d.mode, "on", "on")
    TestRunner:assertEqual(d.effort, "max", "max effort supported")
    TestRunner:assertTrue(d.needs_no_sampling, "needs_no_sampling")
    TestRunner:assertFalse(d.needs_temp_1, "must NOT force temp=1.0 (sampling is stripped)")

    d = ModelConstraints.resolveReasoning("anthropic", "claude-opus-5", { global_stance = "default" })
    TestRunner:assertTrue(d.send_nothing, "default stance emits nothing")
    TestRunner:assertEqual(d.mode, "on", "natural state reported as on (thinks by default)")

    d = ModelConstraints.resolveReasoning("anthropic", "claude-opus-5", { global_stance = "minimal" })
    TestRunner:assertEqual(d.mode, "off", "minimal disables (unlike Fable 5)")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertEqual(params.thinking.type, "disabled", "explicit disable (default-on model)")

    TestRunner:assertTrue(ModelConstraints.supportsCapability("anthropic", "claude-opus-5", "adaptive_thinking"),
        "adaptive_thinking capability")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("anthropic", "claude-opus-5", "tools"),
        "tools via claude family entry")
    TestRunner:assertFalse(ModelConstraints.supportsCapability("anthropic", "claude-opus-5", "extended_thinking"),
        "budget mode rejected by the API")
    TestRunner:assertEqual(ModelConstraints.clampMaxTokens("anthropic", "claude-opus-5", 200000), 128000,
        "128K output ceiling")
end)

TestRunner:test("OpenRouter tools families (model_audit findings 2026-07-25)", function()
    -- Every curated-array id whose endpoints report `tools` in supported_parameters
    -- (verified live via the marketplace cross-check) must resolve tools=true.
    for _i, id in ipairs({
        "deepseek/deepseek-v4-pro", "deepseek/deepseek-v4-flash",
        "x-ai/grok-4.3", "x-ai/grok-4.20", "meta-llama/llama-3.3-70b-instruct",
        "mistralai/mistral-large-2512", "mistralai/mistral-medium-3.1",
        "qwen/qwen3-max", "qwen/qwen3-235b-a22b",
        "moonshotai/kimi-k2-thinking", "minimax/minimax-m2.1",
    }) do
        TestRunner:assertTrue(ModelConstraints.supportsCapability("openrouter", id, "tools"),
            "tools granted: " .. id)
    end
    -- Generation-scoped prefixes: older siblings / toolless backends stay ungranted
    TestRunner:assertFalse(ModelConstraints.supportsCapability("openrouter", "deepseek/deepseek-r1", "tools"),
        "deepseek-r1 outside the v4 prefix")
    TestRunner:assertFalse(ModelConstraints.supportsCapability("openrouter", "perplexity/sonar-pro", "tools"),
        "sonar backends have no tools")
end)

TestRunner:test("Sonar split: only sonar-reasoning reasons on openrouter/requesty", function()
    -- The old whole-vendor "perplexity/" prefix wrongly gave sonar-pro a reasoning
    -- dial (endpoints report no `reasoning`; caught by model_audit 2026-07-25).
    for _i, provider in ipairs({ "openrouter", "requesty" }) do
        TestRunner:assertEqual(
            ModelConstraints.getReasoningProfile(provider, "perplexity/sonar-reasoning-pro").axis,
            "effort", provider .. ": sonar-reasoning-pro keeps the effort dial")
        TestRunner:assertEqual(
            ModelConstraints.getReasoningProfile(provider, "perplexity/sonar-pro").axis,
            "none", provider .. ": sonar-pro gets no reasoning dial")
        TestRunner:assertEqual(
            ModelConstraints.getReasoningProfile(provider, "perplexity/sonar").axis,
            "none", provider .. ": sonar gets no reasoning dial")
        local d = ModelConstraints.resolveReasoning(provider, "perplexity/sonar-pro",
            { global_stance = "maximum" })
        TestRunner:assertTrue(d.send_nothing, provider .. ": sonar-pro emits nothing even on maximum")
    end
end)

TestRunner:test("Gemini flash-lite gated off by default (probed 2026-07-25)", function()
    -- Bare math prompt: thoughtsTokenCount=0 on both lites vs 729 on 3.5-flash.
    for _i, id in ipairs({ "gemini-3.5-flash-lite", "gemini-3.1-flash-lite" }) do
        local p = ModelConstraints.getReasoningProfile("gemini", id)
        TestRunner:assertEqual(p.default_state, "off", id .. ": default off")
        local d = ModelConstraints.resolveReasoning("gemini", id, { global_stance = "minimal" })
        TestRunner:assertEqual(d.mode, "off", id .. ": minimal -> off")
        local params = {}
        ModelConstraints.applyReasoningParams("gemini", params, d)
        TestRunner:assertNil(params.thinking_level, id .. ": off emits no thinkingLevel")
        d = ModelConstraints.resolveReasoning("gemini", id, { global_stance = "maximum" })
        TestRunner:assertEqual(d.effort, "high", id .. ": maximum -> high")
    end
    TestRunner:assertEqual(
        ModelConstraints.getReasoningProfile("gemini", "gemini-3.5-flash").default_state,
        "on", "3.5-flash itself still thinks by default")
end)

TestRunner:test("Minimal on Gemini 2.5 -> thinking_budget 0", function()
    local d = ModelConstraints.resolveReasoning("gemini", "gemini-2.5-flash", { global_stance = "minimal" })
    TestRunner:assertEqual(d.mode, "off", "off")
    local params = {}
    ModelConstraints.applyReasoningParams("gemini", params, d)
    TestRunner:assertEqual(params.thinking_budget, 0, "explicit budget 0")
end)

TestRunner:test("Maximum on Gemini 2.5 -> max budget", function()
    local d = ModelConstraints.resolveReasoning("gemini", "gemini-2.5-flash", { global_stance = "maximum" })
    TestRunner:assertEqual(d.budget, 24576, "max budget value")
    local params = {}
    ModelConstraints.applyReasoningParams("gemini", params, d)
    TestRunner:assertEqual(params.thinking_budget, 24576, "thinking_budget applied")
end)

TestRunner:test("Minimal on Gemini 3 flash -> minimal level (can't disable)", function()
    local d = ModelConstraints.resolveReasoning("gemini", "gemini-3.5-flash", { global_stance = "minimal" })
    TestRunner:assertEqual(d.mode, "on", "still on")
    TestRunner:assertEqual(d.effort, "minimal", "minimal level")
    local params = {}
    ModelConstraints.applyReasoningParams("gemini", params, d)
    TestRunner:assertEqual(params.thinking_level, "minimal", "thinkingLevel minimal")
end)

TestRunner:suite("resolveReasoning: can't-disable clamping")

TestRunner:test("Perplexity Minimal cannot disable -> on at lowest effort", function()
    local d = ModelConstraints.resolveReasoning("perplexity", "sonar-reasoning-pro", { global_stance = "minimal" })
    TestRunner:assertEqual(d.mode, "on", "clamped on")
    TestRunner:assertEqual(d.effort, "low", "lowest effort")
end)

TestRunner:test("Perplexity action force-off cannot truly disable -> on at lowest", function()
    local d = ModelConstraints.resolveReasoning("perplexity", "sonar-reasoning-pro", {
        global_stance = "default",
        action_override = { force = "off" },
    })
    TestRunner:assertEqual(d.mode, "on", "force-off clamped to on")
    TestRunner:assertEqual(d.effort, "low", "lowest effort")
end)

TestRunner:test("Mistral Magistral: axis none, send_nothing, emits nothing", function()
    local d = ModelConstraints.resolveReasoning("mistral", "magistral-medium", { global_stance = "maximum" })
    TestRunner:assertEqual(d.axis, "none", "axis none")
    TestRunner:assertTrue(d.send_nothing, "send_nothing")
    local params = {}
    ModelConstraints.applyReasoningParams("mistral", params, d)
    TestRunner:assertNil(next(params), "no params emitted")
end)

TestRunner:suite("resolveReasoning: precedence layering")

TestRunner:test("model_pref beats stance", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-opus-4-8", {
        global_stance = "maximum",            -- would be max
        model_pref = { effort = "medium" },   -- wins
    })
    TestRunner:assertEqual(d.effort, "medium", "model_pref wins over stance")
end)

TestRunner:test("stance applies when no model_pref", function()
    local d = ModelConstraints.resolveReasoning("deepseek", "deepseek-v4-pro", {
        global_stance = "minimal",
    })
    TestRunner:assertEqual(d.mode, "off", "minimal stance off when no model pref")
end)

TestRunner:test("action force-off beats global Maximum on Opus", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-opus-4-8", {
        global_stance = "maximum",
        model_pref = { state = "on", effort = "high" },
        action_override = { force = "off" },
    })
    TestRunner:assertEqual(d.mode, "off", "action force-off wins over everything")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertNil(params.thinking, "no thinking param when off")
end)

TestRunner:test("action force-on at effort beats global Minimal", function()
    local d = ModelConstraints.resolveReasoning("openai", "gpt-5.4", {
        global_stance = "minimal",
        action_override = { force = "on", effort = "high" },
    })
    TestRunner:assertEqual(d.mode, "on", "forced on")
    TestRunner:assertEqual(d.effort, "high", "forced effort")
end)

TestRunner:suite("resolveReasoning: 'Model API default' sentinel ({state='default'})")

TestRunner:test("sentinel suppresses Maximum stance (send_nothing, no params)", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5", {
        global_stance = "maximum",
        model_pref = { state = "default" },
    })
    TestRunner:assertTrue(d.send_nothing, "sentinel -> send_nothing despite Maximum stance")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertNil(params.thinking, "no thinking param")
    TestRunner:assertNil(params.output_config, "no output_config")
end)

TestRunner:test("sentinel suppresses Minimal stance on binary axis (no disable param)", function()
    local d = ModelConstraints.resolveReasoning("deepseek", "deepseek-v4-pro", {
        global_stance = "minimal",           -- would emit an explicit disable
        model_pref = { state = "default" },  -- sentinel: emit nothing instead
    })
    TestRunner:assertTrue(d.send_nothing, "send_nothing")
    local params = {}
    ModelConstraints.applyReasoningParams("deepseek", params, d)
    TestRunner:assertNil(next(params), "no params emitted")
end)

TestRunner:test("sentinel on budget axis emits nothing", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-haiku-4-5", {
        global_stance = "maximum",
        model_pref = { state = "default" },
    })
    TestRunner:assertTrue(d.send_nothing, "send_nothing on budget axis")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertNil(params.thinking, "no thinking param")
end)

TestRunner:test("sentinel reports the model's natural state as mode", function()
    -- Sonnet 5 default_state=on, Haiku 4.5 default_state=off: mode mirrors reality
    local d5 = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5", {
        global_stance = "minimal", model_pref = { state = "default" },
    })
    TestRunner:assertEqual(d5.mode, "on", "sonnet-5 naturally on")
    local dh = ModelConstraints.resolveReasoning("anthropic", "claude-haiku-4-5", {
        global_stance = "maximum", model_pref = { state = "default" },
    })
    TestRunner:assertEqual(dh.mode, "off", "haiku naturally off")
end)

TestRunner:test("action override still beats the sentinel", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5", {
        global_stance = "default",
        model_pref = { state = "default" },
        action_override = { force = "on", effort = "max" },
    })
    TestRunner:assertFalse(d.send_nothing, "action override wins")
    TestRunner:assertEqual(d.effort, "max", "forced effort applied")
end)

TestRunner:test("summaryLabel for sentinel says Model default", function()
    local ReasoningPrefs = require("koassistant.request.reasoning_prefs")
    local f = { reasoning_prefs = { stance = "maximum", models = {
        ["deepseek/deepseek-v4-pro"] = { state = "default" },
    } } }
    TestRunner:assertEqual(ReasoningPrefs.summaryLabel(f, "deepseek", "deepseek-v4-pro"),
        _("Default"), "sentinel label")
end)

TestRunner:suite("parseActionReasoning")

TestRunner:test("string 'off' -> force off", function()
    local o = ModelConstraints.parseActionReasoning({ reasoning_config = "off" }, "anthropic")
    TestRunner:assertEqual(o.force, "off", "force off")
end)

TestRunner:test("{ default = 'off' } -> force off (regression: latent bug)", function()
    local o = ModelConstraints.parseActionReasoning({ reasoning_config = { default = "off" } }, "deepseek")
    TestRunner:assertNotNil(o, "should not be nil")
    TestRunner:assertEqual(o.force, "off", "default off honoured")
    -- end-to-end: suggest_from_library-style action now actually disables DeepSeek
    local d = ModelConstraints.resolveReasoning("deepseek", "deepseek-v4-pro", {
        global_stance = "maximum", action_override = o,
    })
    TestRunner:assertEqual(d.mode, "off", "resolves to off")
end)

TestRunner:test("per-provider entry overrides default", function()
    local rc = { default = "off", anthropic = { effort = "high" } }
    local a = ModelConstraints.parseActionReasoning({ reasoning_config = rc }, "anthropic")
    TestRunner:assertEqual(a.force, "on", "anthropic forced on")
    TestRunner:assertEqual(a.effort, "high", "effort high")
    local g = ModelConstraints.parseActionReasoning({ reasoning_config = rc }, "gemini")
    TestRunner:assertEqual(g.force, "off", "gemini falls to default off")
end)

TestRunner:test("gemini 'level' maps to effort", function()
    local o = ModelConstraints.parseActionReasoning({ reasoning_config = { gemini = { level = "low" } } }, "gemini")
    TestRunner:assertEqual(o.force, "on", "on")
    TestRunner:assertEqual(o.effort, "low", "level -> effort")
end)

-- One level for every provider, as an action's page stores it: each listed
-- model with levels gets one of its OWN (the wanted one, or the nearest below),
-- a model that only thinks or not thinks, and one without reasoning is sent
-- nothing
TestRunner:test("one level for every provider reaches every listed model as one it has", function()
    local ModelLists = require("koassistant.request.model_lists")
    local rank = {}
    for i, name in ipairs(require("koassistant.request.model_facts").EFFORT_ORDER) do rank[name] = i end
    local seen, bad = { levels = 0, budget = 0, switch = 0, none = 0 }, {}
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        for _j, model in ipairs(ModelLists[provider] or {}) do
            local profile = ModelConstraints.getReasoningProfile(provider, model)
            for _k, level in ipairs({ "low", "medium", "high" }) do
                local parsed = ModelConstraints.parseActionReasoning(
                    { reasoning_config = { default = { effort = level } } }, provider)
                local d = ModelConstraints.resolveReasoning(provider, model,
                    { action_override = parsed, global_stance = "minimal" })
                local at = provider .. "/" .. tostring(model) .. " at " .. level
                if profile.axis == "none" then
                    seen.none = seen.none + 1
                    if not d.send_nothing then bad[#bad + 1] = at .. ": something is sent" end
                elseif d.mode ~= "on" then
                    bad[#bad + 1] = at .. ": not on"
                elseif profile.axis == "budget" then
                    seen.budget = seen.budget + 1
                    if type(d.budget) ~= "number" then bad[#bad + 1] = at .. ": no budget" end
                elseif type(profile.options) == "table" and #profile.options > 0 then
                    seen.levels = seen.levels + 1
                    local own, lower = false, true
                    for _l, option in ipairs(profile.options) do
                        own = own or option == d.effort
                        if rank[option] and rank[option] <= rank[level] then lower = false end
                    end
                    if not own then bad[#bad + 1] = at .. ": sent " .. tostring(d.effort) end
                    -- (above the wanted one only where the model has none below)
                    if rank[d.effort] and rank[d.effort] > rank[level] and not lower then
                        bad[#bad + 1] = at .. ": a higher one, " .. d.effort
                    end
                else
                    seen.switch = seen.switch + 1
                end
            end
        end
    end
    TestRunner:assertEqual(table.concat(bad, "; "), "", "every model has the level it is sent")
    TestRunner:assertTrue(seen.levels > 50 and seen.switch > 0 and seen.none > 0,
        "models with levels, with a switch alone and with no reasoning were asked")
    -- (models that take a number are no longer listed: a reader can still type one)
    for _idx, m in ipairs({ { "gemini", "gemini-2.5-flash" }, { "anthropic", "claude-haiku-4-5" } }) do
        local profile = ModelConstraints.getReasoningProfile(m[1], m[2])
        TestRunner:assertEqual(profile.axis, "budget", m[2] .. " takes a number")
        for _k, level in ipairs({ "low", "medium", "high" }) do
            local d = ModelConstraints.resolveReasoning(m[1], m[2], { action_override =
                ModelConstraints.parseActionReasoning({ reasoning_config = { default = { effort = level } } }, m[1]) })
            TestRunner:assertEqual(d.budget, profile.budget_map[level], m[2] .. " at " .. level)
        end
    end
end)

TestRunner:test("a level for every provider steps aside for one provider's own value", function()
    local config = { default = { effort = "low" }, anthropic = { effort = "high" }, openai = false }
    local function of(provider)
        return ModelConstraints.parseActionReasoning({ reasoning_config = config }, provider)
    end
    TestRunner:assertEqual(of("gemini").force, "on", "nothing of its own: on")
    TestRunner:assertEqual(of("gemini").effort, "low", "at the common level")
    TestRunner:assertEqual(of("anthropic").effort, "high", "its own level")
    TestRunner:assertEqual(of("openai").force, "off", "its own off")
end)

TestRunner:test("legacy reasoning='off' -> force off", function()
    local o = ModelConstraints.parseActionReasoning({ reasoning = "off" }, "openai")
    TestRunner:assertEqual(o.force, "off", "legacy off")
end)

TestRunner:test("no reasoning config -> nil (inherit)", function()
    local o = ModelConstraints.parseActionReasoning({}, "openai")
    TestRunner:assertNil(o, "nil inherit")
end)

TestRunner:suite("applyReasoningParams: xAI off via 'none'")

TestRunner:test("xAI force-off sends effort 'none'", function()
    local d = ModelConstraints.resolveReasoning("xai", "grok-4.3", {
        global_stance = "default", action_override = { force = "off" },
    })
    TestRunner:assertEqual(d.mode, "off", "off")
    local params = {}
    ModelConstraints.applyReasoningParams("xai", params, d)
    TestRunner:assertEqual(params.xai_reasoning.effort, "none", "effort none")
end)

--------------------------------------------------------------------------------
-- Test: ReasoningPrefs store (accessors / mutators / display)
--------------------------------------------------------------------------------

TestRunner:suite("ReasoningPrefs store")

local ReasoningPrefs = require("koassistant.request.reasoning_prefs")

TestRunner:test("modelKey composes provider/model", function()
    TestRunner:assertEqual(ReasoningPrefs.modelKey("anthropic", "claude-opus-4-8"),
        "anthropic/claude-opus-4-8", "key format")
end)

TestRunner:test("getStance defaults to 'default' when unset", function()
    TestRunner:assertEqual(ReasoningPrefs.getStance({}), "default", "empty -> default")
    TestRunner:assertEqual(ReasoningPrefs.getStance({ reasoning_prefs = { stance = "bogus" } }),
        "default", "invalid -> default")
end)

TestRunner:test("setStance / getStance round-trip", function()
    local f = {}
    ReasoningPrefs.setStance(f, "minimal")
    TestRunner:assertEqual(ReasoningPrefs.getStance(f), "minimal", "stance saved")
    TestRunner:assertNil(f.reasoning_prefs.models, "stance set does not create models")
end)

TestRunner:test("model pref set / get / clear (keyed by provider/model)", function()
    local f = {}
    ReasoningPrefs.setModelPref(f, "deepseek", "deepseek-v4-pro", { state = "off" })
    TestRunner:assertEqual(ReasoningPrefs.getModelPref(f, "deepseek", "deepseek-v4-pro").state, "off", "saved")
    TestRunner:assertNil(ReasoningPrefs.getModelPref(f, "deepseek", "deepseek-v4-flash"), "other model unaffected")
    ReasoningPrefs.clearModelPref(f, "deepseek", "deepseek-v4-pro")
    TestRunner:assertNil(ReasoningPrefs.getModelPref(f, "deepseek", "deepseek-v4-pro"), "cleared")
end)

TestRunner:test("two features tables stay independent (no aliasing)", function()
    local a, b = {}, {}
    ReasoningPrefs.setModelPref(a, "deepseek", "deepseek-v4-pro", { state = "off" })
    TestRunner:assertNil(ReasoningPrefs.getModelPref(b, "deepseek", "deepseek-v4-pro"), "b unaffected")
end)

TestRunner:test("resolve applies stored model pref", function()
    local f = {}
    ReasoningPrefs.setModelPref(f, "deepseek", "deepseek-v4-pro", { state = "off" })
    local d = ReasoningPrefs.resolve(f, "deepseek", "deepseek-v4-pro")
    TestRunner:assertEqual(d.mode, "off", "model pref off resolves off")
end)

TestRunner:test("summaryLabel reflects effective state", function()
    local f = {}
    -- default stance, deepseek thinks naturally -> "Default" (send_nothing label)
    TestRunner:assertEqual(ReasoningPrefs.summaryLabel(f, "deepseek", "deepseek-v4-pro"), _("Default"), "default")
    ReasoningPrefs.setStance(f, "minimal")
    TestRunner:assertEqual(ReasoningPrefs.summaryLabel(f, "deepseek", "deepseek-v4-pro"), _("Off"), "minimal -> off")
    -- Opus at maximum shows the effort level
    ReasoningPrefs.setStance(f, "maximum")
    TestRunner:assertEqual(ReasoningPrefs.summaryLabel(f, "anthropic", "claude-opus-4-8"), _("Max"), "maximum -> Max")
    -- Mistral always on
    TestRunner:assertEqual(ReasoningPrefs.summaryLabel(f, "mistral", "magistral-medium"), _("Always on"), "mistral")
end)

TestRunner:suite("The six steps for all models (B547)")

-- Every model the plugin lists: fn(provider, model, its profile)
local function eachListed(fn)
    for provider, list in pairs(require("koassistant.request.model_lists")) do
        if type(list) == "table" and provider:sub(1, 1) ~= "_" then
            for _i, model in ipairs(list) do
                if type(model) == "string" then
                    fn(provider, model, ModelConstraints.getReasoningProfile(provider, model))
                end
            end
        end
    end
end
local function atStep(provider, model, step, pref)
    return ModelConstraints.resolveReasoning(provider, model, { global_stance = step, model_pref = pref })
end

TestRunner:test("one list, in the order shown; the two ends keep the names they are stored under", function()
    local values, words = {}, {}
    for _i, step in ipairs(ReasoningPrefs.STEPS) do
        values[#values + 1], words[#words + 1] = step.value, step.text
        local f = {}
        ReasoningPrefs.setStance(f, step.value)
        TestRunner:assertEqual(ReasoningPrefs.getStance(f), step.value, step.value .. " is kept")
        TestRunner:assertEqual(ReasoningPrefs.stanceLabel(f), step.short or step.text, "and named")
    end
    TestRunner:assertEqual(table.concat(values, " "), "default minimal low medium high maximum")
    TestRunner:assertEqual(table.concat(words, " | "),
        "Default (let each model decide) | Off where possible | Low | Medium | High | Max")
    local f = {}
    ReasoningPrefs.setStance(f, "xhigh")
    TestRunner:assertEqual(ReasoningPrefs.getStance(f), "default", "no other word is a step")
    TestRunner:assertEqual(require("koassistant.ui.settings_schema"):getItemById("reasoning_stance").options,
        ReasoningPrefs.STEPS, "the settings row reads that list")
end)

TestRunner:test("on every listed model a higher step never means less thinking, and only its own levels are sent", function()
    local rank = {}
    for i, name in ipairs(require("koassistant.request.model_facts").EFFORT_ORDER) do rank[name] = i end
    local levels, only_asked = 0, 0
    eachListed(function(provider, model, profile)
        local name = provider .. "/" .. model
        local before, before_step = -1, nil
        for _i, step in ipairs({ "minimal", "low", "medium", "high", "maximum" }) do
            local d = atStep(provider, model, step)
            if profile.axis == "none" then
                TestRunner:assertTrue(d.send_nothing, name .. ": nothing to set, nothing sent")
            else
                local amount = d.mode == "off" and 0 or d.option and rank[d.option] or 1
                TestRunner:assertTrue(amount >= before, name .. ": " .. step .. " is no less than " .. tostring(before_step))
                before, before_step = amount, step
                if d.option and not d.send_nothing then
                    local own = false
                    for _j, option in ipairs(profile.options) do own = own or option == d.option end
                    TestRunner:assertTrue(own, name .. " has no level " .. d.option)
                end
            end
        end
        if profile.axis ~= "none" then
            levels = levels + 1
            local low = atStep(provider, model, "low")
            if profile.default_state == "off" then
                only_asked = only_asked + 1
                TestRunner:assertTrue(low.send_nothing and low.mode == "off", name .. ": Low starts no thinking")
                for _i, step in ipairs({ "medium", "high" }) do
                    local d = atStep(provider, model, step)
                    TestRunner:assertTrue(not d.send_nothing and d.mode == "on", name .. ": " .. step .. " asks for it")
                end
            elseif profile.axis ~= "binary" then
                TestRunner:assertTrue(not low.send_nothing and low.mode == "on", name .. ": Low is a level of its own")
            end
        end
    end)
    TestRunner:assertTrue(levels > 100 and only_asked > 5, "the lists were walked: " .. levels .. ", " .. only_asked)
end)

TestRunner:test("a step sends what the same level sends when it is picked for the model itself", function()
    local compared = 0
    local function sent(provider, model, layers)
        local params = {}
        ModelConstraints.applyReasoningParams(provider, params, ModelConstraints.resolveReasoning(provider, model, layers))
        params._reasoning = nil
        return params
    end
    local function same(a, b)
        if type(a) ~= "table" or type(b) ~= "table" then return a == b end
        for k, v in pairs(a) do if not same(v, b[k]) then return false end end
        for k in pairs(b) do if a[k] == nil then return false end end
        return true
    end
    eachListed(function(provider, model, profile)
        if profile.axis == "none" or profile.axis == "binary" then return end
        for _i, level in ipairs({ "low", "medium", "high" }) do
            if not (level == "low" and profile.default_state == "off") then
                compared = compared + 1
                TestRunner:assertTrue(same(sent(provider, model, { global_stance = level }),
                    sent(provider, model, { model_pref = { state = "on", effort = level } })),
                    provider .. "/" .. model .. ": " .. level)
            end
        end
    end)
    TestRunner:assertTrue(compared > 300, "compared " .. compared)
end)

TestRunner:test("a level the model lacks: the next one below; a budget; on and off alone", function()
    TestRunner:assertEqual(atStep("opencode", "kimi-k3", "medium").effort, "low", "it has Low, High and Max")
    TestRunner:assertEqual(atStep("anthropic", "claude-haiku-4-5", "medium").budget, 16000)
    TestRunner:assertEqual(atStep("gemini", "gemini-2.5-pro", "low").budget, 1024)
    local on_off = { axis = "binary", can_enable = true, can_disable = true,
        stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } }
    for _i, step in ipairs({ "low", "medium", "high" }) do
        on_off.default_state = "on"
        TestRunner:assertNil(ModelConstraints.stepAsks(on_off, step), step .. ": on by itself, nothing to ask")
        on_off.default_state = "off"
        local asked = ModelConstraints.stepAsks(on_off, step)
        TestRunner:assertEqual(asked and asked.state, step ~= "low" and "on" or nil, step .. ": off until asked")
    end
end)

TestRunner:test("a choice for one model stands over the step, its API default too", function()
    TestRunner:assertEqual(atStep("anthropic", "claude-opus-5-6", "low", { state = "on", effort = "high" }).effort, "high")
    local d = atStep("anthropic", "claude-opus-5-6", "low", { state = "default" })
    TestRunner:assertTrue(d.send_nothing and d.step == nil, "left to itself, by the reader's own pick")
end)

TestRunner:test("the labels say what a model does: Low on one that thinks only when asked reads Off", function()
    local f = {}
    local function both(provider, model)
        return ReasoningPrefs.summaryLabel(f, provider, model) .. " / " .. ReasoningPrefs.followLabel(f, provider, model)
    end
    TestRunner:assertEqual(both("anthropic", "claude-fable-5-1"), "Default / model default")
    ReasoningPrefs.setStance(f, "low")
    TestRunner:assertEqual(both("anthropic", "claude-fable-5-1"), "Off / Off", "never \"Default\" after a pick of Low")
    TestRunner:assertEqual(both("anthropic", "claude-opus-5-6"), "Low / Low")
    ReasoningPrefs.setStance(f, "medium")
    TestRunner:assertEqual(both("anthropic", "claude-fable-5-1"), "Medium / Medium")
    TestRunner:assertEqual(both("opencode", "kimi-k3"), "Low / Low", "the level it gets, not the one that was picked")
    -- the row "Follow global (…)" keeps to what all models have, whatever is picked for this one
    ReasoningPrefs.setModelPref(f, "anthropic", "claude-opus-5-6", { state = "off" })
    TestRunner:assertEqual(both("anthropic", "claude-opus-5-6"), "Low / Medium")
    ReasoningPrefs.setModelPref(f, "anthropic", "claude-opus-5-6", { state = "default" })
    TestRunner:assertEqual(both("anthropic", "claude-opus-5-6"), "Default / Medium")
end)

TestRunner:suite("B4: quiz reasoning disabled on adaptive-default-ON models")

TestRunner:test("quiz action reasoning_config='off' emits thinking disabled on sonnet-5", function()
    local Actions = require("koassistant.prompts.actions")
    local quiz = Actions.getById("quiz")
    TestRunner:assertNotNil(quiz, "quiz action exists")
    TestRunner:assertEqual(quiz.reasoning_config, "off", "quiz pins reasoning off")

    -- claude-sonnet-5 is adaptive-thinking default ON; without the pin its thinking tokens
    -- bill against the quiz's 4096 max_tokens and truncate the JSON (broken quiz viewer).
    local ao = ModelConstraints.parseActionReasoning(quiz, "anthropic")
    local dec = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5",
        { action_override = ao, global_stance = "default" })
    TestRunner:assertEqual(dec.mode, "off", "decision off")
    TestRunner:assertFalse(dec.send_nothing, "must actively disable, not send nothing")

    local api = {}
    ModelConstraints.applyReasoningParams("anthropic", api, dec)
    TestRunner:assertNotNil(api.thinking, "thinking param present")
    TestRunner:assertEqual(api.thinking.type, "disabled",
        "thinking disabled so it can't consume the quiz max_tokens budget")
end)

-- ============================================================
-- Session override layer (Quick controls — controls_parity_plan.md §10)
-- Precedence: action_override > session_override > model_pref > stance > natural
-- ============================================================

TestRunner:suite("resolveReasoning: session override layer")

TestRunner:test("Session off beats maximum stance (Sonnet 5 -> explicit disable)", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5", {
        global_stance = "maximum",
        session_override = { force = "off" },
    })
    TestRunner:assertEqual(d.mode, "off", "session off wins over stance")
    TestRunner:assertFalse(d.send_nothing, "must emit explicit disable")
    local params = {}
    ModelConstraints.applyReasoningParams("anthropic", params, d)
    TestRunner:assertEqual(params.thinking.type, "disabled", "thinking disabled")
end)

TestRunner:test("Session off beats a per-model ON pref", function()
    local d = ModelConstraints.resolveReasoning("deepseek", "deepseek-v4-pro", {
        model_pref = { state = "on" },
        session_override = { force = "off" },
    })
    TestRunner:assertEqual(d.mode, "off", "session wins over model pref")
end)

TestRunner:test("Action override still beats session (quiz JSON contract)", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5", {
        action_override = { force = "off" },
        session_override = { force = "on" },
    })
    TestRunner:assertEqual(d.mode, "off", "action off beats session on")
end)

TestRunner:test("Session on enables a default-off binary model", function()
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-haiku-4-5-20251001", {
        session_override = { force = "on" },
    })
    TestRunner:assertEqual(d.mode, "on", "session on enables")
end)

TestRunner:test("Nil session layer falls through unchanged (stance still applies)", function()
    local with = ModelConstraints.resolveReasoning("deepseek", "deepseek-v4-pro", {
        global_stance = "minimal", session_override = nil,
    })
    local without = ModelConstraints.resolveReasoning("deepseek", "deepseek-v4-pro", {
        global_stance = "minimal",
    })
    TestRunner:assertEqual(with.mode, without.mode, "same mode with/without nil layer")
    TestRunner:assertEqual(with.send_nothing, without.send_nothing, "same send_nothing")
end)

TestRunner:test("Session off on a can't-disable model clamps to lowest (Gemini 3.5)", function()
    local d = ModelConstraints.resolveReasoning("gemini", "gemini-3.5-flash", {
        session_override = { force = "off" },
    })
    local profile = ModelConstraints.getReasoningProfile("gemini", "gemini-3.5-flash")
    if profile.can_disable then
        TestRunner:assertEqual(d.mode, "off", "disable honoured where supported")
    else
        TestRunner:assertEqual(d.mode, "on", "can't disable -> stays on")
        TestRunner:assertNotNil(d.effort or d.budget, "clamped to the lowest level")
    end
end)

--------------------------------------------------------------------------------

TestRunner:suite("temperatureSupport (item 19c)")

TestRunner:test("no_sampling_params models report rejected", function()
    TestRunner:assertEqual(ModelConstraints.temperatureSupport("anthropic", "claude-opus-5"),
        "rejected", "opus 5 has temperature stripped")
    TestRunner:assertEqual(ModelConstraints.temperatureSupport("anthropic", "claude-fable-5"),
        "rejected", "fable 5 has temperature stripped")
    TestRunner:assertEqual(
        ModelConstraints.temperatureSupport("anthropic", "claude-opus-4-8-20260115"),
        "rejected", "prefix-matches dated ids")
end)

TestRunner:test("curated temperature constraints report forced with the pinned value", function()
    local mode, info = ModelConstraints.temperatureSupport("openai", "gpt-5.5")
    TestRunner:assertEqual(mode, "forced", "gpt-5.5 is pinned")
    TestRunner:assertEqual(info.value, 1.0, "pinned to 1.0")
end)

TestRunner:test("ordinary models are free, and carry the provider ceiling", function()
    local mode, info = ModelConstraints.temperatureSupport("anthropic", "claude-sonnet-4-6")
    TestRunner:assertEqual(mode, "free", "sonnet 4.6 honours temperature")
    TestRunner:assertEqual(info.max, 1.0, "anthropic provider max reported")
    TestRunner:assertEqual(ModelConstraints.temperatureSupport("openai", "gpt-4o"),
        "free", "gpt-4o honours temperature")
end)

TestRunner:test("needs_temp_1 is reported as a note, NOT a rejection", function()
    -- These models honour temperature whenever reasoning is off — gating the UI on
    -- needs_temp_1 would wrongly disable the control for them.
    local mode, info = ModelConstraints.temperatureSupport("anthropic", "claude-sonnet-4-6")
    TestRunner:assertEqual(mode, "free", "still free")
    TestRunner:assertTrue(info.temp_1_when_reasoning, "flagged as conditional")
end)

TestRunner:test("unknown and custom models default to free, and nil args are safe", function()
    TestRunner:assertEqual(ModelConstraints.temperatureSupport("openai", "totally-unknown-model"),
        "free", "unknown model must not be reported as rejecting")
    TestRunner:assertEqual(ModelConstraints.temperatureSupport("custom_lmstudio", "local-model"),
        "free", "custom provider defaults to free")
    TestRunner:assertEqual(ModelConstraints.temperatureSupport(nil, nil), "free", "nil-safe")
end)

-- Model refresh 2026-09-28: the off wires a new model needs, each from its probe
local function offWire(provider, model, layers)
    local d = ModelConstraints.resolveReasoning(provider, model, layers or { global_stance = "minimal" })
    local ap = {}
    ModelConstraints.applyReasoningParams(provider, ap, d)
    return ap, d
end

TestRunner:test("refresh 2026-09-28: off reaches the wire only in a form the model accepts", function()
    local ap = offWire("openai", "gpt-6-luna")
    TestRunner:assertEqual(ap.reasoning and ap.reasoning.effort, "none", "gpt-6 luna turns off with none")
    ap = offWire("openai", "gpt-6-astra")
    TestRunner:assertEqual(ap.reasoning and ap.reasoning.effort, "low", "gpt-6 astra cannot turn off: lowest")
    ap = offWire("openai", "gpt-5.6-terra")
    TestRunner:assertEqual(ap.reasoning and ap.reasoning.effort, "none", "gpt-5.6 reasons by default (its page and the rechecks, 2026-11-06): off sends none")
    ap = offWire("anthropic", "claude-opus-5-5")
    TestRunner:assertEqual(ap.thinking and ap.thinking.type, "adaptive", "opus 5.5 never gets disabled")
    ap = offWire("anthropic", "claude-fable-5-1")
    TestRunner:assertEqual(ap.thinking, nil, "fable 5.1 is off by sending nothing")
    ap = offWire("openrouter", "anthropic/claude-fable-5.1", { action_override = { force = "off" } })
    TestRunner:assertEqual(ap.openrouter_reasoning, nil, "OR fable 5.1: an explicit off sends nothing")
    ap = offWire("openrouter", "anthropic/claude-fable-5")
    TestRunner:assertEqual(ap.openrouter_reasoning and ap.openrouter_reasoning.effort, "low",
        "OR fable 5 refuses enabled=false: lowest")
    ap = offWire("openrouter", "deepseek/deepseek-v4-flash")
    TestRunner:assertEqual(ap.openrouter_reasoning and ap.openrouter_reasoning.enabled, false,
        "the generic catch-all keeps the explicit off")
    ap = offWire("fireworks", "accounts/fireworks/models/kimi-k3")
    TestRunner:assertEqual(ap.fireworks_reasoning and ap.fireworks_reasoning.effort, "none",
        "fireworks models reason by default: off is sent as none")
    ap = offWire("fireworks", "accounts/fireworks/models/glm-5p3")
    TestRunner:assertEqual(ap.fireworks_reasoning and ap.fireworks_reasoning.effort, "low",
        "glm-5p3 is thinking-only on fireworks: lowest")
    ap = offWire("zai", "glm-5.3")
    TestRunner:assertEqual(ap.zai_thinking, nil, "glm-5.3 always thinks: Minimal sends nothing")
    ap = offWire("xai", "grok-4.7")
    TestRunner:assertEqual(ap.xai_reasoning and ap.xai_reasoning.effort, "minimal", "grok 4.7 never gets none")
end)

TestRunner:test("refresh 2026-09-28: new prefixes do not catch neighbouring ids", function()
    local p = ModelConstraints.getReasoningProfile("qwen", "qwen3-8b")
    TestRunner:assertEqual(p.default_state == "on" and p.axis == "none", false, "qwen3-8b is not a 3.8 model")
    TestRunner:assertEqual(ModelConstraints.clampMaxTokens("qwen", "qwen3-8b", 500000), 500000,
        "the qwen3.8- cap does not clamp qwen3-8b")
    TestRunner:assertEqual(ModelConstraints.clampMaxTokens("qwen", "qwen3.8-flash", 500000), 131072, "3.8 capped")
    TestRunner:assertEqual(ModelConstraints.apply("qwen", "qwen3.8-flash", { temperature = 2.0 }).temperature, 1.9,
        "DashScope refuses 2.0: capped at 1.9")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("openrouter", "qwen/qwen3.8-max", "no_forced_tool_choice"),
        "every OR qwen3.8 id gets auto on gather rounds")
    TestRunner:assertFalse(ModelConstraints.supportsCapability("openrouter", "qwen/qwen3-max", "no_forced_tool_choice"),
        "qwen3-max keeps the forced call")
end)

-- B368 (batteries 2026-10-14): Qwen's thinking switch and the tools it unlocks
TestRunner:test("qwen: off sends enable_thinking=false; tool sessions always turn it off", function()
    for _idx, model in ipairs({ "qwen3.8-max", "qwen3.8-flash", "qwen3.5-plus", "qwen3.5-flash" }) do
        local ap = offWire("qwen", model)
        TestRunner:assertEqual(ap.qwen_thinking and ap.qwen_thinking.enabled, false, model .. ": Minimal is off")
        ap = offWire("qwen", model, { global_stance = "default" })
        TestRunner:assertEqual(ap.qwen_thinking, nil, model .. ": Default sends nothing")
        ap = offWire("qwen", model, { global_stance = "maximum" })
        TestRunner:assertEqual(ap.qwen_thinking, nil, model .. ": on is the API default, nothing sent")
        TestRunner:assertTrue(ModelConstraints.supportsCapability("qwen", model, "tools"), model .. ": tools")
    end
    TestRunner:assertFalse(ModelConstraints.supportsCapability("qwen", "qwen3.8-27b", "tools"),
        "an unprobed Fetch-models id gets no tools grant")
    TestRunner:assertFalse(ModelConstraints.reasoningDisplayEnabled({ qwen_thinking = { enabled = false } }),
        "the off reads as reasoning off")

    local Qwen = require("koassistant.api.qwen")
    local body = Qwen:customizeRequestBody({}, { api_params = { qwen_thinking = { enabled = false } } })
    TestRunner:assertEqual(body.enable_thinking, false, "the off reaches the wire")
    body = Qwen:customizeRequestBody({}, { api_params = {}, tools = { specs = {} } })
    TestRunner:assertEqual(body.enable_thinking, false, "a tool session turns thinking off")
    body = Qwen:customizeRequestBody({}, { api_params = {} })
    TestRunner:assertEqual(body.enable_thinking, nil, "otherwise the model's default stands")
end)

-- B368's gateway half (batteries 2026-10-14): Qwen ids that refuse a forced call while
-- they think get tools, and the gather round their handler builds asks with auto
TestRunner:test("gateway Qwen: tools, and gather rounds ask with auto where forced is refused", function()
    local function gatherChoice(provider, model)
        local handler = require("koassistant.api." .. provider)
        local built = handler:buildRequestBody({ { role = "user", content = "hi" } }, {
            provider = provider, model = model, api_key = "test-key", system = { text = "sys" },
            api_params = {}, features = { enable_streaming = false },
            tools = { mode = "ANY", specs = { { name = "search_text", description = "Search.",
                parameters = { type = "object", properties = {} } } } } })
        return built.body.tool_choice
    end
    for _idx, case in ipairs({
        { "opencode", "qwen3.8-flash" },
        { "opencode_go", "qwen3.8-max" }, { "opencode_go", "qwen3.8-flash" }, { "opencode_go", "qwen3.7-plus" },
        { "a2agent", "qwen3.8-max" }, { "a2agent", "qwen3.8-flash" },
    }) do
        local label = case[1] .. " " .. case[2]
        TestRunner:assertTrue(ModelConstraints.supportsCapability(case[1], case[2], "tools"), label .. ": tools")
        TestRunner:assertEqual(gatherChoice(case[1], case[2]), "auto", label .. ": the gather round asks with auto")
    end
    TestRunner:assertEqual(gatherChoice("opencode", "qwen3.8-max"), "required", "Zen's qwen3.8-max takes the forced call")
    TestRunner:assertEqual(gatherChoice("a2agent", "kimi-k3"), "required", "A2Agent's other models keep the forced call")
    local ap = offWire("opencode", "qwen3.8-flash")
    TestRunner:assertEqual(ap.opencode_reasoning and ap.opencode_reasoning.effort, "none",
        "Zen qwen3.8-flash: Minimal sends none (checked off against the reply)")
end)

-- Sonnet 5.5 (probed 2026-09-29): its own rows, not Sonnet 5's by prefix
TestRunner:test("Sonnet 5.5: off is its named lowest setting, never disabled", function()
    local ap, d = offWire("anthropic", "claude-sonnet-5-5")
    TestRunner:assertEqual(d.mode, "off", "Minimal turns it off")
    TestRunner:assertEqual(ap.thinking and ap.thinking.type, "between_tools", "the API refuses disabled")
    TestRunner:assertFalse(ModelConstraints.reasoningDisplayEnabled(ap), "between_tools does not read as reasoning on")
    ap = offWire("anthropic", "claude-sonnet-5-5", { action_override = { force = "off" } })
    TestRunner:assertEqual(ap.thinking and ap.thinking.type, "between_tools", "an action's off too")
    ap = offWire("anthropic", "claude-sonnet-5")
    TestRunner:assertEqual(ap.thinking and ap.thinking.type, "disabled", "Sonnet 5 keeps disabled")
    d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5-5", { global_stance = "default" })
    TestRunner:assertTrue(d.send_nothing and d.mode == "on", "thinks by default: Default sends nothing, reads on")
    d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5-5", { global_stance = "maximum" })
    TestRunner:assertEqual(d.effort, "max", "max effort")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("anthropic", "claude-sonnet-5-5", "no_forced_tool_choice"),
        "refuses a forced tool call")
    TestRunner:assertFalse(ModelConstraints.supportsCapability("anthropic", "claude-sonnet-5", "no_forced_tool_choice"),
        "Sonnet 5 keeps the forced call")
    ap = offWire("openrouter", "anthropic/claude-sonnet-5.5")
    TestRunner:assertEqual(ap.openrouter_reasoning and ap.openrouter_reasoning.effort, "low",
        "OR sonnet 5.5 refuses enabled=false: lowest")
    ap = offWire("openrouter", "anthropic/claude-sonnet-5")
    TestRunner:assertEqual(ap.openrouter_reasoning and ap.openrouter_reasoning.enabled, false,
        "OR sonnet 5 still turns off")
end)

TestRunner:test("Requesty: Claude 5.x rows mirror OpenRouter's (enabled=false is refused there)", function()
    local ap = offWire("requesty", "anthropic/claude-sonnet-5-5")
    TestRunner:assertEqual(ap.requesty_reasoning and ap.requesty_reasoning.effort, "low", "sonnet 5.5: lowest")
    ap = offWire("requesty", "anthropic/claude-opus-5-5")
    TestRunner:assertEqual(ap.requesty_reasoning and ap.requesty_reasoning.effort, "low", "opus 5.5: lowest")
    ap = offWire("requesty", "anthropic/claude-fable-5")
    TestRunner:assertEqual(ap.requesty_reasoning and ap.requesty_reasoning.effort, "low", "fable 5: lowest")
    ap = offWire("requesty", "anthropic/claude-fable-5.1", { action_override = { force = "off" } })
    TestRunner:assertEqual(ap.requesty_reasoning, nil, "fable 5.1 thinks only when asked: off sends nothing")
    ap = offWire("requesty", "anthropic/claude-sonnet-5")
    TestRunner:assertEqual(ap.requesty_reasoning and ap.requesty_reasoning.enabled, false,
        "the generic catch-all keeps the explicit off")
    local d = ModelConstraints.resolveReasoning("requesty", "anthropic/claude-fable-5.1", { global_stance = "maximum" })
    TestRunner:assertEqual(d.effort, "max", "fable 5.1 on: max effort")
end)

-- Found by the recheck's Minimal request (2026-09-29): each 400ed on Minimal
TestRunner:test("recheck 2026-09-29: Minimal sends a shape these models accept", function()
    local ap = offWire("xai", "grok-4.5")
    TestRunner:assertEqual(ap.xai_reasoning and ap.xai_reasoning.effort, "minimal", "grok 4.5 refuses none now")
    ap = offWire("xai", "grok-4.20-0309-reasoning")
    TestRunner:assertEqual(ap.xai_reasoning, nil, "grok 4.20 reasoning refuses reasoningEffort: nothing sent")
    ap = offWire("xai", "grok-4.3")
    TestRunner:assertEqual(ap.xai_reasoning and ap.xai_reasoning.effort, "none", "grok 4.3 still turns off")
    for _i, m in ipairs({ "openai/gpt-oss-120b", "openai/gpt-oss-20b" }) do
        ap = offWire("openrouter", m)
        TestRunner:assertEqual(ap.openrouter_reasoning and ap.openrouter_reasoning.effort, "low",
            m .. " on OpenRouter: mandatory, lowest")
    end
end)

-- Summary
print("")
print("  [the sweep of 2026-11-06: the display rule, a retired id's profile, an unlisted level, NVIDIA's gpt-oss]")

TestRunner:test("the reasoning line does not show for a request that sends nothing (the decision is no wire key)", function()
    TestRunner:assertFalse(ModelConstraints.reasoningDisplayEnabled({ _reasoning = { mode = "on", send_nothing = true } }),
        "the decision record alone")
    TestRunner:assertFalse(ModelConstraints.reasoningDisplayEnabled({ _reasoning = { mode = "off" } }))
    TestRunner:assertTrue(ModelConstraints.reasoningDisplayEnabled({ _reasoning = { mode = "on" }, reasoning = { effort = "low" } }),
        "a wire key beside it")
end)

TestRunner:test("a retired id bakes its replacement's reasoning (the wire sends the replacement)", function()
    local ModelLists = require("koassistant.request.model_lists")
    local Dialogs = require("koassistant.ui.dialogs")
    local old = "accounts/fireworks/models/gpt-oss-120b"
    local new = ModelLists.retiredReplacement("fireworks", old)
    TestRunner:assertTrue(new ~= nil and new ~= old, "the fixture: a retired Fireworks id")
    local cfg = { provider = "fireworks", model = old, provider_settings = {},
        features = { _reasoning_override_active = { force = "off" } } }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, nil, nil)
    local want = ModelConstraints.resolveReasoning("fireworks", new, { session_override = { force = "off" } })
    local got = cfg.api_params._reasoning
    TestRunner:assertEqual(got and got.mode, want.mode, "the mode is the replacement's")
    TestRunner:assertEqual(got and got.option, want.option, "and its level")
    TestRunner:assertEqual(got and got.off_option, want.off_option, "and its off")
end)

TestRunner:test("a level the profile does not list resolves to the nearest level below it", function()
    -- this model's levels are low, medium, high
    local d = ModelConstraints.resolveReasoning("nvidia", "nvidia/nemotron-3.5-super-vl-120b-a12b",
        { action_override = { force = "on", effort = "xhigh" } })
    TestRunner:assertEqual(d.effort, "high", "a level above its highest: its highest")
    local m = ModelConstraints.resolveReasoning("nvidia", "nvidia/nemotron-3.5-super-vl-120b-a12b",
        { model_pref = { state = "on", effort = "minimal" } })
    TestRunner:assertEqual(m.effort, "low", "a stale pref below its lowest: its lowest, never its default (high)")
    local ok_level = ModelConstraints.resolveReasoning("nvidia", "nvidia/nemotron-3.5-super-vl-120b-a12b",
        { action_override = { force = "on", effort = "low" } })
    TestRunner:assertEqual(ok_level.effort, "low", "a listed level stays")
    local unknown = ModelConstraints.resolveReasoning("nvidia", "nvidia/nemotron-3.5-super-vl-120b-a12b",
        { action_override = { force = "on", effort = "turbo" } })
    TestRunner:assertEqual(unknown.effort, unknown.profile.default_option, "a name that is no level: the default")
    -- a ladder with a gap: Opus 4.6 has low, medium, high, max
    local gap = ModelConstraints.resolveReasoning("anthropic", "claude-opus-4-6",
        { action_override = { force = "on", effort = "xhigh" } })
    TestRunner:assertEqual(gap.effort, "high", "xhigh on a model without it: high, not max")
end)

TestRunner:test("every NVIDIA id with an effort profile has the reasoning capability", function()
    local ModelLists = require("koassistant.request.model_lists")
    for _idx, id in ipairs(ModelLists.nvidia) do
        local prof = ModelConstraints.getReasoningProfile("nvidia", id)
        if prof and prof.axis == "effort" then
            TestRunner:assertTrue(ModelConstraints.supportsCapability("nvidia", id, "reasoning"), "gated: " .. id)
        end
    end
    -- gpt-oss-20b, the id this was written for, reached its end of life 2026-11-18;
    -- Mistral Large 4 has the same shape there (effort low/medium/high, no off)
    TestRunner:assertTrue(ModelConstraints.supportsCapability("nvidia", "mistralai/mistral-large-4-1t-a52b", "reasoning"))
    local prof = ModelConstraints.getReasoningProfile("nvidia", "mistralai/mistral-large-4-1t-a52b")
    TestRunner:assertEqual(prof and prof.can_disable, false, "no off: Minimal sends the lowest effort")
    TestRunner:assertEqual(ModelLists._retired.nvidia["openai/gpt-oss-20b"], ModelLists._tiers.fast.nvidia,
        "the retired fast pick moves to today's")
end)

TestRunner:test("round 2026-11-18: Minimal and an action's off send only what the new models accept", function()
    local ModelLists = require("koassistant.request.model_lists")
    local function both(provider, model)
        local minimal = offWire(provider, model)
        local off = offWire(provider, model, { action_override = { force = "off" } })
        return minimal, off
    end
    -- Fable 5.2: a thinking block on a bare request, "disabled" refused, low..max accepted
    for _i, ap in ipairs({ both("anthropic", "claude-fable-5-2") }) do
        TestRunner:assertEqual(ap.thinking and ap.thinking.type, "adaptive", "fable 5.2 is never sent disabled")
        TestRunner:assertEqual(ap.output_config and ap.output_config.effort, "low", "its lowest effort")
    end
    TestRunner:assertTrue(ModelConstraints.supportsCapability("anthropic", "claude-fable-5-2", "no_forced_tool_choice"),
        "fable 5.2 refuses a forced tool call: gather rounds send auto")
    TestRunner:assertEqual(ModelConstraints.resolveReasoning("anthropic", "claude-fable-5-2", { global_stance = "maximum" }).effort,
        "max", "max is accepted")
    -- GPT-6.2 Sol and Astra, and 6.3 Astra (battery 2026-12-16): "none" and "minimal"
    -- refused on their own API, "none" and enabled=false through OpenRouter
    for _i, model in ipairs({ "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.3-astra" }) do
        for _j, ap in ipairs({ both("openai", model) }) do
            TestRunner:assertEqual(ap.reasoning and ap.reasoning.effort, "low", model .. ": lowest, never none")
        end
        for _j, ap in ipairs({ both("openrouter", "openai/" .. model) }) do
            TestRunner:assertEqual(ap.openrouter_reasoning and ap.openrouter_reasoning.effort, "low", "OR " .. model .. ": lowest")
            TestRunner:assertEqual(ap.openrouter_reasoning.enabled, nil, "OR " .. model .. ": never enabled=false")
        end
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("openai", model, { global_stance = "maximum" }).effort,
            "xhigh", model .. ": max is refused, xhigh is the top")
    end
    -- Gemini 4 Carbon and Hydrogen: MINIMAL refused, a budget of 0 is no off
    for _i, model in ipairs({ "gemini-4-carbon", "gemini-4-hydrogen" }) do
        for _j, ap in ipairs({ both("gemini", model) }) do
            TestRunner:assertEqual(ap.thinking_level, "low", model .. ": low, never minimal")
            TestRunner:assertEqual(ap.thinking_budget, nil, model .. ": no budget")
        end
    end
    TestRunner:assertEqual(offWire("openrouter", "anthropic/claude-fable-5.2").openrouter_reasoning.effort, "low",
        "OR fable 5.2: reasoning is mandatory there")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("openrouter", "anthropic/claude-fable-5.2", "no_forced_tool_choice"))
    -- Qwen4-Max: enable_thinking=false accepted on Model Studio, effort none on OpenRouter;
    -- on A2Agent its off was not checked against a reply, so none is sent
    TestRunner:assertEqual(offWire("qwen", "qwen4-max").qwen_thinking.enabled, false, "Model Studio: off is enable_thinking=false")
    TestRunner:assertEqual(offWire("openrouter", "qwen/qwen4-max").openrouter_reasoning.enabled, false, "OR qwen4-max turns off")
    TestRunner:assertEqual(offWire("a2agent", "qwen4-max").a2agent_reasoning.effort, "minimal", "A2Agent: the lowest effort, no off")
    TestRunner:assertTrue(ModelConstraints.supportsCapability("qwen", "qwen4-max", "tools"))
    TestRunner:assertEqual(ModelConstraints.supportsCapability("a2agent", "qwen4-max", "no_forced_tool_choice"), false,
        "A2Agent's qwen4-max took the forced call while reasoning")
    -- Kimi K3.1 Pro on Model Studio: temperature 1 only
    local body = { temperature = 0.7 }
    ModelConstraints.apply("qwen", "kimi-k3.1-pro", body)
    TestRunner:assertEqual(body.temperature, 1.0, "Model Studio's kimi-k3.1-pro takes temperature 1 only")
    -- every id the round listed is in its picker, and none that left is
    local function listed(provider, id)
        for _i, m in ipairs(ModelLists[provider]) do if m == id then return true end end
        return false
    end
    for _i, pm in ipairs({ { "anthropic", "claude-fable-5-2" }, { "openai", "gpt-6.2-sol" }, { "openai", "gpt-6.2-astra" },
            { "a2agent", "qwen4-max" }, { "openrouter", "anthropic/claude-fable-5.2" }, { "openrouter", "openai/gpt-6.2-sol" },
            { "openrouter", "qwen/qwen4-max" }, { "perplexity", "openai/gpt-6.2-sol" },
            { "openai", "gpt-6.3-astra" }, { "openrouter", "openai/gpt-6.3-astra" }, { "openrouter", "openai/gpt-6.2-astra" } }) do
        TestRunner:assertTrue(listed(pm[1], pm[2]), pm[1] .. " lists " .. pm[2])
    end
    -- NVIDIA's Mistral Large 4 reached its end of life on 2026-12-15 (the model check of 2026-12-16)
    for _i, pm in ipairs({ { "anthropic", "claude-fable-5" }, { "openai", "gpt-6-sol" }, { "nvidia", "openai/gpt-oss-20b" },
            { "nvidia", "mistralai/mistral-large-4-1t-a52b" },
            { "openai", "gpt-6-astra" }, { "openrouter", "openai/gpt-6-astra" } }) do
        TestRunner:assertEqual(listed(pm[1], pm[2]), false, pm[2] .. " left " .. pm[1] .. "'s picker")
    end
end)

return TestRunner:summary()
