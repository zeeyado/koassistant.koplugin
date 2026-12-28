--[[
A provider's refusal of a setting, answered once and remembered (B953).

A request carries a few settings the plugin chose from what it knows of the
model: reasoning off, a reasoning level, a forced tool call, a temperature.
For a model nobody described that knowledge is a guess, and a provider that
refuses one of them says so in a sentence that names it. This file checks the
steps between such a sentence and every later request:

- the reader (ModelConstraints.parseSettingRefusal), on the sentences the
  providers sent on 2026-12-22 and the ones quoted in the capability file's
  comments, and on sentences that must teach nothing (a replayed thinking
  block, a temperature out of range, a model without tools, another status)
- the lesson (ModelConstraints.learnFromRefusal, ModelOverrides.learned),
  written to its file and read back, added to and forgotten
- the corrected model: the reasoning profile, the capabilities and the
  temperature rule, for a listed model too, never over the reader's own file
- a request baked before the lesson (ModelConstraints.healedApiParams)
- the request every provider's real handler builds after a lesson
- the router's own code for the resend (koassistant/request/gpt_query.lua),
  cut from the source and run: once per kind of setting, on a copy
- the same code where how a model is told to reason is a guess (B892: a server
  the reader added, a provider known from its documentation): one more send
  without that setting, and what the answer teaches

Run: lua tests/unit/test_setting_refusal.lua  (or lua tests/run_tests.lua --unit)
]]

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
local plugin_dir = setupPaths()
require("mock_koreader")
package.loaded["ui/widget/buttondialog"] = package.loaded["ui/widget/buttondialog"] or {}

local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local Defaults = require("koassistant.api.defaults")
local Actions = require("koassistant.prompts.actions")
local AnthropicHandler = require("koassistant.api.anthropic")
local OpenRouterHandler = require("koassistant.api.openrouter")
local OpenCodeHandler = require("koassistant.api.opencode")
local TestRunner = require("test_runner"):new()

local dialogs_ok, Dialogs = pcall(require, "koassistant.ui.dialogs")
if not dialogs_ok then
    local why = Dialogs
    Dialogs = { _buildUnifiedRequestConfig = function() error("dialogs did not load: " .. tostring(why)) end }
end

ModelOverrides._setUserForTests(false)     -- no custom_models.lua from disk
ModelOverrides._setDerivedForTests(false)  -- nothing learned or fetched from disk

print("")
print(string.rep("=", 50))
print("  A refused setting, answered once and remembered (B953)")
print(string.rep("=", 50))

-- ── Helpers ─────────────────────────────────────────────────────────────────

-- Lessons in place for the length of `fn`, in memory only
local function withLessons(records, fn)
    local derived = { version = 1 }
    for provider, models in pairs(records) do
        derived[provider] = {}
        for model, learned in pairs(models) do
            derived[provider][model] = { fetched = 0, params = {}, learned = learned }
        end
    end
    ModelOverrides._setDerivedForTests(derived)
    local ok, err = pcall(fn)
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end

-- A store of this run's own on disk for the length of `fn` (several sessions
-- run the suite at once: never a fixed folder)
local function withStore(fn)
    local saved = package.loaded["datastorage"]
    local dir = string.format("%s/koa_setting_refusal_%d_%d", os.getenv("TMPDIR") or "/tmp",
        os.time(), math.random(1, 1e9))
    os.execute('mkdir -p "' .. dir .. '"')
    package.loaded["datastorage"] = { getSettingsDir = function() return dir end }
    ModelOverrides._setDerivedForTests({ version = 1 })
    local ok, err = pcall(fn, dir)
    os.remove(dir .. "/koassistant_model_caps.lua")
    os.remove(dir)
    package.loaded["datastorage"] = saved
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end

local function read(text, carried)
    return ModelConstraints.parseSettingRefusal(text, carried)
end
local OFF = { reasoning = "off" }
local FORCED = { forced_tool = true }
local function on(effort) return { reasoning = "on", effort = effort } end
local function levels(list) return list and table.concat(list, ",") or nil end

local function off(provider, model)
    return ModelConstraints.resolveReasoning(provider, model, { action_override = { force = "off" } })
end

local SPECS = { {
    name = "search_text", description = "Search book text.",
    parameters = { type = "object", properties = { query = { type = "string" } }, required = { "query" } },
} }

-- A reader's run as it is baked: the real bake on a fresh config
local function baked(provider, model, action, features, extra)
    local cfg = { provider = provider, model = model, provider_settings = {},
        features = features or {}, api_key = "test" }
    for key, value in pairs(extra or {}) do cfg[key] = value end
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
    return cfg
end

-- The body a reader's run goes out with: the real bake, then the real handler
local function sent(provider, handler, model, action, features, tools_mode)
    local cfg = baked(provider, model, action, features)
    if tools_mode then cfg.tools = { specs = SPECS, mode = tools_mode } end
    return handler:buildRequestBody({ { role = "user", content = "hi" } }, cfg).body
end

local function minimal() return { reasoning_prefs = { stance = "minimal" } } end
local function maximum() return { reasoning_prefs = { stance = "maximum" } } end

-- ── The sentences ───────────────────────────────────────────────────────────

print("  [the sentences]")

