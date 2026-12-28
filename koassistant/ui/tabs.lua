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
the tabs of its own menus. Where the window goes on under what the tabs hold, the last
row of that carries `tabs_end = true`, and the line under it is drawn black too: what
is above it changes with the tab, what is under it does not. In a KOReader whose window
is built another way the two buttons stay as they are, the shown one in bold.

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

-- Something drawn in the place of a line between two rows
-- @param paint function(bb, from, to, bottom, thick): from the window's border to its
--   border, `bottom` = where that line ends, `thick` = as thick as a line of a tab's
local function inPlaceOf(line, paint)
    local Size = require("ui/size")
    local thick = math.max(Size.line.thick, line.dimen.h)
    local Drawn = require("ui/widget/widget"):extend{ dimen = line.dimen }
    function Drawn:paintTo(bb, x, y)
        -- (KOReader's window keeps its rows this far from its border)
        paint(bb, x - Size.padding.button, x + self.dimen.w + Size.padding.button, y + self.dimen.h, thick)
    end
    return Drawn:new{}
end

-- What takes the place of the line under the tabs: that line, and the frame of the shown
-- tab, whose button has been painted by then and knows where it stands. Both run on to
-- the window's border, which is the outer side of a tab beside it
local function edge(line, tab, first, last)
    local Size = require("ui/size")
    local black = require("ffi/blitbuffer").COLOR_BLACK
    return inPlaceOf(line, function(bb, from, to, bottom, thick)
        -- (its sides stand where the lines between two buttons do, in the rows under it)
        local left, right = tab.dimen.x - Size.line.medium, tab.dimen.x + tab.dimen.w
        local top = tab.dimen.y - Size.span.vertical_default
        if first then left = from else
            bb:paintRect(from, bottom - thick, left - from, thick, black)
            bb:paintRect(left, top, thick, bottom - top, black)
        end
        if last then right = to else
            bb:paintRect(right, bottom - thick, to - right, thick, black)
            bb:paintRect(right, top, thick, bottom - top, black)
        end
        bb:paintRect(left, top, right - left, thick, black)
    end)
end

-- The line that ends what the tabs hold
local function ending(line)
    local black = require("ffi/blitbuffer").COLOR_BLACK
    return inPlaceOf(line, function(bb, from, to, bottom, thick)
        bb:paintRect(from, bottom - thick, to - from, thick, black)
    end)
end

-- A marked row in KOReader's button window, as it is laid out: the window's parts, the
-- place of the row's line among them, the row, its buttons as they are drawn, and its own
-- place. Nil where there is no such row, or the window is built another way
local function rowWith(dialog, mark)
    local container = dialog.buttontable and dialog.buttontable.container
    if type(container) ~= "table" then return nil end
    -- (the empty rows, KOReader's double lines, are not in its layout)
    local n, row = 0, nil
    for _idx, buttons in ipairs(dialog.buttons) do
        if #buttons > 0 then n = n + 1 end
        if buttons[mark] then row = buttons break end
    end
    local widgets = row and dialog.buttontable.buttons_layout[n]
    if not (widgets and widgets[1]) then return nil end
    for i = 1, #container do
        if container[i][1] == widgets[1] then
            local line = container[i + 2]
            if not (line and line.dimen) then return nil end
            return container, i + 2, row, widgets, i
        end
    end
end

local function draw(dialog)
    local container, at, row, widgets, i = rowWith(dialog, "tabs")
    if not container then return end
    for j, tab in ipairs(row) do
        if tab.tab == "shown" then
            container[at] = edge(container[at], widgets[j], j == 1, j == #row)
            -- (KOReader paints a tapped button again, over the frame's sides)
            widgets[j].callback = nil
        end
    end
    -- The gray line between the window's words and its rows would run along the
    -- frame's upper side
    local above = i <= 2 and dialog.movable and dialog.movable[1][1][2]
    if above and above.background then above.background = require("ffi/blitbuffer").COLOR_WHITE end
    -- What the tabs hold ends here
    container, at = rowWith(dialog, "tabs_end")
    if container then container[at] = ending(container[at]) end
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
