--[[
A provider's streams, scripted: what a test needs to run the real streaming window
(StreamHandler:showStreamDialog), and the router and the text search above it, through requests
that answer piece by piece. One pipe per request, a clock of its own, and a stand-in for
KOReader's windows. No network, no child process.

    local H = require("scripted_streams").install({ "koassistant.request.gpt_query" })
    local StreamHandler = require("koassistant.request.stream_handler")   -- (loaded on the stand-ins)
    H.start({ { { H.asks("letter") } }, { { H.words("Yes.") .. H.ENDS, after = 2 } } })
    ... what the test does ...
    H.advance(5)
    H.restore()

A request's script is a list of { text, after = seconds from the request's start }.
`stays` = its child does not end by itself, `fails` = no child could be started.
]]

local H = {}

-- Modules replaced or loaded anew, put back by restore()
local REPLACED = {
    "ffi", "ffi/util", "bit", "ui/uimanager", "device", "ui/widget/inputtext", "ui/widget/inputdialog",
    "ui/widget/infomessage", "ui/widget/notification", "ui/network/manager", "koassistant.request.stream_handler",
}
local saved, replaced

local queue, order, held, errno

--- A new run: the scripts of its requests in their order, nothing on the screen, the clock at 0.
function H.start(scripts)
    -- (a test may leave its window standing: the one before ends here)
    if H.window and H.window.onCloseDialog and not H.gone(H.window) then H.window:onCloseDialog() end
    H.scripts, H.pipes, H.shown, H.closed, H.now, H.window = scripts, {}, {}, {}, 0, nil
    queue, order, held, errno = {}, 0, "", 0
    H.queue = queue
end

--- Whether a window was taken off the screen.
function H.gone(window)
    for _idx, w in ipairs(H.closed) do if w == window then return true end end
    return false
end

-- What is in a pipe now, and whether its child has ended
local function readable(fd)
    local pipe, text = H.pipes[fd], ""
    for _idx, piece in ipairs(pipe.script) do
        if H.now >= pipe.started + (piece.after or 0) then text = text .. piece[1] end
    end
    return text:sub(pipe.read + 1)
end
local function ended(fd)
    local pipe, last = H.pipes[fd], 0
    if pipe.killed then return true end
    for _idx, piece in ipairs(pipe.script) do last = math.max(last, piece.after or 0) end
    return not pipe.script.stays and H.now >= pipe.started + last
end

