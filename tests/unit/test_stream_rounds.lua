-- An answer that looks things up in the open text (B1073) is several requests and ONE streaming
-- window: a request that ends with a lookup leaves the window standing, the next one goes on in it.
-- This file drives the real window (StreamHandler:showStreamDialog) over one scripted pipe per
-- request, on a clock of its own, with a small runner in place of the plugin's: it notes what each
-- request answered, says one line per lookup and sends the next request.
--
-- Run: lua tests/unit/test_stream_rounds.lua  (or lua tests/run_tests.lua --unit)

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
print("  Unit Tests: one window over several requests (B1073)")
print(string.rep("=", 50))

local H = require("scripted_streams").install()
local StreamHandler = require("koassistant.request.stream_handler")
local StreamTurn = require("koassistant.api.stream_turn")
local ResponseParser = require("koassistant.api.response_parser")
local ChatStream = require("chat_stream")
local json = require("json")
local MARK = ResponseParser.TEXT_SEARCH_MARKER

local advance, words, thinks, asks, ENDS, LONG = H.advance, H.words, H.thinks, H.asks, H.ENDS, H.LONG
local PASSAGE = LONG:match("^(.-)%s*$")   -- (as it stands on the screen over a search's lines)

--- An answer that takes these requests, one script each. `opts.hold` = the runner waits after a
--- lookup until the test calls run.ask() (the time a search takes). `opts.settings` = more of the
--- window's settings.
local function newRun(rounds, opts)
    opts = opts or {}
    H.start(rounds)
    local run = { got = {}, lookups = {}, answered_now = 0 }
    local settings = { provider_name = "p", model = "m", poll_interval_ms = 125, display_interval_ms = 100,
        stop_keeps = true, answer_now = true, lookups = run.lookups }
    for key, value in pairs(opts.settings or {}) do settings[key] = value end
    function run.ask()
        local at = run.lookups.window and run.lookups.window.handler
        run.handler = at or StreamHandler:new{}
        run.handler:showStreamDialog(function() end, "p", "m", settings, function(ok, answer, err, reasoning, web, usage)
            run.got[#run.got + 1] = { ok = ok, answer = answer, err = err, reasoning = reasoning, web = web, usage = usage }
            if type(answer) == "table" and answer._tool_calls and not opts.hold then
                run.lookups.window.lookedUp("Looked for no. " .. #run.got)
                run.ask()
            end
        end)
    end
    run.lookups.stopped = function(ok, answer, err) run.stopped = { ok = ok, answer = answer, err = err } end
    run.lookups.answerNow = function() run.answered_now = run.answered_now + 1 end
    run.press, run.text = H.press, H.text
    --- Until the n-th request has answered, and what followed it is drawn
    function run.till(n)
        while #run.got < n do
            assert(H.now < 100, "it never came")
            advance(0.05)
        end
        advance(0.3)
    end
    run.ask()
    return run
end

local function has(text, piece) return text:find(piece, 1, true) ~= nil end

-- ------------------------------------------------------------------
print("\n  [rounds]")
-- ------------------------------------------------------------------

TestRunner:test("a lookup, then the answer: one window, and only the words come out", function()
    local run = newRun({ { { asks("letter") } }, { { words("She wrote it."), after = 2 }, { ENDS, after = 3 } } })
    advance(1.5)
    TestRunner:assertEqual(#run.got, 1, "the lookup is handed on")
    TestRunner:assertEqual(run.got[1].ok, true)
    TestRunner:assertEqual(run.got[1].answer.calls[1].name, "search_text")
    TestRunner:assertEqual(run.got[1].answer.calls[1].args.queries[1], "letter")
    TestRunner:assertEqual(run.got[1].usage.input_tokens, 7, "what that request took")
    TestRunner:assertEqual(#H.shown, 1)
    TestRunner:assertEqual(#H.closed, 0, "the window stands")
    TestRunner:assertTrue(has(run.text(), "Searching the text:"), run.text())
    TestRunner:assertTrue(has(run.text(), "• Looked for no. 1"), run.text())
    advance(1.6)
    TestRunner:assertTrue(has(run.text(), "She wrote it."), run.text())
    TestRunner:assertFalse(has(run.text(), "Searching the text"), "the answer's words take the lookups away")
    advance(20)
    TestRunner:assertEqual(#run.got, 2)
    TestRunner:assertEqual(run.got[2].ok, true)
    TestRunner:assertEqual(run.got[2].answer, "She wrote it.")
    TestRunner:assertEqual(#H.shown, 1, "one window from first to last")
    TestRunner:assertEqual(#H.closed, 1)
    TestRunner:assertEqual(run.lookups.window, nil)
    TestRunner:assertTrue(H.pipes[1].closed and H.pipes[2].closed, "both children collected, each by its own pipe")
end)

TestRunner:test("three lookups: a line for each, and the thinking of all of them", function()
    local run = newRun({
        { { thinks("Who?") .. asks("keeper") } },
        { { thinks("Where?") .. asks("lamp"), after = 1 } },
        { { thinks("Then?") .. asks("storm"), after = 1 } },
        { { words("At night."), after = 1 }, { ENDS, after = 1 } },
    })
    run.till(3)
    for i = 1, 3 do TestRunner:assertTrue(has(run.text(), "• Looked for no. " .. i), run.text()) end
    advance(20)
    TestRunner:assertEqual(run.got[4].answer, "At night.")
    TestRunner:assertEqual(run.got[4].reasoning, "Who?\n\nWhere?\n\nThen?")
    TestRunner:assertEqual(#H.shown, 1)
end)

TestRunner:test("words before a lookup: a passage stays above the search's lines, then its mark, a filler goes", function()
    local run = newRun({
        { { words(LONG) .. asks("letter") } },
        { { words("One moment.") .. asks("keeper"), after = 1 } },
        { { words("So it was hers."), after = 1 }, { ENDS, after = 3 } },
    })
    run.till(1)
    TestRunner:assertTrue(has(run.text(), PASSAGE), run.text())
    TestRunner:assertTrue(has(run.text(), "• Looked for no. 1"), run.text())
    TestRunner:assertFalse(has(run.text(), MARK), "the search's own lines say it: " .. run.text())
    run.till(2)
    TestRunner:assertFalse(has(run.text(), "One moment."), "the filler is gone")
    TestRunner:assertTrue(has(run.text(), "• Looked for no. 2"), run.text())
    TestRunner:assertFalse(has(run.text(), MARK), run.text())
    advance(1.5)
    TestRunner:assertTrue(has(run.text(), LONG .. "\n\n" .. MARK .. "\n\nSo it was hers."), run.text())
    advance(20)
    TestRunner:assertEqual(run.got[3].answer, LONG .. "\n\n" .. MARK .. "\n\nSo it was hers.")
end)

TestRunner:test("the title's dots move while a search takes its time", function()
    local run = newRun({ { { asks("letter") } }, { { words("Yes.") .. ENDS } } }, { hold = true })
    advance(2)
    local before = H.window.title_bar.moves or 0
    advance(5)
    TestRunner:assertTrue((H.window.title_bar.moves or 0) > before + 5, "nothing stands still between two requests")
    TestRunner:assertTrue(has(run.text(), "Searching the text…"), run.text())
    run.ask()
    advance(20)
    TestRunner:assertEqual(run.got[2].answer, "Yes.")
end)

TestRunner:test("the wire count is held from the first request to the end of the answer", function()
    local run = newRun({ { { asks("letter") } }, { { words("Yes.") .. ENDS } } }, { hold = true })
    advance(2)
    TestRunner:assertEqual(_G.KOAssistantStreaming, true, "between two requests")
    run.ask()
    advance(20)
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil)
end)

-- KOReader's own decoder hands a null over as a function
local function withItsNulls(fn)
    local decode = json.decode
    json.decode = function(text) return decode(text, 1, function() end) end
    local ok, err = pcall(fn)
    json.decode = decode
    if not ok then error(err, 0) end
end
-- A value in one line, its names in order
local function flat(value)
    if type(value) ~= "table" then return type(value) == "function" and "null" or tostring(value) end
    local parts = {}
    for name, inner in pairs(value) do parts[#parts + 1] = tostring(name) .. "=" .. flat(inner) end
    table.sort(parts)
    return "{" .. table.concat(parts, " ") .. "}"
end

TestRunner:test("Test Model reads a stream as this window does: each shape a lookup was seen to come in", function()
    local asked = { content = "I look it up.", reasoning_content = "Who is she? And where?", tool_calls = {
        { id = "call_1", type = "function", ["function"] = { name = "search_text", arguments = '{"queries":["the letter","Élan"]}' } },
        { id = "call_2", type = "function", ["function"] = { name = "toc", arguments = "{}" } },
    } }
    withItsNulls(function()
        for shape in pairs(ChatStream.SHAPES) do
            for line_end, body in pairs({ ["\n"] = ChatStream.of(asked, "tool_calls", shape),
                    ["\r\n"] = ChatStream.of(asked, "tool_calls", shape):gsub("\n", "\r\n") }) do
                local name = shape .. (line_end == "\n" and "" or ", lines that end in \\r\\n")
                local run = newRun({ { { body } }, { { words("Yes.") .. ENDS } } })
                run.till(1)
                local here, there = run.got[1].answer, StreamTurn.read(body):asks()
                TestRunner:assertEqual(type(here), "table", name .. ": the window hands it on")
                TestRunner:assertEqual(flat(there), flat(here), name)
                TestRunner:assertEqual(there.calls[1].name .. "(" .. there.calls[1].args.queries[2] .. ")", "search_text(Élan)", name)
                TestRunner:assertEqual(there.calls[2].name, "toc", name)
                advance(20)
            end
        end
    end)
end)

TestRunner:test("...and what a stream says went wrong, in each of its forms", function()
    withItsNulls(function()
        for body, said in pairs({
            ['data: {"error":{"message":"No such tool","type":"invalid_request_error"}}\n\n'] = "No such tool",
            ['data: {"error":{"message":null,"type":"overloaded_error"}}\n\n'] = "overloaded_error",
            ['data: {"error":"No such tool"}\n\n'] = "No such tool",
            ['event: error\ndata: {"type":"error","code":"server_error","message":null}\n\n'] = "server_error",
            ['data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}\n\n'] = "Overloaded",
            ['data: {"type":"response.failed","response":{"error":{"code":"x","message":"It failed"}}}\n\n'] = "It failed",
            ['{"error":"model not found"}\n'] = "model not found",
        }) do
            local run = newRun({ { { body } } })
            run.till(1)
            TestRunner:assertEqual(run.got[1].ok, false, body)
            TestRunner:assertTrue(has(run.got[1].err, said), body .. ": " .. tostring(run.got[1].err))
            local turn, err = StreamTurn.read(body)
            TestRunner:assertTrue(has(err or "", said), body .. " read whole: " .. tostring(err))
            TestRunner:assertEqual(turn:asks(), nil)
        end
        -- a null is none: this ended the app, which asked a function for its message
        local body = 'data: {"error":null,"choices":[{"index":0,"delta":{"content":"She wrote it."},"finish_reason":null}]}\n\n'
            .. 'data: {"error":null,"choices":null,"candidates":null,"message":null,"delta":null,"usage":null}\n\n' .. ENDS
        local run = newRun({ { { body } } })
        run.till(1)
        TestRunner:assertEqual(run.got[1].ok, true, tostring(run.got[1].err))
        TestRunner:assertEqual(run.got[1].answer, "She wrote it.")
        local turn, err = StreamTurn.read(body)
        TestRunner:assertEqual(err, nil)
        TestRunner:assertEqual(turn:whole().choices[1].message.content, "She wrote it.")
        -- (Ollama's lines, and a body without a line's end)
        run = newRun({ { { '{"error":null,"message":{"role":"assistant","content":"Yes."},"done":false}\n{"done":true,"error":null}\n' } } })
        run.till(1)
        TestRunner:assertEqual(run.got[1].answer, "Yes.")
        run = newRun({ { { '{"error":null,"detail":null}' } } })
        run.till(1)
        TestRunner:assertEqual(run.got[1].ok, false, "nothing in it is an answer")
    end)
end)

TestRunner:test("Ollama's lines: a lookup, then the answer", function()
    local run = newRun({
        { { '{"model":"m","message":{"role":"assistant","content":"","tool_calls":[{"function":{"name":"toc","arguments":{}}}]},"done":false}\n'
            .. '{"model":"m","message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}\n' } },
        { { '{"model":"m","message":{"role":"assistant","content":"Four parts."},"done":false}\n'
            .. '{"model":"m","message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}\n' } },
    })
    advance(20)
    TestRunner:assertEqual(run.got[1].answer.calls[1].name, "toc")
    TestRunner:assertEqual(run.got[2].answer, "Four parts.")
    TestRunner:assertEqual(#H.shown, 1)
end)

TestRunner:test("a connection that breaks after the turn was finished takes no lookup away", function()
    local broken = asks("letter"):gsub("data: %[DONE%]\n\n", "") .. "\r\nX-NON-200-STATUS:Error: closed\n\n"
    local run = newRun({ { { broken } }, { { words("Yes.") .. ENDS } } })
    advance(20)
    TestRunner:assertEqual(#run.got, 2)
    TestRunner:assertEqual(run.got[2].answer, "Yes.")
end)

TestRunner:test("without lookups nothing changes: a call nobody offered ends the stream as before", function()
    local run = newRun({ { { asks("letter") } } }, { settings = { lookups = false } })
    advance(20)
    TestRunner:assertEqual(#run.got, 1)
    TestRunner:assertEqual(run.got[1].ok, false)
    TestRunner:assertEqual(#H.closed, 1)
end)

-- ------------------------------------------------------------------
print("\n  [the reader ends it]")
-- ------------------------------------------------------------------

TestRunner:test("Stop between two requests: the search has the word, and nothing goes on", function()
    local run = newRun({ { { asks("letter") } } }, { hold = true })
    advance(2)
    run.press("close")
    TestRunner:assertEqual(#H.closed, 1)
    TestRunner:assertEqual(run.stopped.ok, false)
    TestRunner:assertEqual(run.stopped.err, "Request cancelled by user.")
    TestRunner:assertEqual(run.lookups.window, nil, "no window to go on in")
    advance(20)
    TestRunner:assertEqual(#run.got, 1, "the request that is over is told nothing more")
end)

TestRunner:test("Stop between two requests keeps a passage that was written, and says so", function()
    local run = newRun({ { { words(LONG) .. asks("letter") } } }, { hold = true })
    advance(2)
    run.press("close")
    TestRunner:assertEqual(run.stopped.ok, true)
    TestRunner:assertEqual(run.stopped.answer, LONG:gsub("%s+$", "") .. ResponseParser.stoppedNotice())
end)

TestRunner:test("the title bar's X between two requests cancels, a passage or not", function()
    local run = newRun({ { { words(LONG) .. asks("letter") } } }, { hold = true })
    advance(2)
    H.window:onCloseDialog()
    TestRunner:assertEqual(run.stopped.ok, false)
    TestRunner:assertEqual(#H.closed, 1)
end)

TestRunner:test("Stop while a later request is on its way", function()
    local run = newRun({ { { asks("letter") } }, { stays = true, { words("She "), after = 1 } } })
    advance(4)
    TestRunner:assertTrue(has(run.text(), "She "), run.text())
    run.press("close")
    TestRunner:assertEqual(run.got[2].ok, true)
    TestRunner:assertEqual(run.got[2].answer, "She" .. ResponseParser.stoppedNotice())
    TestRunner:assertEqual(run.stopped, nil)
    TestRunner:assertTrue(H.pipes[2].killed)
end)

TestRunner:test("X in the half second after a lookup's request has ended is not lost", function()
    -- (the child has not ended: the window waits a moment for its last line)
    local run = newRun({ { stays = true, { asks("letter") } } })
    advance(0.3)
    TestRunner:assertEqual(#run.got, 0, "still waiting")
    H.window:onCloseDialog()
    TestRunner:assertEqual(run.got[1].ok, false)
    TestRunner:assertEqual(run.got[1].err, "Request cancelled by user.")
    advance(20)
    TestRunner:assertEqual(#run.got, 1)
    TestRunner:assertEqual(#H.closed, 1)
end)

TestRunner:test("Stop before the round is handed on: the runner hears of the stop alone", function()
    local run = newRun({ { { asks("letter") } } })
    -- (the window has just ended the request; the hand-over is the loop's next turn)
    while not run.lookups.window do
        H.tick()
    end
    TestRunner:assertEqual(#run.got, 0)
    run.press("close")
    advance(20)
    TestRunner:assertEqual(#run.got, 0)
    TestRunner:assertEqual(run.stopped.ok, false)
end)

TestRunner:test("Answer now: between two requests, and while one is on its way", function()
    local run = newRun({ { { asks("letter") } } }, { hold = true })
    advance(2)
    run.press("answer_now")
    TestRunner:assertEqual(run.answered_now, 1)
    TestRunner:assertEqual(run.stopped, nil, "it is no stop")
    TestRunner:assertEqual(#H.closed, 1)

    run = newRun({ { { asks("letter") } }, { stays = true } })
    advance(3)
    run.press("answer_now")
    TestRunner:assertTrue(run.handler.answer_now_requested, "the sender reads it")
    TestRunner:assertEqual(#run.got, 2)
    TestRunner:assertEqual(run.got[2].ok, false)
end)

TestRunner:test("Answer now is live through the lookups and grey while the answer is written", function()
    local run = newRun({ { { asks("letter") } }, { stays = true, { words("She wrote"), after = 2 } } })
    local button
    for _idx, entry in ipairs(H.window.buttons[1]) do if entry.id == "answer_now" then button = entry end end
    TestRunner:assertTrue(button.enabled_func())
    advance(1.5)
    TestRunner:assertEqual(#run.got, 1)
    TestRunner:assertTrue(button.enabled_func())
    advance(2)
    TestRunner:assertTrue(has(run.text(), "She wrote"), run.text())
    TestRunner:assertFalse(button.enabled_func())
end)

-- ------------------------------------------------------------------
print("\n  [a request that needs a new window]")
-- ------------------------------------------------------------------

TestRunner:test("a refused later request: told as a refusal, and the next window has what there was", function()
    local run = newRun({
        { { thinks("Who?") .. words(LONG) .. asks("letter") } },
        { { '{"error":{"message":"Too many tokens."}}\r\nX-NON-200-STATUS:Error 429: Too Many Requests\n\n', after = 1 } },
        { { words("So it was hers."), after = 1 }, { ENDS, after = 1 } },
    })
    advance(4)
    TestRunner:assertEqual(run.got[2].ok, false)
    TestRunner:assertTrue(has(run.got[2].err, "Too many tokens."), run.got[2].err)
    TestRunner:assertEqual(#H.closed, 1)
    run.ask()   -- (the router's own way: the same request again, mended)
    TestRunner:assertEqual(#H.shown, 2)
    TestRunner:assertTrue(has(run.text(), PASSAGE), "the passage: " .. run.text())
    TestRunner:assertTrue(has(run.text(), "• Looked for no. 1"), "the lookup: " .. run.text())
    advance(20)
    TestRunner:assertEqual(run.got[3].answer, LONG .. "\n\n" .. MARK .. "\n\nSo it was hers.")
    TestRunner:assertEqual(run.got[3].reasoning, "Who?")
end)

TestRunner:test("lines from before a passage are not shown again under it", function()
    local run = newRun({
        { { asks("letter") } },
        { { words(LONG) .. asks("keeper"), after = 1 } },
        { fails = true },
        { { words("Yes.") .. ENDS } },
    })
    advance(4)
    TestRunner:assertEqual(run.got[3].ok, false, "no child, no answer")
    TestRunner:assertEqual(#H.closed, 1)
    run.ask()
    TestRunner:assertFalse(has(run.text(), "Looked for no. 1"), run.text())
    TestRunner:assertTrue(has(run.text(), "Looked for no. 2"), run.text())
end)

-- ------------------------------------------------------------------
print("\n  [behind the page, and asleep]")
-- ------------------------------------------------------------------

--- A run that may leave its window. leave() = the Background button.
local function offerFor()
    local offer = { state = "open" }
    function offer:open() return self.state == "open" end
    function offer:away() return self.state == "away" end
    function offer:button(controls)
        self.controls = controls
        return { id = "background", text = "Background", callback = function() self.state = "away"; controls.close() end }
    end
    function offer:attach(controls) self.controls = controls end
    return offer
end

TestRunner:test("Background between two requests: the answer goes on without a window", function()
    local offer = offerFor()
    local run = newRun({ { { asks("letter") } }, { { words("Yes.") .. ENDS } } },
        { hold = true, settings = { background = offer } })
    advance(2)
    run.press("background")
    TestRunner:assertEqual(#H.closed, 1)
    local drawn = H.window._input_widget.drawn
    run.lookups.window.lookedUp("Looked for it")
    run.ask()
    advance(20)
    TestRunner:assertEqual(run.got[2].answer, "Yes.")
    TestRunner:assertEqual(#H.shown, 1, "no second window")
    TestRunner:assertEqual(#H.closed, 1)
    TestRunner:assertEqual(H.window._input_widget.drawn, drawn, "and nothing drawn into the one that left")
end)

TestRunner:test("asleep between two requests: the next one waits, asleep in one: it is dropped", function()
    local offer = offerFor()
    local run = newRun({ { { asks("letter") } } }, { hold = true, settings = { background = offer } })
    advance(2)
    run.press("background")
    TestRunner:assertEqual(offer.controls.sleep(), true)
    TestRunner:assertEqual(run.lookups.asleep, true)
    TestRunner:assertEqual(run.lookups.window, nil)
    TestRunner:assertEqual(run.stopped, nil, "nobody is told")
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil)

    offer = offerFor()
    run = newRun({ { { asks("letter") } }, { stays = true } }, { settings = { background = offer } })
    advance(3)
    run.press("background")
    TestRunner:assertEqual(offer.controls.sleep(), true)
    TestRunner:assertEqual(run.lookups.asleep, nil, "the request itself is sent again")
    TestRunner:assertEqual(#run.got, 1)
    TestRunner:assertTrue(H.pipes[2].killed)
end)

TestRunner:test("close() takes the window away without a word, and leaves nobody asleep", function()
    local run = newRun({ { { asks("letter") } } }, { hold = true })
    advance(2)
    run.lookups.window.close()
    TestRunner:assertEqual(#H.closed, 1)
    TestRunner:assertEqual(run.lookups.window, nil)
    TestRunner:assertEqual(run.lookups.asleep, nil)
    TestRunner:assertEqual(run.stopped, nil)
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil)
end)

H.restore()

TestRunner:summary()
return TestRunner.failed == 0
