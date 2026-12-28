--[[--
Select from Page Image (B085): the screen on which a reader picks what a model is to
look at. The whole page is shown once more. A tap takes what is under the finger:
a word, a drawing, in an EPUB a picture of the book itself. A long press takes the
word whatever it stands in, and with the finger kept down everything up to another
word, as on KOReader's own page. A drag draws a frame, whose sides go to the
words' own when the finger is lifted; a button then takes it.

    PagePicker.show(ui, { on_pick = function(pick, picker) ... end })

`pick` is what PageCapture.take gives: { record = what a message carries for the
picture, bb = the picture (whoever takes the pick frees it) }, with `what` = the
thing that was picked (the head of page_capture.lua). After a tap `what.choices`
holds everything the tap can mean; `picker:choose(one of them)` takes that one in
its place. The screen stays open under whatever `on_pick` shows, so that a reader
who closes that is back at the frame; `picker:close()` ends it.

The page is drawn here and not shown by KOReader's own view, so the screen can
open on top of any window (the input window, a chat) without closing it and
without moving the book. The frame is kept in shares of the page
(page_frame.lua), so it stays where it is when the screen turns or the view
comes nearer.

A small thing is framed exactly in a zoomed view: the page shown larger, as much
of it as fits (`window`). The button brings what is framed nearer, two fingers
apart the place between them, and the page keys do what the button does. The view
goes along with what is moved in it.

A reader with keys and no touch screen moves two crosses with the arrows, the
upper left corner first, as on KOReader's own screen for cropping a page.

@module koassistant.ui.page_picker
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local Widget = require("ui/widget/widget")
local logger = require("koassistant.core.logger")
local time = require("ui/time")
local Frame = require("koassistant.ui.page_frame")
local PageCapture = require("koassistant.ui.page_capture")
local Screen = Device.screen
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

--- The tool's name, on every button, row and gesture that opens it.
local NAME = _("Select from Page Image")

-- The part of the screen that shows the page: it asks the tool to draw it
local PageArea = Widget:extend{ tool = nil, dimen = nil }

function PageArea:getSize()
    return self.dimen
end

function PageArea:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.tool:paintPage(bb)
end

local PagePicker = InputContainer:extend{
    ui = nil,
    page = nil,           -- a page to start on (a fixed document); nil = the one in view
    frame = nil,          -- the frame, or nil
    picked = nil,         -- what stands in it, where that is more than a part of the page (page_capture.lua's head)
    window = nil,         -- a zoomed view: the part of the page it shows (a frame); nil = the whole page
    times = nil,          -- and how much larger than on the whole page
    on_pick = nil,
    over = nil,           -- a function that closes what stands on top (the menu on a pick)
    covers_fullscreen = true,
}

PagePicker.NAME = NAME

-- How near a finger must be to one of the frame's sides or points to move it:
-- about the width of a fingertip
local function reach() return Screen:scaleBySize(36) end
-- A drag shorter than this is a tap
local function tapSize() return Screen:scaleBySize(10) end
-- The smallest frame
local function smallest() return Screen:scaleBySize(20) end
-- The square on each of the frame's points
local function knob() return Screen:scaleBySize(7) end
-- A zoomed view: how much nearer one step brings the page, the most it comes,
-- and how much of the view a frame fills that is brought nearer
local STEP, MOST, FILL = 2.5, 6, 2 / 3

--- The line of help for what the screen shows: `state` is "empty", "guessed",
--- "drawn", "nothing", "key_tl" or "key_br", `finds` what a tap may find
--- (PageCapture.open).
function PagePicker.helpText(state, finds)
    if state == "guessed" then
        return _("This is what you picked. Drag a corner or a side to change it, or pick something else.")
    elseif state == "drawn" then
        return _("Drag a corner or a side to change the frame, its middle to move it, or drag beside it for a new one.")
    elseif state == "nothing" then
        return _("Nothing to frame there. Drag across what you want.")
    elseif state == "key_tl" then
        return _("Move the upper left corner with the arrow keys, then press the middle key. The page keys zoom.")
    elseif state == "key_br" then
        return _("Now the lower right corner. The middle key uses what is inside.")
    elseif finds == "part" then
        return _("Tap a word, a figure or a table, or drag across what you want.")
    elseif finds == "picture" then
        return _("Tap a word or an image, or drag across what you want.")
    end
    return _("Drag across what you want.")
end

function PagePicker:init()
    self.pages = PageCapture.pages(self.ui)
    self.view = self.view or PageCapture.open(self.ui, self.page or self.pages[1])
    self.state = self.frame and "drawn" or "empty"
    self.drawn = self.frame ~= nil
    if Device:hasDPad() and not Device:isTouchDevice() then
        -- (the cross moves a plain frame)
        self.frame, self.picked = self.frame or Frame.whole(), nil
        self.cross = "tl"
        self.state = "key_tl"
    end
    if Device:hasKeys() then
        self.key_events = {
            Close = { { Device.input.group.Back } },
            PageNearer = { { Device.input.group.PgFwd } },
            PageFarther = { { Device.input.group.PgBack } },
        }
        if self.cross then
            self.key_events.CrossUp = { { "Up" }, event = "MoveCross", args = { 0, -1 } }
            self.key_events.CrossDown = { { "Down" }, event = "MoveCross", args = { 0, 1 } }
            self.key_events.CrossLeft = { { "Left" }, event = "MoveCross", args = { -1, 0 } }
            self.key_events.CrossRight = { { "Right" }, event = "MoveCross", args = { 1, 0 } }
            self.key_events.CrossNext = { { "Press" } }
        end
    end
    if Device:isTouchDevice() then
        -- a drag may end over the buttons: only its start must be on the page
        local anywhere = function() return self.dimen end
        self.ges_events = {
            PageTap = { GestureRange:new{ ges = "tap", range = function() return self.area end } },
            DragMove = { GestureRange:new{ ges = "pan", range = anywhere } },
            DragEnd = { GestureRange:new{ ges = "pan_release", range = anywhere } },
            DragFast = { GestureRange:new{ ges = "swipe", range = anywhere } },
            DragBent = { GestureRange:new{ ges = "multiswipe", range = anywhere } },
            HoldStart = { GestureRange:new{ ges = "hold", range = anywhere } },
            HoldMove = { GestureRange:new{ ges = "hold_pan", range = anywhere } },
            HoldEnd = { GestureRange:new{ ges = "hold_release", range = anywhere } },
            TwoFingers = {
                GestureRange:new{ ges = "outward_pan", range = anywhere },
                GestureRange:new{ ges = "inward_pan", range = anywhere },
                GestureRange:new{ ges = "two_finger_pan", range = anywhere },
                -- (fingers that rested before they moved: side by side; apart
                -- and together come as a hold_pan with a span, HoldMove)
                GestureRange:new{ ges = "two_finger_hold_pan", range = anywhere },
            },
            TwoFingersUp = {
                GestureRange:new{ ges = "two_finger_pan_release", range = anywhere },
                GestureRange:new{ ges = "two_finger_hold_pan_release", range = anywhere },
                GestureRange:new{ ges = "two_finger_hold_release", range = anywhere },
                -- (one of the two stayed where it was)
                GestureRange:new{ ges = "rotate", range = anywhere },
            },
            TwoFingersFast = {
                GestureRange:new{ ges = "spread", range = anywhere },
                GestureRange:new{ ges = "pinch", range = anywhere },
                GestureRange:new{ ges = "two_finger_swipe", range = anywhere },
            },
        }
    end
    self:layOut()
end

-- A row of buttons shares its width out evenly, and KOReader draws a label
-- smaller that is too long for its share. Where one is, each button is as wide
-- as its label asks, and what is left over is shared.
local function fitLabels(row, width)
    local Button = require("ui/widget/button")
    local room = width - Size.line.medium * (#row - 1)
    local wide, sum, longest = {}, 0, 0
    for i, def in ipairs(row) do
        local button = Button:new{ text = def.text, bordersize = 0, margin = 0, padding_h = Size.padding.button }
        wide[i] = button:getSize().w
        button:free()
        sum, longest = sum + wide[i], math.max(longest, wide[i])
    end
    if longest * #row <= room or sum > room then return end
    local more = math.floor((room - sum) / #row)
    for i, def in ipairs(row) do def.width = wide[i] + more end
end

--- Every widget for the screen as it is now, and the page drawn to fit it.
function PagePicker:layOut()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    local row = {}
    for _idx, page in ipairs(self.pages) do
        if self.view and self.view.fixed and page ~= self.view.page then
            -- the other page on the screen (a document that scrolls)
            row[#row + 1] = { text = T(_("Page %1"), page), callback = function() self:turnTo(page) end }
            break
        end
    end
    row[#row + 1] = { text = _("Whole page"), id = "whole", callback = function() self:take({ frame = Frame.whole() }) end }
    row[#row + 1] = { text = self.window and _("Zoom out") or _("Zoom in"), id = "zoom",
        enabled_func = function() return self.window ~= nil or self.frame ~= nil end,
        callback = function()
            if self.window then self:zoomOut() else self:zoomIn() end
        end }
    row[#row + 1] = { text = _("Cancel"), id = "close", callback = function() self:onClose() end }
    row[#row + 1] = { text = _("Use this area"), id = "use", enabled_func = function() return self.frame ~= nil end,
        callback = function() self:take(self.picked or { frame = self.frame }) end }
    local bar_width = sw - 2 * Size.padding.default
    fitLabels(row, bar_width)
    self.bar = ButtonTable:new{ width = bar_width, buttons = { row }, zero_sep = true, show_parent = self }
    -- The arrow keys move the frame's corners here: KOReader's row of buttons
    -- is handed every key first, moves its focus with them and presses the
    -- button that has it
    if self.cross then self.bar.key_events = {} end

    -- the help line keeps one height, so that the page never moves: the
    -- longest of its texts decides
    self.help_width = sw - 2 * Size.padding.large
    local help_h = 0
    local states = self.cross and { "key_tl", "key_br" } or { "empty", "guessed", "drawn", "nothing" }
    for _idx, state in ipairs(states) do
        local w = self:helpWidget(state)
        help_h = math.max(help_h, w:getSize().h)
        w:free()
    end
    self.help = CenterContainer:new{
        dimen = Geom:new{ w = sw, h = help_h + 2 * Size.padding.default },
        self:helpWidget(self.state),
    }

    local top, bar_h = self.help:getSize().h, self.bar:getSize().h
    self.area = Geom:new{ x = 0, y = top, w = sw, h = sh - top - bar_h }
    self:drawPage()
    self[1] = FrameContainer:new{
        background = Blitbuffer.COLOR_WHITE, bordersize = 0, padding = 0, margin = 0,
        width = sw, height = sh,
        VerticalGroup:new{
            align = "center",
            self.help,
            PageArea:new{ tool = self, dimen = self.area:copy() },
            self.bar,
        },
    }
end

-- The page, or the part of it in a zoomed view, drawn to fit its place
function PagePicker:drawPage()
    if self.page_bb then self.page_bb:free() end
    -- room for the frame's points where it reaches the page's edge
    local room = knob() + Size.border.thick
    self.room_w, self.room_h = self.area.w - 2 * room, self.area.h - 2 * room
    self.page_bb = self.view and self.view:draw(self.room_w, self.room_h, self.window)
    if self.page_bb then
        local w, h = self.page_bb:getWidth(), self.page_bb:getHeight()
        self.page_rect = Geom:new{ x = math.floor((self.area.w - w) / 2), y = self.area.y + math.floor((self.area.h - h) / 2),
            w = w, h = h }
    else
        self.page_rect = nil
    end
end

function PagePicker:helpWidget(state)
    return TextBoxWidget:new{
        text = PagePicker.helpText(state, self.view and self.view.finds),
        face = Font:getFace("x_smallinfofont"),
        width = self.help_width,
        alignment = "center",
    }
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- How large the whole page is, drawn as it is now
function PagePicker:pageSize()
    local r, win = self.page_rect, self.window
    if not win then return r.w, r.h end
    return r.w / (win.x1 - win.x0), r.h / (win.y1 - win.y0)
end

-- A place on the page as a place on the screen (outside the view too)
function PagePicker:toScreen(x, y)
    local r, win = self.page_rect, self.window
    local w, h = self:pageSize()
    return r.x + math.floor((x - (win and win.x0 or 0)) * w + 0.5), r.y + math.floor((y - (win and win.y0 or 0)) * h + 0.5)
end

-- The frame as a rectangle of the screen (in a zoomed view it can reach past it)
function PagePicker:onScreen(frame)
    local x0, y0 = self:toScreen(frame.x0, frame.y0)
    local x1, y1 = self:toScreen(frame.x1, frame.y1)
    return Geom:new{ x = x0, y = y0, w = math.max(1, x1 - x0), h = math.max(1, y1 - y0) }
end

-- One of the buffer's own ways to draw a rectangle, for as much of it as lies
-- in `within`
local function drawIn(within, bb, name, x, y, w, h, ...)
    local x0, y0 = math.max(within.x, x), math.max(within.y, y)
    local x1, y1 = math.min(within.x + within.w, x + w), math.min(within.y + within.h, y + h)
    if x1 > x0 and y1 > y0 then bb[name](bb, x0, y0, x1 - x0, y1 - y0, ...) end
end

function PagePicker:paintPage(bb)
    local r = self.page_rect
    if not r then return end
    bb:blitFrom(self.page_bb, r.x, r.y, 0, 0, r.w, r.h)
    local line = Size.border.thin
    bb:paintBorder(r.x - line, r.y - line, r.w + 2 * line, r.h + 2 * line, line, Blitbuffer.COLOR_DARK_GRAY)
    if not self.frame then return end
    if self.drag and self.drag_from and self.drag_from.word then
        -- from word to word: its lines in grey, as KOReader shows a selection
        -- (an older KOReader turns a selection over)
        local grey = bb.darkenRect and "darkenRect" or "invertRect"
        for _idx, box in ipairs(self.picked.boxes) do
            local b = self:onScreen(box)
            drawIn(r, bb, grey, b.x, b.y, b.w, b.h, 0.25)
        end
        return
    end
    local f = self:onScreen(self.frame)
    if not self.drag then
        -- what stays out is faded, beside the frame and in it (not while the
        -- finger moves: one more thing for a slow screen to draw)
        local by = 0.62
        drawIn(r, bb, "lightenRect", r.x, r.y, r.w, f.y - r.y, by)
        drawIn(r, bb, "lightenRect", r.x, f.y + f.h, r.w, r.y + r.h - f.y - f.h, by)
        drawIn(r, bb, "lightenRect", r.x, f.y, f.x - r.x, f.h, by)
        drawIn(r, bb, "lightenRect", f.x + f.w, f.y, r.x + r.w - f.x - f.w, f.h, by)
        for _idx, out in ipairs(self.picked and self.picked.out or {}) do
            local o = self:onScreen(out)
            drawIn(r, bb, "lightenRect", o.x, o.y, o.w, o.h, by)
        end
    end
    -- a black line with a white one on each side: seen on paper and on a photograph
    local thick = Size.border.thick
    local function outline(out, width, color)
        local x, y, w, h = f.x - out, f.y - out, f.w + 2 * out, f.h + 2 * out
        drawIn(self.area, bb, "paintRect", x, y, w, width, color)
        drawIn(self.area, bb, "paintRect", x, y + h - width, w, width, color)
        drawIn(self.area, bb, "paintRect", x, y, width, h, color)
        drawIn(self.area, bb, "paintRect", x + w - width, y, width, h, color)
    end
    outline(thick + line, thick + 2 * line, Blitbuffer.COLOR_WHITE)
    outline(thick, thick, Blitbuffer.COLOR_BLACK)
    if self.cross then
        self:paintCross(bb, f)
    elseif not self.drag then
        local k = knob()
        -- (a frame as small as a word: its points stand beside it, not on it)
        local aside = math.min(f.w, f.h) < 6 * k and k or 0
        for _idx, name in ipairs(Frame.POINTS) do
            local corner = #name == 2
            -- the middles of short sides would touch the corners
            local wide = name == "t" or name == "b"
            if corner or (wide and f.w or f.h) > 8 * k then
                local x, y = self:toScreen(Frame.point(self.frame, name))
                x = x + (name:find("l", 1, true) and -aside or name:find("r", 1, true) and aside or 0)
                y = y + (name:find("t", 1, true) and -aside or name:find("b", 1, true) and aside or 0)
                drawIn(self.area, bb, "paintRect", x - k - line, y - k - line, 2 * (k + line), 2 * (k + line), Blitbuffer.COLOR_WHITE)
                drawIn(self.area, bb, "paintRect", x - k, y - k, 2 * k, 2 * k, Blitbuffer.COLOR_BLACK)
            end
        end
    end
end

-- The cross that the arrow keys move, on the corner whose turn it is
function PagePicker:paintCross(bb, f)
    local x = self.cross == "tl" and f.x or f.x + f.w
    local y = self.cross == "tl" and f.y or f.y + f.h
    local half, thick = math.floor(Size.item.height_default / 2), Size.border.thick
    drawIn(self.area, bb, "invertRect", x - half, y - math.floor(thick / 2), 2 * half, thick)
    drawIn(self.area, bb, "invertRect", x - math.floor(thick / 2), y - half, thick, 2 * half)
end

-- Draw again after a change. `state` = the help line's new state (nil = as it
-- is): the whole screen when it changes, else the page alone.
function PagePicker:changed(state)
    if state and state ~= self.state then
        self.state = state
        self.help[1]:free()
        self.help[1] = self:helpWidget(state)
        UIManager:setDirty(self, "ui", self.dimen)
        return
    end
    -- (the bar too: Use this area wakes with the first frame)
    UIManager:setDirty(self, "ui", Geom:new{ x = 0, y = self.area.y, w = self.area.w, h = self.dimen.h - self.area.y })
end

--------------------------------------------------------------------------------
-- Nearer and farther
--------------------------------------------------------------------------------

-- The page's size when all of it is shown
function PagePicker:wholeSize()
    local zoom = math.min(self.room_w / self.view.w, self.room_h / self.view.h)
    return self.view.w * zoom, self.view.h * zoom
end

--- The page so many times larger than when all of it is shown, around a place;
--- hardly larger, or no number = all of it again.
function PagePicker:zoomTo(times, x, y)
    if not self.page_rect then return end
    if times and times >= 1.3 then
        local w, h = self:wholeSize()
        self.times = math.min(MOST, times)
        self.window = Frame.window(x, y, w * self.times, h * self.times, self.room_w, self.room_h)
    elseif self.window then
        self.times, self.window = nil, nil
    else
        return
    end
    self:layOut()
    -- (another picture: a clean refresh)
    UIManager:setDirty(self, "flashui", self.dimen)
end

-- How many times larger the page gets until a frame fills its share of the view
function PagePicker:timesFor(frame)
    local w, h = self:wholeSize()
    return FILL * math.min(self.room_w / ((frame.x1 - frame.x0) * w), self.room_h / ((frame.y1 - frame.y0) * h))
end

--- What is framed, as large as it goes with room around it for a finger. A
--- frame that is large already would hardly grow: there the page comes nearer
--- at the one of its points that is nearest to the last touch.
function PagePicker:zoomIn()
    local f = self.frame
    if not (self.page_rect and f) then return end
    local times = self:timesFor(f)
    if times >= 1.5 then return self:zoomTo(times, (f.x0 + f.x1) / 2, (f.y0 + f.y1) / 2) end
    local name = self.cross
    if not name then
        local at = self.touched or { x = f.x1, y = f.y1 }
        name = Frame.nearest(f, at.x, at.y, self:wholeSize())
    end
    self:zoomTo(STEP, Frame.point(f, name))
end

function PagePicker:zoomOut()
    self:zoomTo(nil)
end

-- So many times nearer than now (less than 1: farther), around a place or
-- around the middle of what is shown
function PagePicker:zoomBy(by, x, y)
    local win = self.window or Frame.whole()
    self:zoomTo((self.times or 1) * by, x or (win.x0 + win.x1) / 2, y or (win.y0 + win.y1) / 2)
end

-- In a zoomed view what was just moved, at x, y, keeps room around it for a
-- finger: the view goes along
function PagePicker:keepInView(x, y)
    if not self.window then return end
    local w, h = self:pageSize()
    self:moveWindow(Frame.follow(self.window, self.frame, x, y, reach() / w, reach() / h))
end

function PagePicker:moveWindow(window)
    if window == self.window then return end
    self.window = window
    self:drawPage()
    UIManager:setDirty(self, "flashui", self.area)
end

function PagePicker:onPageNearer()
    if not self.window then
        self:zoomIn()
    elseif self.cross then
        self:zoomBy(STEP, Frame.point(self.frame, self.cross))
    else
        self:zoomBy(STEP)
    end
    return true
end

function PagePicker:onPageFarther()
    self:zoomBy(1 / STEP)
    return true
end

--------------------------------------------------------------------------------
-- Fingers
--------------------------------------------------------------------------------

-- A place on the screen as a place on the page, 0 to 1 (outside the page: less
-- or more)
function PagePicker:onPage(pos)
    local r, win = self.page_rect, self.window
    local w, h = self:pageSize()
    return (win and win.x0 or 0) + (pos.x - r.x) / w, (win and win.y0 or 0) + (pos.y - r.y) / h
end

-- @param picked table|nil  what stands in it (page_capture.lua's head)
function PagePicker:setFrame(frame, state, picked)
    if picked and picked.words then
        -- (as small as the words are)
        frame = picked.frame
    else
        local w, h = self:pageSize()
        frame = Frame.atLeast(frame, smallest() / w, smallest() / h)
        if picked then picked.frame = frame end
    end
    self.frame, self.picked = frame, picked
    self.drawn = state == "drawn"
    self:changed(state)
end

-- One of the frame's points, moved to where the reader tapped
function PagePicker:movePoint(name, x, y)
    self:setFrame(Frame.move(self.frame, name, x, y), "drawn")
    self:keepInView(x, y)
end

--- A tap takes what is under the finger. A frame the reader drew is theirs,
--- though: beside one of its points the tap moves that point there, and so it does
--- where there is nothing to take.
--- @param word boolean|nil  a long press: the word, whatever it stands in
function PagePicker:touch(pos, word)
    local r = self.page_rect
    if not r or pos.x < r.x or pos.y < r.y or pos.x > r.x + r.w or pos.y > r.y + r.h then return end
    local x, y = self:onPage(pos)
    self.touched = { x = x, y = y }
    local name, distance
    if self.frame and self.drawn then
        local w, h = self:pageSize()
        if Frame.grab(self.frame, x, y, w, h, reach()) ~= "in" then
            -- (a tap in the middle of a frame is about what is in it, however
            -- near the points of a small one are)
            name, distance = Frame.nearest(self.frame, x, y, w, h)
            if distance <= reach() then return self:movePoint(name, x, y) end
        end
    end
    local found
    if word then found = self.view:held(x, y) else found = self.view:find(x, y) end
    if not found then
        if name then return self:movePoint(name, x, y) end
        return self:changed("nothing")
    end
    self:choose(found)
end

--- What a tap found, or another of its `choices`, is framed and taken.
function PagePicker:choose(found)
    if found.frame then
        self:setFrame(found.frame, "guessed", found)
        local win, f = self.window, self.frame
        if win and (f.x0 < win.x0 or f.y0 < win.y0 or f.x1 > win.x1 or f.y1 > win.y1) then
            -- it reaches past the zoomed view: all of it is shown
            self:zoomTo(math.min(self.times, self:timesFor(f)), (f.x0 + f.x1) / 2, (f.y0 + f.y1) / 2)
        end
    end
    self:take(found)
end

function PagePicker:onPageTap(_arg, ges)
    self:touch(ges.pos)
    return true
end

-- A drag starts: from a corner or a side of the frame it moves that one, from its
-- middle the frame as a whole, from beside it, or without one, it draws a new
-- frame. What a tap framed is a guess, though, and can be a whole block of text:
-- a drag in its middle draws a smaller one.
-- @param rested boolean|nil  the finger rested before it moved: on a word it goes
--   from that one to another, unless it holds a frame the reader drew
function PagePicker:startDrag(pos, rested)
    if not self.page_rect or not self.area:contains(pos) then return end
    local x, y = self:onPage(pos)
    local drag = { x = x, y = y, pos = Geom:new{ x = pos.x, y = pos.y, w = 0, h = 0 }, frame = self.frame, picked = self.picked }
    if self.frame then
        local w, h = self:pageSize()
        local name = Frame.grab(self.frame, x, y, w, h, reach())
        if name ~= "in" or self.drawn then drag.name = name end
        if name and name ~= "in" then drag.px, drag.py = Frame.point(self.frame, name) end
    end
    if rested and not (drag.name and self.drawn) then drag.word = self.view:wordAt(x, y) end
    self.drag_from = drag
end

-- The frame for a finger that has come to `pos`. What it moves goes as far as
-- the finger did, so it does not jump to it.
--- @return number x, number y  the place on the page that was moved
function PagePicker:dragTo(pos)
    local drag = self.drag_from
    local x, y = self:onPage(pos)
    if drag.word then
        -- (beside a line's end it is still about that line)
        drag.last = self.view:wordAt(x, y, 6) or drag.last or drag.word
        self.picked = self.view:between(drag.word, drag.last)
        self.frame = self.picked.frame
    elseif drag.name == "in" then
        self.frame = Frame.shift(drag.frame, x - drag.x, y - drag.y)
    elseif drag.name then
        x, y = drag.px + x - drag.x, drag.py + y - drag.y
        self.frame = Frame.move(drag.frame, drag.name, x, y)
    else
        self.frame = Frame.between(drag.x, drag.y, x, y)
    end
    return x, y
end

function PagePicker:isTap(pos)
    local from = self.drag_from.pos
    return math.abs(pos.x - from.x) < tapSize() and math.abs(pos.y - from.y) < tapSize()
end

-- The frame while the finger moves: its lines alone, a few times a second on an
-- e-ink screen (KOReader's own pace for a selection), and only the part of the
-- screen that changed
-- @param at_once boolean|nil  before the finger has moved
function PagePicker:dragging(start, pos, at_once)
    if not self.drag_from then self:startDrag(start) end
    if not self.drag_from then return end
    if not self.drag and self:isTap(pos) and not at_once then return end
    local now = time.now()
    if self.drag and now - self.drag < time.s(1 / (Screen.low_pan_rate and 5 or 30)) then return end
    local before = self.drag and self.frame or nil
    -- (the first time the fading around an older frame goes too: the whole page)
    local whole = not before
    self.drag = now
    self:dragTo(pos)
    local region = self:onScreen(self.frame)
    if whole then
        region = self.area
    else
        region = region:combine(self:onScreen(before))
        local edge = Size.border.thick + 2 * Size.border.thin
        region = Geom:new{ x = region.x - edge, y = region.y - edge, w = region.w + 2 * edge, h = region.h + 2 * edge }
        region = region:intersect(self.area)
    end
    UIManager:setDirty(self, "ui", region)
end

function PagePicker:dropDrag()
    self.drag, self.drag_from = nil, nil
end

-- A second finger came down: what the first one had begun to draw is taken back
function PagePicker:undoDrag()
    local moved, drag = self.drag, self.drag_from
    self:dropDrag()
    if not moved then return end
    self.frame, self.picked = drag.frame, drag.picked
    self:changed()
end

-- The finger is up: the frame stands, or it was a tap after all
function PagePicker:endDrag(start, pos)
    if not self.drag_from and start then self:startDrag(start) end
    local drag = self.drag_from
    if not drag then return end
    if not self.drag and self:isTap(pos) then
        self:dropDrag()
        return self:touch(pos)
    end
    local x, y = self:dragTo(pos)
    self:dropDrag()
    if drag.word then
        -- on one word alone: all that a touch there can mean is offered
        if drag.last == drag.word then
            self.frame, self.picked = drag.frame, drag.picked
            return self:touch(drag.pos, true)
        end
        self.touched = { x = x, y = y }
        return self:choose(self.picked)
    end
    self.touched = { x = x, y = y }
    -- (a new frame goes to the words' sides; one the reader moves stays where the
    -- finger left it)
    self:setFrame(self.frame, "drawn", not drag.name and self.view:fitted(self.frame) or nil)
    self:keepInView(x, y)
end

function PagePicker:onDragMove(_arg, ges)
    local start = ges.start_pos
    if not start and ges.relative then
        start = Geom:new{ x = ges.pos.x - ges.relative.x, y = ges.pos.y - ges.relative.y, w = 0, h = 0 }
    end
    self:dragging(start or ges.pos, ges.pos)
    return true
end

function PagePicker:onDragEnd(_arg, ges)
    self:endDrag(nil, ges.pos)
    return true
end

-- A fast drag ends as a swipe, whose place is where it began
function PagePicker:onDragFast(_arg, ges)
    self:endDrag(ges.pos, ges.end_pos or ges.pos)
    return true
end
PagePicker.onDragBent = PagePicker.onDragFast

-- A finger that rests before it moves
function PagePicker:onHoldStart(_arg, ges)
    self:dropDrag()
    self:startDrag(ges.pos, true)
    -- (the word shows while the finger rests, as on KOReader's own page)
    if self.drag_from and self.drag_from.word then self:dragging(ges.pos, ges.pos, true) end
    return true
end

function PagePicker:onHoldMove(_arg, ges)
    if ges.span then return self:onTwoFingers(nil, ges) end
    self:dragging(ges.start_pos or ges.pos, ges.pos)
    return true
end

function PagePicker:onHoldEnd(_arg, ges)
    self:endDrag(nil, ges.pos)
    return true
end

-- Two fingers: apart, the page comes nearer between them, together it goes back;
-- side by side they move a zoomed view.
function PagePicker:byTwoFingers(ges)
    if not self.page_rect then return end
    local kind = ges.ges
    local by = ges.span and ges.start_span and ges.start_span > 0 and ges.span / ges.start_span or nil
    if kind == "spread" or kind == "outward_pan" or kind == "hold_pan" and by and by > 1 then
        self:zoomBy(math.max(1.5, math.min(4, by or STEP)), self:onPage(ges.pos))
    elseif kind == "pinch" or kind == "inward_pan" or kind == "hold_pan" and by then
        self:zoomBy(math.min(1 / 1.5, by or 1 / STEP))
    elseif self.window and not ges.span then
        local from, to = ges.start_pos or ges.pos, ges.end_pos or ges.pos
        local w, h = self:pageSize()
        self:moveWindow(Frame.shift(self.window, (from.x - to.x) / w, (from.y - to.y) / h))
    end
end

-- KOReader names a quick one at its end. A slow one ends as a release that says
-- nothing (or as a turn, when one finger stayed): what it was is the last thing
-- said on the way
function PagePicker:onTwoFingers(_arg, ges)
    self:undoDrag()
    self.two_fingers = ges
    return true
end

function PagePicker:onTwoFingersUp()
    self:undoDrag()
    local ges = self.two_fingers
    self.two_fingers = nil
    if ges then self:byTwoFingers(ges) end
    return true
end

function PagePicker:onTwoFingersFast(_arg, ges)
    self:undoDrag()
    self.two_fingers = nil
    self:byTwoFingers(ges)
    return true
end

--------------------------------------------------------------------------------
-- Keys
--------------------------------------------------------------------------------

function PagePicker:onMoveCross(args)
    if not self.page_rect then return true end
    local w, h = self:pageSize()
    local step = Size.item.height_default / 4
    self.frame = Frame.step(self.frame, self.cross, args[1] * step / w, args[2] * step / h,
        smallest() / w, smallest() / h)
    self:changed()
    self:keepInView(Frame.point(self.frame, self.cross))
    return true
end

function PagePicker:onCrossNext()
    if not self.page_rect then return true end
    if self.cross == "br" then
        self:take(Frame.share(self.frame) > 0.98 and { frame = self.frame } or self.view:fitted(self.frame))
    else
        self.cross = "br"
        self:changed("key_br")
        self:keepInView(self.frame.x1, self.frame.y1)
    end
    return true
end

--------------------------------------------------------------------------------
-- The pick, and the end
--------------------------------------------------------------------------------

--- The picture of something that was picked; where none could be made the reader is
--- told.
--- @param view table  PageCapture.open's
--- @param what table  something to pick (page_capture.lua's head)
--- @return table|nil pick  PageCapture.take's, with `what`
function PagePicker.picture(view, what)
    local pick, err = PageCapture.take(view, what)
    if pick then
        pick.what = what
        return pick
    end
    logger.warn("KOAssistant: no picture of the page:", err)
    UIManager:show(require("ui/widget/infomessage"):new{
        text = _("The image could not be made."),
        timeout = 4,
    })
    return nil
end

--- The picture of something is made and handed on.
function PagePicker:take(what)
    local pick = self.view and PagePicker.picture(self.view, what)
    if pick then self.on_pick(pick, self) end
end

--- Where what is framed stands on the screen, for the menu beside it.
function PagePicker:boxes()
    return self.frame and self.page_rect and { self:onScreen(self.frame) } or nil
end

function PagePicker:turnTo(page)
    if self.view then self.view:free() end
    self.view = PageCapture.open(self.ui, page)
    self.window, self.times, self.picked = nil, nil, nil
    self.frame = self.cross and Frame.whole() or nil
    self.state = self.cross and "key_tl" or "empty"
    if self.cross then self.cross = "tl" end
    self:layOut()
    UIManager:setDirty(self, "flashui", self.dimen)
    self:lookAhead()
end

-- The page is looked at while the reader does: on a slow device that takes a
-- second or two, which the first tap would wait for
function PagePicker:lookAhead()
    UIManager:scheduleIn(0.3, function()
        if self.closed or not self.view then return end
        if self.drag_from or self.view:ahead() then self:lookAhead() end
    end)
end

function PagePicker:onShow()
    -- a page with pictures: a clean refresh, as a turned page gets
    UIManager:setDirty(self, function() return "flashui", self.dimen end)
    self:lookAhead()
    return true
end

--- Close the screen. Nothing is told: whoever closes it knows.
function PagePicker:close()
    if self.closed then return end
    self.closed = true
    UIManager:close(self)
end

function PagePicker:onClose()
    self:close()
    if self.on_cancel then self.on_cancel() end
    return true
end

function PagePicker:onCloseWidget()
    if self.moving then return end
    if self.page_bb then
        self.page_bb:free()
        self.page_bb, self.page_rect = nil, nil
    end
    if self.view then self.view:free() end
    UIManager:setDirty(nil, function() return "flashui", self.dimen end)
end

-- A device whose own sensor KOReader reads hands a turn to the window on top
-- alone, which turns the screen through the reader underneath; every window is
-- then told of the new size (below)
function PagePicker:onSetRotationMode(mode)
    local view = self.ui.view
    if view and view.onSetRotationMode then view:onSetRotationMode(mode) end
    return true
end

-- The new size is told to every window at once, and the windows underneath show
-- themselves anew: the tool is laid out after them and comes back on top
function PagePicker:onScreenResize()
    if self.resizing then return true end
    self.resizing = true
    UIManager:scheduleIn(0.3, function()
        self.resizing = nil
        if self.closed then return end
        -- (a menu on the pick was laid out for the other screen)
        if self.over then self.over() end
        self:dropDrag()
        local fixed = self.view and self.view.fixed
        if self.view then self.view:free() end
        self.view = PageCapture.open(self.ui, fixed and self.view.page or nil)
        self.window, self.times = nil, nil
        if not fixed then
            -- another screen holds another piece of a flowing book
            self.frame, self.picked = self.cross and Frame.whole() or nil, nil
            self.state = self.cross and "key_tl" or "empty"
            if self.cross then self.cross = "tl" end
        end
        self:layOut()
        self.moving = true
        UIManager:close(self)
        self.moving = nil
        UIManager:show(self)
    end)
    return true
end

--- Open the screen on the page in view.
--- @param ui table  the reader
--- @param opts table  { on_pick = function(pick, picker), on_cancel = function,
---   page = number, what = something to start with (page_capture.lua's head), view =
---   PageCapture.open's for that page, where one is there already }
--- @return table|nil picker  nil when no page is open
function PagePicker.show(ui, opts)
    if not PageCapture.pages(ui)[1] then return nil end
    local picker = PagePicker:new{
        ui = ui, page = opts.page, view = opts.view, frame = opts.what and opts.what.frame, picked = opts.what,
        on_pick = opts.on_pick, on_cancel = opts.on_cancel,
    }
    UIManager:show(picker)
    return picker
end

return PagePicker
