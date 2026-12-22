-- Unit tests for Anthropic tool request construction.
-- NOTE: these go through AnthropicHandler:buildRequestBody (the real send path), NOT
-- AnthropicRequest:build directly — the handler reconstructs the build config, and an earlier
-- bug dropped config.tools there, so the request must be checked at the handler level.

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

local AnthropicHandler = require("koassistant.api.anthropic")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: Anthropic Tool Requests")
print(string.rep("=", 50))

local SPECS = {
    {
        name = "search_book",
        description = "Search book text.",
        parameters = {
            type = "object",
            properties = { query = { type = "string" } },
            required = { "query" },
        },
    },
}

TestRunner:test("handler threads config.tools into the request (input_schema) and preserves tool-turn blocks", function()
    local result = AnthropicHandler:buildRequestBody({
        { role = "assistant", content = {
            { type = "tool_use", id = "tu1", name = "search_book", input = { query = "Daisy" } },
        } },
        { role = "user", content = {
            { type = "tool_result", tool_use_id = "tu1", content = "{\"ok\":true}" },
        } },
    }, {
        api_key = "test",
        model = "claude-sonnet-4-6",
        tools = { specs = SPECS, mode = "auto" },
    })
    local body = result.body
    TestRunner:assertTrue(body.tools ~= nil, "request has tools (config.tools threaded through the handler)")
    TestRunner:assertEqual(body.tools[1].name, "search_book", "tool declaration name")
    TestRunner:assertTrue(body.tools[1].input_schema ~= nil, "input_schema present (not parameters)")
    TestRunner:assertEqual(body.tools[1].input_schema.type, "object", "input_schema type")
    -- tool-turn content blocks survive filterMessages
    TestRunner:assertEqual(body.messages[1].role, "assistant", "assistant tool_use turn")
    TestRunner:assertEqual(body.messages[1].content[1].type, "tool_use", "tool_use block preserved")
    TestRunner:assertEqual(body.messages[2].role, "user", "tool_result turn mapped to user role")
    TestRunner:assertEqual(body.messages[2].content[1].type, "tool_result", "tool_result block preserved")
end)

TestRunner:test("final pass (mode NONE) keeps declarations and sets tool_choice none", function()
    local result = AnthropicHandler:buildRequestBody({
        { role = "assistant", content = {
            { type = "tool_use", id = "tu1", name = "search_book", input = { query = "Daisy" } },
        } },
        { role = "user", content = {
            { type = "tool_result", tool_use_id = "tu1", content = "{\"ok\":true}" },
        } },
    }, {
        api_key = "test",
        model = "claude-sonnet-4-6",
        tools = { specs = SPECS, mode = "NONE" },
    })
    local body = result.body
    TestRunner:assertTrue(body.tools ~= nil, "declarations stay (tool turns are replayed)")
    TestRunner:assertTrue(body.tool_choice ~= nil and body.tool_choice.type == "none",
        "tool_choice type none forbids further calls")
end)

TestRunner:test("book tools coexist with web search in the tools array", function()
    local result = AnthropicHandler:buildRequestBody({
        { role = "user", content = "hi" },
    }, {
        api_key = "test",
        model = "claude-sonnet-4-6",
        features = { enable_web_search = true },
        tools = { specs = SPECS },
    })
    local body = result.body
    local has_web, has_book = false, false
    for _, t in ipairs(body.tools or {}) do
        if t.type == "web_search_20250305" then has_web = true end
        if t.name == "search_book" then has_book = true end
    end
    TestRunner:assertTrue(has_web, "web_search tool present")
    TestRunner:assertTrue(has_book, "book tool present alongside web search")
end)

TestRunner:test("gather pass (mode ANY) sets tool_choice any", function()
    local result = AnthropicHandler:buildRequestBody({
        { role = "user", content = "q" },
    }, {
        model = "claude-sonnet-5",
        api_key = "test",
        tools = { specs = SPECS, mode = "ANY" },
        features = {},
    })
    TestRunner:assertEqual(result.body.tool_choice and result.body.tool_choice.type, "any",
        "mode ANY renders tool_choice {type=any} (gather rounds force a tool call)")
end)