local function standIns()
    local ffi = {
        os = "Linux",
        C = {
            close = function() end,
            strerror = function() return "scripted" end,
            fcntl = function() return -1 end,
            read = function(fd, _ptr, size)
                held = readable(fd):sub(1, size)
                H.pipes[fd].read = H.pipes[fd].read + #held
                if #held == 0 and not ended(fd) then
                    errno = 11   -- (nothing yet)
                    return -1
                end
                return #held
            end,
        },
        errno = function() return errno end,
        string = function(_buf, n) return held:sub(1, n) end,
        new = function() return {} end,
        cast = function(_ctype, b) return b end,
        typeof = function() return function() end end,
        cdef = function() end,
    }
    local ffiutil = setmetatable({
        runInSubProcess = function()
            local script = table.remove(H.scripts, 1)
            assert(script, "a request nobody scripted")
            if script.fails then return nil end
            H.pipes[#H.pipes + 1] = { script = script, started = H.now, read = 0 }
            return 1000 + #H.pipes, #H.pipes
        end,
        terminateSubProcess = function(pid) H.pipes[pid - 1000].killed = true end,
        isSubProcessDone = function(pid) return ended(pid - 1000) end,
        getNonBlockingReadSize = function(fd) return #readable(fd) end,
        readAllFromFD = function(fd)
            assert(not H.pipes[fd].closed, "a pipe closed twice")
            H.pipes[fd].closed = true
            return ""
        end,
        writeToFD = function() end,
    }, { __index = saved["ffi/util"] })

    local UIManager = {
        show = function(_self, w) H.shown[#H.shown + 1] = w end,
        close = function(_self, w) H.closed[#H.closed + 1] = w end,
        setDirty = function() end,
        forceRePaint = function() end,
        -- (KOReader's returns nothing, and unschedule takes the function)
        scheduleIn = function(_self, seconds, fn)
            order = order + 1
            queue[#queue + 1] = { at = H.now + seconds, order = order, fn = fn }
        end,
        unschedule = function(_self, fn)
            for i = #queue, 1, -1 do if queue[i].fn == fn then table.remove(queue, i) end end
        end,
    }
    function UIManager:nextTick(fn) self:scheduleIn(0, fn) end

    local function widgetClass(kind)
        local Class = { _kind = kind }
        function Class:new(o) return setmetatable(o or {}, { __index = self }) end
        function Class:extend(o) return setmetatable(o or {}, { __index = self }) end
        return Class
    end
    local InputText = widgetClass("text")
    function InputText:setText(text) self.text = text; self.drawn = (self.drawn or 0) + 1 end
    for _idx, name in ipairs({ "addChars", "scrollToBottom", "resyncPos", "scrollUp", "scrollDown", "initTextBox",
            "onCloseWidget" }) do
        InputText[name] = function() end
    end
    local InputDialog = widgetClass("window")
    function InputDialog:new(o)
        o = setmetatable(o or {}, { __index = self })
        o._input_widget = (o.inputtext_class or InputText):new{ parent = o, width = 500, height = 400 }
        if o.input then o._input_widget:setText(o.input) end
        o.title_bar = { init = function() end,
            setTitle = function(bar, title) bar.moves = (bar.moves or 0) + 1; bar.title = title end }
        H.window = o
        return o
    end
    function InputDialog:refreshButtons() end
    function InputDialog:setInputText(text) self._input_widget:setText(text) end

    return {
        ["ffi"] = ffi,
        ["ffi/util"] = ffiutil,
        ["bit"] = { bor = function(a) return a end },
        ["ui/uimanager"] = UIManager,
        ["device"] = {
            screen = {
                getWidth = function() return 800 end,
                getHeight = function() return 600 end,
                scaleBySize = function(_self, n) return n end,
                getDPI = function() return 160 end,
            },
            isTouchDevice = function() return false end,
            hasKeys = function() return false end,
            hasDPad = function() return false end,
            hasWifiManager = function() return true end,
            input = { group = {} },
        },
        ["ui/widget/inputtext"] = InputText,
        ["ui/widget/inputdialog"] = InputDialog,
        ["ui/widget/infomessage"] = widgetClass("message"),
        ["ui/widget/notification"] = widgetClass("notification"),
        ["ui/network/manager"] = {
            runWhenConnected = function(_self, fn) return fn() end,
            isWifiOn = function() return true end,
            isConnected = function() return true end,
        },
    }
end

--- Puts the stand-ins in place. `more` = modules of ours that must be loaded on them too.
function H.install(more)
    saved, replaced = {}, {}
    for _idx, key in ipairs(REPLACED) do replaced[#replaced + 1] = key end
    for _idx, key in ipairs(more or {}) do replaced[#replaced + 1] = key end
    for _idx, key in ipairs(replaced) do saved[key] = package.loaded[key] end
    local stand_ins = standIns()
    for _idx, key in ipairs(replaced) do package.loaded[key] = stand_ins[key] end
    H.start({})
    return H
end

function H.restore()
    for _idx, key in ipairs(replaced) do package.loaded[key] = saved[key] end
end

-- ------------------------------------------------------------------
-- The clock and the reader
-- ------------------------------------------------------------------

--- The next task that is due by `till`, run. @return boolean whether there was one
function H.tick(till)
    local first
    for i, task in ipairs(queue) do
        if (not till or task.at <= till) and (not first or task.at < queue[first].at
                or task.at == queue[first].at and task.order < queue[first].order) then
            first = i
        end
    end
    if not first then return false end
    local task = table.remove(queue, first)
    H.now = math.max(H.now, task.at)
    task.fn()
    return true
end

function H.advance(seconds)
    local till = H.now + seconds
    while H.tick(till) do end   -- luacheck: ignore 542
    H.now = till
end

--- A tap on a button of the window that stands.
function H.press(id)
    for _idx, button in ipairs(H.window.buttons[1]) do
        if button.id == id then return button.callback() end
    end
    error("no button " .. id)
end

function H.text() return H.window._input_widget.text or "" end

-- ------------------------------------------------------------------
-- Lines of a provider's stream (the format most of them share)
-- ------------------------------------------------------------------
function H.words(text)
    return 'data: {"choices":[{"index":0,"delta":{"content":"' .. text .. '"}}]}\n\n'
end
function H.thinks(text)
    return 'data: {"choices":[{"index":0,"delta":{"reasoning_content":"' .. text .. '"}}]}\n\n'
end
--- A turn that ends with a lookup.
function H.asks(query)
    return 'data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_' .. query .. '","type":"function",'
        .. '"function":{"name":"search_text","arguments":"{\\"queries\\":[\\"' .. query .. '\\"]}"}}]}}]}\n\n'
        .. 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":7,"completion_tokens":2}}\n\n'
        .. 'data: [DONE]\n\n'
end
H.ENDS = 'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n'
--- Words long enough to be kept above a search (ResponseParser.wordsBeforeSearch).
H.LONG = "The keeper is named on the first page and again near the end, which is where the letter turns up; "

return H
