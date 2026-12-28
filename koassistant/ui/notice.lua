--[[--
A notice of ours: KOReader's own (the small line at the top of the screen that goes
away by itself), with a second line where the text is wider than the screen.

KOReader's Notification has one line and cuts off what does not fit on it. A name in the
text or a translation often does not. Here such a text goes on to a second line, and only
what is longer than that ends in "…". Everything else is KOReader's: the look, the place
under the notices that are there already, how it goes away, its list of past messages.

It is made and shown as KOReader's is:

    UIManager:show(Notice:new{ text = ..., timeout = ... })

@module koassistant.ui.notice
]]

local Notice = {}

-- A notice of two lines stays at least this long, in seconds (KOReader's one line: 2)
local TWO_LINES_STAY = 4

-- Two lines in the place of the one that is cut off. A KOReader whose notice is built in
-- another way keeps its own.
local function takeSecondLine(notice)
    local frame, column, places = notice.frame, notice[1], notice._shown_list
    local line = frame and frame[1] and frame[1][1]
    if not (line and line.isTruncated and line:isTruncated() and line.max_width) then return end
    if not (column and column[2] == frame and column.resetLayout and places) then return end

    -- (KOReader's width for the line leaves out the frame's border: a line that is cut off
    -- ends before it, a box is as wide as it is told)
    local width = line.max_width - 2 * (frame.bordersize or 0)
    local function box(height)
        return require("ui/widget/textboxwidget"):new{
            text = notice.text, face = notice.face, alignment = "center", width = width,
            height = height, height_overflow_show_ellipsis = height ~= nil,
        }
    end
    local text = box()
    local room = 2 * text:getLineHeight()
    if text:getSize().h > room then
        text:free()
        text = box(room)
    end
    line:free()
    frame[1] = text
    column:resetLayout()
    if notice.timeout then notice.timeout = math.max(notice.timeout, TWO_LINES_STAY) end

    -- KOReader puts the next notice one place further down, and a place is one line high:
    -- this one takes two, until it goes
    local second, since = #places + 1, require("ui/uimanager"):getTime()
    places[second] = since
    local onCloseWidget = notice.onCloseWidget
    notice.onCloseWidget = function(self)
        if places[second] == since then places[second] = false end
        return onCloseWidget(self)
    end
end

--- @param o table what KOReader's Notification:new takes
--- @return table KOReader's notice
function Notice:new(o)
    local notice = require("ui/widget/notification"):new(o)
    takeSecondLine(notice)
    return notice
end

return Notice
