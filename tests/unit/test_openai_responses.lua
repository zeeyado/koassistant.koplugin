-- Unit tests for the OpenAI Responses API path (responses_api_plan.md R1+R2):
-- routing decision + request builder in koassistant/api/openai.lua, the
-- openai_responses transformer in response_parser.lua, and the streaming
-- helpers in koassistant/request/stream_handler.lua. No API calls — mock data only.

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

local OpenAIHandler = require("koassistant.api.openai")
local ResponseParser = require("koassistant.api.response_parser")
local StreamHandler = require("koassistant.request.stream_handler")
local DebugUtils = require("koassistant.core.debug_utils")
local ToolWire = require("koassistant.api.tool_wire")
local json = require("json")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: OpenAI Responses API")
print(string.rep("=", 50))

local HISTORY = {
    { role = "user", content = "What's new with capybaras?" },
}

local function webConfig(overrides)
    local config = {
        model = "gpt-5.5",
        api_key = "test",
        system = { text = "You are helpful." },
        features = { enable_web_search = true },
    }
    for k, v in pairs(overrides or {}) do config[k] = v end
    return config
end

--------------------------------------------------------------------------------
print("\n  [Routing: when the Responses endpoint is used]")
--------------------------------------------------------------------------------

TestRunner:test("web search on + capable model routes to /responses", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig())
    TestRunner:assertEqual(result.parser, "openai_responses", "parser key set")
    TestRunner:assertTrue(result.url:find("/responses", 1, true) ~= nil, "URL is the responses endpoint")
    TestRunner:assertTrue(result.url:find("/chat/completions", 1, true) == nil, "chat completions gone from URL")
    TestRunner:assertTrue(result.body.input ~= nil, "body uses input items")
    TestRunner:assertTrue(result.body.messages == nil, "body has no messages array")
end)

TestRunner:test("web search off stays on Chat Completions", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig({
        features = { enable_web_search = false },
    }))
    TestRunner:assertTrue(result.parser == nil, "no parser override")
    TestRunner:assertTrue(result.body.messages ~= nil, "chat body")
end)

TestRunner:test("per-action force-off beats global on (Web layering)", function()
    local config = webConfig()
    config.enable_web_search = false
    local result = OpenAIHandler:buildRequestBody(HISTORY, config)
    TestRunner:assertTrue(result.body.messages ~= nil, "chat body when action pins web off")
end)

TestRunner:test("per-action force-on works without the global", function()
    local config = webConfig({ features = {} })
    config.enable_web_search = true
    local result = OpenAIHandler:buildRequestBody(HISTORY, config)
    TestRunner:assertEqual(result.parser, "openai_responses", "routes on action override")
end)

TestRunner:test("book-tool session on capable model routes to /responses (R3)", function()
    local config = webConfig({ features = { enable_web_search = false } })
    config.enable_web_search = false
    config.tools = { specs = { { name = "search_text", description = "d", parameters = { type = "object" } } } }
    local result = OpenAIHandler:buildRequestBody(HISTORY, config)
    TestRunner:assertEqual(result.parser, "openai_responses", "tool turns ride Responses even with web off")
end)

TestRunner:test("book-tool session on non-capable model stays on Chat Completions", function()
    local config = webConfig({ model = "gpt-4o" })
    config.tools = { specs = { { name = "search_text", description = "d", parameters = { type = "object" } } } }
    local result = OpenAIHandler:buildRequestBody(HISTORY, config)
    TestRunner:assertTrue(result.parser == nil, "no parser override")
    TestRunner:assertTrue(result.body.messages ~= nil, "chat body when model can't do Responses")
    TestRunner:assertEqual(result.body.tools[1]["function"].name, "search_text", "nested chat-format tool def")
end)

TestRunner:test("non-capable model stays on Chat Completions", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig({ model = "gpt-4o" }))
    TestRunner:assertTrue(result.body.messages ~= nil, "chat body for unlisted model")
end)