TestRunner:test("gather pass on a model that refuses a forced call sends auto", function()
    for _i, model in ipairs({ "claude-sonnet-5-5", "claude-opus-5-5", "claude-fable-5-1" }) do
        local result = AnthropicHandler:buildRequestBody({
            { role = "user", content = "q" },
        }, {
            model = model,
            api_key = "test",
            tools = { specs = SPECS, mode = "ANY" },
            features = {},
        })
        TestRunner:assertEqual(result.body.tool_choice and result.body.tool_choice.type, "auto",
            model .. ": mode ANY renders tool_choice {type=auto} (no_forced_tool_choice)")
    end
    local final = AnthropicHandler:buildRequestBody({ { role = "user", content = "q" } },
        { model = "claude-opus-5-5", api_key = "test", tools = { specs = SPECS, mode = "NONE" }, features = {} })
    TestRunner:assertEqual(final.body.tool_choice and final.body.tool_choice.type, "none",
        "the final pass keeps tool_choice none (accepted by the same models)")
    local opus5 = AnthropicHandler:buildRequestBody({ { role = "user", content = "q" } },
        { model = "claude-opus-5", api_key = "test", tools = { specs = SPECS, mode = "ANY" }, features = {} })
    TestRunner:assertEqual(opus5.body.tool_choice and opus5.body.tool_choice.type, "any",
        "claude-opus-5 keeps the forced call (the prefix must not catch it)")
end)

TestRunner:test("Sonnet 5 default (no thinking param) gets visible summarized thinking", function()
    -- send_nothing carve-out: adaptive is Sonnet 5's API default and it thinks silently;
    -- display=summarized is behaviorally identical but streams the reasoning.
    local result = AnthropicHandler:buildRequestBody({
        { role = "user", content = "q" },
    }, {
        model = "claude-sonnet-5",
        api_key = "test",
        features = {},
    })
    local thinking = result.body.thinking
    TestRunner:assertEqual(thinking and thinking.type, "adaptive", "adaptive thinking set")
    TestRunner:assertEqual(thinking and thinking.display, "summarized", "summarized display set")
end)

TestRunner:test("carve-out excludes default-OFF adaptive models (Sonnet 4.6)", function()
    -- Enabling thinking on a default-off model WOULD change behavior — must stay untouched.
    local result = AnthropicHandler:buildRequestBody({
        { role = "user", content = "q" },
    }, {
        model = "claude-sonnet-4-6",
        api_key = "test",
        features = {},
    })
    TestRunner:assertEqual(result.body.thinking, nil, "no thinking param for Sonnet 4.6 default")
end)

TestRunner:test("explicit disabled thinking survives the carve-out (Sonnet 5)", function()
    local result = AnthropicHandler:buildRequestBody({
        { role = "user", content = "q" },
    }, {
        model = "claude-sonnet-5",
        api_key = "test",
        api_params = { thinking = { type = "disabled" } },
        features = {},
    })
    TestRunner:assertEqual(result.body.thinking and result.body.thinking.type, "disabled",
        "explicit off stays off — carve-out only fires when NO thinking param exists")
end)

TestRunner:test("Sonnet 5.5 off reaches the wire as between_tools (it refuses disabled)", function()
    local ModelConstraints = require("koassistant.request.model_constraints")
    local d = ModelConstraints.resolveReasoning("anthropic", "claude-sonnet-5-5", { global_stance = "minimal" })
    local api_params = {}
    ModelConstraints.applyReasoningParams("anthropic", api_params, d)
    local result = AnthropicHandler:buildRequestBody({
        { role = "user", content = "q" },
    }, {
        model = "claude-sonnet-5-5",
        api_key = "test",
        api_params = api_params,
        features = {},
    })
    TestRunner:assertEqual(result.body.thinking and result.body.thinking.type, "between_tools",
        "the builder keeps the named lowest setting (not dropped as an unknown budget mode)")
    TestRunner:assertEqual(result.body.temperature, nil, "sampling stripped")
end)

-- What a request asks to see of the reasoning (ModelConstraints.thinkingDisplay).
-- The bake's own record goes along, as in a real request (config.api_params._reasoning).
local COUNT_BETA = "thinking-token-count-2026-05-13"
local function asked(model, layers, streamed)
    local MC = require("koassistant.request.model_constraints")
    local decision = MC.resolveReasoning("anthropic", model, layers or {})
    local api_params = { _reasoning = decision }
    MC.applyReasoningParams("anthropic", api_params, decision)
    local built = AnthropicHandler:buildRequestBody({ { role = "user", content = "q" } },
        { model = model, api_key = "test", api_params = api_params, features = {} }, streamed)
    return built.body.thinking or {}, built.headers["anthropic-beta"], built.body
end

