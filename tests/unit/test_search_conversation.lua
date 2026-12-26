-- A question that looks things up in the open text, from the question to the answer (B1073), with
-- the plugin's own parts at work together: the runner (BookToolRunner), the router (gpt_query), the
-- streaming window and the background list, on scripted streams (tests/lib/scripted_streams.lua).
-- What a request carries is read from the body its provider's own handler builds.
--
-- The window alone is in test_stream_rounds.lua, the runner alone in test_book_tool_runner.lua.
--
-- Run: lua tests/unit/test_search_conversation.lua  (or lua tests/run_tests.lua --unit)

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

local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: a text search as one conversation (B1073)")
print(string.rep("=", 50))

-- ------------------------------------------------------------------
-- The plugin's parts on the stand-ins, all put back at the end
-- ------------------------------------------------------------------
local H = require("scripted_streams").install({ "koassistant.request.gpt_query", "koassistant.ui.background_tasks",
    "koassistant.tools.book_tool_runner", "ui/widget/confirmbox", "apikeys" })
package.loaded["apikeys"] = {}   -- (never the reader's own keys)
package.loaded["ui/widget/confirmbox"] = { new = function(_self, o) o._kind = "question"; return o end }

local ModelOverrides = require("koassistant.request.model_overrides")
ModelOverrides._setUserForTests(false)
ModelOverrides._setDerivedForTests(false)
local Query = require("koassistant.request.gpt_query")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local BackgroundTasks = require("koassistant.ui.background_tasks")
local BookTools = require("koassistant.tools.book_tools")
local ResponseParser = require("koassistant.api.response_parser")
local MARK = ResponseParser.TEXT_SEARCH_MARKER
local words, thinks, asks, ENDS, LONG = H.words, H.thinks, H.asks, H.ENDS, H.LONG

-- Each request as its provider's handler builds it, and nothing sent
local wire
local HANDLERS = { "deepseek", "anthropic", "gemini" }
local real_query = {}
for _idx, provider in ipairs(HANDLERS) do
    local Handler = require("koassistant.api." .. provider)
    real_query[provider] = rawget(Handler, "query") or false
    Handler.query = function(self, messages, cfg)
        local streamed = cfg.features.enable_streaming ~= false
        wire[#wire + 1] = { cfg = cfg, streamed = streamed, body = self:buildRequestBody(messages, cfg).body }
        local function child() end
        if streamed then return child end
        return { _background_fn = child, _non_streaming = true,
            _response_parser = function(parsed) return ResponseParser:parseResponse(parsed, provider) end }
    end
end

-- The open text: two pages
local PAGES = { "Alice saw the white rabbit. Daisy was mentioned in a letter.", "The garden path curved behind the old house." }
local ui = {
    document = {
        info = { has_pages = true, number_of_pages = 2 },
        getPageText = function(_self, page) return PAGES[page] or "" end,
    },
    view = { state = { page = 2 } },
}

-- A search takes this many seconds (0: it answers at once, as it does for so short a text)
local search_takes = 0
local real_execute = BookTools.executeAsync
BookTools.executeAsync = function(self, name, args, done, on_wait)
    if search_takes == 0 then return real_execute(self, name, args, done, on_wait) end
    local killed = false
    require("ui/uimanager"):scheduleIn(search_takes, function()
        if not killed then real_execute(self, name, args, done, on_wait) end
    end)
    return function() killed = true end
end

local KEYS = { readSetting = function() return { api_keys = { deepseek = "k", anthropic = "k", gemini = "k" } } end }

--- The question, asked. `opts` = provider, model, web, features, offer (a run that may leave its
--- window), messages.
local function ask(scripts, opts)
    opts = opts or {}
    H.start(scripts)
    wire = {}
    local features = { is_book_context = true, tool_whole_text = false, enable_book_tools = true,
        enable_book_text_extraction = true, spoiler_free_chat = false, stream_display_interval = 100,
        stream_markdown = false }   -- (the Markdown view needs KOReader's renderer)
    for key, value in pairs(opts.features or {}) do features[key] = value end
    local cfg = { provider = opts.provider or "deepseek", model = opts.model or "deepseek-flash", api_params = {},
        system = { text = "Be brief.", one_shot = true }, enable_web_search = opts.web == true, features = features }
    local run = { cfg = cfg, answers = 0, messages = opts.messages or { { role = "user", content = "Who wrote it?" } } }
    if opts.offer then
        run.offer = BackgroundTasks.offer({ kind = "chat", title = "A chat" })
        cfg._background = run.offer:carrier()
    end
    BookToolRunner.queryWith(Query.query, run.messages, cfg, function(ok, answer, err, reasoning, found)
        run.answers = run.answers + 1
        run.ok, run.answer, run.err, run.reasoning, run.found = ok, answer, err, reasoning, found
    end, { settings = KEYS }, ui)
    return run
end

local function has(text, piece) return tostring(text):find(piece, 1, true) ~= nil end

-- A table as one line of text, its keys in order
local function dump(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _idx, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. dump(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

--- That request `later` begins with all of request `earlier`, word for word.
local function appendsTo(earlier, later)
    local a, b = wire[earlier].body, wire[later].body
    TestRunner:assertEqual(dump(b.system), dump(a.system), "the system text")
    TestRunner:assertEqual(dump(b.tools), dump(a.tools), "the tools")
    TestRunner:assertTrue(#b.messages > #a.messages, "more messages")
    for i, message in ipairs(a.messages) do
        TestRunner:assertEqual(dump(b.messages[i]), dump(message), "message " .. i)
    end
end

--- What Claude writes: thinking, words, a lookup or the end of the turn.
local function claude(blocks, stop)
    local out = { 'event: message_start\ndata: {"type":"message_start","message":{"id":"m","role":"assistant","content":[],"usage":{"input_tokens":5,"output_tokens":1}}}\n\n' }
    for i, block in ipairs(blocks) do
        local at = i - 1
        out[#out + 1] = 'event: content_block_start\ndata: {"type":"content_block_start","index":' .. at .. ',"content_block":' .. block.start .. '}\n\n'
        for _idx, delta in ipairs(block) do
            out[#out + 1] = 'event: content_block_delta\ndata: {"type":"content_block_delta","index":' .. at .. ',"delta":' .. delta .. '}\n\n'
        end
        out[#out + 1] = 'event: content_block_stop\ndata: {"type":"content_block_stop","index":' .. at .. '}\n\n'
    end
    out[#out + 1] = 'event: message_delta\ndata: {"type":"message_delta","delta":{"stop_reason":"' .. stop .. '"},"usage":{"output_tokens":9}}\n\n'
    out[#out + 1] = 'event: message_stop\ndata: {"type":"message_stop"}\n\n'
    return table.concat(out)
end
local function claudeThinks(text, signature)
    return { start = '{"type":"thinking","thinking":"","signature":""}',
        '{"type":"thinking_delta","thinking":"' .. text .. '"}', '{"type":"signature_delta","signature":"' .. signature .. '"}' }
end
local function claudeSays(text)
    return { start = '{"type":"text","text":""}', '{"type":"text_delta","text":"' .. text .. '"}' }
end
local function claudeAsks(id, query)
    return { start = '{"type":"tool_use","id":"' .. id .. '","name":"search_text","input":{}}',
        '{"type":"input_json_delta","partial_json":"{\\"queries\\": [\\"' .. query .. '"}',
        '{"type":"input_json_delta","partial_json":"\\"]}"}' }
end

-- ------------------------------------------------------------------
print("\n  [from the question to the answer]")
-- ------------------------------------------------------------------

TestRunner:test("two lookups, then the answer: one window, one answer, each request the last one and more", function()
    local run = ask({
        { { thinks("A letter?") .. asks("letter") } },
        { { thinks("Whose?") .. asks("Daisy"), after = 1 } },
        { { words("It was "), after = 1 }, { words("Daisy.") .. ENDS, after = 2 } },
    })
    H.advance(1)
    TestRunner:assertTrue(has(H.text(), "Searching the text:"), H.text())
    TestRunner:assertTrue(has(H.text(), "letter"), "what was looked up: " .. H.text())
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.ok, true)
    TestRunner:assertEqual(run.answer, "It was Daisy.")
    TestRunner:assertEqual(run.reasoning, "A letter?\n\nWhose?")
    TestRunner:assertEqual(run.found.book_tools.lookups, 2)
    TestRunner:assertEqual(#run.found.book_tools.trace, 2)
    TestRunner:assertEqual(#H.shown, 1, "one window from first to last")
    TestRunner:assertEqual(#H.closed, 1)
    TestRunner:assertEqual(#wire, 3)
    appendsTo(1, 2)
    appendsTo(2, 3)
    for i = 1, 3 do
        TestRunner:assertTrue(wire[i].streamed, "request " .. i .. " is streamed")
        TestRunner:assertEqual(wire[i].body.tool_choice, "auto", "and the model decides")
    end
    TestRunner:assertTrue(has(dump(wire[2].body.messages), "Daisy was mentioned in a letter"), "what was found goes back")
    TestRunner:assertTrue(has(dump(wire[2].body.messages), "A letter?"), "and what the model thought (DeepSeek asks for it)")
end)

TestRunner:test("the next question of the chat has what was looked up for the last one", function()
    local MessageHistory = require("koassistant.request.message_history")
    local chat = MessageHistory:new()
    chat:addUserMessage("Who wrote it?", false)
    local run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } }, { messages = chat:getMessages() })
    H.advance(20)
    chat:addAssistantMessage(run.answer, "m", run.reasoning, nil, run.found)
    chat:addUserMessage("Say that again.", false)
    run = ask({ { { words("It was Daisy.") .. ENDS } } }, { messages = chat:getMessages() })
    H.advance(20)
    TestRunner:assertEqual(run.answer, "It was Daisy.")
    local sent = wire[1].body.messages
    local order = {}
    for i, message in ipairs(sent) do
        for name, words_of_it in pairs({ question = "Who wrote it?", passages = "Daisy was mentioned in a letter",
                answer = "Daisy.", reply = "Say that again." }) do
            if has(message.content, words_of_it) then order[#order + 1] = i .. " " .. message.role .. " " .. name end
        end
    end
    TestRunner:assertEqual(table.concat(order, ", "), "2 user question, 3 user passages, 4 assistant answer, 5 user reply",
        "(after the system text)")
end)

TestRunner:test("a question that needs nothing looked up is one request", function()
    local run = ask({ { { words("Hello.") .. ENDS } } })
    H.advance(10)
    TestRunner:assertEqual(#wire, 1)
    TestRunner:assertEqual(run.answer, "Hello.")
    TestRunner:assertEqual(run.found, nil, "and says nothing of a search")
end)

TestRunner:test("the web and the text in one answer (Claude): both offered, both told", function()
    local run = ask({
        { { claude({ claudeThinks("Look first.", "sig1"), claudeSays(LONG), claudeAsks("toolu_1", "letter") }, "tool_use") } },
        { { claude({ claudeSays("It was Daisy.") }, "end_turn"), after = 1 } },
    }, { provider = "anthropic", model = "claude-haiku-5-5", web = true })
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, LONG .. "\n\n" .. MARK .. "\n\nIt was Daisy.")
    TestRunner:assertEqual(run.reasoning, "Look first.")
    local kinds = {}
    for _idx, tool in ipairs(wire[1].body.tools) do kinds[#kinds + 1] = tool.type or tool.name end
    TestRunner:assertTrue(has(table.concat(kinds, " "), "web_search"), "the web: " .. table.concat(kinds, " "))
    TestRunner:assertTrue(has(table.concat(kinds, " "), "search_text"), "and the text: " .. table.concat(kinds, " "))
    appendsTo(1, 2)
    local echoed = wire[2].body.messages[#wire[2].body.messages - 1].content
    TestRunner:assertEqual(echoed[1].signature, "sig1", "its thinking goes back as it came")
    TestRunner:assertEqual(echoed[3].input.queries[1], "letter")
end)

TestRunner:test("the web is on and the provider cannot have both in one request: two steps (Gemini)", function()
    TestRunner:assertFalse(BookToolRunner.oneConversation({ provider = "gemini", model = "gemini-3.8-flash",
        enable_web_search = true, features = {} }))
    TestRunner:assertTrue(BookToolRunner.oneConversation({ provider = "gemini", model = "gemini-3.8-flash",
        enable_web_search = false, features = {} }))
end)

TestRunner:test("the lookups are used up: the model is told, and may not ask for more", function()
    local run = ask({
        { { asks("letter") } }, { { asks("Daisy") } }, { { words("It was Daisy.") .. ENDS } },
    }, { features = { tool_lookup_effort = "quick" } })
    H.advance(20)
    TestRunner:assertEqual(run.answer, "It was Daisy.")
    TestRunner:assertEqual(#wire, 3)
    appendsTo(2, 3)
    TestRunner:assertEqual(wire[3].body.tool_choice, "none")
    local last = wire[3].body.messages[#wire[3].body.messages]
    TestRunner:assertEqual(last.role, "user")
    TestRunner:assertTrue(has(last.content, "do not call more tools"), last.content)
end)

TestRunner:test("one that asks for more all the same: answered from what was found, in the same window", function()
    local run = ask({
        { { asks("letter") } }, { { asks("Daisy") } }, { { asks("garden") } }, { { words("It was Daisy.") .. ENDS } },
    }, { features = { tool_lookup_effort = "quick" } })
    H.advance(20)
    TestRunner:assertEqual(run.answer, "It was Daisy.")
    TestRunner:assertEqual(#wire, 4)
    TestRunner:assertEqual(wire[4].body.tools, nil, "no tools any more")
    TestRunner:assertTrue(has(dump(wire[4].body.messages), "[Passages looked up in the text for this question]"),
        dump(wire[4].body.messages))
    TestRunner:assertEqual(run.found.book_tools.lookups, 2)
    TestRunner:assertEqual(#H.shown, 1)
end)

-- ------------------------------------------------------------------
print("\n  [the reader steps in]")
-- ------------------------------------------------------------------

TestRunner:test("Stop while the text is searched", function()
    search_takes = 5
    local run = ask({ { { asks("letter") } } })
    H.advance(3)
    TestRunner:assertEqual(run.answers, 0)
    H.press("close")
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.ok, false)
    TestRunner:assertEqual(run.err, "Request cancelled by user.")
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1, "and the search has ended with it")
    TestRunner:assertEqual(#wire, 1)
    TestRunner:assertEqual(#H.closed, 1)
    search_takes = 0
end)

TestRunner:test("Answer now while the text is searched, and while the model is asked", function()
    search_takes = 5
    local run = ask({ { { asks("letter") } }, { { words("Nobody knows.") .. ENDS, after = 1 } } })
    H.advance(3)
    H.press("answer_now")
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Nobody knows.")
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(wire[2].body.tools, nil, "nothing more is looked up")
    TestRunner:assertEqual(dump(wire[2].body.thinking), "{type=disabled}", "nor thought about")
    search_takes = 0

    run = ask({ { { asks("letter") } }, { stays = true }, { { words("Daisy.") .. ENDS, after = 1 } } })
    H.advance(3)
    TestRunner:assertEqual(#wire, 2)
    H.press("answer_now")
    TestRunner:assertTrue(H.pipes[2].killed, "the request that was out is ended")
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertTrue(has(dump(wire[3].body.messages), "Daisy was mentioned in a letter"), "from what was found")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
end)

-- ------------------------------------------------------------------
print("\n  [a request that is refused]")
-- ------------------------------------------------------------------

TestRunner:test("a setting refused in a later request: sent again without it, and the answer is whole", function()
    local ModelConstraints = require("koassistant.request.model_constraints")
    local learned
    local real_learn = ModelConstraints.learnFromRefusal
    ModelConstraints.learnFromRefusal = function(_provider, _model, refusal) learned = refusal.setting; return true end
    local run = ask({
        { { claude({ claudeSays(LONG), claudeAsks("toolu_1", "letter") }, "tool_use") } },
        { { '{"type":"error","error":{"type":"invalid_request_error","message":"`temperature` is deprecated for this model."}}'
            .. '\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n' } },
        { { claude({ claudeSays("It was Daisy.") }, "end_turn"), after = 1 } },
    }, { provider = "anthropic", model = "claude-haiku-4-5" })
    H.advance(20)
    ModelConstraints.learnFromRefusal = real_learn
    TestRunner:assertEqual(learned, "temperature", "the fixture: read as that refusal")
    TestRunner:assertEqual(#wire, 3)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, LONG .. "\n\n" .. MARK .. "\n\nIt was Daisy.", "with the words of the first window")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
end)

TestRunner:test("a server that takes no streamed request with tools: two steps, now and from then on", function()
    local call = '{"choices":[{"index":0,"message":{"role":"assistant","content":null,"tool_calls":[{"id":"c1","type":"function",'
        .. '"function":{"name":"%s","arguments":"%s"}}]},"finish_reason":"tool_calls"}]}'
    local searches = { { call:format("search_text", '{\\"queries\\":[\\"letter\\"]}') } }
    local is_done = { { call:format("done", "{}") } }
    local run = ask({
        { { '{"error":{"message":"stream=true is not supported with tools."}}\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n' } },
        searches, is_done, { { words("Daisy.") .. ENDS } },
    }, { model = "deepseek-pro" })
    H.advance(20)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 4)
    TestRunner:assertFalse(wire[2].streamed, "the lookups come whole")
    TestRunner:assertTrue(has(dump(wire[2].body.tools), "done"), "as the two steps ask")
    TestRunner:assertTrue(wire[4].streamed, "the answer as ever")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
    local cfg = { provider = "deepseek", model = "deepseek-pro", features = {}, enable_web_search = false }
    TestRunner:assertFalse(BookToolRunner.oneConversation(cfg), "remembered")
    cfg.model = "deepseek-flash"
    TestRunner:assertTrue(BookToolRunner.oneConversation(cfg), "for that model alone")
end)

TestRunner:test("any other failure is told, once", function()
    local run = ask({ { { '{"error":{"message":"Insufficient balance."}}\r\nX-NON-200-STATUS:Error 402: Payment Required\n\n' } } })
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.ok, false)
    TestRunner:assertTrue(has(run.err, "Insufficient balance."), run.err)
    TestRunner:assertEqual(#wire, 1)
end)

-- ------------------------------------------------------------------
print("\n  [behind the page]")
-- ------------------------------------------------------------------

TestRunner:test("Background: the lookups and the answer go on with no window", function()
    BackgroundTasks._reset()
    local run = ask({ { { asks("letter") } }, { { asks("Daisy"), after = 3 } }, { { words("Daisy.") .. ENDS, after = 2 } } },
        { offer = true })
    H.advance(2)
    H.press("background")
    TestRunner:assertTrue(H.gone(H.window), "the window is gone")
    local windows = 0
    H.advance(20)
    for _idx, w in ipairs(H.shown) do if w._input_widget then windows = windows + 1 end end
    TestRunner:assertEqual(windows, 1, "and no other came")
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 2)
    for i = 1, 3 do TestRunner:assertTrue(wire[i].cfg._background ~= nil, "request " .. i .. " carries the offer") end
end)

TestRunner:test("asleep while the model is asked: that request goes out again, and nothing before it", function()
    BackgroundTasks._reset()
    local run = ask({ { { asks("letter") } }, { stays = true }, { { words("Daisy.") .. ENDS, after = 1 } } }, { offer = true })
    H.advance(3)
    H.press("background")
    BackgroundTasks.onSuspend()
    TestRunner:assertTrue(H.pipes[2].killed, "its radio is off: the request is dropped")
    H.advance(60)
    TestRunner:assertEqual(#wire, 2, "nothing goes out while it sleeps")
    TestRunner:assertEqual(run.answers, 0)
    BackgroundTasks.onNetworkConnected()
    H.advance(60)
    TestRunner:assertEqual(#wire, 3)
    TestRunner:assertEqual(dump(wire[3].body), dump(wire[2].body), "the same request")
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
end)

TestRunner:test("asleep while the text is searched: the search goes on, its request waits for the radio", function()
    BackgroundTasks._reset()
    search_takes = 5
    local run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS, after = 1 } } }, { offer = true })
    H.advance(2)
    H.press("background")
    BackgroundTasks.onSuspend()
    H.advance(60)
    TestRunner:assertEqual(#wire, 1, "the next request is held back")
    BackgroundTasks.onNetworkConnected()
    H.advance(60)
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertTrue(has(dump(wire[2].body.messages), "Daisy was mentioned in a letter"), "with what was found")
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    search_takes = 0
end)

-- ------------------------------------------------------------------
print("\n  [answers that come whole]")
-- ------------------------------------------------------------------

local function wholeTurn(fields) return { { '{"choices":[{"index":0,"message":' .. fields .. '}],"usage":{"prompt_tokens":7,"completion_tokens":2}}', after = 1 } } end
local WHOLE_ASKS = '{"role":"assistant","reasoning_content":"A letter?","content":"' .. LONG
    .. '","tool_calls":[{"id":"c1","type":"function","function":{"name":"search_text","arguments":"{\\"queries\\":[\\"letter\\"]}"}}]}'

TestRunner:test("streaming off: the same conversation, its words and its thinking joined", function()
    local run = ask({ wholeTurn(WHOLE_ASKS), wholeTurn('{"role":"assistant","reasoning_content":"So.","content":"It was Daisy."}') },
        { features = { enable_streaming = false } })
    H.advance(20)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, LONG .. "\n\n" .. MARK .. "\n\nIt was Daisy.")
    TestRunner:assertEqual(run.reasoning, "A letter?\n\nSo.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
    appendsTo(1, 2)
    TestRunner:assertFalse(wire[2].streamed)
    TestRunner:assertEqual(#H.shown, 2, "a waiting message for each request")
    TestRunner:assertTrue(has(H.shown[2].text, "Searching the text:\n• "), H.shown[2].text)
    TestRunner:assertEqual(#H.closed, 2)
end)

TestRunner:test("streaming off, and a tap on the waiting message: the reader's own stop", function()
    search_takes = 5
    local run = ask({ wholeTurn(WHOLE_ASKS) }, { features = { enable_streaming = false } })
    H.advance(3)
    TestRunner:assertTrue(has(H.shown[2].text, "Searching the text…\nTap to stop."), H.shown[2].text)
    H.shown[2].dismiss_callback()
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.err, "Request cancelled by user.")
    TestRunner:assertEqual(#wire, 1)
    search_takes = 0
end)

-- ------------------------------------------------------------------
BookTools.executeAsync = real_execute
for _idx, provider in ipairs(HANDLERS) do
    require("koassistant.api." .. provider).query = real_query[provider] or nil
end
BackgroundTasks._reset()
ModelOverrides._setUserForTests(nil)
ModelOverrides._setDerivedForTests(nil)
H.restore()

TestRunner:summary()
return TestRunner.failed == 0