TestRunner:test("prefix match covers -mini variants", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig({ model = "gpt-5.4-mini" }))
    TestRunner:assertEqual(result.parser, "openai_responses", "gpt-5.4-mini routes")
end)

--------------------------------------------------------------------------------
print("\n  [Request builder: Responses body shape]")
--------------------------------------------------------------------------------

TestRunner:test("system prompt rides as instructions, history as role items", function()
    local result = OpenAIHandler:buildRequestBody({
        { role = "system", content = "sneaky inline system" },
        { role = "user", content = "hi" },
        { role = "assistant", content = "hello" },
        { role = "user", content = "more" },
    }, webConfig())
    local body = result.body
    TestRunner:assertEqual(body.instructions, "You are helpful.", "instructions from config.system")
    TestRunner:assertEqual(#body.input, 3, "system role filtered from input")
    TestRunner:assertEqual(body.input[1].role, "user", "user role kept")
    TestRunner:assertEqual(body.input[2].role, "assistant", "assistant role kept")
end)

TestRunner:test("store=false always (stateless, no server-side retention)", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig())
    TestRunner:assertEqual(result.body.store, false, "store must be false")
end)

TestRunner:test("web_search tool declared; standard effort omits search_context_size", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig())
    TestRunner:assertEqual(result.body.tools[1].type, "web_search", "web_search tool present")
    TestRunner:assertEqual(result.body.tools[1].search_context_size, nil, "standard = API default")
end)

TestRunner:test("effort dial maps light/thorough to search_context_size", function()
    local light = OpenAIHandler:buildRequestBody(HISTORY, webConfig({
        features = { enable_web_search = true, web_search_effort = "light" },
    }))
    TestRunner:assertEqual(light.body.tools[1].search_context_size, "low", "light -> low")
    local thorough = OpenAIHandler:buildRequestBody(HISTORY, webConfig({
        features = { enable_web_search = true, web_search_effort = "thorough" },
    }))
    TestRunner:assertEqual(thorough.body.tools[1].search_context_size, "high", "thorough -> high")
end)

TestRunner:test("max_output_tokens gets the reasoning headroom bump", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig())
    TestRunner:assertEqual(result.body.max_output_tokens, 32768, "32K default for reasoning models")
    TestRunner:assertEqual(result.body.max_tokens, nil, "no chat-style max_tokens")
    TestRunner:assertEqual(result.body.max_completion_tokens, nil, "no max_completion_tokens")
end)

TestRunner:test("explicit action max_tokens wins over the bump", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig({
        api_params = { max_tokens = 4096 },
    }))
    TestRunner:assertEqual(result.body.max_output_tokens, 4096, "action cap respected")
end)

TestRunner:test("temperature omitted entirely", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig())
    TestRunner:assertEqual(result.body.temperature, nil, "no temperature on Responses path")
end)

TestRunner:test("reasoning effort rides nested, not top-level", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig({
        api_params = { reasoning = { effort = "high" } },
    }))
    TestRunner:assertEqual(result.body.reasoning.effort, "high", "nested reasoning.effort")
    TestRunner:assertEqual(result.body.reasoning_effort, nil, "no top-level reasoning_effort")
end)

TestRunner:test("adjustments are loggable (debug mode crashed on a boolean entry)", function()
    local ModelConstraints = require("koassistant.request.model_constraints")
    local tool_config = webConfig()
    tool_config.tools = { specs = { { name = "toc", description = "d",
        parameters = { type = "object" } } }, mode = "AUTO" }
    for _idx, config in ipairs({ webConfig(), tool_config }) do
        local adjustments = OpenAIHandler:buildRequestBody(HISTORY, config).adjustments
        for param, adj in pairs(adjustments) do
            TestRunner:assertEqual(type(adj), "table", "adjustment '" .. param .. "' is a table")
        end
        local ok, err = pcall(ModelConstraints.logAdjustments, "OpenAI", adjustments)
        TestRunner:assertTrue(ok, "logAdjustments must not error: " .. tostring(err))
    end
    -- Scalar entries from any future marker must degrade gracefully too
    local ok = pcall(ModelConstraints.logAdjustments, "OpenAI", { marker = true })
    TestRunner:assertTrue(ok, "scalar adjustment entries are tolerated")
end)

