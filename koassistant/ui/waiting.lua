--[[--
Waits that keep something moving on screen (B709, #126; docs/waits_keep_awake_plan.md).

Some Android e-readers put the processor to sleep about 5 seconds after the
last touch or screen update, even with a page on screen, and KOReader stops
with them until the next touch. A window that redraws keeps such a device
awake: in a reader's log a 9-minute wait stayed awake with only the chat
window's waiting dots moving. So every wait that can run past a few seconds
shows something that moves at this pace, built here once: the dots, the tick,
the waiting line and the waiting message. A wait whose loop is blocked (a
synchronous fetch) cannot move, and a run with no window has nothing to move.

Where KOReader itself puts the device to sleep (a Kobo, a Kindle), a wait that
moves also holds that off (koassistant/core/keep_awake.lua).

Work that would block the loop goes to a child process: runInSubprocess for a
task of its own, Waiting.run and beside for one long thing in the middle of a
run (the pages of a long PDF), child for a run that looks after its own errands
(the sync between devices).
]]

local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template

local Waiting = {}

--- The chat window's pace: a redraw every 0.4 s
Waiting.INTERVAL = 0.4
--- The chat window's waiting dots
Waiting.FRAMES = { ".", "..", "...", "..", "." }
--- The widest frame: a corner notice is held at the width it gives
Waiting.WIDEST = "..."

-- Resolved at each call, so the UIManager in use (a test's too) schedules
local function uiManager()
    return require("ui/uimanager")
end

--- A frame source: getNextFrame() cycles through FRAMES, reset() starts over.
function Waiting.dots()
    local i = 1
    return {
        getNextFrame = function()
            local frame = Waiting.FRAMES[i]
            i = i % #Waiting.FRAMES + 1
            return frame
        end,
        reset = function() i = 1 end,
    }
end

--- step() every INTERVAL until the returned stop() is called or step returns
--- false (its window is gone); a step that fails stops the tick. The device is
--- kept awake as long as it runs: what is waited for is on its way.
--- @param step function
--- @param opts table|nil { awake = false: the wait may last for hours (a build
---   that waits for the connection), and whoever runs it keeps the device awake }
--- @return function stop
function Waiting.tick(step, opts)
    local running = true
    local release = not (opts and opts.awake == false) and require("koassistant.core.keep_awake").hold() or nil
    local function over()
        running = false
        if release then release() end
    end
    local fn
    fn = function()
        if not running then return end
        local ok, keep = pcall(step)
        if not ok then
            over()
            logger.warn("KOAssistant: a waiting tick stopped:", keep)
            return
        end
        if keep == false then
            over()
            return
        end
        uiManager():scheduleIn(Waiting.INTERVAL, fn)
    end
    uiManager():scheduleIn(Waiting.INTERVAL, fn)
    return function()
        if not running then return end
        over()
        uiManager():unschedule(fn)
    end
end

--- The waiting line under a wait's own text: the seconds it has run and the
--- dots (the picture window's line).
--- @param seconds number
--- @param frame string one of FRAMES
--- @return string
function Waiting.line(seconds, frame)
    return T(_("Elapsed: %1 s"), seconds) .. "  " .. frame
end

--- The widget at or below `widget` that shows exactly `text` and can change
--- it. Only the array children are walked, so no field of KOReader's own
--- layout is named (a container's named fields point back up the tree).
--- @return table|nil
function Waiting.findTextWidget(widget, text, depth)
    depth = depth or 0
    if type(widget) ~= "table" or depth > 12 then return nil end
    if widget.text == text and type(widget.setText) == "function" then
        return widget
    end
    for _idx, child in ipairs(widget) do
        local found = Waiting.findTextWidget(child, text, depth + 1)
        if found then return found end
    end
    return nil
end

--- A frame held at the size it has now while the text in it gets shorter: the
--- text stands in a box of that size, on the side the interface starts from
--- (KOReader's LeftContainer: at the right where it runs right to left). The
--- frame then paints its background and its border over all of the box, so
--- shorter dots leave nothing of longer ones behind, and what places it on the
--- screen asks for its true size. A width given to the frame itself does the
--- first alone: KOReader's FrameContainer:getSize() does not count one, and at
--- the right edge the notice was painted past the screen by the difference
--- (B1094).
--- @param frame table|nil KOReader's FrameContainer around one text widget
local function holdWidth(frame)
    local content = frame and frame[1]
    if not (content and content.getSize) then return end
    local size = content:getSize()
    frame[1] = require("ui/widget/container/leftcontainer"):new{
        dimen = require("ui/geometry"):new{ w = size.w, h = size.h },
        content,
    }
end

--- The screen area a tick redraws, read after the paint (UIManager calls a
--- refresh function once the widgets are painted): the corner notice's frame,
--- else the text widget's own area.
local function tickRegion(widget, text_widget, corner)
    local Geom = require("ui/geometry")
    local frame = corner and widget.frame
    if frame and frame.dimen then
        return Geom:new{ x = frame.dimen.x, y = frame.dimen.y, w = frame.dimen.w, h = frame.dimen.h }
    end
    local d = text_widget.dimen
    if d then
        return Geom:new{ x = d.x, y = d.y, w = d.w, h = d.h }
    end
end

--- Whether a pressed key is one of the reader's page keys
local function isPageKey(key)
    local group = require("device").input.group
    return key:match({ group.PgFwd }) or key:match({ group.PgBack })
end

--- A waiting message that moves from the moment it is shown until it closes;
--- the caller shows and closes it as any KOReader widget. By default
--- KOReader's InfoMessage (centred; a tap closes it and runs its
--- dismiss_callback, as with any InfoMessage) with the waiting line right
--- under its text. With opts.corner, KOReader's TrapWidget (the small corner notice:
--- a tap, a key or a swipe dismisses it) with the dots after its text, held at
--- the width of its widest frame (holdWidth). A page key does nothing on either
--- (B1021).
--- @param opts table { text, corner, dismiss_callback, dismissable, line = function
---   -> the words of the moving line in place of the seconds (how far a run is) }
--- @return table widget; its move() is one step by hand, for a run that holds the
---   app's loop, where nothing ticks (at most one a second)
function Waiting.message(opts)
    local dots = Waiting.dots()
    local started = os.time()
    local base = opts.text or ""
    local corner = opts.corner == true
    local compose, widget
    if corner then
        compose = function(frame) return base .. "  " .. frame end
        widget = require("ui/widget/trapwidget"):new{
            text = compose(Waiting.WIDEST),
            dismiss_callback = opts.dismiss_callback,
        }
        holdWidth(widget.frame)
    else
        compose = function(frame)
            local line = opts.line and opts.line() .. "  " .. frame
            return base .. "\n" .. (line or Waiting.line(os.time() - started, frame))
        end
        widget = require("ui/widget/infomessage"):new{
            text = compose(dots.getNextFrame()),
            dismissable = opts.dismissable,
        }
        widget.dismiss_callback = opts.dismiss_callback
    end
    -- KOReader closes both on any key, and the close cancels what is waited
    -- for. A press of a page key is no wish to cancel: it does nothing, and
    -- the page under the message does not turn
    local onAnyKeyPressed = widget.onAnyKeyPressed
    widget.onAnyKeyPressed = function(self, args, key)
        if isPageKey(key) then return true end
        return onAnyKeyPressed(self, args, key)
    end
    local text_widget = Waiting.findTextWidget(widget, widget.text)
    if not text_widget then
        logger.dbg("KOAssistant: a waiting message has no text widget to move")
        widget.move = function() end
        return widget
    end
    local function step()
        text_widget:setText(compose(dots.getNextFrame()))
        uiManager():setDirty(widget, function()
            -- No area yet, no refresh (a refresh without one is the whole screen)
            local region = tickRegion(widget, text_widget, corner)
            if region then return "fast", region end
        end)
    end
    local moved = started
    widget.move = function()
        if os.time() == moved then return end
        moved = os.time()
        step()
        uiManager():forceRePaint()
    end
    local stop
    local onShow, onCloseWidget = widget.onShow, widget.onCloseWidget
    widget.onShow = function(self, ...)
        if not stop then stop = Waiting.tick(step) end
        if onShow then return onShow(self, ...) end
    end
    widget.onCloseWidget = function(self, ...)
        if stop then
            stop()
            stop = nil
        end
        if onCloseWidget then return onCloseWidget(self, ...) end
    end
    return widget
end

--- A task in a child process behind the waiting message, which a tap closes:
--- KOReader's Trapper:dismissableRunInSubprocess, with the message shown and
--- closed here. KOReader's helper answers "not completed" for the reader's tap
--- and, at once, when no child process could start, and then leaves a caller's
--- message on screen for good (it closes only a widget it made itself). Here
--- the two are told apart, and the message is closed either way.
--- @return string "done", "stopped" or "none" (no child process started), any the task's first result
local function inChild(text, task)
    local UIManager = uiManager()
    local info = Waiting.message{ text = text }
    -- A tap closes the message itself, and KOReader's helper returns from
    -- inside that close: a close under way says the reader cancelled
    local closing = false
    local onCloseWidget = info.onCloseWidget
    info.onCloseWidget = function(self, ...)
        closing = true
        if onCloseWidget then return onCloseWidget(self, ...) end
    end
    UIManager:show(info)
    UIManager:forceRePaint()
    local completed, result = require("ui/trapper"):dismissableRunInSubprocess(task, info)
    local cancelled = closing
    -- KOReader's message runs its dismiss callback on any close: this one is done
    info.dismiss_callback = nil
    UIManager:close(info)
    return completed and "done" or cancelled and "stopped" or "none", result
end

--- A task run in a child process behind a waiting message that a tap cancels.
--- Call it inside Trapper:wrap (outside one KOReader runs the task in this
--- process). Where no child started the reader is told that nothing ran.
--- @param text string the message's text (it says that a tap cancels)
--- @param task function run in the child; what it returns comes back serialized
--- @return boolean completed, any the task's first result, string "done", "stopped" or "none"
---   (no child process started)
function Waiting.runInSubprocess(text, task)
    local how, result = inChild(text, task)
    if how == "none" then
        logger.warn("KOAssistant: no child process started for a background task")
        uiManager():show(require("ui/widget/infomessage"):new{
            text = _("This could not be started just now. Try again in a moment."),
            timeout = 4,
        })
    end
    return how == "done", result, how
end

--- A task in a child process that whoever asks looks after: nothing is on the
--- screen, no coroutine is resumed, and it can be waited for where KOReader's
--- loop does not turn (right before Wi-Fi goes off).
--- @param task function run in the child; what it returns comes back serialized
--- @return table|nil nil = no child process could start. Else ended() says
---   whether it is over; from then on `results` is what the task returned (as
---   table.pack has it), nil where it ended without an answer. stop() ends it now
function Waiting.child(task)
    local ffiutil, buffer = require("ffi/util"), require("string.buffer")
    local pid, fd = ffiutil.runInSubProcess(function(_pid, write_fd)
        ffiutil.writeToFD(write_fd, buffer.encode(table.pack(task())), true)
    end, true)
    if not pid then return nil end
    local child = {}
    -- A process that is over has to be collected
    -- @param left number|nil its end of the pipe, still to be closed: it is to be ended
    --   first (more than once: right after its start KOReader's kill does not find it)
    local function collect(left)
        if left then ffiutil.terminateSubProcess(pid) end
        if not ffiutil.isSubProcessDone(pid) then
            uiManager():scheduleIn(1, function() collect(left) end)
        elseif left then
            ffiutil.readAllFromFD(left)
        end
    end
    function child.ended()
        if not fd then return true end
        local is_done = ffiutil.isSubProcessDone(pid)
        -- (a long answer: the child waits until somebody reads it)
        if not is_done and ffiutil.getNonBlockingReadSize(fd) == 0 then return false end
        local ok, results = pcall(buffer.decode, ffiutil.readAllFromFD(fd))
        fd = nil
        if ok and type(results) == "table" then child.results = results end
        if not is_done then collect() end
        return true
    end
    function child.stop()
        if not fd then return end
        local left = fd
        fd = nil
        collect(left)
    end
    return child
end

-- A run that can wait in its middle (B956) ---------------------------------
-- An action gathers, asks and sends in one go, and one thing in it can take
-- long: the pages of a long PDF, read one by one. Such a run is a coroutine of
-- its own: where the long thing comes a child process does it, the app's loop
-- keeps turning, and the run goes on from there with what the child found.

local runs = setmetatable({}, { __mode = "k" })
local function currentRun()
    return runs[coroutine.running() or false]
end

--- Whether the code that asks can wait here (Waiting.beside), and what the
--- reader sees of it.
--- @return string|nil "message", or "quiet" for a run nobody watches
function Waiting.canWait()
    local run = currentRun()
    return run and (run.quiet and "quiet" or "message") or nil
end

--- Runs fn so that it can wait in its middle.
--- @param fn function
--- @param opts table { on_cancel = function: the run ended in a wait and goes
---   on no further; still = function|nil, asked after a wait: false = what the
---   run is about is gone, which ends it as a cancel does; quiet =
---   function|nil: the wait shows no message, and this is handed the function
---   that stops it when it begins, nil when it is over }
--- @return any what fn returned; nothing when it had to wait (it goes on by itself)
function Waiting.run(fn, opts)
    local run = { on_cancel = opts.on_cancel, still = opts.still, quiet = opts.quiet }
    local co = coroutine.create(function()
        local got = table.pack(xpcall(fn, function(err)
            run.err = err
            return debug.traceback(tostring(err), 2)
        end))
        if run.waited and not got[1] then
            -- KOReader's helper goes on with a run and drops what it raises:
            -- raised in the app's loop, as when it never waited
            uiManager():nextTick(function() error(got[2], 0) end)
        end
        return got
    end)
    runs[co] = run
    local ok, got = coroutine.resume(co)
    if coroutine.status(co) ~= "dead" then
        run.waited = true
        return
    end
    if not ok then error(got, 0) end
    if not got[1] then error(run.err, 0) end
    return (table.unpack or unpack)(got, 2, got.n)
end

--- In such a run: a task done by a child process while the screen goes on,
--- behind a message a tap cancels. The cancel ends the run here: this never
--- comes back, and on_cancel is called from outside it.
--- @param text string the message's text (it says that a tap cancels)
--- @param task function run in the child; what it returns comes back serialized
--- @return boolean false where no child did it (not in such a run, or none could
---   start): the caller does it itself
--- @return any the task's first result
function Waiting.beside(text, task)
    local run = currentRun()
    if not run then return false end
    local UIManager = uiManager()
    -- No taps for a while: the device must not go to standby under the child
    UIManager:preventStandby()
    local how, result
    if run.quiet then
        -- KOReader's helper takes any table for its widget and puts its stop there
        local handle, stopped = {}, false
        run.quiet(function()
            if stopped or not handle.dismiss_callback then return end
            stopped = true
            handle.dismiss_callback()
            if run.on_cancel then run.on_cancel() end
        end)
        local completed
        completed, result = require("ui/trapper"):dismissableRunInSubprocess(task, handle)
        handle.dismiss_callback = nil
        run.quiet(nil)
        how = completed and "done" or stopped and "stopped" or "none"
    else
        how, result = inChild(text, task)
    end
    UIManager:allowStandby()
    if how == "none" then return false end
    local gone = how == "done" and run.still and not run.still()
    if how == "stopped" or gone then
        -- (a quiet run's stop has told by itself)
        if run.on_cancel and (gone or not run.quiet) then UIManager:nextTick(run.on_cancel) end
        while true do coroutine.yield() end
    end
    return true, result
end

--- What reads the open document, run so that a long reading of its pages is
--- waited for (FixedPage.rangeText asks): on a document of pages alone (a PDF,
--- a DjVu), an EPUB's text comes in one piece. A document closed meanwhile
--- ends the run.
--- @param ui table
--- @param fn function
--- @param opts table|nil { on_cancel, quiet } (Waiting.run)
--- @return boolean false when there is nothing to wait for (another kind of
---   document, none open, or inside such a run): the caller goes on itself
function Waiting.overPages(ui, fn, opts)
    local document = ui and ui.document
    if not (document and document.info and document.info.has_pages) or currentRun() then return false end
    opts = opts or {}
    Waiting.run(fn, { on_cancel = opts.on_cancel, quiet = opts.quiet,
        still = function() return ui.document == document end })
    return true
end

return Waiting