TestRunner:test("a model whose summary comes only at the end: a running count while the answer streams", function()
    for _i, model in ipairs({ "claude-sonnet-5-6", "claude-opus-5-6" }) do
        for name, layers in pairs({
            ["nothing picked"] = {},
            ["High for this model"] = { model_pref = { state = "on", effort = "high" } },
            ["the Maximum stance"] = { global_stance = "maximum" },
            ["an action that turns it on"] = { action_override = { force = "on", effort = "medium" } },
            ["Low picked by the reader"] = { model_pref = { state = "on", effort = "low" } },
        }) do
            local label = model .. ", " .. name
            local thinking, beta, body = asked(model, layers, true)
            TestRunner:assertEqual(thinking.type, "adaptive", label .. ": it reasons")
            TestRunner:assertEqual(thinking.display, "summarized", label .. ": its summary, once it is over")
            TestRunner:assertEqual(beta, COUNT_BETA, label .. ": a count of it until then")
            TestRunner:assertEqual(body.stream, true, label .. ": streamed")
            -- not streamed: nothing shows before the answer, so nothing is counted
            thinking, beta, body = asked(model, layers, false)
            TestRunner:assertEqual(thinking.display, "summarized", label .. ", in one piece: the summary")
            TestRunner:assertEqual(beta, nil, label .. ", in one piece: no beta header")
            TestRunner:assertEqual(body.stream, nil, label .. ": not streamed")
        end
    end
end)

TestRunner:test("off asked for on such a model: its lowest level, and no summary to wait for", function()
    for _i, model in ipairs({ "claude-sonnet-5-6", "claude-opus-5-6" }) do
        for name, layers in pairs({
            ["an action's off"] = { action_override = { force = "off" } },
            ["the Minimal stance"] = { global_stance = "minimal" },
            ["Off for this model"] = { model_pref = { state = "off" } },
            ["a chat's off"] = { session_override = { force = "off" } },
        }) do
            for _j, streamed in ipairs({ true, false }) do
                local label = model .. ", " .. name .. (streamed and ", streamed" or ", in one piece")
                local thinking, beta, body = asked(model, layers, streamed)
                TestRunner:assertEqual(thinking.type, "adaptive", label .. ": it cannot be switched off")
                TestRunner:assertEqual(body.output_config and body.output_config.effort, "low", label .. ": the lowest level")
                TestRunner:assertEqual(thinking.display, "omitted", label .. ": nothing of it is asked for")
                TestRunner:assertEqual(beta, nil, label .. ": no beta header")
            end
        end
    end
end)

TestRunner:test("every other Claude model is asked for its summary as before", function()
    for _i, model in ipairs({ "claude-sonnet-5-5", "claude-opus-5-5", "claude-fable-5-2", "claude-haiku-5-5",
            "claude-opus-5", "claude-sonnet-5" }) do
        for _j, streamed in ipairs({ true, false }) do
            for name, layers in pairs({ nothing = {}, high = { model_pref = { state = "on", effort = "high" } } }) do
                local thinking, beta = asked(model, layers, streamed)
                TestRunner:assertEqual(thinking.display, "summarized", model .. ", " .. name)
                TestRunner:assertEqual(beta, nil, model .. ", " .. name .. ": no beta header")
            end
        end
    end
    -- off on a model that cannot stop, but whose summary flows in as it reasons
    TestRunner:assertEqual(asked("claude-opus-5-5", { action_override = { force = "off" } }, true).display,
        "summarized", "Opus 5.5 at its lowest level: as before")
    -- off that is off: no display goes with it (Anthropic refuses one there)
    TestRunner:assertEqual(asked("claude-sonnet-5-5", { action_override = { force = "off" } }, true).display, nil,
        "between_tools carries none")
    TestRunner:assertEqual(asked("claude-haiku-5-5", { action_override = { force = "off" } }, true).display, nil,
        "disabled carries none")
    TestRunner:assertEqual(asked("claude-sonnet-4-6", {}, true).display, nil, "a model that does not reason unasked")
end)

TestRunner:test("a reader's own file says whether a model's summary comes late", function()
    local ModelOverrides = require("koassistant.request.model_overrides")
    ModelOverrides._setUserForTests({ capabilities = { anthropic = { late_thinking_summary = {
        ["claude-sonnet-5-6"] = false, ["claude-opus-5-5"] = true } } } })
    local ok, err = pcall(function()
        local thinking, beta = asked("claude-sonnet-5-6", {}, true)
        TestRunner:assertEqual(thinking.display, "summarized", "false: the summary")
        TestRunner:assertEqual(beta, nil, "and no count")
        thinking, beta = asked("claude-opus-5-5", {}, true)
        TestRunner:assertEqual(thinking.display, "summarized", "true: the summary")
        TestRunner:assertEqual(beta, COUNT_BETA, "and a count")
    end)
    ModelOverrides._setUserForTests(false)
    if not ok then error(err, 0) end
end)

