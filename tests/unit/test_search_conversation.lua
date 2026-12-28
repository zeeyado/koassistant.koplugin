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
    "koassistant.tools.book_tool_runner", "koassistant.ui.data_access", "ui/widget/confirmbox", "ui/widget/buttondialog",
    "apikeys" })
package.loaded["apikeys"] = {}   -- (never the reader's own keys)
package.loaded["ui/widget/confirmbox"] = { new = function(_self, o) o._kind = "question"; return o end }
package.loaded["ui/widget/buttondialog"] = { new = function(_self, o) o._kind = "choice"; return o end }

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
-- A provider that answers by what it is sent, where a test has one: the script for a request
local server
local HANDLERS = { "deepseek", "anthropic", "gemini", "novita", "groq", "openai" }
local real_query = {}
for _idx, provider in ipairs(HANDLERS) do
    local Handler = require("koassistant.api." .. provider)
    real_query[provider] = rawget(Handler, "query") or false
    Handler.query = function(self, messages, cfg)
        local streamed = cfg.features.enable_streaming ~= false
        wire[#wire + 1] = { cfg = cfg, streamed = streamed, messages = messages, body = self:buildRequestBody(messages, cfg).body }
        if server then H.scripts = { server(wire[#wire]) } end
        local function child() end
        if streamed then return child end
        return { _background_fn = child, _non_streaming = true,
            _response_parser = function(parsed) return ResponseParser:parseResponse(parsed, provider) end }
    end
end

-- The open text: its pages, and what its own settings hold
local book = {}
local ui = {
    doc_settings = {
        readSetting = function(_self, key) return book[key] end,
        saveSetting = function(_self, key, value) book[key] = value end,
        delSetting = function(_self, key) book[key] = nil end,
        flush = function() end,
    },
    view = { state = { page = 2 } },
}
local TWO_PAGES = { "Alice saw the white rabbit. Daisy was mentioned in a letter.", "The garden path curved behind the old house." }
-- (a document of its own each time: the plugin keeps the words it read of one)
local function openText(pages)
    ui.document = {
        file = "/books/open.pdf",
        info = { has_pages = true, number_of_pages = #pages },
        getPageText = function(_self, page) return pages[page] or "" end, configurable = {},
        getPageTextBoxes = function(_self, page) return require("mock_pdf").boxes(pages[page]) end,
    }
end
openText(TWO_PAGES)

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

local KEYS = { readSetting = function() return { api_keys = { deepseek = "k", anthropic = "k", gemini = "k", novita = "k", groq = "k", openai = "k" } } end }
local DocSettings = require("koassistant.storage.doc_settings")
local real_resolve = DocSettings.resolve
DocSettings.resolve = function() return ui.doc_settings end

--- The question, asked. `opts` = provider, model, web, features, offer (a run that may leave its
--- window), messages, on_ask (the book's text is on Ask), as_shipped (the reader picked neither On
--- nor Off for Text Search), goes_on (the chat before: its settings and what its book holds stay),
--- chat (more messages will follow, so its requests are kept in a provider's cache).
local function ask(scripts, opts)
    opts = opts or {}
    H.start(scripts)
    wire = {}
    if not opts.goes_on then book = {} end
    local features = { is_book_context = true, tool_whole_text = false, enable_book_tools = true,
        enable_book_text_extraction = true, spoiler_free_chat = false, stream_display_interval = 100,
        stream_markdown = false }   -- (the Markdown view needs KOReader's renderer)
    if opts.on_ask then features.enable_book_text_extraction = nil end
    if opts.as_shipped then features.enable_book_tools = nil end
    for key, value in pairs(opts.features or {}) do features[key] = value end
    if opts.goes_on then features = opts.goes_on.cfg.features end
    local cfg = { provider = opts.provider or "deepseek", model = opts.model or "deepseek-flash", api_params = {},
        system = { text = "Be brief.", one_shot = not opts.chat or nil }, enable_web_search = opts.web == true, features = features }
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

--- What stands on the screen of a kind ("choice", "message", "notification"), the newest first.
local function standing(kind)
    for i = #H.shown, 1, -1 do
        if H.shown[i]._kind == kind and not H.gone(H.shown[i]) then return H.shown[i] end
    end
end
--- A tap on a button of the choice that stands.
local function choose(text)
    local names = {}
    for _idx, row in ipairs(assert(standing("choice"), "no question stands").buttons) do
        for _i, button in ipairs(row) do
            if button.text == text then return button.callback() end
            names[#names + 1] = button.text
        end
    end
    error("no button " .. text .. " among " .. table.concat(names, " | "))
end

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

--- What an OpenAI model writes on its Responses API: words, or a lookup.
local function openaiTurn(item, before)
    return 'data: {"type":"response.created","response":{"id":"r","status":"in_progress","output":[]}}\n\n' .. (before or "")
        .. 'data: {"type":"response.output_item.done","output_index":0,"item":' .. item .. '}\n\n'
        .. 'data: {"type":"response.completed","response":{"status":"completed","output":[' .. item .. ']}}\n\n'
end
local function openaiSays(text)
    return openaiTurn('{"id":"m","type":"message","role":"assistant","content":[{"type":"output_text","text":"' .. text .. '"}]}',
        'data: {"type":"response.output_text.delta","output_index":0,"delta":"' .. text .. '"}\n\n')
end
local function openaiAsks(id, query)
    return openaiTurn('{"id":"fc_' .. id .. '","type":"function_call","call_id":"' .. id .. '","name":"search_text","arguments":"{\\"queries\\": [\\"' .. query .. '\\"]}"}')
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

-- Five questions of one chat, three of them looked up, the reader a page further each time. How far
-- each request is read back by the provider's rules (`cache`); what = provider, model, says, asks
local function fiveQuestions(cache, what)
    local MessageHistory = require("koassistant.request.message_history")
    local chat, page, read = MessageHistory:new(), ui.view.state.page, {}
    openText({ "Alice saw the white rabbit.", "Daisy was mentioned in a letter.", "The garden path curved.", "A kite rose.", "The end." })
    for i, looked_up in ipairs({ "rabbit", "letter", false, "kite", false }) do
        ui.view.state.page = i   -- the reader reads on: the line of the place says another one each time
        chat:addUserMessage("Question " .. i, false)
        local answer = { { what.says("Answer " .. i) } }
        local run = ask(looked_up and { { { what.asks("toolu_" .. i, looked_up) } }, answer } or { answer },
            { provider = what.provider, model = what.model, messages = chat:getMessages(),
                features = { spoiler_free_chat = true, _spoiler_live = true, enable_progress_sharing = true } })
        H.advance(20)
        TestRunner:assertEqual(run.answer, "Answer " .. i)
        TestRunner:assertEqual(#wire, looked_up and 2 or 1)
        local places = {}
        for n, request in ipairs(wire) do
            local got = cache:send(request.body)
            TestRunner:assertTrue(got.marks <= 4, got.marks .. " marks: more than four are refused")
            local upto = got.upto or "nothing"
            places[n] = has(upto, "[What you can look up]") and "all of the last request" or upto
            for _idx, message in ipairs(request.body.messages or request.body.input) do
                TestRunner:assertEqual(message.chat_end, nil, "a word of ours in message " .. i)
            end
        end
        read[i] = table.concat(places, ", then ")
        chat:addAssistantMessage(run.answer, "m", run.reasoning, nil, run.found)
    end
    ui.view.state.page = page
    openText(TWO_PAGES)
    return table.concat(read, " | ")
end
local EACH_READS_THE_LAST = "nothing, then all of the last request"
    .. " | Question 1, then all of the last request | Question 2 | Question 3, then all of the last request | Question 4"

TestRunner:test("Claude: each message of a chat reads the conversation before it back, what was looked up too (B1154)", function()
    TestRunner:assertEqual(fiveQuestions(require("claude_cache").new(), { provider = "anthropic", model = "claude-haiku-5-5",
        says = function(text) return claude({ claudeSays(text) }, "end_turn") end,
        asks = function(id, query) return claude({ claudeAsks(id, query) }, "tool_use") end }), EACH_READS_THE_LAST)
end)

TestRunner:test("OpenAI: the same (B1154)", function()
    for _idx, model in ipairs({ "gpt-6-luna", "gpt-6.2-sol" }) do
        TestRunner:assertEqual(fiveQuestions(require("openai_cache").new(), { provider = "openai", model = model,
            says = openaiSays, asks = openaiAsks }), EACH_READS_THE_LAST, model)
    end
end)

-- A chat with Claude that starts with the open text, from its first page to `page`; then each
-- entry of `replies` = { the words that answer it, tapped = the reader's tap on Text, page = the
-- page they are on by then, asks = what the model looks up first, features }. Returns the bodies
-- in the order they went out, and the runs.
local function chatWithText(page, replies)
    local MessageHistory = require("koassistant.request.message_history")
    local cache, chat, at = require("claude_cache").new(), MessageHistory:new(), ui.view.state.page
    local sent, runs = {}, {}
    local function send(said, how)
        ui.view.state.page = how.page or 2
        local features = { spoiler_free_chat = how.open ~= true, tool_whole_text = how.whole }
        features._no_search_yet, features._tools_active = how.first, how.tapped
        local answer = { { claude({ claudeSays(said) }, "end_turn") } }
        local run = ask(how.asks and { { { claude({ claudeAsks("toolu_1", how.asks) }, "tool_use") } }, answer } or { answer },
            { provider = "anthropic", model = "claude-haiku-5-5", messages = chat:getMessages(), as_shipped = true, chat = true, features = features })
        H.advance(20)
        chat:addAssistantMessage(run.answer, "m", run.reasoning, nil, run.found)
        for _idx, request in ipairs(wire) do
            sent[#sent + 1] = { body = request.body, tools = request.body.tools ~= nil, read = cache:send(request.body).upto }
        end
        runs[#runs + 1] = run
    end
    chat:addUserMessage("Text of the work:\n" .. table.concat(TWO_PAGES, " ", 1, page), true)
    chat:bringsText({ file = "/books/open.pdf", page = page, pages = 2 })
    chat:addUserMessage("Who is she?", false)
    send("A guest.", { first = true, open = replies.open })
    for _idx, how in ipairs(replies) do
        chat:addUserMessage(how[2] or "And then?", false)
        how.open = replies.open
        send(how[1], how)
    end
    ui.view.state.page = at
    return sent, runs, chat
end

TestRunner:test("a chat that has all there is to read: its replies bring no search, and what went before is read back (B1154)", function()
    local Constants = require("koassistant.core.constants")
    local shipped = Constants.TEXT_SEARCH_DEFAULT
    Constants.TEXT_SEARCH_DEFAULT = true
    local function row(sent)
        local out = {}
        for i, request in ipairs(sent) do
            out[i] = (request.tools and "search" or "plain") .. ", back: " .. (request.read and request.read:sub(1, 11) or "nothing")
        end
        return table.concat(out, " | ")
    end
    local sent = chatWithText(2, { { "She left.", "And then?" }, { "Nobody knows.", "Why?" } })
    TestRunner:assertEqual(row(sent), "plain, back: nothing | plain, back: Who is she? | plain, back: And then?")
    -- up to the reader's page, and they read on behind the window: there is something to look up again
    openText({ TWO_PAGES[1], TWO_PAGES[2], "A kite rose." })
    ui.document.info.number_of_pages = 2
    sent = chatWithText(1, { { "She left.", "And then?", page = 1 }, { "In the garden.", "Where?", page = 2 } })
    TestRunner:assertEqual(row(sent), "plain, back: nothing | plain, back: Who is she? | search, back: nothing")
    openText(TWO_PAGES)
    -- a tap on Text: the search, as before
    sent = chatWithText(2, { { "In a letter.", "Where is that said?", tapped = true, asks = "letter" } })
    TestRunner:assertEqual(row({ sent[1], sent[2] }), "plain, back: nothing | search, back: nothing", "the text is paid for once more")
    TestRunner:assertTrue(sent[3].tools and sent[3].read ~= nil, "from there on it is read back")
    TestRunner:assertTrue(has(dump(sent[3].body.messages), "Daisy was mentioned in a letter. The garden")
        and has(dump(sent[3].body.messages), "tool_result"), "what the lookup found goes back beside the text")
    Constants.TEXT_SEARCH_DEFAULT = shipped
end)

TestRunner:test("Text tapped on in such a chat: what is looked up goes back, never the whole text once more", function()
    local Constants = require("koassistant.core.constants")
    local shipped = Constants.TEXT_SEARCH_DEFAULT
    Constants.TEXT_SEARCH_DEFAULT = true
    -- (tool_whole_text nil: as shipped, a short text is given whole at the first lookup)
    local function times(page)
        local sent, runs = chatWithText(page, { { "In a letter.", "Where?", tapped = true, asks = "letter", whole = true } })
        local said = dump(sent[#sent].body.messages)
        return select(2, said:gsub("The garden path curved", "")), runs[2].found.book_tools
    end
    local copies, found = times(2)
    TestRunner:assertEqual(copies, 1, "the chat's own")
    TestRunner:assertEqual(found.whole_text or false, false)
    Constants.TEXT_SEARCH_DEFAULT = shipped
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
    TestRunner:assertTrue(has(last.content, "and it was not found, or a part of the text was out of reach, say so"), last.content)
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
    TestRunner:assertTrue(has(dump(wire[4].body.messages), "and it was not found, or a part of the text was out of reach, say so"),
        "told what to do where it was not found")
    TestRunner:assertEqual(run.found.book_tools.lookups, 2)
    TestRunner:assertEqual(#H.shown, 1)
end)

TestRunner:test("and one that asks for more where it has no tools: told as a failure, never shown as an answer", function()
    local run = ask({
        { { asks("letter") } }, { { asks("Daisy") } }, { { asks("garden") } }, { { asks("orchard") } },
    }, { features = { tool_lookup_effort = "quick" } })
    H.advance(20)
    TestRunner:assertEqual(#wire, 4)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.ok, false)
    TestRunner:assertEqual(run.answer, nil)
    TestRunner:assertEqual(run.err, "The model asked for one more search instead of answering.")
end)

-- (Groq's stream of 2026-12-28 for a model that calls a tool although the request says "none": it
-- begins as any answer does, so what refuses it comes with no status)
local GROQ_CALLED = 'data: {"id":"c","object":"chat.completion.chunk","model":"openai/gpt-oss-120b","choices":[{"index":0,'
    .. '"delta":{"reasoning":"Use search_text","channel":"analysis"},"logprobs":null,"finish_reason":null}]}\n\n'
    .. 'event: error\ndata: {"error":{"message":"Tool choice is none, but model called a tool","type":"invalid_request_error",'
    .. '"code":"tool_use_failed","failed_generation":"{\\"name\\": \\"search_text\\"}","status_code":400}}\n\n'

TestRunner:test("a call its server will not pass on, refused inside the stream (Groq): answered from what was found", function()
    local GROQ = { provider = "groq", model = "openai/gpt-oss-120b", features = { tool_lookup_effort = "quick" } }
    local run = ask({ { { asks("letter") } }, { { asks("Daisy") } }, { { GROQ_CALLED } }, { { words("It was Daisy.") .. ENDS } } }, GROQ)
    H.advance(20)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "It was Daisy.")
    TestRunner:assertEqual(#wire, 4)
    TestRunner:assertEqual(wire[3].body.tool_choice, "none")
    TestRunner:assertEqual(wire[4].body.tools, nil, "by a request with no tools")
    TestRunner:assertTrue(has(dump(wire[4].body.messages), "Daisy was mentioned in a letter"), "with what was found")
    TestRunner:assertEqual(ModelOverrides.learned("groq", "openai/gpt-oss-120b"), nil, "nothing is held against the model")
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

-- (a provider known from its documents, whose list says that the model takes tools)
local HOSTED = { provider = "novita", model = "deepseek/deepseek-v4-pro" }
local function hosted(learned)
    ModelOverrides._setDerivedForTests({ version = 1, novita = { [HOSTED.model] = { fetched = 0, params = {},
        stated = { tools = true }, learned = learned } } })
end
local WANTS_IT = '{"error":{"message":"thinking is enabled but reasoning_content is missing in assistant tool call message at index 2",'
    .. '"type":"invalid_request_error"}}\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n'
-- the turn that asked for the lookup, as request `n` gives it back
local function turnOf(n)
    for _idx, message in ipairs(wire[n].body.messages) do
        if message.tool_calls then return message end
    end
end

TestRunner:test("a server that wants the thinking of a lookup's turn back: sent again with it, and kept", function()
    hosted()
    local run = ask({
        { { thinks("A letter?") .. asks("letter") } },
        { { WANTS_IT } },
        { { words("It was Daisy.") .. ENDS } },
    }, HOSTED)
    H.advance(20)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "It was Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
    TestRunner:assertEqual(#wire, 3)
    TestRunner:assertEqual(turnOf(2).reasoning_content, nil, "a field many servers do not know: not sent unasked")
    TestRunner:assertEqual(turnOf(3).reasoning_content, "A letter?")
    TestRunner:assertEqual(standing("notification"), nil, "nothing the reader could do anything with")
    TestRunner:assertEqual((ModelOverrides.learned("novita", HOSTED.model) or {}).thinking_back, true)

    -- The next message is right the first time
    hosted({ thinking_back = true })
    run = ask({ { { thinks("A letter?") .. asks("letter") } }, { { words("It was Daisy.") .. ENDS } } }, HOSTED)
    H.advance(20)
    TestRunner:assertEqual(run.answer, "It was Daisy.")
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(turnOf(2).reasoning_content, "A letter?")
    ModelOverrides._setDerivedForTests(false)
end)

TestRunner:test("the turn after a lookup refused for no reason that is read: answered from what was found", function()
    hosted()
    local run = ask({
        { { asks("letter") } },
        { { '{"error":{"message":"Invalid messages."}}\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n' } },
        { { words("It was Daisy.") .. ENDS } },
    }, HOSTED)
    H.advance(20)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "It was Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
    TestRunner:assertEqual(#wire, 3)
    TestRunner:assertEqual(wire[3].body.tools, nil, "by a request with no tools")
    TestRunner:assertEqual(turnOf(3), nil, "and none of their turns")
    TestRunner:assertTrue(has(dump(wire[3].body.messages), "Daisy was mentioned in a letter"), "with what was found")
    TestRunner:assertEqual(BookToolRunner.oneConversation(run.cfg), true, "nothing is held against the search")

    -- refused as well: that error, once
    run = ask({
        { { asks("letter") } },
        { { '{"error":{"message":"Invalid messages."}}\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n' } },
        { { '{"error":{"message":"No such luck."}}\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n' } },
    }, HOSTED)
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertTrue(has(run.err, "No such luck."), run.err)
    TestRunner:assertEqual(#wire, 3)

    -- the account is empty: told at once
    run = ask({
        { { asks("letter") } },
        { { '{"error":{"message":"Insufficient balance."}}\r\nX-NON-200-STATUS:Error 402: Payment Required\n\n' } },
    }, HOSTED)
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertTrue(has(run.err, "Insufficient balance."), run.err)
    TestRunner:assertEqual(#wire, 2)
    ModelOverrides._setDerivedForTests(false)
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
print("\n  [the text is on Ask]")
-- ------------------------------------------------------------------

local NOT_ALLOWED = "The reader has not allowed the text to be read."

TestRunner:test("a message that needs nothing from the text: no question, and nothing of the text goes out", function()
    local run = ask({ { { words("Hello.") .. ENDS } } }, { on_ask = true })
    H.advance(10)
    TestRunner:assertEqual(run.answer, "Hello.")
    TestRunner:assertEqual(standing("choice"), nil)
    local sent = dump(wire[1].body.messages)
    TestRunner:assertTrue(has(dump(wire[1].body.tools), "search_text"), "the model may ask for it")
    TestRunner:assertTrue(has(sent, "Its contents are not listed here: call toc for them."), sent)
    TestRunner:assertFalse(has(sent, "table of contents"), "its contents are words of the text: " .. sent)
    TestRunner:assertEqual(run.found, nil)
end)

TestRunner:test("asked at the first lookup: once for the chat it is allowed in", function()
    local run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } }, { on_ask = true })
    H.advance(20)
    TestRunner:assertEqual(#wire, 1, "nothing is looked up before the answer")
    TestRunner:assertTrue(has(standing("choice").title, "the passages it looks up in this book"), standing("choice").title)
    choose("Allow once")
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertTrue(has(dump(wire[2].body.messages), "Daisy was mentioned in a letter"), "and what it found went out")
    appendsTo(1, 2)
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
    TestRunner:assertEqual(book.koassistant_book_book_text, nil)

    run = ask({ { { asks("garden") } }, { { words("Behind the house.") .. ENDS } } }, { goes_on = run })
    H.advance(20)
    TestRunner:assertEqual(standing("choice"), nil, "the chat's next message is not asked again")
    TestRunner:assertEqual(run.answer, "Behind the house.")
end)

TestRunner:test("Allow for this book: kept with the book", function()
    local run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } }, { on_ask = true })
    H.advance(20)
    choose("Allow for this book")
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Daisy.")
    local kept = {}
    for key, value in pairs(book) do kept[#kept + 1] = key .. "=" .. tostring(value) end
    TestRunner:assertEqual(#kept, 1, table.concat(kept, " "))
    TestRunner:assertTrue(has(kept[1], "=true"), kept[1])
    TestRunner:assertEqual(BookToolRunner.consentState(run.cfg, ui), "allow")
end)

TestRunner:test("Continue without: answered without the text, and the next message asks again", function()
    local run = ask({ { { asks("letter") } }, { { words("From memory: Daisy.") .. ENDS } } }, { on_ask = true })
    H.advance(20)
    choose("Continue without")
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "From memory: Daisy.")
    TestRunner:assertEqual(run.found, nil, "no lookup to tell of")
    TestRunner:assertEqual(#wire, 2)
    appendsTo(1, 2)
    TestRunner:assertEqual(wire[2].body.tool_choice, "none")
    local sent = dump(wire[2].body.messages)
    TestRunner:assertTrue(has(sent, NOT_ALLOWED), "the model's call has its answer: " .. sent)
    TestRunner:assertFalse(has(sent, "Daisy was mentioned"), "and nothing of the text")
    TestRunner:assertTrue(has(wire[2].body.messages[#wire[2].body.messages].content, "does not want the text to be read for this message"))

    run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } }, { goes_on = run })
    H.advance(20)
    choose("Allow once")
    H.advance(20)
    TestRunner:assertEqual(run.found.book_tools.lookups, 1, "allowed this time")
end)

TestRunner:test("Not for this book: answered without, and no message of it searches from there on", function()
    local run = ask({ { { asks("letter") } }, { { words("From memory: Daisy.") .. ENDS } } }, { on_ask = true })
    H.advance(20)
    choose("Not for this book")
    H.advance(20)
    TestRunner:assertEqual(run.answer, "From memory: Daisy.")
    TestRunner:assertEqual(BookToolRunner.consentState(run.cfg, ui), "never")
    run = ask({ { { words("Hello.") .. ENDS } } }, { goes_on = run })
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Hello.")
    TestRunner:assertEqual(wire[1].body.tools, nil)
end)

TestRunner:test("Cancel: the message ends, nothing was read and nothing is kept", function()
    local run = ask({ { { asks("letter") } } }, { on_ask = true })
    H.advance(20)
    choose("Cancel")
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.ok, false)
    TestRunner:assertEqual(run.err, "Request cancelled by user.")
    TestRunner:assertEqual(#wire, 1)
    TestRunner:assertTrue(H.gone(H.window), "its window is gone")
    TestRunner:assertEqual(BookToolRunner.consentState(run.cfg, ui), "ask")
end)

TestRunner:test("several lookups in one turn: one question, and each has its answer", function()
    local both = 'data: {"choices":[{"index":0,"delta":{"tool_calls":['
        .. '{"index":0,"id":"c1","type":"function","function":{"name":"search_text","arguments":"{\\"queries\\":[\\"letter\\"]}"}},'
        .. '{"index":1,"id":"c2","type":"function","function":{"name":"toc","arguments":"{}"}}]}}]}\n\n'
        .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n'
    local run = ask({ { { both } }, { { words("From memory.") .. ENDS } } }, { on_ask = true })
    H.advance(20)
    choose("Continue without")
    H.advance(20)
    TestRunner:assertEqual(run.answer, "From memory.")
    local answered = {}
    for _idx, message in ipairs(wire[2].body.messages) do
        if message.role == "tool" then answered[#answered + 1] = message.tool_call_id .. " " .. tostring(has(message.content, NOT_ALLOWED)) end
    end
    TestRunner:assertEqual(table.concat(answered, ", "), "c1 true, c2 true")
end)

TestRunner:test("a server that takes no streamed request with tools: asked before the search of its own", function()
    local refused = { { '{"error":{"message":"stream=true is not supported with tools."}}\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n' } }
    local call = '{"choices":[{"index":0,"message":{"role":"assistant","content":null,"tool_calls":[{"id":"c1","type":"function",'
        .. '"function":{"name":"%s","arguments":"%s"}}]},"finish_reason":"tool_calls"}]}'
    local searches = { { call:format("search_text", '{\\"queries\\":[\\"letter\\"]}') } }
    local answer = { { words("Daisy.") .. ENDS } }
    for i, case in ipairs({
        { "Allow once", { refused, searches, { { call:format("done", "{}") } }, answer }, requests = 4, lookups = 1 },
        { "Continue without", { refused, answer }, requests = 2 },
        { "Cancel", { refused }, requests = 1, ends = "Request cancelled by user." },
    }) do
        local run = ask(case[2], { on_ask = true, model = ({ "deepseek-v4-flash", "deepseek-v4.1-flash", "deepseek-v3.2" })[i] })
        H.advance(20)
        TestRunner:assertEqual(#wire, 1, case[1])
        TestRunner:assertTrue(wire[1].body.tools ~= nil, case[1])
        choose(case[1])
        H.advance(20)
        TestRunner:assertEqual(#wire, case.requests, case[1])
        TestRunner:assertEqual(run.answers, 1)
        TestRunner:assertEqual(run.err, case.ends)
        TestRunner:assertEqual(run.answer, not case.ends and "Daisy." or nil)
        TestRunner:assertEqual(run.found and run.found.book_tools.lookups, case.lookups)
    end
end)

TestRunner:test("Background before the text was asked for: asked as it leaves", function()
    BackgroundTasks._reset()
    local run = ask({ { { asks("letter"), after = 5 } }, { { words("Daisy.") .. ENDS, after = 1 } } }, { on_ask = true, offer = true })
    H.advance(2)
    H.press("background")
    TestRunner:assertTrue(standing("choice") ~= nil, "nobody could be asked later")
    TestRunner:assertFalse(H.gone(H.window), "its window waits")
    choose("Allow once")
    TestRunner:assertTrue(H.gone(H.window), "and is gone with the answer")
    H.advance(60)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)

    BackgroundTasks._reset()
    run = ask({ { { asks("letter"), after = 5 } }, { { words("Daisy.") .. ENDS, after = 1 } } }, { on_ask = true, offer = true })
    H.advance(2)
    H.press("background")
    choose("Cancel")
    TestRunner:assertFalse(H.gone(H.window), "Cancel: it stays")
    H.advance(10)
    TestRunner:assertTrue(standing("choice") ~= nil, "and its lookup asks")
    choose("Allow once")
    H.advance(10)
    TestRunner:assertEqual(run.answer, "Daisy.")
end)

TestRunner:test("the lookup comes while Background is asking: one question answers both", function()
    BackgroundTasks._reset()
    local run = ask({ { { asks("letter"), after = 5 } }, { { words("Daisy.") .. ENDS, after = 1 } } }, { on_ask = true, offer = true })
    H.advance(2)
    H.press("background")
    local first = standing("choice")
    H.advance(20)
    TestRunner:assertEqual(standing("choice"), first, "no second one over it")
    choose("Allow once")
    TestRunner:assertEqual(standing("choice"), nil)
    H.advance(20)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")

    -- the same with a Cancel: that was for Background, the lookup asks for itself
    BackgroundTasks._reset()
    run = ask({ { { asks("letter"), after = 5 } }, { { words("Daisy.") .. ENDS, after = 1 } } }, { on_ask = true, offer = true })
    H.advance(2)
    H.press("background")
    H.advance(20)
    choose("Cancel")
    TestRunner:assertEqual(run.answers, 0)
    choose("Allow once")
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Daisy.")
end)

TestRunner:test("Background once the text was asked for, or with nothing more to read: no question", function()
    BackgroundTasks._reset()
    local run = ask({ { { asks("letter") } }, { { words("Nobody knows.") .. ENDS, after = 9 } } }, { on_ask = true, offer = true })
    H.advance(2)
    choose("Continue without")
    H.advance(2)
    H.press("background")
    TestRunner:assertEqual(standing("choice"), nil)
    TestRunner:assertTrue(H.gone(H.window))
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Nobody knows.")

    -- (Answer now before any lookup: that answer reads nothing)
    BackgroundTasks._reset()
    run = ask({ { stays = true }, { { words("Nobody knows.") .. ENDS, after = 9 } } }, { on_ask = true, offer = true })
    H.advance(2)
    H.press("answer_now")
    H.advance(1)
    H.press("background")
    TestRunner:assertEqual(standing("choice"), nil)
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Nobody knows.")
end)

-- ------------------------------------------------------------------
print("\n  [a short text]")
-- ------------------------------------------------------------------

TestRunner:test("given whole at the first lookup, and from there on it stays in the chat", function()
    local MessageHistory = require("koassistant.request.message_history")
    local chat = MessageHistory:new()
    chat:addUserMessage("Who wrote it?", false)
    local run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } },
        { messages = chat:getMessages(), features = { tool_whole_text = true } })
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 2)
    appendsTo(1, 2)
    TestRunner:assertFalse(has(dump(wire[1].body.messages), "Alice saw"), "not before the model wants it")
    TestRunner:assertEqual(wire[2].body.tool_choice, "none", "nothing is left to look up")
    local result
    for _idx, message in ipairs(wire[2].body.messages) do if message.role == "tool" then result = message.content end end
    TestRunner:assertTrue(has(result, "Alice saw the white rabbit") and has(result, "The garden path"), result)
    TestRunner:assertTrue(has(result, "This is all of the readable text"), result)
    TestRunner:assertEqual(run.found.book_tools.lookups, 0)
    TestRunner:assertEqual(run.found.book_tools.trace[1], "Read the whole text")

    chat:addAssistantMessage(run.answer, "m", run.reasoning, nil, run.found)
    chat:addUserMessage("And the garden?", false)
    run = ask({ { { asks("garden") } }, { { words("Behind the house.") .. ENDS } } },
        { messages = chat:getMessages(), features = { tool_whole_text = true } })
    H.advance(20)
    local first = dump(wire[1].body.messages)
    TestRunner:assertTrue(has(first, "[The readable text, in full]") and has(first, "Alice saw the white rabbit"), first)
    TestRunner:assertEqual(run.found.book_tools.lookups, 1, "a lookup all the same is one like any other")
    TestRunner:assertEqual(select(2, dump(wire[2].body.messages):gsub("Alice saw the white rabbit", "")), 1,
        "and the text is not sent twice")
end)

TestRunner:test("two lookups at once: the text once", function()
    local both = 'data: {"choices":[{"index":0,"delta":{"tool_calls":['
        .. '{"index":0,"id":"c1","type":"function","function":{"name":"search_text","arguments":"{\\"queries\\":[\\"letter\\"]}"}},'
        .. '{"index":1,"id":"c2","type":"function","function":{"name":"toc","arguments":"{}"}}]}}]}\n\n'
        .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n'
    local run = ask({ { { both } }, { { words("Daisy.") .. ENDS } } }, { features = { tool_whole_text = true } })
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Daisy.")
    local results = {}
    for _idx, message in ipairs(wire[2].body.messages) do if message.role == "tool" then results[#results + 1] = message.content end end
    TestRunner:assertEqual(#results, 2)
    TestRunner:assertTrue(has(results[1], "Alice saw") and not has(results[2], "Alice saw"), results[2])
    TestRunner:assertTrue(has(results[2], "The first result holds all of the readable text"), results[2])
end)

TestRunner:test("longer than the reader's size: looked up, and nothing given whole", function()
    openText({ ("A letter from Daisy came. Nobody read what it said about the garden. "):rep(300), "The end." })
    local run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } }, { features = { tool_whole_text = "small" } })
    H.advance(20)
    openText(TWO_PAGES)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
    TestRunner:assertEqual(run.found.book_tools.whole_text, nil)
    TestRunner:assertTrue(wire[2].body.tool_choice ~= "none", "it may look further")
end)

-- ------------------------------------------------------------------
print("\n  [where in the text it stands (B1132)]")
-- ------------------------------------------------------------------

-- Six pages, their numbers printed under them: the first one is 132
local function openPrinted(page)
    local pages = {}
    for p = 1, 6 do
        pages[p] = { "The keeper of page " .. ("abcdef"):sub(p, p) .. " counted the tolls again.",
            p == 3 and "A letter from Daisy came that day." or "Nobody asked for anything.", tostring(p + 131) }
    end
    ui.document = require("mock_pdf").new(pages, { file = "/books/open.pdf",
        getPageTextBoxes = function(self, p) return self:getPageText(p) end })
    ui.view.state.page = page or 6
end
local function results(request)
    local out = {}
    for _idx, message in ipairs(request.body.messages) do if message.role == "tool" then out[#out + 1] = message.content end end
    return out
end
local RULE = "after a sentence or more that you quote word for word"

TestRunner:test("what is found names the page printed there, says once what that is for, and so does the next question", function()
    openPrinted()
    local reads = 'data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"c2","type":"function",'
        .. '"function":{"name":"read_around","arguments":"{\\"page\\":3,\\"before_pages\\":0,\\"after_pages\\":0}"}}]}}]}\n\n'
        .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n'
    local chat = require("koassistant.request.message_history"):new()
    chat:addUserMessage("Who wrote it?", false)
    local run = ask({ { { asks("letter") } }, { { reads } }, { { words("Daisy (p. 134).") .. ENDS } } }, { messages = chat:getMessages() })
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Daisy (p. 134).")
    appendsTo(1, 2)
    appendsTo(2, 3)
    TestRunner:assertFalse(has(dump(wire[1].body), "cite_as"), "nothing about it where nothing was looked up")
    local found = results(wire[3])
    TestRunner:assertEqual(#found, 2)
    TestRunner:assertEqual(select(2, found[1]:gsub('"cite_as":%s*"p%. 134"', "")), 2, "the hit and its page: " .. found[1])
    TestRunner:assertTrue(has(found[1], '"how_to_cite"') and has(found[1], RULE), found[1])
    TestRunner:assertTrue(has(found[2], "[p. 134] The keeper of page c") and not has(found[2], "how_to_cite"), found[2])
    TestRunner:assertEqual(table.concat(run.found.book_tools.trace, " | "), 'Looked for "letter" (1 place, p. 134) | Read page 134')
    -- the next question has it as text: the names, and once what they are for, before anything found
    chat:addAssistantMessage(run.answer, "m", run.reasoning, nil, run.found)
    chat:addUserMessage("Say that again.", false)
    ask({ { { words("Daisy.") .. ENDS } } }, { messages = chat:getMessages() })
    H.advance(20)
    local sent = dump(wire[1].body.messages)
    TestRunner:assertEqual(select(2, sent:gsub(RULE, "")), 1, sent)
    TestRunner:assertTrue(sent:find(RULE, 1, true) < sent:find("cite_as p. 134] ", 1, true), "first of all: " .. sent)
    TestRunner:assertTrue(has(sent, "p3 (p. 134):1") and has(sent, "[p. 134] The keeper of page c"), sent)
    openText(TWO_PAGES)
    ui.view.state.page = 2
end)

TestRunner:test("given whole it names its pages, and its first and last one are said with their own numbers", function()
    openPrinted()
    local ABOUT = require("koassistant.request.page_marks").ABOUT
    local run = ask({ { { asks("letter") } }, { { words("Daisy (p. 134).") .. ENDS } } }, { features = { tool_whole_text = true } })
    H.advance(20)
    local got = results(wire[2])[1]
    TestRunner:assertTrue(has(got, "Pages 132-137, the whole text."), got)
    TestRunner:assertTrue(has(got, ABOUT) and has(got, "[p. 132] The keeper of page a") and has(got, "[p. 137] The keeper of page f"), got)
    TestRunner:assertEqual(run.found.book_tools.trace[1], "Read the whole text")
    -- up to the reader's place
    openPrinted(4)
    run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } }, { features = { tool_whole_text = true, spoiler_free_chat = true } })
    H.advance(20)
    got = results(wire[2])[1]
    TestRunner:assertTrue(has(got, "Pages 132-135, up to the reader's current position;"), got)
    TestRunner:assertFalse(has(got, "[p. 136]"), got)
    TestRunner:assertEqual(run.found.book_tools.trace[1], "Read the whole text up to your page (p. 132–135)")
    openText(TWO_PAGES)
    ui.view.state.page = 2
end)

-- ------------------------------------------------------------------
print("\n  [a part of the text that goes along by itself]")
-- ------------------------------------------------------------------

TestRunner:test("the model is pointed at it where it is told what it can look up, and at nothing when there is none", function()
    local POINTS = "A part of this text already stands at the start of the conversation"
    local chat = require("koassistant.request.message_history"):new()
    chat:addUserMessage("Who wrote it?", true)
    require("koassistant.ui.book_part").putAlong(chat, { label = "This chapter:", text = "Daisy was mentioned in a letter.",
        standing = "chapter", kind = "book_text" })
    local run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } }, { messages = chat:getMessages() })
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Daisy.")
    appendsTo(1, 2)
    local messages = wire[1].body.messages
    local first = messages[1].role == "system" and 2 or 1
    TestRunner:assertTrue(has(messages[first].content, "Daisy was mentioned in a letter."), "the text stands first")
    local last = messages[#messages].content
    TestRunner:assertTrue(has(last, "[What you can look up]") and has(last, POINTS), last)
    TestRunner:assertEqual(select(2, dump(messages):gsub(POINTS, "")), 1)

    ask({ { { words("Nobody knows.") .. ENDS } } })
    H.advance(20)
    TestRunner:assertTrue(has(dump(wire[1].body.messages), "[What you can look up]"))
    TestRunner:assertFalse(has(dump(wire[1].body.messages), POINTS))
end)

-- ------------------------------------------------------------------
print("\n  [a model without tools]")
-- ------------------------------------------------------------------

TestRunner:test("its refusal: the message is answered without, and the model is not offered the search again", function()
    local run = ask({
        { { '{"error":{"message":"This model does not support tools."}}\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n' } },
        { { words("Daisy, I think.") .. ENDS } },
    }, { model = "deepseek-v4-pro", on_ask = true })
    H.advance(20)
    TestRunner:assertTrue(wire[1].body.tools ~= nil)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy, I think.")
    TestRunner:assertEqual(wire[2].body.tools, nil)
    TestRunner:assertFalse(has(dump(wire[2].body), "What you can look up"), "as any other message")
    TestRunner:assertEqual(standing("choice"), nil, "and nobody is asked for the text")
    TestRunner:assertTrue(H.shown[2]._kind == "notification" and has(H.shown[2].text, "can't search the text"), H.shown[2].text)
    TestRunner:assertEqual(select(2, BookToolRunner.sessionEligible(run.cfg, ui, { offer = true })), "provider")
    TestRunner:assertFalse(BookToolRunner.shouldUse(run.cfg, ui))
    ModelOverrides._setDerivedForTests(false)
end)

-- ------------------------------------------------------------------
print("\n  [refused, and the error does not say that it was the tools]")
-- ------------------------------------------------------------------

local Constants = require("koassistant.core.constants")
local shipped = Constants.TEXT_SEARCH_DEFAULT
local clock = 1000000
BookToolRunner._now = function() return clock end

-- A refusal, as a child writes it
local function refused(status, message, code)
    return { { '{"error":{"message":"' .. message .. '","status":"' .. (code or "") .. '"}}\r\nX-NON-200-STATUS:Error '
        .. status .. ": " .. message .. "\n\n" } }
end
local function googleSays(text)
    return { { 'data: {"candidates":[{"content":{"parts":[{"text":"' .. text .. '"}],"role":"model"},"finishReason":"STOP","index":0}]}\n\n' } }
end
local QUOTA = "You exceeded your current quota, please check your plan and billing details."
-- (what a free key was answered: a request refused for what it carried, and a day's allowance used up)
local GATED = refused(429, QUOTA, "RESOURCE_EXHAUSTED")
local USED_UP = refused(429, QUOTA .. " * Quota exceeded for metric: free_tier_requests, limit: 20, model: gemini-3.8-flash, "
    .. "description: Generate content requests per day limit exceeded on Free Tier. Please retry in 4h34m14.7s.", "RESOURCE_EXHAUSTED")
local FREE = { provider = "gemini", model = "gemini-3.8-flash", as_shipped = true }
local function told() local note = standing("notification"); return note and note.text end

TestRunner:test("answered without the search, told in a line; and one nobody picked stays off for an hour", function()
    Constants.TEXT_SEARCH_DEFAULT = true
    local run = ask({ GATED, googleSays("Daisy, I think.") }, FREE)
    TestRunner:assertEqual(told(), nil, "nothing is said before an answer shows that it was the tools")
    H.advance(20)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy, I think.")
    TestRunner:assertTrue(wire[1].body.tools ~= nil)
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(wire[2].body.tools, nil)
    TestRunner:assertTrue(has(told(), "The search was refused"), told())
    local on, held = BookToolRunner.defaultOn(run.cfg, ui)
    TestRunner:assertEqual(on, false)
    TestRunner:assertEqual(held, "refused")
    TestRunner:assertTrue(has(BookToolRunner.heldNote(held), "refused"), "the button's long press says why")
    TestRunner:assertTrue((BookToolRunner.sessionEligible(run.cfg, ui, { offer = true })), "the model is not marked: a tap turns it on")

    run = ask({ googleSays("Hello.") }, FREE)
    H.advance(20)
    TestRunner:assertEqual(#wire, 1, "the next message is asked for without it at once")
    TestRunner:assertEqual(wire[1].body.tools, nil)
    TestRunner:assertEqual(told(), nil)

    clock = clock + 3601
    run = ask({ googleSays("Hello.") }, FREE)
    H.advance(20)
    TestRunner:assertTrue(wire[1].body.tools ~= nil, "an hour later it is tried again")
    Constants.TEXT_SEARCH_DEFAULT = shipped
end)

TestRunner:test("a search the reader picked is tried at every message, and each time they are told", function()
    for _i = 1, 2 do
        local run = ask({ GATED, googleSays("Daisy.") }, { provider = "gemini", model = "gemini-3.6-flash" })
        H.advance(20)
        TestRunner:assertEqual(run.answer, "Daisy.")
        TestRunner:assertEqual(#wire, 2)
        TestRunner:assertTrue(has(told(), "The search was refused"), told())
    end
end)

TestRunner:test("a day's allowance that is used up: told as it is, with no second request and no word against the search", function()
    local run = ask({ USED_UP }, { provider = "gemini", model = "gemini-3.6-flash" })
    H.advance(20)
    TestRunner:assertEqual(#wire, 1)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertTrue(has(run.err, "limit: 20"), run.err)
    TestRunner:assertFalse(has(run.err, "Google rejects requests that include"), run.err)
    TestRunner:assertTrue(has(run.err, "with Text Search off, a day's requests last longer"), run.err)
end)

TestRunner:test("refused without the tools as well: that error, and nothing is held against the search", function()
    local run = ask({ GATED, refused(400, "The picture cannot be read.") }, { provider = "gemini", model = "gemini-3.5-flash" })
    H.advance(20)
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertTrue(has(run.err, "The picture cannot be read."), run.err)
    TestRunner:assertEqual(told(), nil)
    Constants.TEXT_SEARCH_DEFAULT = true
    run.cfg.features.enable_book_tools = nil
    TestRunner:assertEqual((BookToolRunner.defaultOn(run.cfg, ui)), true)
    Constants.TEXT_SEARCH_DEFAULT = shipped
end)

TestRunner:test("a busy server, a refused key, a dropped line: told as for any message", function()
    for _idx, script in ipairs({ refused(503, "This model is currently experiencing high demand."),
            refused(401, "Invalid API key"), { { "\r\nX-NON-200-STATUS:Error: connection timeout\n\n" } } }) do
        local run = ask({ script }, { model = "deepseek-v4-flash" })
        H.advance(20)
        TestRunner:assertEqual(#wire, 1)
        TestRunner:assertEqual(run.answers, 1)
        TestRunner:assertEqual(run.ok, false)
    end
end)

TestRunner:test("in the background: answered without, and no window says so", function()
    BackgroundTasks._reset()
    local late = { { GATED[1][1], after = 5 } }
    local run = ask({ late, { { googleSays("Daisy.")[1][1], after = 2 } } }, { provider = "gemini", model = "gemini-3.6-flash", offer = true })
    H.advance(1)
    H.press("background")
    local windows = #H.shown
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(#H.shown, windows, "nothing came on the screen")
end)
BookToolRunner._now = os.time

-- ------------------------------------------------------------------
print("\n  [a small plan]")
-- ------------------------------------------------------------------

local RateLimits = require("koassistant.request.rate_limits")
local LIMITED = { { '{"error":{"message":"Rate limit reached for model on tokens per min (TPM): Limit 8000, Used 6000, Requested 4000. Please try again in 14.2s."}}'
    .. '\r\nX-NON-200-STATUS:Error 429: Too Many Requests\n\n' } }

-- (a lookup as the two steps ask for it: whole)
local TWO_STEPS = '{"choices":[{"index":0,"message":{"role":"assistant","content":null,"tool_calls":[{"id":"c1","type":"function",'
    .. '"function":{"name":"%s","arguments":"%s"}}]},"finish_reason":"tool_calls"}]}'
-- (the box that says how long the answer waits: how many of them there were, and the seconds each named)
local function planBoxes()
    local seconds = {}
    for _idx, w in ipairs(H.shown) do
        if has(w.text, "Your plan's limit for one minute") then seconds[#seconds + 1] = w.text:match("goes on in (%d+) s") end
    end
    return #seconds, table.concat(seconds, " ")
end

TestRunner:test("its minute is used up in the middle of an answer: waited for, and a tap stops", function()
    local run = ask({ { { asks("letter") } }, LIMITED, { { words("Daisy.") .. ENDS } } })
    H.advance(5)
    TestRunner:assertEqual(run.answers, 0)
    TestRunner:assertTrue(has(standing("message").text, "The answer goes on in 16 s."), standing("message").text)
    H.advance(20)
    TestRunner:assertEqual(standing("message"), nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(dump(wire[3].body.messages), dump(wire[2].body.messages), "the same request")
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)

    run = ask({ { { asks("letter") } }, LIMITED })
    H.advance(5)
    local box = standing("message")
    H.closed[#H.closed + 1] = box   -- (a tap closes it, and it says so)
    box.dismiss_callback()
    H.advance(60)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.err, "Request cancelled by user.")
    TestRunner:assertEqual(#wire, 2)
    RateLimits.forget("deepseek", "deepseek-flash")
end)

-- (the same refusal with a wait of its own)
local function limitedFor(wait)
    return { { (LIMITED[1][1]:gsub("14%.2s", wait .. "s")) } }
end

TestRunner:test("short waits, one before each request: as many lookups as anywhere, and the answer", function()
    local run = ask({ { { asks("letter") } }, { { asks("Daisy") } }, limitedFor("22.335"), { { asks("garden") } }, limitedFor("2.2875"),
        { { asks("orchard") } }, limitedFor("4.77"), { { asks("snow") } }, limitedFor("8.1"), { { asks("ladder") } }, limitedFor("9.4"),
        { { words("Daisy.") .. ENDS } } })
    H.advance(100)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 6)
    TestRunner:assertEqual(select(2, planBoxes()), "24 4 6 10 11")
    for _idx, i in ipairs({ 3, 5, 7, 9, 11 }) do
        TestRunner:assertEqual(dump(wire[i + 1].body.messages), dump(wire[i].body.messages), "the same request again")
        TestRunner:assertEqual(wire[i + 1].body.tool_choice, wire[i].body.tool_choice)
    end
    TestRunner:assertEqual(wire[8].body.tool_choice, "auto", "after the third wait it may look things up too")
    TestRunner:assertEqual(wire[12].body.tool_choice, "none", "its six rounds are used up")
    TestRunner:assertEqual(standing("message"), nil, "each is gone when its time is up")
    RateLimits.forget("deepseek", "deepseek-flash")
end)

TestRunner:test("long waits: no more than three minutes in all, and after the last the answer comes from what was found", function()
    local run = ask({ { { asks("letter") } }, limitedFor("50"), { { asks("Daisy") } }, limitedFor("50"), { { asks("garden") } }, limitedFor("58.5"),
        { { words("Daisy.") .. ENDS } } })
    H.advance(200)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 3)
    TestRunner:assertEqual(#wire, 7)
    TestRunner:assertEqual(select(2, planBoxes()), "51 51 60")
    TestRunner:assertEqual(wire[6].body.tool_choice, "auto")
    TestRunner:assertEqual(wire[7].body.tools, nil, "one lookup more would meet the limit with no wait left")
    local last = dump(wire[7].body.messages)
    TestRunner:assertTrue(has(last, "[Passages looked up in the text for this question]"), last)
    TestRunner:assertTrue(has(last, "it was not found") and has(last, "do not guess"), last)
    TestRunner:assertTrue(#last < #dump(wire[6].body.messages), "and it is the smaller one")

    -- The limit once more after the last wait: it ends there
    run = ask({ { { asks("letter") } }, limitedFor("50"), { { asks("Daisy") } }, limitedFor("50"), { { asks("garden") } }, limitedFor("58.5"),
        limitedFor("1") })
    H.advance(200)
    TestRunner:assertEqual(run.ok, false)
    TestRunner:assertEqual(#wire, 7)
    TestRunner:assertEqual(planBoxes(), 3)

    -- Two minutes to the second are not yet the last wait: another whole one still fits
    run = ask({ { { asks("letter") } }, limitedFor("59"), { { asks("Daisy") } }, limitedFor("59"), { { asks("garden") } }, limitedFor("60"),
        { { words("Daisy.") .. ENDS } } })
    H.advance(200)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(select(2, planBoxes()), "60 60 61")
    TestRunner:assertEqual(wire[5].body.tool_choice, "auto")
    TestRunner:assertEqual(wire[7].body.tools, nil)
    RateLimits.forget("deepseek", "deepseek-flash")
end)

TestRunner:test("its lookups are used up: the request that asks for the answer goes out again as it was", function()
    local run = ask({ { { asks("letter") } }, LIMITED, LIMITED, { { asks("Daisy") } }, LIMITED, { { words("Daisy.") .. ENDS } } },
        { features = { tool_lookup_effort = "quick" } })
    H.advance(100)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 6)
    TestRunner:assertEqual(wire[5].body.tool_choice, "none")
    TestRunner:assertEqual(dump(wire[6].body.messages), dump(wire[5].body.messages), "told to answer once")

    -- After the third wait in a row that one is the small request too
    run = ask({ { { asks("letter") } }, { { asks("Daisy") } }, LIMITED, LIMITED, LIMITED, { { words("Daisy.") .. ENDS } } },
        { features = { tool_lookup_effort = "quick" } })
    H.advance(100)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 6)
    TestRunner:assertEqual(wire[5].body.tool_choice, "none")
    TestRunner:assertEqual(wire[6].body.tools, nil)
    RateLimits.forget("deepseek", "deepseek-flash")
end)

TestRunner:test("still met after three waits in a row: told, and a search nobody picked stays off on that model for an hour", function()
    Constants.TEXT_SEARCH_DEFAULT = true
    BookToolRunner._now = function() return clock end
    local to = { model = "deepseek-v5-flash", as_shipped = true }
    local run = ask({ { { asks("letter") } }, LIMITED, LIMITED, LIMITED, LIMITED }, to)
    H.advance(100)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.ok, false)
    TestRunner:assertEqual(#wire, 5)
    TestRunner:assertEqual(select(2, planBoxes()), "16 16 16")
    TestRunner:assertEqual(wire[4].body.tool_choice, "auto")
    TestRunner:assertEqual(wire[5].body.tools, nil, "what goes out after the third asks for the answer")
    TestRunner:assertTrue(has(run.err, "Rate limit reached"), run.err)
    TestRunner:assertTrue(has(run.err, "\n\nThis answer took more than your plan allows, so for the next hour this model answers without searching the text."), run.err)
    local on, held = BookToolRunner.defaultOn(run.cfg, ui)
    TestRunner:assertEqual(on, false)
    TestRunner:assertEqual(held, "plan")
    TestRunner:assertTrue(has(BookToolRunner.heldNote(held), "more than your plan allows"), "the button's long press says why")
    TestRunner:assertTrue((BookToolRunner.sessionEligible(run.cfg, ui, { offer = true })), "a tap turns it on")
    TestRunner:assertEqual((BookToolRunner.defaultOn({ provider = "deepseek", model = "deepseek-v5-pro", features = run.cfg.features }, ui)), true,
        "another model of that provider has a plan's limit of its own")

    -- The next message asks for no search, and a refusal of that one says nothing of it
    run = ask({ { { words("Hello.") .. ENDS } } }, to)
    H.advance(20)
    TestRunner:assertEqual(run.answer, "Hello.")
    TestRunner:assertEqual(#wire, 1)
    TestRunner:assertEqual(wire[1].body.tools, nil)
    run = ask({ LIMITED }, to)
    H.advance(20)
    TestRunner:assertTrue(has(run.err, "Rate limit reached") and not has(run.err, "This answer took more"), run.err)

    -- Turned on by a tap in this chat it is tried, and its failure says nothing of an hour
    run = ask({ { { asks("letter") } }, LIMITED, LIMITED, LIMITED, LIMITED }, { model = "deepseek-v5-flash", as_shipped = true,
        features = { _tools_active = true } })
    H.advance(100)
    TestRunner:assertEqual(#wire, 5)
    TestRunner:assertTrue(wire[1].body.tools ~= nil)
    TestRunner:assertFalse(has(run.err, "for the next hour"), run.err)

    clock = clock + 3601
    run = ask({ { { words("Hello.") .. ENDS } } }, to)
    H.advance(20)
    TestRunner:assertTrue(wire[1].body.tools ~= nil, "an hour later it is tried again")
    Constants.TEXT_SEARCH_DEFAULT = shipped
    RateLimits.forget("deepseek", "deepseek-v5-flash")
end)

TestRunner:test("a search the reader picked: told as it is, and the next message searches again", function()
    for _i = 1, 2 do
        local run = ask({ { { asks("letter") } }, LIMITED, LIMITED, LIMITED, LIMITED }, { model = "deepseek-v5-flash" })
        H.advance(100)
        TestRunner:assertEqual(#wire, 5)
        TestRunner:assertTrue(wire[1].body.tools ~= nil)
        TestRunner:assertTrue(has(run.err, "Rate limit reached") and not has(run.err, "for the next hour"), run.err)
    end
    RateLimits.forget("deepseek", "deepseek-v5-flash")
end)

TestRunner:test("an action that was to look things up: told as it is, and the hour is kept for the messages after it", function()
    Constants.TEXT_SEARCH_DEFAULT = true
    local run = ask({ { { asks("letter") } }, LIMITED, LIMITED, LIMITED, LIMITED },
        { model = "deepseek-v5.2-flash", as_shipped = true, features = { _tool_task = { scope = "full" } } })
    H.advance(100)
    TestRunner:assertEqual(#wire, 5)
    TestRunner:assertTrue(has(run.err, "Rate limit reached") and not has(run.err, "for the next hour"), run.err)
    TestRunner:assertEqual(select(2, BookToolRunner.defaultOn(run.cfg, ui)), "plan")
    Constants.TEXT_SEARCH_DEFAULT = shipped
    RateLimits.forget("deepseek", "deepseek-v5.2-flash")
end)

TestRunner:test("in two steps: the request for the answer waits as often", function()
    -- (deepseek-pro is the server that took no streamed request with tools, above)
    local run = ask({ { { TWO_STEPS:format("search_text", '{\\"queries\\":[\\"letter\\"]}') } }, { { TWO_STEPS:format("done", "{}") } },
        LIMITED, LIMITED, LIMITED, { { words("Daisy.") .. ENDS } } }, { model = "deepseek-pro" })
    H.advance(100)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 6)
    TestRunner:assertEqual(planBoxes(), 3)
    TestRunner:assertEqual(dump(wire[6].body.messages), dump(wire[3].body.messages), "the same request")
    RateLimits.forget("deepseek", "deepseek-pro")
end)

TestRunner:test("a day's allowance used up in the middle: no wait brings it back, and it is not held against the search", function()
    Constants.TEXT_SEARCH_DEFAULT = true
    local run = ask({ { { asks("letter") } },
        refused(429, "Rate limit reached for model on requests per day (RPD): Limit 100, Used 100, Requested 1. Please try again in 53s.") },
        { model = "deepseek-v5-pro", as_shipped = true })
    H.advance(100)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(planBoxes(), 0)
    TestRunner:assertTrue(has(run.err, "requests per day (RPD)") and not has(run.err, "for the next hour"), run.err)
    TestRunner:assertEqual((BookToolRunner.defaultOn(run.cfg, ui)), true)
    Constants.TEXT_SEARCH_DEFAULT = shipped
end)

TestRunner:test("a longer wait than a minute is not waited for: told, and the search stays off for the hour", function()
    Constants.TEXT_SEARCH_DEFAULT = true
    local run = ask({ { { asks("letter") } }, refused(429, "Rate limit reached for model on tokens per min (TPM): Limit 8000, Used 7900. Please try again in 61s.") },
        { model = "deepseek-v5.1-pro", as_shipped = true })
    H.advance(100)
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(planBoxes(), 0)
    TestRunner:assertTrue(has(run.err, "for the next hour"), run.err)
    TestRunner:assertEqual(select(2, BookToolRunner.defaultOn(run.cfg, ui)), "plan")
    Constants.TEXT_SEARCH_DEFAULT = shipped
end)

TestRunner:test("in the background: waited for as often, with no window", function()
    BackgroundTasks._reset()
    local run = ask({ { { asks("letter"), after = 3 } }, LIMITED, LIMITED, LIMITED, { { words("Daisy.") .. ENDS } } },
        { offer = true, model = "deepseek-v5.1-flash" })
    H.advance(1)
    H.press("background")
    local windows = #H.shown
    H.advance(100)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 5)
    TestRunner:assertEqual(#H.shown, windows, "nothing came on the screen")
    RateLimits.forget("deepseek", "deepseek-v5.1-flash")
end)

TestRunner:test("asleep during the last wait: woken, the answer is asked for once", function()
    BackgroundTasks._reset()
    local run = ask({ { { asks("letter"), after = 3 } }, LIMITED, LIMITED, LIMITED, { { words("Daisy.") .. ENDS } } },
        { offer = true, model = "deepseek-v5.1-flash" })
    H.advance(1)
    H.press("background")
    H.advance(40)
    TestRunner:assertEqual(#wire, 4, "the third wait is on")
    BackgroundTasks.onSuspend()
    H.advance(60)
    TestRunner:assertEqual(#wire, 4, "nothing goes out while it sleeps")
    BackgroundTasks.onNetworkConnected()
    H.advance(20)
    TestRunner:assertEqual(#wire, 5)
    TestRunner:assertEqual(wire[5].body.tools, nil)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    BackgroundTasks._reset()
    RateLimits.forget("deepseek", "deepseek-v5.1-flash")
end)

TestRunner:test("asleep during the wait of a request with no lookups in it: woken it goes out at once, and only once", function()
    BackgroundTasks._reset()
    -- (in two steps: deepseek-pro, as above)
    local run = ask({ { { TWO_STEPS:format("search_text", '{\\"queries\\":[\\"letter\\"]}') } }, { { TWO_STEPS:format("done", "{}") } },
        { { LIMITED[1][1], after = 3 } }, { { words("Daisy.") .. ENDS, after = 30 } } }, { offer = true, model = "deepseek-pro" })
    H.advance(1)
    H.press("background")
    H.advance(4)
    TestRunner:assertEqual(#wire, 3, "the wait is on")
    BackgroundTasks.onSuspend()
    BackgroundTasks.onNetworkConnected()
    H.advance(10)
    TestRunner:assertEqual(#wire, 4, "before the wait is over")
    H.advance(60)
    TestRunner:assertEqual(#wire, 4, "the time of the wait asks for nothing more")
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertEqual(run.answer, "Daisy.")
    BackgroundTasks._reset()
    RateLimits.forget("deepseek", "deepseek-pro")
end)

TestRunner:test("its minute is used up before anything came: told, as for any message, and nothing is held against the search", function()
    Constants.TEXT_SEARCH_DEFAULT = true
    local run = ask({ LIMITED }, { model = "deepseek-v5.3-flash", as_shipped = true })
    H.advance(60)
    TestRunner:assertEqual(run.answers, 1)
    TestRunner:assertTrue(has(run.err, "Rate limit reached") and not has(run.err, "for the next hour"), run.err)
    TestRunner:assertEqual(#wire, 1)
    TestRunner:assertEqual((BookToolRunner.defaultOn(run.cfg, ui)), true)
    Constants.TEXT_SEARCH_DEFAULT = shipped
    RateLimits.forget("deepseek", "deepseek-v5.3-flash")
    BookToolRunner._now = os.time
end)

TestRunner:test("too large for it with the tools: answered without them", function()
    -- (the message and the tools take 5,700 of its 6,000: the router has no room left for an answer)
    local run = ask({
        refused(413, "Request too large for model on tokens per minute (TPM): Limit 6000, Requested 22100, please reduce your message size and try again."),
        { { words("Daisy.") .. ENDS } },
    }, { model = "deepseek-v4.1-flash" })
    H.advance(20)
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(wire[2].body.tools, nil)
    RateLimits.forget("deepseek", "deepseek-v4.1-flash")
end)

TestRunner:test("what was found is more than it takes: answered from what fits", function()
    openText({ ("A letter from Daisy came. Nobody read what it said about the garden and the house. "):rep(300), "The end." })
    RateLimits.record("deepseek", "deepseek-flash", { limit_tokens = 4000 }, "header")
    local read = 'data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"read_around","arguments":"{\\"pages\\":[1]}"}}]}}]}\n\n'
        .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n'
    local run = ask({ { { read } }, { { words("Daisy.") .. ENDS } } })
    H.advance(20)
    openText(TWO_PAGES)
    RateLimits.forget("deepseek", "deepseek-flash")
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(wire[2].body.tools, nil, "asked for with no tools beside it")
    local sent = dump(wire[2].body.messages)
    TestRunner:assertTrue(has(sent, "A letter from Daisy came."), "with a part of it")
    TestRunner:assertTrue(#sent < 9000, "of " .. #sent)
    TestRunner:assertEqual(run.found.book_tools.lookups, 1)
end)

TestRunner:test("what was found for earlier answers goes back as far as it fits", function()
    local MessageHistory = require("koassistant.request.message_history")
    local chat = MessageHistory:new()
    chat:addUserMessage("Who wrote it?", false)
    chat:addAssistantMessage("Daisy.", "m", nil, nil, { book_tools = { lookups = 1, passages = ("a letter "):rep(2000) } })
    chat:addUserMessage("Say that again.", false)
    local function sent()
        ask({ { { words("Daisy.") .. ENDS } } }, { messages = chat:getMessages() })
        H.advance(20)
        return has(dump(wire[1].body.messages), "a letter a letter")
    end
    TestRunner:assertTrue(sent())
    RateLimits.record("deepseek", "deepseek-flash", { limit_tokens = 4000 }, "header")
    TestRunner:assertFalse(sent(), "a message that would be refused whole goes without")
    RateLimits.forget("deepseek", "deepseek-flash")
end)

-- ------------------------------------------------------------------
print("\n  [the size of a request, by the provider's own count]")
-- ------------------------------------------------------------------

local BaseHandler = require("koassistant.api.base")
-- How many tokens a request is (English text and JSON: what Groq's own counts came to)
local function tokensOf(request) return math.ceil(#BaseHandler.encodeBody(request.body) / 4.5) end
local PLAN = 8000

--- A model that reads one page after another as long as it may, and then answers.
--- @param counted function(request, tokens)|nil  the count its lookups state (nil: none)
--- @param refuses function(request, tokens, nth)|nil  the refusal it answers with instead
local function pageReader(counted, refuses)
    local page = 0
    return function(request)
        local tokens = tokensOf(request)
        local refusal = refuses and refuses(request, tokens, #wire)
        if refusal then return refusal end
        if not request.body.tools or request.body.tool_choice == "none" then return { { words("Daisy.") .. ENDS } } end
        page = page + 1
        local usage = counted and ',"usage":{"prompt_tokens":' .. counted(request, tokens) .. ',"completion_tokens":2}' or ""
        if not request.streamed then
            return { { TWO_STEPS:format("read_around", '{\\"pages\\":[' .. page .. ']}'):gsub("}$", usage .. "}") } }
        end
        return { { 'data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"read_' .. page .. '","type":"function",'
            .. '"function":{"name":"read_around","arguments":"{\\"pages\\":[' .. page .. ']}"}}]}}]}\n\n'
            .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]' .. usage .. '}\n\ndata: [DONE]\n\n' } }
    end
end
local function truly(_request, tokens) return tokens end

--- The question put to it on a plan of so many tokens a minute, in a text of eight pages.
local function askOnPlan(limit, reader, opts)
    opts = opts or {}
    local provider, model = opts.provider or "deepseek", opts.model or "deepseek-flash"
    local pages = {}
    for i = 1, 8 do pages[i] = ("On page " .. i .. " a letter from Daisy came, and nobody read it aloud. "):rep(opts.short and 12 or 33) end
    openText(pages)
    RateLimits.record(provider, model, { limit_tokens = limit }, "header")
    server = reader
    local run = ask({}, opts)
    H.advance(opts.seconds or 60)
    server = nil
    openText(TWO_PAGES)
    RateLimits.forget(provider, model)
    return run
end
--- How many tokens a request was taken for, going by the answer it was allowed.
local function takenFor(request, limit) return limit - RateLimits.MARGIN - request.body.max_tokens end
--- How many it is at three bytes a token (its tools left out, as the router reckons).
local function atThreeBytes(request)
    return RateLimits.estimateTokens((RateLimits.promptChars(request.cfg.system.text, request.messages)))
end

TestRunner:test("counted, more is looked up on a small plan, and every request still fits it", function()
    local run = askOnPlan(PLAN, pageReader())
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 3, "at three bytes a token")

    run = askOnPlan(PLAN, pageReader(truly))
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 4)
    TestRunner:assertEqual(#wire, 5)
    for i = 2, 5 do
        local tokens, taken = tokensOf(wire[i]), takenFor(wire[i], PLAN)
        TestRunner:assertTrue(taken >= tokens * 1.05 and taken <= tokens * 1.2,
            "request " .. i .. " is " .. tokens .. " and was taken for " .. taken)
        TestRunner:assertTrue(wire[i].body.max_tokens >= 1500, "room for the thinking and the answer")
    end
    TestRunner:assertEqual(wire[4].body.tool_choice, "auto")
    TestRunner:assertEqual(wire[5].body.tools, nil, "the next would not fit: the answer is asked for")
    for page = 1, 4 do
        TestRunner:assertTrue(has(dump(wire[5].body.messages), "On page " .. page .. " a letter"), "with page " .. page)
    end
    TestRunner:assertTrue(atThreeBytes(wire[5]) > PLAN - RateLimits.MARGIN - RateLimits.FLOOR,
        "the premise: at three bytes a part of that would have stayed behind")
end)

TestRunner:test("a lookup that would leave the answer too little room is not made", function()
    -- (the fourth would fit into 7,500 tokens, with some 1,200 left for the thinking and the answer)
    local run = askOnPlan(7500, pageReader(truly))
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 3)
    TestRunner:assertTrue(wire[4].body.max_tokens >= 1500, "and the answer has it: " .. wire[4].body.max_tokens)
end)

TestRunner:test("a count of a part of the request is none: three bytes a token, as with no count", function()
    askOnPlan(PLAN, pageReader())
    local without = {}
    for i, request in ipairs(wire) do without[i] = request.body.max_tokens end
    askOnPlan(PLAN, pageReader(function() return 7 end))
    TestRunner:assertEqual(#wire, #without)
    for i, request in ipairs(wire) do TestRunner:assertEqual(request.body.max_tokens, without[i], "request " .. i) end
end)

TestRunner:test("each count replaces the one before it", function()
    -- (what comes later is in a script that takes three times the tokens)
    local run = askOnPlan(PLAN, pageReader(function(_request, tokens) return #wire == 1 and tokens or tokens * 3 end))
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 2, "the third would be too much")
    TestRunner:assertEqual(wire[3].body.tools, nil)
    TestRunner:assertTrue(tokensOf(wire[3]) * 3 + wire[3].body.max_tokens <= PLAN, "of what was found goes along what fits")
    TestRunner:assertTrue(wire[3].body.max_tokens >= 1200, "(the words around it take a little of the answer's room)")
end)

TestRunner:test("refused although it was reckoned to fit: the small request goes by three bytes again", function()
    local function tooLarge(request, _tokens, nth)
        if nth ~= 3 then return nil end
        -- (its text alone is more than the plan: the router has nothing smaller to send)
        return refused(413, "Request too large for model on tokens per minute (TPM): Limit 8000, Requested "
            .. (9000 + request.body.max_tokens) .. ", please reduce your message size and try again.")
    end
    local run = askOnPlan(PLAN, pageReader(function(_request, tokens) return math.ceil(tokens * 0.8) end, tooLarge))
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 4)
    TestRunner:assertTrue(wire[3].body.tools ~= nil and wire[4].body.tools == nil)
    TestRunner:assertEqual(wire[4].cfg._prompt_tokens, nil)
    TestRunner:assertEqual(takenFor(wire[4], PLAN), atThreeBytes(wire[4]))
end)

TestRunner:test("its minute is used up: the same request again, still reckoned by the count", function()
    local run = askOnPlan(PLAN, pageReader(truly, function(_request, _tokens, nth) return nth == 4 and LIMITED or nil end))
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(run.found.book_tools.lookups, 4)
    TestRunner:assertEqual(#wire, 6)
    TestRunner:assertEqual(planBoxes(), 1)
    TestRunner:assertEqual(dump(wire[5].body), dump(wire[4].body))
end)

TestRunner:test("a failure that is not about its size ends the answer, as before", function()
    local run = askOnPlan(PLAN, pageReader(truly, function(_request, _tokens, nth)
        return nth == 4 and refused(401, "Invalid API key") or nil
    end))
    TestRunner:assertEqual(#wire, 4, "nothing goes out after it")
    TestRunner:assertTrue(has(run.err, "Invalid API key"), run.err)
end)

TestRunner:test("Claude states apart what it kept: all of it is the request's size", function()
    local reads = 0
    local function reader(request)
        if not request.body.tools or #wire > 3 then return { { claude({ claudeSays("Daisy.") }, "end_turn") } } end
        reads = reads + 1
        local tokens = tokensOf(request)
        local usage = '"input_tokens":' .. 50 .. ',"cache_creation_input_tokens":' .. math.floor(tokens / 4)
            .. ',"cache_read_input_tokens":' .. (tokens - 50 - math.floor(tokens / 4))
        return { { (claude({ claudeAsks("t" .. reads, "letter") }, "tool_use"):gsub('"input_tokens":5', usage)) } }
    end
    local to = { provider = "anthropic", model = "claude-sonnet-5-6" }
    askOnPlan(20000, reader, to)
    TestRunner:assertEqual(#wire, 4)
    for i = 2, 4 do
        local tokens, taken = tokensOf(wire[i]), takenFor(wire[i], 20000)
        TestRunner:assertTrue(taken >= tokens and taken <= tokens * 1.3,
            "request " .. i .. " is " .. tokens .. " and was taken for " .. taken)
    end
end)

TestRunner:test("in two steps: each lookup and the request for the answer go by the count too", function()
    local run = askOnPlan(PLAN, pageReader(truly), { model = "deepseek-pro", features = { tool_lookup_effort = "quick" }, short = true })
    TestRunner:assertEqual(run.err, nil)
    TestRunner:assertEqual(run.answer, "Daisy.")
    TestRunner:assertEqual(#wire, 3)
    TestRunner:assertFalse(wire[1].streamed)
    for i = 2, 3 do
        local tokens, taken = tokensOf(wire[i]), takenFor(wire[i], PLAN)
        TestRunner:assertTrue(taken >= tokens and taken <= tokens * 1.3,
            "request " .. i .. " is " .. tokens .. " and was taken for " .. taken)
    end
end)

-- ------------------------------------------------------------------
print("\n  [the reader's place]")
-- ------------------------------------------------------------------

TestRunner:test("Reading position on Never: what can be read ends at it, and no page says where", function()
    openText({ "Alice saw the white rabbit.", "Daisy wrote a letter.", "The garden.", "The letter was a lie." })
    ui.toc = { toc = { { title = "The rabbit", page = 1, depth = 1 }, { title = "The letter", page = 2, depth = 1 },
        { title = "The end", page = 4, depth = 1 } } }
    local function sent(features)
        features.spoiler_free_chat = true
        local run = ask({ { { asks("letter") } }, { { words("Daisy.") .. ENDS } } }, { features = features })
        H.advance(20)
        TestRunner:assertEqual(run.answer, "Daisy.")
        return dump(wire[2].body.messages)
    end
    local told, kept = sent({}), sent({ enable_basic_stats = false })
    openText(TWO_PAGES)
    ui.toc = nil
    TestRunner:assertTrue(has(told, "Daisy wrote a letter") and has(kept, "Daisy wrote a letter"), kept)
    TestRunner:assertTrue(has(told, "- The letter (pp. 2-2, continues past the reader's position)"), told)
    TestRunner:assertTrue(has(kept, "- The rabbit (pp. 1-1)") and has(kept, "- The letter (from p. 2, continues past what you may read)"), kept)
    TestRunner:assertTrue(has(told, "Current page: 2 of 4") and has(told, "pages 1-2 of 4 only"), told)
    TestRunner:assertTrue(has(told, '\\"end_page\\":2') or has(told, '"end_page":2'), told)
    TestRunner:assertFalse(has(kept, "of 4") or has(kept, "Current page") or has(kept, 'end_page'), kept)
    TestRunner:assertTrue(has(kept, "up to the place the reader has reached"), kept)
    TestRunner:assertFalse(has(kept, "was a lie"), "what comes after it stays out")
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
DocSettings.resolve = real_resolve
for _idx, provider in ipairs(HANDLERS) do
    require("koassistant.api." .. provider).query = real_query[provider] or nil
end
BackgroundTasks._reset()
ModelOverrides._setUserForTests(nil)
ModelOverrides._setDerivedForTests(nil)
H.restore()

TestRunner:summary()
return TestRunner.failed == 0
