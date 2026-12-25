--[[
Waits that keep moving (B709, #126), through KOReader's real widgets. Some
Android e-readers put the processor to sleep about 5 s after the last screen
update, even with a page on screen, and a wait whose window stood still
waited for the next tap (a reader's log, 2026-11-17).

What must hold:
- the waiting message is KOReader's InfoMessage: its text box is found, the
  waiting line under its text moves at each tick (0.4 s), each tick is a
  "fast" refresh of the text box's own area (what the chat window's dots use,
  and what kept the device awake in the log), and the close stops it;
- the corner notice is KOReader's TrapWidget, held at the width of its widest
  frame: when the dots grow shorter nothing of the longer ones stays on the
  screen (the control without the held width shows that they would);
- a page key cancels neither and does not reach the page under it, any other
  key cancels, as KOReader's notices do (B1021);
- the stream window's pause dots are not here: the replay in
  tests/unit/test_stream_ratelimit_marker.lua drives the real loop.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local UIManager = require("ui/uimanager")
local Blitbuffer = require("ffi/blitbuffer")
local Waiting = require("koassistant.ui.waiting")
local Screen = S.Screen

local refreshes = {}
local real_refresh = UIManager._refresh
UIManager._refresh = function(self, mode, region, dither)
    refreshes[#refreshes + 1] = { mode = mode, region = region }
    return real_refresh(self, mode, region, dither)
end

--- Run what is due now (a tick of the dots) and paint it
local function tick(n)
    for _i = 1, n or 1 do
        S.settle(1)
        UIManager:forceRePaint()
    end
end

local function blank()
    Screen.bb:fill(Blitbuffer.COLOR_WHITE)
end

--- Dark pixels in a rectangle of the screen
local function dark(x0, y0, x1, y1)
    local n = 0
    for x = math.max(0, x0), math.min(Screen.bb:getWidth() - 1, x1) do
        for y = math.max(0, y0), math.min(Screen.bb:getHeight() - 1, y1) do
            if Screen.bb:getPixel(x, y):getColor8().a < 128 then n = n + 1 end
        end
    end
    return n
end

-- 1. The waiting message
blank()
local BASE = "Gemini: gemini-3.5-flash-lite\nExplain\n\nLoading..."
-- The waiting line in whatever language the run is in: one of the module's
-- own lines
local function isWaitingLine(text)
    if type(text) ~= "string" or text:sub(1, #BASE + 1) ~= BASE .. "\n" then return false end
    local rest = text:sub(#BASE + 2)
    for n = 0, 60 do
        for _idx, frame in ipairs(Waiting.FRAMES) do
            if rest == Waiting.line(n, frame) then return true end
        end
    end
    return false
end
local msg = Waiting.message{ text = BASE }
local box = Waiting.findTextWidget(msg, msg.text)
S.check(box ~= nil and type(box.setText) == "function", "the InfoMessage's text box is found through its children")
UIManager:show(msg)
UIManager:forceRePaint()
local first = box and box.text
refreshes = {}
tick(3)
S.check(box ~= nil and box.text ~= first and isWaitingLine(first) and isWaitingLine(box.text),
    "the waiting line moved under the text: " .. tostring(box and box.text:gsub("\n", " / ")))
local fast_on_box = 0
for _idx, r in ipairs(refreshes) do
    if r.mode == "fast" and r.region and box and r.region.x == box.dimen.x and r.region.y == box.dimen.y
            and r.region.w == box.dimen.w and r.region.h == box.dimen.h then
        fast_on_box = fast_on_box + 1
    end
end
S.check(fast_on_box >= 2, "each tick is a fast refresh of the text box's own area (" .. fast_on_box .. " of 3)")
S.shot("message")
UIManager:close(msg)
S.settle(1)
refreshes = {}
tick(3)
local after_close = 0
for _idx, r in ipairs(refreshes) do
    if r.mode == "fast" then after_close = after_close + 1 end
end
S.check(after_close == 0, "the close stops the dots")

-- 2. The corner notice, and the control without the box that holds its width
local function cornerLeftovers(hold)
    blank()
    local trap = Waiting.message{ text = "Explaining", corner = true }
    local frame = trap.frame
    local widest_w = frame:getSize().w  -- built on the widest frame
    local textw = Waiting.findTextWidget(trap, trap.text)
    if not hold then frame[1] = textw end
    UIManager:show(trap)
    UIManager:forceRePaint()
    tick(1)  -- the first frame: one dot, the shortest
    local d = frame.dimen
    local left = d.x + frame.margin + frame.bordersize + (frame.padding_left or frame.padding or 0)
    -- From the end of the shorter text to just inside where the widest
    -- frame's right border was: the longer dots stood there
    local x0 = left + textw:getSize().w + 2
    local x1 = d.x + widest_w - frame.bordersize - 2
    local n = dark(x0, d.y + frame.bordersize + 1, x1, d.y + d.h - frame.bordersize - 2)
    local width, shown = frame:getSize().w - widest_w, textw.text
    return trap, n, width, shown
end

local trap, held_dark, width, shown = cornerLeftovers(true)
S.check(width == 0, "the corner notice keeps its widest width (" .. tostring(width) .. " px off)")
S.check(shown == "Explaining  .", "the dots after its text, the shortest frame now: " .. tostring(shown))
S.shot("corner")
UIManager:close(trap)
S.settle(1)
local bare, bare_dark = cornerLeftovers(false)
UIManager:close(bare)
S.settle(1)
S.check(bare_dark > 0, "control: without the held width the longer dots stay (" .. bare_dark .. " dark pixels)")
S.check(held_dark == 0, "held, nothing of the longer dots stays (" .. held_dark .. " dark pixels right of the text)")

-- 3. The corner notice where the interface runs right to left (B1094): it
-- hangs from the right edge there, and its words stand still while the dots
-- after them (at their left) come and go. The frame's edges are read where
-- they are painted, and the words by their ink: a picture of the strip the
-- words stand in is the same at every frame of the dots
local Bidi = require("ui/bidi")
local function mirrored(text)
    Bidi.setup("ar")
    local seen = {}
    local ok, err = pcall(function()
        blank()
        local notice = Waiting.message{ text = text, corner = true }
        UIManager:show(notice)
        UIManager:forceRePaint()
        local frame = notice.frame
        local words = require("ui/widget/textwidget"):new{ text = text, face = notice.face }
        local words_w = words:getSize().w
        words:free()
        local edge = Screen:getWidth()
        for i = 1, #Waiting.FRAMES + 1 do
            local d = frame.dimen
            local line = {}
            -- the strip of the words: from the right edge inwards
            for x = edge - words_w - 2, edge - 1 do
                local n = 0
                for y = d.y + frame.bordersize + 1, d.y + d.h - frame.bordersize - 2 do
                    if Screen.bb:getPixel(x, y):getColor8().a < 128 then n = n + 1 end
                end
                line[#line + 1] = n
            end
            -- left of the frame nothing of it may stand
            seen[i] = { words = table.concat(line, ","), x = d.x, right = d.x + math.max(d.w, frame.width or 0) - frame.bordersize,
                left_ink = dark(0, d.y + frame.bordersize + 1, d.x - 1, d.y + d.h - frame.bordersize - 2) }
            if i == 2 then S.shot("corner_right_to_left") end
            tick(1)
        end
        UIManager:close(notice)
        S.settle(1)
    end)
    Bidi.setup("en")
    if not ok then error(err, 0) end
    return seen, Screen:getWidth()
end
for _idx, text in ipairs({ "Explaining", "\216\172\216\167\216\177\217\138 \216\167\217\132\216\170\216\173\217\133\217\138\217\132" }) do
    local seen, edge = mirrored(text)
    local where = _idx == 1 and "an English text" or "an Arabic text"
    local moved, past, left = 0, 0, 0
    for i = 1, #seen do
        if seen[i].words ~= seen[1].words then moved = moved + 1 end
        if seen[i].right > edge then past = math.max(past, seen[i].right - edge) end
        left = left + seen[i].left_ink
    end
    S.check(past == 0, "right to left, " .. where .. ": the notice ends at the screen's edge at every frame (" .. past .. " px past it)")
    S.check(moved == 0, "right to left, " .. where .. ": its words stand still while the dots change (" .. moved .. " of " .. #seen .. " frames moved)")
    S.check(left == 0, "right to left, " .. where .. ": nothing of it stands at its left (" .. left .. " dark pixels)")
end

-- 4. The keys, on a device that has them
local Device = require("device")
local Event = require("ui/event")
local InputContainer = require("ui/widget/container/inputcontainer")
local has_keys = Device.hasKeys
Device.hasKeys = function() return true end
-- The page under the notice: what reaches it, as a book's page would get it
local under = InputContainer:new{ key_events = { AnyKey = { { Device.input.group.Any } } }, got = 0 }
function under:onAnyKey()
    self.got = self.got + 1
    return true
end
UIManager:show(under)
local function press(name)
    UIManager:sendEvent(Event:new("KeyPress", require("device/key"):new(name, Device.input.modifiers or {})))
    S.settle(1)
end
for _idx, notice in ipairs({ { name = "the corner notice", corner = true }, { name = "the message in the middle" } }) do
    local cancelled = 0
    local w = Waiting.message{ text = "Explaining", corner = notice.corner, dismiss_callback = function() cancelled = cancelled + 1 end }
    UIManager:show(w)
    S.settle(1)
    for _i, name in ipairs({ "RPgFwd", "LPgFwd", "RPgBack", "LPgBack" }) do press(name) end
    S.check(S.top() == w and cancelled == 0, notice.name .. ": the page keys cancel nothing (" .. cancelled .. ")")
    S.check(under.got == 0, notice.name .. ": and they do not reach the page under it (" .. under.got .. ")")
    press("Back")
    S.check(S.top() ~= w and cancelled == 1, notice.name .. ": Back cancels (" .. cancelled .. ")")
    if S.top() == w then UIManager:close(w) end
end
under.got = 0
press("RPgFwd")
S.check(under.got == 1, "control: with no notice up a page key reaches the page")
UIManager:close(under)
Device.hasKeys = has_keys

UIManager._refresh = real_refresh
S.finish()
