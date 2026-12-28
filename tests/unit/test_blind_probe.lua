--[[
The app's own Test Model, held against real servers: twenty-one models (B892).

`lua tests/model_audit.lua --blind --send` adds a model we know as a server of the
reader's own, hides everything the plugin knows about it, runs Test Model on it
as the app does, and compares what the plugin would then do with what it does under
the model's own name (tests/lib/blind_probe.lua). With --keep the servers' answers
go to tests/fixtures/blind_answers/, and this file asks them again for nothing:

- each model's report, line by line, as a reader would see it
- against our own tables: nothing lost, no contradiction
- the app's next requests: every one is a request that server answered

A change to how an answer is read fails here with the server's own words. A change
to what is ASKED may need an answer nobody kept: the failure names the question, and
the run above (some cents, its own yes) keeps it. Until then the answer can be taken
from what we know, with its reason (UNASKED).

And: a docs-based provider is asked the very questions a custom server is, so what
holds for the one holds for the other.

Run: lua tests/unit/test_blind_probe.lua  (or lua tests/run_tests.lua --unit)
]]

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
    return tests_dir
end
local tests_dir = setupPaths()
require("mock_koreader")

local json = require("json")
local BlindProbe = require("blind_probe")
local ConfigHelper = require("koassistant.core.config_helper")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelFacts = require("koassistant.request.model_facts")
local ModelLists = require("koassistant.request.model_lists")
local ModelOverrides = require("koassistant.request.model_overrides")
local ProviderProbe = require("koassistant.api.provider_probe")
local TestRunner = require("test_runner"):new()

local saved_user, saved_derived = ModelOverrides._user, ModelOverrides._derived
local saved_storage = package.loaded["datastorage"]
ModelOverrides._setUserForTests(false)     -- no custom_models.lua from disk
ModelOverrides._setDerivedForTests(false)  -- nothing found out from disk
-- What is recorded stays in memory: no settings folder in here
package.loaded["datastorage"] = { getSettingsDir = function() return "/nonexistent-koa-unit-test" end }

print("")
print(string.rep("=", 50))
print("  Test Model, blind, on real servers (B892)")
print(string.rep("=", 50))

-- ── A model nobody knows ────────────────────────────────────────────────────

print("  [a model as one we never had]")

TestRunner:test("a model we know is opened as a server somebody added by hand", function()
    local subject = assert(BlindProbe.open("deepseek", "deepseek-flash", "a-key"))
    TestRunner:assertTrue(subject.id:match("^custom_") ~= nil, "a server of the reader's own")
    TestRunner:assertEqual(subject.base.base_url, "https://api.deepseek.com/v1/chat/completions", "at its provider's address")
    TestRunner:assertEqual(subject.handler, require("koassistant.api.custom_openai"), "with the handler such a server gets")
    TestRunner:assertEqual(ModelConstraints.isProbed(subject.id, subject.model), false, "and nobody has tried it")
    TestRunner:assertEqual(subject.list.url, "https://api.deepseek.com/v1/models", "its list, beside the chat address")
    TestRunner:assertEqual(subject.list.headers["Authorization"], "Bearer a-key")
    local known = BlindProbe.knows(subject.id, subject.model)
    TestRunner:assertEqual(known.reasons, nil, "nothing is known of its reasoning")
    TestRunner:assertEqual(known.longest, nil, "nor of its longest answer")
    TestRunner:assertEqual(known.pictures, true, "its name alone says that it reads pictures, as at any server")
    for provider, door in pairs({
        gemini = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
        anthropic = "https://api.anthropic.com/v1/chat/completions",
    }) do
        TestRunner:assertEqual(BlindProbe.door(provider), door, provider .. " in OpenAI's format too")
    end
    local none, why = BlindProbe.open("bedrock", "deepseek.v3.2", "a-key")
    TestRunner:assertTrue(none == nil and type(why) == "string", "Bedrock has no such address")
end)

-- ── The comparison ──────────────────────────────────────────────────────────

print("  [the comparison]")

