-- The streaming consumer must learn the plan's per-minute allowance from the
-- pipe marker the forked fetch child writes -- on BOTH transports.
--
-- koassistant/api/base.lua writes RateLimits.PROTOCOL_MARKER BEFORE the body on
-- the macOS raw-SSL path and AFTER the body on the http.request path that every
-- device uses. koassistant/request/stream_handler.lua's line loop returns out of the whole poll
-- callback at "data: [DONE]" (and at the SSE/NDJSON error branches), so on the
-- device transport the marker lands in partial_data and the session memo stays
-- empty -- the #106 protection never arms before the first refusal.
--
-- This file drives the REAL loop (StreamHandler:showStreamDialog) over a
-- recorded pipe buffer, with a replay ffi/ffi-util in place of the subprocess.
-- Byte layout verified 2026-09-04 against a real forked child talking to
-- tests/tools/tpm_stub_server.py: a 200 SSE stream ends
-- "data: [DONE]\n\n\r\nX-KOA-RATELIMIT:...\n\n", and a streamed 413 arrives as
-- "<json error body>\r\nX-KOA-RATELIMIT:...\n\n\r\nX-NON-200-STATUS:...\n\n".
--
-- Run: lua tests/unit/test_stream_ratelimit_marker.lua  (or lua tests/run_tests.lua --unit)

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
end
setupPaths()
require("mock_koreader")

local TestRunner = { passed = 0, failed = 0 }
function TestRunner:suite(name) print(string.format("\n  [%s]", name)) end
function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then self.passed = self.passed + 1; print("    ok   " .. name)
    else self.failed = self.failed + 1; print("    FAIL " .. name); print("      " .. tostring(err)) end
end
function TestRunner:assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "assert",
            tostring(expected), tostring(actual)), 2)
    end
end
function TestRunner:assertTrue(v, msg) if not v then error(msg or "expected truthy", 2) end end

-- ------------------------------------------------------------------
-- Replay transport: everything showStreamDialog touches, restored at the end
-- so the shared-process unit harness (tests/run_tests.lua loadfile()s every
-- file into ONE Lua state) sees its own mocks again.
-- ------------------------------------------------------------------
local SAVED_KEYS = {
    "ffi", "ffi/util", "ui/uimanager", "device",
    "ui/widget/inputtext", "ui/widget/inputdialog", "koassistant.request.stream_handler",
}
local saved = {}
for _idx, k in ipairs(SAVED_KEYS) do saved[k] = package.loaded[k] end

-- A scripted pipe: an ordered list of { text, delay } segments. `delay` is how
-- many further poll ticks must pass before that segment becomes readable, so a
-- fixture can model a marker that the child writes AFTER the parent has already
-- seen "data: [DONE]" (the real ordering on a slow provider).
local pipe = { segs = {}, idx = 1, pos = 1, tick = 0, ready_at = 0 }
local held = ""   -- the "buffer" ffi.string reads back

local function pipeReady()
    local seg = pipe.segs[pipe.idx]
    if not seg then return nil end
    if pipe.tick < pipe.ready_at then return nil end
    return seg
end
local function pipeAvailable()
    local seg = pipeReady()
    if not seg then return 0 end
    return #seg.text - pipe.pos + 1
end
local function pipeExhausted()
    return pipe.idx > #pipe.segs
end

package.loaded["ffi"] = {
    os = "Linux",
    C = {
        close = function() end,
        strerror = function() return "replay" end,
        read = function(_fd, _ptr, size)
            local seg = pipeReady()
            if not seg then return pipeExhausted() and 0 or -1 end
            held = seg.text:sub(pipe.pos, pipe.pos + size - 1)
            pipe.pos = pipe.pos + #held
            if pipe.pos > #seg.text then
                pipe.idx = pipe.idx + 1
                pipe.pos = 1
                local nxt = pipe.segs[pipe.idx]
                pipe.ready_at = pipe.tick + ((nxt and nxt.delay) or 0)
            end
            return #held
        end,
    },
    errno = function() return 0 end,
    string = function(_buf, n) return held:sub(1, n) end,
    new = function() return {} end,
    cast = function(_ctype, b) return b end,
    typeof = function() return function() end end,
    cdef = function() end,
}

local real_ffiutil = saved["ffi/util"]
package.loaded["ffi/util"] = setmetatable({
    runInSubProcess = function() return 4242, 7 end,
    terminateSubProcess = function() end,
    isSubProcessDone = function() return pipeExhausted() end,
    getNonBlockingReadSize = function() pipe.tick = pipe.tick + 1; return pipeAvailable() end,
    readAllFromFD = function() return "" end,
    writeToFD = function() end,
}, { __index = real_ffiutil })   -- keeps template() and friends

