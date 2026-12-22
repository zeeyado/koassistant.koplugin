--[[--
Select from Page (B085): the screen on which a reader picks what a model is to
look at. The whole page is shown once more, a drag across it draws a frame, a
tap frames the thing under the finger, and in an EPUB a tap on a picture takes
that picture itself.

    PagePicker.show(ui, { on_pick = function(pick, picker) ... end })

`pick` is what PageCapture.take gives: { record = what a message carries for the
picture, bb = the picture (whoever takes the pick frees it) }. The screen stays
open under whatever `on_pick` shows, so that a reader who closes that is back at
the frame; `picker:close()` ends it.

The page is drawn here and not shown by KOReader's own view, so the screen can
open on top of any window (the input window, a chat) without closing it and
without moving the book. The frame is kept in shares of the page
(page_frame.lua), so it stays where it is when the screen turns.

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
local NAME = _("Select from Page")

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
    frame = nil,          -- a frame to start with
    on_pick = nil,
    over = nil,           -- a function that closes what stands on top (the menu on a pick)
    covers_fullscreen = true,
}

PagePicker.NAME = NAME

-- How near a finger must be to one of the frame's points to move it: about the
-- width of a fingertip
local function reach() return Screen:scaleBySize(36) end
-- A drag shorter than this is a tap
local function tapSize() return Screen:scaleBySize(10) end
-- The smallest frame
local function smallest() return Screen:scaleBySize(20) end
-- The square on each of the frame's points
local function knob() return Screen:scaleBySize(7) end

--- The line of help for what the screen shows: `state` is "empty", "guessed",
--- "drawn", "nothing", "key_tl" or "key_br", `finds` what a tap may find
--- (PageCapture.open).
function PagePicker.helpText(state, finds)
    if state == "guessed" then
        return _("Framed what you tapped. Drag a corner to change it, or drag across something else.")
    elseif state == "drawn" then
        return _("Drag a corner to change the frame, or drag across something else.")
    elseif state == "nothing" then
        return _("Nothing to frame there. Drag across what you want.")
    elseif state == "key_tl" then
        return _("Move the upper left corner with the arrow keys, then press the middle key.")
    elseif state == "key_br" then
        return _("Now the lower right corner. The middle key uses what is inside.")
    elseif finds == "part" then
        return _("Drag across what you want. A tap on a picture or a table frames it.")
    elseif finds == "picture" then
        return _("Drag across what you want. A tap on a picture takes that picture.")
    end
    return _("Drag across what you want.")
end

function PagePicker:init()
    self.pages = PageCapture.pages(self.ui)
    self.view = PageCapture.open(self.ui, self.page or self.pages[1])
    self.state = self.frame and "drawn" or "empty"
    self.drawn = self.frame ~= nil
    if Device:hasDPad() and not Device:isTouchDevice() then
        self.frame = self.frame or Frame.whole()
        self.cross = "tl"
        self.state = "key_tl"
    end
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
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
        }
    end
    self:layOut()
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
    row[#row + 1] = { text = _("Whole page"), id = "whole", callback = function() self:take(Frame.whole()) end }
    row[#row + 1] = { text = _("Cancel"), id = "close", callback = function() self:onClose() end }
    row[#row + 1] = { text = _("Use this area"), id = "use", enabled_func = function() return self.frame ~= nil end,
        callback = function() self:take(self.frame) end }
    self.bar = ButtonTable:new{ width = sw - 2 * Size.padding.default, buttons = { row }, zero_sep = true, show_parent = self }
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
    if self.page_bb then self.page_bb:free() end
    -- room for the frame's points where it reaches the page's edge
    local room = knob() + Size.border.thick
    self.page_bb = self.view and self.view:draw(sw - 2 * room, self.area.h - 2 * room)
    if self.page_bb then
        local w, h = self.page_bb:getWidth(), self.page_bb:getHeight()
        self.page_rect = Geom:new{ x = math.floor((sw - w) / 2), y = top + math.floor((self.area.h - h) / 2), w = w, h = h }
    else
        self.page_rect = nil
    end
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

-- The frame as a rectangle of the screen
function PagePicker:onScreen(frame)
    local r = self.page_rect
    local x0, y0 = math.floor(frame.x0 * r.w + 0.5), math.floor(frame.y0 * r.h + 0.5)
    local x1, y1 = math.floor(frame.x1 * r.w + 0.5), math.floor(frame.y1 * r.h + 0.5)
    return Geom:new{ x = r.x + x0, y = r.y + y0, w = math.max(1, x1 - x0), h = math.max(1, y1 - y0) }
end

function PagePicker:paintPage(bb)
    local r = self.page_rect
    if not r then return end
    bb:blitFrom(self.page_bb, r.x, r.y, 0, 0, r.w, r.h)
    local line = Size.border.thin
    bb:paintBorder(r.x - line, r.y - line, r.w + 2 * line, r.h + 2 * line, line, Blitbuffer.COLOR_DARK_GRAY)
    if not self.frame then return end
    local f = self:onScreen(self.frame)
    if not self.drag then
        -- what stays out is faded (not while the finger moves: one more thing
        -- for a slow screen to draw)
        local by = 0.62
        bb:lightenRect(r.x, r.y, r.w, f.y - r.y, by)
        bb:lightenRect(r.x, f.y + f.h, r.w, r.y + r.h - f.y - f.h, by)
        bb:lightenRect(r.x, f.y, f.x - r.x, f.h, by)
        bb:lightenRect(f.x + f.w, f.y, r.x + r.w - f.x - f.w, f.h, by)
    end
    -- a black line with a white one on each side: seen on paper and on a photograph
    local thick = Size.border.thick
    bb:paintBorder(f.x - thick - line, f.y - thick - line, f.w + 2 * (thick + line), f.h + 2 * (thick + line),
        thick + 2 * line, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(f.x - thick, f.y - thick, f.w + 2 * thick, f.h + 2 * thick, thick, Blitbuffer.COLOR_BLACK)
    if self.cross then
        self:paintCross(bb, f)
    elseif not self.drag then
        local k = knob()
        for _idx, name in ipairs(Frame.POINTS) do
            local corner = #name == 2
            -- the middles of short sides would touch the corners
            local wide = name == "t" or name == "b"
            if corner or (wide and f.w or f.h) > 8 * k then
                local px, py = Frame.point(self.frame, name)
                local x, y = r.x + math.floor(px * r.w + 0.5), r.y + math.floor(py * r.h + 0.5)
                bb:paintRect(x - k - line, y - k - line, 2 * (k + line), 2 * (k + line), Blitbuffer.COLOR_WHITE)
                bb:paintRect(x - k, y - k, 2 * k, 2 * k, Blitbuffer.COLOR_BLACK)
            end
        end
    end
end

-- The cross that the arrow keys move, on the corner whose turn it is
function PagePicker:paintCross(bb, f)
    local x = self.cross == "tl" and f.x or f.x + f.w
    local y = self.cross == "tl" and f.y or f.y + f.h
    local half, thick = math.floor(Size.item.height_default / 2), Size.border.thick
    bb:invertRect(x - half, y - math.floor(thick / 2), 2 * half, thick)
    bb:invertRect(x - math.floor(thick / 2), y - half, thick, 2 * half)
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
-- Fingers
--------------------------------------------------------------------------------

-- A place on the screen as a place on the page, 0 to 1 (outside the page: less
-- or more)
function PagePicker:onPage(pos)
    local r = self.page_rect
    return (pos.x - r.x) / r.w, (pos.y - r.y) / r.h
end

function PagePicker:setFrame(frame, state)
    self.frame = Frame.atLeast(frame, smallest() / self.page_rect.w, smallest() / self.page_rect.h)
    self.drawn = state == "drawn"
    self:changed(state)
end

--- A tap: beside one of the frame's points it moves that point there; anywhere
--- else it frames (or takes) the thing under the finger. Where there is no thing
--- it moves the nearest point of a frame the reader drew, and leaves a guessed
--- one as it is.
function PagePicker:touch(pos)
    if not self.page_rect then return end
    local r = self.page_rect
    local x, y = self:onPage(pos)
    if x < 0 or x > 1 or y < 0 or y > 1 then return end
    local name, distance
    if self.frame then
        name, distance = Frame.nearest(self.frame, x, y, r.w, r.h)
        if distance <= reach() then
            return self:setFrame(Frame.move(self.frame, name, x, y), "drawn")
        end
    end
    local found = self.view:find(x, y)
    if found and found.item then
        return self:taken(PageCapture.take(self.view, found))
    elseif found and found.frame then
        return self:setFrame(found.frame, "guessed")
    elseif name and self.drawn then
        return self:setFrame(Frame.move(self.frame, name, x, y), "drawn")
    end
    self:changed("nothing")
end

function PagePicker:onPageTap(_arg, ges)
    self:touch(ges.pos)
    return true
end

-- A drag starts: from one of the frame's points it moves that point, from
-- anywhere else it draws a new frame
function PagePicker:startDrag(pos)
    if not self.page_rect or not self.area:contains(pos) then return end
    local x, y = self:onPage(pos)
    local drag = { x = x, y = y, pos = Geom:new{ x = pos.x, y = pos.y, w = 0, h = 0 } }
    if self.frame then
        local name, distance = Frame.nearest(self.frame, x, y, self.page_rect.w, self.page_rect.h)
        if distance <= reach() then
            drag.name, drag.frame = name, self.frame
            drag.px, drag.py = Frame.point(self.frame, name)
        end
    end
    self.drag_from = drag
end

function PagePicker:dragTo(pos)
    local drag = self.drag_from
    local x, y = self:onPage(pos)
    if drag.name then
        -- the point goes as far as the finger did, so it does not jump to it
        self.frame = Frame.move(drag.frame, drag.name, drag.px + x - drag.x, drag.py + y - drag.y)
    else
        self.frame = Frame.between(drag.x, drag.y, x, y)
    end
end

function PagePicker:isTap(pos)
    local from = self.drag_from.pos
    return math.abs(pos.x - from.x) < tapSize() and math.abs(pos.y - from.y) < tapSize()
end

-- The frame while the finger moves: its lines alone, a few times a second on an
-- e-ink screen (KOReader's own pace for a selection), and only the part of the
-- screen that changed
function PagePicker:dragging(start, pos)
    if not self.drag_from then self:startDrag(start) end
    if not self.drag_from then return end
    if not self.drag and self:isTap(pos) then return end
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
    end
    UIManager:setDirty(self, "ui", region)
end

function PagePicker:dropDrag()
    self.drag, self.drag_from = nil, nil
end

-- The finger is up: the frame stands, or it was a tap after all
function PagePicker:endDrag(start, pos)
    if not self.drag_from and start then self:startDrag(start) end
    if not self.drag_from then return end
    if not self.drag and self:isTap(pos) then
        self:dropDrag()
        return self:touch(pos)
    end
    self:dragTo(pos)
    self:dropDrag()
    self:setFrame(self.frame, "drawn")
end

function PagePicker:onDragMove(_arg, ges)
    local start = ges.start_pos
    if not start and ges.relative then
        start = { x = ges.pos.x - ges.relative.x, y = ges.pos.y - ges.relative.y }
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
    self:startDrag(ges.pos)
    return true
end

function PagePicker:onHoldMove(_arg, ges)
    self:dragging(ges.start_pos or ges.pos, ges.pos)
    return true
end

function PagePicker:onHoldEnd(_arg, ges)
    self:endDrag(nil, ges.pos)
    return true
end

--------------------------------------------------------------------------------
-- Keys
--------------------------------------------------------------------------------

function PagePicker:onMoveCross(args)
    if not self.page_rect then return true end
    local r = self.page_rect
    local step = Size.item.height_default / 4
    self.frame = Frame.step(self.frame, self.cross, args[1] * step / r.w, args[2] * step / r.h,
        smallest() / r.w, smallest() / r.h)
    self:changed()
    return true
end

function PagePicker:onCrossNext()
    if not self.page_rect then return true end
    if self.cross == "br" then
        self:take(self.frame)
    else
        self.cross = "br"
        self:changed("key_br")
    end
    return true
end

--------------------------------------------------------------------------------
-- The pick, and the end
--------------------------------------------------------------------------------

function PagePicker:take(frame)
    if not (self.view and frame) then return end
    self:taken(PageCapture.take(self.view, { frame = frame }))
end

function PagePicker:taken(pick, err)
    if pick then
        self.on_pick(pick, self)
        return
    end
    logger.warn("KOAssistant: no picture of the page:", err)
    UIManager:show(require("ui/widget/infomessage"):new{
        text = _("The picture could not be made."),
        timeout = 4,
    })
end

function PagePicker:turnTo(page)
    if self.view then self.view:free() end
    self.view = PageCapture.open(self.ui, page)
    self.frame = self.cross and Frame.whole() or nil
    self.state = self.cross and "key_tl" or "empty"
    if self.cross then self.cross = "tl" end
    self:layOut()
    UIManager:setDirty(self, "flashui", self.dimen)
end

function PagePicker:onShow()
    -- a page with pictures: a clean refresh, as a turned page gets
    UIManager:setDirty(self, function() return "flashui", self.dimen end)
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
        if not fixed then
            -- another screen holds another piece of a flowing book
            self.frame = self.cross and Frame.whole() or nil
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
---   page = number, frame = a frame to start with }
--- @return table|nil picker  nil when no page is open
function PagePicker.show(ui, opts)
    if not PageCapture.pages(ui)[1] then return nil end
    local picker = PagePicker:new{
        ui = ui, page = opts.page, frame = opts.frame, on_pick = opts.on_pick, on_cancel = opts.on_cancel,
    }
    UIManager:show(picker)
    return picker
end

return PagePicker