TestRunner:test("lost, known beyond us, a contradiction: judged by what a reader could use", function()
    local function verdict(field, ours, found)
        local rows = BlindProbe.compare({ [field] = ours }, { [field] = found })
        return rows[1] and rows[1].verdict
    end
    for _idx, case in ipairs({
        { "tools", true, true, "same" }, { "tools", true, false, "less" }, { "tools", false, true, "more" },
        { "tools", nil, true, "new" }, { "tools", true, nil, "open" }, { "tools", nil, nil, nil },
        { "off", true, false, "less" }, { "off", false, true, "more" },
        { "reasons", true, false, "other" }, { "by_itself", false, true, "other" },
        { "levels", { "low", "high" }, { "low", "high" }, "same" },
        { "levels", { "low", "high" }, { "low", "high", "max" }, "more" },
        { "levels", { "low", "high" }, { "low" }, "less" },
        { "levels", { "low", "high" }, { "low", "max" }, "other" },
        { "longest", 8192, 4096, "less" }, { "longest", 8192, 16384, "more" }, { "longest", 8192, 8192, "same" },
        { "temperature", "free", "none", "less" }, { "temperature", "only 1", "none", "same" },
        { "temperature", "none", "free", "more" },
    }) do
        local name = case[1] .. ": " .. tostring(case[2]) .. " / " .. tostring(case[3])
        TestRunner:assertEqual(verdict(case[1], case[2], case[3]), case[4], name)
    end
end)

-- ── The answers that are kept ───────────────────────────────────────────────

print("  [kept answers]")

local function payload(fields, words)
    local body = { model = "m", messages = { { role = "user", content = words or ProviderProbe.SHORT } } }
    for name, value in pairs(fields or {}) do body[name] = value end
    return json.encode(body)
end

TestRunner:test("a question's line: the same for another number, another for another setting", function()
    local function ask(fields, words) return BlindProbe.askedFor(payload(fields, words)) end
    TestRunner:assertEqual(ask({ max_tokens = 16 }), ask({ max_tokens = 256 }), "its room is no part of it")
    TestRunner:assertTrue(ask({ max_tokens = 10000000 }) ~= ask({ max_tokens = 256 }), "but the longest answer is a question")
    TestRunner:assertTrue(ask({ reasoning_effort = "low" }) ~= ask({ reasoning_effort = "high" }), "a level")
    TestRunner:assertTrue(ask(nil, ProviderProbe.THINK) ~= ask(nil, ProviderProbe.HARD), "another question")
    TestRunner:assertTrue(ask({ temperature = 0.7 }) ~= ask(), "a temperature")
    TestRunner:assertEqual(ask({ temperature = 0.7 }), ask({ temperature = 1 }), "whichever")
end)

local function clean(text) return (text:gsub("SECRET", "<key>")) end