TestRunner:test("custom base URL keeps its host", function()
    local result = OpenAIHandler:buildRequestBody(HISTORY, webConfig({
        base_url = "https://proxy.example.com/v1/chat/completions",
    }))
    TestRunner:assertEqual(result.url, "https://proxy.example.com/v1/responses", "substitution on custom base")
end)

--------------------------------------------------------------------------------
print("\n  [Response parser: openai_responses transformer]")
--------------------------------------------------------------------------------

local function msgItem(text, annotations)
    return {
        type = "message", role = "assistant",
        content = { { type = "output_text", text = text, annotations = annotations } },
    }
end

TestRunner:test("plain answer extracts", function()
    local ok, text = ResponseParser:parseResponse({
        status = "completed",
        output = { msgItem("Hello there.") },
    }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertEqual(text, "Hello there.", "text extracted")
end)

TestRunner:test("an answer that searched nothing says nothing of a web search (B1086)", function()
    -- every text of this API carries the list of its sources, empty or not
    local ok, text, _r, web = ResponseParser:parseResponse({
        status = "completed",
        output = { msgItem("Hello there.", {}) },
    }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertEqual(text, "Hello there.", "text extracted")
    TestRunner:assertEqual(web, nil, "no web mark")
end)

TestRunner:test("search + citations produce provenance", function()
    local ok, text, _r, web = ResponseParser:parseResponse({
        status = "completed",
        output = {
            { type = "web_search_call", status = "completed", action = { query = "capybara news" } },
            msgItem("Capybaras are thriving.", {
                { type = "url_citation", url = "https://example.com/capy", title = "Capy News" },
            }),
        },
    }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertEqual(text, "Capybaras are thriving.", "answer clean (no leading marker)")
    TestRunner:assertEqual(type(web), "table", "provenance table returned")
    TestRunner:assertEqual(web.sources[1].url, "https://example.com/capy", "source url captured")
    TestRunner:assertEqual(web.queries[1], "capybara news", "query captured")
end)

TestRunner:test("substantive pre-search prose is kept behind the marker", function()
    local long_prose = string.rep("Interesting context sentence. ", 5)
    local ok, text = ResponseParser:parseResponse({
        status = "completed",
        output = {
            msgItem(long_prose),
            { type = "web_search_call", action = { query = "q" } },
            msgItem("Post-search answer."),
        },
    }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertTrue(text:find(ResponseParser.WEB_SEARCH_MARKER, 1, true) ~= nil, "marker present")
    TestRunner:assertTrue(text:find("Post-search answer.", 1, true) ~= nil, "post-search text present")
    TestRunner:assertTrue(text:find("Interesting context sentence.", 1, true) ~= nil, "pre-search prose kept")
end)

TestRunner:test("short pre-search filler is dropped without a marker", function()
    local ok, text = ResponseParser:parseResponse({
        status = "completed",
        output = {
            msgItem("Let me check."),
            { type = "web_search_call", action = { query = "q" } },
            msgItem("The answer."),
        },
    }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertEqual(text, "The answer.", "filler and marker both gone")
end)

TestRunner:test("truncation notice on incomplete/max_output_tokens", function()
    local ok, text = ResponseParser:parseResponse({
        status = "incomplete",
        incomplete_details = { reason = "max_output_tokens" },
        output = { msgItem("Partial answ") },
    }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertTrue(text:find("truncated", 1, true) ~= nil, "truncation notice appended")
end)

TestRunner:test("error object fails with its message", function()
    local ok, err = ResponseParser:parseResponse({
        error = { message = "Invalid API key" },
    }, "openai_responses")
    TestRunner:assertFalse(ok, "parse fails")
    TestRunner:assertEqual(err, "Invalid API key", "error message surfaced")
end)

TestRunner:test("luajson null sentinel in error field is tolerated", function()
    -- KOReader's json decodes JSON null to a truthy function sentinel
    local ok, text = ResponseParser:parseResponse({
        error = function() end,
        status = "completed",
        output = { msgItem("Fine.") },
    }, "openai_responses")
    TestRunner:assertTrue(ok, "sentinel error does not fail the parse")
    TestRunner:assertEqual(text, "Fine.", "text extracted")
end)

TestRunner:test("reasoning items are ignored, text still extracts", function()
    local ok, text = ResponseParser:parseResponse({
        status = "completed",
        output = {
            { type = "reasoning", summary = {} },
            msgItem("Answer."),
        },
    }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertEqual(text, "Answer.", "text extracted past reasoning item")
end)

--------------------------------------------------------------------------------
print("\n  [Streaming: extractContentFromSSE on Responses events]")
--------------------------------------------------------------------------------

TestRunner:test("output_text.delta yields content", function()
    local content, reasoning = StreamHandler:extractContentFromSSE({
        type = "response.output_text.delta", delta = "Hel",
    })
    TestRunner:assertEqual(content, "Hel", "delta text")
    TestRunner:assertEqual(reasoning, nil, "no reasoning")
end)

TestRunner:test("reasoning_summary_text.delta yields reasoning", function()
    local content, reasoning = StreamHandler:extractContentFromSSE({
        type = "response.reasoning_summary_text.delta", delta = "thinking",
    })
    TestRunner:assertEqual(content, nil, "no content")
    TestRunner:assertEqual(reasoning, "thinking", "reasoning delta")
end)

TestRunner:test("web_search_call item start signals the search phase", function()
    local content = StreamHandler:extractContentFromSSE({
        type = "response.output_item.added",
        item = { type = "web_search_call", id = "ws_1" },
    })
    TestRunner:assertEqual(content, "__WEB_SEARCH_START__", "search marker")
end)

TestRunner:test("lifecycle events yield nothing", function()
    local content, reasoning = StreamHandler:extractContentFromSSE({
        type = "response.created", response = { id = "resp_1" },
    })
    TestRunner:assertEqual(content, nil, "no content")
    TestRunner:assertEqual(reasoning, nil, "no reasoning")
end)

TestRunner:test("null-sentinel delta yields nothing", function()
    local content = StreamHandler:extractContentFromSSE({
        type = "response.output_text.delta", delta = function() end,
    })
    TestRunner:assertEqual(content, nil, "sentinel delta ignored")
end)

--------------------------------------------------------------------------------
print("\n  [Streaming: source harvest, truncation, usage]")
--------------------------------------------------------------------------------

TestRunner:test("streamed annotation events harvest sources", function()
    local prov = { sources = {}, queries = {}, seen = {} }
    StreamHandler.harvestWebSources({
        type = "response.output_text.annotation.added",
        annotation = { type = "url_citation", url = "https://a.com", title = "A" },
    }, prov)
    TestRunner:assertEqual(#prov.sources, 1, "source harvested")
    TestRunner:assertEqual(prov.sources[1].title, "A", "title kept")
end)

TestRunner:test("terminal event sweeps queries + missed annotations, deduped", function()
    local prov = { sources = {}, queries = {}, seen = {} }
    local terminal = {
        type = "response.completed",
        response = {
            status = "completed",
            output = {
                { type = "web_search_call", action = { query = "capybara news" } },
                {
                    type = "message",
                    content = { {
                        type = "output_text", text = "t",
                        annotations = { { type = "url_citation", url = "https://a.com", title = "A" } },
                    } },
                },
            },
        },
    }
    StreamHandler.harvestWebSources(terminal, prov)
    StreamHandler.harvestWebSources(terminal, prov)  -- second pass must not duplicate
    TestRunner:assertEqual(#prov.queries, 1, "query harvested once")
    TestRunner:assertEqual(#prov.sources, 1, "source deduped")
end)

TestRunner:test("checkIfTruncated detects max_output_tokens", function()
    TestRunner:assertTrue(StreamHandler:checkIfTruncated({
        type = "response.incomplete",
        response = { status = "incomplete", incomplete_details = { reason = "max_output_tokens" } },
    }), "truncated")
    TestRunner:assertFalse(StreamHandler:checkIfTruncated({
        type = "response.completed",
        response = { status = "completed" },
    }), "completed is not truncated")
end)

TestRunner:test("lifecycle events with usage:null don't crash (on-device crash)", function()
    -- luajson decodes JSON null to a truthy FUNCTION sentinel; every Responses
    -- lifecycle event carries usage:null until the terminal event, and
    -- extractUsage runs on EVERY streamed event.
    local sentinel = function() end
    TestRunner:assertEqual(DebugUtils.extractUsage({
        type = "response.created",
        response = { status = "in_progress", usage = sentinel },
    }), nil, "null usage inside the response object -> nil")
    TestRunner:assertEqual(DebugUtils.extractUsage({ usage = sentinel }), nil,
        "top-level null usage -> nil")
    local usage = DebugUtils.extractUsage({
        response = { usage = {
            input_tokens = 5, output_tokens = 2, total_tokens = sentinel,
            input_tokens_details = sentinel, output_tokens_details = sentinel,
        } },
    })
    TestRunner:assertEqual(usage.total_tokens, 7, "null total recomputed from parts")
    TestRunner:assertEqual(usage.cache_read, nil, "null details fields tolerated")
    TestRunner:assertEqual(usage.reasoning_tokens, nil, "null output details tolerated")
end)

TestRunner:test("usage extracted from the terminal event", function()
    local usage = DebugUtils.extractUsage({
        type = "response.completed",
        response = { usage = { input_tokens = 100, output_tokens = 40, total_tokens = 140 } },
    })
    TestRunner:assertEqual(usage.input_tokens, 100, "input tokens")
    TestRunner:assertEqual(usage.output_tokens, 40, "output tokens")
    TestRunner:assertEqual(usage.total_tokens, 140, "total tokens")
end)

--------------------------------------------------------------------------------
print("\n  [R3: book tools on the Responses wire]")
--------------------------------------------------------------------------------

local function toolConfig(mode, web_on)
    local config = webConfig({ features = { enable_web_search = web_on == true } })
    config.enable_web_search = web_on == true
    config.tools = {
        specs = { { name = "search_text", description = "Search the book",
                    parameters = { type = "object" } } },
        mode = mode or "AUTO",
    }
    return config
end

TestRunner:test("tool session body: flat function defs, tool_choice, encrypted-reasoning include", function()
    local body = OpenAIHandler:buildRequestBody(HISTORY, toolConfig("AUTO")).body
    TestRunner:assertEqual(body.tools[1].type, "function", "flat function tool")
    TestRunner:assertEqual(body.tools[1].name, "search_text", "name at top level")
    TestRunner:assertEqual(body.tools[1]["function"], nil, "no nested function wrapper")
    TestRunner:assertEqual(body.tools[1].strict, false, "a call may leave fields out (strict unless told otherwise)")
    TestRunner:assertEqual(body.tool_choice, "auto", "AUTO -> auto")
    TestRunner:assertEqual(body.include[1], "reasoning.encrypted_content", "encrypted reasoning requested")
    TestRunner:assertEqual(#body.tools, 1, "no web_search tool when web off")
end)

TestRunner:test("tool_choice mapping: ANY -> required, NONE -> none", function()
    TestRunner:assertEqual(OpenAIHandler:buildRequestBody(HISTORY, toolConfig("ANY")).body.tool_choice,
        "required", "gather rounds force a call")
    TestRunner:assertEqual(OpenAIHandler:buildRequestBody(HISTORY, toolConfig("NONE")).body.tool_choice,
        "none", "final pass forbids calls")
end)

TestRunner:test("web + tools coexist in one request", function()
    local body = OpenAIHandler:buildRequestBody(HISTORY, toolConfig("AUTO", true)).body
    TestRunner:assertEqual(body.tools[1].type, "web_search", "web_search tool present")
    TestRunner:assertEqual(body.tools[2].name, "search_text", "function tool alongside")
end)

TestRunner:test("web-only request has no tool_choice/include", function()
    local body = OpenAIHandler:buildRequestBody(HISTORY, webConfig()).body
    TestRunner:assertEqual(body.tool_choice, nil, "no tool_choice without function tools")
    TestRunner:assertEqual(body.include, nil, "no include without function tools")
end)

TestRunner:test("_responses_items history entries splice verbatim into input", function()
    local echoed = { type = "function_call", call_id = "call_1", name = "search_text", arguments = "{}" }
    local result_item = { type = "function_call_output", call_id = "call_1", output = "{\"ok\":true}" }
    local history = {
        { role = "user", content = "Q" },
        { _responses_items = { echoed, result_item } },
    }
    local body = OpenAIHandler:buildRequestBody(history, toolConfig("AUTO")).body
    TestRunner:assertEqual(#body.input, 3, "user turn + two spliced items")
    TestRunner:assertTrue(body.input[2] == echoed, "echoed item verbatim")
    TestRunner:assertTrue(body.input[3] == result_item, "result item verbatim")
end)

TestRunner:test("parser: function_call items -> neutral tool-call shape", function()
    local output = {
        { type = "reasoning", id = "rs_1", encrypted_content = "abc" },
        { type = "function_call", id = "fc_1", call_id = "call_1",
          name = "search_text", arguments = "{\"query\":\"whales\"}" },
    }
    local ok, result = ResponseParser:parseResponse({ output = output }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertTrue(result._tool_calls == true, "neutral tool-call shape")
    TestRunner:assertEqual(result.calls[1].id, "call_1", "call_id is the matching key (not item id)")
    TestRunner:assertEqual(result.calls[1].name, "search_text", "tool name")
    TestRunner:assertEqual(result.calls[1].args.query, "whales", "arguments JSON decoded")
    TestRunner:assertTrue(result.raw_assistant_turn._responses_output == output, "raw output for replay")
end)

TestRunner:test("parser: tool calls win over prose in a mixed turn", function()
    local ok, result = ResponseParser:parseResponse({ output = {
        { type = "message", content = { { type = "output_text", text = "Let me check the book." } } },
        { type = "function_call", call_id = "call_1", name = "toc", arguments = "{}" },
    } }, "openai_responses")
    TestRunner:assertTrue(ok and result._tool_calls == true, "tool-call shape, prose not returned as answer")
end)

TestRunner:test("parser: malformed/sentinel arguments degrade to empty args", function()
    local ok, result = ResponseParser:parseResponse({ output = {
        { type = "function_call", call_id = "c1", name = "toc", arguments = "{broken" },
        { type = "function_call", call_id = "c2", name = "toc", arguments = function() end },
    } }, "openai_responses")
    TestRunner:assertTrue(ok, "parse succeeds")
    TestRunner:assertEqual(next(result.calls[1].args), nil, "malformed JSON -> {}")
    TestRunner:assertEqual(next(result.calls[2].args), nil, "luajson sentinel -> {}")
end)

TestRunner:test("tool_wire: Responses turn echoes items + appends outputs", function()
    local output = {
        { type = "reasoning", id = "rs_1", encrypted_content = "abc" },
        { type = "web_search_call", id = "ws_1" },  -- (what the reasoning led to: it goes back with it)
        { type = "function_call", call_id = "call_1", name = "search_text", arguments = "{}" },
        { type = "something_new", id = "x_1" },     -- nothing we know how to send back
    }
    local messages = {}
    ToolWire.appendToolTurn("openai", messages, { _responses_output = output },
        { { call = { id = "call_1", name = "search_text" }, result = { ok = true } } })
    TestRunner:assertEqual(#messages, 1, "one history entry per tool turn")
    local items = messages[1]._responses_items
    TestRunner:assertEqual(#items, 4, "reasoning + web search + function_call + output")
    TestRunner:assertEqual(items[1].type, "reasoning", "reasoning echoed first")
    TestRunner:assertEqual(items[2].type, "web_search_call", "its search of the web after it")
    TestRunner:assertEqual(items[3].type, "function_call", "call echoed")
    TestRunner:assertEqual(items[4].type, "function_call_output", "result appended")
    TestRunner:assertEqual(items[4].call_id, "call_1", "keyed by call_id")
    TestRunner:assertTrue(items[4].output:find("true", 1, true) ~= nil, "result stringified")
end)

TestRunner:test("tool_wire: unanswered Responses calls get a stub output", function()
    local output = {
        { type = "function_call", call_id = "call_1", name = "search_text", arguments = "{}" },
        { type = "function_call", call_id = "call_2", name = "toc", arguments = "{}" },
    }
    local messages = {}
    ToolWire.appendToolTurn("openai", messages, { _responses_output = output },
        { { call = { id = "call_1", name = "search_text" }, result = { ok = true } } })
    local items = messages[1]._responses_items
    TestRunner:assertEqual(#items, 4, "two calls + real output + stub")
    TestRunner:assertEqual(items[4].call_id, "call_2", "stub for the unanswered call")
    TestRunner:assertTrue(items[4].output:find("not handled", 1, true) ~= nil, "stub says not handled")
end)

TestRunner:test("tool_wire: chat shape untouched by the Responses branch", function()
    local messages = {}
    ToolWire.appendToolTurn("openai", messages, {
        role = "assistant",
        tool_calls = { { id = "call_9", type = "function", ["function"] = { name = "toc", arguments = "{}" } } },
    }, { { call = { id = "call_9", name = "toc" }, result = { ok = true } } })
    TestRunner:assertEqual(#messages, 2, "assistant echo + tool result")
    TestRunner:assertEqual(messages[1].role, "assistant", "chat echo shape")
    TestRunner:assertEqual(messages[2].tool_call_id, "call_9", "chat result shape")
end)

--------------------------------------------------------------------------------
print("\n  [Responses SSE collection]")
--------------------------------------------------------------------------------

TestRunner:test("SSE collector rebuilds output items from output_item.done events", function()
    local body = table.concat({
        'event: response.output_item.done',
        'data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"call_1","name":"search_text","arguments":"{\\"query\\":\\"whale\\"}"}}',
        '',
        'event: response.completed',
        'data: {"type":"response.completed","response":{"status":"completed","output":[],"usage":{"total_tokens":12}}}',
        '',
    }, "\n")
    local decoded = json.decode(ResponseParser.collectResponsesSSE(body))
    TestRunner:assertEqual(decoded.status, "completed", "terminal status")
    TestRunner:assertEqual(decoded.output[1].type, "function_call", "output item recovered")
    TestRunner:assertEqual(decoded.output[1].call_id, "call_1", "call id recovered")
    TestRunner:assertEqual(decoded.usage.total_tokens, 12, "terminal metadata preserved")
end)

TestRunner:test("SSE collector preserves incomplete terminal responses", function()
    local body = table.concat({
        'data: {"type":"response.output_item.done","output_index":0,"item":{"id":"msg_partial","type":"message","content":[{"type":"output_text","text":"partial"}]}}',
        '',
        'data: {"type":"response.incomplete","response":{"status":"incomplete","output":[],"incomplete_details":{"reason":"max_output_tokens"}}}',
        '',
    }, "\n")
    local decoded = json.decode(ResponseParser.collectResponsesSSE(body))
    TestRunner:assertEqual(decoded.status, "incomplete", "terminal status")
    TestRunner:assertEqual(decoded.output[1].content[1].text, "partial", "partial output recovered")
    TestRunner:assertEqual(decoded.incomplete_details.reason, "max_output_tokens", "truncation reason preserved")
end)

TestRunner:test("SSE collector merges terminal-only items and dedupes completed items", function()
    local body = table.concat({
        'data: {"type":"response.output_item.done","output_index":0,"item":{"id":"fc_1","type":"function_call","call_id":"call_1","name":"search_text","arguments":"{}"}}',
        '',
        'data: {"type":"response.output_item.done","output_index":1,"item":{"id":"msg_1","type":"message","content":[{"type":"output_text","text":"final answer"}]}}',
        '',
        'data: {"type":"response.completed","response":{"status":"completed","output":[{"id":"msg_1","type":"message","content":[{"type":"output_text","text":"final answer"}]},{"id":"msg_terminal_only","type":"message","content":[{"type":"output_text","text":"terminal only"}]}]}}',
        '',
        'data: [DONE]',
        '',
    }, "\r\n")
    local decoded = json.decode(ResponseParser.collectResponsesSSE(body))
    TestRunner:assertEqual(#decoded.output, 3, "done and terminal items merged without duplicates")
    TestRunner:assertEqual(decoded.output[1].id, "fc_1", "done-event order preserved")
    TestRunner:assertEqual(decoded.output[2].id, "msg_1", "duplicate terminal item omitted")
    TestRunner:assertEqual(decoded.output[3].id, "msg_terminal_only", "terminal-only item preserved")
end)

TestRunner:test("SSE collector inserts done items by output index around terminal reasoning", function()
    local body = table.concat({
        'data: {"type":"response.output_item.done","output_index":1,"item":{"id":"fc_1","type":"function_call","call_id":"call_1","name":"search_text","arguments":"{}"}}',
        '',
        'data: {"type":"response.output_item.done","output_index":2,"item":{"id":"msg_1","type":"message","content":[{"type":"output_text","text":"final answer"}]}}',
        '',
        'data: {"type":"response.completed","response":{"status":"completed","output":[{"id":"rs_1","type":"reasoning","encrypted_content":"opaque"},{"id":"msg_1","type":"message","content":[{"type":"output_text","text":"final answer"}]}]}}',
        '',
    }, "\n")
    local decoded = json.decode(ResponseParser.collectResponsesSSE(body))
    TestRunner:assertEqual(#decoded.output, 3, "reasoning, function call, and message retained")
    TestRunner:assertEqual(decoded.output[1].type, "reasoning", "terminal reasoning remains before call")
    TestRunner:assertEqual(decoded.output[2].type, "function_call", "done call inserted at output index")
    TestRunner:assertEqual(decoded.output[3].type, "message", "terminal message remains after call")
end)

TestRunner:test("SSE collector preserves provider error without a terminal response", function()
    local body = table.concat({
        'data: {"type":"error","error":{"type":"server_error","message":"boom"}}',
        '',
    }, "\n")
    local decoded = json.decode(ResponseParser.collectResponsesSSE(body))
    TestRunner:assertEqual(decoded.status, "failed", "synthetic failed response")
    TestRunner:assertEqual(decoded.error.message, "boom", "provider error preserved")
    TestRunner:assertEqual(#decoded.output, 0, "failed response has empty output")
end)

TestRunner:test("SSE collector preserves response.failed error without response object", function()
    local body = table.concat({
        'data: {"type":"response.failed","error":{"code":"rate_limit_exceeded","message":"slow down"}}',
        '',
    }, "\n")
    local decoded = json.decode(ResponseParser.collectResponsesSSE(body))
    TestRunner:assertEqual(decoded.status, "failed", "synthetic failed response")
    TestRunner:assertEqual(decoded.error.code, "rate_limit_exceeded", "failure code preserved")
end)

return TestRunner:summary()
