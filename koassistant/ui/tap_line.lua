--[[--
A grey line under a popup's rows that takes a tap.

It states what a standing setting does to the pick above it, and the tap goes
to that setting's own picker or to its sentence: the X-Ray creation form's
spoiler protection and small-model lines, the picture popup's kept-look line.
Never a button among the choices, shown only while it applies, and built this
one way everywhere (the popups' text budget counts its lines).
]]

local TapLine = {}

--- The line as a widget, for the caller's column.
--- @param o table { text, face, width, on_tap = function() }
--- @return table widget its gesture is named TapLine
function TapLine.new(o)
    local Blitbuffer = require("ffi/blitbuffer")
    local Geom = require("ui/geometry")
    local GestureRange = require("ui/gesturerange")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local line = InputContainer:new{
        TextBoxWidget:new{
            text = o.text, face = o.face, width = o.width,
            fgcolor = Blitbuffer.COLOR_DARK_GRAY,
        },
    }
    line.ges_events = { TapLine = { GestureRange:new{
        ges = "tap",
        range = function() return line.dimen or Geom:new{ w = 0, h = 0 } end,
    } } }
    function line:onTapLine()
        o.on_tap()
        return true
    end
    return line
end

return TapLine
