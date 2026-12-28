-- Test Model: what it asks, and what it makes of the answers
-- (koassistant/api/provider_probe.lua).
--
-- Part 1: each request is built by the provider's own handler on the config the
-- router builds. The test used to write its own OpenAI-shaped requests, so it
-- tested requests the plugin never sends: DeepSeek's forced tool call failed on
-- every model ("Thinking mode does not support this tool_choice") while book
-- tools worked, because their rounds switch DeepSeek's thinking off.
-- Part 2: whole runs against servers that behave as real ones do, and the way
-- back: what a run found is kept, and the plugin's next request to that model is
-- one the same server understands.
--
-- Run: lua tests/run_tests.lua --unit

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end

setupPaths()
require("mock_koreader")

local ConfigHelper = require("koassistant.core.config_helper")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local ProviderProbe = require("koassistant.api.provider_probe")
local ChatStream = require("chat_stream")
local json = require("json")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: Provider Probe")
print(string.rep("=", 50))

local saved_user, saved_derived = ModelOverrides._user, ModelOverrides._derived
ModelOverrides._setUserForTests(false)     -- no custom_models.lua from disk
ModelOverrides._setDerivedForTests(false)  -- no learned capabilities from disk
-- What is recorded stays in memory: no settings folder in here
local saved_storage = package.loaded["datastorage"]
package.loaded["datastorage"] = { getSettingsDir = function() return "/nonexistent-koa-unit-test" end }

-- The config AskGPT:testModel hands on: the router's merge
--   opts: features, provider_settings, api_key (false = none), base_url
local function baseOf(provider, model, opts)
    opts = opts or {}
    local api_key = "test-key"
    if opts.api_key == false then api_key = nil end
    local base = ConfigHelper:mergeWithDefaults({
        provider = provider, model = model, api_key = api_key,
        features = opts.features or {}, provider_settings = opts.provider_settings,
    })
    if opts.base_url then base.base_url = opts.base_url end
    return base
end
local function handlerOf(provider)
    return require("koassistant.api." .. (provider:match("^custom_") and "custom_openai" or provider))
end
-- One request, as a run builds it
local function ask(provider, model, what, opts)
    local req = ProviderProbe.request(handlerOf(provider), baseOf(provider, model, opts), what)
    return req, json.decode(req.payload)
end
local FREE, FORCED = { tools = "AUTO" }, { tools = "ANY" }

--------------------------------------------------------------------------------
print("\n  [The requests]")
--------------------------------------------------------------------------------

TestRunner:test("DeepSeek's forced tool call switches thinking off, as the forced lookup rounds do", function()
    local _req, forced = ask("deepseek", "deepseek-v4-pro", FORCED)
    TestRunner:assertEqual(forced.thinking and forced.thinking.type, "disabled", "forced: thinking")
    TestRunner:assertEqual(forced.tool_choice, "required", "forced: tool_choice")
    TestRunner:assertEqual(forced.tools[1]["function"].name, "ping", "forced: declaration")
    local _r2, auto = ask("deepseek", "deepseek-v4-pro", FREE)
    TestRunner:assertEqual(auto.tool_choice, "auto", "tools: tool_choice")
    TestRunner:assertEqual(auto.thinking, nil, "tools, the model free to call one: its default thinking")
    local _r3, plain = ask("deepseek", "deepseek-v4-pro", {})
    TestRunner:assertEqual(plain.thinking, nil, "plain: model default thinking")
    TestRunner:assertEqual(plain.tools, nil, "plain: no tools")
    TestRunner:assertEqual(plain.max_tokens, 16, "plain: small pin")
end)

TestRunner:test("Kimi's tool rounds drop thinking and temperature; a plain request sends 1", function()
    local _req, forced = ask("kimi", "kimi-k2.6", FORCED)
    TestRunner:assertEqual(forced.thinking and forced.thinking.type, "disabled", "forced: thinking")
    TestRunner:assertEqual(forced.temperature, nil, "forced: no temperature")
    local _r2, plain = ask("kimi", "kimi-k2.6", {})
    TestRunner:assertEqual(plain.temperature, 1, "plain: the forced temperature")
    local china = ask("kimi", "kimi-k2.6", {}, { features = { kimi_region = "china" } })
    TestRunner:assertEqual(china.url, "https://api.moonshot.cn/v1/chat/completions", "region host")
end)

TestRunner:test("OpenAI and xAI book tools take the Responses endpoint", function()
    local tools_req, tools = ask("openai", "gpt-5.6-terra", FREE)
    TestRunner:assertTrue(tools_req.responses, "openai tools: responses flag")
    TestRunner:assertEqual(tools_req.url, "https://api.openai.com/v1/responses", "openai tools: url")
    TestRunner:assertEqual(tools.tools[1].name, "ping", "openai tools: flat declaration")
    local plain_req, plain = ask("openai", "gpt-5.6-terra", {})
    TestRunner:assertFalse(plain_req.responses, "openai plain: chat route")
    TestRunner:assertEqual(plain_req.url, "https://api.openai.com/v1/chat/completions", "openai plain: url")
    TestRunner:assertEqual(plain.max_completion_tokens, 16, "openai plain: renamed token field")
    TestRunner:assertEqual(plain.max_tokens, nil, "openai plain: no max_tokens")
    local xai_req, xai = ask("xai", "grok-4.6", FORCED)
    TestRunner:assertEqual(xai_req.url, "https://api.x.ai/v1/responses", "xai forced: url")
    TestRunner:assertEqual(xai.tool_choice, "required", "xai forced: tool_choice")
end)

TestRunner:test("web search stays off even when it is on globally", function()
    local req, body = ask("openai", "gpt-5.6-terra", {}, { features = { enable_web_search = true } })
    TestRunner:assertFalse(req.responses, "chat route")
    TestRunner:assertEqual(body.tools, nil, "no web search tool")
end)

