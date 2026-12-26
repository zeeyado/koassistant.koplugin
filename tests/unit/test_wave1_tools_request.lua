-- Unit tests for tools wave 1 request construction (DeepSeek / Mistral / Groq / xAI).
-- HANDLER-level through each provider's buildRequestBody (the real send path) so both
-- the tools declaration block AND the message-copy loop are exercised — the W4 lesson:
-- copy loops silently dropping tool_calls/tool_call_id break tool replay invisibly.
-- xAI additionally guards the routing invariant: tool sessions NEVER ride Responses.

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

local DeepSeekHandler = require("koassistant.api.deepseek")
local MistralHandler = require("koassistant.api.mistral")
local GroqHandler = require("koassistant.api.groq")
local XAIHandler = require("koassistant.api.xai")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: Tools Wave 1 Requests")
print(string.rep("=", 50))

local SPECS = {
    {
        name = "search_text",
        description = "Search book text.",
        parameters = {
            type = "object",
            properties = { query = { type = "string" } },
            required = { "query" },
        },
    },
}

local TOOL_HISTORY = {
    { role = "user", content = "Where is Daisy first mentioned?" },
    { role = "assistant", content = nil, reasoning_content = "I should search.", tool_calls = {
        { id = "c1", type = "function", ["function"] = { name = "search_text", arguments = "{\"query\":\"Daisy\"}" } },
    } },
    { role = "tool", tool_call_id = "c1", content = "{\"ok\":true,\"total_hits\":2}" },
}

TestRunner:test("deepseek: config.tools becomes type=function tools + tool_choice modes", function()
    local result = DeepSeekHandler:buildRequestBody({
        { role = "user", content = "hi" },
    }, {
        api_key = "test",
        model = "deepseek-v4-pro",
        tools = { specs = SPECS, mode = "AUTO" },
    })
    local body = result.body
    TestRunner:assertTrue(body.tools ~= nil, "request has tools")
    TestRunner:assertEqual(body.tools[1].type, "function", "tool type")
    TestRunner:assertEqual(body.tools[1]["function"].name, "search_text", "function name")
    TestRunner:assertEqual(body.tool_choice, "auto", "AUTO renders auto")

    local none = DeepSeekHandler:buildRequestBody({ { role = "user", content = "hi" } },
        { api_key = "test", tools = { specs = SPECS, mode = "NONE" } })
    TestRunner:assertEqual(none.body.tool_choice, "none", "NONE renders none")
    local any = DeepSeekHandler:buildRequestBody({ { role = "user", content = "hi" } },
        { api_key = "test", tools = { specs = SPECS, mode = "ANY" } })
    TestRunner:assertEqual(any.body.tool_choice, "required", "ANY renders required")
end)

TestRunner:test("deepseek: no tools in config -> no tools/tool_choice in request", function()
    local result = DeepSeekHandler:buildRequestBody({
        { role = "user", content = "hi" },
    }, { api_key = "test", model = "deepseek-v4-pro" })
    TestRunner:assertTrue(result.body.tools == nil, "no tools array")
    TestRunner:assertTrue(result.body.tool_choice == nil, "no tool_choice")
end)