local queue = {}
package.loaded["ui/uimanager"] = {
    show = function() end, close = function() end, setDirty = function() end,
    -- Faithful to KOReader: scheduleIn returns NOTHING (frontend/ui/uimanager.lua),
    -- and unschedule takes the action. A stub that returned a handle hid a
    -- device-only double finish (a cancel during the drain).
    scheduleIn = function(_self, _sec, fn) queue[#queue + 1] = fn end,
    unschedule = function(_self, fn)
        for i, f in ipairs(queue) do if f == fn then table.remove(queue, i); break end end
    end,
}

package.loaded["device"] = {
    screen = {
        getWidth = function() return 800 end,
        getHeight = function() return 600 end,
        scaleBySize = function(_self, n) return n end,
        getDPI = function() return 160 end,
    },
    isTouchDevice = function() return false end,
    hasKeys = function() return false end,
    hasDPad = function() return false end,
}

local function widgetClass(name)
    local C = { _stub = name }
    function C:new(o) o = o or {}; setmetatable(o, { __index = self }); return o end
    function C:extend(o) o = o or {}; setmetatable(o, { __index = self }); return o end
    return C
end
local InputTextStub = widgetClass("inputtext")
function InputTextStub:setText() end
function InputTextStub:addChars() end
function InputTextStub:scrollToBottom() end
function InputTextStub:resyncPos() end   -- a window that does not follow keeps the reader's place each tick (the default, B752)
function InputTextStub:scrollUp() end
function InputTextStub:scrollDown() end
function InputTextStub:initTextBox() end
function InputTextStub:onCloseWidget() end
package.loaded["ui/widget/inputtext"] = InputTextStub

local InputDialogStub = widgetClass("inputdialog")
local last_dialog  -- the stream dialog the handler built last (its close callback = Cancel)
function InputDialogStub:new(o)
    o = o or {}
    setmetatable(o, { __index = self })
    o._input_widget = (o.inputtext_class or InputTextStub):new{ parent = o, width = 500, height = 400 }
    -- KOReader's Widget:new calls init; the stub classes do not (InputTextStub has none)
    if o._input_widget.init then o._input_widget:init() end
    -- setTitle is KOReader's TitleBar:setTitle: the title's moving dots go through it
    o.title_bar = { init = function() end,
        setTitle = function(bar, title) bar.titles = bar.titles or {}; bar.titles[#bar.titles + 1] = title end }
    last_dialog = o
    return o
end
package.loaded["ui/widget/inputdialog"] = InputDialogStub

package.loaded["koassistant.request.stream_handler"] = nil
local StreamHandler = require("koassistant.request.stream_handler")
local RL = require("koassistant.request.rate_limits")

-- ------------------------------------------------------------------
-- Fixtures. The marker line is produced by the module that writes it on the
-- wire, so a format change can never make this test pass by accident.
-- ------------------------------------------------------------------
local HEADERS = {
    ["x-ratelimit-limit-tokens"] = "8000",
    ["x-ratelimit-remaining-tokens"] = "3900",
    ["x-ratelimit-reset-tokens"] = "1m0s",
}
local MARKER = RL.encodeMarker(HEADERS)         -- "\r\nX-KOA-RATELIMIT:...\n\n"
local NON200 = "\r\nX-NON-200-STATUS:Error 413: Content Too Large\n\n"

local SSE_BODY =
    'data: {"choices":[{"index":0,"delta":{"content":"ok"},"finish_reason":null}]}\n\n' ..
    'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}],' ..
    '"usage":{"prompt_tokens":4,"completion_tokens":1,"total_tokens":5}}\n\n' ..
    'data: [DONE]\n\n'

local REFUSAL_BODY = '{"error": {"message": "Request too large for model `openai/gpt-oss-20b` in ' ..
    'organization `org_01kx` service tier `on_demand` on tokens per minute (TPM): Limit 8000, ' ..
    'Requested 32979, please reduce your message size and try again.", "type": "tokens", ' ..
    '"code": "rate_limit_exceeded"}}'

--- Drive the real streaming loop over one recorded pipe buffer.
--- @return boolean ok, string|nil content, string|nil err, number polls,
---   boolean completed, string|nil reasoning, table|boolean|nil web (the web
---   search slot: nil, true, or its queries and sources)
local function runStream(segments, extra_settings)
    RL._reset()
    if type(segments) == "string" then segments = { { text = segments, delay = 0 } } end
    pipe.segs, pipe.idx, pipe.pos, pipe.tick, pipe.ready_at, held = segments, 1, 1, 0, 0, ""
    queue = {}
    local out = {}
    -- 125 ms: the drain grace is max(4 polls, 0.5 s / interval), so this keeps
    -- the bound at 4 polls; the replay never sleeps, so it costs nothing.
    local settings = { provider_name = "groq", model = "openai/gpt-oss-20b",
        poll_interval_ms = 125, display_interval_ms = 1, prompt_chars = 100 }
    for k, v in pairs(extra_settings or {}) do settings[k] = v end
    StreamHandler:new{}:showStreamDialog(
        function() end, "groq", "openai/gpt-oss-20b", settings,
        function(ok, content, err, reasoning, web)
            -- pipe.tick counts pipe polls; snapshot it AT completion so the
            -- post-finish subprocess collection (cleanup's 5 s task) is not counted
            out = { ok = ok, content = content, err = err, polls = pipe.tick,
                reasoning = reasoning, web = web }
        end)
    local guard = 0
    while #queue > 0 and guard < 200 do
        guard = guard + 1
        table.remove(queue, 1)()
    end
    return out.ok, out.content, out.err, out.polls, (out.ok ~= nil or out.err ~= nil),
        out.reasoning, out.web
end

local function learned()
    local k = RL.known("groq", "openai/gpt-oss-20b")
    return k and k.limit_tokens or nil
end

TestRunner:suite("pipe marker reaches the session memo on both transports")

-- Control: the macOS raw-SSL order (marker written BEFORE the body).
-- This one passes today; it proves the harness really drives the marker branch.
TestRunner:test("macOS order (marker first): the allowance is learned", function()
    local ok, content = runStream(MARKER .. SSE_BODY)
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "ok", "answer text intact")
    TestRunner:assertEqual(learned(), 8000, "memo learned the plan")
end)

-- The device transport. Regression guard for the shape B4 fixed: "data: [DONE]"
-- returns out of the whole poll callback before the marker branch is ever reached,
-- so without endStream()'s drain the memo stays empty.
TestRunner:test("device order (marker after [DONE]): the allowance is learned", function()
    local ok, content = runStream(SSE_BODY .. MARKER)
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "ok", "answer text intact")
    TestRunner:assertEqual(learned(), 8000, "memo learned the plan")
end)

-- A streamed refusal carries its own headers. Same shape one branch over: the
-- SSE/NDJSON error branches return out of the poll callback too, so a streamed 413
-- taught the session nothing before the drain.
TestRunner:test("streamed 413: the refusal's own headers are learned", function()
    local ok, _content, err = runStream(REFUSAL_BODY .. MARKER .. NON200)
    TestRunner:assertTrue(not ok, "reported as a failure")
    TestRunner:assertTrue(type(err) == "string" and err:find("Limit 8000", 1, true) ~= nil,
        "the provider's own wording reached the caller")
    TestRunner:assertEqual(learned(), 8000, "memo learned the plan")
end)

-- The marker is protocol, never prose (F27). An empty stream leaves it in
-- partial_data, which finishStream reports as "No response received. Raw: ...";
-- harvestMarkers has to STRIP it, not merely read it.
TestRunner:test("the marker never reaches a user-facing string", function()
    local _ok, _content, err = runStream("data: [DONE]\n\n" .. MARKER)
    TestRunner:assertTrue(type(err) ~= "string" or err:find(RL.PROTOCOL_MARKER, 1, true) == nil,
        "marker text leaked into the error message: " .. tostring(err))
end)

-- A tail scan of partial_data is not enough. On a real provider the last body
-- chunk can reach the parent one poll before http.request returns in the child, so
-- the marker is not merely unscanned, it has not arrived yet. This fixture releases
-- it one tick after [DONE]; only a fix that keeps reading before finishStream tears
-- the descriptor down can pass it.
TestRunner:test("late marker (arrives a poll after [DONE]) is still learned", function()
    local ok = runStream({ { text = SSE_BODY, delay = 0 }, { text = MARKER, delay = 1 } })
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(learned(), 8000, "memo learned the plan")
end)

-- ------------------------------------------------------------------
-- Round 3 (critique G9): the drain has to be BOUNDED and CHEAP as well as
-- correct. These four cases fence the mechanism in from the other side.
-- ------------------------------------------------------------------

-- Two polls late, still inside the grace. A device's last body chunk can reach
-- the parent before the child has returned from http.request and encoded the
-- headers; one tick is the optimistic case.
TestRunner:test("marker two polls after [DONE] is still learned", function()
    local ok = runStream({ { text = SSE_BODY, delay = 0 }, { text = MARKER, delay = 2 } })
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(learned(), 8000, "memo learned the plan")
end)

-- A streamed refusal whose headers trail by a poll: the NDJSON error branch
-- must drain too, or a 413 teaches the session nothing on the device transport.
TestRunner:test("late marker after a streamed 413 is learned", function()
    local ok, _c, err = runStream({ { text = REFUSAL_BODY, delay = 0 },
                                   { text = MARKER .. NON200, delay = 1 } })
    TestRunner:assertTrue(not ok, "reported as a failure")
    TestRunner:assertTrue(type(err) == "string" and err:find("Limit 8000", 1, true) ~= nil,
        "the provider's own wording still reached the caller")
    TestRunner:assertEqual(learned(), 8000, "memo learned the plan")
end)

-- A provider that sends no mapped rate-limit header at all (Anthropic, Gemini).
-- The drain must end on the child's exit and must not change the answer.
TestRunner:test("no marker at all: the answer is unchanged and the drain ends", function()
    local ok, content, _e, polls, called = runStream(SSE_BODY)
    TestRunner:assertTrue(called, "on_complete fired")
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "ok", "answer text intact")
    TestRunner:assertEqual(learned(), nil, "nothing invented when no header was sent")
    TestRunner:assertTrue(polls <= 6, "the drain is bounded, cost " .. tostring(polls) .. " polls")
end)

-- The pathological case: the child neither writes a marker nor exits. The drain
-- must give up on its own bound instead of holding the reader's answer.
--- Drive a stream whose marker never arrives and tap Cancel once a drain tick is
--- pending. Returns what on_complete saw and how often it fired.
local function cancelDuringDrain()
    RL._reset()
    pipe.segs, pipe.idx, pipe.pos, pipe.tick, pipe.ready_at, held =
        { { text = SSE_BODY, delay = 0 }, { text = MARKER, delay = 1000000 } }, 1, 1, 0, 0, ""
    queue = {}
    local completions, seen = 0, {}
    StreamHandler:new{}:showStreamDialog(
        function() end, "groq", "openai/gpt-oss-20b",
        { provider_name = "groq", model = "openai/gpt-oss-20b",
          poll_interval_ms = 125, display_interval_ms = 1, prompt_chars = 100 },
        function(ok, content, err) completions = completions + 1; seen = { ok = ok, content = content, err = err } end)
    local guard, cancelled = 0, false
    while #queue > 0 and guard < 200 do
        guard = guard + 1
        table.remove(queue, 1)()
        -- The body (segment 1) has been consumed and a drain tick is pending:
        -- the reader taps Cancel now.
        if not cancelled and pipe.idx > 1 and #queue > 0 then
            cancelled = true
            last_dialog.title_bar.close_callback()
        end
    end
    return cancelled, completions, seen
end

TestRunner:test("a cancel during the drain finishes the stream exactly once", function()
    local cancelled, completions = cancelDuringDrain()
    TestRunner:assertTrue(cancelled, "the cancel happened while a drain tick was pending")
    -- The loop above pumped up to 200 tasks after the cancel (cleanup's own
    -- subprocess-collection task re-arms itself while the child lives), so a
    -- surviving drain tick would have finished the stream a second time.
    TestRunner:assertEqual(completions, 1, "on_complete fired once")
    TestRunner:assertTrue(#queue <= 1, "only cleanup's collection task remains")
end)

-- Re-audit 2026-09-04: Stop / X during the grace used to report a COMPLETE
-- answer as "Request cancelled by user." The stream had already reached
-- [DONE]; the tap only ends the wait for the marker.
TestRunner:test("a cancel during the drain keeps the complete answer", function()
    local cancelled, _completions, seen = cancelDuringDrain()
    TestRunner:assertTrue(cancelled, "the cancel happened while a drain tick was pending")
    TestRunner:assertTrue(seen.ok, "reported as a success, not a cancel: " .. tostring(seen.err))
    TestRunner:assertEqual(seen.content, "ok", "the complete answer is delivered")
end)

-- The marker prefix is protocol only at a line start (the child writes
-- "\r\n<prefix>...\n\n"). A model quoting the prefix mid-line is content, on
-- both the SSE line loop and the drain's buffer scan.
TestRunner:test("the marker prefix quoted mid-line stays content", function()
    local quoting = 'data: {"choices":[{"index":0,"delta":{"content":"see ' .. RL.PROTOCOL_MARKER ..
        ' in logs"},"finish_reason":null}]}\n\n' .. 'data: [DONE]\n\n'
    local ok, content = runStream(quoting .. MARKER)
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "see " .. RL.PROTOCOL_MARKER .. " in logs", "the quoted prefix is kept")
    TestRunner:assertEqual(learned(), 8000, "the real marker after [DONE] is still learned")
end)

-- A marker cut off without its newline when the child exits can never complete:
-- it is dropped undecoded and never reaches the "No response received. Raw:" text.
TestRunner:test("a half marker at teardown never reaches the Raw fallback", function()
    local half = "data: [DONE]\n\n\r\n" .. RL.PROTOCOL_MARKER .. "limit_tok"
    local _ok, _content, err = runStream(half)
    TestRunner:assertTrue(type(err) ~= "string" or err:find(RL.PROTOCOL_MARKER, 1, true) == nil,
        "marker prefix leaked: " .. tostring(err))
    TestRunner:assertTrue(type(err) ~= "string" or err:find("limit_tok", 1, true) == nil,
        "half marker body leaked: " .. tostring(err))
    TestRunner:assertEqual(learned(), nil, "a truncated number is never recorded")
end)

-- The grace ends the moment the marker arrives: a late marker costs fewer polls
-- than a child that never writes one.
TestRunner:test("the drain ends early on the marker", function()
    local _o1, _c1, _e1, polls_late = runStream({ { text = SSE_BODY, delay = 0 }, { text = MARKER, delay = 1 } })
    local _o2, _c2, _e2, polls_never = runStream({ { text = SSE_BODY, delay = 0 }, { text = MARKER, delay = 1000000 } })
    TestRunner:assertEqual(learned(), nil, "control: nothing learned when the marker never comes")
    TestRunner:assertTrue(polls_late < polls_never,
        "late marker " .. tostring(polls_late) .. " polls vs never " .. tostring(polls_never))
end)

TestRunner:test("a child that never exits cannot hold the answer", function()
    local ok, content, _e, polls, called = runStream({
        { text = SSE_BODY, delay = 0 },
        { text = MARKER, delay = 1000000 },   -- never becomes readable
    })
    TestRunner:assertTrue(called, "on_complete fired anyway")
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "ok", "answer text intact")
    TestRunner:assertTrue(polls <= 15, "the grace is bounded, cost " .. tostring(polls) .. " polls")
end)

