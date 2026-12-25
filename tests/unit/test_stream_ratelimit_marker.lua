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
-- (KOReader's own: the window is drawn again, and each button asks its enabled_func)
function InputDialogStub:refreshButtons() self.refreshed = (self.refreshed or 0) + 1 end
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

-- Seven providers' own answers to a made-up key (read 2026-12-22): one line of
-- JSON with no "error" in it. The line was taken for an event that says
-- nothing and dropped, so the reader saw "Error 401: Unauthorized" alone, and
-- a refusal that states a limit could not be answered with a request that fits
-- (B998). The same refusal of a whole answer kept its sentence.
local BARE_REFUSALS = {
    { "mistral", '{"detail":"Invalid API Key"}', "Invalid API Key" },
    { "chutes", '{"detail":"Invalid token."}', "Invalid token." },
    { "nvidia", '{"status":401,"title":"Unauthorized","detail":"Invalid JWT serialization: Missing dot delimiter(s)"}',
        "Invalid JWT serialization: Missing dot delimiter(s)" },
    { "cohere", '{"id":"d687196f","message":"Incorrect API key provided: **********-key. You can find your API key at https://dashboard.cohere.com/api-keys."}',
        "Incorrect API key provided: **********-key. You can find your API key at https://dashboard.cohere.com/api-keys." },
    { "cerebras", '{"message":"Wrong API Key","type":"invalid_request_error","param":"api_key","code":"wrong_api_key"}',
        "Wrong API Key" },
    { "hyperbolic", '{"code":"api_key_malformed","message":"The credential sent is not an API key this service accepts."}',
        "The credential sent is not an API key this service accepts." },
    { "novita", '{"code":401,"reason":"FAILED_TO_AUTH","message":"failed to authenticate API key","metadata":{}}',
        "failed to authenticate API key" },
}

TestRunner:test("a refused request's body with no \"error\" in it keeps the provider's sentence", function()
    for _idx, r in ipairs(BARE_REFUSALS) do
        local ok, _c, err = runStream(r[2] .. STATUS_401)
        TestRunner:assertTrue(not ok, r[1] .. ": reported as a failure")
        TestRunner:assertEqual(err, "HTTP 401: " .. r[3], r[1])
        ok, _c, err = runStream({ { text = r[2] .. MARKER, delay = 0 }, { text = STATUS_401, delay = 1 } })
        TestRunner:assertTrue(not ok, r[1] .. ": reported as a failure when the status line trails")
        TestRunner:assertEqual(err, "HTTP 401: " .. r[3], r[1] .. ", the status line a poll later")
    end
    -- indented, over several lines
    local ok, _c, err = runStream('{\n  "id": "d687196f",\n  "message": "Wrong API Key"\n}\n' .. STATUS_401)
    TestRunner:assertTrue(not ok, "indented: reported as a failure")
    TestRunner:assertEqual(err, "HTTP 401: Wrong API Key", "indented")
end)

TestRunner:test("a limit stated in such a body can be acted on", function()
    local MC = require("koassistant.request.model_constraints")
    local body = '{"object":"error","message":"Prompt contains 40345 tokens and 0 draft tokens, too large for model with '
        .. '32768 maximum context length","type":"invalid_request_prompt","param":null,"code":"3051"}'
    local ok, _c, err = runStream(body .. "\r\nX-NON-200-STATUS:Error 400: Bad Request\n\n")
    TestRunner:assertTrue(not ok, "reported as a failure")
    TestRunner:assertTrue(type(err) == "string" and err:find("32768 maximum context length", 1, true) ~= nil,
        "the limit reaches the reader: " .. tostring(err))
    TestRunner:assertTrue(MC.isSizeError(err), "and is recognised as a request too large")
    ok, _c, err = runStream('{"message":"Tokens per minute limit exceeded - too many tokens processed.",'
        .. '"type":"too_many_tokens_error","param":"quota","code":"token_quota_exceeded"}'
        .. "\r\nX-NON-200-STATUS:Error 429: Too Many Requests\n\n")
    TestRunner:assertTrue(not ok, "reported as a failure")
    TestRunner:assertEqual(RL.refusalKind(err), "burst", "a spent minute is told from a busy server: " .. tostring(err))
end)

TestRunner:test("a stream of JSON lines whose messages are messages is no refusal", function()
    -- Ollama's stream: the first line empty, a thinking line, the words, the end
    local ok, content = runStream('{"model":"m","message":{"role":"assistant","content":""},"done":false}\n'
        .. '{"model":"m","message":{"role":"assistant","content":"","thinking":"hm"},"done":false}\n'
        .. '{"model":"m","message":{"role":"assistant","content":"The lantern."},"done":false}\n'
        .. '{"model":"m","message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}\n')
    TestRunner:assertTrue(ok, "the answer completes")
    TestRunner:assertEqual(content, "The lantern.", "with its words")
    -- once an answer has words, a line with a sentence in it does not end it
    ok, content = runStream('{"message":{"role":"assistant","content":"The "},"done":false}\n'
        .. '{"message":"a note"}\n'
        .. '{"message":{"role":"assistant","content":"lantern."},"done":false}\n{"done":true}\n')
    TestRunner:assertTrue(ok, "the answer completes")
    TestRunner:assertEqual(content, "The lantern.", "whole")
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
    TestRunner:assertEqual(button(picture, "background").text, "Background")
    TestRunner:assertEqual(type(button(picture, "background").hold_callback), "function",
        "a long-press shows how the reader is told")
    button(picture, "background").callback()
    TestRunner:assertEqual(table.concat(heard, ","), "background")
    picture.title_bar.close_callback()
    TestRunner:assertEqual(table.concat(heard, ","), "background,stop", "the window's close is Stop, as before")
    -- the book tools' window: as before
    StreamHandler.showToolStatusDialog({
        settings = { large_stream_dialog = false },
        on_stop = function() end, on_answer_now = function() heard[#heard + 1] = "now" end,
    })
    TestRunner:assertEqual(ids(last_dialog), "close,answer_now", "no Background where it is not offered")
    local now = button(last_dialog, "answer_now")
    TestRunner:assertEqual(now.text, "Answer now")
    now.callback()
    TestRunner:assertEqual(heard[#heard], "now")
    -- the search for a picture's scene: nothing is answered there
    StreamHandler.showToolStatusDialog({
        settings = { large_stream_dialog = false },
        on_stop = function() end, on_answer_now = function() end,
        answer_now = { text = "Draw now", hint = "Skip the rest of the search and draw from what was found" },
    })
    TestRunner:assertEqual(button(last_dialog, "answer_now").text, "Draw now", "the same button in other words")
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
            on_answer_now = function() end })
        TestRunner:assertEqual(#built, 2, "built twice: on the guess, then at the measure")
        local ids = {}
        for _i, b in ipairs(built[2].buttons[1]) do ids[#ids + 1] = b.id end
        TestRunner:assertEqual(table.concat(ids, ","), "close,answer_now,up,down", "the shown window: one pair of arrows")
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

-- ------------------------------------------------------------------
-- What the model does while no words come (B903): its thinking and its searches
-- stand under the words so far, apart from them, and go with the next words.
-- The pieces themselves: test_stream_activity.lua; the events are Anthropic's.
-- ------------------------------------------------------------------
TestRunner:suite("the model's thinking and its searches, apart from the answer (B903)")

local function searched(query)
    return 'data: {"type":"content_block_start","index":7,"content_block":{"type":"server_tool_use","name":"web_search","input":{}}}\n\n'
        .. 'data: {"type":"content_block_delta","index":7,"delta":{"type":"input_json_delta","partial_json":"{\\"query\\": \\"'
        .. query .. '\\"}"}}\n\n'
        .. 'data: {"type":"content_block_stop","index":7}\n\n'
end
local THINKS_AROUND_A_SEARCH = function()
    return { { text = OPENED .. counted(nil, "I look it up."), delay = 0 }, { text = searched("clock tower"), delay = 6 },
        { text = counted(nil, "Two sources agree."), delay = 6 }, { text = said("The clock is slow."), delay = 6 },
        { text = CLOSED, delay = 1 } }
end

--- One replay: the texts its window showed, with the face each was drawn in.
--- `during(text, dialog)` hears each text as it is shown.
local function replay(segments, extra, during)
    local shown, faces = {}, {}
    local saved_set = InputTextStub.setText
    InputTextStub.setText = function(iw, text)
        shown[#shown + 1], faces[#faces + 1] = text, iw.face or false
        if during then during(text, last_dialog) end
    end
    local ok, content, err, _polls, _done, reasoning = runStream(segments, extra)
    InputTextStub.setText = saved_set
    return { ok = ok, content = content, err = err, reasoning = reasoning, shown = shown, faces = faces }
end
local function showedExactly(r, text)
    for i, t in ipairs(r.shown) do if t == text then return i end end
    return nil
end

TestRunner:test("thinking, a search, thinking again, the answer: each in its place, none of it in the answer", function()
    local r = replay(THINKS_AROUND_A_SEARCH())
    local all = table.concat(r.shown, " | ")
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    local first = showedExactly(r, "Thinking:\nI look it up.")
    local search = showedExactly(r, "Searching the web:\n• clock tower\n\nThinking:\nI look it up.")
    local again = showedExactly(r, "Searching the web:\n• clock tower\n\nThinking:\nTwo sources agree.")
    local words = showedExactly(r, "The clock is slow.")
    TestRunner:assertTrue(first and search and again and words, "the four of them: " .. all)
    TestRunner:assertTrue(first < search and search < again and again < words, "in this order: " .. all)
    TestRunner:assertEqual(r.content, "The clock is slow.", "the answer as sent")
    TestRunner:assertEqual(r.reasoning, "I look it up.\n\nTwo sources agree.", "both stretches for Show Reasoning, a line between")
end)

TestRunner:test("the plain view is italic while thinking is all there is, and only then", function()
    local segments = THINKS_AROUND_A_SEARCH()
    table.insert(segments, 5, { text = counted(nil, "One more look."), delay = 6 })
    local r = replay(segments)
    local face = {}
    for i, text in ipairs(r.shown) do face[text] = r.faces[i] end
    local thinking = face["Thinking:\nI look it up."]
    TestRunner:assertTrue(thinking and thinking ~= face["The clock is slow."], "its own face")
    TestRunner:assertTrue(face["The clock is slow.\n\nThinking:\nOne more look."] == face["The clock is slow."],
        "one face serves the whole text there: under words it is the words'")
end)

TestRunner:test("thinking after the first words takes the reader nowhere: nothing is wiped once words are there", function()
    local r = replay({ { text = OPENED .. said("First words."), delay = 0 }, { text = counted(nil, "One more look."), delay = 6 },
        { text = said(" More words."), delay = 6 }, { text = CLOSED, delay = 1 } })
    TestRunner:assertTrue(showedExactly(r, "First words.\n\nThinking:\nOne more look.") ~= nil,
        "under the words: " .. table.concat(r.shown, " | "))
    TestRunner:assertEqual(r.content, "First words. More words.")
    local from = showedExactly(r, "First words.")
    for i = from, #r.shown do
        TestRunner:assertTrue(r.shown[i]:find("First words.", 1, true) == 1, "shown " .. i .. ": " .. r.shown[i])
    end
end)

TestRunner:test("under spoiler protection the window says that the model thinks and why, never what", function()
    local r = replay(THINKS_AROUND_A_SEARCH(), { hide_thinking = true })
    local all = table.concat(r.shown, " | ")
    TestRunner:assertTrue(r.ok, "stream completed: " .. tostring(r.err))
    TestRunner:assertTrue(not all:find("look it up", 1, true) and not all:find("sources agree", 1, true), "none of it: " .. all)
    TestRunner:assertTrue(showedExactly(r, "Thinking .") ~= nil, "a line of its own at once: " .. all)
    TestRunner:assertTrue(all:find("Thinking %.+\n\nSpoiler protection is on: the thinking stays hidden%. |") ~= nil,
        "then why (no word of a tap on a reader without a touch screen): " .. all)
    TestRunner:assertTrue(all:find("• clock tower\n\nThinking %.+") ~= nil, "under the search's lines too: " .. all)
    TestRunner:assertEqual(r.content, "The clock is slow.")
    TestRunner:assertEqual(r.reasoning, "I look it up.\n\nTwo sources agree.", "Show Reasoning has it afterwards")
end)

TestRunner:test("a model that states a count of its thinking shows that count there", function()
    local r = replay({ { text = OPENED .. counted(1200, "It was the brother."), delay = 0 },
        { text = said("The clock is slow."), delay = 8 }, { text = CLOSED, delay = 1 } }, { hide_thinking = true })
    local all = table.concat(r.shown, " | ")
    TestRunner:assertTrue(all:find("Thinking: about 1,200 tokens so far %.+\n\nSpoiler protection is on") ~= nil, all)
    TestRunner:assertTrue(not all:find("brother", 1, true), "and no word of it: " .. all)
end)

TestRunner:test("a tap on those words shows the thinking, for this request; a tap beside them turns the page as ever", function()
    local device = package.loaded["device"]
    local saved_touch, saved_widget = device.isTouchDevice, InputTextStub.text_widget
    device.isTouchDevice = function() return true end
    local passed_on = 0
    -- the plain widget as KOReader builds it, as far as the tap reads it: two
    -- lines of words and a line of padding, twenty high, from 100 down
    local inner = { dimen = { x = 0, y = 100, w = 500, h = 400 },
        text_widget = { line_height_px = 20, charlist = { "a", "b", "\n", "\n" },
            vertical_string_list = { { offset = 1 }, { offset = 2 }, { offset = 3 }, { offset = 4 } } },
        onTapScrollText = function() passed_on = passed_on + 1; return "KOReader's" end }
    InputTextStub.text_widget = inner
    local taps = {}
    local ok, err = pcall(function()
        local r = replay(THINKS_AROUND_A_SEARCH(), { hide_thinking = true }, function(text)
            local noted = text:find("Tap here to show it.", 1, true) ~= nil
            if not noted and #taps == 0 then
                -- before the note there is nothing to tap
                TestRunner:assertEqual(inner:onTapScrollText(nil, { pos = { x = 10, y = 110 } }), "KOReader's", "no note yet")
            elseif noted and #taps == 0 then
                taps[1] = inner:onTapScrollText(nil, { pos = { x = 10, y = 400 } })
                taps[2] = inner:onTapScrollText(nil, { pos = { x = 10, y = 130 } })
            end
        end)
        TestRunner:assertEqual(taps[1], "KOReader's", "far below the words")
        TestRunner:assertEqual(taps[2], true, "on them")
        local all = table.concat(r.shown, " | ")
        TestRunner:assertTrue(showedExactly(r, "Thinking:\nI look it up.") ~= nil, "shown at once: " .. all)
        TestRunner:assertTrue(showedExactly(r, "Searching the web:\n• clock tower\n\nThinking:\nTwo sources agree.") ~= nil,
            "and the next stretch too: " .. all)
    end)
    device.isTouchDevice, InputTextStub.text_widget = saved_touch, saved_widget
    if not ok then error(err, 0) end
end)

TestRunner:test("no tap is offered once words are there: a page turn must not show it", function()
    local device = package.loaded["device"]
    local saved_touch = device.isTouchDevice
    device.isTouchDevice = function() return true end
    local ok, r = pcall(replay, { { text = OPENED .. said("First words."), delay = 0 },
        { text = counted(nil, "It was the brother."), delay = 6 }, { text = said(" More words."), delay = 8 },
        { text = CLOSED, delay = 1 } }, { hide_thinking = true })
    device.isTouchDevice = saved_touch
    TestRunner:assertTrue(ok, tostring(r))
    local all = table.concat(r.shown, " | ")
    TestRunner:assertTrue(all:find("First words%.\n\nThinking %.+ |") ~= nil, "the line alone: " .. all)
    TestRunner:assertTrue(not all:find("Tap here", 1, true) and not all:find("brother", 1, true), all)
end)

TestRunner:test("a stream whose output is hidden shows the thinking under its line, not under protection", function()
    local r = replay(THINKS_AROUND_A_SEARCH(), { hidden_streaming = true })
    local all = table.concat(r.shown, " | ")
    TestRunner:assertTrue(all:find("\n\nThinking:\nI look it up.", 1, true) ~= nil, "as before, under a heading: " .. all)
    TestRunner:assertTrue(not all:find("The clock is slow", 1, true), "the output itself never: " .. all)
    r = replay(THINKS_AROUND_A_SEARCH(), { hidden_streaming = true, hide_thinking = true })
    all = table.concat(r.shown, " | ")
    TestRunner:assertTrue(not all:find("Thinking", 1, true) and not all:find("look it up", 1, true), "none of it: " .. all)
    TestRunner:assertEqual(r.reasoning, "I look it up.\n\nTwo sources agree.", "Show Reasoning has it")
end)

-- ------------------------------------------------------------------
-- An answer that breaks off (B193). On the transport every device uses the
-- fetch child writes the pieces as they come and, when the connection breaks,
-- its status line after them. That line was read as a refused request: every
-- word the reader had watched arrive was wiped, and "Cannot reach <address>:
-- closed" shown. A provider's own error in the middle of an answer
-- (overloaded, disconnected) threw the words away as well.
-- ------------------------------------------------------------------
TestRunner:suite("an answer that breaks off keeps what had come (B193)")

local ResponseParser = require("koassistant.api.response_parser")
local LOST_WORDS = "Connection lost before the answer was complete"
local LOST = "\r\nX-NON-200-STATUS:" .. LOST_WORDS .. "\n\n"
local HALF_LINE = 'data: {"choices":[{"index":0,"delta":{"content":" wint'

local function assertInterrupted(content, words, why, msg)
    TestRunner:assertEqual(content, words .. ResponseParser.interruptedNotice(why), msg)
    TestRunner:assertTrue(ResponseParser.isIncomplete(content), msg .. ": nobody saves it as a whole answer")
end

TestRunner:test("the connection breaks in the middle: the text stays, under a notice", function()
    local ok, content, err = runStream(chunk("The toll was set") .. chunk(" in the first") .. HALF_LINE .. LOST)
    TestRunner:assertTrue(ok, "an answer, not an error: " .. tostring(err))
    assertInterrupted(content, "The toll was set in the first", LOST_WORDS, "the pieces that came whole, and why it ends")
    -- the status line some polls after the last piece, and cut off in the field's name
    ok, content = runStream({ { text = chunk("The toll was set") .. "da", delay = 0 }, { text = LOST, delay = 9 } })
    TestRunner:assertTrue(ok, "also when the line comes later")
    assertInterrupted(content, "The toll was set", LOST_WORDS, "and nothing of a line cut in half")
    -- the child itself failed after some text
    ok, content = runStream(chunk("The toll was set") .. "\r\nX-NON-200-STATUS:Subprocess error: out of memory\n\n")
    TestRunner:assertTrue(ok, "any end of that kind")
    assertInterrupted(content, "The toll was set", "Subprocess error: out of memory", "keeps the text and says its reason")
end)

TestRunner:test("nothing had come yet: an error, as before", function()
    local ok, content, err = runStream(LOST)
    TestRunner:assertTrue(not ok and content == nil, "no answer")
    TestRunner:assertEqual(err, LOST_WORDS, "the reason")
    ok, content, err = runStream('data: {"choices":[{"index":0,"delta":{"reasoning_content":"Let me see."},"finish_reason":null}]}\n\n' .. LOST)
    TestRunner:assertTrue(not ok and content == nil, "thinking alone is no answer")
    TestRunner:assertEqual(err, LOST_WORDS, "the reason")
    -- the words before a search are filler and dropped: nothing is left to show
    ok, content, err = runStream(chunk("Let me check.") .. DS_START .. LOST)
    TestRunner:assertTrue(not ok and content == nil, "nor are the words before a search")
    TestRunner:assertEqual(err, LOST_WORDS, "the reason, not the raw lines")
end)

TestRunner:test("an answer its provider had already called finished is whole, however the connection ends", function()
    local function anthropic(text)
        return 'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"' .. text .. '"}}\n\n'
    end
    local endings = {
        { "OpenAI's shape", chunk("A coin."), 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n' },
        { "the end on the last words", "",
            'data: {"choices":[{"index":0,"delta":{"content":"A coin."},"finish_reason":"stop"}]}\n\n' },
        { "Anthropic", anthropic("A coin."), 'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}\n\n' },
        { "Gemini", gemini("A coin."), 'data: {"candidates":[{"content":{"parts":[{"text":""}]},"finishReason":"STOP"}]}\n\n' },
        { "OpenAI's Responses", 'data: {"type":"response.output_text.delta","delta":"A coin."}\n\n',
            'data: {"type":"response.completed","response":{"status":"completed"}}\n\n' },
        { "Cohere", 'data: {"type":"content-delta","index":0,"delta":{"message":{"content":{"text":"A coin."}}}}\n\n',
            'data: {"type":"message-end","delta":{"finish_reason":"COMPLETE"}}\n\n' },
        { "Ollama", '{"message":{"role":"assistant","content":"A coin."},"done":false}\n', '{"message":{"content":""},"done":true,"done_reason":"stop"}\n' },
    }
    for _idx, e in ipairs(endings) do
        local ok, content, err = runStream(e[2] .. e[3] .. "da" .. LOST)
        TestRunner:assertTrue(ok, e[1] .. ": " .. tostring(err))
        TestRunner:assertEqual(content, "A coin.", e[1] .. ": whole, with no notice")
        -- the control: the same words without that end
        if e[2] ~= "" then
            ok, content = runStream(e[2] .. LOST)
            TestRunner:assertTrue(ok, e[1] .. ", cut")
            assertInterrupted(content, "A coin.", LOST_WORDS, e[1] .. ", cut")
        end
    end
    -- words after a finish are words again
    local ok, content = runStream(chunk("A coin") .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n'
        .. chunk(" from every") .. LOST)
    TestRunner:assertTrue(ok, "more words came")
    assertInterrupted(content, "A coin from every", LOST_WORDS, "so the answer had not ended")
end)

TestRunner:test("JSON lines (Ollama) keep what had come too", function()
    local ok, content, err = runStream('{"message":{"role":"assistant","content":"The toll "},"done":false}\n'
        .. '{"message":{"role":"assistant","content":"was set"},"done":false}\n{"message":{"role":"assi' .. LOST)
    TestRunner:assertTrue(ok, "an answer: " .. tostring(err))
    assertInterrupted(content, "The toll was set", LOST_WORDS, "without the cut line")
end)

TestRunner:test("a provider's error in the middle of an answer: the text stays, the notice names it", function()
    local function answer(event) return chunk("The toll was set") .. event end
    local errors = {
        { "OpenRouter", 'data: {"id":"x","error":{"code":"server_error","message":"Provider disconnected unexpectedly"},'
            .. '"choices":[{"index":0,"delta":{"content":""},"finish_reason":"error"}]}\n\n', "Provider disconnected unexpectedly" },
        { "Anthropic", 'event: error\ndata: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}\n\n', "Overloaded" },
        { "OpenAI's flat event", 'data: {"type":"error","code":"server_error","message":"The server had an error"}\n\n', "The server had an error" },
        { "OpenAI's Responses", 'data: {"type":"response.failed","response":{"status":"failed","error":{"code":"server_error","message":"It failed"}}}\n\n', "It failed" },
        { "Ollama", '{"error":"model runner has unexpectedly stopped"}\n', "model runner has unexpectedly stopped" },
    }
    for _idx, e in ipairs(errors) do
        local ok, content, err = runStream(answer(e[2]))
        TestRunner:assertTrue(ok, e[1] .. ": an answer, not an error: " .. tostring(err))
        assertInterrupted(content, "The toll was set", e[3], e[1])
        -- before the first word it is an error alone, as before
        ok, content, err = runStream(e[2])
        TestRunner:assertTrue(not ok and content == nil, e[1] .. ": before the first word")
        TestRunner:assertEqual(err, e[3], e[1] .. ": the provider's sentence")
    end
    -- an error after the provider had finished the answer takes nothing from it
    local ok, content = runStream(answer('data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n' .. errors[1][2]))
    TestRunner:assertTrue(ok and content == "The toll was set", "the finished answer is whole: " .. tostring(content))
end)

TestRunner:test("a line that cannot be read is logged by its length, never its text", function()
    local Logger = require("koassistant.core.logger")
    local lines, real = {}, Logger.warn
    Logger.warn = function(...)
        local words = {}
        for i = 1, select("#", ...) do words[i] = tostring((select(i, ...))) end
        lines[#lines + 1] = table.concat(words, " ")
    end
    local done, err = pcall(runStream, chunk("The toll") .. HALF_LINE .. LOST)
    Logger.warn = real
    if not done then error(err, 0) end
    local log = table.concat(lines, "\n")
    TestRunner:assertTrue(log:find("unreadable", 1, true) ~= nil, "it is said: " .. log)
    TestRunner:assertTrue(not log:find("wint", 1, true), "without the words of the answer: " .. log)
    -- a server that answers with bare text, or whose events a line break cuts
    -- in two: the rest is no event at all (B381)
    for _idx, wire in ipairs({ "The toll was set by hand.\nIn the first winter.\n",
            chunk("The toll") .. 'data: {"choices":[{"index":0,"delta":{"content":" was set\nin the first winter"}}]}\n\n' }) do
        log = require("log_tap").of(function() runStream(wire) end)
        TestRunner:assertTrue(log:find("bytes", 1, true) ~= nil, "it is said, by its length: " .. log)
        TestRunner:assertTrue(not log:find("winter", 1, true) and not log:find("toll", 1, true),
            "a line that is no event, without its words: " .. log)
    end
end)

TestRunner:suite("a stream sent to the background (B930)")

-- A run that saves its answer carries an offer to its stream window: the
-- window shows THE Background button, a tap takes the window away and the
-- stream goes on with nothing to draw, and its end reaches the caller's
-- completion as every stream's does (the action runner tells the reader).
package.loaded["koassistant.ui.background_tasks"] = nil
local BackgroundTasks = require("koassistant.ui.background_tasks")

local function newOffer(extra)
    local spec = { kind = "artifact", title = "A Quiet Shore", name = "Recap",
        key = BackgroundTasks.artifactKey("/books/a.epub", "recap") }
    for k, v in pairs(extra or {}) do spec[k] = v end
    return BackgroundTasks.offer(spec)
end

-- What UIManager was asked to show and close, per widget
local function watchWindows()
    local UI = package.loaded["ui/uimanager"]
    local seen = { shown = {}, closed = {} }
    local real_show, real_close = UI.show, UI.close
    UI.show = function(_self, w) seen.shown[#seen.shown + 1] = w end
    UI.close = function(_self, w) seen.closed[#seen.closed + 1] = w end
    function seen.times(list, w)
        local n = 0
        for _idx, x in ipairs(seen[list]) do if x == w then n = n + 1 end end
        return n
    end
    function seen.restore() UI.show, UI.close = real_show, real_close end
    return seen
end

-- One stream on the replay pipe, stepped by hand
local function startStream(segments, extra_settings)
    RL._reset()
    if type(segments) == "string" then segments = { { text = segments, delay = 0 } } end
    pipe.segs, pipe.idx, pipe.pos, pipe.tick, pipe.ready_at, held = segments, 1, 1, 0, 0, ""
    queue = {}
    local run = { calls = 0 }
    local settings = { provider_name = "groq", model = "openai/gpt-oss-20b",
        poll_interval_ms = 125, display_interval_ms = 1, prompt_chars = 100 }
    for k, v in pairs(extra_settings or {}) do settings[k] = v end
    run.handler = StreamHandler:new{}
    run.handler:showStreamDialog(function() end, "groq", "openai/gpt-oss-20b", settings,
        function(ok, content, err)
            run.calls = run.calls + 1
            run.ok, run.content, run.err = ok, content, err
        end)
    run.dialog = last_dialog
    function run.step(n)
        for _i = 1, n do
            if #queue == 0 then return end
            table.remove(queue, 1)()
        end
    end
    function run.drain()
        local guard = 0
        while #queue > 0 and guard < 300 do
            guard = guard + 1
            table.remove(queue, 1)()
        end
    end
    function run.button(id)
        for _idx, b in ipairs(run.dialog.buttons[1]) do
            if b.id == id then return b end
        end
        error("no button " .. id, 2)
    end
    function run.ids()
        local out = {}
        for _idx, b in ipairs(run.dialog.buttons[1]) do out[#out + 1] = b.id end
        return table.concat(out, ",")
    end
    return run
end
local TWO_PARTS = function()
    return { { text = chunk("First words."), delay = 0 }, { text = chunk(" More words.") .. FINISH, delay = 6 } }
end

TestRunner:test("the wire count: the flag stays while any request holds it, and a release counts once", function()
    _G.KOAssistantStreaming = nil
    local one = StreamHandler.wireHold()
    TestRunner:assertEqual(_G.KOAssistantStreaming, true, "a request on the wire")
    local two = StreamHandler.wireHold()
    one()
    TestRunner:assertEqual(_G.KOAssistantStreaming, true, "another is still on its way")
    one()
    TestRunner:assertEqual(_G.KOAssistantStreaming, true, "a second release of the first does not let the other go")
    two()
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil, "the last one clears it")
    two()
    local three = StreamHandler.wireHold()
    TestRunner:assertEqual(_G.KOAssistantStreaming, true, "and the count did not go under zero")
    three()
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil)
end)

TestRunner:test("the Background button stands second in the row, only for a run that carries an offer", function()
    BackgroundTasks._reset()
    local plain = startStream(SSE_BODY)
    TestRunner:assertEqual(plain.ids(), "close,scroll_control", "a chat's stream: as before")
    plain.drain()
    local saved = startStream(SSE_BODY, { background = newOffer() })
    TestRunner:assertEqual(saved.ids(), "close,background,scroll_control", "a run that saves its answer")
    TestRunner:assertEqual(saved.button("background").text, "Background", "the one button, from the list's module")
    TestRunner:assertEqual(type(saved.button("background").hold_callback), "function", "with its long-press")
    saved.drain()
    local quiz = startStream(SSE_BODY, { background = newOffer(), hidden_streaming = true })
    TestRunner:assertEqual(quiz.ids(), "close,background,hidden_toggle,scroll_control", "a quiz keeps Show after it")
    quiz.drain()
    local ended = newOffer()
    ended:finish({})
    local late = startStream(SSE_BODY, { background = ended })
    TestRunner:assertEqual(late.ids(), "close,scroll_control", "a run that ended offers nothing")
    late.drain()
    -- what happens to the request stands together, how the page moves after it
    local now = startStream(SSE_BODY, { background = newOffer(), answer_now = true })
    TestRunner:assertEqual(now.ids(), "close,background,answer_now,scroll_control", "Answer now stands in the middle")
    now.drain()
    now = startStream(SSE_BODY, { answer_now = true })
    TestRunner:assertEqual(now.ids(), "close,answer_now,scroll_control")
    now.drain()
    BackgroundTasks._reset()
end)

TestRunner:test("a tap on Background: the window closes once, nothing more is drawn, and the stream ends for its caller", function()
    BackgroundTasks._reset()
    _G.KOAssistantStreaming = nil
    local seen = watchWindows()
    local offer = newOffer()
    local run = startStream(TWO_PARTS(), { background = offer })
    TestRunner:assertEqual(seen.times("shown", run.dialog), 1, "the window is shown")
    TestRunner:assertEqual(_G.KOAssistantStreaming, true, "on the wire")
    run.step(4)
    local drawn = 0
    local saved_set = InputTextStub.setText
    InputTextStub.setText = function() drawn = drawn + 1 end
    run.button("background").callback()
    TestRunner:assertTrue(offer:away(), "the run is in the list")
    TestRunner:assertEqual(#BackgroundTasks.rows(), 1, "one row")
    TestRunner:assertEqual(seen.times("closed", run.dialog), 1, "the window is taken away")
    TestRunner:assertEqual(run.calls, 0, "and the stream is not ended by the tap")
    TestRunner:assertEqual(_G.KOAssistantStreaming, true, "still on the wire: the automatic X-Ray waits")
    run.drain()
    InputTextStub.setText = saved_set
    seen.restore()
    TestRunner:assertEqual(drawn, 0, "nothing is drawn into a window that left")
    TestRunner:assertEqual(run.calls, 1, "the end reaches the caller's completion, once")
    TestRunner:assertTrue(run.ok, "as a whole answer")
    TestRunner:assertEqual(run.content, "First words. More words.", "every word that came after the window left")
    TestRunner:assertEqual(seen.times("closed", run.dialog), 1, "the window is not closed a second time")
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil, "off the wire at the end")
    BackgroundTasks._reset()
end)

TestRunner:test("no reading place is handed over by a stream whose window left", function()
    BackgroundTasks._reset()
    local function place(send_away)
        StreamHandler.pending_read_position = nil
        local run = startStream(TWO_PARTS(), { background = newOffer() })
        -- the Markdown view reads its page's first words
        run.dialog._input_widget.markdown_stream = true
        run.dialog._input_widget.capturePosition = function() return "First words", 1 end
        run.step(4)
        if send_away then run.button("background").callback() end
        run.drain()
        local kept = StreamHandler.pending_read_position
        StreamHandler.pending_read_position = nil
        BackgroundTasks._reset()
        return kept, run
    end
    local kept, control = place(false)
    TestRunner:assertTrue(control.ok, "the control completed")
    TestRunner:assertEqual(kept and kept.snippet, "First words", "a stream that ends in its window keeps the reader's place")
    local away, run = place(true)
    TestRunner:assertTrue(run.ok, "the stream sent away completed")
    TestRunner:assertEqual(away, nil, "sent away, it leaves none for the window that opens next")
end)

TestRunner:test("Stop from the list ends a stream in the background as a cancel", function()
    BackgroundTasks._reset()
    local offer = newOffer()
    local run = startStream(TWO_PARTS(), { background = offer })
    run.step(4)
    run.button("background").callback()
    local task = BackgroundTasks.rows()[1].task
    task.stop()
    TestRunner:assertEqual(run.calls, 1, "the stream ends")
    TestRunner:assertTrue(not run.ok and run.err == "Request cancelled by user.", "as the window's Stop ends it: " .. tostring(run.err))
    TestRunner:assertTrue(run.handler.user_interrupted == true, "marked as the reader's own stop")
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil, "off the wire")
    run.drain()
    TestRunner:assertEqual(run.calls, 1, "and nothing ends it a second time")
    BackgroundTasks._reset()
end)

TestRunner:test("a sleep kills the request with no word to anybody, and the request sent again shows no window", function()
    BackgroundTasks._reset()
    _G.KOAssistantStreaming = nil
    local killed = 0
    local ffiutil = package.loaded["ffi/util"]
    local real_terminate = rawget(ffiutil, "terminateSubProcess")
    ffiutil.terminateSubProcess = function() killed = killed + 1 end
    local seen = watchWindows()
    local resent = 0
    local offer = newOffer({ resend = function() resent = resent + 1 end })
    local first = startStream(TWO_PARTS(), { background = offer })
    first.step(4)
    first.button("background").callback()
    local task = BackgroundTasks.rows()[1].task
    TestRunner:assertEqual(task.sleep(), true, "something was on the wire")
    TestRunner:assertEqual(killed, 1, "the child is terminated")
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil, "off the wire")
    first.drain()
    TestRunner:assertEqual(first.calls, 0, "no completion runs: the run is not over")
    TestRunner:assertEqual(task.sleep(), false, "a second sleep finds nothing to stop")
    TestRunner:assertTrue(offer:away(), "the run is still in the list")
    -- Wi-Fi is back: the list calls the run's resend, which sends the request again
    task.wake()
    TestRunner:assertEqual(resent, 1, "the list's wake is the offer's resend")
    local second = startStream(SSE_BODY, { background = offer })
    TestRunner:assertEqual(seen.times("shown", second.dialog), 0, "the new request shows no window")
    TestRunner:assertTrue(task.stop ~= nil and task.sleep ~= nil, "the task has the new request's controls")
    TestRunner:assertEqual(_G.KOAssistantStreaming, true, "on the wire again")
    second.drain()
    seen.restore()
    ffiutil.terminateSubProcess = real_terminate
    TestRunner:assertEqual(second.calls, 1, "its end reaches the caller's completion")
    TestRunner:assertEqual(second.content, "ok", "with the answer")
    TestRunner:assertEqual(seen.times("closed", second.dialog), 1, "the window that was never shown is freed once")
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil, "off the wire at the end")
    BackgroundTasks._reset()
end)

TestRunner:test("an answer that already reached its end is not thrown away by a sleep", function()
    BackgroundTasks._reset()
    local offer = newOffer()
    -- the whole answer in one piece: after its [DONE] the stream only waits for a late marker
    local run = startStream({ { text = chunk("All of it.") .. FINISH, delay = 0 } }, { background = offer })
    run.button("background").callback()
    run.step(2)
    local task = BackgroundTasks.rows()[1].task
    if run.calls == 0 then
        TestRunner:assertEqual(task.sleep(), false, "nothing is killed while the finished answer waits out its drain")
    end
    run.drain()
    TestRunner:assertEqual(run.calls, 1, "the answer arrives")
    TestRunner:assertEqual(run.content, "All of it.", "whole")
    BackgroundTasks._reset()
end)

TestRunner:suite("Stop keeps the words that had arrived (B1030)")

local KEEPS = { stop_keeps = true }
local MINE = ResponseParser.stoppedNotice()
local CANCELLED = "Request cancelled by user."
-- `text` arrives, the rest of the answer a long time after it
local function halfway(text, extra)
    local settings = {}
    for k, v in pairs(KEEPS) do settings[k] = v end
    for k, v in pairs(extra or {}) do settings[k] = v end
    local run = startStream({ { text = text, delay = 0 }, { text = chunk(" and more.") .. FINISH, delay = 1000000 } }, settings)
    run.step(4)
    TestRunner:assertEqual(run.calls, 0, "the answer is still on its way")
    return run
end
local function stop(run)
    run.button("close").callback()
    TestRunner:assertEqual(run.calls, 1, "the tap ends it at once")
    run.drain()
    TestRunner:assertEqual(run.calls, 1, "and nothing ends it a second time")
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil, "off the wire")
end
local function assertCancelled(run, msg)
    TestRunner:assertTrue(not run.ok and run.content == nil, msg .. ": no answer, " .. tostring(run.content))
    TestRunner:assertEqual(run.err, CANCELLED, msg)
    TestRunner:assertTrue(run.handler.user_interrupted == true, msg .. ": known as the reader's cancel")
end

TestRunner:test("Stop ends the answer with the words that are there, under a line that says so", function()
    _G.KOAssistantStreaming = nil
    local seen = watchWindows()
    local ended = 0
    local FFI = package.loaded["ffi/util"]
    local real_end = FFI.terminateSubProcess
    FFI.terminateSubProcess = function() ended = ended + 1 end
    local run = halfway(chunk("The toll was set") .. chunk(" in the first winter"))
    stop(run)
    FFI.terminateSubProcess = real_end
    seen.restore()
    TestRunner:assertTrue(run.ok, "an answer, not a cancel: " .. tostring(run.err))
    TestRunner:assertEqual(run.content, "The toll was set in the first winter" .. MINE)
    TestRunner:assertTrue(ResponseParser.isIncomplete(run.content), "nobody saves it as a whole answer")
    TestRunner:assertTrue(not run.handler.user_interrupted, "and no completion takes it for a cancel")
    TestRunner:assertEqual(ended, 1, "the request itself is over: nothing more is paid for")
    TestRunner:assertEqual(seen.times("closed", run.dialog), 1, "the window closes once")
end)

TestRunner:test("with no word of the answer there yet, Stop cancels: nothing, thinking alone, spaces, the words before a search", function()
    local THINKS = 'data: {"choices":[{"index":0,"delta":{"reasoning_content":"Let me see."},"finish_reason":null}]}\n\n'
    for _idx, case in ipairs({
        { "nothing yet", ": keep-alive\n\n" },
        { "thinking alone", THINKS },
        { "a leading think block", chunk("<think>Let me see.") },
        { "spaces", chunk(" \\n") },
        { "the words before a search", chunk("Let me check.") .. DS_START },
    }) do
        local run = halfway(case[2])
        stop(run)
        assertCancelled(run, case[1])
    end
end)

TestRunner:test("the title bar's X, the Back key and a tap beside a small window cancel, words or none", function()
    for _idx, case in ipairs({
        { "the X", function(d) d.title_bar.close_callback() end },
        -- (KOReader's dialog calls it for both)
        { "Back", function(d) TestRunner:assertEqual(d:onCloseDialog(), true, "the key is taken") end },
    }) do
        local run = halfway(chunk("The toll was set"))
        case[2](run.dialog)
        run.drain()
        TestRunner:assertEqual(run.calls, 1, case[1] .. ": once")
        assertCancelled(run, case[1])
    end
end)

TestRunner:test("where half an answer is of no use, Stop cancels with words on the way too", function()
    for _idx, keeps in ipairs({ false, "unset" }) do
        local extra = { stop_keeps = false }
        if keeps == "unset" then extra = nil end
        local run = startStream({ { text = chunk('{\\"characters\\": ['), delay = 0 }, { text = FINISH, delay = 1000000 } }, extra)
        run.step(4)
        stop(run)
        assertCancelled(run, tostring(keeps))
    end
end)

TestRunner:test("an answer the provider had already finished is whole, with no line under it", function()
    -- finished, and the provider's own end of the stream not there yet
    local run = halfway(chunk("A coin.") .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n')
    stop(run)
    TestRunner:assertTrue(run.ok and run.content == "A coin.", tostring(run.content))
    -- all of it there, the stream only waits for a late marker
    run = startStream({ { text = SSE_BODY, delay = 0 }, { text = MARKER, delay = 1000000 } }, KEEPS)
    while pipe.idx == 1 do run.step(1) end
    TestRunner:assertEqual(run.calls, 0, "it waits")
    stop(run)
    TestRunner:assertTrue(run.ok and run.content == "ok", tostring(run.content))
end)

TestRunner:test("what came around the words stays with them: the thinking, a search and what it found", function()
    local out = replay({ { text = chunk("The toll was set") .. 'data: {"choices":[{"index":0,"delta":{"reasoning_content":"Let me see."},"finish_reason":null}]}\n\n',
        delay = 0 }, { text = chunk(" and more.") .. FINISH, delay = 1000000 } }, KEEPS,
        function(text, dialog)
            if text:find("The toll was set", 1, true) then dialog.buttons[1][1].callback() end
        end)
    TestRunner:assertEqual(out.content, "The toll was set" .. MINE)
    TestRunner:assertEqual(out.reasoning, "Let me see.", "for Show Reasoning")
    -- a search begun after real prose: the prose is the answer so far
    local PROSE = "The toll was set in the first winter, and the keeper was told to take a coin from every cart that crossed the bridge, whatever it carried."
    local run = halfway(chunk(PROSE) .. DS_START)
    stop(run)
    TestRunner:assertTrue(run.ok, tostring(run.err))
    TestRunner:assertEqual(run.content, PROSE .. MINE, "with no mark of a search that brought nothing")
end)

TestRunner:test("Background tasks' Stop is a cancel still: nobody watched those words arrive", function()
    BackgroundTasks._reset()
    local offer = newOffer()
    local run = halfway(chunk("First words."), { background = offer })
    run.button("background").callback()
    BackgroundTasks.rows()[1].task.stop()
    run.drain()
    TestRunner:assertEqual(run.calls, 1)
    assertCancelled(run, "stopped from the list")
    BackgroundTasks._reset()
end)

-- A waiting and a streaming window's row has the look of every row of our
-- windows (window_buttons.lua; test_window_buttons.lua has the rule itself):
-- one size of words, not bold, the two arrows KOReader's dialog adds a
-- finger wide. `fn(row, arrows)` runs with a button that can be measured: a
-- label is half its size wide a letter
local function withMeasuredRow(fn)
    local BUTTON = "ui/widget/button"
    local saved_button, saved_arrows = package.loaded[BUTTON], rawget(InputDialogStub, "_addScrollButtons")
    package.loaded[BUTTON] = { new = function(_class, o)
        o.getSize = function() return { w = math.ceil(#o.text * o.text_font_size / 2) } end
        return o
    end }
    -- KOReader's own (inputdialog.lua): into the first row the dialog was handed
    InputDialogStub._addScrollButtons = function(self)
        local row = self.buttons[1]
        row[#row + 1] = { text = "△", id = "up" }
        row[#row + 1] = { text = "▽", id = "down" }
    end
    local ok, err = pcall(fn)
    package.loaded[BUTTON], InputDialogStub._addScrollButtons = saved_button, saved_arrows
    if not ok then error(err, 0) end
end

-- What the dialog's row looks like once KOReader has added its arrows
local function rowOf(dialog)
    dialog:_addScrollButtons(false)
    local out, total = {}, 0
    for _idx, b in ipairs(dialog.buttons[1]) do
        out[#out + 1] = b.text .. " " .. tostring(b.font_size) .. (b.font_bold == false and "" or " bold")
        total = total + (b.width or 0)
    end
    local Size = require("ui/size")
    return table.concat(out, " | "), total + Size.line.medium * (#dialog.buttons[1] - 1),
        dialog.width - 2 * Size.padding.default
end

TestRunner:test("a waiting window's row: one size of words, the arrows narrow, as wide as its window", function()
    withMeasuredRow(function()
        StreamHandler.showToolStatusDialog({ settings = { large_stream_dialog = false },
            on_stop = function() end, on_background = function() end, background_kind = "picture" })
        local row, width, room = rowOf(last_dialog)
        TestRunner:assertEqual(row, "Stop 16 | Background 16 | △ 16 | ▽ 16")
        TestRunner:assertEqual(width, room, "nothing left over, nothing too wide")
        local buttons = last_dialog.buttons[1]
        TestRunner:assertEqual(buttons[3].width .. " " .. buttons[4].width, "46 46", "a finger's width, no more")
        TestRunner:assertTrue(math.abs(buttons[1].width - buttons[2].width) <= 1, "the words share the rest evenly")
        TestRunner:assertEqual(buttons[1].id .. " " .. buttons[2].id, "close background")
    end)
end)

TestRunner:test("a streaming window's row: the button that follows the text has the room of both its labels", function()
    withMeasuredRow(function()
        local run = startStream(SSE_BODY, { large_stream_dialog = false, stream_auto_scroll = true })
        local row, width, room = rowOf(run.dialog)
        TestRunner:assertEqual(row, "Stop 16 | Auto ↓ ON 16 | △ 16 | ▽ 16", "it starts on the shorter one")
        TestRunner:assertEqual(width, room)
        TestRunner:assertEqual(table.concat(run.button("scroll_control").koa_words, " / "), "Auto ↓ ON / Auto ↓ OFF")
        run.drain()
    end)
    -- with no button to measure with (this suite's stand-ins) a window is built as before
    local plain = startStream(SSE_BODY)
    TestRunner:assertEqual(plain.button("scroll_control").text, "Auto ↓ OFF", "off as shipped")
    plain.drain()
    local root = debug.getinfo(1, "S").source:match("@?(.*)"):match("(.+)/tests/unit/[^/]+$") or "."
    local f = assert(io.open(root .. "/koassistant/request/stream_handler.lua", "r"))
    local src = f:read("*a")
    f:close()
    local _a, called = src:gsub("\n    local add_arrows = dressRow%([^\n]+%)\n    %w+ = buildInChatFrame%(", "")
    TestRunner:assertEqual(called, 2, "each window's row, right before its build")
end)

TestRunner:suite("Answer now, beside Stop (B547)")

TestRunner:test("it is a word like the rest of the row, with emoji icons too", function()
    withMeasuredRow(function()
        for _idx, emoji in ipairs({ false, true }) do
            local run = startStream(SSE_BODY, { large_stream_dialog = false, answer_now = true, enable_emoji_icons = emoji })
            TestRunner:assertEqual((rowOf(run.dialog)), "Stop 16 | Answer now 16 | Auto ↓ OFF 16 | △ 16 | ▽ 16")
            local buttons = run.dialog.buttons[1]
            TestRunner:assertEqual(buttons[4].height, buttons[1].height, "KOReader's own arrows are as high as the rest")
            run.drain()
        end
    end)
end)

TestRunner:test("a long press says what it does, while it is grey too", function()
    local UI = package.loaded["ui/uimanager"]
    local NOTICE = "ui/widget/notification"
    local real_show, saved_notice = UI.show, package.loaded[NOTICE]
    package.loaded[NOTICE] = { new = function(_class, o) return o end }
    local said_now
    UI.show = function(_self, w) said_now = w.text end
    local run = startStream(SSE_BODY, { answer_now = true })
    said_now = nil
    run.button("answer_now").hold_callback()
    local text = said_now
    run.drain()
    UI.show, package.loaded[NOTICE] = real_show, saved_notice
    TestRunner:assertEqual(text, "Skip the thinking and searching and get the answer now")
    TestRunner:assertEqual(run.button("answer_now").allow_hold_when_disabled, true)
    TestRunner:assertTrue(run.button("close").hold_callback == nil)
end)

-- Whether the button is live before the first part of a stream has come, and
-- after each one but the last, which ends it
local function liveDuring(parts)
    local segments = {}
    for i, part in ipairs(parts) do segments[i] = { text = part, delay = i == 1 and 0 or 12 } end
    local run = startStream(segments, { answer_now = true })
    local out, last = {}, 1
    out[1] = run.button("answer_now").enabled_func()
    while #queue > 0 and #out < #parts do
        run.step(1)
        -- (a part has been read, and the window has had its turn to show it)
        if pipe.idx > last then
            last = pipe.idx
            run.step(6)
            out[#out + 1] = run.button("answer_now").enabled_func()
        end
    end
    run.drain()
    local words = {}
    for i, live in ipairs(out) do words[i] = live and "live" or "grey" end
    return table.concat(words, " "), run
end

TestRunner:test("live until the first words, grey while they come, live again while it thinks or searches between them", function()
    local states, run = liveDuring({ ": keep-alive\n\n", chunk("First words."), FINISH })
    TestRunner:assertEqual(states, "live live grey", "words")
    TestRunner:assertEqual(run.dialog.refreshed, 1, "and the window's buttons were drawn again once")
    states = liveDuring({ OPENED .. counted(nil, "Let me see."), said("First words."), CLOSED })
    TestRunner:assertEqual(states, "live live grey", "thinking before the first words")
    states, run = liveDuring({ OPENED .. said("First words."), searched("clock tower"), said(" More words."),
        counted(nil, "Once more."), said(" The last."), CLOSED })
    TestRunner:assertEqual(states, "live grey live grey live grey", "a search and a thought between words")
    TestRunner:assertEqual(run.dialog.refreshed, 5, "drawn again at each change and never else")
    -- a model that says how much it thinks and not what (its running count)
    states = liveDuring({ OPENED .. said("First words."), counted(400), said(" More words."), CLOSED })
    TestRunner:assertEqual(states, "live grey live grey", "a count alone")
end)

TestRunner:test("a window without the button is never drawn again for it", function()
    local run = startStream({ { text = chunk("First words."), delay = 0 }, { text = FINISH, delay = 6 } })
    run.drain()
    TestRunner:assertEqual(run.dialog.refreshed, nil)
end)

TestRunner:test("a tap ends the stream once, closes the window and leaves its mark for the router", function()
    _G.KOAssistantStreaming = nil
    local seen = watchWindows()
    local FFI = package.loaded["ffi/util"]
    local ended, real_end = 0, FFI.terminateSubProcess
    FFI.terminateSubProcess = function() ended = ended + 1 end
    local run = halfway(OPENED .. counted(nil, "Let me see."), { answer_now = true })
    run.button("answer_now").callback()
    TestRunner:assertEqual(run.calls, 1, "the tap ends it at once")
    run.drain()
    FFI.terminateSubProcess = real_end
    seen.restore()
    TestRunner:assertEqual(run.calls, 1, "and nothing ends it a second time")
    TestRunner:assertEqual(run.handler.answer_now_requested, true)
    TestRunner:assertTrue(not run.ok and run.content == nil, "no answer out of what it thought: " .. tostring(run.content))
    TestRunner:assertEqual(ended, 1, "the request itself is over: nothing more is paid for")
    TestRunner:assertEqual(seen.times("closed", run.dialog), 1)
    TestRunner:assertEqual(_G.KOAssistantStreaming, nil, "off the wire")
end)

TestRunner:test("a tap that comes with the first words does nothing: the words stay", function()
    local run = halfway(chunk("The toll was set"), { answer_now = true })
    run.button("answer_now").callback()
    TestRunner:assertEqual(run.calls, 0, "the answer goes on")
    TestRunner:assertEqual(run.handler.answer_now_requested, nil)
    stop(run)
    TestRunner:assertEqual(run.content, "The toll was set" .. MINE, "and Stop keeps them")
end)

TestRunner:test("the window that waits for such an answer says so, until the model's own count", function()
    local function waited(segments, extra)
        local shown = {}
        local saved_set = InputTextStub.setText
        InputTextStub.setText = function(_self, text) shown[#shown + 1] = text end
        runStream(segments, extra)
        InputTextStub.setText = saved_set
        return shown
    end
    local shown = waited({ { text = ": keep-alive\n\n", delay = 0 }, { text = chunk("Late."), delay = 10 },
        { text = FINISH, delay = 1 } }, { answering_now = true })
    TestRunner:assertEqual(shown[1], "Answering now .")
    local moved = 0
    for _idx, text in ipairs(shown) do if text:find("^Answering now %.+$") then moved = moved + 1 end end
    TestRunner:assertTrue(moved >= 2, "with the dots moving: " .. table.concat(shown, " | "))
    TestRunner:assertEqual(shown[#shown], "Late.", "gone with the first words")
    shown = waited({ { text = OPENED, delay = 0 }, { text = counted(50), delay = 4 }, { text = said("Late.") .. CLOSED, delay = 6 } },
        { answering_now = true })
    TestRunner:assertTrue(showedCount(shown, "", "50"), "a model that cannot stop thinking: " .. table.concat(shown, " | "))
end)

package.loaded["koassistant.ui.background_tasks"] = nil

for _idx, k in ipairs(SAVED_KEYS) do package.loaded[k] = saved[k] end

print(string.format("\n  test_stream_ratelimit_marker: %d passed, %d failed",
    TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
