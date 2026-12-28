--[[--
The tabs at the top of a window: "For this book | Global" and their like, one way
for every window that has them (BookSettings.layeredRows, which every setting of a
book's goes through, and the few windows with rows of their own).

    +---------------+
    | For this book |      Global
    +               +-----------------

What the window shows is what the tab in the frame stands for: the thing's own value
first, the one for all last.

A row of tabs is a row of KOReader's button window like any other (Tabs.row), one
button to a tab, and Tabs.dress draws it so: the shown one in a frame that is open
towards the rows under it, on a line that runs on under the others, as KOReader draws
the tabs of its own menus. In a KOReader whose window is built another way the two
buttons stay as they are, the shown one in bold.

@module koassistant.ui.tabs
]]

local Tabs = {}

--- The row, for a ButtonDialog's `buttons`.
-- @param list { { text, active = it is the one that is shown, callback }, ... }, in
--   their order. A tap on the shown one does nothing
function Tabs.row(list)
    local row = { tabs = true }
    for i, tab in ipairs(list) do
        row[i] = {
            text = tab.text, tab = tab.active and "shown" or "other",
            font_bold = tab.active == true, no_vertical_sep = true,
            callback = function() if not tab.active then tab.callback() end end,
        }
    end
    return row
end

-- What takes the place of the line under the row: that line, and the frame of the shown
-- tab, whose button has been painted by then and knows where it stands. Both run on to
-- the window's border, which is the outer side of a tab beside it
local function edge(line, tab, first, last)
    local Blitbuffer = require("ffi/blitbuffer")
    local Size = require("ui/size")
    local black = Blitbuffer.COLOR_BLACK
    local thick = math.max(Size.line.thick, line.dimen.h)
    local Edge = require("ui/widget/widget"):extend{ dimen = line.dimen }
    function Edge:paintTo(bb, x, y)
        -- (its sides stand where the lines between two buttons do, in the rows under it)
        local left, right = tab.dimen.x - Size.line.medium, tab.dimen.x + tab.dimen.w
        -- (KOReader's window keeps its rows this far from its border)
        local from, to = x - Size.padding.button, x + self.dimen.w + Size.padding.button
        local top, bottom = tab.dimen.y - Size.span.vertical_default, y + self.dimen.h
        if first then left = from else
            bb:paintRect(from, bottom - thick, left - from, thick, black)
            bb:paintRect(left, top, thick, bottom - top, black)
        end
        if last then right = to else
            bb:paintRect(right, bottom - thick, to - right, thick, black)
            bb:paintRect(right, top, thick, bottom - top, black)
        end
        bb:paintRect(left, top, right - left, thick, black)
    end
    return Edge:new{}
end

local function draw(dialog)
    local container = dialog.buttontable and dialog.buttontable.container
    if type(container) ~= "table" then return end
    -- (the empty rows, KOReader's double lines, are not in its layout)
    local n, row = 0, nil
    for _idx, buttons in ipairs(dialog.buttons) do
        if #buttons > 0 then n = n + 1 end
        if buttons.tabs then row = buttons break end
    end
    local widgets = row and dialog.buttontable.buttons_layout[n]
    if not widgets then return end
    for i = 1, #container do
        if container[i][1] == widgets[1] then
            local line = container[i + 2]
            if not (line and line.dimen) then return end
            for j, tab in ipairs(row) do
                if tab.tab == "shown" then
                    container[i + 2] = edge(line, widgets[j], j == 1, j == #row)
                    -- (KOReader paints a tapped button again, over the frame's sides)
                    widgets[j].callback = nil
                end
            end
            -- The gray line between the window's words and its rows would run along the
            -- frame's upper side
            local above = i <= 2 and dialog.movable and dialog.movable[1][1][2]
            if above and above.background then above.background = require("ffi/blitbuffer").COLOR_WHITE end
            return
        end
    end
end

--- Draws a window's row of tabs as tabs, now and whenever the window lays itself out
--- again (a text put in, another title). A window without such a row stays as it is.
-- @param dialog KOReader's ButtonDialog
function Tabs.dress(dialog)
    local init = dialog.init
    function dialog.init(this)
        init(this)
        draw(this)
    end
    draw(dialog)
end

return Tabs