-- ------------------------------------------------------------------
-- Parity audit F057 (2026-09-04): SSE "id:" and "retry:" lines are protocol.
-- Qwen writes "id: N" per chunk; the loop used to buffer them as unrecognized
-- lines and the end-of-stream fold flushed them INTO the saved answer.
TestRunner:test("SSE id:/retry:/event: lines never reach the answer", function()
    local body =
        'event:message\nid: 0\nretry: 3000\n' ..
        'data: {"choices":[{"index":0,"delta":{"content":"ok"},"finish_reason":null}]}\n\n' ..
        'id: 1\n' ..
        'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n' ..
        'id:2\ndata: [DONE]\n\n'
    local ok, content = runStream(body)
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "ok", "answer text carries no id/retry lines")
end)

-- ------------------------------------------------------------------
-- 2026-10-19: the waiting animation and the think machine's leftovers
-- ------------------------------------------------------------------

--- Nothing arrives, the reader taps Stop. The waiting animation's tick used to
--- re-arm itself forever (its handle held scheduleIn's nil) and repaint the
--- closed dialog every 0.4 s until KOReader restarted.
local function cancelBeforeFirstToken()
    RL._reset()
    pipe.segs, pipe.idx, pipe.pos, pipe.tick, pipe.ready_at, held =
        { { text = SSE_BODY, delay = 1000000 } }, 1, 1, 0, 0, ""
    queue = {}
    local completions = 0
    StreamHandler:new{}:showStreamDialog(
        function() end, "groq", "openai/gpt-oss-20b",
        { provider_name = "groq", model = "openai/gpt-oss-20b",
          poll_interval_ms = 125, display_interval_ms = 1, prompt_chars = 100 },
        function() completions = completions + 1 end)
    for _ = 1, 10 do
        if #queue == 0 then break end
        table.remove(queue, 1)()
    end
    last_dialog.title_bar.close_callback()
    local paints = 0
    last_dialog._input_widget.setText = function() paints = paints + 1 end
    for _ = 1, 60 do
        if #queue == 0 then break end
        table.remove(queue, 1)()
    end
    return paints, completions, #queue
end

TestRunner:test("a Stop before the first token stops the waiting animation", function()
    local paints, completions, left = cancelBeforeFirstToken()
    TestRunner:assertEqual(completions, 1, "the stream finished once")
    TestRunner:assertEqual(paints, 0, "no repaint of the closed dialog after the Stop")
    TestRunner:assertTrue(left <= 1, "only cleanup's collection task remains, left " .. tostring(left))
end)

--- A chunk arrived and its throttled repaint is queued when the reader taps
--- Stop: the tick used to hold scheduleIn's nil as its handle, so finishStream
--- could not unschedule it and it painted the closed dialog once more
--- (the sweep of 2026-11-06).
TestRunner:test("a Stop with a repaint queued paints nothing after it", function()
    RL._reset()
    local CHUNK = 'data: {"choices":[{"index":0,"delta":{"content":"partial answer"},"finish_reason":null}]}\n\n'
    pipe.segs, pipe.idx, pipe.pos, pipe.tick, pipe.ready_at, held =
        { { text = CHUNK, delay = 0 }, { text = SSE_BODY, delay = 1000000 } }, 1, 1, 0, 0, ""
    queue = {}
    local completions = 0
    StreamHandler:new{}:showStreamDialog(function() end, "groq", "openai/gpt-oss-20b",
        { provider_name = "groq", model = "openai/gpt-oss-20b",
          poll_interval_ms = 125, display_interval_ms = 1, prompt_chars = 100 },
        function() completions = completions + 1 end)
    local guard = 0
    while #queue > 0 and pipe.idx == 1 and guard < 50 do
        guard = guard + 1
        table.remove(queue, 1)()
    end
    TestRunner:assertTrue(#queue >= 1, "the chunk's repaint is queued")
    last_dialog.title_bar.close_callback()
    local paints = 0
    last_dialog._input_widget.setText = function() paints = paints + 1 end
    for _ = 1, 60 do
        if #queue == 0 then break end
        table.remove(queue, 1)()
    end
    TestRunner:assertEqual(completions, 1, "the stream finished once")
    TestRunner:assertEqual(paints, 0, "no repaint of the closed dialog after the Stop")
end)

-- The think machine engages on a LEADING <think> only; a block that starts
-- mid-text streamed as answer text and was saved that way (the non-stream
-- path removed it wherever it was).
TestRunner:test("a <think> block that starts mid-text is split off at the stream end", function()
    local body = 'data: {"choices":[{"index":0,"delta":{"content":"Sure. <think>deep thought</think> The answer."},"finish_reason":null}]}\n\n'
        .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n' .. 'data: [DONE]\n\n'
    local ok, content = runStream(body)
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertTrue(type(content) == "string" and content:find("<think>", 1, true) == nil,
        "no think tag in the answer: " .. tostring(content))
    TestRunner:assertTrue(content:find("The answer.", 1, true) ~= nil, "the answer kept: " .. tostring(content))
    TestRunner:assertTrue(content:find("deep thought", 1, true) == nil, "the reasoning left the answer")
end)

-- Markdown while streaming (B562): the dialog's input widget is the Markdown
-- view, which renders the chunks through the viewer's pipeline and the stream
-- completes as before; a hidden stream keeps the plain widget.
TestRunner:test("Markdown while streaming: the rendered view takes the chunks, the stream completes", function()
    local saved_fc = package.loaded["ui/widget/container/framecontainer"].getSize
    package.loaded["ui/widget/container/framecontainer"].getSize = function() return { w = 500, h = 400 } end
    -- the first chunk alone, then the rest four polls later: the repaint tick
    -- between them renders the chunk (the tick pending at the finish is dropped
    -- with the dialog, as for the plain widget)
    local first = 'data: {"choices":[{"index":0,"delta":{"content":"# Title\\n\\n"},"finish_reason":null}]}\n\n'
    local rest = 'data: {"choices":[{"index":0,"delta":{"content":"A **bold** line"},"finish_reason":null}]}\n\n'
        .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n' .. 'data: [DONE]\n\n'
    local ok, content = runStream({ { text = first, delay = 0 }, { text = rest, delay = 4 } },
        { stream_markdown = true, features = { render_math = true }, text_align = "auto" })
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "# Title\n\nA **bold** line", "answer text intact")
    local iw = last_dialog._input_widget
    TestRunner:assertTrue(iw and iw.markdown_stream == true, "the Markdown view is the dialog's widget")
    TestRunner:assertTrue((iw.renders or 0) >= 2, "rendered the waiting text and the chunk: " .. tostring(iw.renders))
    -- the unit mock's markdown renderer is not luamd: the chunk reached the HTML view
    TestRunner:assertTrue(type(iw.scroll_w) == "table" and type(iw.scroll_w.html_body) == "string"
        and iw.scroll_w.html_body:find("Title", 1, true) ~= nil, "the chunk reached the HTML view: " .. tostring(iw.scroll_w and iw.scroll_w.html_body))
    TestRunner:assertEqual(last_dialog.koa_stream.text_align, "auto", "the render options ride the dialog")
    ok = runStream(first .. rest, { stream_markdown = true, hidden_streaming = true })
    TestRunner:assertTrue(ok, "a hidden stream completes")
    TestRunner:assertTrue(not last_dialog._input_widget.markdown_stream, "a hidden stream keeps the plain widget")
    package.loaded["ui/widget/container/framecontainer"].getSize = saved_fc
end)

-- Audit 2026-11-12: an emoji a provider writes as an escape pair
-- (\uD83D\uDD0D) leaves KOReader's JSON decoder as two three-byte halves,
-- invalid UTF-8 that drew as six replacement characters and was saved so.
-- The decoder of this suite joins pairs by itself, so the halves are fed as
-- the bytes KOReader's decoder produces.
TestRunner:test("an emoji that arrives as two surrogate halves is joined, in one piece or split across two", function()
    local HI, LO, EMOJI = "\237\160\189", "\237\180\141", "\240\159\148\141"
    local function event(text)
        return 'data: {"choices":[{"delta":{"content":"' .. text .. '"},"finish_reason":null}]}\n\n'
    end
    local done = 'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n'
    local ok, content = runStream(event("look " .. HI .. LO .. " here") .. done)
    TestRunner:assertTrue(ok, "the stream completes")
    TestRunner:assertEqual(content, "look " .. EMOJI .. " here", "both halves in one piece: one character")
    local ok2, content2 = runStream(event("look " .. HI) .. event(LO .. " here") .. done)
    TestRunner:assertTrue(ok2, "the split stream completes")
    TestRunner:assertEqual(content2, "look " .. EMOJI .. " here", "the halves in two pieces: joined at the end")
    local ok3, content3 = runStream(event("plain text, caf\195\169 and \228\184\173") .. done)
    TestRunner:assertTrue(ok3 and content3 == "plain text, caf\195\169 and \228\184\173", "other text is untouched")
end)

-- ------------------------------------------------------------------
RL._reset()
package.loaded["koassistant.request.stream_handler"] = nil
-- A refused request on the transport every device uses: the provider's body
-- comes BEFORE the status line (seen in the real app, 2026-11-12). A one-line
-- body (Anthropic, DeepSeek, OpenRouter) starts with "{" and was taken as an
-- NDJSON error event: its message alone was reported, without the HTTP status
-- and the error's own code. An indented body (Gemini, OpenAI) lost its first
-- line, a lone "{", and with it the code, which the account-limit tip reads.
local STATUS_401 = "\r\nX-NON-200-STATUS:Error 401: Unauthorized\n\n"
local ONE_LINE_401 = '{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}'

TestRunner:test("a refused request's one-line body keeps its status and its error type", function()
    local ok, _c, err = runStream(ONE_LINE_401 .. STATUS_401)
    TestRunner:assertTrue(not ok, "reported as a failure")
    TestRunner:assertTrue(type(err) == "string" and err:find("^HTTP 401: invalid x%-api%-key") ~= nil,
        "the status leads the provider's sentence: " .. tostring(err))
    TestRunner:assertTrue(err:find("authentication_error", 1, true) ~= nil, "the error's type rides with it: " .. err)
    ok, _c, err = runStream({ { text = ONE_LINE_401, delay = 0 }, { text = STATUS_401, delay = 1 } })
    TestRunner:assertTrue(not ok and type(err) == "string" and err:find("^HTTP 401: ") ~= nil,
        "also when the status line trails by a poll: " .. tostring(err))
    ok, _c, err = runStream({ { text = ONE_LINE_401 .. MARKER, delay = 0 }, { text = STATUS_401, delay = 1 } })
    TestRunner:assertTrue(not ok and type(err) == "string" and err:find("^HTTP 401: ") ~= nil,
        "and when the allowance marker came a poll before it: " .. tostring(err))
end)

TestRunner:test("an indented error body keeps the provider's code, so an empty account is not read as a rate limit", function()
    local body = '{\n  "error": {\n    "message": "You exceeded your current quota, please check your plan and billing details.",\n'
        .. '    "type": "insufficient_quota",\n    "param": null,\n    "code": "insufficient_quota"\n  }\n}\n'
    local ok, _c, err = runStream(body .. "\r\nX-NON-200-STATUS:Error 429: Too Many Requests\n\n")
    TestRunner:assertTrue(not ok, "reported as a failure")
    TestRunner:assertTrue(type(err) == "string" and err:find("^HTTP 429: You exceeded your current quota") ~= nil,
        "the status and the provider's sentence: " .. tostring(err))
    TestRunner:assertTrue(err:find("insufficient_quota", 1, true) ~= nil, "the code is there: " .. err)
    TestRunner:assertTrue(require("koassistant.request.model_constraints").isBillingWall(err),
        "and the account-limit tip recognises its case")
end)

TestRunner:test("an error event in a stream that was answered 200 is still its message alone", function()
    -- Ollama's mid-stream error: no status line follows
    local ok, _c, err = runStream('{"error":"model requires more system memory"}\n')
    TestRunner:assertTrue(not ok, "reported as a failure")
    TestRunner:assertEqual(err, "model requires more system memory", "the message, as before")
end)

TestRunner:suite("the stream window in the chat window's frame (B696)")

-- A dialog as InputDialog builds one, as far as the frame builder reads it:
-- what it adds around its text is `chrome`, whatever the text's height
local function fakeDialogs(chrome)
    local made = {}
    return made, function(text_height)
        local bar = { title_multilines = true, bottom_v_padding = 0, cleared = 0, order = {} }
        function bar:clear() self.cleared = self.cleared + 1; self.order[#self.order + 1] = "clear" end
        function bar:init() self.order[#self.order + 1] = "init" end
        local d = { text_height = text_height, title_bar = bar,
            vgroup = { resetLayout = function(g) g.reset = true end },
            dialog_frame = { getSize = function() return { w = 100, h = text_height + chrome } end },
            free = function(dlg) dlg.freed = true end }
        made[#made + 1] = d
        return d
    end
end

TestRunner:test("what a dialog adds around its text is measured: a window built on a wrong guess is built once more", function()
    local build = StreamHandler._buildInChatFrame
    local border = require("ui/size").border.window
    local made, make = fakeDialogs(231)     -- not the guess (120 and the border twice)
    local close = function() end
    local d = build(make, 1000, "test-kind-a", close)
    TestRunner:assertEqual(#made, 2, "the first on the guess, the second at the measure")
    TestRunner:assertTrue(made[1].freed == true and d == made[2], "the first one is freed, the second returned")
    TestRunner:assertEqual(d.dialog_frame:getSize().h, 1000 + 2 * border, "the chat window's frame: its height and its border")
    -- the title bar as the chat window's, laid out again KOReader's way
    local bar = d.title_bar
    TestRunner:assertEqual(bar.close_callback, close, "the close button")
    TestRunner:assertEqual(bar.title_multilines, false, "one line, as the chat window's title")
    TestRunner:assertEqual(bar.bottom_v_padding, nil, "the bar's own space under its line (InputDialog gives it none)")
    TestRunner:assertEqual(bar.title_face, require("koassistant.ui.chatgptviewer").title_face, "the chat window's face")
    TestRunner:assertEqual(table.concat(bar.order, " "), "clear init", "cleared first: the first layout's title and line would stay underneath")
    TestRunner:assertTrue(d.vgroup.reset == true, "and the dialog measures its bar again")
    -- the next window of that kind is exact at once
    local made2, make2 = fakeDialogs(231)
    local d2 = build(make2, 800, "test-kind-a", close)
    TestRunner:assertEqual(#made2, 1, "built once")
    TestRunner:assertEqual(d2.dialog_frame:getSize().h, 800 + 2 * border)
end)

TestRunner:test("a right guess builds once; a dialog with no frame to measure is left as built", function()
    local build = StreamHandler._buildInChatFrame
    local border = require("ui/size").border.window
    local made, make = fakeDialogs(120 + 2 * border)    -- the guess exactly
    local d = build(make, 1000, "test-kind-b", function() end)
    TestRunner:assertEqual(#made, 1)
    TestRunner:assertEqual(d.dialog_frame:getSize().h, 1000 + 2 * border)
    local bare = build(function(th) return { text_height = th, title_bar = { init = function() end } } end,
        1000, "test-kind-c", function() end)
    TestRunner:assertEqual(bare.text_height, 1000 - 120, "the guess, as before")
end)

TestRunner:test("both stream windows are built through it, at their sources", function()
    local root = debug.getinfo(1, "S").source:match("@?(.*)"):match("(.+)/tests/unit/[^/]+$") or "."
    local f = assert(io.open(root .. "/koassistant/request/stream_handler.lua", "r"))
    local src = f:read("*a")
    f:close()
    local _a, dialogs = src:gsub("InputDialog:new{", "")
    local _b, framed = src:gsub("buildInChatFrame%(function%(text_height%)%s*return InputDialog:new{", "")
    TestRunner:assertEqual(dialogs, 2, "the lookup status window and the stream window")
    TestRunner:assertEqual(framed, dialogs, "each inside the frame builder")
    local _c, own = src:gsub("\n%s+buttons = ownRows%(", "")
    TestRunner:assertEqual(own, dialogs, "each build with button rows of its own (the builder may build twice)")
    local _d, handed = src:gsub("\n%s+buttons = ", "")
    TestRunner:assertEqual(handed, own, "and no window hands the builder its rows themselves")
    TestRunner:assertTrue(not src:find("title_bar:init()", 1, true), "no title bar is laid out again without the clear")
end)

TestRunner:test("the status window: the Background button beside Stop only where the caller offers it (B930)", function()
    local heard = {}
    local function ids(dialog)
        local out = {}
        for _idx, b in ipairs(dialog.buttons[1]) do out[#out + 1] = b.id end
        return table.concat(out, ",")
    end
    local function button(dialog, id)
        for _idx, b in ipairs(dialog.buttons[1]) do
            if b.id == id then return b end
        end
        error("no button " .. id)
    end
    -- the picture's window
    StreamHandler.showToolStatusDialog({
        settings = { large_stream_dialog = false },
        on_stop = function() heard[#heard + 1] = "stop" end,
        on_background = function() heard[#heard + 1] = "background" end,
        background_kind = "picture",
    })
    local picture = last_dialog
    TestRunner:assertEqual(ids(picture), "close,background",
        "Stop keeps the id KOReader's InputDialog closes with; Background has its own")
    TestRunner:assertEqual(button(picture, "background").text, "Background", "the word on it")
    TestRunner:assertEqual(type(button(picture, "background").hold_callback), "function",
        "a long-press shows how the reader is told")
    button(picture, "background").callback()
    TestRunner:assertEqual(table.concat(heard, ","), "background")
    picture.title_bar.close_callback()
    TestRunner:assertEqual(table.concat(heard, ","), "background,stop", "the window's close is Stop, as before")
    -- the book tools' window: as before
    StreamHandler.showToolStatusDialog({
        settings = { large_stream_dialog = false },
        on_stop = function() end, on_skip = function() end,
    })
    TestRunner:assertEqual(ids(last_dialog), "close,skip_lookups", "no Background where it is not offered")
end)

TestRunner:test("a window built twice shows its scroll arrows once: each build has rows of its own", function()
    -- KOReader's InputDialog appends its scroll buttons to the first row it is
    -- handed (InputDialog:_addScrollButtons: `row = self.buttons[1]`), the
    -- caller's own table. The first status or stream window after a start is
    -- built twice (the measure), and showed four arrows, two of them dead.
    local real_new = InputDialogStub.new
    local built = {}
    InputDialogStub.new = function(class, o)
        local d = real_new(class, o)
        if d.add_scroll_buttons then
            local row = d.buttons[1]
            row[#row + 1] = { text = "△", id = "up" }
            row[#row + 1] = { text = "▽", id = "down" }
        end
        -- a chrome that is not the builder's guess: the window is built once more
        d.dialog_frame = { getSize = function() return { w = 100, h = d.text_height + 231 } end }
        d.free = function() end
        built[#built + 1] = d
        return d
    end
    -- a fresh copy of the module: its measure of a window's chrome is empty,
    -- as after a start, and this test's measure stays out of the other tests
    local loaded = package.loaded["koassistant.request.stream_handler"]
    package.loaded["koassistant.request.stream_handler"] = nil
    local ok, err = pcall(function()
        local Fresh = require("koassistant.request.stream_handler")
        local handle = Fresh.showToolStatusDialog({ settings = {}, initial_text = "Looking up", on_stop = function() end,
            on_skip = function() end })
        TestRunner:assertEqual(#built, 2, "built twice: on the guess, then at the measure")
        local ids = {}
        for _i, b in ipairs(built[2].buttons[1]) do ids[#ids + 1] = b.id end
        TestRunner:assertEqual(table.concat(ids, ","), "close,skip_lookups,up,down", "the shown window: one pair of arrows")
        TestRunner:assertTrue(built[1].buttons[1] ~= built[2].buttons[1], "the two builds do not share a row")
        handle.close()
        -- the next window is built once, and has its pair too
        built = {}
        local again = Fresh.showToolStatusDialog({ settings = {}, initial_text = "Looking up", on_stop = function() end })
        TestRunner:assertEqual(#built, 1, "the measure serves the next window")
        ids = {}
        for _i, b in ipairs(built[1].buttons[1]) do ids[#ids + 1] = b.id end
        TestRunner:assertEqual(table.concat(ids, ","), "close,up,down")
        again.close()
    end)
    InputDialogStub.new = real_new
    package.loaded["koassistant.request.stream_handler"] = loaded
    if not ok then error(err, 0) end
end)

TestRunner:suite("a stream that pauses after its first words shows the waiting dots (B709, #126)")

-- Some Android e-readers sleep about 5 s after the last screen update, and a
-- stream redraws only while words come: a pause (a web search, a slow
-- provider) waited for the next tap. The dots after the text are display only.
local function chunk(text)
    return 'data: {"choices":[{"index":0,"delta":{"content":"' .. text .. '"},"finish_reason":null}]}\n\n'
end
local FINISH = 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n'

--- The texts the stream window showed during one replay
local function shownDuring(segments)
    local shown = {}
    local saved_set = InputTextStub.setText
    InputTextStub.setText = function(_self, text) shown[#shown + 1] = text end
    local ok, content = runStream(segments)
    InputTextStub.setText = saved_set
    return shown, ok, content
end

local function withDots(text, shown)
    for _idx, t in ipairs(shown) do
        for _f, frame in ipairs(require("koassistant.ui.waiting").FRAMES) do
            if t == text .. "\n\n" .. frame then return true end
        end
    end
    return false
end

TestRunner:test("a pause shows the dots after the text, the next words take them away, the answer has none", function()
    local shown, ok, content = shownDuring({ { text = chunk("First words."), delay = 0 },
        { text = chunk(" More words."), delay = 12 }, { text = FINISH, delay = 1 } })
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "First words. More words.", "the answer carries no dots")
    TestRunner:assertTrue(withDots("First words.", shown),
        "the dots showed after the text while nothing came: " .. table.concat(shown, " | "))
    local plain = false
    for _idx, t in ipairs(shown) do
        if t == "First words. More words." then plain = true end
    end
    TestRunner:assertTrue(plain, "the next words showed without them: " .. table.concat(shown, " | "))
end)

TestRunner:test("words that keep coming show no dots", function()
    local segments = {}
    for i = 1, 6 do segments[i] = { text = chunk("w" .. i .. " "), delay = i == 1 and 0 or 1 } end
    segments[7] = { text = FINISH, delay = 1 }
    local shown, ok = shownDuring(segments)
    TestRunner:assertTrue(ok, "stream completed")
    for _idx, t in ipairs(shown) do
        TestRunner:assertTrue(not t:find("\n\n%.+$"), "no dots while words come: " .. t)
    end
end)

TestRunner:test("before the first words the waiting dots stand alone; the pause dots need words first", function()
    local shown = shownDuring({ { text = chunk("Late."), delay = 10 }, { text = FINISH, delay = 1 } })
    TestRunner:assertEqual(shown[1], ".", "the window opens on the waiting dots")
    for _idx, t in ipairs(shown) do
        TestRunner:assertTrue(not t:find("^\n\n"), "no pause dots before any word: " .. t)
    end
end)

-- A window that does not follow (the default) shows a page that stands still
-- while the answer grows under it, and the pause dots stand after the text,
-- off that page. The title's dots are the one thing that moves whatever the
-- page shows: from the first words to the end, at the waiting pace.
local function titlesDuring(segments, extra)
    local ok, content = runStream(segments, extra)
    return (last_dialog and last_dialog.title_bar.titles) or {}, ok, content
end

TestRunner:test("the title's dots move from the first words to the end", function()
    local titles, ok, content = titlesDuring({ { text = chunk("First words."), delay = 0 },
        { text = chunk(" More words."), delay = 12 }, { text = FINISH, delay = 1 } },
        { request_title = "Explain" })
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "First words. More words.", "the answer carries no dots")
    TestRunner:assertTrue(#titles >= 3, "the title was set at several ticks: " .. #titles)
    local frames, seen = {}, {}
    for _f, frame in ipairs(require("koassistant.ui.waiting").FRAMES) do frames["Explain " .. frame] = true end
    for _idx, t in ipairs(titles) do
        TestRunner:assertTrue(frames[t] == true, "a title is the request's title and one waiting frame: " .. t)
        seen[t] = true
    end
    local distinct = 0
    for _t in pairs(seen) do distinct = distinct + 1 end
    TestRunner:assertTrue(distinct >= 2, "the title changed: " .. table.concat(titles, " | "))
end)

TestRunner:test("the title stands still before the first words", function()
    -- While the window shows only its waiting dots, that line is what moves
    local saved_set = InputTextStub.setText
    local waiting_ticks, set_while_waiting = 0, 0
    InputTextStub.setText = function(_self, text)
        if text:find("^%.+$") then
            waiting_ticks = waiting_ticks + 1
            set_while_waiting = math.max(set_while_waiting, #((last_dialog and last_dialog.title_bar.titles) or {}))
        end
    end
    local titles = titlesDuring({ { text = chunk("Late."), delay = 10 }, { text = FINISH, delay = 6 } })
    InputTextStub.setText = saved_set
    TestRunner:assertTrue(waiting_ticks >= 2, "the waiting dots ticked: " .. waiting_ticks)
    TestRunner:assertEqual(set_while_waiting, 0, "no title was set while the window showed only its waiting dots")
    TestRunner:assertTrue(#titles >= 1, "and the dots moved once the words were there: " .. #titles)
    TestRunner:assertTrue(titles[1]:find("^AI is responding %.+$") ~= nil,
        "a request without a title keeps the window's own: " .. tostring(titles[1]))
end)

TestRunner:test("a hidden stream's title stands still: its own line moves", function()
    local titles, ok = titlesDuring({ { text = chunk("Question one."), delay = 0 },
        { text = chunk(" Question two."), delay = 8 }, { text = FINISH, delay = 1 } },
        { hidden_streaming = true })
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(#titles, 0, "no title was set: " .. table.concat(titles, " | "))
end)

-- ------------------------------------------------------------------
-- A Claude model whose summary comes only when its thinking is over (5.6): until
-- then its stream carries a running count, and that count is all there is to show.
-- The events are its live API's (2026-12-22), the words made up.
-- ------------------------------------------------------------------
TestRunner:suite("the running count of a model's thinking")

local function counted(tokens, summary)
    return 'data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"'
        .. (summary or "") .. '"' .. (tokens and ',"estimated_tokens":' .. tokens or "") .. '}  }\n\n'
end
local function said(text)
    return 'data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"' .. text .. '"} }\n\n'
end
local OPENED = 'data: {"type":"message_start","message":{"usage":{"input_tokens":4,"output_tokens":1}}}\n\n'
    .. 'data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}\n\n'
local CLOSED = 'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":400}}\n\n'
    .. 'data: {"type":"message_stop"}\n\n'

--- Whether a text shown was `before` and then the waiting line with this count
local function showedCount(shown, before, digits)
    for _idx, t in ipairs(shown) do
        for _f, frame in ipairs(require("koassistant.ui.waiting").FRAMES) do
            if t == before .. "Thinking: about " .. digits .. " tokens so far " .. frame then return true end
        end
    end
    return false
end

TestRunner:test("it stands before the waiting dots and grows; neither the answer nor its reasoning has it", function()
    local shown = {}
    local saved_set = InputTextStub.setText
    InputTextStub.setText = function(_self, text) shown[#shown + 1] = text end
    local ok, content, _err, _polls, _done, reasoning = runStream({
        { text = OPENED, delay = 0 }, { text = counted(50), delay = 4 }, { text = counted(900), delay = 6 },
        { text = counted(300), delay = 6 },
        { text = counted(nil, "Checking the clock.") .. counted(50) .. said("The clock is slow."), delay = 6 },
        { text = CLOSED, delay = 1 } })
    InputTextStub.setText = saved_set
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(shown[1], ".", "the dots alone before the first count")
    for _idx, digits in ipairs({ "50", "950", "1,250" }) do
        TestRunner:assertTrue(showedCount(shown, "", digits), digits .. ": " .. table.concat(shown, " | "))
    end
    TestRunner:assertEqual(content, "The clock is slow.", "the answer as sent")
    TestRunner:assertEqual(reasoning, "Checking the clock.", "the summary as sent, for Show Reasoning")
    TestRunner:assertTrue(not shown[#shown]:find("Thinking:", 1, true), "gone with the first words: " .. shown[#shown])
end)

TestRunner:test("with Console Debug on, its first event alone is written to the log", function()
    local events, counts = 0, 0
    local saved_print = print
    print = function(...)  -- luacheck: ignore
        local head, line = ...
        if head ~= "SSE event:" then return saved_print(...) end
        events = events + 1
        if tostring(line):find("estimated_tokens", 1, true) then counts = counts + 1 end
    end
    local ran, ok = pcall(runStream, { { text = OPENED, delay = 0 }, { text = counted(50), delay = 1 },
        { text = counted(900), delay = 1 }, { text = counted(300), delay = 1 }, { text = counted(200), delay = 1 },
        { text = counted(nil, "Checking the clock.") .. said("The clock is slow.") .. CLOSED, delay = 1 } }, { debug = true })
    print = saved_print  -- luacheck: ignore
    TestRunner:assertTrue(ran and ok, "stream completed: " .. tostring(ok))
    TestRunner:assertEqual(counts, 1, "one line, however long the model thinks")
    TestRunner:assertEqual(events, 4, "and the other events before the first words: the opening two, the summary")
end)

TestRunner:test("a model that thinks again after its first words: the count in the pause, dots alone where it does not", function()
    local shown, ok, content = shownDuring({
        { text = OPENED .. counted(100) .. said("First words."), delay = 0 },
        { text = counted(1100), delay = 12 }, { text = said(" More words."), delay = 12 },
        { text = CLOSED, delay = 12 } })
    TestRunner:assertTrue(ok, "stream completed")
    TestRunner:assertEqual(content, "First words. More words.", "the answer as sent")
    TestRunner:assertTrue(withDots("First words.", shown), "a pause with no thinking: " .. table.concat(shown, " | "))
    TestRunner:assertTrue(showedCount(shown, "First words.\n\n", "1,200"), "one with: " .. table.concat(shown, " | "))
    TestRunner:assertTrue(withDots("First words. More words.", shown), "and words after it bring the dots back alone")
end)

-- ------------------------------------------------------------------
-- A web search in a stream (B797, PR #128). Proof that a search ran (citations,
-- grounding data) gives the same marker as a search that starts. Arriving after
-- the answer's text it closed that text as "words before a search", and text
-- under 80 bytes was dropped as filler: DeepSeek sends its citations with the
-- closing chunk, and a recorded answer of seven characters came back as "No
-- response received from AI". The three DeepSeek streams are recordings
-- (tests/fixtures/streams/, cut); the OpenRouter and Gemini streams are made up
-- in those providers' shapes, since where their proof arrives is not on record:
-- the rule holds for both orders.
-- ------------------------------------------------------------------
local function fixture(name)
    local source = debug.getinfo(1, "S").source:match("@?(.*)")
    local tests_dir = (source:match("(.+)/[^/]+$") or "."):match("(.+)/[^/]+$") or "."
    local handle = assert(io.open(tests_dir .. "/fixtures/streams/" .. name, "rb"))
    local text = handle:read("*a")
    handle:close()
    return text
end

local function shownAndWeb(segments)
    local shown = {}
    local saved_set = InputTextStub.setText
    InputTextStub.setText = function(_self, text) shown[#shown + 1] = text end
    local ok, content, err, _polls, _done, reasoning, web = runStream(segments)
    InputTextStub.setText = saved_set
    return { ok = ok, content = content, err = err, reasoning = reasoning, web = web, shown = shown }
end

local function anyShown(shown, needle)
    for _idx, text in ipairs(shown) do
        if text:find(needle, 1, true) then return true end
    end
    return false
end

--- A recording as two pipe segments: up to the end of the event that holds
--- `needle`, then the rest some polls later (the search ran in between).
local function pausedAfter(text, needle)
    local at = assert(text:find(needle, 1, true), "the recording holds " .. needle)
    local cut = select(2, text:find("\n\n", at, true))
    return { { text = text:sub(1, cut), delay = 0 }, { text = text:sub(cut + 1), delay = 6 } }
end

TestRunner:suite("a web search in a stream: proof of a search that comes last loses no text")

TestRunner:test("DeepSeek, recorded: an answer of seven characters with its citations last is kept", function()
    local r = shownAndWeb(pausedAfter(fixture("deepseek_web_quick.sse"), '"call_started"'))
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, "394,530", "the whole answer")
    TestRunner:assertEqual(type(r.web), "table", "the search's record reached the caller")
    TestRunner:assertEqual(#r.web.queries, 2, "both queries, once each")
    TestRunner:assertTrue(#r.web.sources >= 3, "the results kept in the recording: " .. #r.web.sources)
    TestRunner:assertTrue(anyShown(r.shown, "Iceland population 2025"),
        "the search line named what was searched while it ran")
    for _idx, text in ipairs(r.shown) do
        TestRunner:assertTrue(not (text:find("394,530", 1, true) and text:find("Searching the web", 1, true)),
            "no search line under the finished answer: " .. text)
    end
end)

TestRunner:test("DeepSeek, recorded: a sentence with a citation keeps every word and gets no marker", function()
    local r = shownAndWeb(fixture("deepseek_web_plain.sse"))
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content,
        "According to Statistics Iceland, the population of Iceland was 389,450 at the end of the fourth quarter of 2024.",
        "the answer as sent")
    TestRunner:assertEqual(type(r.web), "table", "the search's record")
    TestRunner:assertEqual(#r.web.queries, 2, "both queries")
end)

TestRunner:test("DeepSeek, recorded: a deep thinking search gives the thinking, the answer and the opened page", function()
    local r = shownAndWeb(fixture("deepseek_web_deep.sse"))
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertTrue(r.content:find("^As of 1 January 2025") ~= nil and r.content:find("389,444", 1, true) ~= nil,
        "the answer: " .. tostring(r.content))
    TestRunner:assertTrue(type(r.reasoning) == "string" and #r.reasoning > 100, "the thinking of every step")
    TestRunner:assertEqual(#r.web.queries, 2, "the two searches' queries")
    local page = false
    for _idx, source in ipairs(r.web.sources) do
        if source.url:find("population-in-the-end-of-fourth-quarter", 1, true) then page = true end
    end
    TestRunner:assertTrue(page, "the page the search opened is a source")
end)

-- The two other providers, recorded the same day, each asked for a short
-- answer that names its source. Gemini sends its search data on the closing
-- chunk, after the answer, beside an empty text part; OpenRouter (a Claude
-- model, the provider's own search) sends a citation on a chunk of its own in
-- the middle of the answer, before the sentence it belongs to. Read as a search
-- that starts, the first lost an answer under 80 bytes ("The model produced
-- only reasoning and no answer text") and the second dropped the sentence
-- before the citation.
TestRunner:test("Gemini, recorded: search data on the closing chunk keeps an answer of 41 bytes", function()
    -- Gemini ends its lines with CR LF; the fixture is stored with LF.
    local r = shownAndWeb((fixture("gemini_web_cited.sse"):gsub("\n", "\r\n")))
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, "397,710, according to Statistics Iceland.", "the whole answer")
    TestRunner:assertTrue(type(r.reasoning) == "string" and #r.reasoning > 100, "the thoughts, apart from the answer")
    TestRunner:assertEqual(type(r.web), "table", "the search's record reached the caller")
    TestRunner:assertTrue(r.web.queries[1]:find("third quarter of 2026", 1, true) ~= nil, "the query")
    TestRunner:assertEqual(r.web.sources[1].title, "statice.is", "the source")
    TestRunner:assertTrue(not anyShown(r.shown, "Searching the web"), "no search line under the finished answer")
end)

TestRunner:test("OpenRouter, recorded: a citation between two sentences keeps both, with no marker between", function()
    local r = shownAndWeb(fixture("openrouter_web_cited.sse"))
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content,
        "Worldometer estimates about 404,906 people, though other sites differ. "
        .. "The current population of Iceland is 404,906 as of Monday, November 16, 2026, "
        .. "based on Worldometer's elaboration of the latest United Nations data.",
        "both sentences, as sent")
    TestRunner:assertTrue(type(r.web) == "table"
        and r.web.sources[1].url == "https://www.worldometers.info/world-population/iceland-population/",
        "a search was used, its source kept")
    TestRunner:assertTrue(not anyShown(r.shown, "Searching the web"), "no search line in the middle of the answer")
end)

local CITATION = '"annotations":[{"type":"url_citation","url_citation":{"url":"https://o.example/a","title":"A"}}]'
local CITED_ALONE = 'data: {"choices":[{"index":0,"delta":{"content":"",' .. CITATION .. '},"finish_reason":null}]}\n\n'

TestRunner:test("citations after a short answer (OpenRouter's shape) keep the answer", function()
    local r = shownAndWeb(chunk("Yes, it is.") .. CITED_ALONE .. FINISH)
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, "Yes, it is.", "the answer")
    TestRunner:assertTrue(type(r.web) == "table" and r.web.sources[1].url == "https://o.example/a",
        "a search was used, its source kept")
    TestRunner:assertTrue(not anyShown(r.shown, "Searching the web"), "no search line after the answer")
end)

TestRunner:test("citations before the answer still show the search line, then the answer", function()
    local r = shownAndWeb({ { text = CITED_ALONE, delay = 0 }, { text = chunk("Yes, it is."), delay = 6 },
        { text = FINISH, delay = 1 } })
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, "Yes, it is.", "the answer")
    TestRunner:assertTrue(r.web ~= nil, "a search was used")
    TestRunner:assertTrue(anyShown(r.shown, "Searching the web"), "the search line showed until the text came")
end)

TestRunner:test("a citation on a chunk that carries text loses neither", function()
    local r = shownAndWeb(chunk("Yes, ")
        .. 'data: {"choices":[{"index":0,"delta":{"content":"it is.",' .. CITATION .. '},"finish_reason":null}]}\n\n'
        .. FINISH)
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, "Yes, it is.", "the chunk's text is part of the answer")
    TestRunner:assertTrue(r.web ~= nil, "and a search was used")
end)

local function gemini(text, grounding)
    return 'data: {"candidates":[{"content":{"parts":[{"text":"' .. text .. '"}],"role":"model"}'
        .. (grounding and ',"finishReason":"STOP","groundingMetadata":{"webSearchQueries":["q"],'
            .. '"groundingChunks":[{"web":{"uri":"https://g.example/a","title":"G"}}]}' or "")
        .. '}]}\n\n'
end

TestRunner:test("grounding data after a short answer (Gemini's shape) keeps the answer", function()
    local r = shownAndWeb(gemini("Yes, it is.") .. gemini("", true))
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, "Yes, it is.", "the answer")
    TestRunner:assertTrue(type(r.web) == "table" and r.web.queries[1] == "q", "a search was used, its query kept")
    TestRunner:assertTrue(not anyShown(r.shown, "Searching the web"), "no search line after the answer")
end)

TestRunner:test("grounding data before the answer still shows the search line", function()
    local r = shownAndWeb({ { text = gemini("", true), delay = 0 }, { text = gemini("Yes, it is."), delay = 6 } })
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, "Yes, it is.", "the answer")
    TestRunner:assertTrue(anyShown(r.shown, "Searching the web"), "the search line showed until the text came")
end)

-- The other side of the rule: a search that STARTS after text still closes that
-- text as words before a search (kept behind the inline marker, or dropped as
-- filler under 80 bytes).
local DS_START = 'data: {"choices":[{"index":0,"delta":{},"server_tool_event":{"type":"call_started","step":0,'
    .. '"call":{"index":0,"id":"s1","type":"deepseek_web_search","kind":"search",'
    .. '"action":{"type":"search","queries":["the answer"]}}},"finish_reason":null}]}\n\n'
local DS_DONE = 'data: {"choices":[{"index":0,"delta":{},"server_tool_event":{"type":"call_completed","step":0,'
    .. '"call":{"index":0,"id":"s1","status":"completed",'
    .. '"sources":[{"type":"url","url":"https://d.example/a","title":"D"}]}},"finish_reason":null}]}\n\n'

TestRunner:test("a search that starts after a few words still drops them as filler", function()
    local r = shownAndWeb(chunk("Let me check.") .. DS_START .. DS_DONE .. chunk("The answer is 42.") .. FINISH)
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, "The answer is 42.", "the filler before the search is gone")
    TestRunner:assertEqual(r.web.queries[1], "the answer", "the query")
    TestRunner:assertEqual(r.web.sources[1].url, "https://d.example/a", "the source")
end)

TestRunner:test("a search that starts after real prose keeps it behind the marker", function()
    local prose = "The short version first, before I look anything up: the number most people quote is forty-two."
    local r = shownAndWeb(chunk(prose) .. DS_START .. DS_DONE .. chunk("Confirmed.") .. FINISH)
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertEqual(r.content, prose .. "\n\n*[Searched the web]*\n\nConfirmed.", "prose, marker, answer")
end)

for _idx, k in ipairs(SAVED_KEYS) do package.loaded[k] = saved[k] end

print(string.format("\n  test_stream_ratelimit_marker: %d passed, %d failed",
    TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