TestRunner:test("deepseek: message loop preserves tool turns AND reasoning_content", function()
    local result = DeepSeekHandler:buildRequestBody(TOOL_HISTORY, {
        api_key = "test",
        model = "deepseek-v4-pro",
        tools = { specs = SPECS, mode = "AUTO" },
    })
    local msgs = result.body.messages
    TestRunner:assertEqual(#msgs, 3, "user + assistant tool-call turn + tool result")
    TestRunner:assertEqual(msgs[2].role, "assistant", "assistant echo kept")
    TestRunner:assertTrue(msgs[2].tool_calls ~= nil, "tool_calls kept on assistant turn")
    TestRunner:assertEqual(msgs[2].reasoning_content, "I should search.",
        "reasoning_content forwarded (DeepSeek 400s without it on tool-call replay)")
    TestRunner:assertEqual(msgs[3].role, "tool", "tool result keeps role=tool")
    TestRunner:assertEqual(msgs[3].tool_call_id, "c1", "tool result keeps tool_call_id")
end)

TestRunner:test("deepseek: plain turns do NOT leak reasoning_content", function()
    local result = DeepSeekHandler:buildRequestBody({
        { role = "user", content = "hi" },
        { role = "assistant", content = "hello", reasoning_content = "thought" },
    }, { api_key = "test", model = "deepseek-v4-pro" })
    local msgs = result.body.messages
    TestRunner:assertEqual(msgs[2].content, "hello", "assistant content kept")
    TestRunner:assertTrue(msgs[2].reasoning_content == nil,
        "no reasoning_content on non-tool assistant turns")
end)

TestRunner:test("deepseek: a forced lookup turns thinking OFF (thinking mode 400s on tool_choice required), a free one leaves it", function()
    -- Even when the resolver asks for thinking ON, a forced round must override it to
    -- disabled: DeepSeek V4 thinks by default and rejects tool_choice "required" (our
    -- gather rounds) in thinking mode ("Thinking mode does not support this tool_choice").
    local any = DeepSeekHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test", model = "deepseek-v4-pro",
        api_params = { deepseek_thinking = { type = "enabled" } },
        tools = { specs = SPECS, mode = "ANY" },
    })
    TestRunner:assertTrue(type(any.body.thinking) == "table" and any.body.thinking.type == "disabled",
        "tools override thinking to disabled even when the resolver asked for enabled")
    TestRunner:assertEqual(any.body.tool_choice, "required", "gather round still forces the tool call")

    -- One conversation (mode AUTO): the request that looks things up is the one that
    -- answers, so its thinking is the reader's.
    for _idx, asked in ipairs({ { type = "enabled" }, { type = "disabled" }, false }) do
        local auto = DeepSeekHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
            api_key = "test", model = "deepseek-v4-pro",
            api_params = { deepseek_thinking = asked or nil },
            tools = { specs = SPECS, mode = "AUTO" },
        })
        TestRunner:assertEqual(auto.body.thinking and auto.body.thinking.type, asked and asked.type or nil, "free to call one: as resolved")
        TestRunner:assertEqual(auto.body.tool_choice, "auto", "free to call one")
    end

    -- No tools: the resolver's thinking decision is honored untouched. Explicit enabled
    -- is kept; a nil decision (default-on path) omits `thinking` so V4's default applies.
    local plain = DeepSeekHandler:buildRequestBody({ { role = "user", content = "hi" } }, {
        api_key = "test", model = "deepseek-v4-pro",
        api_params = { deepseek_thinking = { type = "enabled" } },
    })
    TestRunner:assertTrue(type(plain.body.thinking) == "table" and plain.body.thinking.type == "enabled",
        "non-tool request keeps the resolver's thinking decision")
    local omitted = DeepSeekHandler:buildRequestBody({ { role = "user", content = "hi" } },
        { api_key = "test", model = "deepseek-v4-pro" })
    TestRunner:assertTrue(omitted.body.thinking == nil,
        "non-tool request with no decision omits thinking (V4 default-on applies)")
end)

TestRunner:test("mistral: declaration + tool-turn preservation via the shared base", function()
    local result = MistralHandler:buildRequestBody(TOOL_HISTORY, {
        api_key = "test",
        model = "mistral-large-latest",
        tools = { specs = SPECS, mode = "AUTO" },
    })
    local body = result.body
    TestRunner:assertEqual(body.tools[1]["function"].name, "search_text", "tools declared")
    TestRunner:assertEqual(body.tool_choice, "auto", "tool_choice auto")
    TestRunner:assertEqual(body.messages[2].tool_calls[1].id, "c1", "tool_calls preserved")
    TestRunner:assertEqual(body.messages[3].tool_call_id, "c1", "tool result preserved")
end)

TestRunner:test("groq: declaration coexists with reasoning customization", function()
    local result = GroqHandler:buildRequestBody({
        { role = "user", content = "hi" },
    }, {
        api_key = "test",
        model = "openai/gpt-oss-120b",
        api_params = { groq_reasoning = { effort = "low" } },
        tools = { specs = SPECS, mode = "AUTO" },
    })
    local body = result.body
    TestRunner:assertEqual(body.tools[1]["function"].name, "search_text", "tools declared")
    TestRunner:assertEqual(body.reasoning_effort, "low", "reasoning_effort still applied")
end)

TestRunner:test("xai: tool session routes to Responses on capable models (2026-08-14, T3 P9)", function()
    -- The old stays-on-chat-wire contract is retired: tools + native web
    -- search now COEXIST on /v1/responses (flat function defs beside the
    -- web_search tool). Non-capable xai models still keep the chat wire —
    -- covered in test_xai_responses.lua.
    local result = XAIHandler:buildRequestBody(TOOL_HISTORY, {
        api_key = "test",
        model = "grok-4.5",
        enable_web_search = true,
        tools = { specs = SPECS, mode = "AUTO" },
    })
    TestRunner:assertEqual(result.parser, "openai_responses", "Responses parser")
    TestRunner:assertTrue(result.body.input ~= nil, "Responses shape (input items)")
    TestRunner:assertEqual(result.body.tools[1].type, "web_search", "native web search kept")
    TestRunner:assertEqual(result.body.tools[2].type, "function", "flat book-tool def beside it")
    TestRunner:assertEqual(result.body.tools[2].name, "search_text", "function name at top level")
    TestRunner:assertEqual(result.body.include[1], "reasoning.encrypted_content", "stateless reasoning replay")
end)

TestRunner:test("xai: web-on WITHOUT tools still routes to Responses (guard the guard)", function()
    local result = XAIHandler:buildRequestBody({
        { role = "user", content = "hi" },
    }, {
        api_key = "test",
        model = "grok-4.5",
        enable_web_search = true,
    })
    TestRunner:assertEqual(result.parser, "openai_responses", "Responses parser override")
    TestRunner:assertTrue(result.body.input ~= nil, "Responses shape")
end)

return TestRunner:summary()