TestRunner:test("what is kept of an answer: what the test reads, without ids or keys", function()
    local file = BlindProbe.keep({ provider = "lab", model = "m",
        entry = { id = "m", created = 1798402848, context_length = 8000 },
        records = {
            { payload = payload({ reasoning_effort = "zero" }), code = 422, body = json.encode({ error = {
                message = "unknown variant `zero` (request_id: a6869852-1154) for key SECRET", type = "invalid_request_error" } }) },
            { payload = payload(), code = 200, body = json.encode({ id = "chatcmpl-1", created = 1, choices = { {
                finish_reason = "stop", message = { role = "assistant", content = "ok", reasoning_content = string.rep("so ", 50) } } },
                usage = { completion_tokens = 9, prompt_tokens = 7, completion_tokens_details = { reasoning_tokens = 6 } } }) },
            { payload = payload({ stream = true }), code = 200, body = 'data: {"id":"x"}\n\ndata: [DONE]\n\n' },
            { payload = payload(), code = 500, body = "asked again" },
            { payload = payload({ reasoning_effort = "low" }), code = 400, body = '{"error":"no such field"}' },
        } }, "2026-12-27", clean)
    TestRunner:assertEqual(file:find("SECRET", 1, true), nil, "no key")
    TestRunner:assertEqual(file:find("a6869852", 1, true), nil, "no id of a request")
    TestRunner:assertEqual(file:find("chatcmpl", 1, true), nil, "no id of an answer")
    TestRunner:assertEqual(file:find("1798402848", 1, true), nil, "no time")
    local kept = json.decode(file)
    TestRunner:assertEqual(kept.entry.context_length, 8000, "the list's own entry")
    TestRunner:assertEqual(#kept.answers, 4, "each question once, its first answer")
    local server = BlindProbe.replay(kept)
    local code, body = server({ payload = payload({ max_tokens = 99 }) })
    local message = json.decode(body).choices[1].message
    TestRunner:assertEqual(code, 200)
    TestRunner:assertEqual(message.content, "ok")
    TestRunner:assertTrue(#message.reasoning_content <= 60, "the start of its thinking is enough")
    TestRunner:assertEqual(json.decode(body).usage.completion_tokens_details.reasoning_tokens, 6)
    code, body = server({ payload = payload({ reasoning_effort = "zero" }) })
    TestRunner:assertEqual(code, 422)
    TestRunner:assertEqual(json.decode(body).error.message, "unknown variant `zero` for key <key>")
    code, body = server({ payload = payload({ reasoning_effort = "low" }) })
    TestRunner:assertTrue(code == 400 and json.decode(body).error == "no such field", "a refusal that is a bare sentence")
    code, body = server({ payload = payload({ stream = true }) })
    TestRunner:assertTrue(code == 200 and ProviderProbe.looksLikeSSE(body), "a stream is one")
    code, body = server({ payload = payload({ reasoning_effort = "max" }) })
    TestRunner:assertTrue(code == nil and body:find("reasoning_effort=max", 1, true) ~= nil, "what was never asked is named")
end)

TestRunner:test("a stream with a lookup in it is kept in its pieces, and read as it was", function()
    local ChatStream = require("chat_stream")
    local message = { content = "I look it up.", reasoning_content = "so so so", tool_calls = {
        { id = "call_a6869852", type = "function", ["function"] = { name = "ping", arguments = '{"ping":"page"}' } },
        { id = "call_b77", type = "function", ["function"] = { name = "ping", arguments = "{}" } },
    } }
    local asks = payload({ stream = true, tools = { ProviderProbe.PING }, tool_choice = "auto" }, "Call the ping tool")
    local function keptOf(body)
        local file = BlindProbe.keep({ provider = "lab", model = "m", records = { { payload = asks, code = 200, body = body } } },
            "2026-12-28", clean)
        local code, again = BlindProbe.replay(json.decode(file))({ payload = asks })
        TestRunner:assertEqual(code, 200)
        return file, again
    end
    for shape in pairs(ChatStream.SHAPES) do
        local body = ChatStream.of(message, "tool_calls", shape)
        local file, again = keptOf(body)
        TestRunner:assertEqual(file:find("a6869852", 1, true), nil, shape .. ": no id of a request")
        local kind, _text, turn = ProviderProbe.streamed(again)
        TestRunner:assertEqual(kind, "calls", shape)
        TestRunner:assertEqual(#turn.calls, 2, shape)
        TestRunner:assertEqual(turn.calls[1].args.ping, "page", shape)
        TestRunner:assertEqual(turn.raw_assistant_turn.content, "I look it up.", shape)
        local _all, pieces = body:gsub("tool_calls\":%[", "")
        TestRunner:assertEqual(select(2, again:gsub("tool_calls\": %[", "")), pieces, shape .. ": every piece of the calls")
        TestRunner:assertEqual(again:find(": a comment", 1, true) ~= nil, shape == "comments", shape)
    end
    -- (a long thought costs no page of the file)
    local long = ChatStream.of({ reasoning_content = "so" }, "stop"):gsub("data: %[DONE%]\n\n", "")
    local _file, again = keptOf(long:rep(40) .. "data: [DONE]\n\n")
    TestRunner:assertEqual(select(2, again:gsub("reasoning_content", "")), 3)
    -- what an event says went wrong is kept with the words the app reads
    _file, again = keptOf('data: {"error":{"message":"Busy for key SECRET","code":502}}\n\n')
    TestRunner:assertEqual(select(5, ProviderProbe.streamed(again)), "Busy for key <key>")
    -- OpenRouter's stream begins with a line that is no event: still a stream
    local plain = BlindProbe.keep({ provider = "lab", model = "m", records = { { payload = payload({ stream = true }), code = 200,
        body = ": AT WORK\n\ndata: {\"id\":\"x\"}\n\n" } } }, "2026-12-28", clean)
    TestRunner:assertEqual(plain:find("AT WORK", 1, true), nil)
    TestRunner:assertTrue(plain:find("data: ", 1, true) ~= nil)
end)

TestRunner:test("an answer kept whole is given in pieces where it is asked in a stream now", function()
    local WHOLE = { choices = { { finish_reason = "tool_calls", message = { role = "assistant", reasoning = "so",
        tool_calls = { { id = "call_1", type = "function", ["function"] = { name = "ping", arguments = '{"ping":"page"}' } } } } } } }
    local fields = { tools = { ProviderProbe.PING }, tool_choice = "auto" }
    for provider, sign in pairs({ groq = '"reasoning":"', openrouter = ": still at work", deepseek = '"arguments":""' }) do
        local server = BlindProbe.replay({ provider = provider, answers = {
            { ask = "ping · tools auto", code = 200, body = WHOLE }, { ask = "ok · tools auto", code = 400, body = { error = "no tools" } } } })
        fields.stream = true
        local code, body = server({ payload = payload(fields, "Call the ping tool") })
        TestRunner:assertEqual(code, 200)
        TestRunner:assertEqual((ProviderProbe.streamed(body)), "calls", provider)
        TestRunner:assertTrue(body:find(sign, 1, true) ~= nil, provider .. " as it sends its own")
        code = server({ payload = payload(fields) })
        TestRunner:assertEqual(code, 400, "a refusal is one either way")
        code = server({ payload = payload({ stream = true }) })
        TestRunner:assertEqual(code, nil, "what was never asked stays so")
        fields.stream = nil
        TestRunner:assertEqual(select(2, server({ payload = payload(fields, "Call the ping tool") })):sub(1, 1), "{", "whole where it is asked whole")
    end
end)

TestRunner:test("a refusal is kept as the app reads it, whatever shape it has", function()
    local BaseHandler = require("koassistant.api.base")
    for name, body in pairs({
        ["OpenAI's, with a code"] = '{"error":{"message":"no such level","type":"invalid_request_error","param":"reasoning_effort",'
            .. '"code":"unsupported_value"}}',
        ["Gemini's: a list of one"] = '[{"error":{"code":400,"message":"no such level","status":"INVALID_ARGUMENT"}}]',
        ["FastAPI's: a sentence"] = '{"detail":"no such level"}',
        ["FastAPI's: a list"] = '{"detail":[{"loc":["body","reasoning_effort"],"msg":"no such level","type":"enum"}]}',
        ["a bare message"] = '{"message":"no such level","type":"invalid_request_invalid_args","param":"reasoning_effort"}',
        ["Bedrock's"] = '{"Message":"no such level"}',
        ["a page of its own"] = "<html>no such level</html>",
        ["nothing in it"] = "{}",
    }) do
        local file = BlindProbe.keep({ provider = "lab", model = "m", records = { { payload = payload(), code = 400, body = body } } },
            "2026-12-28", clean)
        local code, again = BlindProbe.replay(json.decode(file))({ payload = payload() })
        TestRunner:assertEqual(BaseHandler.formatNon200(code, again), BaseHandler.formatNon200(400, body), name)
    end
end)

TestRunner:test("a busy server's answer gives way to the next one to the same question", function()
    local OK = '{"choices":[{"message":{"role":"assistant","content":"ok"}}]}'
    local function kept_code(...)
        local records = {}
        for i, code in ipairs({ ... }) do records[i] = { payload = payload(), code = code, body = code == 200 and OK or "{}" } end
        local answers = json.decode(BlindProbe.keep({ provider = "lab", model = "m", records = records }, "2026-12-28", clean)).answers
        TestRunner:assertEqual(#answers, 1, "one line for one question")
        return answers[1].code
    end
    TestRunner:assertEqual(kept_code(429, 200), 200)
    TestRunner:assertEqual(kept_code(0, 503, 400), 400, "a refusal says something of the model")
    TestRunner:assertEqual(kept_code(429, 429), 429, "busy both times: that is what it was")
    TestRunner:assertEqual(kept_code(200, 429), 200)
    TestRunner:assertEqual(kept_code(400, 200), 400, "else the first")
end)

TestRunner:test("a copy that lost something says so when it is kept", function()
    ModelOverrides._setDerivedForTests({ version = 1 })
    local path = tests_dir .. "/fixtures/blind_answers/deepseek_deepseek-flash.json"
    local handle = assert(io.open(path, "rb"))
    local text = handle:read("*a")
    handle:close()
    local results = {}
    for i, part in ipairs({ { true, "Answers", '"145"' }, { true, "Streaming" }, { true, "Reasoning", "can be turned off (low, high, max)" },
            { true, "Text Search" }, { true, "Longest Answer", "393,216 tokens" }, { true, "Images" } }) do
        results[i] = { ok = part[1], label = part[2], detail = part[3] }
    end
    TestRunner:assertEqual(table.concat(BlindProbe.differs(text, results, clean), "\n"), "", "the copy says what the run said")
    -- (its thinking not copied: the model then looks as if it had none)
    local lossy = json.decode(text)
    for _idx, answer in ipairs(lossy.answers) do
        if answer.code == 200 and type(answer.body) == "table" then
            answer.body.choices[1].message.reasoning_content, answer.body.usage = nil, nil
        end
    end
    local differs = table.concat(BlindProbe.differs(json.encode(lossy), results, clean), "\n")
    TestRunner:assertTrue(differs:find("v Reasoning: can be turned off (low, high, max)  ->  ", 1, true) ~= nil, differs)
    ModelOverrides._setDerivedForTests(false)
end)

-- ── Real servers ────────────────────────────────────────────────────────────

print("  [real servers]")

-- The report of each model as a reader sees it: v = it does, x = it does not, - = it could not be told
local REPORTS = {
    ["openai/gpt-5.6-luna"] = {
        'v Answers: "145" (no temperature is sent to it)', "v Streaming",
        "v Reasoning: can be turned off (low, medium, high, xhigh)",
        "v Text Search: it looks things up without reasoning", "v Longest Answer: 128,000 tokens", "v Images" },
    ["deepseek/deepseek-flash"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: can be turned off (low, high, max)", "v Text Search",
        "v Longest Answer: 393,216 tokens", "v Images" },
    ["qwen/qwen3.8-flash"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: can be turned off (minimal, low, medium, high, xhigh, max)",
        "v Text Search", "v Longest Answer: 131,072 tokens", "v Images" },
    ["zai/glm-5.3-flash"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: always on (low, high, max)", "v Text Search",
        "v Longest Answer: 131,072 tokens", "v Images" },
    ["groq/openai/gpt-oss-120b"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: always on (low, medium, high)", "v Text Search",
        "v Longest Answer: 65,536 tokens", "x Images: it takes none" },
    ["together/deepseek-ai/DeepSeek-V4.1-Flash-1017"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: can be turned off (low, medium, high, xhigh, max)", "v Text Search",
        "v Longest Answer: 1,048,576 tokens for the text and the answer together", "v Images" },
    ["mistral/mistral-small-latest"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: only when asked (high)", "v Text Search",
        "- Longest Answer: the server names no limit", "v Images" },
    ["mistral/ministral-8b-latest"] = {
        'v Answers: "52"', "v Streaming", "x Reasoning: it has none", "v Text Search",
        "- Longest Answer: the server names no limit", "v Images" },
    ["mistral/mistral-large-latest"] = {
        "v Answers: it reasons first, and this short test left no room for the answer", "v Streaming",
        "v Reasoning: always on (low, medium, high)", "v Text Search", "v Longest Answer: 262,144 tokens", "v Images" },
    ["openai/gpt-6-luna"] = {
        'v Answers: "145" (no temperature is sent to it)', "v Streaming",
        "v Reasoning: can be turned off (low, medium, high, xhigh)",
        "v Text Search: it looks things up without reasoning", "v Longest Answer: 128,000 tokens", "v Images" },
    ["deepseek/deepseek-v4-pro"] = {
        "v Answers: it reasons first, and this short test left no room for the answer", "v Streaming",
        "v Reasoning: can be turned off (low, high, max)", "v Text Search", "v Longest Answer: 393,216 tokens",
        "x Images: it takes one, but does not see what is on it" },
    ["groq/qwen/qwen3.8-27b"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: only when asked (low, medium, high)",
        -- (a free key's 1,000 tokens of answer a minute, B290)
        "- Text Search: could not be tested: HTTP 429 - Rate limit reached for model `qwen/qwen3.8-27b` in organization "
            .. "`<id>` service tier `on_demand` on output tokens per minute (OTPM): Limit 1000, Used 981, Requested 659. "
            .. "Please try again in 38.4s. Need",
        "v Longest Answer: 16,384 tokens", "v Images" },
    ["kimi/kimi-k3"] = {
        'v Answers: "145" (no temperature is sent to it)', "v Streaming", "v Reasoning: can be turned off (low, high, max)",
        "v Text Search", "- Longest Answer: the server names no limit", "v Images" },
    ["anthropic/claude-haiku-5-5"] = {
        'v Answers: "145" (no temperature is sent to it)', "v Streaming", "v Reasoning: can be turned off", "v Text Search",
        "v Longest Answer: 128,000 tokens", "v Images" },
    ["gemini/gemini-3.5-flash-lite"] = {
        'v Answers: "145"', "v Streaming", "- Reasoning: none seen", "v Text Search",
        "- Longest Answer: the server names no limit", "v Images" },
    ["cohere/command-a-reasoning-08-2025"] = {
        'v Answers: "To determine the current page you\'re on…"', "v Streaming", "v Reasoning: can be turned off (high)",
        "v Text Search", "v Longest Answer: 288,768 tokens for the text and the answer together", "x Images: it takes none" },
    ["fireworks/accounts/fireworks/models/deepseek-v4p1-flash"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: can be turned off (low, medium, high, xhigh, max)", "v Text Search",
        "v Longest Answer: 1,048,576 tokens", "v Images" },
    ["a2agent/MiniMax-M3"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: can be turned off (low, medium, high, xhigh, max)", "v Text Search",
        "v Longest Answer: 524,288 tokens", "v Images" },
    ["nanogpt/z-ai/glm-5.3-flash"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: always on (low, high, max)", "v Text Search",
        "- Longest Answer: the server names no limit", "v Images" },
    ["opencode/deepseek-v4.1-flash"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: can be turned off (low, high, max)", "v Text Search",
        "v Longest Answer: 384,000 tokens", "v Images" },
    ["openrouter/z-ai/glm-5.4"] = {
        'v Answers: "145"', "v Streaming", "v Reasoning: always on (low, high, max)", "v Text Search",
        "v Longest Answer: 943,718 tokens", "v Images" },
}
-- Where our own tables say more than the test finds, and nothing is lost by it
local NO_LOSS = {
    -- "(the minimal alias is accepted)", its server says after the list: another word for low
    ["together/deepseek-ai/DeepSeek-V4.1-Flash-1017"] = { levels = true },
    -- the gateway's own list against rows of ours that are the older ones (B1133)
    ["opencode/deepseek-v4.1-flash"] = { levels = true, longest = true },
    ["openrouter/z-ai/glm-5.4"] = { levels = true },
}
-- Questions the test asks since the answers were kept, and what is taken for each answer.
-- A run with --keep has them all: its model leaves this list.
local TAKEN = { 200, '{"choices":[{"message":{"content":"ok"}}]}' }
local UNASKED = {
    -- its refusal names both among the levels it takes
    ["a2agent/MiniMax-M3"] = { ["ok · temperature · reasoning_effort=xhigh"] = TAKEN,
        ["ok · temperature · reasoning_effort=max"] = TAKEN },
    -- taken when we probed the model ourselves (the row of its family, 2026-08-15)
    ["fireworks/accounts/fireworks/models/deepseek-v4p1-flash"] = { ["ok · temperature · reasoning_effort=xhigh"] = TAKEN,
        ["ok · temperature · reasoning_effort=max"] = TAKEN },
    -- its refusals were kept without their words, so the levels they named are asked for one by
    -- one: our own row has low and medium, and it refused xhigh
    ["gemini/gemini-3.5-flash-lite"] = { ["ok · temperature · reasoning_effort=low"] = TAKEN,
        ["ok · temperature · reasoning_effort=medium"] = TAKEN, ["ok · temperature · reasoning_effort=max"] = { 400, "{}" } },
}

for _idx, model in ipairs(BlindProbe.MODELS) do
    local name = model.provider .. "/" .. model.model
    TestRunner:test(name, function()
        local path = tests_dir .. "/fixtures/blind_answers/" .. model.provider .. "_" .. model.model:gsub("^.*/", "") .. ".json"
        local handle = assert(io.open(path, "rb"), "no kept answers: " .. path)
        local kept = json.decode(handle:read("*a"))
        handle:close()

        ModelOverrides._setDerivedForTests({ version = 1 })
        local ours = BlindProbe.knows(model.provider, model.model)
        local subject = assert(BlindProbe.open(model.provider, model.model, "a-key"))
        local replay, asked, taken, room = BlindProbe.replay(kept), 0, {}, 0
        local function server(request)
            local code, body = replay(request)
            local instead = not code and (UNASKED[name] or {})[body]
            if instead then
                taken[body] = true
                return instead[1], instead[2]
            end
            return code, body
        end
        local run = BlindProbe.test(subject, ModelFacts.read(subject.id, kept.entry), function(request)
            asked = asked + 1
            TestRunner:assertTrue(asked < 40, "a run ends")
            local sent = json.decode(request.payload)
            local most = sent.max_tokens or sent.max_completion_tokens
            room = room + (most > 1000000 and 0 or most)  -- (the question for the longest answer is answered "ok")
            local code, body = server(request)
            TestRunner:assertTrue(code ~= nil, "nobody asked its server this, see the head of this file: " .. tostring(body))
            return { code = code, body = body }
        end)
        TestRunner:assertEqual(table.concat(BlindProbe.report(run.results), "\n"), table.concat(REPORTS[name], "\n"), "its report")

        for _i, row in ipairs(BlindProbe.compare(ours, BlindProbe.knows(subject.id, subject.model))) do
            local fine = row.verdict ~= "less" and row.verdict ~= "other" or (NO_LOSS[name] or {})[row.field]
            TestRunner:assertTrue(fine, string.format("%s: ours %s, found %s", row.label, row.ours, row.found))
        end

        local wanted = BlindProbe.proof(subject, { ProviderProbe.PING })
        TestRunner:assertTrue(#wanted > 0, "the app's next requests")
        for _i, next_request in ipairs(wanted) do
            local code, body = server(next_request)
            TestRunner:assertEqual(code, 200, "the next request, " .. next_request.name .. ": " .. tostring(body))
            local kind, fine = BlindProbe.judge(subject, next_request, body)
            TestRunner:assertTrue(fine, "the next request, " .. next_request.name .. ": " .. kind)
        end
        -- The price a run names before it starts leaves nothing out: the test's requests, then
        -- each level the menu offers and the app's own lookups
        local jobs, most = BlindProbe.jobs(model.provider, model.model, ours.by_itself), 0
        for _i, job in ipairs(jobs) do most = most + job.tout_most end
        local levels = BlindProbe.knows(subject.id, subject.model).levels or {}
        TestRunner:assertTrue(asked + #levels + 1 <= #jobs, asked + #levels + 1 .. " requests, " .. #jobs .. " in the price")
        TestRunner:assertTrue(room <= most, room .. " tokens of answer allowed, " .. most .. " in the price")

        for question in pairs(UNASKED[name] or {}) do
            TestRunner:assertTrue(taken[question], "its answer is kept by now, or nobody asks it any more: " .. question)
        end
        ModelOverrides._setDerivedForTests(false)
    end)
end

-- ── A docs-based provider and a custom server ───────────────────────────────

print("  [a docs-based provider is asked the same]")

-- A server that answers in OpenAI's format and shows whether it reasons
local function plainServer(reasons)
    return function(request)
        local body = json.decode(request.payload)
        local level = body.reasoning_effort or type(body.reasoning) == "table" and body.reasoning.effort
        if level == "no-such-level" then
            return 400, json.encode({ error = { message = "'reasoning_effort' must be one of: 'low', 'medium', 'high'" } })
        end
        local last = body.messages[#body.messages]
        local message = { role = "assistant", content = last.role == "tool" and "SOLVANE" or "145" }
        if reasons then message.reasoning_content = "40 percent of 300 is 120" end
        if body.tools and last.role ~= "tool" then
            message = { role = "assistant", tool_calls = { { id = "c", type = "function",
                ["function"] = { name = "ping", arguments = '{"ping":"page"}' } } } }
        end
        if body.stream then return 200, require("chat_stream").of(message, "stop") end
        return 200, json.encode({ choices = { { message = message, finish_reason = "stop" } }, usage = { completion_tokens = 4 } })
    end
end

-- Every question of a run, in its order
local function questions(handler, base, reasons)
    local run = ProviderProbe.start{ handler = handler, base = base }
    local server, list = plainServer(reasons), {}
    local request = run.next()
    while request do
        list[#list + 1] = BlindProbe.askedFor(request.payload)
        local code, body = server(request)
        request = run.next({ code = code, body = body })
    end
    return list
end

local function sorted(list, leave_out)
    local out = {}
    for _idx, line in ipairs(list) do
        if not leave_out or not line:find(leave_out) then out[#out + 1] = line end
    end
    table.sort(out)
    return table.concat(out, "\n")
end

TestRunner:test("every docs-based provider: the questions of a custom server, its documented way of reasoning first", function()
    local first_way = { chutes = "chat_template_kwargs", featherless = "chat_template_kwargs", novita = "enable_thinking=",
        minimax = "thinking={type", doubao = "thinking={type" }
    local count = 0
    for _idx, reasons in ipairs({ true, false }) do
        local custom = assert(BlindProbe.open("groq", "a-new-model", "a-key"))
        local asked = questions(custom.handler, custom.base, reasons)
        for provider in pairs(ModelLists._community) do
            local handler = require("koassistant.api." .. provider)
            if provider ~= "bedrock" then  -- (its own format: test_provider_probe.lua)
                local base = ConfigHelper:mergeWithDefaults({ provider = provider, model = "a-new-model", api_key = "a-key",
                    features = {}, provider_settings = {} })
                local list = questions(handler, base, reasons)
                if ModelConstraints.reasoningWays(provider) then
                    TestRunner:assertEqual(sorted(list), sorted(asked), provider)
                    count = count + 1
                    for _i, line in ipairs(list) do
                        if line:find("^the easy question · temperature · ") then
                            TestRunner:assertTrue(line:find(first_way[provider] or "reasoning_effort=", 1, true) ~= nil,
                                provider .. " is first asked as its pages say: " .. line)
                            break
                        end
                    end
                else
                    -- (Requesty: one way of its own, and else the same)
                    TestRunner:assertEqual(provider, "requesty", provider .. " has no way of its own that we know of")
                    TestRunner:assertEqual(sorted(list, "reasoning"), sorted(asked, "[rt][eh][ai][ns][ok][ni]"), provider)
                end
            end
        end
    end
    TestRunner:assertTrue(count >= 20, "providers compared, twice each: " .. count)
end)

package.loaded["datastorage"] = saved_storage
ModelOverrides._setUserForTests(saved_user)
ModelOverrides._setDerivedForTests(saved_derived)

return TestRunner:summary()