-- Received on 2026-12-22, word for word (the model round and the day's hand requests)
local ANTHROPIC_OFF = '"thinking.type.disabled" is not supported for this model. Use "thinking.type.adaptive" '
    .. 'and to minimize thinking, set "output_config.effort" to "low".'
local ANTHROPIC_TOOL = 'tool_choice: type "tool" and "any" are not supported for this model.'
local ANTHROPIC_TEMPERATURE = "`temperature` is deprecated for this model."
local ANTHROPIC_LEVEL = "This model does not support effort level 'xhigh'. Supported levels: high, low, max, medium."
local ANTHROPIC_SIZE = "max_tokens: 10000000 > 128000, which is the maximum allowed number of output tokens "
    .. "for claude-opus-5-6"
local OPENROUTER_OFF = "Reasoning is mandatory for this endpoint and cannot be disabled."
local OPENROUTER_TOOL = "This model does not support forced tool use. Use automatic tool choice."

TestRunner:test("Anthropic's four refusals are read for what they refuse", function()
    local r = read("HTTP 400: " .. ANTHROPIC_OFF, OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_off", "thinking disabled")
    TestRunner:assertEqual(r.kind, "reasoning", "its kind")
    TestRunner:assertEqual(r.supported, nil, "no list of levels in it")
    r = read('HTTP 400: "thinking.type.between_tools" is not supported for this model.', OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_off", "the off between tool calls")
    r = read("HTTP 400: " .. ANTHROPIC_TOOL, FORCED)
    TestRunner:assertEqual(r and r.setting, "forced_tool", "a forced tool call")
    TestRunner:assertEqual(r.kind, "forced_tool", "its kind")
    r = read("HTTP 400: " .. ANTHROPIC_TEMPERATURE, {})
    TestRunner:assertEqual(r and r.setting, "temperature", "a temperature")
    TestRunner:assertEqual(r.kind, "temperature", "its kind")
    r = read("HTTP 400: " .. ANTHROPIC_LEVEL, on("xhigh"))
    TestRunner:assertEqual(r and r.setting, "effort", "a level")
    TestRunner:assertEqual(r.level, "xhigh", "the one that was sent")
    TestRunner:assertEqual(levels(r.supported), "low,medium,high,max", "and the levels it names, lowest first")
end)

TestRunner:test("OpenRouter's two refusals", function()
    local r = read("HTTP 400: " .. OPENROUTER_OFF, OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_off", "reasoning is mandatory")
    r = read("HTTP 400: " .. OPENROUTER_TOOL, FORCED)
    TestRunner:assertEqual(r and r.setting, "forced_tool", "no forced tool use")
    -- its older answer to the same call names nothing (2026-09-28, 2026-11-18)
    TestRunner:assertEqual(read("HTTP 400: Provider returned error", FORCED), nil,
        "a sentence that names nothing teaches nothing")
end)

-- The providers' own words as the capability file's comments quote them
-- (koassistant/request/model_constraints.lua); where a comment keeps a
-- fragment, the rest of the sentence is this test's.
TestRunner:test("the refusals other providers were probed with", function()
    local r = read("This model always engages in thinking and cannot be disabled; please use low, high, or max", OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_off", "Z.AI: always thinks")
    TestRunner:assertEqual(levels(r.supported), "low,high,max", "and the levels it asks for")
    r = read("reasoning_effort must be low, high, xhigh, max", OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_off", "Together: off sent, a list without it")
    TestRunner:assertEqual(levels(r.supported), "low,high,xhigh,max", "its levels")
    r = read("reasoning_effort must be low, high, xhigh, max", on("medium"))
    TestRunner:assertEqual(r and r.setting, "effort", "the same sentence for a level it lacks")
    TestRunner:assertEqual(levels(r.supported), "low,high,xhigh,max", "its levels")
    TestRunner:assertEqual(read("reasoning_effort must be low, high, xhigh, max", on("high")), nil,
        "and nothing where the level sent is one of them")
    r = read("HTTP 400: disabling thinking is not supported", OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_off", "a gateway's GLM")
    r = read("Model grok-x does not support parameter reasoningEffort.", on("low"))
    TestRunner:assertEqual(r and r.setting, "reasoning_param", "xAI: the parameter itself")
    r = read("Model grok-x does not support parameter reasoningEffort.", OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_param", "whatever was asked of it")
    r = read("Thinking level MINIMAL is not supported for this model.", on("minimal"))
    TestRunner:assertEqual(r and r.setting, "effort", "Gemini: one level")
    TestRunner:assertEqual(r.level, "minimal", "the level")
    TestRunner:assertEqual(r.supported, nil, "no list")
    r = read("invalid temperature: only 1 is allowed for this model", {})
    TestRunner:assertEqual(r and r.setting, "temperature", "Kimi: a temperature (left out, the model uses its own)")
    r = read("The tool_choice parameter does not support being set to required or object in thinking mode", FORCED)
    TestRunner:assertEqual(r and r.setting, "forced_tool", "Qwen: a forced call while thinking")
end)

TestRunner:test("other wordings of the same refusals", function()
    local r = read("Unsupported value: 'reasoning_effort' does not support 'none' with this model. "
        .. "Supported values are: 'low', 'medium', and 'high'.", OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_off", "an off value named in quotes")
    TestRunner:assertEqual(levels(r.supported), "low,medium,high", "the list after it")
    r = read("Unsupported parameter: 'reasoning_effort' is not supported with this model.", OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_param", "the parameter, named after the phrase")
    r = read("Unsupported parameter: 'reasoning_effort' is not supported with this model.", on("low"))
    TestRunner:assertEqual(r and r.setting, "reasoning_param", "with a level sent too")
    r = read("thinking: Extra inputs are not permitted", on("high"))
    TestRunner:assertEqual(r and r.setting, "reasoning_param", "the parameter, named before the phrase")
    r = read('Invalid JSON payload received. Unknown name "thinkingConfig" at \'generation_config\': '
        .. "Cannot find field.", on("low"))
    TestRunner:assertEqual(r and r.setting, "reasoning_param", "an unknown name")
    r = read("This model does not support thinking.", OFF)
    TestRunner:assertEqual(r and r.setting, "reasoning_param", "no reasoning at all")
    r = read("output_config.effort: Input should be 'low', 'medium', 'high' or 'max'", on("xhigh"))
    TestRunner:assertEqual(r and r.setting, "effort", "a validator's list")
    TestRunner:assertEqual(levels(r.supported), "low,medium,high,max", "its levels")
    r = read("reasoning_effort: 'high' is not a valid value", on("high"))
    TestRunner:assertEqual(r and r.setting, "effort", "the level in quotes, no list")
    TestRunner:assertEqual(r.level, "high", "the level")
    r = read("Unsupported parameter: 'temperature' is not supported with this model.", {})
    TestRunner:assertEqual(r and r.setting, "temperature", "a temperature as a parameter")
    r = read("Unsupported value: 'temperature' does not support 0.7 with this model. "
        .. "Only the default (1) value is supported.", {})
    TestRunner:assertEqual(r and r.setting, "temperature", "a temperature other than the model's own")
end)

-- Word for word from the servers of eight providers that were asked as if nobody knew them
-- (2026-12-27 and -28; tests/lib/blind_probe.lua): a level no server has, then a real one the
-- model does not take.
TestRunner:test("eight servers' lists of levels are read to their end", function()
    local OTHER = on("no-such-level")
    for _idx, case in ipairs({
        { "OpenAI", OTHER, "Unsupported value: 'reasoning_effort' does not support 'no-...vel' with this model. "
            .. "Supported values are: 'none', 'low', 'medium', 'high', and 'xhigh'.", "low,medium,high,xhigh" },
        { "DeepSeek, past a name of its own", OTHER, "Failed to deserialize the JSON body into the target type: "
            .. "reasoning_effort: unknown variant `no-such-level`, expected one of `none`, `minimal`, `low`, `medium`, "
            .. "`high`, `xhigh`, `ultra`, `max` at line 1 column 35", "minimal,low,medium,high,xhigh,max" },
        { "Groq, past 'default'", OTHER, "'reasoning_effort' : value is not one of the allowed values ['none','default',"
            .. "'minimal','low','medium','high','xhigh','max']", "minimal,low,medium,high,xhigh,max" },
        { "Groq, of this model", on("max"), "`reasoning_effort` must be one of `low`, `medium`, or `high`",
            "low,medium,high" },
        { "Mistral", OTHER, "reasoning_effort: Input should be 'none', 'minimal', 'low', 'medium', 'high', 'xhigh' or 'max'",
            "minimal,low,medium,high,xhigh,max" },
        { "Mistral, of this model", on("max"), "reasoning_effort='max' is not supported for this model. Must be one of "
            .. "(<ReasoningEffort.none: 'none'>, <ReasoningEffort.high: 'high'>)", "high" },
        { "Together, up to the words after them", OTHER, "DeepSeek V4.1 reasoning effort must be none, low, medium, high, "
            .. "xhigh, max or an integer budget from 1 to 100 (the minimal alias is accepted)", "low,medium,high,xhigh,max" },
        { "Qwen", OTHER, "'reasoning_effort' must be one of: 'none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'",
            "minimal,low,medium,high,xhigh,max" },
        { "MiniMax, and a number of its own behind them", OTHER, "invalid params, invalid reasoning_effort: "
            .. "\"no-such-level\" (allowed: low, medium, high, xhigh, max) (2013)", "low,medium,high,xhigh,max" },
        { "NanoGPT", OTHER, "Invalid value for reasoning_effort on model \"z-ai/glm-5.3-flash\": \"no-such-level\". "
            .. "Supported values are: low, high, max.", "low,high,max" },
    }) do
        local r = read("HTTP 400: " .. case[3], case[2])
        TestRunner:assertEqual(r and r.setting, "effort", case[1])
        TestRunner:assertEqual(levels(r.supported), case[4], case[1] .. ": its levels")
    end
end)

TestRunner:test("a setting named right before the words that refuse it", function()
    for _idx, sentence in ipairs({ "reasoning_effort is not enabled for this model", "property 'reasoning' is unsupported",
            "property 'chat_template_kwargs' is unsupported", "chat_template_kwargs: Extra inputs are not permitted" }) do
        local r = read("HTTP 400: " .. sentence, on("high"))
        TestRunner:assertEqual(r and r.setting, "reasoning_param", sentence)
    end
    -- a path's last word counts: one value of it is refused, not the setting
    local r = read("HTTP 400: `thinking.type.enabled` is not supported for this model.", on("high"))
    TestRunner:assertTrue(not r or r.setting ~= "reasoning_param", "a value")
    -- what is not allowed is no list of what is
    r = read("HTTP 400: 'high' is no reasoning_effort of this model (not allowed: high, max), invalid", on("high"))
    TestRunner:assertEqual(r and r.setting, "effort", "a level")
    TestRunner:assertEqual(r.supported, nil, "and none named in its place")
    -- OpenAI's words about tools name the setting and refuse no value of it
    TestRunner:assertEqual(read("HTTP 400: On this model, function tools conflict with the default 'reasoning_effort' in Chat "
        .. "Completions. To disable reasoning in Chat, set 'reasoning_effort' to 'none'. For reasoning across tool turns, "
        .. "check whether /v1/responses supports your model and settings.", on("high")), nil, "tools beside reasoning")
end)

-- The bodies as they come: OpenAI's own (its "param"), a FastAPI host's list (its "loc"),
-- and a vLLM server of before 2026, whose text holds the whole of it and repeats the
-- refused value behind the list.
TestRunner:test("a setting that only a field beside the sentence names", function()
    local BaseHandler = require("koassistant.api.base")
    local VLLM = "{\"error\":{\"message\":\"1 validation error:\\n  {'type': 'literal_error', 'loc': ('body', 'reasoning_effort'), "
        .. "'msg': \\\"Input should be 'low', 'medium' or 'high'\\\", 'input': '%s', 'ctx': {'expected': \\\"'low', 'medium' "
        .. "or 'high'\\\"}}\",\"type\":\"Bad Request\",\"param\":null,\"code\":400}}"
    for _idx, case in ipairs({
        { "OpenAI, off", OFF, [[{"error":{"message":"Invalid value: 'none'. Supported values are: 'low', 'medium', and 'high'.",
            "type":"invalid_request_error","param":"reasoning_effort","code":"invalid_value"}}]], "reasoning_off", "low,medium,high" },
        { "OpenAI, a level", on("max"), [[{"error":{"message":"Invalid value: 'max'. Supported values are: 'none', 'low', and 'high'.",
            "type":"invalid_request_error","param":"reasoning.effort","code":"invalid_value"}}]], "effort", "low,high" },
        { "FastAPI, off", OFF, [[{"detail":[{"type":"literal_error","loc":["body","reasoning_effort"],
            "msg":"Input should be 'low', 'medium' or 'high'","input":"none"}]}]], "reasoning_off", "low,medium,high" },
        { "FastAPI, the setting itself", on("high"), [[{"detail":[{"type":"extra_forbidden","loc":["body","reasoning_effort"],
            "msg":"Extra inputs are not permitted","input":"high"}]}]], "reasoning_param" },
        { "vLLM, off", OFF, VLLM:format("none"), "reasoning_off", "low,medium,high" },
        { "vLLM, a level", on("max"), VLLM:format("max"), "effort", "low,medium,high" },
        { "a temperature", { temperature = true }, [[{"error":{"message":"Unsupported value: only the default is supported.",
            "param":"temperature"}}]], "temperature" },
        { "a forced call", FORCED, [[{"error":{"message":"Unsupported value.","param":"tool_choice"}}]], "forced_tool" },
        { "another field: nothing", OFF, [[{"error":{"message":"Invalid value: 'none'. Supported values are: 'low' and 'high'.",
            "param":"verbosity"}}]] },
        { "no field at all: nothing", OFF, [[{"error":{"message":"Invalid value: 'none'. Supported values are: 'low' and 'high'.",
            "param":null}}]] },
    }) do
        local r = read(BaseHandler.formatNon200(400, case[3]), case[2])
        TestRunner:assertEqual(r and r.setting, case[4], case[1])
        TestRunner:assertEqual(r and r.supported and levels(r.supported), case[5], case[1] .. ": its levels")
    end
end)

TestRunner:test("the status and the wrapping around the sentence", function()
    local function setting(text, carried)
        local r = read(text, carried)
        return r and r.setting
    end
    TestRunner:assertEqual(setting(OPENROUTER_OFF, OFF), "reasoning_off", "the bare sentence")
    TestRunner:assertEqual(setting("HTTP 422: " .. OPENROUTER_OFF, OFF), "reasoning_off", "a 422")
    TestRunner:assertEqual(setting("Error 400: " .. OPENROUTER_OFF, OFF), "reasoning_off", "the other transport")
    TestRunner:assertEqual(setting("openrouter/newlab/m1: HTTP 400: " .. OPENROUTER_OFF,
        { reasoning = "off", provider = "openrouter", model = "newlab/m1" }), "reasoning_off",
        "with the provider and model before it")
    for _idx, status in ipairs({ "401", "403", "404", "429", "500", "503" }) do
        TestRunner:assertEqual(setting("HTTP " .. status .. ": " .. OPENROUTER_OFF, OFF), nil, "never a " .. status)
        TestRunner:assertEqual(setting("openrouter/newlab/m1: HTTP " .. status .. ": " .. OPENROUTER_OFF, OFF), nil,
            "nor one behind the names")
    end
    -- the hints the plugin adds after a blank line are not the provider's words
    TestRunner:assertEqual(setting("HTTP 400: The request body is invalid.\n\nTip: this model does not support "
        .. "thinking; a temperature is not supported either.", OFF), nil, "a hint teaches nothing")
    TestRunner:assertEqual(setting("", OFF), nil, "an empty text")
    TestRunner:assertEqual(setting(nil, OFF), nil, "no text")
    TestRunner:assertEqual(setting(OPENROUTER_OFF, nil), nil, "nothing known of what was carried")
end)

TestRunner:test("only a setting this request carried is read as refused", function()
    TestRunner:assertEqual(read(OPENROUTER_OFF, on("low")), nil, "off refused, but this request asked for a level")
    TestRunner:assertEqual(read(ANTHROPIC_OFF, on("low")), nil, "even where the sentence names that level")
    TestRunner:assertEqual(read(OPENROUTER_OFF, {}), nil, "nothing said about reasoning: nothing to learn")
    TestRunner:assertEqual(read(ANTHROPIC_TOOL, {}), nil, "no forced call was sent")
    TestRunner:assertEqual(read(ANTHROPIC_TOOL, OFF), nil, "nor is it a refusal of reasoning")
    TestRunner:assertEqual(read(ANTHROPIC_TEMPERATURE, { temperature = false }), nil, "no temperature was sent")
    TestRunner:assertEqual(read(ANTHROPIC_LEVEL, on("high")), nil, "the level sent is one it takes")
    TestRunner:assertEqual(read(ANTHROPIC_LEVEL, { reasoning = "on" }), nil, "no level was sent")
    -- a list that holds "none": off is not what was refused
    TestRunner:assertEqual(read("reasoning_effort must be one of: none, low, medium, high", OFF), nil,
        "a field that takes none")
    local r = read("reasoning_effort must be one of: none, low, medium, high", on("xhigh"))
    TestRunner:assertEqual(r and r.setting, "effort", "the same list for a level outside it")
    TestRunner:assertEqual(levels(r.supported), "low,medium,high", "its levels")
end)

-- Anthropic's refusal of a beta's name it does not know (its live API, 2026-12-22)
local COUNT_HEADER = "Unexpected value(s) `thinking-token-count-2026-05-13` for the `anthropic-beta` header. "
    .. "Please consult our documentation at platform.claude.com/docs or try again without the header."

TestRunner:test("the running count refused: read as its own, only where the request asked for it", function()
    for name, text in pairs({
        ["the header"] = COUNT_HEADER,
        ["the header, wrapped"] = "HTTP 400: " .. COUNT_HEADER .. "\n\nTip: something else",
        ["an account that may not use it"] = "The beta feature thinking-token-count-2026-05-13 is not available "
            .. "for this organization.",
    }) do
        for reasoning, carried in pairs({
            ["nothing said about reasoning"] = { thinking_count = true },
            ["a level"] = { thinking_count = true, reasoning = "on", effort = "high" },
            ["the lowest level"] = { thinking_count = true, reasoning = "on", effort = "low" },
        }) do
            local refusal = read(text, carried)
            TestRunner:assertEqual(refusal and refusal.setting, "thinking_count", name .. ", " .. reasoning)
            TestRunner:assertEqual(refusal and refusal.kind, "thinking_count", name .. ", " .. reasoning .. ": a kind of its own")
        end
        local other = read(text, { reasoning = "on", effort = "high" })
        TestRunner:assertTrue(other == nil or other.setting ~= "thinking_count", name .. ": never of a request without it")
    end
    -- what else such a request can be refused for is still read as what it is
    TestRunner:assertEqual(read(ANTHROPIC_TEMPERATURE, { thinking_count = true }).setting, "temperature", "a temperature")
    TestRunner:assertEqual(read(ANTHROPIC_LEVEL, { thinking_count = true, reasoning = "on", effort = "xhigh" }).setting,
        "effort", "a level")
    for _idx, text in ipairs({ "HTTP 429: " .. COUNT_HEADER, "HTTP 401: " .. COUNT_HEADER, "Overloaded",
            "messages.3.content.0: `thinking` blocks in the latest assistant message cannot be modified." }) do
        TestRunner:assertEqual(read(text, { thinking_count = true }), nil, text)
    end
end)

TestRunner:test("the thinking of a lookup's turn asked for: read only where the request left it out", function()
    for _idx, sentence in ipairs({
        "thinking is enabled but reasoning_content is missing in assistant tool call message at index 2",
        "The `reasoning_content` in the thinking mode must be passed back to the API.",
        "Missing `reasoning_content` field in the assistant message at message index 2.",
        "messages[1]: reasoning_content is required for tool call turns in thinking mode",
    }) do
        local r = read("HTTP 400: " .. sentence, { thinking_left_out = true, reasoning = "on", effort = "high" })
        TestRunner:assertEqual(r and r.setting, "thinking_back", sentence)
        TestRunner:assertEqual(read("HTTP 400: " .. sentence, on("high")), nil, "no such turn: " .. sentence)
    end
    -- another refusal of such a request is read as ever
    local r = read("HTTP 400: " .. OPENROUTER_OFF, { thinking_left_out = true, reasoning = "off" })
    TestRunner:assertEqual(r and r.setting, "reasoning_off")
end)

TestRunner:test("what must teach nothing", function()
    for _idx, carried in ipairs({ OFF, on("high"), on("low"), FORCED, {} }) do
        -- a size refusal is the other repair's
        TestRunner:assertEqual(read("HTTP 400: " .. ANTHROPIC_SIZE, carried), nil, "a size refusal")
        -- replayed thinking blocks (Anthropic's two sentences)
        TestRunner:assertEqual(read("HTTP 400: invalid_request_error: messages.1.content.0: Invalid `signature` in "
            .. "`thinking` block", carried), nil, "a thinking block's signature")
        TestRunner:assertEqual(read("HTTP 400: invalid_request_error: messages.3.content.0.type: Expected `thinking` or "
            .. "`redacted_thinking`, but found `text`. When `thinking` is enabled, a final `assistant` message must "
            .. "start with a thinking block (preceeding the lastmost set of `tool_use` and `tool_result` blocks). We "
            .. "recommend you include thinking blocks from previous turns. To avoid this requirement, disable "
            .. "`thinking`.", carried), nil, "a missing thinking block")
        -- a temperature refused for its value or under a condition
        TestRunner:assertEqual(read("Temperature should be in [0.0, 2.0)", carried), nil, "a temperature out of range")
        TestRunner:assertEqual(read("`temperature` may only be set to 1 when thinking is enabled.", carried), nil,
            "a temperature refused while thinking")
        -- the tools themselves, a sentence that names nothing, another parameter
        TestRunner:assertEqual(read("tool calling is not supported with this model", carried), nil, "no tools at all")
        TestRunner:assertEqual(read("HTTP 400: invalid request", carried), nil, "a sentence that names nothing")
        TestRunner:assertEqual(read("Unsupported parameter: 'tools' is not supported with reasoning models.", carried),
            nil, "another parameter, refused beside the word reasoning")
        TestRunner:assertEqual(read("max_tokens must be at least 1024 when reasoning effort is high", carried), nil,
            "a rule about the answer's length")
        TestRunner:assertEqual(read("`thinking.type.enabled` is not supported for this model. Use "
            .. "`thinking.type.adaptive` and `output_config.effort` to control thinking behavior.", on(nil)), nil,
            "a thinking budget (no level was sent)")
    end
end)

TestRunner:test("a model's own name is no word of the sentence", function()
    local text = "The model grok-4-fast-non-reasoning is not supported for this request."
    local with_name = read(text, { reasoning = "off" })
    TestRunner:assertEqual(with_name and with_name.setting, "reasoning_param",
        "the premise: read with the name in it, it says reasoning is not supported")
    TestRunner:assertEqual(read(text, { reasoning = "off", model = "grok-4-fast-non-reasoning" }), nil,
        "the name is taken out first")
    TestRunner:assertEqual(read("custom_thinking_lab/m1: HTTP 400: this request is not supported",
        { reasoning = "off", provider = "custom_thinking_lab", model = "m1" }), nil, "and the provider's")
    -- a name that holds the level that was sent
    TestRunner:assertEqual(read("effort is not valid for 'newlab-high'", { reasoning = "on", effort = "high",
        model = "newlab-high" }), nil, "a level's name inside the model's")
end)

-- ── The lesson ──────────────────────────────────────────────────────────────

print("  [the lesson]")

TestRunner:test("each refusal is kept as its lesson, in the file, per exact id", function()
    withStore(function()
        local function learn(text, carried)
            return ModelConstraints.learnFromRefusal("openrouter", "newlab/m1", read(text, carried))
        end
        TestRunner:assertEqual(#ModelOverrides.learnedModels("openrouter"), 0, "nothing learned yet")
        local lesson = learn(OPENROUTER_OFF, OFF)
        TestRunner:assertEqual(lesson and lesson.can_disable, false, "off refused")
        TestRunner:assertEqual(lesson.efforts, nil, "no levels in that sentence")
        TestRunner:assertEqual(learn(OPENROUTER_TOOL, FORCED).forced_tool, false, "a forced call refused")
        TestRunner:assertEqual(learn(ANTHROPIC_TEMPERATURE, {}).temperature, false, "a temperature refused")
        TestRunner:assertEqual(levels(learn(ANTHROPIC_LEVEL, on("xhigh")).efforts), "low,medium,high,max",
            "the levels a refusal names")
        TestRunner:assertEqual(levels(learn("Thinking level MINIMAL is not supported for this model.",
            on("minimal")).no_efforts), "minimal", "a level refused with no list")
        TestRunner:assertEqual(learn("x does not support parameter reasoningEffort", OFF).reasoning_param, false,
            "the parameter refused")
        TestRunner:assertEqual(learn(COUNT_HEADER, { thinking_count = true }).thinking_count, false, "the count refused")
        TestRunner:assertEqual(ModelConstraints.learnFromRefusal("openrouter", "newlab/m1", nil), nil, "no refusal")
        TestRunner:assertEqual(ModelConstraints.learnFromRefusal("openrouter", nil,
            { setting = "temperature" }), nil, "no model")

        ModelOverrides._setDerivedForTests(nil)  -- forget: the next read loads the file
        local back = ModelOverrides.learned("openrouter", "newlab/m1")
        TestRunner:assertTrue(back ~= nil, "read back from the file")
        TestRunner:assertEqual(back.can_disable, false, "can_disable")
        TestRunner:assertEqual(back.forced_tool, false, "forced_tool")
        TestRunner:assertEqual(back.temperature, false, "temperature")
        TestRunner:assertEqual(back.reasoning_param, false, "reasoning_param")
        TestRunner:assertEqual(back.thinking_count, false, "thinking_count")
        TestRunner:assertEqual(levels(back.efforts), "low,medium,high,max", "efforts")
        TestRunner:assertEqual(levels(back.no_efforts), "minimal", "no_efforts")
        TestRunner:assertTrue(type(back.at) == "number" and back.at > 0, "when it was learned")
        TestRunner:assertEqual(#ModelOverrides.learnedModels("openrouter"), 1, "the provider has a lesson, on one model")
        TestRunner:assertEqual(#ModelOverrides.learnedModels("anthropic"), 0, "another provider has none")
        TestRunner:assertEqual(ModelOverrides.learned("openrouter", "newlab/m10"), nil, "never by the name's start")
        TestRunner:assertEqual(ModelOverrides.learned("openrouter", "newlab/m"), nil, "nor by a shorter name")
        TestRunner:assertEqual(ModelOverrides.learned("opencode", "newlab/m1"), nil, "nor for another provider")
    end)
end)

TestRunner:test("lessons add up, and the store's other writers keep them", function()
    withStore(function()
        TestRunner:assertTrue(ModelOverrides.recordLearned("groq", "newlab-x", { no_efforts = { "minimal" } }), "one")
        TestRunner:assertTrue(ModelOverrides.recordLearned("groq", "newlab-x", { no_efforts = { "xhigh", "minimal" } }),
            "two")
        TestRunner:assertEqual(levels(ModelOverrides.learned("groq", "newlab-x").no_efforts), "minimal,xhigh",
            "refused levels add up, each once")
        ModelOverrides.recordLearned("groq", "newlab-x", { efforts = { "low", "high" } })
        ModelOverrides.recordLearned("groq", "newlab-x", { efforts = { "low", "medium" }, forced_tool = false })
        local learned = ModelOverrides.learned("groq", "newlab-x")
        TestRunner:assertEqual(levels(learned.efforts), "low,medium", "the newest list of levels is the provider's word")
        TestRunner:assertEqual(learned.forced_tool, false, "beside the earlier lessons")
        TestRunner:assertEqual(levels(learned.no_efforts), "minimal,xhigh", "which stay")
        -- a learned entry alone says nothing about the wire parameters
        TestRunner:assertEqual(ModelOverrides.derivedParam("groq", "newlab-x", "tools"), nil, "no opinion on tools")
        -- the other writers of the same entry
        TestRunner:assertTrue(ModelOverrides.recordDerivedMaxOutput("groq", "newlab-x", 8192), "a learned length")
        TestRunner:assertTrue(ModelOverrides.recordStated("groq", { ["newlab-x"] = { tools = true } }), "a statement")
        TestRunner:assertTrue(ModelOverrides.recordDerived("groq", "newlab-x", { tools = true }), "fetched parameters")
        ModelOverrides._setDerivedForTests(nil)
        learned = ModelOverrides.learned("groq", "newlab-x")
        TestRunner:assertEqual(learned and learned.forced_tool, false, "the lesson is still there, from the file")
        TestRunner:assertEqual(levels(learned.efforts), "low,medium", "with its levels")
        TestRunner:assertEqual(ModelOverrides.derivedMaxOutput("groq", "newlab-x"), 8192, "beside the length")
        TestRunner:assertEqual(ModelOverrides.stated("groq", "newlab-x").tools, true, "the statement")
        TestRunner:assertEqual(ModelOverrides.derivedParam("groq", "newlab-x", "tools"), true, "and the parameters")
        -- nothing to record
        TestRunner:assertEqual(ModelOverrides.recordLearned("groq", "newlab-x", {}), false, "an empty lesson")
        TestRunner:assertEqual(ModelOverrides.recordLearned("groq", "", { temperature = false }), false, "no model")
    end)
end)

-- Runs fn(set) with a clock of its own: set(day) turns it
local function withClock(fn)
    local real = os.time
    local now = 1000
    os.time = function(t) if t then return real(t) end return now end  --luacheck: ignore 122
    local ok, err = pcall(fn, function(day) now = day end)
    os.time = real  --luacheck: ignore 122
    if not ok then error(err, 0) end
end

TestRunner:test("each lesson keeps its own day, from the file too", function()
    withStore(function()
        withClock(function(day)
            ModelOverrides.recordLearned("groq", "newlab-x", { temperature = false, no_efforts = { "max" } })
            day(2000)
            ModelOverrides.recordLearned("groq", "newlab-x", { context = 8192 })
            day(3000)
            ModelOverrides.recordLearned("groq", "newlab-x", { no_efforts = { "xhigh" } })
            ModelOverrides.recordDerivedMaxOutput("groq", "newlab-x", 4096)
            for _idx, from in ipairs({ "as it was learned", "from the file" }) do
                local learned = ModelOverrides.learned("groq", "newlab-x")
                TestRunner:assertEqual(ModelOverrides.dayOf(learned, "temperature"), 1000, "the first " .. from)
                TestRunner:assertEqual(ModelOverrides.dayOf(learned, "context"), 2000, "the second " .. from)
                TestRunner:assertEqual(ModelOverrides.dayOf(learned, "no_efforts"), 3000, "one that was added to " .. from)
                TestRunner:assertEqual(ModelOverrides.dayOf(learned, "tools"), nil, "none for what was not learned")
                TestRunner:assertEqual(ModelOverrides.derivedDays("groq", "newlab-x"), 3000, "the longest answer's " .. from)
                ModelOverrides._setDerivedForTests(nil)
            end
            TestRunner:assertEqual(ModelOverrides.dayOf({ at = 5, tools = false }, "tools"), 5,
                "a record from before the days were kept has one for all")
            -- the lessons a test tries again go, and the others keep their days
            day(4000)
            ModelOverrides.recordTested("groq", "newlab-x", { context = 32768, reasoning = false })
            local learned = ModelOverrides.learned("groq", "newlab-x")
            TestRunner:assertEqual(learned.context, nil, "the window was found anew")
            TestRunner:assertEqual(learned.no_efforts, nil, "so was the reasoning")
            TestRunner:assertEqual(ModelOverrides.dayOf(learned, "temperature"), 1000, "what it did not try stays, and its day")
            ModelOverrides.recordTested("groq", "newlab-x", { max_output = 9000 })
            TestRunner:assertEqual(ModelOverrides.derivedDays("groq", "newlab-x"), nil, "the learned length went, with its day")
        end)
    end)
end)

TestRunner:test("what a later test could not tell keeps the day it was found on", function()
    withStore(function()
        withClock(function(day)
            ModelOverrides.recordTested("groq", "newlab-x", { tools = true, pictures = true, max_output = 4096 })
            day(2000)
            ModelOverrides.recordTested("groq", "newlab-x", { tools = false })
            for _idx, from in ipairs({ "as it was found", "from the file" }) do
                local tested = ModelOverrides.tested("groq", "newlab-x")
                TestRunner:assertEqual(ModelOverrides.dayOf(tested, "tools"), 2000, "the later finding " .. from)
                TestRunner:assertEqual(ModelOverrides.dayOf(tested, "pictures"), 1000, "the earlier one " .. from)
                TestRunner:assertEqual(ModelOverrides.dayOf(tested, "max_output"), 1000, "and its other one " .. from)
                ModelOverrides._setDerivedForTests(nil)
            end
        end)
    end)
end)

TestRunner:test("a window a refusal named is kept; at a server the reader runs until KOReader closes", function()
    withStore(function()
        local home = { custom_providers = { { id = "custom_home", api_key_required = false }, { id = "custom_paid" } } }
        TestRunner:assertTrue(ModelConstraints.learnWindow("groq", "newlab-x", 32768, home), "a provider")
        TestRunner:assertTrue(ModelConstraints.learnWindow("custom_paid", "m", 32768, home), "a server with a key")
        TestRunner:assertTrue(ModelConstraints.learnWindow("custom_home", "m", 8192, home), "one without")
        TestRunner:assertTrue(ModelConstraints.learnWindow("ollama", "m", 8192, home), "Ollama")
        TestRunner:assertTrue(ModelConstraints.learnWindow("ollama", "m:cloud", 262144, home), "its cloud")
        ModelOverrides.recordLearned("custom_home", "m", { temperature = false })
        TestRunner:assertFalse(ModelConstraints.learnWindow("groq", "newlab-x", 12, home), "no real window")
        TestRunner:assertFalse(ModelConstraints.learnWindow("groq", "newlab-x", nil, home), "none named")
        TestRunner:assertEqual(ModelConstraints.learnedWindow("custom_home", "m"), 8192, "it counts for now")
        TestRunner:assertEqual(ModelConstraints.contextWindow("custom_home", "m"), 8192, "for whoever asks")
        ModelOverrides._setDerivedForTests(nil)  -- KOReader is opened again
        TestRunner:assertEqual(ModelConstraints.learnedWindow("groq", "newlab-x"), 32768, "kept")
        TestRunner:assertEqual(ModelConstraints.learnedWindow("custom_paid", "m"), 32768, "kept")
        TestRunner:assertEqual(ModelConstraints.learnedWindow("ollama", "m:cloud"), 262144, "kept")
        TestRunner:assertEqual(ModelConstraints.learnedWindow("custom_home", "m"), nil, "it may be set to more by now")
        TestRunner:assertEqual(ModelOverrides.learned("custom_home", "m").temperature, false, "the lesson beside it is kept")
        TestRunner:assertEqual(ModelOverrides.learned("ollama", "m"), nil, "nothing else was learned there")
        TestRunner:assertEqual(#ModelOverrides.learnedModels("ollama"), 1, "so it is no model with a lesson")
        -- a provider's list does not undo it, an answer that is longer does
        ModelOverrides.recordStated("groq", { ["newlab-x"] = { context = 131072 } })
        TestRunner:assertEqual(ModelConstraints.contextWindow("groq", "newlab-x"), 32768, "the refusal over the list")
        TestRunner:assertFalse(ModelOverrides.outgrewWindow("groq", "newlab-x", 32768), "as long as the window")
        TestRunner:assertFalse(ModelOverrides.outgrewWindow("groq", "newlab-x", nil), "nothing was counted")
        TestRunner:assertTrue(ModelOverrides.outgrewWindow("groq", "newlab-x", 32769), "one token more")
        TestRunner:assertFalse(ModelOverrides.outgrewWindow("groq", "newlab-x", 32769), "once")
        TestRunner:assertEqual(ModelConstraints.contextWindow("groq", "newlab-x"), 131072, "the list's again")
        ModelOverrides._setDerivedForTests(nil)
        TestRunner:assertEqual(ModelOverrides.learned("groq", "newlab-x"), nil, "in the file too")
    end)
end)

TestRunner:test("a lesson is forgotten per model or for the whole provider, in the file too", function()
    withStore(function()
        ModelOverrides.recordLearned("groq", "a", { temperature = false })
        ModelOverrides.recordLearned("groq", "b", { forced_tool = false })
        ModelOverrides.recordLearned("groq", "c", { can_disable = false })
        ModelOverrides.recordDerivedMaxOutput("groq", "c", 4096)
        ModelOverrides.recordLearned("mistral", "a", { temperature = false })
        local listed = ModelOverrides.learnedModels("groq")
        TestRunner:assertEqual(#listed, 3, "the provider's models with a lesson")
        TestRunner:assertEqual(listed[1].model .. listed[2].model .. listed[3].model, "abc", "in the order of their ids")
        TestRunner:assertEqual(listed[3].learned.can_disable, false, "each with its record")
        TestRunner:assertEqual(#ModelOverrides.learnedModels("nobody"), 0, "none for a provider with no entries")
        TestRunner:assertEqual(ModelOverrides.forgetLearned("groq", { "a", "nobody" }), 1, "one of the two named had one")
        TestRunner:assertEqual(ModelOverrides.learned("groq", "a"), nil, "gone")
        TestRunner:assertTrue(ModelOverrides.learned("groq", "b") ~= nil, "the others stay")
        TestRunner:assertEqual(ModelOverrides.forgetLearned("groq"), 2, "the whole provider: the two left")
        TestRunner:assertEqual(#ModelOverrides.learnedModels("groq"), 0, "nothing left for it")
        TestRunner:assertEqual(ModelOverrides.forgetLearned("groq"), 0, "nothing more to forget")
        TestRunner:assertEqual(ModelOverrides.forgetLearned("nobody"), 0, "a provider with no entries")
        ModelOverrides._setDerivedForTests(nil)
        TestRunner:assertEqual(#ModelOverrides.learnedModels("groq"), 0, "forgotten in the file")
        TestRunner:assertEqual(ModelOverrides.derivedMaxOutput("groq", "c"), 4096, "the learned length stays")
        TestRunner:assertTrue(ModelOverrides.learned("mistral", "a") ~= nil, "another provider's lesson stays")
    end)
end)

-- ── The corrected model ─────────────────────────────────────────────────────

print("  [the corrected model]")

TestRunner:test("off refused: Off and Minimal send the lowest level from then on", function()
    local before = off("openrouter", "newlab/m1")
    TestRunner:assertEqual(before.mode, "off", "the premise: an unlisted model on OpenRouter is turned off")
    withLessons({ openrouter = { ["newlab/m1"] = { can_disable = false } } }, function()
        local profile = ModelConstraints.getReasoningProfile("openrouter", "newlab/m1")
        TestRunner:assertEqual(profile.learned, true, "the profile says it was corrected")
        TestRunner:assertEqual(profile.can_disable, false, "cannot be turned off")
        TestRunner:assertEqual(profile.default_state, "on", "and reasons")
        local decision = off("openrouter", "newlab/m1")
        TestRunner:assertEqual(decision.mode, "on", "an action's off stays on")
        TestRunner:assertEqual(decision.effort, profile.options[1], "at the lowest level")
        local stance = ModelConstraints.resolveReasoning("openrouter", "newlab/m1", { global_stance = "minimal" })
        TestRunner:assertEqual(stance.mode, "on", "Minimal too")
        TestRunner:assertEqual(stance.effort, profile.options[1], "at the lowest level")
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("openrouter", "newlab/m1",
            { global_stance = "maximum" }).effort, profile.options[#profile.options], "Maximum as before")
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("openrouter", "newlab/m1", {}).send_nothing, true,
            "the Default stance still sends nothing")
        -- another model of the same provider is untouched
        TestRunner:assertEqual(off("openrouter", "newlab/m2").mode, "off", "its neighbour is still turned off")
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("openrouter", "newlab/m2").learned, nil,
            "and its profile is the catch-all's own")
    end)
    TestRunner:assertEqual(off("openrouter", "newlab/m1").mode, "off", "and without the lesson it is off again")
end)

TestRunner:test("the levels a refusal named are the model's levels", function()
    withLessons({ openrouter = {
        ["newlab/named"] = { can_disable = false, efforts = { "low", "high", "max" } },
        ["newlab/refused"] = { no_efforts = { "low" } },
        ["newlab/top"] = { efforts = { "xhigh", "max" } },
    } }, function()
        local named = ModelConstraints.getReasoningProfile("openrouter", "newlab/named")
        TestRunner:assertEqual(levels(named.options), "low,high,max", "the named levels")
        TestRunner:assertEqual(named.default_option, "high", "the default level stays where the model has it")
        local function wished(model, effort)
            return ModelConstraints.resolveReasoning("openrouter", model,
                { action_override = { force = "on", effort = effort } }).effort
        end
        TestRunner:assertEqual(wished("newlab/named", "medium"), "low", "medium: the nearest one below")
        TestRunner:assertEqual(wished("newlab/named", "xhigh"), "high", "xhigh: high")
        TestRunner:assertEqual(off("openrouter", "newlab/named").effort, "low", "off: its lowest")
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("openrouter", "newlab/named",
            { global_stance = "maximum" }).effort, "max", "Maximum: its highest")
        -- a level refused with no list: the others stay
        local base = ModelConstraints.getReasoningProfile("openrouter", "newlab/untouched")
        local refused = ModelConstraints.getReasoningProfile("openrouter", "newlab/refused")
        TestRunner:assertEqual(#refused.options, #base.options - 1, "one level fewer than the catch-all")
        TestRunner:assertEqual(wished("newlab/refused", "low"), refused.options[1], "the refused level: the lowest left")
        TestRunner:assertEqual(off("openrouter", "newlab/refused").mode, "off", "off is still off")
        -- only high levels: a low wish is the lowest of them, the default level one of them
        local top = ModelConstraints.getReasoningProfile("openrouter", "newlab/top")
        TestRunner:assertEqual(top.default_option, "xhigh", "the default level is one it has")
        TestRunner:assertEqual(wished("newlab/top", "low"), "xhigh", "a low wish: its lowest")
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("openrouter", "newlab/top",
            { global_stance = "minimal" }).mode, "off", "Minimal is still off (nothing said it cannot be)")
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("openrouter", "newlab/top",
            { global_stance = "maximum" }).effort, "max", "Maximum: the new top")
    end)
end)

TestRunner:test("the parameter refused: nothing about reasoning is sent again", function()
    withLessons({ openrouter = { ["newlab/plain"] = { reasoning_param = false } } }, function()
        local profile = ModelConstraints.getReasoningProfile("openrouter", "newlab/plain")
        TestRunner:assertEqual(profile.axis, "none", "nothing to steer")
        TestRunner:assertEqual(profile.learned, true, "by a lesson")
        for _idx, layers in ipairs({ { action_override = { force = "off" } }, { global_stance = "minimal" },
                { global_stance = "maximum" }, { action_override = { force = "on", effort = "high" } }, {} }) do
            TestRunner:assertEqual(ModelConstraints.resolveReasoning("openrouter", "newlab/plain", layers).send_nothing,
                true, "nothing is sent")
        end
    end)
end)

TestRunner:test("a listed model is corrected too, and only what the lesson says", function()
    local listed = "claude-haiku-5-5"
    TestRunner:assertTrue(ModelConstraints.isListed("anthropic", listed), "the premise: a model the plugin lists")
    TestRunner:assertEqual(off("anthropic", listed).mode, "off", "the premise: its row turns it off")
    local tools_before = ModelConstraints.supportsCapability("anthropic", listed, "tools")
    local row = ModelConstraints.getReasoningProfile("anthropic", listed)
    withLessons({ anthropic = { [listed] = { can_disable = false } } }, function()
        local decision = off("anthropic", listed)
        TestRunner:assertEqual(decision.mode, "on", "off stays on")
        TestRunner:assertEqual(decision.effort, row.options[1], "at its row's lowest level")
        local profile = ModelConstraints.getReasoningProfile("anthropic", listed)
        TestRunner:assertEqual(profile.axis, row.axis, "the row's request shape")
        TestRunner:assertEqual(levels(profile.options), levels(row.options), "and its levels")
        TestRunner:assertEqual(profile.needs_no_sampling, row.needs_no_sampling, "and its sampling rule")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("anthropic", listed, "tools"), tools_before,
            "its tools as before")
        TestRunner:assertEqual(row.can_disable, true, "the row itself is not written to")
    end)
end)

TestRunner:test("the reader's own file comes before any lesson", function()
    ModelOverrides._setUserForTests({
        reasoning_profiles = { openrouter = { { match = "newlab/own", axis = "effort", default_state = "on",
            can_disable = true, can_enable = true, options = { "low", "high" }, default_option = "high",
            off_option = "none" } } },
        capabilities = { openrouter = { no_forced_tool_choice = { ["newlab/own"] = false } } },
        constraints = { openrouter = { ["newlab/own"] = { temperature = 0.3 } } },
    })
    local ok, err = pcall(withLessons, { openrouter = { ["newlab/own"] = {
        can_disable = false, forced_tool = false, temperature = false, efforts = { "max" } } } }, function()
        local profile = ModelConstraints.getReasoningProfile("openrouter", "newlab/own")
        TestRunner:assertEqual(profile.learned, nil, "the reader's profile, as written")
        TestRunner:assertEqual(off("openrouter", "newlab/own").mode, "off", "their off is off")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("openrouter", "newlab/own", "no_forced_tool_choice"),
            false, "their word on the forced call")
        TestRunner:assertEqual(ModelConstraints.apply("openrouter", "newlab/own", { temperature = 0.7 }).temperature,
            0.3, "their temperature")
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/own",
            { _reasoning = off("openrouter", "newlab/own"), openrouter_reasoning = { effort = "none" } }), nil,
            "and a baked request is left as it is")
    end)
    ModelOverrides._setUserForTests(false)
    if not ok then error(err, 0) end
end)

TestRunner:test("a forced call and a temperature refused: the capability every builder asks", function()
    for _idx, provider in ipairs({ "gemini", "groq", "custom_lab" }) do
        TestRunner:assertEqual(ModelConstraints.supportsCapability(provider, "newlab-x", "no_forced_tool_choice"),
            false, provider .. ": the premise, a forced call is sent")
        TestRunner:assertEqual(ModelConstraints.temperatureSupport(provider, "newlab-x"), "free",
            provider .. ": the premise, a temperature is sent")
    end
    withLessons({
        gemini = { ["newlab-x"] = { forced_tool = false, temperature = false } },
        groq = { ["newlab-x"] = { forced_tool = false } },
        custom_lab = { ["newlab-x"] = { temperature = false } },
    }, function()
        TestRunner:assertEqual(ModelConstraints.supportsCapability("gemini", "newlab-x", "no_forced_tool_choice"), true,
            "gemini: no forced call")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("groq", "newlab-x", "no_forced_tool_choice"), true,
            "groq: no forced call")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("custom_lab", "newlab-x", "no_forced_tool_choice"),
            false, "a temperature lesson says nothing of a forced call")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("groq", "newlab-x", "no_sampling_params"), false,
            "nor the other way round")
        TestRunner:assertEqual(ModelConstraints.temperatureSupport("gemini", "newlab-x"), "rejected",
            "the settings show the temperature as refused")
        TestRunner:assertEqual(ModelConstraints.temperatureSupport("custom_lab", "newlab-x"), "rejected",
            "for a reader's own server too")
        local params, adjustments = ModelConstraints.apply("custom_lab", "newlab-x", { temperature = 0.7, top_p = 0.9 })
        TestRunner:assertEqual(params.temperature, nil, "the temperature is left out")
        TestRunner:assertEqual(params.top_p, 0.9, "nothing else is")
        TestRunner:assertTrue(adjustments and adjustments.temperature ~= nil, "and the change is on record")
        ModelConstraints.logAdjustments("custom_lab", adjustments)  -- prints a nil value without failing
        TestRunner:assertEqual(ModelConstraints.apply("custom_lab", "newlab-y", { temperature = 0.7 }).temperature, 0.7,
            "another model keeps its own")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("gemini", "newlab-x", "tools"),
            ModelConstraints.supportsCapability("gemini", "newlab-y", "tools"), "tools are never what a lesson changes")
    end)
end)

TestRunner:test("a model that takes no tools: known by what its provider says, and by nothing near it", function()
    local REFUSALS = {
        "HTTP 400: registry.ollama.ai/library/gemma3:4b does not support tools",
        "HTTP 404: No endpoints found that support tool use. To learn more about provider routing, visit: https://openrouter.ai/docs",
        "HTTP 400: Function calling is not enabled for models/gemma-3-27b-it",
        "HTTP 400: `tool calling` is not supported with this model",
        "HTTP 422: This model doesn't support function calling.",
        "HTTP 400: \"auto\" tool choice requires --enable-auto-tool-choice and --tool-call-parser to be set",
        "HTTP 500: tools param requires --jinja flag",
        "HTTP 500: the model does not support tools",
    }
    local OTHERS = {
        "HTTP 400: Streaming is not supported with tools",                          -- the stream
        "HTTP 400: tool_choice \"required\" is not supported by this model",         -- the forced call
        "HTTP 400: Function tools with reasoning_effort are not supported for this model",
        "HTTP 400: Built-in tools and function calling cannot be combined; this is not supported",
        "HTTP 400: Tool use with web search is not supported",
        "HTTP 400: tools.0.input_schema: JSON schema keyword is not supported",
        "HTTP 401: this key does not support tools",
        "HTTP 429: tools are not available right now",
        "HTTP 500: Internal error: function handler not available",
        "HTTP 400: This model does not support pictures",
        "Request cancelled by user.",
    }
    withStore(function()
        for i, text in ipairs(REFUSALS) do
            local model = "refuses-" .. i
            TestRunner:assertTrue(ModelConstraints.toolsRefusal(text, "groq", model), text)
            TestRunner:assertEqual(ModelOverrides.learned("groq", model).tools, false, text)
        end
        for i, text in ipairs(OTHERS) do
            local model = "other-" .. i
            TestRunner:assertFalse(ModelConstraints.toolsRefusal(text, "groq", model), text)
            TestRunner:assertEqual(ModelOverrides.learned("groq", model), nil, text)
        end
        TestRunner:assertFalse(ModelConstraints.toolsRefusal(nil, "groq", "m"))
        TestRunner:assertTrue(ModelConstraints.toolsRefusal("groq/tools-not-supported: " .. REFUSALS[1], "groq", "tools-not-supported"))
        TestRunner:assertFalse(ModelConstraints.toolsRefusal("groq/tools-not-supported: HTTP 400: Bad request", "groq", "tools-not-supported"),
            "a model's own name says nothing")
        ModelOverrides._setDerivedForTests(nil)
        TestRunner:assertEqual(ModelOverrides.learned("groq", "refuses-1").tools, false, "read back from the file")
    end)
end)

TestRunner:test("a refusal that may have been for the tools without saying so: worth one try without them", function()
    local MAY_BE = {
        "HTTP 429: You exceeded your current quota, please check your plan and billing details. (RESOURCE_EXHAUSTED)",
        "gemini/gemini-3.8-flash: HTTP 429: You exceeded your current quota. (RESOURCE_EXHAUSTED)\n\nTip: This is a Google quota limit, not a plugin error.",
        "HTTP 400: Bad request",
        "HTTP 422: Unprocessable entity",
        "HTTP 404: No route for this request",
        "HTTP 500: Internal server error",
        "HTTP 413: Request too large for model on tokens per minute (TPM): Limit 6000, Requested 22100, please reduce your message size",
        -- (inside a stream, where no status comes with them)
        "Tool choice is none, but model called a tool",
        "Failed to call a function. Please adjust your prompt. See 'failed_generation' for more details.",
        "Invalid tool call generated",
    }
    local SAYS_WHAT_IT_IS = {
        "HTTP 429: You exceeded your current quota. * Quota exceeded for metric: requests, limit: 20, model: m. Please retry in 4h34m14.7s.",
        "HTTP 429: Rate limit reached: Limit 8000, Used 6000, Requested 4000. Please try again in 14.2s.",
        "HTTP 429: You exceeded your current quota, please check your plan and billing details. (insufficient_quota)",
        "HTTP 402: Insufficient Balance",
        "HTTP 401: Invalid API key",
        "HTTP 403: Your message was flagged",
        "HTTP 503: This model is currently experiencing high demand.",
        "HTTP 500: The engine is overloaded, try again later",
        "HTTP 401: Your key may not make tool calls",
        "Too many tool calls. Please try again in 14.2s.",
        "Internal server error",
        "Error: connection timeout",
        "Request cancelled by user.",
        "",
    }
    withStore(function()
        for i, text in ipairs(MAY_BE) do
            TestRunner:assertTrue(ModelConstraints.mayBeTheTools(text, "groq", "may-" .. i), text)
            TestRunner:assertEqual(ModelOverrides.learned("groq", "may-" .. i), nil, "and nothing is learned: " .. text)
        end
        for i, text in ipairs(SAYS_WHAT_IT_IS) do
            TestRunner:assertFalse(ModelConstraints.mayBeTheTools(text, "groq", "says-" .. i), text)
        end
        TestRunner:assertFalse(ModelConstraints.mayBeTheTools(nil, "groq", "m"))
    end)
end)

TestRunner:test("its lesson: no tools for that model alone, a listed one too, and never over the reader's own word", function()
    local listed = "claude-haiku-5-5"
    TestRunner:assertTrue(ModelConstraints.supportsCapability("anthropic", listed, "tools"), "the premise")
    withLessons({ anthropic = { [listed] = { tools = false } } }, function()
        TestRunner:assertFalse(ModelConstraints.supportsCapability("anthropic", listed, "tools"))
        TestRunner:assertTrue(ModelConstraints.supportsCapability("anthropic", "claude-sonnet-5-6", "tools"), "another model")
        ModelOverrides._setUserForTests({ capabilities = { anthropic = { tools = { [listed] = true } } } })
        local own = ModelConstraints.supportsCapability("anthropic", listed, "tools")
        ModelOverrides._setUserForTests(false)
        TestRunner:assertTrue(own, "the reader's own file")
    end)
end)

-- ── A request baked before the lesson ───────────────────────────────────────

print("  [a request baked before the lesson]")

TestRunner:test("OpenRouter: a baked off goes out as the lowest level, on a copy", function()
    local cfg = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
    local params = cfg.api_params
    TestRunner:assertEqual(params._reasoning and params._reasoning.mode, "off", "the premise: baked off")
    TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m1", params), nil,
        "no lesson: nothing changes")
    local wire_before = params.openrouter_reasoning
    withLessons({ openrouter = { ["newlab/m1"] = { can_disable = false } } }, function()
        local healed = ModelConstraints.healedApiParams("openrouter", "newlab/m1", params)
        TestRunner:assertTrue(healed ~= nil and healed ~= params, "a copy")
        TestRunner:assertEqual(healed._reasoning.mode, "on", "on")
        TestRunner:assertEqual(healed._reasoning.effort, "low", "at the lowest level")
        TestRunner:assertEqual(params._reasoning.mode, "off", "the baked table is not written to")
        TestRunner:assertEqual(params.openrouter_reasoning, wire_before, "nor its wire key")
        cfg.api_params = healed
        local body = OpenRouterHandler:buildRequestBody({ { role = "user", content = "hi" } }, cfg).body
        TestRunner:assertEqual(body.reasoning and body.reasoning.effort, "low", "the request carries the level")
        TestRunner:assertEqual(body.reasoning and body.reasoning.enabled, nil, "and no off")
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m1", healed), nil,
            "a corrected request is not corrected again")
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m2", params), nil,
            "another model's request is left alone")
    end)
end)

TestRunner:test("Anthropic and OpenCode: the same on their own wires", function()
    local claude = baked("anthropic", "claude-haiku-5-5", Actions.highlight.eli5)
    TestRunner:assertEqual(claude.api_params.thinking and claude.api_params.thinking.type, "disabled",
        "the premise: Anthropic's off")
    local zen = baked("opencode", "kimi-k3", Actions.highlight.eli5)
    TestRunner:assertEqual(OpenCodeHandler:buildRequestBody({ { role = "user", content = "hi" } }, zen).body
        .reasoning_effort, "none", "the premise: OpenCode's off")
    withLessons({
        anthropic = { ["claude-haiku-5-5"] = { can_disable = false } },
        opencode = { ["kimi-k3"] = { can_disable = false } },
    }, function()
        local healed = ModelConstraints.healedApiParams("anthropic", "claude-haiku-5-5", claude.api_params)
        TestRunner:assertTrue(healed ~= nil, "Anthropic: corrected")
        claude.api_params = healed
        local body = AnthropicHandler:buildRequestBody({ { role = "user", content = "hi" } }, claude).body
        TestRunner:assertEqual(body.thinking and body.thinking.type, "adaptive", "adaptive thinking")
        TestRunner:assertEqual(body.output_config and body.output_config.effort, "low", "at the lowest level")
        local zen_healed = ModelConstraints.healedApiParams("opencode", "kimi-k3", zen.api_params)
        TestRunner:assertTrue(zen_healed ~= nil, "OpenCode: corrected")
        zen.api_params = zen_healed
        local zen_body = OpenCodeHandler:buildRequestBody({ { role = "user", content = "hi" } }, zen).body
        TestRunner:assertEqual(zen_body.reasoning_effort, "low", "its lowest level in place of \"none\"")
    end)
    -- a model the plugin knows nothing of on that wire is sent nothing, so there is nothing to correct
    local unknown = baked("opencode", "newlab-zen", Actions.highlight.eli5)
    withLessons({ opencode = { ["newlab-zen"] = { can_disable = false } } }, function()
        TestRunner:assertEqual(ModelConstraints.healedApiParams("opencode", "newlab-zen", unknown.api_params), nil,
            "nothing known, nothing sent, nothing to correct")
    end)
end)

TestRunner:test("a model that takes tools only while it does not reason: lookups go out with reasoning off, answers as asked", function()
    -- (OpenAI's newer models at their chat address; Test Model finds it, provider_probe.lua)
    local tested = { reasoning = true, can_disable = true, default_on = true, wire = "effort", tools = true,
        tools_end_thinking = true, efforts = { "low", "high" } }
    ModelOverrides._setDerivedForTests({ custom_lab = { m1 = { fetched = 0, params = {}, tested = tested } } })
    local ok, err = pcall(function()
        local function healed(params, tools) return ModelConstraints.healedApiParams("custom_lab", "m1", params, tools) end
        local high = baked("custom_lab", "m1", nil, { reasoning_prefs = { stance = "maximum" } }).api_params
        TestRunner:assertEqual(high.custom_reasoning.effort, "high", "the answer's own setting")
        TestRunner:assertEqual(healed(high, false), nil, "a request without tools goes out as it is")
        local lookup = healed(high, true)
        TestRunner:assertEqual(lookup.custom_reasoning.on, false, "with tools: off")
        TestRunner:assertEqual(lookup.custom_reasoning.off_option, "none", "in the way that was found")
        TestRunner:assertEqual(high.custom_reasoning.effort, "high", "on a copy")
        TestRunner:assertEqual(healed(lookup, true), nil, "already off: nothing to do")
        local silent = healed({ max_tokens = 1024 }, true)
        TestRunner:assertEqual(silent.custom_reasoning.on, false, "a request that says nothing reasons by itself")
        TestRunner:assertEqual(silent.max_tokens, 1024, "the rest stays")
        TestRunner:assertEqual(ModelConstraints.canLookUpWhileAnswering("custom_lab", "m1", false), false,
            "so it searches before the answer, not while it writes one")
        tested.tools_end_thinking = nil
        TestRunner:assertEqual(healed(high, true), nil, "any other model: its reasoning stays")
        TestRunner:assertEqual(ModelConstraints.canLookUpWhileAnswering("custom_lab", "m1", false), true)
    end)
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)

TestRunner:test("what was asked for stays asked for when a lesson corrects the request", function()
    -- a Claude baked with an action's off, whose lowest level a lesson moves
    withLessons({ anthropic = { ["claude-sonnet-5-6"] = { efforts = { "medium", "high" } } } }, function()
        local params = {}
        params._reasoning = { axis = "adaptive_effort", mode = "on", effort = "low", wants_off = true }
        ModelConstraints.applyReasoningParams("anthropic", params, params._reasoning)
        local healed = ModelConstraints.healedApiParams("anthropic", "claude-sonnet-5-6", params)
        TestRunner:assertEqual(healed and healed._reasoning.effort, "medium", "the nearest level it takes")
        TestRunner:assertEqual(healed and healed._reasoning.wants_off, true, "still an off")
        params._reasoning.wants_off = nil
        healed = ModelConstraints.healedApiParams("anthropic", "claude-sonnet-5-6", params)
        TestRunner:assertEqual(healed and healed._reasoning.wants_off, nil, "a level the reader picked is none")
    end)
end)

TestRunner:test("a refused level, a refused parameter, and the answer's room", function()
    local function bakedOn(effort, max_tokens)
        local decision = ModelConstraints.resolveReasoning("openrouter", "newlab/m1",
            { action_override = { force = "on", effort = effort } })
        local params = { _reasoning = decision, max_tokens = max_tokens, temperature = 0.7 }
        ModelConstraints.applyReasoningParams("openrouter", params, decision)
        return params
    end
    local high = bakedOn("high")
    TestRunner:assertEqual(high.openrouter_reasoning and high.openrouter_reasoning.effort, "high",
        "the premise: baked at high")
    withLessons({ openrouter = { ["newlab/m1"] = { efforts = { "low", "medium" } } } }, function()
        local healed = ModelConstraints.healedApiParams("openrouter", "newlab/m1", high)
        TestRunner:assertEqual(healed and healed.openrouter_reasoning.effort, "medium", "the nearest level it takes")
        TestRunner:assertEqual(healed.temperature, 0.7, "the other parameters ride along")
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m1", bakedOn("low")), nil,
            "a level it takes is left as it is")
    end)
    withLessons({ openrouter = { ["newlab/m1"] = { reasoning_param = false } } }, function()
        local healed = ModelConstraints.healedApiParams("openrouter", "newlab/m1", high)
        TestRunner:assertTrue(healed ~= nil, "corrected")
        TestRunner:assertEqual(healed.openrouter_reasoning, nil, "nothing about reasoning is left")
        TestRunner:assertEqual(healed._reasoning.send_nothing, true, "and the record says so")
        for _idx, key in ipairs(ModelConstraints.REASONING_WIRE_KEYS) do
            if key ~= "_reasoning" then TestRunner:assertEqual(healed[key], nil, key) end
        end
    end)
    -- reasoning turned on by a lesson spends the answer's budget: a small pin goes
    local cfg = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
    cfg.api_params.max_tokens = 4096
    withLessons({ openrouter = { ["newlab/m1"] = { can_disable = false } } }, function()
        local healed = ModelConstraints.healedApiParams("openrouter", "newlab/m1", cfg.api_params)
        TestRunner:assertEqual(healed.max_tokens, nil, "a pin under the floor is left to the handler")
        TestRunner:assertEqual(cfg.api_params.max_tokens, 4096, "on the copy alone")
        cfg.api_params.max_tokens = ModelConstraints.REASONING_HEADROOM_FLOOR
        healed = ModelConstraints.healedApiParams("openrouter", "newlab/m1", cfg.api_params)
        TestRunner:assertEqual(healed.max_tokens, ModelConstraints.REASONING_HEADROOM_FLOOR, "a roomy one stays")
    end)
    -- lessons that say nothing of reasoning, and requests that say nothing of it
    withLessons({ openrouter = { ["newlab/m1"] = { forced_tool = false, temperature = false } } }, function()
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m1", high), nil,
            "a lesson about tools and temperature")
    end)
    withLessons({ openrouter = { ["newlab/m1"] = { can_disable = false } } }, function()
        local plain = baked("openrouter", "newlab/m1")
        TestRunner:assertEqual(plain.api_params._reasoning.send_nothing, true, "the premise: the Default stance")
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m1", plain.api_params), nil,
            "a request that sends nothing about reasoning")
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m1", nil), nil, "no parameters")
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m1", { temperature = 1 }), nil,
            "no record of a decision")
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", nil, high), nil, "no model")
    end)
end)

-- ── The request, through every provider's handler ───────────────────────────

print("  [the request]")

local MESSAGES = { { role = "user", content = "hi" } }

local function sortedProviders()
    local ids = {}
    for provider in pairs(Defaults.ProviderDefaults) do ids[#ids + 1] = provider end
    table.sort(ids)
    return ids
end

-- The body a provider's handler builds for a model nobody described
local function build(provider, extra)
    local config = {
        provider = provider, model = "sweep-model", api_key = "test-key",
        system = { text = "sys" }, api_params = { temperature = 0.7 },
        features = { enable_streaming = false },
    }
    for key, value in pairs(extra or {}) do config[key] = value end
    return require("koassistant.api." .. provider):buildRequestBody(MESSAGES, config).body
end

-- How a body forces a tool call on its wire, or nil
local function forcedChoice(body)
    if body.tool_choice == "required" then return "required" end
    if type(body.tool_choice) == "table" and (body.tool_choice.type == "any" or body.tool_choice.type == "tool") then
        return "any"
    end
    local config = body.toolConfig
    if type(config) == "table" then
        if type(config.toolChoice) == "table" and config.toolChoice.any then return "any" end
        if type(config.functionCallingConfig) == "table" and config.functionCallingConfig.mode == "ANY" then
            return "ANY"
        end
    end
    return nil
end

local function sentTemperature(body)
    if type(body.generationConfig) == "table" then return body.generationConfig.temperature end
    if type(body.options) == "table" then return body.options.temperature end
    if type(body.inferenceConfig) == "table" then return body.inferenceConfig.temperature end
    return body.temperature
end

local function lessonForAll(lesson)
    local records = {}
    for provider in pairs(Defaults.ProviderDefaults) do records[provider] = { ["sweep-model"] = lesson } end
    return records
end

TestRunner:test("no provider's request forces a tool call once the model refused one", function()
    local tools = { tools = { specs = SPECS, mode = "ANY" } }
    local forced_before = {}
    for _idx, provider in ipairs(sortedProviders()) do
        forced_before[provider] = forcedChoice(build(provider, tools))
    end
    local count = 0
    withLessons(lessonForAll({ forced_tool = false }), function()
        for _idx, provider in ipairs(sortedProviders()) do
            local body = build(provider, tools)
            TestRunner:assertEqual(forcedChoice(body), nil, provider .. ": no forced call after the lesson")
            if forced_before[provider] then
                count = count + 1
                -- the tools themselves still go out
                TestRunner:assertTrue(type(body.tools) == "table" or type(body.toolConfig) == "table",
                    provider .. ": the tools are still declared")
            end
        end
    end)
    -- every wire that forces a call is among them (the six with a tool choice of
    -- their own and the families of the two shared builders)
    for _idx, provider in ipairs({ "anthropic", "openai", "gemini", "deepseek", "xai", "ollama", "bedrock",
            "openrouter", "groq", "mistral", "opencode" }) do
        TestRunner:assertTrue(forced_before[provider] ~= nil, provider .. ": the premise, a forced call before")
    end
    TestRunner:assertTrue(count >= 11, "providers that forced a call before: " .. count)
end)

TestRunner:test("the Responses routes follow the same rule", function()
    local OpenAI = require("koassistant.api.openai")
    local XAI = require("koassistant.api.xai")
    local function responses(handler, provider)
        local config = { provider = provider, model = "sweep-model", api_key = "k", system = { text = "s" },
            api_params = {}, features = {}, tools = { specs = SPECS, mode = "ANY" } }
        return handler:buildResponsesRequest(MESSAGES, config, "sweep-model").body
    end
    TestRunner:assertEqual(responses(OpenAI, "openai").tool_choice, "required", "OpenAI: the premise")
    TestRunner:assertEqual(responses(XAI, "xai").tool_choice, "required", "xAI: the premise")
    withLessons(lessonForAll({ forced_tool = false }), function()
        TestRunner:assertEqual(responses(OpenAI, "openai").tool_choice, "auto", "OpenAI: auto")
        TestRunner:assertEqual(responses(XAI, "xai").tool_choice, "auto", "xAI: auto")
    end)
end)

TestRunner:test("no provider's request carries a temperature once the model refused one", function()
    local sent_before = {}
    for _idx, provider in ipairs(sortedProviders()) do
        sent_before[provider] = sentTemperature(build(provider))
    end
    local count = 0
    withLessons(lessonForAll({ temperature = false }), function()
        for _idx, provider in ipairs(sortedProviders()) do
            TestRunner:assertEqual(sentTemperature(build(provider)), nil, provider .. ": no temperature")
            if sent_before[provider] ~= nil then count = count + 1 end
        end
    end)
    TestRunner:assertTrue(count >= 20, "providers that sent one before: " .. count)
end)

TestRunner:test("after a lesson the bake itself is right: nothing to correct at the next request", function()
    withLessons({
        openrouter = { ["newlab/m1"] = { can_disable = false, forced_tool = false } },
        anthropic = { ["claude-haiku-5-5"] = { can_disable = false } },
    }, function()
        for name, body in pairs({
            ["an action's off"] = sent("openrouter", OpenRouterHandler, "newlab/m1", Actions.highlight.eli5),
            ["the Minimal stance"] = sent("openrouter", OpenRouterHandler, "newlab/m1", nil, minimal()),
        }) do
            TestRunner:assertEqual(body.reasoning and body.reasoning.enabled, nil, name .. ": no off")
            TestRunner:assertEqual(body.reasoning and body.reasoning.effort, "low", name .. ": the lowest level")
        end
        TestRunner:assertEqual(sent("openrouter", OpenRouterHandler, "newlab/m1").reasoning, nil,
            "the Default stance: nothing about reasoning")
        TestRunner:assertTrue(sent("openrouter", OpenRouterHandler, "newlab/m1", nil, maximum()).reasoning ~= nil,
            "Maximum still asks for its level")
        TestRunner:assertEqual(sent("openrouter", OpenRouterHandler, "newlab/m1", nil, nil, "ANY").tool_choice,
            "auto", "a book search's round: auto")
        local cfg = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
        TestRunner:assertEqual(ModelConstraints.healedApiParams("openrouter", "newlab/m1", cfg.api_params), nil,
            "a request baked after the lesson needs no correction")
        local claude = sent("anthropic", AnthropicHandler, "claude-haiku-5-5", Actions.highlight.eli5)
        TestRunner:assertEqual(claude.thinking and claude.thinking.type, "adaptive", "Anthropic: adaptive")
        TestRunner:assertEqual(claude.output_config and claude.output_config.effort, "low", "at the lowest level")
    end)
end)

-- ── The router's own code for the resend ────────────────────────────────────

print("  [the router's resend]")

local function readSource(path)
    local handle = assert(io.open(plugin_dir .. "/" .. path, "rb"))
    local text = handle:read("*a")
    handle:close()
    return text
end

local router_src = readSource("koassistant/request/gpt_query.lua")
-- The two pieces as the router holds them: the repair with its state, and the
-- first lines of a dispatch (where a baked request meets the lesson)
local REPAIR_SRC = router_src:match("\n(    local heal = {\n.-\n)    %-%- The parameter shadows the outer `config`")
local DISPATCH_SRC = router_src:match(
    "dispatchRequest = function%(config%) %-%-luacheck: ignore 431\n(.-)\n    %-%- Plan%-fit budget")

-- A query of its own: the router's two pieces around a recorder of what went out
local function newQuery(provider, model, config, size_repair_done, messages)
    local out = { sent = {}, notices = {}, warnings = 0 }
    local chunk = assert(load(table.concat({
        "local ModelConstraints, provider, dispatch_model, logger, _, config, sink, max_tokens_retry_done, message_history = ...",
        "local dispatchRequest",
        REPAIR_SRC,
        "dispatchRequest = function(config)",
        DISPATCH_SRC,
        "    sink(config)",
        "end",
        "return dispatchRequest, trySettingSelfHeal, heal, answered",
    }, "\n"), "the router's repair"))
    local logger = { warn = function() out.warnings = out.warnings + 1 end, dbg = function() end }
    out.dispatch, out.refused, out.heal, out.answered = chunk(ModelConstraints, provider, model, logger,
        function(text) return text end, config, function(cfg) out.sent[#out.sent + 1] = cfg end,
        size_repair_done == true, messages or { { role = "user", content = "Who wrote it?" } })
    return out
end

-- The windows a notice would go to, for the length of `fn`
local function withNotices(fn)
    local saved_ui, saved_note = package.loaded["ui/uimanager"], package.loaded["ui/widget/notification"]
    local shown = {}
    package.loaded["ui/uimanager"] = { show = function(_self, widget) shown[#shown + 1] = widget.text end }
    package.loaded["ui/widget/notification"] = { new = function(_self, o) return o end }
    local ok, err = pcall(fn, shown)
    package.loaded["ui/uimanager"], package.loaded["ui/widget/notification"] = saved_ui, saved_note
    if not ok then error(err, 0) end
end

TestRunner:test("the pieces are found in the router", function()
    TestRunner:assertTrue(type(REPAIR_SRC) == "string" and REPAIR_SRC:find("local function trySettingSelfHeal", 1, true),
        "the repair")
    TestRunner:assertTrue(type(DISPATCH_SRC) == "string" and DISPATCH_SRC:find("healedApiParams", 1, true),
        "the dispatch's first lines")
    local _count
    _count = select(2, router_src:gsub("tryMaxTokensSelfHeal%(err%) or trySettingSelfHeal%(err%)", ""))
    TestRunner:assertEqual(_count, 2, "both failure branches try it, after the size repair")
end)

TestRunner:test("a refused off: learned, sent again once as the lowest level, said in one line", function()
    withStore(function()
        withNotices(function(shown)
            local cfg = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
            local params = cfg.api_params
            local query = newQuery("openrouter", "newlab/m1", cfg)
            query.dispatch(cfg)
            TestRunner:assertEqual(#query.sent, 1, "the first request")
            TestRunner:assertEqual(query.sent[1], cfg, "the caller's config as it is: nothing was known")
            TestRunner:assertEqual(query.refused("HTTP 400: " .. OPENROUTER_OFF), true, "the refusal is answered")
            TestRunner:assertEqual(#query.sent, 2, "one more request")
            local again = query.sent[2]
            TestRunner:assertTrue(again ~= cfg and again.api_params ~= params, "on a copy")
            local body = OpenRouterHandler:buildRequestBody(MESSAGES, again).body
            TestRunner:assertEqual(body.reasoning and body.reasoning.effort, "low", "at the lowest level")
            TestRunner:assertEqual(body.reasoning and body.reasoning.enabled, nil, "with no off")
            TestRunner:assertEqual(cfg.api_params, params, "the caller's config keeps its parameters")
            TestRunner:assertEqual(params._reasoning.mode, "off", "untouched")
            TestRunner:assertEqual(ModelOverrides.learned("openrouter", "newlab/m1").can_disable, false, "the lesson")
            TestRunner:assertEqual(#shown, 1, "one notice")
            TestRunner:assertTrue(shown[1]:find("lowest level", 1, true) ~= nil, "which says what Off sends now")
            TestRunner:assertEqual(query.warnings, 1, "and one line in the log")
            -- the same refusal again is shown, never answered a second time
            TestRunner:assertEqual(query.refused("HTTP 400: " .. OPENROUTER_OFF), false, "once per kind")
            TestRunner:assertEqual(#query.sent, 2, "nothing more goes out")
            TestRunner:assertEqual(#shown, 1, "and nothing more is said")

            -- the next request for this model, baked the old way (a chat's later
            -- reply keeps its config): right the first time
            local later = newQuery("openrouter", "newlab/m1", cfg)
            later.dispatch(cfg)
            local first = OpenRouterHandler:buildRequestBody(MESSAGES, later.sent[1]).body
            TestRunner:assertEqual(first.reasoning and first.reasoning.effort, "low", "corrected before it leaves")
            TestRunner:assertEqual(#shown, 1, "without a word")
            TestRunner:assertEqual(cfg.api_params, params, "and still on a copy")
        end)
    end)
end)

TestRunner:test("a lookup's request leaves with reasoning off where the model needs it so, the answer's as it was asked", function()
    ModelOverrides._setDerivedForTests({ custom_lab = { m1 = { fetched = 0, params = {}, tested = {
        reasoning = true, can_disable = true, default_on = true, wire = "effort", tools = true,
        tools_end_thinking = true, efforts = { "low", "high" } } } } })
    local ok, err = pcall(function()
        local cfg = baked("custom_lab", "m1", nil, maximum())
        local query = newQuery("custom_lab", "m1", cfg)
        query.dispatch(cfg)
        TestRunner:assertEqual(query.sent[1], cfg, "the answer's own request: untouched")
        local gather = {}
        for key, value in pairs(cfg) do gather[key] = value end
        gather.tools = { specs = SPECS, mode = "ANY" }
        query.dispatch(gather)
        TestRunner:assertEqual(query.sent[2].api_params.custom_reasoning.on, false, "the lookup's: off")
        TestRunner:assertEqual(query.sent[2].tools, gather.tools, "with its tools")
        gather.api_params = nil  -- (an action's search goes out before its request is baked)
        query.dispatch(gather)
        TestRunner:assertEqual(query.sent[3].api_params.custom_reasoning.on, false, "with nothing baked yet too")
        TestRunner:assertEqual(cfg.api_params.custom_reasoning.effort, "high", "and the reader's level is where it was")
    end)
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)

TestRunner:test("each kind of setting is answered once in one query", function()
    withStore(function()
        withNotices(function(shown)
            local cfg = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
            cfg.tools = { specs = SPECS, mode = "ANY" }
            local query = newQuery("openrouter", "newlab/m1", cfg)
            query.dispatch(cfg)
            TestRunner:assertEqual(OpenRouterHandler:buildRequestBody(MESSAGES, query.sent[1]).body.tool_choice,
                "required", "the premise: a forced call")
            TestRunner:assertEqual(query.refused("HTTP 400: " .. OPENROUTER_TOOL), true, "the forced call")
            local body = OpenRouterHandler:buildRequestBody(MESSAGES, query.sent[2]).body
            TestRunner:assertEqual(body.tool_choice, "auto", "sent again as auto")
            TestRunner:assertEqual(body.reasoning and body.reasoning.enabled, false, "reasoning as it was")
            TestRunner:assertEqual(query.refused("HTTP 400: " .. OPENROUTER_OFF), true, "then reasoning")
            body = OpenRouterHandler:buildRequestBody(MESSAGES, query.sent[3]).body
            TestRunner:assertEqual(body.tool_choice, "auto", "still auto")
            TestRunner:assertEqual(body.reasoning and body.reasoning.effort, "low", "and the lowest level")
            TestRunner:assertEqual(query.refused("HTTP 400: " .. ANTHROPIC_TEMPERATURE), true, "then the temperature")
            body = OpenRouterHandler:buildRequestBody(MESSAGES, query.sent[4]).body
            TestRunner:assertEqual(body.temperature, nil, "left out")
            TestRunner:assertEqual(#shown, 3, "a line for each")
            for _idx, text in ipairs({ OPENROUTER_TOOL, OPENROUTER_OFF, ANTHROPIC_TEMPERATURE }) do
                TestRunner:assertEqual(query.refused("HTTP 400: " .. text), false, "and none of them twice")
            end
            TestRunner:assertEqual(#query.sent, 4, "four requests in all")
        end)
    end)
end)

TestRunner:test("what teaches nothing is shown as it is", function()
    withStore(function()
        withNotices(function(shown)
            local cfg = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
            local query = newQuery("openrouter", "newlab/m1", cfg)
            query.dispatch(cfg)
            -- (this request carried an off, no forced call and no level)
            for _idx, text in ipairs({ "HTTP 400: Provider returned error", "HTTP 429: " .. OPENROUTER_OFF,
                    "HTTP 400: " .. ANTHROPIC_SIZE, "HTTP 400: " .. OPENROUTER_TOOL,
                    "HTTP 400: Thinking level MINIMAL is not supported for this model.",
                    "Request cancelled by user." }) do
                TestRunner:assertEqual(query.refused(text), false, text)
            end
            TestRunner:assertEqual(#query.sent, 1, "nothing is sent again")
            TestRunner:assertEqual(#shown, 0, "nothing is said")
            TestRunner:assertEqual(#ModelOverrides.learnedModels("openrouter"), 0, "and nothing is kept")
            -- no model to file a lesson under
            local nameless = newQuery("openrouter", nil, cfg)
            nameless.dispatch(cfg)
            TestRunner:assertEqual(nameless.refused("HTTP 400: " .. OPENROUTER_OFF), false, "no model: no lesson")
        end)
    end)
end)

TestRunner:test("the reader's own profile: the lesson is kept, the refusal shown", function()
    ModelOverrides._setUserForTests({ reasoning_profiles = { openrouter = { { match = "newlab/own", axis = "effort",
        default_state = "on", can_disable = true, can_enable = true, options = { "low", "high" },
        default_option = "high" } } } })
    local ok, err = pcall(withStore, function()
        withNotices(function(shown)
            local cfg = baked("openrouter", "newlab/own", Actions.highlight.eli5)
            local query = newQuery("openrouter", "newlab/own", cfg)
            query.dispatch(cfg)
            TestRunner:assertEqual(query.refused("HTTP 400: " .. OPENROUTER_OFF), false, "nothing would go out differently")
            TestRunner:assertEqual(#query.sent, 1, "so nothing is sent again")
            TestRunner:assertEqual(#shown, 0, "and nothing is said")
        end)
    end)
    ModelOverrides._setUserForTests(false)
    if not ok then error(err, 0) end
end)

TestRunner:test("a run nobody watches says nothing, and the size repair's budget stays", function()
    withStore(function()
        withNotices(function(shown)
            local cfg = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
            cfg.features._background_request = true
            -- a second request baked before anything was learned, with a small answer budget
            local sized = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
            sized.api_params.max_tokens = 8192
            local query = newQuery("openrouter", "newlab/m1", cfg)
            query.dispatch(cfg)
            TestRunner:assertEqual(query.refused("HTTP 400: " .. OPENROUTER_OFF), true, "answered all the same")
            TestRunner:assertEqual(#shown, 0, "without a notice")
            TestRunner:assertEqual(query.warnings, 1, "the log has its line")

            -- a budget the size repair set (the provider stated it) is not dropped
            local plain = newQuery("openrouter", "newlab/m1", sized)
            plain.dispatch(sized)
            TestRunner:assertEqual(plain.sent[1].api_params.max_tokens, nil,
                "the premise: a small pin gives way when a lesson turns reasoning on")
            local repaired = newQuery("openrouter", "newlab/m1", sized, true)
            repaired.dispatch(sized)
            TestRunner:assertEqual(repaired.sent[1].api_params.max_tokens, 8192, "the size repair's stays")
            TestRunner:assertEqual(repaired.sent[1].api_params._reasoning.mode, "on", "beside the lesson")
        end)
    end)
end)

TestRunner:test("the thinking of a lookup's turn asked for: sent again once, kept, and nothing is said", function()
    local WANTED = "HTTP 400: thinking is enabled but reasoning_content is missing in assistant tool call message at index 1"
    local function asked(thinking)
        return { { role = "user", content = "Who wrote it?" },
            { role = "assistant", reasoning_content = thinking, tool_calls = { { id = "c1", type = "function",
                ["function"] = { name = "search_text", arguments = "{}" } } } },
            { role = "tool", tool_call_id = "c1", content = "Daisy" } }
    end
    withStore(function()
        withNotices(function(shown)
            local cfg = baked("novita", "deepseek/deepseek-v4-pro")
            local query = newQuery("novita", "deepseek/deepseek-v4-pro", cfg, false, asked("A letter?"))
            query.dispatch(cfg)
            TestRunner:assertEqual(query.refused(WANTED), true)
            TestRunner:assertEqual(#query.sent, 2)
            TestRunner:assertEqual(ModelOverrides.learned("novita", "deepseek/deepseek-v4-pro").thinking_back, true)
            TestRunner:assertEqual(#shown, 0)
            local built = require("koassistant.api.novita"):buildRequestBody(asked("A letter?"), cfg).body
            TestRunner:assertEqual(built.messages[#built.messages - 1].reasoning_content, "A letter?", "what the handler builds from there on")
            TestRunner:assertEqual(query.refused(WANTED), false, "refused with it too: shown")
            -- a turn that came with none has nothing to give back
            local other = newQuery("novita", "deepseek/deepseek-v4-flash", cfg, false, asked(nil))
            other.dispatch(cfg)
            TestRunner:assertEqual(other.refused(WANTED), false)
            TestRunner:assertEqual(ModelOverrides.learned("novita", "deepseek/deepseek-v4-flash"), nil)
        end)
    end)
end)

TestRunner:test("the running count refused: sent again without it, kept, and nothing is said", function()
    withStore(function()
        withNotices(function(shown)
            local function body(cfg)
                local built = AnthropicHandler:buildRequestBody(MESSAGES, cfg, true)
                return built.body.thinking or {}, built.headers["anthropic-beta"]
            end
            local cfg = baked("anthropic", "claude-sonnet-5-6", nil)
            local query = newQuery("anthropic", "claude-sonnet-5-6", cfg)
            query.dispatch(cfg)
            local thinking, beta = body(query.sent[1])
            TestRunner:assertEqual(beta, ModelConstraints.THINKING_COUNT_BETA, "the premise: it asks for the count")
            TestRunner:assertEqual(thinking.display, "summarized", "beside the summary")
            -- the router notes it where the handler answers (its own line, below)
            query.heal.thinking_count = true
            TestRunner:assertEqual(query.refused("HTTP 400: " .. COUNT_HEADER), true, "the refusal is answered")
            TestRunner:assertEqual(#query.sent, 2, "one more request")
            thinking, beta = body(query.sent[2])
            TestRunner:assertEqual(thinking.type, "adaptive", "it still reasons")
            TestRunner:assertEqual(thinking.display, "summarized", "and asks for the summary")
            TestRunner:assertEqual(beta, nil, "with no beta header")
            TestRunner:assertEqual(#shown, 0, "nothing for the reader to know")
            TestRunner:assertEqual(query.warnings, 1, "the log has its line")
            TestRunner:assertEqual(ModelOverrides.learned("anthropic", "claude-sonnet-5-6").thinking_count, false, "kept")
            TestRunner:assertEqual(ModelOverrides.learned("anthropic", "claude-opus-5-6"), nil, "for this model alone")
            TestRunner:assertEqual(query.refused("HTTP 400: " .. COUNT_HEADER), false, "once per query")
            TestRunner:assertEqual(select(2, body(cfg)), nil, "the next request is right the first time")
            -- an action's off asks for nothing, lesson or not
            local off_cfg = baked("anthropic", "claude-sonnet-5-6", Actions.highlight.eli5)
            TestRunner:assertEqual(body(off_cfg).display, "omitted", "off stays without a summary")
        end)
    end)
    -- where the router learns that a request asked for it
    TestRunner:assertTrue(router_src:find('heal.thinking_count = type(result) == "table" and result._thinking_count == true', 1, true) ~= nil,
        "the handler's word, taken at every dispatch")
end)

-- ── A setting that is a guess (B892) ────────────────────────────────────────

print("  [a guess]")

local CustomHandler = require("koassistant.api.custom_openai")
local GUESSED = { reasoning = true, can_disable = true, efforts = { "low", "high" }, temperature = true }

-- A run on a server the reader added, whose list says `facts` of the model
local function onOwnServer(action, facts, extra)
    ModelOverrides.recordStated("custom_lab", { m1 = facts or GUESSED })
    local cfg = baked("custom_lab", "m1", action, nil, { base_url = "http://127.0.0.1:1/v1/chat/completions" })
    for key, value in pairs(extra or {}) do cfg.api_params[key] = value end
    local query = newQuery("custom_lab", "m1", cfg)
    query.dispatch(cfg)
    return query, cfg
end
local function bodyOf(cfg) return CustomHandler:buildRequestBody(MESSAGES, cfg).body end

TestRunner:test("refused in words that name nothing: once more without it, and the answer teaches", function()
    withStore(function()
        withNotices(function(shown)
            local query, cfg = onOwnServer(Actions.highlight.eli5)
            local first = bodyOf(query.sent[1])
            TestRunner:assertEqual(first.reasoning_effort, "none", "the premise: an off, as most servers take it")
            TestRunner:assertEqual(query.refused("HTTP 400: Bad request"), true, "the refusal is answered")
            TestRunner:assertEqual(#query.sent, 2, "one more request")
            local again = bodyOf(query.sent[2])
            TestRunner:assertEqual(again.reasoning_effort, nil, "without the setting")
            TestRunner:assertEqual(again.temperature, first.temperature, "the temperature as it was")
            TestRunner:assertEqual(cfg.api_params._reasoning.mode, "off", "the caller's config is not written to")
            TestRunner:assertEqual(ModelOverrides.learned("custom_lab", "m1"), nil, "nothing is learned from a refusal")
            TestRunner:assertEqual(#shown, 0, "and nothing said yet")
            TestRunner:assertEqual(query.warnings, 1, "the log has its line")
            query.answered()
            TestRunner:assertEqual(ModelOverrides.learned("custom_lab", "m1").reasoning_param, false,
                "an answer came without it: the lesson")
            TestRunner:assertEqual(table.concat(shown, "|"),
                "This model takes no reasoning setting: none is sent now.", "said in one line")
            query.answered()
            TestRunner:assertEqual(#shown, 1, "once")
            local later = baked("custom_lab", "m1", Actions.highlight.eli5, nil, { base_url = cfg.base_url })
            TestRunner:assertEqual(bodyOf(later).reasoning_effort, nil, "the next request is right the first time")
        end)
    end)
end)

TestRunner:test("refused without it too: the refusal is shown and nothing is kept", function()
    withStore(function()
        withNotices(function(shown)
            local query = onOwnServer(Actions.highlight.eli5)
            query.refused("HTTP 422: Unprocessable entity")
            TestRunner:assertEqual(query.refused("HTTP 422: Unprocessable entity"), false, "it was not the setting")
            TestRunner:assertEqual(#query.sent, 2, "no third request")
            TestRunner:assertEqual(ModelOverrides.learned("custom_lab", "m1"), nil, "no lesson")
            TestRunner:assertEqual(#shown, 0, "no notice")
        end)
    end)
end)

TestRunner:test("a refusal in known words first; refused again as the lesson has it, it goes without", function()
    withStore(function()
        withNotices(function(shown)
            local query = onOwnServer(Actions.highlight.eli5)
            TestRunner:assertEqual(query.refused("HTTP 400: " .. OPENROUTER_OFF), true, "off refused by name")
            TestRunner:assertEqual(bodyOf(query.sent[2]).reasoning_effort, "low", "its lowest level")
            TestRunner:assertEqual(query.refused("HTTP 400: " .. OPENROUTER_OFF), true, "refused all the same")
            TestRunner:assertEqual(bodyOf(query.sent[3]).reasoning_effort, nil, "nothing about reasoning")
            query.answered()
            local lesson = ModelOverrides.learned("custom_lab", "m1")
            TestRunner:assertEqual(lesson.reasoning_param, false, "the second lesson")
            TestRunner:assertEqual(lesson.can_disable, false, "beside the first")
            TestRunner:assertEqual(#shown, 2, "a line for each")
        end)
    end)
end)

TestRunner:test("what is no refusal of a guess is shown as it is", function()
    withStore(function()
        withNotices(function(shown)
            for _idx, text in ipairs({ "HTTP 500: Internal server error", "HTTP 429: Too many requests",
                    "HTTP 401: Invalid API key", "HTTP 404: Not found", "HTTP 400: " .. ANTHROPIC_SIZE,
                    "Request cancelled by user.", "connection refused" }) do
                local query = onOwnServer(Actions.highlight.eli5)
                TestRunner:assertEqual(query.refused(text), false, text)
                TestRunner:assertEqual(#query.sent, 1, text .. ": nothing is sent again")
            end
            local plain = onOwnServer(nil)
            TestRunner:assertEqual(bodyOf(plain.sent[1]).reasoning_effort, nil, "the premise: the Default stance")
            TestRunner:assertEqual(plain.refused("HTTP 400: Bad request"), false, "a request that said nothing of it")
            local quiet = onOwnServer(Actions.highlight.eli5, { reasoning = false })
            TestRunner:assertEqual(quiet.refused("HTTP 400: Bad request"), false, "a model with no reasoning")
            TestRunner:assertEqual(#shown, 0, "nothing said")
            TestRunner:assertEqual(ModelOverrides.learned("custom_lab", "m1"), nil, "nothing kept")
            -- a provider the plugin has tried: what it sends there is no guess
            local cfg = baked("openrouter", "newlab/m1", Actions.highlight.eli5)
            local tried = newQuery("openrouter", "newlab/m1", cfg)
            tried.dispatch(cfg)
            TestRunner:assertEqual(tried.refused("HTTP 400: Bad request"), false, "OpenRouter")
            -- the reader wrote the setting themselves
            ModelOverrides._setUserForTests({ reasoning_profiles = { custom_lab = { { match = "m1", axis = "effort",
                default_state = "on", can_disable = true, can_enable = true, options = { "low", "high" },
                default_option = "high", off_option = "none", wire = "effort" } } } })
            local ok, err = pcall(function()
                local own = onOwnServer(Actions.highlight.eli5)
                TestRunner:assertEqual(bodyOf(own.sent[1]).reasoning_effort, "none", "the premise: sent as they say")
                TestRunner:assertEqual(own.refused("HTTP 400: Bad request"), false, "their file decides")
            end)
            ModelOverrides._setUserForTests(false)
            if not ok then error(err, 0) end
        end)
    end)
end)

TestRunner:test("without the setting a model may reason: a small budget for the answer goes with it", function()
    withStore(function()
        withNotices(function()
            local small = onOwnServer(Actions.highlight.eli5, nil, { max_tokens = 2048 })
            small.refused("HTTP 400: Bad request")
            TestRunner:assertEqual(small.sent[1].api_params.max_tokens, 2048, "the premise: a short answer's budget")
            TestRunner:assertEqual(small.sent[2].api_params.max_tokens, nil, "left to the handler")
            local roomy = onOwnServer(Actions.highlight.eli5, nil,
                { max_tokens = ModelConstraints.REASONING_HEADROOM_FLOOR })
            roomy.refused("HTTP 400: Bad request")
            TestRunner:assertEqual(roomy.sent[2].api_params.max_tokens, ModelConstraints.REASONING_HEADROOM_FLOOR,
                "a roomy one stays")
        end)
    end)
end)

TestRunner:test("a first good answer asks for what the list says of its model, once", function()
    local asked = {}
    ModelOverrides.setFactsReader(function(provider, model) asked[#asked + 1] = provider .. " " .. model end)
    local asked_before = ModelOverrides._facts_asked
    ModelOverrides._facts_asked = {}
    local ok, err = pcall(withStore, function()
        local function answerFrom(provider, model)
            newQuery(provider, model, { features = {} }).answered()
        end
        answerFrom("custom_lab", "m1")
        answerFrom("custom_lab", "m1")
        TestRunner:assertEqual(table.concat(asked, ", "), "custom_lab m1", "once in a run of the app")
        answerFrom("novita", "m1")
        TestRunner:assertEqual(#asked, 2, "per provider and model")
        ModelOverrides.recordStated("custom_lab", { m2 = { tools = true }, m3 = {} })
        answerFrom("custom_lab", "m2")
        answerFrom("custom_lab", "m3")
        answerFrom("custom_lab", nil)
        TestRunner:assertEqual(#asked, 2, "never for one that was read, whatever its list said, or without a name")
    end)
    ModelOverrides._facts_asked = asked_before
    ModelOverrides.setFactsReader(nil)
    if not ok then error(err, 0) end
    ModelOverrides.factsWanted("custom_lab", "m9")  -- nobody to ask: nothing happens
    -- both ways an answer can arrive say so (and the function's own first line)
    TestRunner:assertEqual(select(2, router_src:gsub("answered%(usage, [%w_]*web_search_used%)", "")), 3,
        "the two good ends of a request")
end)

TestRunner:test("each notice is one short line in plain words", function()
    local lines = {}
    for setting, text in REPAIR_SRC:gmatch('([%w_]+) = _%("([^"]+)"%),') do lines[setting] = text end
    for _idx, setting in ipairs({ "reasoning_off", "reasoning_param", "effort", "forced_tool", "temperature" }) do
        local text = lines[setting]
        TestRunner:assertTrue(type(text) == "string", setting .. " has its line")
        TestRunner:assertTrue(#text <= 60, setting .. ": " .. #text .. " characters (" .. text .. ")")
        TestRunner:assertTrue(not text:find("\226\128\148", 1, true), setting .. ": no em dash")
    end
end)

return TestRunner:summary()
