-- Unit tests for koassistant/api/stream_turn.lua (B1073): a lookup that comes in pieces of a
-- stream is put together as the provider would have sent it whole. Each wire is fed the lines it
-- really sends, decoded as the stream handler decodes them, and what comes out is held against
-- what the parser makes of the same turn as one answer.

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")

local json = require("json")
local ResponseParser = require("koassistant.api.response_parser")
local StreamTurn = require("koassistant.api.stream_turn")
local ToolWire = require("koassistant.api.tool_wire")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: a streamed turn put together (B1073)")
print(string.rep("=", 50))

local function assertNone(value, msg)
    TestRunner:assertEqual(value, nil, msg)
end

local function turnOf(lines)
    local turn = StreamTurn.new()
    for _idx, line in ipairs(lines) do turn:take(json.decode(line)) end
    return turn:asks()
end

-- Two values with the same content (the order of an object's keys aside)
local function same(a, b, at)
    at = at or "turn"
    if type(a) ~= type(b) then return false, at .. ": " .. type(a) .. " / " .. type(b) end
    if type(a) ~= "table" then return a == b, at .. ": " .. tostring(a) .. " / " .. tostring(b) end
    for key, value in pairs(a) do
        local ok, where = same(value, b[key], at .. "." .. tostring(key))
        if not ok then return false, where end
    end
    for key in pairs(b) do
        if a[key] == nil then return false, at .. "." .. tostring(key) .. ": missing" end
    end
    return true
end

local function assertSame(a, b)
    local ok, where = same(a, b)
    TestRunner:assertTrue(ok, where)
end

TestRunner:test("chat: a call in pieces, by its index, with the words and the thinking before it", function()
    local turn = turnOf({
        '{"choices":[{"index":0,"delta":{"role":"assistant","content":"","reasoning_content":"Who is "},"finish_reason":null}]}',
        '{"choices":[{"index":0,"delta":{"reasoning_content":"she?"}}]}',
        '{"choices":[{"index":0,"delta":{"content":"I look "}}]}',
        '{"choices":[{"index":0,"delta":{"content":"it up."}}]}',
        '{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"search_text","arguments":""}}]}}]}',
        '{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\\"queries\\":[\\"the "}}]}}]}',
        '{"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"letter\\"]}"}}]}}]}',
        '{"choices":[{"index":0,"delta":{"tool_calls":[{"index":1,"id":"call_2","type":"function","function":{"name":"toc","arguments":"{}"}}]}}]}',
        '{"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}',
        '{"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":5}}',
    })
    TestRunner:assertEqual(#turn.calls, 2)
    TestRunner:assertEqual(turn.calls[1].id, "call_1")
    TestRunner:assertEqual(turn.calls[1].name, "search_text")
    TestRunner:assertEqual(turn.calls[1].args.queries[1], "the letter")
    TestRunner:assertEqual(turn.calls[2].name, "toc")
    local raw = turn.raw_assistant_turn
    TestRunner:assertEqual(raw.content, "I look it up.")
    TestRunner:assertEqual(raw.reasoning_content, "Who is she?", "DeepSeek wants its thinking back")
    TestRunner:assertEqual(raw.tool_calls[1]["function"].arguments, '{"queries":["the letter"]}')
    -- the same turn as a whole answer
    local _ok, whole = ResponseParser:parseResponse(json.decode('{"choices":[{"finish_reason":"tool_calls","message":{"role":"assistant",'
        .. '"content":"I look it up.","reasoning_content":"Who is she?","tool_calls":['
        .. '{"id":"call_1","type":"function","function":{"name":"search_text","arguments":"{\\"queries\\":[\\"the letter\\"]}"}},'
        .. '{"id":"call_2","type":"function","function":{"name":"toc","arguments":"{}"}}]}}]}'), "openai")
    assertSame(turn, whole)
end)

TestRunner:test("chat: words alone ask for nothing, and neither does a chunk without a delta", function()
    assertNone(turnOf({
        '{"choices":[{"index":0,"delta":{"role":"assistant","content":"She "}}]}',
        '{"choices":[{"index":0,"delta":{"content":"is his aunt.","tool_calls":null}}]}',
        '{"choices":[{"index":0,"finish_reason":"stop"}]}',
    }))
end)

TestRunner:test("chat: hosts that number every call 0, or none at all", function()
    local turn = turnOf({
        '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"search_text","arguments":"{\\"query\\":\\"one\\"}"}}]}}]}',
        '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"b","function":{"name":"search_text","arguments":"{\\"query\\":\\"two\\"}"}}]}}]}',
    })
    TestRunner:assertEqual(#turn.calls, 2, "two ids, two calls")
    TestRunner:assertEqual(turn.calls[1].args.query .. turn.calls[2].args.query, "onetwo")
    turn = turnOf({
        '{"choices":[{"delta":{"tool_calls":[{"function":{"name":"search_text","arguments":"{\\"query\\":"}}]}}]}',
        '{"choices":[{"delta":{"tool_calls":[{"function":{"arguments":"\\"one\\"}"}}]}}]}',
        '{"choices":[{"delta":{"tool_calls":[{"function":{"name":"toc","arguments":"{}"}}]}}]}',
    })
    TestRunner:assertEqual(#turn.calls, 2, "a new name, a new call")
    TestRunner:assertEqual(turn.calls[1].args.query, "one")
    -- one that repeats the id with every piece
    turn = turnOf({
        '{"choices":[{"delta":{"tool_calls":[{"id":"a","function":{"name":"search_text","arguments":"{\\"query\\":"}}]}}]}',
        '{"choices":[{"delta":{"tool_calls":[{"id":"a","function":{"name":"search_text","arguments":"\\"one\\"}"}}]}}]}',
    })
    TestRunner:assertEqual(#turn.calls, 1)
    TestRunner:assertEqual(turn.calls[1].args.query, "one")
end)

TestRunner:test("chat: arguments as an object, and what a host puts beside a call", function()
    local turn = turnOf({
        '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","type":"function","function":{"name":"toc","arguments":{"title_contains":"war"}},'
            .. '"extra_content":{"google":{"thought_signature":"sig"}}}]}}]}',
    })
    TestRunner:assertEqual(turn.calls[1].args.title_contains, "war")
    TestRunner:assertEqual(type(turn.raw_assistant_turn.tool_calls[1]["function"].arguments), "string")
    TestRunner:assertEqual(turn.raw_assistant_turn.tool_calls[1].extra_content.google.thought_signature, "sig")
    assertNone(turn.raw_assistant_turn.tool_calls[1].pieces, "nothing of ours goes back")
    assertNone(turn.raw_assistant_turn.tool_calls[1].index)
end)

TestRunner:test("chat: a call cut off in the middle goes back as one that can be read", function()
    local turn = turnOf({
        '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"search_text","arguments":"{\\"query\\":\\"the le"}}]}}]}',
        '{"choices":[{"delta":{},"finish_reason":"length"}]}',
    })
    TestRunner:assertEqual(turn.raw_assistant_turn.tool_calls[1]["function"].arguments, "{}")
    assertNone(next(turn.calls[1].args))
end)

TestRunner:test("chat: a gateway's reasoning details, one text again, its signature with it", function()
    local turn = turnOf({
        '{"choices":[{"delta":{"reasoning":"Who ","reasoning_details":[{"type":"reasoning.text","text":"Who ","signature":null,"index":0,"format":"anthropic-claude-v1"}]}}]}',
        '{"choices":[{"delta":{"reasoning":"is she?","reasoning_details":[{"type":"reasoning.text","text":"is she?","index":0}]}}]}',
        '{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","signature":"sig","index":0}]}}]}',
        '{"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.encrypted","data":"xyz","id":"rs_1","index":1}]}}]}',
        '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","type":"function","function":{"name":"toc","arguments":"{}"}}]}}]}',
    })
    local details = turn.raw_assistant_turn.reasoning_details
    TestRunner:assertEqual(#details, 2)
    TestRunner:assertEqual(details[1].text, "Who is she?")
    TestRunner:assertEqual(details[1].signature, "sig")
    TestRunner:assertEqual(details[1].format, "anthropic-claude-v1")
    TestRunner:assertEqual(details[2].data, "xyz", "what cannot be read stays as it came")
end)

local CLAUDE = {
    '{"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[],"stop_reason":null}}',
    '{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}',
    '{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Who is ","estimated_tokens":4}}',
    '{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"she?"}}',
    '{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"EqQB=="}}',
    '{"type":"content_block_stop","index":0}',
    '{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}',
    '{"type":"ping"}',
    '{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"I look "}}',
    '{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"it up."}}',
    '{"type":"content_block_stop","index":1}',
    '{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_1","name":"search_text","input":{}}}',
    '{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":""}}',
    '{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\\"queries\\": [\\"the "}}',
    '{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"letter\\"]}"}}',
    '{"type":"content_block_stop","index":2}',
    '{"type":"content_block_start","index":3,"content_block":{"type":"tool_use","id":"toolu_2","name":"toc","input":{}}}',
    '{"type":"content_block_stop","index":3}',
    '{"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":89}}',
    '{"type":"message_stop"}',
}

TestRunner:test("Claude: the blocks as a whole answer has them, the thinking's signature with them", function()
    local turn = turnOf(CLAUDE)
    TestRunner:assertEqual(#turn.calls, 2)
    TestRunner:assertEqual(turn.calls[1].id, "toolu_1")
    TestRunner:assertEqual(turn.calls[1].args.queries[1], "the letter")
    local _ok, whole = ResponseParser:parseResponse(json.decode('{"type":"message","role":"assistant","stop_reason":"tool_use","content":['
        .. '{"type":"thinking","thinking":"Who is she?","signature":"EqQB=="},{"type":"text","text":"I look it up."},'
        .. '{"type":"tool_use","id":"toolu_1","name":"search_text","input":{"queries":["the letter"]}},'
        .. '{"type":"tool_use","id":"toolu_2","name":"toc","input":{}}]}'), "anthropic")
    assertSame(turn, whole)
end)

TestRunner:test("Claude: a web search and a lookup in one turn, both handed back", function()
    local turn = turnOf({
        '{"type":"content_block_start","index":0,"content_block":{"type":"server_tool_use","id":"srv_1","name":"web_search","input":{}}}',
        '{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\\"query\\":\\"her life\\"}"}}',
        '{"type":"content_block_stop","index":0}',
        '{"type":"content_block_start","index":1,"content_block":{"type":"web_search_tool_result","tool_use_id":"srv_1","content":[{"type":"web_search_result","url":"https://example.org","title":"Life","encrypted_content":"abc"}]}}',
        '{"type":"content_block_stop","index":1}',
        '{"type":"content_block_start","index":2,"content_block":{"type":"text","text":"","citations":[]}}',
        '{"type":"content_block_delta","index":2,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://example.org"}}}',
        '{"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"Born in 1775."}}',
        '{"type":"content_block_stop","index":2}',
        '{"type":"content_block_start","index":3,"content_block":{"type":"text","text":""}}',
        '{"type":"content_block_stop","index":3}',
        '{"type":"content_block_start","index":4,"content_block":{"type":"tool_use","id":"toolu_1","name":"toc","input":{}}}',
        '{"type":"content_block_stop","index":4}',
        '{"type":"message_delta","delta":{"stop_reason":"tool_use"}}',
    })
    local content = turn.raw_assistant_turn.content
    TestRunner:assertEqual(#content, 4, "an empty text is left out: it is refused when it comes back")
    TestRunner:assertEqual(content[1].input.query, "her life")
    TestRunner:assertEqual(content[2].content[1].encrypted_content, "abc")
    TestRunner:assertEqual(content[3].text, "Born in 1775.")
    TestRunner:assertEqual(#content[3].citations, 1)
    TestRunner:assertEqual(#turn.calls, 1, "the web search is the provider's own")
    -- a web search alone asks us for nothing
    assertNone(turnOf({
        '{"type":"content_block_start","index":0,"content_block":{"type":"server_tool_use","id":"srv_1","name":"web_search","input":{}}}',
        '{"type":"content_block_stop","index":0}',
    }))
end)

TestRunner:test("Claude: what goes back is the wire's own, with an answer to every call", function()
    local messages = {}
    local turn = turnOf(CLAUDE)
    ToolWire.appendToolTurn("anthropic", messages, turn.raw_assistant_turn, {
        { call = turn.calls[1], result = { ok = true } }, { call = turn.calls[2], result = { ok = true } },
    })
    TestRunner:assertEqual(#messages, 2)
    TestRunner:assertEqual(messages[1].content[1].signature, "EqQB==")
    TestRunner:assertEqual(messages[2].content[2].tool_use_id, "toolu_2")
end)

TestRunner:test("Responses: finished items and the closing event, each item once", function()
    local reasoning = '{"id":"rs_1","type":"reasoning","summary":[],"encrypted_content":"gAAA"}'
    local call = '{"id":"fc_1","type":"function_call","call_id":"call_1","name":"search_text","arguments":"{\\"queries\\":[\\"the letter\\"]}","status":"completed"}'
    local lines = {
        '{"type":"response.created","response":{"id":"resp_1","status":"in_progress","output":[]}}',
        '{"type":"response.output_item.added","output_index":0,"item":{"id":"rs_1","type":"reasoning","summary":[]}}',
        '{"type":"response.output_item.done","output_index":0,"item":' .. reasoning .. '}',
        '{"type":"response.output_item.added","output_index":1,"item":{"id":"fc_1","type":"function_call","call_id":"call_1","name":"search_text","arguments":""}}',
        '{"type":"response.function_call_arguments.delta","output_index":1,"delta":"{\\"queries\\""}',
        '{"type":"response.output_item.done","output_index":1,"item":' .. call .. '}',
    }
    local closing = '{"type":"response.completed","response":{"id":"resp_1","status":"completed","output":%s}}'
    local whole = { calls = { { id = "call_1", name = "search_text", args = { queries = { "the letter" } } } } }
    -- the closing event lists everything, nothing (the subscription's), or never comes
    for _idx, listed in ipairs({ "[" .. reasoning .. "," .. call .. "]", "[]", false }) do
        local all = {}
        for _j, line in ipairs(lines) do all[_j] = line end
        if listed then all[#all + 1] = closing:format(listed) end
        local turn = turnOf(all)
        assertSame(turn.calls, whole.calls)
        local output = turn.raw_assistant_turn._responses_output
        TestRunner:assertEqual(#output, 2)
        TestRunner:assertEqual(output[1].encrypted_content, "gAAA", "the thinking stands before its call")
    end
    assertNone(turnOf({
        '{"type":"response.output_item.done","output_index":0,"item":{"id":"msg_1","type":"message","content":[{"type":"output_text","text":"She is his aunt."}]}}',
        '{"type":"response.completed","response":{"status":"completed","output":[]}}',
    }), "words alone")
end)

TestRunner:test("Gemini: every part in its order, signatures where they were, words joined", function()
    local turn = turnOf({
        '{"candidates":[{"content":{"role":"model","parts":[{"text":"Who is ","thought":true}]}}]}',
        '{"candidates":[{"content":{"role":"model","parts":[{"text":"she?","thought":true}]}}]}',
        '{"candidates":[{"content":{"role":"model","parts":[{"text":"I look "},{"text":"it up."}]}}]}',
        '{"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"search_text","args":{"queries":["the letter"]},"id":"x1"},"thoughtSignature":"CiQB"}]}}]}',
        '{"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"toc","args":{}}}]}}]}',
        '{"candidates":[{"content":{"role":"model","parts":[{"text":""}]},"finishReason":"STOP"}],"usageMetadata":{"totalTokenCount":9}}',
    })
    local _ok, whole = ResponseParser:parseResponse(json.decode('{"candidates":[{"finishReason":"STOP","content":{"role":"model","parts":['
        .. '{"text":"Who is she?","thought":true},{"text":"I look it up."},'
        .. '{"functionCall":{"name":"search_text","args":{"queries":["the letter"]},"id":"x1"},"thoughtSignature":"CiQB"},'
        .. '{"functionCall":{"name":"toc","args":{}}}]}}]}'), "gemini")
    assertSame(turn, whole)
    -- a signature that comes alone, on an empty text, is kept, and joins nothing
    turn = turnOf({
        '{"candidates":[{"content":{"parts":[{"text":"a"},{"text":"b","thoughtSignature":"S1"},{"text":"","thoughtSignature":"S2"},{"functionCall":{"name":"toc","args":{}}}]}}]}',
    })
    TestRunner:assertEqual(#turn.raw_assistant_turn.parts, 4)
    TestRunner:assertEqual(turn.raw_assistant_turn.parts[3].thoughtSignature, "S2")
end)

TestRunner:test("Ollama: a line for each piece, the call whole in one of them", function()
    local turn = turnOf({
        '{"model":"m","message":{"role":"assistant","content":"","thinking":"Who is "},"done":false}',
        '{"model":"m","message":{"role":"assistant","content":"","thinking":"she?"},"done":false}',
        '{"model":"m","message":{"role":"assistant","content":"","tool_calls":[{"id":"call_1","function":{"index":0,"name":"search_text","arguments":{"queries":["the letter"]}}}]},"done":false}',
        '{"model":"m","message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}',
    })
    TestRunner:assertEqual(turn.calls[1].id, "call_1")
    TestRunner:assertEqual(turn.calls[1].args.queries[1], "the letter")
    TestRunner:assertEqual(type(turn.raw_assistant_turn.tool_calls[1]["function"].arguments), "table", "an object there, never its text")
end)

TestRunner:test("a stream read whole: its lines, where it ends, and what is not a line of it", function()
    local HEAD = 'data: {"choices":[{"index":0,"delta":{"content":"'
    local function said(body)
        local whole, wire = StreamTurn.read(body):whole()
        return whole and whole.choices[1].message.content, wire
    end
    local words, wire = said(": waiting\nid: 1\nretry: 5\nevent: message\n" .. HEAD .. 'One "}}]}\n\ndata:{"choices":[{"delta":{"content":"two."}}]}\n')
    TestRunner:assertEqual(words, 'One two.')
    TestRunner:assertEqual(wire, "openai")
    TestRunner:assertEqual(said(HEAD .. 'Yes."}}]}\n\ndata: [DONE]\n\n' .. HEAD .. ' And more."}}]}\n\n'), "Yes.", "nothing behind its end")
    TestRunner:assertEqual(said(HEAD .. 'Yes."}}]}\n\n' .. HEAD .. ' And'), "Yes.", "a line that broke off is none")
    TestRunner:assertEqual(said('{"choices":[{"message":{"content":"Yes."}}]}'), nil, "nor is an answer in one piece")
    for _idx, body in ipairs({ "", "\n\n", "<html>busy</html>\n", "data: null\n", "data: 5\n", "data: ping\n", 'data: {"id":"x"}\n' }) do
        TestRunner:assertEqual(said(body), nil, body)
    end
    TestRunner:assertEqual(StreamTurn.dataOf("data:  a b  "), "a b")
    TestRunner:assertEqual(StreamTurn.dataOf("data:"), "")
    TestRunner:assertEqual(StreamTurn.dataOf("database: x"), nil)
end)

TestRunner:test("what an event says went wrong, in every provider's shape", function()
    for says, event in pairs({
        ["It is gone."] = { error = "It is gone." },
        ["No credit."] = { error = { message = "No credit.", code = 402 } },
        ["overloaded_error"] = { type = "error", error = { type = "overloaded_error" } },
        ["Too long."] = { type = "error", code = "too_long", message = "Too long." },
        ["server_error"] = { type = "error", code = "server_error" },
        ["Half made."] = { type = "response.failed", response = { error = { message = "Half made." } } },
        ["Request failed"] = { type = "response.failed", response = { error = {} } },
    }) do
        TestRunner:assertEqual(StreamTurn.errorOf(event), says)
    end
    for _idx, event in ipairs({ {}, { type = "error" }, { type = "response.failed" }, { choices = {} } }) do
        TestRunner:assertEqual(StreamTurn.errorOf(event), nil)
    end
end)

TestRunner:test("what is no part of an answer is passed over", function()
    local turn = StreamTurn.new()
    for _idx, event in ipairs({ false, "x", {}, { error = { message = "no" } }, { type = "content-delta", delta = { message = {} } },
            { type = "message_start", message = { content = {} } }, { choices = {} }, { candidates = {} } }) do
        turn:take(event)
    end
    assertNone(turn:asks())
end)

TestRunner:test("an emoji split between two pieces of the words is whole again", function()
    local turn = turnOf({
        '{"choices":[{"delta":{"content":"a "}}]}',
        '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"toc","arguments":"{}"}}]}}]}',
    })
    TestRunner:assertEqual(turn.raw_assistant_turn.content, "a ")
    local split = StreamTurn.new()
    split:take({ choices = { { delta = { content = "\237\160\189" } } } })
    split:take({ choices = { { delta = { content = "\237\184\128" } } } })
    split:take({ choices = { { delta = { tool_calls = { { index = 0, id = "a", ["function"] = { name = "toc", arguments = "{}" } } } } } } })
    TestRunner:assertEqual(split:asks().raw_assistant_turn.content, "\240\159\152\128")
end)

print(string.format("\n  %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
