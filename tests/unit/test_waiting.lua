-- Waits that keep something moving on screen (B709, #126): some Android
-- e-readers put the processor to sleep about 5 s after the last touch or
-- screen update, even with a page on screen, and KOReader stopped with them
-- until the next tap (a reader's log, 2026-11-17: a 9-minute wait stayed
-- awake with only the chat window's waiting dots moving). One module builds
-- the dots, the tick, the waiting line and the waiting message; this file
-- checks them on stand-ins shaped like KOReader's InfoMessage and TrapWidget
-- (the real widgets: tests/scenarios/s14_waiting.lua), and that no wait
-- builds its own ticker.
--
-- Run: lua tests/unit/test_waiting.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
local function suite(name) print(string.format("\n  [%s]", name)) end

-- A UIManager whose scheduler is a queue (faithful to KOReader: scheduleIn
-- returns nothing, unschedule takes the function), and a record of setDirty
local SAVED_KEYS = { "ui/uimanager", "ui/widget/infomessage", "ui/widget/trapwidget", "ui/geometry",
    "ui/widget/container/leftcontainer", "string.buffer" }
local saved = {}
for _idx, k in ipairs(SAVED_KEYS) do saved[k] = package.loaded[k] end

local queue, dirty = {}, {}
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_self, sec, fn) queue[#queue + 1] = { sec = sec, fn = fn } end,
    unschedule = function(_self, fn)
        for i = #queue, 1, -1 do if queue[i].fn == fn then table.remove(queue, i) end end
    end,
    setDirty = function(_self, widget, refresh) dirty[#dirty + 1] = { widget = widget, refresh = refresh } end,
}
package.loaded["ui/geometry"] = {
    new = function(_self, o) return o end,
}
local function runQueue(max)
    local n = 0
    while #queue > 0 and n < (max or 50) do
        n = n + 1
        local task = table.remove(queue, 1)
        task.fn()
    end
    return n
end

-- Stand-ins with KOReader's nesting: InfoMessage keeps its text box only in
-- its children (centre > movable > frame > row > { icon, span, text });
-- TrapWidget names its frame (self.frame) and holds its text widget in it
local function textWidget(text)
    local w = { text = text, dimen = { x = 10, y = 20, w = 300, h = 40 } }
    function w:setText(t) self.text = t end
    function w:getSize() return { w = 7 * #self.text, h = 30 } end
    return w
end
package.loaded["ui/widget/container/leftcontainer"] = {
    new = function(_self, o)
        function o:getSize() return self.dimen end
        return o
    end,
}
local InfoMessageStub = {}
InfoMessageStub.__index = InfoMessageStub
function InfoMessageStub:new(o)
    o = setmetatable(o or {}, self)
    o.text_box = textWidget(o.text)
    o[1] = { { { { { icon = true }, { span = true }, o.text_box } } } }
    return o
end
function InfoMessageStub:onShow() self.shown = true; return true end
function InfoMessageStub:onCloseWidget()
    -- KOReader's InfoMessage runs its dismiss_callback on any close
    if self.dismiss_callback then self.dismiss_callback() end
end
package.loaded["ui/widget/infomessage"] = InfoMessageStub

local TrapWidgetStub = {}
TrapWidgetStub.__index = TrapWidgetStub
function TrapWidgetStub:new(o)
    o = setmetatable(o or {}, self)
    local textw = textWidget(o.text)
    -- as KOReader's: its size is its content's (a width of its own is not
    -- counted), and its area is made at the first paint
    o.frame = { textw }
    function o.frame:getSize() return self[1]:getSize() end
    function o.frame:paint() self.dimen = { x = 0, y = 500, w = self:getSize().w, h = 30 } end
    o[1] = { { { o.frame } } }
    return o
end
package.loaded["ui/widget/trapwidget"] = TrapWidgetStub

package.loaded["koassistant.ui.waiting"] = nil
local Waiting = require("koassistant.ui.waiting")

print("Running: test_waiting")
print("")

suite("the dots, the tick, the line")

TestRunner:test("the dots cycle as the chat window's do, and start over on reset", function()
    local d = Waiting.dots()
    local seen = {}
    for i = 1, 7 do seen[i] = d.getNextFrame() end
    TestRunner:assertEqual(table.concat(seen, " "), ". .. ... .. . . ..")
    d.reset()
    TestRunner:assertEqual(d.getNextFrame(), ".")
    TestRunner:assertEqual(Waiting.INTERVAL, 0.4, "the chat window's pace")
end)

TestRunner:test("a tick runs every interval until stopped, or until its step says its window is gone", function()
    queue = {}
    local runs = 0
    local stop = Waiting.tick(function() runs = runs + 1 end)
    TestRunner:assertEqual(queue[1].sec, 0.4)
    runQueue(3)
    TestRunner:assertEqual(runs, 3)
    stop()
    TestRunner:assertEqual(#queue, 0, "stop takes the pending tick")
    stop()  -- twice is harmless
    queue = {}
    runs = 0
    Waiting.tick(function()
        runs = runs + 1
        if runs >= 2 then return false end
    end)
    runQueue(10)
    TestRunner:assertEqual(runs, 2, "false ends it")
    queue = {}
    Waiting.tick(function() error("window gone") end)
    TestRunner:assertEqual(runQueue(10), 1, "a failing step ends it")
end)

TestRunner:test("the waiting line is the picture window's: the seconds and the dots", function()
    TestRunner:assertEqual(Waiting.line(12, ".."), "Elapsed: 12 s  ..")
end)

TestRunner:test("the text widget is found through the children alone", function()
    local leaf = textWidget("hello")
    local tree = { text = "hello", { { leaf } }, parent = { text = "hello", setText = function() end } }
    TestRunner:assertTrue(Waiting.findTextWidget(tree, "hello") == leaf,
        "the root shows the text but cannot change it; the named field is not walked")
    TestRunner:assertTrue(Waiting.findTextWidget(tree, "other") == nil)
end)

suite("the waiting message")

TestRunner:test("a centred message moves from its show to its close, and its close still runs the dismiss", function()
    queue, dirty = {}, {}
    local dismissed = 0
    local msg = Waiting.message{ text = "Gemini: model\n\nLoading...", dismiss_callback = function() dismissed = dismissed + 1 end }
    TestRunner:assertEqual(msg.text_box.text, "Gemini: model\n\nLoading...\nElapsed: 0 s  .", "the line from the start")
    TestRunner:assertEqual(#queue, 0, "nothing moves before it is shown")
    msg:onShow()
    TestRunner:assertTrue(msg.shown, "KOReader's own show runs")
    runQueue(2)
    TestRunner:assertTrue(msg.text_box.text:find("Loading%.%.%.\nElapsed: %d+ s  %.%.%.$") ~= nil,
        "the dots moved: " .. msg.text_box.text)
    TestRunner:assertEqual(#dirty, 2, "each tick asks for a redraw")
    local mode, region = dirty[1].refresh()
    TestRunner:assertEqual(mode, "fast", "the chat window's dots' refresh")
    TestRunner:assertEqual(region.x .. "," .. region.y .. "," .. region.w .. "," .. region.h, "10,20,300,40",
        "the text widget's own area, read after the paint")
    msg:onCloseWidget()
    TestRunner:assertEqual(dismissed, 1, "the close runs the dismiss, as any InfoMessage")
    TestRunner:assertEqual(#queue, 0, "and stops the dots")
end)

TestRunner:test("a run that holds the app's loop moves its message itself, once a second", function()
    queue, dirty = {}, {}
    local clock, painted, UI = os.time, 0, package.loaded["ui/uimanager"]
    local now, was_paint = 100, UI.forceRePaint
    os.time = function() return now end  -- luacheck: ignore 122
    UI.forceRePaint = function() painted = painted + 1 end
    local ok, err = pcall(function()
        local msg = Waiting.message{ text = "Restoring…", dismissable = false }
        msg:onShow()
        msg.move()
        TestRunner:assertEqual(#dirty + painted, 0, "not twice in one second")
        now = 103
        msg.move()
        msg.move()
        TestRunner:assertEqual(msg.text_box.text, "Restoring…\nElapsed: 3 s  ..")
        TestRunner:assertEqual(#dirty .. " " .. painted, "1 1", "drawn at once: nothing else draws while the loop stands")
        msg:onCloseWidget()
    end)
    os.time, UI.forceRePaint = clock, was_paint  -- luacheck: ignore 122
    if not ok then error(err, 0) end
end)

TestRunner:test("a corner notice keeps its widest width, so shorter dots leave nothing behind", function()
    queue, dirty = {}, {}
    local trap = Waiting.message{ text = "Explaining", corner = true }
    local widest = 7 * #"Explaining  ..."
    trap:onShow()
    trap.frame:paint()
    runQueue(1)
    local text = Waiting.findTextWidget(trap, "Explaining  .")
    TestRunner:assertTrue(text ~= nil, "the dots after the text")
    TestRunner:assertEqual(text:getSize().w, widest - 7 * 2, "which is shorter now")
    TestRunner:assertEqual(trap.frame:getSize().w, widest,
        "the notice's own size stays the widest one, which is what KOReader places it by (B1094)")
    TestRunner:assertEqual(trap.frame.width, nil, "no width given to the frame: KOReader does not count one")
    local _mode, region = dirty[1].refresh()
    TestRunner:assertEqual(region.w, widest, "the redraw covers the held width")
    TestRunner:assertEqual(region.y, 500)
    trap:onCloseWidget()
    TestRunner:assertEqual(#queue, 0, "the close stops the dots")
end)

TestRunner:test("a page key cancels neither notice, any other key does (B1021)", function()
    local saved_device = package.loaded["device"]
    package.loaded["device"] = setmetatable({
        input = { group = { PgFwd = { "RPgFwd", "LPgFwd" }, PgBack = { "RPgBack", "LPgBack" } } },
    }, { __index = saved_device })
    -- KOReader's Key: the pressed key, matched against a sequence of names or of groups of names
    local function key(name)
        return { match = function(_self, sequence)
            for _idx, variant in ipairs(sequence[1]) do
                if variant == name then return true end
            end
            return false
        end }
    end
    -- KOReader's two notices close on any key, and closing them cancels
    local function dismiss(self) self.cancelled = (self.cancelled or 0) + 1 return "closed" end
    InfoMessageStub.onAnyKeyPressed, TrapWidgetStub.onAnyKeyPressed = dismiss, dismiss
    local ok, err = pcall(function()
        for _idx, corner in ipairs({ true, false }) do
            local msg = Waiting.message{ text = "Explaining", corner = corner }
            for _i, name in ipairs({ "RPgFwd", "LPgFwd", "RPgBack", "LPgBack" }) do
                TestRunner:assertEqual(msg:onAnyKeyPressed(nil, key(name)), true,
                    name .. " is taken: the page under the notice does not turn")
            end
            TestRunner:assertEqual(msg.cancelled, nil, "nothing is cancelled")
            TestRunner:assertEqual(msg:onAnyKeyPressed(nil, key("Back")), "closed", "Back goes to KOReader's own function")
            TestRunner:assertEqual(msg.cancelled, 1)
        end
    end)
    InfoMessageStub.onAnyKeyPressed, TrapWidgetStub.onAnyKeyPressed = nil, nil
    package.loaded["device"] = saved_device
    if not ok then error(err, 0) end
end)

TestRunner:test("a message whose text widget cannot be found still shows, standing still", function()
    queue = {}
    local Plain = setmetatable({}, { __index = InfoMessageStub })
    Plain.__index = Plain
    function Plain:new(o) return setmetatable(o or {}, self) end
    package.loaded["ui/widget/infomessage"] = Plain
    local msg = Waiting.message{ text = "Odd layout" }
    package.loaded["ui/widget/infomessage"] = InfoMessageStub
    TestRunner:assertTrue(msg ~= nil, "the widget comes back")
    msg:onShow()
    msg.move()
    TestRunner:assertEqual(#queue, 0, "nothing ticks")
end)

suite("a task in a child process behind a message that a tap cancels")

-- KOReader's UIManager for this suite: a close sends the widget its CloseWidget, as the real one does
local shown, closed = {}, {}
local UIStub = package.loaded["ui/uimanager"]
UIStub.show = function(_self, w)
    shown[#shown + 1] = w
    if w.onShow then w:onShow() end
end
UIStub.close = function(_self, w)
    closed[#closed + 1] = w
    if w.onCloseWidget then w:onCloseWidget() end
end
UIStub.forceRePaint = function() end

-- run(task, widget) stands in for KOReader's Trapper:dismissableRunInSubprocess
local function withTrapper(run, body)
    local saved_trapper = package.loaded["ui/trapper"]
    package.loaded["ui/trapper"] = {
        dismissableRunInSubprocess = function(_self, task, widget) return run(task, widget) end,
    }
    queue, shown, closed = {}, {}, {}
    local ok, err = pcall(body)
    package.loaded["ui/trapper"] = saved_trapper
    if not ok then error(err, 0) end
end

TestRunner:test("a finished task hands its result back; the message is closed and no dismiss runs", function()
    local dismissed = 0
    withTrapper(function(task, widget)
        widget.dismiss_callback = function() dismissed = dismissed + 1 end  -- KOReader's helper sets its own
        return true, task()
    end, function()
        local completed, rows, how = Waiting.runInSubprocess("Searching the book… (tap to cancel)", function() return { "a", "b" } end)
        TestRunner:assertTrue(completed, "completed")
        TestRunner:assertEqual(how, "done")
        TestRunner:assertEqual(#rows, 2, "the task's result")
        TestRunner:assertEqual(#shown, 1, "one window: the message")
        TestRunner:assertTrue(shown[1].text_box.text:find("^Searching the book… %(tap to cancel%)\nElapsed: ") ~= nil,
            "a moving message: " .. shown[1].text_box.text)
        TestRunner:assertTrue(closed[1] == shown[1], "closed here")
        TestRunner:assertEqual(dismissed, 0, "the close of a finished wait is no cancel")
        TestRunner:assertEqual(#queue, 0, "the dots stopped")
    end)
end)

TestRunner:test("the reader's tap: KOReader's helper returns from inside the message's close, and nothing more is said", function()
    withTrapper(function(_task, widget)
        widget.dismiss_callback = function() end
        widget:onCloseWidget()  -- the tap's close is under way when the helper returns
        return false
    end, function()
        local completed, rows, how = Waiting.runInSubprocess("Searching… (tap to cancel)", function() return {} end)
        TestRunner:assertTrue(completed == false and rows == nil, "not completed")
        TestRunner:assertEqual(how, "stopped")
        TestRunner:assertEqual(#shown, 1, "no second window")
    end)
end)

TestRunner:test("no child process: the message is closed (KOReader leaves it up) and the reader is told", function()
    withTrapper(function() return false end, function()
        local completed, _rows, how = Waiting.runInSubprocess("Finding the X-Ray's names in the book… (tap to cancel)", function() return {} end)
        TestRunner:assertTrue(completed == false, "not completed")
        TestRunner:assertEqual(how, "none", "nobody stopped it")
        TestRunner:assertTrue(closed[1] == shown[1], "the message does not stay on screen")
        TestRunner:assertEqual(#shown, 2, "a second window")
        TestRunner:assertEqual(shown[2].text, "This could not be started just now. Try again in a moment.")
        TestRunner:assertEqual(shown[2].timeout, 4, "it goes by itself")
    end)
end)

suite("a child whoever started it looks after")

-- One process, as KOReader's functions show it: what the task gives back lies in the pipe
-- from run() on, the process is gone from exit() on or a while after a kill that found it
local function withProcess(process, body)
    local ffiutil, had = require("ffi/util"), {}
    local ways = {
        runInSubProcess = function(func, with_pipe)
            if process.none then return false, "no more processes" end
            process.run = function() func(4711, 8) end
            TestRunner:assertTrue(with_pipe)
            return 4711, 7
        end,
        writeToFD = function(fd, data, close_fd)
            TestRunner:assertTrue(fd == 8 and close_fd)
            process.pipe = data
            return true
        end,
        getNonBlockingReadSize = function() return process.pipe and 9 or 0 end,
        readAllFromFD = function(fd)
            process.closed = (process.closed or 0) + 1
            TestRunner:assertEqual(fd, 7)
            return process.pipe or ""
        end,
        isSubProcessDone = function(pid)
            TestRunner:assertEqual(pid, 4711)
            return process.gone == true
        end,
        terminateSubProcess = function()
            if process.gone then return end
            process.kills = (process.kills or 0) + 1
            if process.kills == (process.found_at or 1) then process.dying = true end
        end,
    }
    for name, fn in pairs(ways) do had[name], ffiutil[name] = ffiutil[name] or false, fn end
    package.loaded["string.buffer"] = { encode = function(t) return t end,
        decode = function(t) if t == "" then error("nothing in it") end return t end }
    queue, shown = {}, {}
    local ok, err = pcall(body)
    for name in pairs(ways) do ffiutil[name] = had[name] or nil end
    if not ok then error(err, 0) end
end

TestRunner:test("its answer is there once it has ended, a nil among it too; then it is collected", function()
    local process = {}
    withProcess(process, function()
        local child = Waiting.child(function() return "there", nil, "tag" end)
        TestRunner:assertEqual(child.ended(), false)
        TestRunner:assertEqual(#shown + #queue, 0, "nothing on the screen, and nothing that ticks")
        process.run()
        TestRunner:assertEqual(child.ended(), true)
        TestRunner:assertTrue(child.results.n == 3 and child.results[1] == "there" and child.results[3] == "tag")
        TestRunner:assertEqual(process.closed, 1)
        TestRunner:assertEqual(#queue, 1, "the process is still on its way out")
        process.gone = true
        runQueue(5)
        TestRunner:assertEqual(#queue, 0)
        TestRunner:assertTrue(child.ended())
        child.stop()
        TestRunner:assertEqual(process.closed, 1, "closed once")
    end)
end)

TestRunner:test("it ends without an answer: over, and no results; no process at all: nil", function()
    local process = { gone = true }
    withProcess(process, function()
        local child = Waiting.child(function() return "nobody hears this" end)
        TestRunner:assertTrue(child.ended() and child.results == nil)
        TestRunner:assertEqual(#queue, 0)
        process.none = true
        TestRunner:assertEqual(Waiting.child(function() end), nil)
    end)
end)

TestRunner:test("a stop does not wait: the process is ended until it is gone, then its pipe is closed", function()
    local process = { found_at = 2 }
    withProcess(process, function()
        local child = Waiting.child(function() end)
        child.stop()
        TestRunner:assertTrue(child.ended() and child.results == nil, "over at once for whoever started it")
        TestRunner:assertTrue(process.kills == 1 and not process.dying and process.closed == nil)
        runQueue(1)
        TestRunner:assertTrue(process.dying, "right after its start the first one had not found it")
        TestRunner:assertEqual(process.closed, nil, "still there")
        process.gone = true
        runQueue(1)
        TestRunner:assertTrue(process.closed == 1 and #queue == 0)
        child.stop()
        TestRunner:assertEqual(process.closed, 1)
    end)
end)

suite("a run that can wait in its middle")

local standby = 0
UIStub.preventStandby = function() standby = standby + 1 end
UIStub.allowStandby = function() standby = standby - 1 end
UIStub.nextTick = function(self, fn) self:scheduleIn(0, fn) end

-- KOReader's helper as a run meets it: it leaves the run, and the app's loop goes on with it later
-- (child.finish), or the stop it put on the widget does
local function withChild(body)
    local child = { runs = 0 }
    withTrapper(function(task, widget)
        if child.none then return false end
        local co = coroutine.running()
        widget.dismiss_callback = function() coroutine.resume(co, false) end
        child.finish = function() return coroutine.resume(co, true) end
        if not coroutine.yield() then return false end
        child.runs = child.runs + 1
        return true, task()
    end, function() body(child) end)
    TestRunner:assertEqual(standby, 0, "standby is allowed again")
end
local function readPages() return Waiting.beside("Reading pages 1–9… (tap to cancel)", function() return "the pages" end) end

TestRunner:test("one that never waits: what it returned comes back, an error is raised where it was called", function()
    TestRunner:assertEqual(Waiting.canWait(), nil, "no such run here")
    local ok, text = readPages()
    TestRunner:assertTrue(ok == false and text == nil, "and nothing to wait in: the caller reads by itself")
    local got = table.pack(Waiting.run(function() return nil, Waiting.canWait(), nil end, {}))
    TestRunner:assertEqual(got.n, 3)
    TestRunner:assertEqual(got[2], "message")
    local raised, err = pcall(Waiting.run, function() error({ code = 7 }) end, {})
    TestRunner:assertTrue(raised == false and err.code == 7, "the error as it was raised")
end)

TestRunner:test("the run leaves in its middle, and goes on with what the child found", function()
    withChild(function(child)
        local order = {}
        local back = table.pack(Waiting.run(function()
            order[1] = "asked"
            local ok, text = readPages()
            order[2] = tostring(ok) .. " " .. text
            return "nobody hears this"
        end, { on_cancel = function() order[#order + 1] = "cancelled" end, still = function() return true end }))
        TestRunner:assertEqual(back.n, 0, "the caller goes on at once")
        TestRunner:assertEqual(#order, 1)
        TestRunner:assertEqual(standby, 1, "no standby under the child")
        TestRunner:assertTrue(shown[1].text_box.text:find("^Reading pages 1–9… %(tap to cancel%)\nElapsed: ") ~= nil, "a moving message")
        TestRunner:assertTrue(child.finish())
        TestRunner:assertEqual(order[2], "true the pages")
        TestRunner:assertTrue(closed[1] == shown[1] and #shown == 1, "the message is gone")
        TestRunner:assertEqual(runQueue(5), 0, "nothing is left over")
        TestRunner:assertEqual(#order, 2)
    end)
end)

TestRunner:test("a tap ends the run there, and says so from the app's loop", function()
    withChild(function(child)
        local order = {}
        Waiting.run(function()
            readPages()
            order[#order + 1] = "went on"
        end, { on_cancel = function() order[#order + 1] = "cancelled, wrapped: " .. tostring(coroutine.isyieldable()) end })
        UIStub:close(shown[1]) -- the reader's tap
        TestRunner:assertEqual(#order, 0, "not from inside the message's close")
        runQueue(5)
        TestRunner:assertEqual(table.concat(order, ", "), "cancelled, wrapped: false")
        TestRunner:assertEqual(child.runs, 0)
    end)
end)

TestRunner:test("no child process could start: the run does it itself and never left", function()
    withChild(function(child)
        child.none = true
        local got = Waiting.run(function()
            local ok = readPages()
            return ok == false and "read here"
        end, { on_cancel = function() error("no cancel") end })
        TestRunner:assertEqual(got, "read here")
        TestRunner:assertTrue(#shown == 1 and closed[1] == shown[1], "the message goes, and nobody is told of a child")
    end)
end)

TestRunner:test("what it raises after the wait is raised in the app's loop (KOReader's helper drops it)", function()
    withChild(function(child)
        Waiting.run(function()
            readPages()
            error("no such field")
        end, {})
        child.finish()
        local ok, err = pcall(runQueue, 5)
        TestRunner:assertEqual(ok, false)
        TestRunner:assertTrue(err:find("no such field", 1, true) ~= nil and err:find("traceback", 1, true) ~= nil, err)
    end)
end)

TestRunner:test("what the run was about is gone when the child comes back", function()
    withChild(function(child)
        local order = {}
        Waiting.run(function()
            readPages()
            order[#order + 1] = "went on"
        end, { on_cancel = function() order[#order + 1] = "cancelled" end, still = function() return false end })
        child.finish()
        runQueue(5)
        TestRunner:assertEqual(table.concat(order, ", "), "cancelled")
    end)
end)

TestRunner:test("a run nobody watches: no message, and its stop goes to whoever keeps it", function()
    withChild(function(child)
        local order, stop, handed = {}, nil, 0
        local function run()
            Waiting.run(function()
                TestRunner:assertEqual(Waiting.canWait(), "quiet")
                order[#order + 1] = "got " .. tostring(select(2, readPages()))
            end, { on_cancel = function() order[#order + 1] = "stopped" end,
                quiet = function(fn) stop, handed = fn, handed + 1 end })
        end
        run()
        TestRunner:assertEqual(#shown, 0, "no window")
        local first_stop = stop
        child.finish()
        TestRunner:assertTrue(stop == nil and handed == 2, "taken back when the wait is over")
        first_stop()
        TestRunner:assertEqual(table.concat(order, ", "), "got the pages", "a stop that comes late does nothing")
        run()
        first_stop = stop
        first_stop()
        first_stop()
        TestRunner:assertEqual(table.concat(order, ", "), "got the pages, stopped", "at once, as a request's own cancel, and once")
        TestRunner:assertEqual(runQueue(5), 0)
    end)
end)

TestRunner:test("what reads the open document waits only where its pages are read one by one", function()
    withChild(function(child)
        local ran, cancelled = 0, 0
        local function read()
            ran = ran + 1
            TestRunner:assertEqual(Waiting.overPages({ document = { info = { has_pages = true } } }, error), false, "already in one")
            readPages()
            ran = ran + 100
        end
        local opts = { on_cancel = function() cancelled = cancelled + 1 end }
        for _i, ui in ipairs({ false, {}, { document = {} }, { document = { info = { has_pages = false } } } }) do
            TestRunner:assertEqual(Waiting.overPages(ui, read, opts), false)
        end
        TestRunner:assertEqual(ran, 0, "the caller goes on itself")
        local ui = { document = { info = { has_pages = true } } }
        TestRunner:assertEqual(Waiting.overPages(ui, read, opts), true)
        child.finish()
        TestRunner:assertEqual(ran, 101)
        TestRunner:assertEqual(Waiting.overPages(ui, read), true)
        ui.document = nil -- the book is closed meanwhile
        child.finish()
        TestRunner:assertEqual(ran, 102, "it goes on no further, and nobody asked to be told")
        TestRunner:assertEqual(Waiting.overPages({ document = { info = { has_pages = true } } }, read, opts), true)
        UIStub:close(shown[#shown])
        runQueue(5)
        TestRunner:assertEqual(cancelled, 1)
    end)
end)

suite("every wait moves through this module")

local function source(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

local function pluginFiles()
    local p = io.popen('cd "' .. plugin_dir .. '" && ls main.lua && find koassistant -name "*.lua" | LC_ALL=C sort')
    local files = {}
    for line in p:lines() do files[#files + 1] = line end
    p:close()
    return files
end

TestRunner:test("no wait writes the pace by hand: a ticker is Waiting.tick", function()
    local files = pluginFiles()
    TestRunner:assertTrue(#files > 100, "the tree was listed")
    local hits = {}
    for _idx, rel in ipairs(files) do
        if source(rel):find("scheduleIn%(%s*0%.4%s*,") then hits[#hits + 1] = rel end
    end
    TestRunner:assertEqual(table.concat(hits, ", "), "", "a 0.4 s ticker outside Waiting.INTERVAL")
end)

TestRunner:test("every tap-to-cancel wait runs through Waiting.runInSubprocess", function()
    local files = pluginFiles()
    local sites, own = 0, {}
    for _idx, rel in ipairs(files) do
        for line in (source(rel) .. "\n"):gmatch("([^\n]*)\n") do
            if not line:find("^%s*%-%-") then
                if line:find("dismissableRunInSubprocess%(") and rel ~= "koassistant/ui/waiting.lua" then
                    own[#own + 1] = rel
                end
                if line:find('koassistant%.ui%.waiting"%)%.runInSubprocess%(') then sites = sites + 1 end
            end
        end
    end
    TestRunner:assertTrue(sites >= 3, "the name index's pass, a list of mentions and the guide's check were found: " .. sites)
    TestRunner:assertEqual(table.concat(own, ", "), "",
        "a wait that calls KOReader's helper itself: its message stands still, and stays up where no child starts")
end)

TestRunner:test("the lookup's Loading box, the update's waits and the catalog fetch are waiting messages", function()
    local gq = source("koassistant/request/gpt_query.lua")
    TestRunner:assertTrue(gq:find('loading_dialog = require%("koassistant%.ui%.waiting"%)%.message{') ~= nil, "gpt_query")
    TestRunner:assertTrue(not gq:find("TrapWidget:new", 1, true), "the corner notice is the module's")
    local uc = source("koassistant/storage/update_checker.lua")
    local _a, n = uc:gsub('require%("koassistant%.ui%.waiting"%)%.message{', "")
    TestRunner:assertEqual(n, 2, "checking and downloading")
    TestRunner:assertTrue(source("main.lua"):find('require%("koassistant%.ui%.waiting"%)%.message{ text = _%("Fetching OpenRouter') ~= nil,
        "the OpenRouter catalog")
end)

for _idx, k in ipairs(SAVED_KEYS) do package.loaded[k] = saved[k] end
package.loaded["koassistant.ui.waiting"] = nil

print(string.format("\n  test_waiting: %d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