TestRunner:test("streaming and the request basics", function()
    local stream_req, stream = ask("groq", "openai/gpt-oss-120b", { stream = true })
    TestRunner:assertEqual(stream.stream, true, "stream flag")
    TestRunner:assertEqual(stream_req.headers["Accept"], "text/event-stream", "Accept header")
    TestRunner:assertEqual(stream_req.headers["Content-Length"], tostring(#stream_req.payload), "Content-Length")
    TestRunner:assertEqual(stream_req.headers["Authorization"], "Bearer test-key", "Bearer auth")
    local _r2, warm = ask("groq", "openai/gpt-oss-120b", {}, { features = { default_temperature = 0.3 } })
    TestRunner:assertEqual(warm.temperature, 0.3, "the user's default temperature")
end)

TestRunner:test("custom providers use their own URL; no key, no Authorization", function()
    local url = "http://localhost:1234/v1/chat/completions"
    local req, body = ask("custom_lab", "m1", {}, { base_url = url, api_key = false })
    TestRunner:assertEqual(req.url, url, "custom url")
    TestRunner:assertEqual(body.model, "m1", "custom model")
    TestRunner:assertEqual(req.headers["Authorization"], nil, "keyless")
end)

TestRunner:test("a configuration.lua base_url reaches the test as it reaches the wire", function()
    local proxy = "https://proxy.example/v1/chat/completions"
    local req = ask("kimi", "kimi-k2.6", {}, {
        features = { kimi_region = "china" }, provider_settings = { kimi = { base_url = proxy } },
    })
    TestRunner:assertEqual(req.url, proxy, "override beats the region")
end)

TestRunner:test("a request built afresh knows nothing of what was found, and the record is still there after it", function()
    ModelOverrides._setDerivedForTests({ custom_lab = { m1 = {
        fetched = 0, params = {}, max_output = 700,
        learned = { temperature = false, forced_tool = false }, tested = { token_field = "max_completion_tokens" } } } })
    local url = { base_url = "http://localhost:1234/v1/chat/completions" }
    local _req, known = ask("custom_lab", "m1", { tools = "ANY", max_tokens = 1024 }, url)
    TestRunner:assertEqual(known.temperature, nil, "as known: no temperature")
    TestRunner:assertEqual(known.tool_choice, "auto", "as known: no forced call")
    TestRunner:assertEqual(known.max_completion_tokens, 700, "as known: the limit, under its name")
    local _r2, fresh = ask("custom_lab", "m1", { tools = "ANY", max_tokens = 1024, fresh = true }, url)
    TestRunner:assertTrue(fresh.temperature ~= nil, "afresh: a temperature")
    TestRunner:assertEqual(fresh.tool_choice, "required", "afresh: a forced call")
    TestRunner:assertEqual(fresh.max_tokens, 1024, "afresh: the length asked for, under the usual name")
    TestRunner:assertEqual(ModelOverrides.learned("custom_lab", "m1").temperature, false, "the record stays")
    local broken = { buildRequestBody = function() error("no body") end }
    local ok = pcall(ProviderProbe.request, broken, baseOf("custom_lab", "m1", url), { fresh = true })
    TestRunner:assertFalse(ok, "a handler that fails is heard")
    TestRunner:assertEqual(ModelOverrides.learned("custom_lab", "m1").temperature, false, "and the record stays then too")
    ModelOverrides._setDerivedForTests(false)
end)

--------------------------------------------------------------------------------
print("\n  [What an answer says]")
--------------------------------------------------------------------------------

TestRunner:test("the parser's verdict on a 200 (B484)", function()
    local handler = { getResponseParserKey = function() return "openai" end }
    local kind, text = ProviderProbe.answer(handler, '{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}]}', false)
    TestRunner:assertEqual(kind, "text", "an answer")
    TestRunner:assertEqual(text, "ok", "its text")
    kind = ProviderProbe.answer(handler, '{"choices":[{"message":{"content":""},"finish_reason":"length"}]}', false)
    TestRunner:assertEqual(kind, "empty", "a starved reasoning model: readable, no text")
    kind = ProviderProbe.answer(handler, '{"id":"x","object":"weird"}', false)
    TestRunner:assertEqual(kind, "unreadable", "a shape the parser cannot read")
    kind = ProviderProbe.answer(handler, "not json at all", false)
    TestRunner:assertEqual(kind, "unreadable", "not JSON")
    kind, text = ProviderProbe.answer(handler,
        '{"output":[{"type":"message","content":[{"type":"output_text","text":"ok"}]}]}', true)
    TestRunner:assertEqual(kind, "text", "the Responses shape through its own parser")
    TestRunner:assertEqual(text, "ok", "its text")
    local turn
    kind, text, turn = ProviderProbe.answer(handler, [=[{"choices":[{"message":{"content":null,"tool_calls":[
        {"id":"c1","type":"function","function":{"name":"ping","arguments":"{}"}}]}}]}]=], false)
    TestRunner:assertEqual(kind, "calls", "it asks for a tool")
    TestRunner:assertEqual(text, nil)
    TestRunner:assertEqual(turn.calls[1].name, "ping", "and which one")
end)

TestRunner:test("what shows that a model reasoned, and what does not", function()
    local function says(message, usage)
        return ProviderProbe.reasoningEvidence({ choices = { { message = message } }, usage = usage }) ~= nil
    end
    TestRunner:assertTrue(says({ content = "145", reasoning_content = "300 x 0.4" }), "reasoning_content")
    TestRunner:assertTrue(says({ content = "145", reasoning = "300 x 0.4" }), "reasoning")
    TestRunner:assertTrue(says({ content = "145", reasoning_details = { { type = "reasoning.encrypted" } } }), "reasoning_details")
    TestRunner:assertTrue(says({ content = "<think>300 x 0.4</think>145" }), "think tags")
    TestRunner:assertTrue(says({ content = { { type = "thinking", thinking = { { type = "text", text = "300 x 0.4" } } },
        { type = "text", text = "145" } } }), "Mistral's answer in parts")
    TestRunner:assertTrue(says({ content = "145" }, { completion_tokens_details = { reasoning_tokens = 210 } }), "a count of it")
    TestRunner:assertTrue(says({ content = "145" }, { completion_tokens = 240 }), "an answer that cost far more than its words")
    TestRunner:assertTrue(says({}, { completion_tokens = 512 }), "all of the room gone and not a word")
    TestRunner:assertFalse(says({ content = "145" }), "a bare answer")
    TestRunner:assertFalse(says({ content = "145", reasoning_content = "\n\n", reasoning = "" }), "blank fields")
    TestRunner:assertFalse(says({ content = "145", reasoning_details = {} }), "an empty list")
    TestRunner:assertFalse(says({ content = { { type = "text", text = string.rep("40 percent of 300 is 120. ", 6) } } },
        { completion_tokens = 80 }), "an answer in parts, none of them a thought")
    TestRunner:assertFalse(says({ content = "<think>\n\n</think>\n145" }), "Qwen's empty tags with its thinking off")
    TestRunner:assertFalse(says({ content = "145" }, { completion_tokens_details = { reasoning_tokens = 1 } }),
        "Kimi counts one with its thinking off")
    TestRunner:assertFalse(says({ content = "145" }, { completion_tokens = 4, completion_tokens_details = {} }), "a short answer's own cost")
    TestRunner:assertFalse(says({ content = string.rep("40 percent of 300 is 120. ", 6) .. "145" }, { completion_tokens = 80 }),
        "an answer that shows its sums")
    TestRunner:assertEqual(ProviderProbe.reasoningEvidence(nil), nil, "nothing decoded")
    TestRunner:assertEqual(ProviderProbe.reasoningEvidence({ choices = {} }), nil, "no choice")
end)

--------------------------------------------------------------------------------
print("\n  [Whole runs]")
--------------------------------------------------------------------------------

-- A server with one model, as the bodies it is sent find it. `is`:
--   thinks(body)     whether the model reasons on this request
--   shows            how that is seen: "content" (reasoning_content), "count", "hidden"
--   refuses(body)    the sentence of a 400, or nil; its second value = another status
--   calls(body)      whether a request with tools is answered by a call (true unless told)
--   uses_result, sees_pictures = false where the model does not
--   slips = how often it gets the tool's word and the picture's wrong before it is right
--   thinks_first = what it thinks before it asks for the tool
--   shape = the pieces its stream comes in (ChatStream.SHAPES)
--   streamed(message, body, n) = the message as its stream shows it, or a string: the whole body
-- Returns the function that answers a request and the list of the bodies it got.
local function serverOf(is)
    local bodies, words_told, pictures_seen = {}, 0, 0
    return function(request)
        local body = json.decode(request.payload)
        bodies[#bodies + 1] = body
        local sentence, status = nil, nil
        if is.refuses then sentence, status = is.refuses(body, #bodies) end
        if sentence then return status or 400, json.encode({ error = { message = sentence } }) end
        local last = body.messages[#body.messages]
        local words = "ok"
        if type(last.content) == "table" then
            pictures_seen = pictures_seen + 1
            words = (is.sees_pictures == false or pictures_seen <= (is.slips or 0)) and "MARKET 4789" or "MARET 4739"
        elseif last.role == "tool" then
            words_told = words_told + 1
            words = (is.uses_result == false or words_told <= (is.slips or 0)) and "It answered with SOLVE." or "It answered with Solvane."
        elseif last.content:find("300 pages", 1, true) then
            words = "145"
        elseif last.content:find("1/2026", 1, true) then
            words = "5"
        end
        local message, usage = { role = "assistant", content = words }, { completion_tokens = 4 }
        if body.tools and last.role ~= "tool" and (is.calls == nil or is.calls(body)) then
            message = { role = "assistant", reasoning_content = is.thinks_first, tool_calls = { { id = "c1", type = "function",
                ["function"] = { name = "ping", arguments = '{"ping":"page"}' } } } }
        elseif is.thinks and is.thinks(body) then
            if is.shows == "count" then
                usage.completion_tokens_details = { reasoning_tokens = 210 }
            elseif is.shows ~= "hidden" then
                message.reasoning_content = "40 percent of 300 is 120, and 25 more."
            end
            usage.completion_tokens = 214
        end
        if body.stream then
            local shown = is.streamed and is.streamed(message, body, #bodies) or message
            if type(shown) == "string" then return 200, shown end
            return 200, ChatStream.of(shown, shown.tool_calls and "tool_calls" or "stop", is.shape)
        end
        return 200, json.encode({ choices = { { message = message, finish_reason = "stop" } }, usage = usage })
    end, bodies
end

local LAB = { base_url = "http://localhost:1234/v1/chat/completions" }
local lab_n = 0
-- Runs a test against a server; returns the run, the bodies it sent and its requests.
--   opts: provider and model (a server of the reader's own by default), base (baseOf's),
--   watch(run) = called while each request is on its way
local function run(is, opts)
    opts = opts or {}
    lab_n = lab_n + 1
    local provider, model = opts.provider or "custom_lab", opts.model or ("m" .. lab_n)
    local server, bodies = serverOf(is)
    local r = ProviderProbe.start{ handler = handlerOf(provider), base = baseOf(provider, model, opts.base or LAB) }
    local requests = {}
    local request = r.next()
    while request do
        requests[#requests + 1] = request
        TestRunner:assertTrue(#requests < 40, "a run ends")
        if opts.watch then opts.watch(r) end
        local code, body = server(request)
        request = r.next({ code = code, body = body })
    end
    TestRunner:assertEqual(r.next({ code = 200, body = "{}" }), nil, "a run that has ended stays so")
    return r, bodies, requests
end
local function lineOf(r, label)
    for _idx, line in ipairs(r.results) do
        if line.label == label then return line end
    end
    error("the report has no line " .. label)
end
local function off(body) return body.reasoning_effort == "none" end
local function template(body, name) return type(body.chat_template_kwargs) == "table" and body.chat_template_kwargs[name] end

-- What the plugin's next request says about reasoning, with what the run found
-- kept: the body, as the server of the run would get it
local function nextRequest(r, wish)
    TestRunner:assertTrue(ModelOverrides.recordTested(r.provider, r.model, r.found) == false, "(no folder to write to in here)")
    local api_params = {}
    ModelConstraints.applyReasoningParams(r.provider, api_params,
        ModelConstraints.resolveReasoning(r.provider, r.model, { action_override = wish }))
    local base = baseOf(r.provider, r.model, r.provider:match("^custom_") and LAB or nil)
    base.api_params = api_params
    return handlerOf(r.provider):buildRequestBody({ { role = "user", content = "Reply with only: ok" } }, base).body
end

-- The levels of a server that checks them
local function checksLevels(body, levels, names)
    if body.reasoning_effort and not levels[body.reasoning_effort] then
        return "Invalid value: '" .. body.reasoning_effort .. "'. Supported values are: " .. names .. "."
    end
end

TestRunner:test("a server that checks reasoning_effort: its levels, and off by \"none\"", function()
    local levels = { none = true, low = true, medium = true, high = true, xhigh = true }
    local is = {
        thinks = function(body) return not off(body) end,
        refuses = function(body)
            if (body.max_tokens or 0) > 65536 then
                return "max_tokens: " .. body.max_tokens .. " > 65536, which is the maximum allowed number of output tokens"
            end
            return checksLevels(body, levels, "'none', 'low', 'medium', 'high', and 'xhigh'")
        end,
    }
    local r, _bodies, requests = run(is)
    TestRunner:assertEqual(r.found.reasoning, true)
    TestRunner:assertEqual(r.found.default_on, true, "it reasons by itself")
    TestRunner:assertEqual(r.found.can_disable, true)
    TestRunner:assertEqual(r.found.wire, "effort")
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,medium,high,xhigh")
    TestRunner:assertEqual(r.found.max_output, 65536)
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(r.found.forced_tool, true)
    TestRunner:assertEqual(r.found.pictures, true)
    TestRunner:assertEqual(r.found.temperature, true)
    local ids = {}
    for i, line in ipairs(r.results) do
        ids[i] = line.id
        TestRunner:assertEqual(line.ok, true, line.label .. ": " .. tostring(line.detail))
    end
    TestRunner:assertEqual(table.concat(ids, " "), "answers streaming reasoning search longest pictures",
        "six lines, each with the name the model's page knows it by")
    TestRunner:assertTrue(lineOf(r, "Longest Answer").detail:find("65,536", 1, true) ~= nil, lineOf(r, "Longest Answer").detail)
    TestRunner:assertTrue(lineOf(r, "Reasoning").detail:find("low, medium, high, xhigh", 1, true) ~= nil, lineOf(r, "Reasoning").detail)
    TestRunner:assertTrue(#requests <= 12, "a dozen requests at most: " .. #requests)
    -- the way back
    TestRunner:assertFalse(is.thinks(nextRequest(r, { force = "off" })), "the next request that asks for no reasoning gets none")
    TestRunner:assertEqual(nextRequest(r, { force = "on", effort = "max" }).reasoning_effort, "xhigh", "and a level it has")
    TestRunner:assertEqual(ModelConstraints.clampMaxTokens(r.provider, r.model, 100000), 65536, "the limit holds")
end)

TestRunner:test("a server that leaves out what it does not know: the way that works is found by the answer", function()
    -- vLLM with a Qwen template: any other field is taken without a word
    local is = { thinks = function(body) return template(body, "enable_thinking") ~= false end }
    local r = run(is)
    TestRunner:assertEqual(r.found.can_disable, true)
    TestRunner:assertEqual(r.found.wire, "chat_template", "reasoning_effort was taken and changed nothing")
    TestRunner:assertEqual(r.found.efforts, nil, "levels nobody checks are no levels")
    TestRunner:assertEqual(r.found.open_efforts, nil)
    TestRunner:assertFalse(is.thinks(nextRequest(r, { force = "off" })), "off is off from now on")
    TestRunner:assertTrue(is.thinks(nextRequest(r, { force = "on" })), "and on is on")
    -- DeepSeek's template reads another name, a gateway takes OpenRouter's object
    is = { thinks = function(body) return template(body, "thinking") ~= false end, shows = "count" }
    r = run(is)
    TestRunner:assertEqual(r.found.wire, "chat_template")
    is = { thinks = function(body) return not (body.reasoning and body.reasoning.enabled == false) end, shows = "hidden" }
    r = run(is)
    TestRunner:assertEqual(r.found.wire, "reasoning")
    TestRunner:assertFalse(is.thinks(nextRequest(r, { force = "off" })), "off, in the gateway's way")
end)

TestRunner:test("a model that always reasons, and says which levels it has", function()
    local is = {
        thinks = function() return true end,
        refuses = function(body) return checksLevels(body, { low = true, high = true }, "'low' and 'high'") end,
    }
    local r = run(is)
    TestRunner:assertEqual(r.found.reasoning, true)
    TestRunner:assertEqual(r.found.can_disable, false, "no way stopped it")
    TestRunner:assertEqual(r.found.wire, "effort", "the levels go by reasoning_effort")
    TestRunner:assertTrue(lineOf(r, "Reasoning").detail:find("always on", 1, true) ~= nil, lineOf(r, "Reasoning").detail)
    TestRunner:assertEqual(nextRequest(r, { force = "off" }).reasoning_effort, "low", "off is its lowest level")
end)

TestRunner:test("a model that is quiet unless it is asked to reason", function()
    -- the switch of the request itself (MiniMax, Doubao), "enabled" to start
    local is = {
        thinks = function(body) return type(body.thinking) == "table" and body.thinking.type == "enabled" end,
        refuses = function(body)
            if body.reasoning_effort then return "Unknown parameter: 'reasoning_effort'." end
        end,
    }
    local r = run(is)
    TestRunner:assertEqual(r.found.reasoning, true)
    TestRunner:assertEqual(r.found.default_on, false)
    TestRunner:assertEqual(r.found.wire, "thinking")
    TestRunner:assertEqual(r.found.can_disable, true, "off is what it does by itself")
    TestRunner:assertTrue(is.thinks(nextRequest(r, { force = "on" })), "asked for, it reasons")
    TestRunner:assertFalse(is.thinks(nextRequest(r, { force = "off" })))
    TestRunner:assertEqual(nextRequest(r, { force = "on" }).reasoning_effort, nil, "never the field it refuses")
    -- by a level, where the server names none
    is = {
        thinks = function(body) return body.reasoning_effort ~= nil end,
        refuses = function(body)
            if body.reasoning_effort == "no-such-level" then return "Invalid value 'no-such-level' for reasoning_effort" end
        end,
    }
    r = run(is)
    TestRunner:assertEqual(r.found.wire, "effort")
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,medium,high,xhigh,max", "each was asked for")
    TestRunner:assertEqual(nextRequest(r, { force = "on", effort = "medium" }).reasoning_effort, "medium")
    TestRunner:assertEqual(nextRequest(r, { force = "off" }).reasoning_effort, nil, "off is said by saying nothing")
end)

TestRunner:test("a model that skips the easy question is asked the harder one before it is called quiet", function()
    local function hard(body)
        local words = body.messages[1].content
        return type(words) == "string" and words:find("1/2026", 1, true) ~= nil
    end
    local r = run({ thinks = function(body) return hard(body) and not off(body) end })
    TestRunner:assertEqual(r.found.default_on, true)
    TestRunner:assertEqual(r.found.can_disable, true)
    -- and an "off" that only holds for the easy one is none
    r = run({ thinks = function(body) return hard(body) or not off(body) end })
    TestRunner:assertEqual(r.found.can_disable, false, "no way holds on the harder question")
end)

TestRunner:test("a model without reasoning: said only where the server refuses the setting too", function()
    local r = run({ refuses = function(body)
        if body.reasoning_effort then return "Unsupported parameter: 'reasoning_effort' is not supported with this model." end
    end })
    TestRunner:assertEqual(r.found.reasoning, false)
    TestRunner:assertEqual(lineOf(r, "Reasoning").ok, false)
    TestRunner:assertEqual(lineOf(r, "Reasoning").detail, "it has none")
    TestRunner:assertEqual(nextRequest(r, { force = "on" }).reasoning_effort, nil, "nothing is sent")
    r = run({})
    TestRunner:assertEqual(r.found.reasoning, nil, "a server that takes everything and shows nothing may hide it")
    TestRunner:assertEqual(lineOf(r, "Reasoning").ok, nil, "neither a tick nor a cross")
    TestRunner:assertEqual(lineOf(r, "Reasoning").detail, "none seen")
end)

TestRunner:test("Ollama names its levels for every model, then says that this one does not think", function()
    -- (its two sentences as a server on a Mac gave them, version 0.40.24, 2026-12-27)
    local r, bodies = run({ refuses = function(body)
        local level = body.reasoning_effort or type(body.reasoning) == "table" and body.reasoning.effort
        if level == "no-such-level" then
            return 'invalid reasoning value: "no-such-level" (must be "minimal", "low", "medium", "high", '
                .. '"xhigh", "ultra", "max", or "none")'
        elseif level and level ~= "none" then
            return '"qwen2.5:0.5b" does not support thinking'
        end
        if type(body.messages[#body.messages].content) == "table" then
            return "Multimodal data provided, but model does not support multimodal requests."
        end
    end })
    TestRunner:assertEqual(r.found.reasoning, false, "every way of asking is refused: it has none")
    TestRunner:assertEqual(r.found.efforts, nil, "the levels named are the server's, not this model's")
    TestRunner:assertEqual(lineOf(r, "Reasoning").detail, "it has none")
    TestRunner:assertEqual(r.found.pictures, false)
    TestRunner:assertEqual(lineOf(r, "Longest Answer").detail, "the server names no limit")
    TestRunner:assertEqual(#bodies, 14, "requests")
    local body = nextRequest(r, { force = "on", effort = "high" })
    TestRunner:assertEqual(body.reasoning_effort, nil, "an action that wants reasoning is answered all the same")
    TestRunner:assertEqual(nextRequest(r, { force = "off" }).reasoning_effort, nil)
end)

TestRunner:test("a refusal that lists the levels of the server's format: the ends of it are tried, and what the model says then counts", function()
    local FORMAT = "'none', 'minimal', 'low', 'medium', 'high', 'xhigh' or 'max'"
    -- Groq's gpt-oss: always on; the format takes seven levels, this model three
    local r, bodies = run({ thinks = function() return true end, refuses = function(body)
        if body.reasoning_effort == "no-such-level" then
            return "'reasoning_effort' : value is not one of the allowed values ['none','default','minimal','low','medium','high','xhigh','max']"
        end
        return checksLevels(body, { low = true, medium = true, high = true }, "'low', 'medium', or 'high'")
    end })
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,medium,high", "this model's own")
    TestRunner:assertEqual(bodies[4].reasoning_effort, "max", "asked for at the top of the general list")
    -- Mistral Small: quiet unless asked, "high" alone, and a refusal that writes its server's own names
    r = run({ thinks = function(body) return body.reasoning_effort == "high" end, refuses = function(body)
        if body.reasoning_effort == "no-such-level" then return "reasoning_effort: Input should be " .. FORMAT end
        if body.reasoning_effort and body.reasoning_effort ~= "high" and body.reasoning_effort ~= "none" then
            return "reasoning_effort='" .. body.reasoning_effort .. "' is not supported for this model. Must be one of "
                .. "(<ReasoningEffort.none: 'none'>, <ReasoningEffort.high: 'high'>)"
        end
        if body.chat_template_kwargs or body.enable_thinking ~= nil or body.thinking or body.reasoning then
            return "thinking: Extra inputs are not permitted"
        end
    end })
    TestRunner:assertEqual(lineOf(r, "Reasoning").detail, "only when asked (high)")
    TestRunner:assertEqual(nextRequest(r, { force = "on" }).reasoning_effort, "high")
    -- Ministral: the same format, and no reasoning at all
    r = run({ refuses = function(body)
        if body.reasoning_effort == "no-such-level" then return "reasoning_effort: Input should be " .. FORMAT end
        if body.reasoning_effort then return "reasoning_effort is not enabled for this model" end
        if body.chat_template_kwargs or body.enable_thinking ~= nil or body.thinking or body.reasoning then
            return "thinking: Extra inputs are not permitted"
        end
    end })
    TestRunner:assertEqual(r.found.reasoning, false, "none")
    -- one end that is not taken, without a list: the others stay
    r = run({ thinks = function(body) return not off(body) end, refuses = function(body)
        if body.reasoning_effort == "no-such-level" then return "reasoning_effort: Input should be " .. FORMAT end
        if body.reasoning_effort == "max" then return "reasoning_effort: 'max' is not a valid value" end
    end })
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "minimal,low,medium,high,xhigh")
end)

TestRunner:test("a server that refuses a level and names none: each level is asked for", function()
    local NO_LEVEL = "unrecognized reasoning effort 'no-such-level'"
    local function asked(bodies)
        local levels = {}
        for _idx, body in ipairs(bodies) do
            local level = body.reasoning_effort
            if level and body.max_tokens == 6000 and body.messages[1].content == ProviderProbe.SHORT then
                levels[#levels + 1] = level
            end
        end
        return table.concat(levels, ",")
    end
    -- high alone (a Cohere), in words that name nothing: nothing above it is asked for
    local is = { thinks = function(body) return not off(body) end, refuses = function(body)
        local level = body.reasoning_effort
        if level == "no-such-level" then return NO_LEVEL end
        if level and level ~= "high" and level ~= "none" then return "reasoning_effort '" .. level .. "' is not supported" end
    end }
    local r, bodies = run(is)
    TestRunner:assertEqual(asked(bodies), "high,low,medium")
    TestRunner:assertEqual(lineOf(r, "Reasoning").detail, "can be turned off (high)")
    TestRunner:assertEqual(nextRequest(r, { force = "on", effort = "low" }).reasoning_effort, "high", "the one it has")
    -- the lowest is refused with a list: that list is the model's, and nothing more is asked
    is.refuses = function(body)
        if body.reasoning_effort == "no-such-level" then return NO_LEVEL end
        return checksLevels(body, { none = true, medium = true, high = true, max = true }, "'none', 'medium', 'high' and 'max'")
    end
    r, bodies = run(is)
    TestRunner:assertEqual(asked(bodies), "high,low")
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "medium,high,max")
    -- the highest is not there, and one could not be told: that one stays
    is.refuses = function(body)
        local level = body.reasoning_effort
        if level == "no-such-level" then return NO_LEVEL end
        if level == "max" then return "reasoning_effort 'max' is not supported" end
        if level == "medium" then return "Internal server error", 500 end
    end
    r, bodies = run(is)
    TestRunner:assertEqual(asked(bodies), "high,low,medium,xhigh,max")
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,medium,high,xhigh")
    -- the two above high are claimed only where the server shows that it knows them: an answer
    -- that tells nothing does not, a refusal of the length alone does
    is.refuses = function(body)
        local level = body.reasoning_effort
        if level == "no-such-level" then return NO_LEVEL end
        if level == "xhigh" then return "Internal server error", 500 end
        if level == "max" then return "The model is overloaded", 503 end
    end
    r, bodies = run(is)
    TestRunner:assertEqual(asked(bodies), "high,low,medium,xhigh,max,max", "(a busy server is asked once more)")
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,medium,high")
    is.refuses = function(body)
        local level = body.reasoning_effort
        if level == "no-such-level" then return NO_LEVEL end
        if level and level ~= "none" and level ~= "low" and body.max_tokens <= 6000 then
            return "Could not finish the message because max_tokens or model output limit was reached"
        end
    end
    r, bodies = run(is)
    TestRunner:assertEqual(asked(bodies), "high,low,medium,xhigh,max")
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,medium,high,xhigh,max")
    -- high is refused too, and nothing is named: no level is found, and no other one asked for
    is.refuses = function(body)
        local level = body.reasoning_effort
        if level and level ~= "none" then return "unrecognized reasoning effort '" .. level .. "'" end
    end
    r, bodies = run(is)
    TestRunner:assertEqual(asked(bodies), "high")
    TestRunner:assertEqual(r.found.efforts, nil)
    TestRunner:assertEqual(nextRequest(r, { force = "on", effort = "high" }).reasoning_effort, nil, "and none is sent")
end)

TestRunner:test("the levels a provider's list states are the model's, whatever more its server takes", function()
    -- DeepSeek: its list says low, high and max and nothing of "off"; its server knows eight names
    ModelOverrides._setDerivedForTests({ custom_lab = { ["ds-flash"] = { fetched = 0, params = {},
        stated = { reasoning = true, efforts = { "low", "high", "max" }, default_effort = "high" } } } })
    local r = run({ thinks = function(body) return not off(body) end, refuses = function(body)
        if body.reasoning_effort == "no-such-level" then
            return "Failed to deserialize the JSON body into the target type: reasoning_effort: unknown variant `no-such-level`, "
                .. "expected one of `none`, `minimal`, `low`, `medium`, `high`, `xhigh`, `ultra`, `max` at line 1 column 35"
        end
    end }, { model = "ds-flash" })
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,high,max")
    TestRunner:assertEqual(r.found.can_disable, true, "and off is tried although the list does not name it")
    TestRunner:assertEqual(nextRequest(r, { force = "off" }).reasoning_effort, "none")
    -- ...and where its server names none, its list is not asked after level by level
    ModelOverrides._setDerivedForTests({ custom_lab = { ["ds-flash"] = { fetched = 0, params = {},
        stated = { reasoning = true, efforts = { "low", "max" } } } } })
    local bodies
    r, bodies = run({ thinks = function(body) return not off(body) end, refuses = function(body)
        if body.reasoning_effort == "no-such-level" then return "unrecognized reasoning effort 'no-such-level'" end
    end }, { model = "ds-flash" })
    for _idx, body in ipairs(bodies) do
        local level = body.reasoning_effort
        TestRunner:assertTrue(level ~= "low" and level ~= "medium" and level ~= "xhigh" and level ~= "max", tostring(level))
    end
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,max", "what its list says stays")
    TestRunner:assertEqual(nextRequest(r, { force = "on", effort = "max" }).reasoning_effort, "max")
    ModelOverrides._setDerivedForTests(false)
end)

TestRunner:test("a longest answer that the provider's list states is not asked for, and the report says that nobody asked", function()
    ModelOverrides._setDerivedForTests({ custom_lab = { ["m-listed"] = { fetched = 0, params = {}, stated = { max_output = 32000 } } } })
    local r, bodies = run({}, { model = "m-listed" })
    ModelOverrides._setDerivedForTests(false)
    for _idx, body in ipairs(bodies) do TestRunner:assertTrue((body.max_tokens or 0) < 100000, "no request for a length") end
    local line = lineOf(r, "Longest Answer")
    TestRunner:assertEqual(line.detail .. " " .. tostring(line.listed), "32,000 tokens true")
    TestRunner:assertEqual(r.found.max_output, nil, "nothing the test found")
    TestRunner:assertEqual(lineOf(run({ refuses = function(body)
        return (body.max_tokens or 0) > 4096 and "max_tokens: " .. body.max_tokens .. " > 4096, which is the maximum allowed number of output tokens" or nil
    end }), "Longest Answer").listed, nil, "one it did ask for")
end)

TestRunner:test("tools taken only while it does not reason: found out, and the app's lookups then go out so", function()
    -- OpenAI's newer models at their chat address, in its own words
    local is = { thinks = function(body) return not off(body) end, shows = "count", refuses = function(body)
        if body.tools and not off(body) then
            return "On this model, function tools conflict with the default 'reasoning_effort' in Chat Completions. To disable "
                .. "reasoning in Chat, set 'reasoning_effort' to 'none'. For reasoning across tool turns, check whether "
                .. "/v1/responses supports your model and settings."
        end
        return checksLevels(body, { none = true, low = true, high = true }, "'none', 'low', and 'high'")
    end }
    local r = run(is)
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(r.found.forced_tool, true)
    TestRunner:assertEqual(r.found.tools_end_thinking, true)
    TestRunner:assertEqual(lineOf(r, "Text Search").detail, "it looks things up without reasoning")
    ModelOverrides.recordTested(r.provider, r.model, r.found)
    TestRunner:assertEqual(ModelConstraints.canLookUpWhileAnswering(r.provider, r.model, false), false)
    -- a server that refuses tools either way has none
    is.refuses = function(body) if body.tools then return "tools are not supported" end end
    r = run(is)
    TestRunner:assertEqual(r.found.tools, false)
    TestRunner:assertEqual(r.found.tools_end_thinking, nil)
    -- and a model that reasons and looks things up is asked nothing twice
    r = run({ thinks = function(body) return not off(body) end })
    TestRunner:assertEqual(r.found.tools_end_thinking, false)
end)

TestRunner:test("an answer in the report is whole words, with a mark where it goes on", function()
    local function shown(text)
        local r = ProviderProbe.start{ handler = handlerOf("custom_lab"), base = baseOf("custom_lab", "m-words", LAB) }
        r.next()
        r.next({ code = 200, body = json.encode({ choices = { { message = { content = text } } } }) })
        return r.results[1].detail
    end
    TestRunner:assertEqual(shown("145"), '"145"')
    TestRunner:assertEqual(shown("40% of 300 pages is 300 * 0.4 = 120 pages, and 25 more is 145."),
        '"40% of 300 pages is 300 * 0.4 = 120…"')
    TestRunner:assertEqual(shown(string.rep("a", 60)), '"' .. string.rep("a", 40) .. '…"', "one long word is cut")
end)

TestRunner:test("an answer without words is one, and marked: the model's page says it on top", function()
    local function first(message)
        local r = ProviderProbe.start{ handler = handlerOf("custom_lab"), base = baseOf("custom_lab", "m-odd", LAB) }
        r.next()
        r.next({ code = 200, body = json.encode({ choices = { { message = message } } }) })
        return r.results[1]
    end
    local line = first({ content = "" })
    TestRunner:assertTrue(line.ok == true and line.odd == true, "ok, and odd")
    TestRunner:assertEqual(line.detail, "answered without a word")
    line = first({ content = "", reasoning_content = "40 percent of 300 is 120, and 25 more." })
    TestRunner:assertTrue(line.ok == true and line.odd == true, "one that got no further than its thinking")
    TestRunner:assertEqual(line.detail, "it reasons first, and this short test left no room for the answer")
    TestRunner:assertEqual(first({ content = "145" }).odd, nil, "words are nothing odd")
end)

TestRunner:test("a temperature refused and a length by another name: both are found out, and the test goes on", function()
    local r, bodies = run({ refuses = function(body)
        if body.max_tokens then
            return "Unsupported parameter: 'max_tokens' is not supported with this model. Use 'max_completion_tokens' instead."
        end
        if body.temperature then
            return "Unsupported value: 'temperature' does not support 0.7 with this model. Only the default (1) value is supported."
        end
    end })
    TestRunner:assertEqual(r.found.temperature, false)
    TestRunner:assertEqual(r.found.token_field, "max_completion_tokens")
    TestRunner:assertEqual(lineOf(r, "Answers").ok, true, tostring(lineOf(r, "Answers").detail))
    TestRunner:assertEqual(lineOf(r, "Images").ok, true, "the last question goes out right too")
    TestRunner:assertEqual(#bodies >= 9, true, "and all of them were asked: " .. #bodies)
    local body = nextRequest(r, nil)
    TestRunner:assertEqual(body.temperature, nil, "the next request sends no temperature")
    TestRunner:assertTrue(body.max_completion_tokens ~= nil and body.max_tokens == nil, "and names the length the other way")
end)

TestRunner:test("Text Search: by itself, when made to, and with what was found", function()
    local function search(is)
        local r = run(is)
        return r.found.tools, r.found.forced_tool, lineOf(r, "Text Search")
    end
    local tools, forced = search({ refuses = function(body)
        if body.tool_choice == "required" then return "tool_choice required is not supported" end
    end })
    TestRunner:assertEqual(tools, true, "a refused forced call costs the search nothing")
    TestRunner:assertEqual(forced, false, "and is not asked for again")
    local line
    tools, forced, line = search({ refuses = function(body)
        if body.tools then return '"auto" tool choice requires --enable-auto-tool-choice and --tool-call-parser to be set' end
    end })
    TestRunner:assertEqual(tools, false, "tools refused")
    TestRunner:assertEqual(forced, nil, "nothing more is asked about them")
    TestRunner:assertTrue(line.ok == false and line.detail:find("--enable-auto-tool-choice", 1, true) ~= nil,
        "the server's own words, which name its switch: " .. tostring(line.detail))
    tools, forced, line = search({ calls = function() return false end })
    TestRunner:assertEqual(tools, false, "taken without a word, and never used")
    TestRunner:assertEqual(forced, false)
    TestRunner:assertEqual(line.ok, false)
    tools = search({ calls = function(body) return body.tool_choice == "required" end })
    TestRunner:assertEqual(tools, true, "only when it is made to: still a way to search")
    tools, forced, line = search({ refuses = function(body)
        if body.messages[#body.messages].role == "tool" then return "Unexpected role 'tool'" end
    end })
    TestRunner:assertEqual(tools, false, "it asks, and cannot be told what was found")
    tools = search({ uses_result = false })
    TestRunner:assertEqual(tools, false, "what was found never reaches it")
end)

-- The free questions with a tool in them ("stream" or "whole"), then the forced one, in their order
local function askedHow(bodies)
    local list = {}
    for _idx, body in ipairs(bodies) do
        if body.tools then
            list[#list + 1] = (body.tool_choice == "required" and "forced " or "") .. (body.stream and "stream" or "whole")
        end
    end
    return table.concat(list, ", ")
end
local function looksUpWhileAnswering(r)
    ModelOverrides.recordTested(r.provider, r.model, r.found)
    return ModelConstraints.canLookUpWhileAnswering(r.provider, r.model, false)
end

TestRunner:test("Text Search is asked as the app asks: in a stream, and whole where a lookup is forced", function()
    for shape in pairs(ChatStream.SHAPES) do
        local r, bodies = run({ shape = shape, thinks_first = "I need the tool." })
        TestRunner:assertEqual(askedHow(bodies), "stream, forced whole, stream", shape)
        TestRunner:assertEqual(lineOf(r, "Text Search").ok, true, shape .. ": " .. tostring(lineOf(r, "Text Search").detail))
        TestRunner:assertEqual(lineOf(r, "Text Search").detail, nil, shape)
        TestRunner:assertEqual(r.found.tools_streamed, true, shape .. ": read out of its pieces")
        TestRunner:assertEqual(looksUpWhileAnswering(r), true, shape)
    end
    -- a server that sends everything in one piece is asked whole, as with Enable Streaming off
    local r, bodies = run({ streamed = function(message) return json.encode({ choices = { { message = message } } }) end })
    TestRunner:assertEqual(lineOf(r, "Streaming").ok, false)
    TestRunner:assertEqual(askedHow(bodies), "whole, forced whole, whole")
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(r.found.tools_streamed, nil, "nothing is said of a stream there is not")
end)

TestRunner:test("a lookup that cannot be read in the stream: found out, and the app then asks for it whole", function()
    local lost = {
        ["left out of it"] = function(message) return message.tool_calls and { content = "I look it up." } or message end,
        ["without what goes along with it"] = function(message)
            return message.tool_calls and { tool_calls = { { id = "c1", type = "function",
                ["function"] = { name = "ping", arguments = '{}{"ping":"page"}' } } } } or message
        end,
        ["in one piece after all"] = function(message, body)
            return body.tools and json.encode({ choices = { { message = message } } }) .. "\n" or message
        end,
        ["an error in its place"] = function(message)
            return message.tool_calls and 'data: {"error":{"message":"tools do not stream here"}}\n\n' or message
        end,
    }
    for name, streamed in pairs(lost) do
        local r, bodies = run({ streamed = streamed })
        TestRunner:assertEqual(askedHow(bodies), "stream, whole, stream, forced whole, whole", name .. ": twice before it is blamed")
        TestRunner:assertEqual(r.found.tools, true, name .. ": it can search")
        TestRunner:assertEqual(r.found.tools_streamed, false, name)
        TestRunner:assertEqual(lineOf(r, "Text Search").ok, true, name)
        TestRunner:assertEqual(lineOf(r, "Text Search").detail, "it looks things up before the answer", name)
        TestRunner:assertEqual(looksUpWhileAnswering(r), false, name)
    end
    -- refused outright: once is enough
    local r, bodies = run({ refuses = function(body)
        if body.stream and body.tools then return "Tools cannot be streamed" end
    end })
    TestRunner:assertEqual(askedHow(bodies), "stream, whole, forced whole, whole")
    TestRunner:assertEqual(r.found.tools_streamed, false)
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(looksUpWhileAnswering(r), false)
    -- a test asks afresh, whatever an earlier one found: its server may have learned it since
    local again, second = run({}, { model = r.model })
    TestRunner:assertEqual(askedHow(second), "stream, forced whole, stream")
    TestRunner:assertEqual(again.found.tools_streamed, true)
    TestRunner:assertEqual(looksUpWhileAnswering(again), true)
end)

TestRunner:test("a stream is blamed for nothing the model did, nor for a busy server", function()
    -- it answers in words the first time, and looks it up the next
    local streams = 0
    local r, bodies = run({ streamed = function(message)
        if message.tool_calls then
            streams = streams + 1
            if streams == 1 then return { content = "It would answer with a word." } end
        end
        return message
    end })
    TestRunner:assertEqual(askedHow(bodies), "stream, whole, stream, forced whole, stream")
    TestRunner:assertEqual(r.found.tools_streamed, true)
    -- it never does by itself, in one piece either
    r, bodies = run({ calls = function(body) return body.tool_choice == "required" end })
    TestRunner:assertEqual(askedHow(bodies), "stream, whole, forced whole, whole")
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(r.found.tools_streamed, nil)
    -- it calls and gives nothing along, whichever way it is asked
    local bare = { tool_calls = { { id = "c1", type = "function", ["function"] = { name = "ping", arguments = "{}" } } } }
    r, bodies = run({ calls = function() return false end, streamed = function(message, body)
        return body.tools and body.messages[#body.messages].role ~= "tool" and bare or message
    end })
    TestRunner:assertEqual(askedHow(bodies), "stream, whole, forced whole, stream")
    TestRunner:assertEqual(r.found.tools_streamed, true, "what the one piece has not is not missed")
    -- the server is busy when the stream is asked again
    streams = 0
    r = run({ streamed = function(message) return message.tool_calls and { content = "Words." } or message end,
        refuses = function(body)
            if not (body.stream and body.tools) then return nil end
            streams = streams + 1
            if streams > 1 then return "The server is overloaded", 503 end
        end })
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(r.found.tools_streamed, nil, "nothing is known of it")
    -- ...and at the first question: the rest of the step is not asked
    r, bodies = run({ refuses = function(body)
        if body.stream and body.tools then return "The server is overloaded", 503 end
    end })
    TestRunner:assertEqual(askedHow(bodies), "stream, stream", "once more after its pause")
    TestRunner:assertEqual(r.found.tools, nil)
    TestRunner:assertEqual(r.found.tools_streamed, nil)
    TestRunner:assertEqual(lineOf(r, "Text Search").ok, nil)
end)

TestRunner:test("what a 200 says went wrong is no answer: it could not be tested", function()
    local r = run({ streamed = function(_message, body)
        if not body.tools then return 'data: {"error":{"message":"Provider returned error","code":502}}\n\n' end
    end })
    TestRunner:assertEqual(lineOf(r, "Streaming").ok, nil)
    TestRunner:assertTrue(lineOf(r, "Streaming").detail:find("Provider returned error", 1, true) ~= nil, lineOf(r, "Streaming").detail)
    -- what was found reaches the model through a gateway that fails just then
    for _idx, body_of in ipairs({ 'data: {"error":{"message":"Provider returned error"}}\n\n',
            '{"error":{"message":"Provider returned error"}}' }) do
        r = run({ streamed = function(_message, body)
            return body.messages[#body.messages].role == "tool" and body_of or nil
        end })
        TestRunner:assertEqual(r.found.tools, nil, "neither yes nor no")
        TestRunner:assertEqual(lineOf(r, "Text Search").ok, nil)
        TestRunner:assertTrue(lineOf(r, "Text Search").detail:find("Provider returned error", 1, true) ~= nil,
            lineOf(r, "Text Search").detail)
    end
end)

TestRunner:test("a model we have tried keeps its settings: a stream that loses its lookups is said, with a way out", function()
    local r, bodies = run({ streamed = function(message) return message.tool_calls and { content = "Words." } or message end },
        { provider = "deepseek", model = "deepseek-v4-pro", base = {} })
    TestRunner:assertEqual(askedHow(bodies), "stream, whole, stream, forced whole, whole")
    TestRunner:assertEqual(lineOf(r, "Text Search").ok, false)
    TestRunner:assertTrue(lineOf(r, "Text Search").detail:find("turn off Enable Streaming", 1, true) ~= nil,
        lineOf(r, "Text Search").detail)
    -- Kimi's requests with tools think nothing: the app looks things up before the answer, whole
    r, bodies = run({}, { provider = "kimi", model = "kimi-k2.6", base = {} })
    TestRunner:assertEqual(askedHow(bodies), "whole, forced whole, whole")
    TestRunner:assertEqual(lineOf(r, "Text Search").ok, true)
end)

TestRunner:test("the thinking a tool's turn came with: given back only where the server refuses the turn without it", function()
    local function wants(body)
        local turn = body.messages[#body.messages].role == "tool" and body.messages[#body.messages - 1]
        if turn and not turn.reasoning_content then
            return "thinking is enabled but reasoning_content is missing in assistant tool call message at index 1"
        end
    end
    local r, bodies = run({ thinks_first = "I need the tool.", refuses = wants })
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(r.found.thinking_back, true)
    TestRunner:assertEqual(lineOf(r, "Text Search").detail, nil, "nothing to say of it")
    TestRunner:assertTrue(ModelOverrides.recordTested(r.provider, r.model, r.found) == false, "(no folder to write to in here)")
    TestRunner:assertEqual(ModelConstraints.supportsCapability(r.provider, r.model, "thinking_back"), true, "the next requests do")
    local given = 0
    for _idx, body in ipairs(bodies) do
        for _i, message in ipairs(body.messages) do
            if message.reasoning_content then given = given + 1 end
        end
    end
    TestRunner:assertEqual(given, 1, "sent in the one request that tried it")

    r = run({ thinks_first = "I need the tool." })
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(r.found.thinking_back, false, "taken without")
    r = run({})
    TestRunner:assertEqual(r.found.thinking_back, nil, "there was none to give back")
    r = run({ thinks_first = "I need the tool.", refuses = function(body)
        if body.messages[#body.messages].role == "tool" then return "Unexpected role 'tool'" end
    end })
    TestRunner:assertEqual(r.found.tools, false, "refused with it too")
    TestRunner:assertEqual(r.found.thinking_back, false)
end)

TestRunner:test("pictures: read, refused, or taken and not seen", function()
    local r = run({ refuses = function(body)
        if type(body.messages[1].content) == "table" then return "Content type 'image_url' is not supported by model" end
    end })
    TestRunner:assertEqual(r.found.pictures, false)
    r = run({ sees_pictures = false })
    TestRunner:assertEqual(r.found.pictures, false, "a 200 is no proof that it was seen")
    TestRunner:assertEqual(lineOf(r, "Images").ok, false)
end)

TestRunner:test("a no takes two answers: a small model gets a word wrong now and then", function()
    -- (Qwen 2.5 with half a billion parameters, on a real Ollama: "SOLVE" once in 25 tests)
    local right, first = run({})
    local r, bodies = run({ slips = 1 })
    TestRunner:assertEqual(r.found.tools, true, "asked once more, it has the word")
    TestRunner:assertEqual(r.found.pictures, true, "and reads the picture")
    TestRunner:assertEqual(lineOf(r, "Text Search").ok, true)
    TestRunner:assertEqual(#bodies, #first + 2, "one more request for each, and only then")
    TestRunner:assertEqual(right.found.tools, true)
    r = run({ slips = 2 })
    TestRunner:assertEqual(r.found.tools, false, "wrong twice: it does not use it")
    TestRunner:assertEqual(r.found.pictures, false, "nor see it")
end)

TestRunner:test("the longest answer: a range, a window, or no limit named", function()
    local function longest(sentence)
        local r = run({ refuses = function(body)
            if (body.max_tokens or 0) > 1000000 then return sentence end
        end })
        return r.found.max_output, r.found.context, lineOf(r, "Longest Answer")
    end
    TestRunner:assertEqual(longest("Range of max_tokens should be [1, 8192]"), 8192)
    TestRunner:assertEqual(longest("Invalid max_tokens value, the valid range of max_tokens is [1, 393216]"), 393216)
    local max_output, context, line = longest("This model's maximum context length is 32768 tokens. However, you requested "
        .. "10000014 tokens (14 in the messages, 10000000 in the completion).")
    TestRunner:assertEqual(max_output, nil)
    TestRunner:assertEqual(context, 32768, "the text and the answer share this")
    TestRunner:assertTrue(line.detail:find("32,768", 1, true) ~= nil, line.detail)
    -- a window named without the length of the text (today's vLLM, for a request like the test's)
    max_output, context, line = longest("max_tokens=10000000 cannot be greater than max_model_len=8192. Please request fewer output tokens.")
    TestRunner:assertTrue(max_output == nil and context == 8192, "the window alone")
    TestRunner:assertTrue(line.detail:find("8,192", 1, true) ~= nil, line.detail)
    max_output, context, line = longest(nil)
    TestRunner:assertTrue(max_output == nil and context == nil and line.ok == nil, "none named")
end)

TestRunner:test("a busy server is asked once more after the pause it names, and teaches nothing", function()
    local seen = 0
    local r, _bodies, requests = run({ thinks = function() return true end, refuses = function(body)
        if body.tools then
            seen = seen + 1
            if seen == 1 then return "Rate limit reached. Please try again in 7.2s", 429 end
        end
        if type(body.messages[1].content) == "table" then return "The server is overloaded", 503 end
    end })
    local paused = {}
    for _idx, request in ipairs(requests) do
        if request.pause then paused[#paused + 1] = request.pause end
    end
    TestRunner:assertEqual(paused[1], 8, "the pause it names, rounded up")
    TestRunner:assertEqual(#paused, 2, "one more try each, no third")
    TestRunner:assertEqual(r.found.tools, true, "the second try counts")
    TestRunner:assertEqual(r.found.pictures, nil, "still busy: nothing is known of pictures")
    TestRunner:assertEqual(lineOf(r, "Images").ok, nil)
    TestRunner:assertTrue(lineOf(r, "Images").detail:find("overloaded", 1, true) ~= nil, lineOf(r, "Images").detail)
    -- a limit that lasts longer than a minute, an account that is empty
    for _idx, refusal in ipairs({ { "Rate limit reached. Please try again in 2h15m", 429 },
            { "You exceeded your current quota, please check your plan and billing details. (insufficient_quota)", 429 } }) do
        local _r, _b, sent = run({ refuses = function(body)
            if body.stream then return refusal[1], refusal[2] end
        end })
        for _i, request in ipairs(sent) do
            TestRunner:assertEqual(request.pause, nil, "no second try: " .. refusal[1])
        end
    end
end)

TestRunner:test("levels that were asked for in vain are told from none, and a question without an answer says nothing", function()
    local levels = { none = true, low = true, high = true }
    local function busyFor(isBusy, thinks)
        return run({ thinks = thinks or function(body) return not off(body) end, refuses = function(body)
            if isBusy(body) then return "The server had an error while processing your request", 500 end
            return checksLevels(body, levels, "'none', 'low', and 'high'")
        end })
    end
    local r = busyFor(function(body) return body.reasoning_effort == "no-such-level" end)
    TestRunner:assertEqual(r.found.can_disable, true, "off was found")
    TestRunner:assertEqual(r.found.efforts, nil, "its levels were not")
    TestRunner:assertEqual(r.found.levels_untold, true, "for want of an answer")
    r = busyFor(function() return false end)
    TestRunner:assertEqual(table.concat(r.found.efforts, ","), "low,high", "asked again they are")
    TestRunner:assertEqual(r.found.levels_untold, nil)
    -- (the same where the refusal names none, and the level asked for next gets no answer)
    r = run({ thinks = function(body) return not off(body) end, refuses = function(body)
        if body.reasoning_effort == "no-such-level" then return "unrecognized reasoning effort 'no-such-level'" end
        if body.reasoning_effort == "high" then return "The server had an error while processing your request", 500 end
    end })
    TestRunner:assertEqual(r.found.efforts, nil, "nothing is known of its levels")
    TestRunner:assertEqual(r.found.levels_untold, true, "and that is said")
    -- a server that takes any level names none, which is an answer
    r = run({ thinks = function(body) return template(body, "enable_thinking") ~= false end })
    TestRunner:assertEqual(r.found.levels_untold, nil, "none are named")
    -- quiet at the first question, and no answer to the second: it may reason by itself
    r = busyFor(function(body) return body.max_tokens ~= nil and not body.reasoning_effort
        and tostring(body.messages[#body.messages].content):find("1/2026", 1, true) ~= nil end,
        function(body) return body.reasoning_effort ~= nil and not off(body) end)
    TestRunner:assertEqual(r.found.reasoning, nil, "nothing is said")
    TestRunner:assertTrue(lineOf(r, "Reasoning").detail:find("could not be tested", 1, true) ~= nil, lineOf(r, "Reasoning").detail)
end)

TestRunner:test("off cannot be told while the server is busy: nothing is said about it", function()
    local r = run({ thinks = function() return true end, refuses = function(body)
        if body.reasoning_effort == "none" or body.chat_template_kwargs or body.enable_thinking ~= nil
                or body.thinking or body.reasoning then
            return "The server is overloaded", 503
        end
    end })
    TestRunner:assertEqual(r.found.reasoning, true)
    TestRunner:assertEqual(r.found.can_disable, nil, "neither yes nor no")
end)

TestRunner:test("a test ends at the first step where nothing can come of it", function()
    local function first(code, body)
        local r = ProviderProbe.start{ handler = handlerOf("custom_lab"), base = baseOf("custom_lab", "m-end", LAB) }
        TestRunner:assertEqual(r.next().stage, 1)
        TestRunner:assertEqual(r.next({ code = code, body = body }), nil, "nothing more is sent")
        TestRunner:assertFalse(r.answered == true, "it did not answer")
        TestRunner:assertEqual(#r.results, 1)
        TestRunner:assertEqual(r.results[1].ok, false)
        TestRunner:assertEqual(r.results[1].key == true, code == 401 or code == 403, "whether its key is to blame: " .. tostring(code))
        return r.results[1].detail
    end
    TestRunner:assertTrue(first(401, '{"error":{"message":"bad key"}}'):find("auth failed (HTTP 401)", 1, true) ~= nil)
    TestRunner:assertTrue(first(403, "{}"):find("auth failed (HTTP 403)", 1, true) ~= nil)
    TestRunner:assertTrue(first(404, ""):find("check base URL and model id", 1, true) ~= nil)
    TestRunner:assertTrue(first(410, '{"detail":"This model reached its end of life on 2026-09-01"}'):find("end of life", 1, true) ~= nil)
    TestRunner:assertTrue(first(nil, "connection refused"):find("connection refused", 1, true) ~= nil)
    TestRunner:assertTrue(first(200, '{"object":"weird"}'):find("cannot read", 1, true) ~= nil)
end)

TestRunner:test("stopped at any request, a test keeps what its whole parts found, never what was only being tried", function()
    local function flat(found)
        local out = {}
        for name, value in pairs(found or {}) do
            out[name] = type(value) == "table" and table.concat(value, ",") or tostring(value)
        end
        return out
    end
    local only_tried = 0
    for name, is in pairs({
        ["one that checks its levels"] = { thinks = function(body) return not off(body) end, refuses = function(body)
            return checksLevels(body, { none = true, low = true, high = true }, "'none', 'low', and 'high'")
        end },
        ["one that leaves out what it does not know"] = {
            thinks = function(body) return template(body, "enable_thinking") ~= false end },
        ["one that looks things up without reasoning"] = { thinks = function(body) return not off(body) end, refuses = function(body)
            if body.tools and not off(body) then return "function tools conflict with the default 'reasoning_effort'" end
        end },
        ["one that wants its thinking back"] = { thinks_first = "I need the tool.", refuses = function(body)
            local turn = body.messages[#body.messages].role == "tool" and body.messages[#body.messages - 1]
            if turn and not turn.reasoning_content then return "reasoning_content is missing in assistant tool call message" end
        end },
        ["one that reads no pictures"] = { sees_pictures = false },
    }) do
        local stops = {}
        local r = run(is, { watch = function(r)
            stops[#stops + 1] = { part = r.stage.index, kept = r.kept and flat(r.kept), found = flat(r.found) }
        end })
        local at_the_end = flat(r.found)
        TestRunner:assertTrue(next(at_the_end) ~= nil and #stops > #r.stages, name .. ": something was found out")
        for i, stop in ipairs(stops) do
            TestRunner:assertEqual(stop.kept ~= nil, stop.part > 1, name .. ", request " .. i .. ": kept once a part is through")
            for field, value in pairs(stop.kept or {}) do
                TestRunner:assertEqual(value, at_the_end[field], name .. ", request " .. i .. ": " .. field)
            end
            for field, value in pairs(stop.found) do
                if at_the_end[field] ~= value then only_tried = only_tried + 1 end
            end
        end
        for field, value in pairs(at_the_end) do
            TestRunner:assertEqual(flat(r.kept)[field], value, name .. ": at its end both say the same")
        end
    end
    TestRunner:assertTrue(only_tried > 0, "within a part something is only tried: this is what the difference is for")
end)

TestRunner:test("nothing comes in the time there is: that is said, and not that it does not work", function()
    -- (Google's free tier on a busy evening, 2026-12-27: its largest model silent for 100 seconds)
    for _idx, words in ipairs({ "Cannot reach https://generativelanguage.googleapis.com: timeout", "Cannot reach https://generativelanguage.googleapis.com: connection timed out" }) do
        local r = ProviderProbe.start{ handler = handlerOf("gemini"), base = baseOf("gemini", "gemini-4-hydrogen") }
        r.next()
        TestRunner:assertEqual(r.next({ body = words }), nil, "the rest is not asked")
        TestRunner:assertEqual(#r.results, 1)
        TestRunner:assertEqual(r.results[1].ok, nil, "it could not be told")
        TestRunner:assertTrue(r.results[1].detail:find("no answer within 60 seconds", 1, true) ~= nil, r.results[1].detail)
        TestRunner:assertFalse(r.answered == true, "and nothing is kept")
    end
    local r = ProviderProbe.start{ handler = handlerOf("gemini"), base = baseOf("gemini", "gemini-4-hydrogen") }
    r.next()
    r.next({ body = "Cannot reach generativelanguage.googleapis.com: host or service not provided, or not known" })
    TestRunner:assertEqual(r.results[1].ok, false, "another fault keeps its own words")
    TestRunner:assertTrue(r.results[1].detail:find("host or service", 1, true) ~= nil, r.results[1].detail)
end)

TestRunner:test("a request that cannot be sent is a line of the report, never a silent end", function()
    local r = ProviderProbe.start{ handler = handlerOf("custom_lab"), base = baseOf("custom_lab", "m-fault", LAB) }
    r.next()
    local second = r.next({ code = 200, body = '{"choices":[{"message":{"content":"145"}}]}' })
    TestRunner:assertEqual(second.stage, 2)
    local third = r.next({ fault = "no socket" })
    TestRunner:assertEqual(third.stage, 3, "the test goes on")
    TestRunner:assertEqual(r.results[2].ok, false)
    TestRunner:assertEqual(r.results[2].fault, true, "a fault of ours, not of the model")
    TestRunner:assertTrue(r.results[2].detail:find("no socket", 1, true) ~= nil, r.results[2].detail)
end)

TestRunner:test("a model the plugin has tried: only whether it works, with its own settings", function()
    local r, bodies = run({}, { provider = "deepseek", model = "deepseek-v4-pro", base = {} })
    TestRunner:assertEqual(r.tried, true)
    TestRunner:assertEqual(#r.results, 3, "answers, streaming, Text Search")
    TestRunner:assertEqual(#bodies, 5)
    TestRunner:assertEqual(bodies[4].thinking and bodies[4].thinking.type, "disabled", "the forced call as DeepSeek's rounds send it")
    TestRunner:assertEqual(bodies[5].messages[3].role, "tool", "what was found goes back")
end)

TestRunner:test("the reader's own profile is not tried again; a provider that cannot search is not asked to", function()
    ModelOverrides._setUserForTests({ reasoning_profiles = { custom_lab = {
        { match = "mine", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "high" }, default_option = "high", wire = "effort" } } } })
    local r = run({}, { model = "mine-1" })
    ModelOverrides._setUserForTests(false)
    TestRunner:assertEqual(#r.results, 5, "no line about reasoning")
    r = run({}, { provider = "zai", model = "some-new-model", base = {} })
    for _idx, line in ipairs(r.results) do
        TestRunner:assertTrue(line.label ~= "Text Search", "Z.AI has no way to search yet")
    end
end)

TestRunner:test("Bedrock, whose format is its own: whether it works and can search, and nothing is guessed from the rest", function()
    -- (Converse: a sentence of its own for a refusal, blocks for an answer)
    local asked = {}
    local r = ProviderProbe.start{ handler = handlerOf("bedrock"), base = baseOf("bedrock", "lab.new-model-v1:0") }
    local request = r.next()
    while request do
        local body = json.decode(request.payload)
        asked[#asked + 1] = body
        TestRunner:assertTrue(#asked < 12, "a run ends")
        local last = body.messages[#body.messages].content[1]
        local block = { text = last.toolResult and "It answered with Solvane." or "145" }
        if body.toolConfig and not last.toolResult then
            block = { toolUse = { toolUseId = "t1", name = "ping", input = { ping = "page" } } }
        end
        if body.inferenceConfig.temperature then
            request = r.next({ code = 400, body = json.encode({ message = "`temperature` is deprecated for this model." }) })
        else
            request = r.next({ code = 200, body = json.encode({ stopReason = "end_turn",
                output = { message = { role = "assistant", content = { block } } } }) })
        end
    end
    TestRunner:assertEqual(#r.results, 2, "two lines")
    TestRunner:assertEqual(lineOf(r, "Answers").ok, true, tostring(lineOf(r, "Answers").detail))
    TestRunner:assertEqual(lineOf(r, "Text Search").ok, true, tostring(lineOf(r, "Text Search").detail))
    TestRunner:assertEqual(#asked, 5, "requests")
    TestRunner:assertEqual(r.found.temperature, false, "the temperature it refuses, where Converse has it")
    TestRunner:assertEqual(r.found.tools, true)
    TestRunner:assertEqual(r.found.pictures, nil, "OpenAI's picture block is no question to it")
    TestRunner:assertEqual(r.found.reasoning, nil)
end)

-- A provider with a format of its own, as it answers: `calls` = the tool, `after` = whether
-- the last message brings what the tool found, `says` = the words, `stream` = the same answer
-- in the pieces it streams
local OWN_FORMATS = {
    anthropic = {
        stream = function(reply)
            local events = { '{"type":"message_start","message":{"role":"assistant","content":[],"stop_reason":null}}' }
            for i, block in ipairs(reply.content) do
                local words = block.text or json.encode(block.input)
                local kind, field = "text_delta", "text"
                local opens = '{"type":"text","text":""}'
                if block.type == "tool_use" then
                    kind, field = "input_json_delta", "partial_json"
                    opens = string.format('{"type":"tool_use","id":"%s","name":"%s","input":{}}', block.id, block.name)
                end
                events[#events + 1] = string.format('{"type":"content_block_start","index":%d,"content_block":%s}', i - 1, opens)
                for _idx, piece in ipairs({ words:sub(1, 6), words:sub(7) }) do
                    events[#events + 1] = json.encode({ type = "content_block_delta", index = i - 1,
                        delta = { type = kind, [field] = piece } })
                end
                events[#events + 1] = string.format('{"type":"content_block_stop","index":%d}', i - 1)
            end
            events[#events + 1] = json.encode({ type = "message_delta", delta = { stop_reason = reply.stop_reason } })
            events[#events + 1] = '{"type":"message_stop"}'
            local lines = {}
            for _idx, event in ipairs(events) do
                lines[#lines + 1] = "event: " .. event:match('"type":"([%w_]+)"') .. "\ndata: " .. event .. "\n\n"
            end
            return table.concat(lines)
        end,
        after = function(body)
            local content = body.messages[#body.messages].content
            return type(content) == "table" and content[1].type == "tool_result"
        end,
        calls = { stop_reason = "tool_use", content = { { type = "tool_use", id = "t1", name = "ping", input = { ping = "page" } } } },
        says = function(words) return { stop_reason = "end_turn", content = { { type = "text", text = words } } } end,
    },
    gemini = {
        stream = function(reply) return "data: " .. json.encode(reply) .. "\r\n\r\n" end,
        after = function(body) return body.contents[#body.contents].parts[1].functionResponse ~= nil end,
        calls = { candidates = { { finishReason = "STOP", content = { role = "model",
            parts = { { functionCall = { name = "ping", args = { ping = "page" } } } } } } } },
        says = function(words)
            return { candidates = { { finishReason = "STOP", content = { role = "model", parts = { { text = words } } } } } }
        end,
    },
    ollama = {
        stream = function(reply)
            return json.encode({ done = false, message = reply.message }) .. "\n"
                .. json.encode({ done = true, done_reason = "stop", message = { role = "assistant", content = "" } }) .. "\n"
        end,
        after = function(body) return body.messages[#body.messages].role == "tool" end,
        calls = { done = true, message = { role = "assistant", content = "",
            tool_calls = { { ["function"] = { name = "ping", arguments = { ping = "page" } } } } } },
        says = function(words) return { done = true, done_reason = "stop", message = { role = "assistant", content = words } } end,
    },
    perplexity = {
        says = function(words)
            return { status = "completed", output = { { type = "message", role = "assistant",
                content = { { type = "output_text", text = words } } } } }
        end,
    },
    cohere = {
        says = function(words)
            return { finish_reason = "COMPLETE", message = { role = "assistant", content = { { type = "text", text = words } } } }
        end,
    },
}
-- Runs a test there; returns the run, the bodies it sent and how each question with a tool in
-- it was asked. `is.lost` = no stream there shows a lookup, `is.refuses(request)` = the sentence
-- of a refusal, or nil
local function runOwn(provider, model, is)
    is = is or {}
    local format, asked, how = OWN_FORMATS[provider], {}, {}
    local r = ProviderProbe.start{ handler = handlerOf(provider), base = baseOf(provider, model) }
    local request = r.next()
    while request do
        local body = json.decode(request.payload)
        local streams = body.stream == true or request.url:find(":streamGenerateContent?alt=sse", 1, true) ~= nil
        asked[#asked + 1] = body
        TestRunner:assertTrue(#asked < 12, "a run ends")
        local reply = format.says("145")
        if body.tools then
            how[#how + 1] = streams and "stream" or "whole"
            reply = format.after(body) and format.says("It answered with Solvane.") or format.calls
            if is.lost and streams and reply == format.calls then reply = format.says("Words alone.") end
        end
        local refusal = is.refuses and is.refuses(request)
        if refusal then
            request = r.next({ code = 400, body = json.encode({ error = { message = refusal } }) })
        else
            request = r.next({ code = 200, body = streams and format.stream(reply) or json.encode(reply) })
        end
    end
    return r, asked, table.concat(how, ", ")
end

TestRunner:test("the five we have tried that speak a format of their own: whether they work, and can search", function()
    local ModelLists = require("koassistant.request.model_lists")
    for provider, format in pairs(OWN_FORMATS) do
        local r, asked = runOwn(provider, ModelLists[provider][1])
        TestRunner:assertEqual(lineOf(r, "Answers").ok, true, provider .. ": " .. tostring(lineOf(r, "Answers").detail))
        TestRunner:assertEqual(lineOf(r, "Answers").detail, '"145"', provider)
        TestRunner:assertEqual(#r.results, format.after and 2 or 1, provider .. ": lines")
        TestRunner:assertEqual(#asked, format.after and 4 or 1, provider .. ": requests")
        if format.after then
            TestRunner:assertEqual(lineOf(r, "Text Search").ok, true, provider .. ": " .. tostring(lineOf(r, "Text Search").detail))
        end
        TestRunner:assertTrue(r.tried, provider .. ": its settings stay as they are")
    end
end)

TestRunner:test("there too Text Search is asked as the app asks: in a stream, and one that loses its lookups is found out", function()
    for _idx, case in ipairs({ { "anthropic", "claude-opus-9-1" }, { "gemini", "gemini-9-flash" }, { "ollama", "reader-model:7b" } }) do
        local provider, model = case[1], case[2]
        local r, _asked, how = runOwn(provider, model)
        TestRunner:assertEqual(how, "stream, whole, stream", provider .. ": the forced one is asked for whole")
        TestRunner:assertEqual(r.found.tools, true, provider)
        TestRunner:assertEqual(r.found.tools_streamed, true, provider .. ": read out of its pieces")
        r, _asked, how = runOwn(provider, model, { lost = true })
        TestRunner:assertEqual(how, "stream, whole, stream, whole, whole", provider .. ": twice before it is blamed")
        TestRunner:assertEqual(r.found.tools, true, provider)
        TestRunner:assertEqual(r.found.tools_streamed, false, provider)
        TestRunner:assertTrue(ModelConstraints.canLookUpWhileAnswering(provider, model, false), provider)
        ModelOverrides.recordTested(provider, model, r.found)
        TestRunner:assertFalse(ModelConstraints.canLookUpWhileAnswering(provider, model, false),
            provider .. ": the app then looks things up before the answer")
        ModelOverrides._setDerivedForTests(false)
    end
end)

TestRunner:test("a count of the thinking that is refused is no fault of the stream", function()
    local BETA = ModelConstraints.THINKING_COUNT_BETA
    local counted, plain = 0, 0
    local function refuses(request)
        if request.headers["anthropic-beta"] ~= BETA then plain = plain + 1 return nil end
        counted = counted + 1
        return "Unexpected value(s) `" .. BETA .. "` for the `anthropic-beta` header."
    end
    for _idx, model in ipairs({ "claude-opus-9-1", "claude-sonnet-5-6" }) do
        counted, plain = 0, 0
        local r, _asked, how = runOwn("anthropic", model, { refuses = refuses })
        TestRunner:assertEqual(how, "stream, stream, whole, stream", model .. ": once more without it, as a chat does")
        TestRunner:assertEqual(counted, 1, model .. ": asked for once")
        TestRunner:assertEqual(plain, 4, model)
        TestRunner:assertEqual(r.found.tools_streamed, true, model)
        TestRunner:assertEqual(lineOf(r, "Text Search").ok, true, model .. ": " .. tostring(lineOf(r, "Text Search").detail))
    end
    -- any other refusal of the stream is held against the question in one piece
    local r, _asked, how = runOwn("anthropic", "claude-opus-9-1", { refuses = function(request)
        return request.payload:find('"stream":true', 1, true) and "Streaming is not offered with tools here." or nil
    end })
    TestRunner:assertEqual(how, "stream, whole, whole, whole")
    TestRunner:assertEqual(r.found.tools_streamed, false)
end)

-- What a provider's own handler sends for a question with a tool in it, caught before it goes
-- out, and whether it takes the answer whole. `streaming` = Enable Streaming
local function sentByTheApp(provider, base, streaming)
    local handler = handlerOf(provider)
    local own, sent = rawget(handler, "backgroundRequest"), nil
    handler.backgroundRequest = function(_self, url, headers, body)
        sent = { url = url, headers = headers, body = json.decode(body) }
        return function() end
    end
    local config = {}
    for name, value in pairs(base) do config[name] = value end
    config.features = { enable_streaming = streaming }
    for name, value in pairs(base.features or {}) do config.features[name] = value end
    config.api_params = { max_tokens = 16, temperature = (base.features or {}).default_temperature }
    config.enable_web_search = false
    config.tools = { specs = { ProviderProbe.PING }, mode = "AUTO" }
    local ok, result = pcall(handler.query, handler, { { role = "user", content = ProviderProbe.SHORT } }, config)
    handler.backgroundRequest = own
    assert(ok, provider .. ": " .. tostring(result))
    return sent, type(result) == "table" and result._non_streaming == true
end

-- Two values told apart, whatever the order of their fields
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for name, value in pairs(a) do if not same(value, b[name]) then return false, name end end
    for name in pairs(b) do if a[name] == nil then return false, name end end
    return true
end

TestRunner:test("the test sends what each provider's own handler sends, in a stream and in one piece", function()
    local ModelLists = require("koassistant.request.model_lists")
    local ToolWire = require("koassistant.api.tool_wire")
    local streams, whole = 0, {}
    local providers = { "custom_lab" }
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        -- (the subscription is asked one short question, never this)
        if provider ~= "openai_codex" and ToolWire.hasAdapter(provider) then providers[#providers + 1] = provider end
    end
    for _idx, provider in ipairs(providers) do
        local model = provider == "custom_lab" and "m-lab" or ModelLists[provider][1]
        local base = baseOf(provider, model, provider == "custom_lab" and LAB or {})
        local function hold(app, stream)
            local how = provider .. (stream and ", in a stream: " or ", in one piece: ")
            local req = ProviderProbe.request(handlerOf(provider), base, { stream = stream, tools = "AUTO", max_tokens = 16 })
            TestRunner:assertEqual(req.url, app.url, how .. "the address")
            local alike, where = same(json.decode(req.payload), app.body)
            TestRunner:assertTrue(alike, how .. "the body, " .. tostring(where))
            -- (Ollama, whose stream is lines of JSON, is not told which form we take)
            if stream and provider == "ollama" then app.headers["Accept"] = "text/event-stream" end
            alike, where = same(req.headers, app.headers)
            TestRunner:assertTrue(alike, how .. "the headers, " .. tostring(where))
        end
        local app, answers_whole = sentByTheApp(provider, base, true)
        TestRunner:assertEqual(handlerOf(provider).streams == false, answers_whole,
            provider .. ": its handler says whether its answers come whole")
        if answers_whole then
            whole[#whole + 1] = provider
        else
            streams = streams + 1
            hold(app, true)
        end
        app, answers_whole = sentByTheApp(provider, base, false)
        TestRunner:assertTrue(answers_whole, provider .. ": with streaming off every answer comes whole")
        hold(app)
    end
    TestRunner:assertTrue(streams > 25, "providers asked in a stream: " .. streams)
    TestRunner:assertEqual(table.concat(whole, " "), "bedrock")
end)

TestRunner:test("a Claude that is not on our list: what it was never sent is not called taken", function()
    -- (to one we do not know go no temperature and no forced call: ModelConstraints.unlisted)
    local id = "claude-opus-9-1"
    local function requests()
        local base = baseOf("anthropic", id)
        base.api_params = { temperature = 0.7, max_tokens = 2000 }
        base.tools = { specs = { ProviderProbe.PING }, mode = "ANY" }
        return handlerOf("anthropic"):buildRequestBody({ { role = "user", content = "x" } }, base).body
    end
    local before = requests()
    TestRunner:assertEqual(before.temperature, nil, "none is sent")
    TestRunner:assertEqual(before.tool_choice.type, "auto", "nor is a call forced")
    local r, asked = runOwn("anthropic", id)
    for _idx, body in ipairs(asked) do
        TestRunner:assertEqual(body.temperature, nil)
        TestRunner:assertTrue(body.tool_choice == nil or body.tool_choice.type == "auto")
    end
    TestRunner:assertFalse(r.tried)
    TestRunner:assertEqual(r.found.tools, true, "that it searches is found out")
    TestRunner:assertEqual(r.found.temperature, nil, "of a temperature nothing")
    TestRunner:assertEqual(r.found.forced_tool, nil, "nor of a forced call")
    ModelOverrides.recordTested("anthropic", id, r.found)
    local after = requests()
    TestRunner:assertEqual(after.temperature, nil, "and the next request is what it was")
    TestRunner:assertEqual(after.tool_choice.type, "auto")
    ModelOverrides._setDerivedForTests(false)
end)

TestRunner:test("a docs-based provider: its documented way first, a way of its own is the only one", function()
    local _r, bodies = run({ thinks = function(body) return not (body.thinking and body.thinking.type == "disabled") end },
        { provider = "minimax", model = "MiniMax-M9", base = {} })
    local tries = {}
    for _idx, body in ipairs(bodies) do
        if body.thinking or off(body) or body.chat_template_kwargs or body.enable_thinking ~= nil then
            tries[#tries + 1] = body.thinking and "thinking" or "another"
        end
    end
    TestRunner:assertEqual(tries[1], "thinking", "MiniMax's documented way first")
    TestRunner:assertEqual(ModelConstraints.reasoningWays("requesty"), nil, "Requesty has its own")
    local r2, sent = run({ thinks = function(body) return not (body.reasoning and body.reasoning.enabled == false) end },
        { provider = "requesty", model = "somelab/new-model", base = {} })
    TestRunner:assertEqual(r2.found.can_disable, true)
    TestRunner:assertEqual(r2.found.wire, nil, "nothing to choose")
    for _idx, body in ipairs(sent) do
        TestRunner:assertTrue(body.chat_template_kwargs == nil and body.enable_thinking == nil and body.reasoning_effort == nil,
            "no other way is tried")
    end
    TestRunner:assertEqual(nextRequest(r2, { force = "off" }).reasoning.enabled, false, "and it is kept")
end)

TestRunner:test("a test comes before a row of ours that nobody has tried", function()
    -- gpt-oss on Cerebras: our row says it cannot stop; this server lets it
    local r = run({ thinks = function(body) return not off(body) end }, { provider = "cerebras", model = "gpt-oss-120b", base = {} })
    TestRunner:assertEqual(r.tried, false, "Cerebras is known from its documentation alone")
    TestRunner:assertEqual(nextRequest(r, { force = "off" }).reasoning_effort, "none", "as the test found it")
end)

package.loaded["datastorage"] = saved_storage
ModelOverrides._setUserForTests(saved_user)
ModelOverrides._setDerivedForTests(saved_derived)

return TestRunner:summary()