TestRunner:test("the handler sends what it built, and says so to the router", function()
    local saved = AnthropicHandler.backgroundRequest
    local out = {}
    AnthropicHandler.backgroundRequest = function(_self, url, headers, body)
        out.url, out.headers, out.body = url, headers, body
        return function() end
    end
    local ok, err = pcall(function()
        local MESSAGES = { { role = "user", content = "q" } }
        local function send(model, features)
            return AnthropicHandler:query(MESSAGES, { model = model, api_key = "test", features = features })
        end
        local result = send("claude-opus-5-6", {})
        TestRunner:assertEqual(type(result) == "table" and type(result._stream_fn), "function", "a stream, with a word about it")
        TestRunner:assertEqual(result._thinking_count, true, "its thinking is counted")
        TestRunner:assertEqual(out.headers["anthropic-beta"], COUNT_BETA, "the header goes out")
        TestRunner:assertTrue(out.body:find('"summarized"', 1, true) ~= nil and out.body:find('"stream"', 1, true) ~= nil,
            "the summary asked for in the body")
        TestRunner:assertEqual(out.headers["Content-Length"], tostring(#out.body), "the body's own length")
        TestRunner:assertEqual(out.headers["Accept"], "text/event-stream", "as a stream")
        TestRunner:assertEqual(out.headers["x-api-key"], "test", "with the key")

        result = send("claude-opus-5-5", {})
        TestRunner:assertEqual(type(result), "function", "a model whose summary flows in: the plain stream")
        TestRunner:assertEqual(out.headers["anthropic-beta"], nil, "and no beta header")

        result = send("claude-opus-5-6", { enable_streaming = false })
        TestRunner:assertEqual(type(result) == "table" and result._non_streaming, true, "streaming off: one piece")
        TestRunner:assertEqual(result._thinking_count, nil, "nothing is counted")
        TestRunner:assertEqual(out.headers["anthropic-beta"], nil, "no beta header")
        TestRunner:assertEqual(out.headers["Accept"], nil, "no stream asked for")
        TestRunner:assertTrue(out.body:find('"stream"', 1, true) == nil, "nor in the body")
    end)
    AnthropicHandler.backgroundRequest = saved
    if not ok then error(err, 0) end
end)

TestRunner:test("output_config merges field-wise; the effort clamp never mutates api_params", function()
    -- The old alias-assign (request_body.output_config = params.output_config) let the
    -- xhigh/max clamp write back into the caller's api_params table, and would clobber
    -- sibling output_config keys (structured outputs' `format` — campaign T1 §3d).
    local pinned = { effort = "xhigh", format = { type = "json_schema" } }
    local result = AnthropicHandler:buildRequestBody({
        { role = "user", content = "q" },
    }, {
        model = "claude-sonnet-4-6",  -- adaptive-capable, no xhigh in its profile
        api_key = "test",
        api_params = { thinking = { type = "adaptive" }, output_config = pinned },
        features = {},
    })
    TestRunner:assertEqual(result.body.output_config and result.body.output_config.effort, "high",
        "xhigh clamps to high on a model without it")
    TestRunner:assertEqual(pinned.effort, "xhigh", "caller's api_params table untouched by the clamp")
    TestRunner:assertEqual(result.body.output_config.format and result.body.output_config.format.type,
        "json_schema", "sibling output_config keys survive the merge")
end)

-- Audit quick win (rank 12): sampling strip + automatic cache_control

TestRunner:test("sampling strip: opus-4-8 drops pinned temperature/top_p; sonnet-4-6 keeps them", function()
    local msgs = { { role = "user", content = "hi" } }
    local r1 = AnthropicHandler:buildRequestBody(msgs, {
        model = "claude-opus-4-8", api_key = "test", features = {},
        api_params = { temperature = 0.7, top_p = 0.9 },
    })
    TestRunner:assertEqual(r1.body.temperature, nil, "opus-4-8 rejects sampling params: temperature stripped")
    TestRunner:assertEqual(r1.body.top_p, nil, "top_p stripped")
    local r2 = AnthropicHandler:buildRequestBody(msgs, {
        model = "claude-sonnet-4-6", api_key = "test", features = {},
        api_params = { temperature = 0.7, top_p = 0.9 },
    })
    TestRunner:assertEqual(r2.body.temperature, 0.7, "sonnet-4-6 keeps temperature")
    -- top_p is never FORWARDED on this wire (whitelist builder) — only
    -- defensively stripped on no-sampling models; no passthrough assert.
end)

TestRunner:test("automatic caching: top-level cache_control by default; enable_caching=false removes it", function()
    local msgs = { { role = "user", content = "hi" } }
    local r1 = AnthropicHandler:buildRequestBody(msgs, {
        model = "claude-sonnet-5", api_key = "test", features = {},
    })
    TestRunner:assertEqual(r1.body.cache_control and r1.body.cache_control.type, "ephemeral",
        "default build carries the automatic top-level breakpoint")
    local r2 = AnthropicHandler:buildRequestBody(msgs, {
        model = "claude-sonnet-5", api_key = "test", features = {},
        system = { text = "sys", enable_caching = false },
    })
    TestRunner:assertEqual(r2.body.cache_control, nil, "enable_caching=false: no top-level breakpoint")
end)

return TestRunner:summary()
