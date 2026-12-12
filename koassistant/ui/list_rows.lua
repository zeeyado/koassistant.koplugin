--[[
List rows with a second line.

Inside a row of KOReader's own list (Menu): the row's text in bold, a word
beside it in regular weight, a quiet word at the row's right end, and under
them one line of detail in a smaller size, cut at the row's end.

    Tamsin Vael  ·  Orchard warden                         Book 2
    … has come inland to mind the sea-orchard.

KOReader's list keeps building every row, so the touch zones, the focus line,
the paging and the keyboard shortcuts stay its own. Only what is drawn inside
a row that carries a spec is swapped, right after KOReader built the page; a
row without a spec is KOReader's row, untouched.

A row's spec sits on the list item beside its usual fields:

    item.list_row = {
        beside = "Orchard warden",  -- optional: after the text, "Name  ·  role"
        right  = "Book 2",          -- optional: a string, or a function giving one
        detail = "…",               -- optional: a string, or a function giving one
    }

Functions are called when the row is drawn, so a list of hundreds of rows
pays only for the page on screen. A list of such rows is shown with fewer
rows to a page than a list of names (perPage; a list shown on its own: fit),
every row the same height.
A row with a spec is its words alone: its right column (`mandatory`) and its
state widget are not drawn, and a row marked `dim` keeps its grey.

A heading over a group of such rows says so, and nothing else:

    item.list_row = { heading = true }

Its text is then written in regular weight, low on the line that opens the
group, with the white of its row above it: among rows whose texts are bold,
a bold heading would read as one more of them.

Nothing here knows what the rows are about: the caller words them.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local LeftContainer = require("ui/widget/container/leftcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local logger = require("koassistant.core.logger")

local ListRows = {}

-- KOReader's list writes a row's text in this face (MenuItem.font)
local FONT = "smallinfofont"
-- Between the row's text and the word beside it
local SEPARATOR = "  ·  "
-- The word at the right end never takes more of the row than this
local RIGHT_MAX_SHARE = 0.45

--- The sizes of a row's parts in a list written at `font_size`.
--- @return table { title, detail, right }
function ListRows.sizes(font_size)
    font_size = font_size or 18
    return {
        title = font_size,
        detail = math.max(font_size - 3, 10),
        right = math.max(font_size - 4, 10),
    }
end

local function lineHeight(size, bold)
    local w = TextWidget:new{ text = "A", face = Font:getFace(FONT, size), bold = bold, padding = 0 }
    local h = w:getSize().h
    w:free()
    return h
end

--- The height a row of two lines needs in a list written at `font_size`.
function ListRows.rowHeight(font_size, linesize)
    local sizes = ListRows.sizes(font_size)
    return lineHeight(sizes.title, true) + lineHeight(sizes.detail)
        + 2 * Size.span.vertical_default + (linesize or Size.line.medium)
end

--- How many rows of two lines a list shows on a page: as many as fit its
--- height, and never more than its rows of one line (`plain_perpage`: a
--- reader who set KOReader's lists to fewer, taller rows keeps them).
--- @param menu table A KOReader Menu that has been laid out once
--- @param plain_perpage number|nil
--- @return number|nil nil while the list has no height yet
function ListRows.perPage(menu, plain_perpage)
    if type(menu) ~= "table" then return nil end
    local available = menu.available_height
    -- A KOReader before v2024.07 keeps the list's height to itself: its rows
    -- times their height is that height, a few pixels short
    if type(available) ~= "number" and type(menu.perpage) == "number"
            and type(menu.item_dimen) == "table" and type(menu.item_dimen.h) == "number" then
        available = menu.perpage * menu.item_dimen.h
    end
    if type(available) ~= "number" or available <= 0 then return nil end
    local fit = math.max(1, math.floor(available / ListRows.rowHeight(menu.font_size, menu.linesize)))
    if type(plain_perpage) == "number" and plain_perpage >= 1 then
        fit = math.min(fit, plain_perpage)
    end
    return fit
end

local function value(v)
    if type(v) == "function" then return v() end
    return v
end

local function text(v)
    v = value(v)
    if type(v) == "string" and v:find("%S") then return (v:gsub("%s+", " ")) end
    return nil
end

-- A widget of one line set on the row's baseline: `above` empty pixels over
-- it, the rest of the line's height under it
local function onBaseline(widget, baseline, line_h)
    local above = math.max(baseline - widget:getBaseline(), 0)
    local below = math.max(line_h - above - widget:getSize().h, 0)
    if above == 0 and below == 0 then return widget end
    return VerticalGroup:new{
        align = "left",
        VerticalSpan:new{ width = above },
        widget,
        VerticalSpan:new{ width = below },
    }
end

-- A heading over the rows that follow it: the row's text alone, in regular
-- weight (the texts of the rows under it are bold), set low on the line that
-- opens its group, so the white of its own row parts the group from what
-- stands above. In the interface's direction, as KOReader writes the row.
local function dressHeading(row, frame, w, h)
    local caption = TextWidget:new{
        text = text(row.text) or "",
        face = Font:getFace(FONT, ListRows.sizes(row.font_size).title),
        fgcolor = row.dim and Blitbuffer.COLOR_DARK_GRAY or nil,
        padding = 0,
        max_width = w,
    }
    local caption_h = caption:getSize().h
    -- Over the row's own line, as far from it as a row's text is from its edge
    local below = math.min(Size.span.vertical_default + (row.linesize or Size.line.medium),
        math.max(h - caption_h, 0))
    local stock = frame[1]
    frame[1] = LeftContainer:new{
        dimen = Geom:new{ w = w, h = h },
        VerticalGroup:new{
            align = "left",
            VerticalSpan:new{ width = math.max(h - caption_h - below, 0) },
            caption,
            VerticalSpan:new{ width = below },
        },
    }
    if type(stock.free) == "function" then stock:free() end
end

-- Draw a row's spec inside the row KOReader built for it
local function dress(row)
    local spec = row.entry and row.entry.list_row
    local frame = row._underline_container
    if type(spec) ~= "table" or type(frame) ~= "table" or not frame[1] then return end
    local w, h = row.content_width, row.dimen and row.dimen.h
    if type(w) ~= "number" or type(h) ~= "number" or w <= 0 then return end

    if spec.heading then return dressHeading(row, frame, w, h) end

    local sizes = ListRows.sizes(row.font_size)
    -- The text, the word beside it and the line below are the caller's
    -- content, which need not be in the interface's language: each takes its
    -- direction from its own first letter, so a mark at its start or end
    -- stays there
    local title = TextWidget:new{
        text = text(row.text) or "",
        face = Font:getFace(FONT, sizes.title),
        bold = true,
        fgcolor = row.dim and Blitbuffer.COLOR_DARK_GRAY or nil,
        padding = 0,
        auto_para_direction = true,
    }
    local line_h, baseline = title:getSize().h, title:getBaseline()

    -- The word at the right end takes its place first; the text gets the rest
    local right
    local right_text = text(spec.right)
    if right_text then
        right = TextWidget:new{
            text = right_text,
            face = Font:getFace(FONT, sizes.right),
            fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            padding = 0,
            max_width = math.floor(w * RIGHT_MAX_SHARE),
        }
    end
    local room = w - (right and (right:getWidth() + Size.span.horizontal_default) or 0)
    title:setMaxWidth(room)

    local left = HorizontalGroup:new{ align = "top", title }
    local beside_text = text(spec.beside)
    -- The word beside the text takes what the text left, when that is enough
    -- to read a word in (two line heights: a separator and a few letters)
    local rest = room - title:getWidth()
    if beside_text and rest >= 2 * line_h then
        -- The separator is a widget of its own: it stands between the two
        -- whichever way each of them reads
        local separator = TextWidget:new{
            text = SEPARATOR,
            face = Font:getFace(FONT, sizes.title),
            padding = 0,
        }
        local beside = TextWidget:new{
            text = beside_text,
            face = Font:getFace(FONT, sizes.title),
            padding = 0,
            auto_para_direction = true,
            max_width = rest - separator:getWidth(),
        }
        table.insert(left, onBaseline(separator, baseline, line_h))
        table.insert(left, onBaseline(beside, baseline, line_h))
    end

    local line_dimen = Geom:new{ w = w, h = line_h }
    local title_line = OverlapGroup:new{
        dimen = line_dimen:copy(),
        LeftContainer:new{ dimen = line_dimen:copy(), left },
    }
    if right then
        table.insert(title_line, RightContainer:new{
            dimen = line_dimen:copy(),
            onBaseline(right, baseline, line_h),
        })
    end

    local lines = VerticalGroup:new{ align = "left", title_line }
    local detail_text = text(spec.detail)
    -- A row too low for two lines (a list set to many rows a page) keeps the first
    if detail_text and h >= line_h + lineHeight(sizes.detail) then
        table.insert(lines, TextWidget:new{
            text = detail_text,
            face = Font:getFace(FONT, sizes.detail),
            padding = 0,
            auto_para_direction = true,
            max_width = w,
        })
    end

    local stock = frame[1]
    frame[1] = LeftContainer:new{ dimen = Geom:new{ w = w, h = h }, lines }
    if type(stock.free) == "function" then stock:free() end
end

local warned = false

--- Make a list draw the rows that carry a spec. Once per list.
--- @param menu table A KOReader Menu
function ListRows.install(menu)
    if not menu or rawget(menu, "_list_rows") then return end
    menu._list_rows = true
    local build = menu.updateItems
    menu.updateItems = function(self, ...)
        build(self, ...)
        for _idx, row in ipairs(self.item_group or {}) do
            if type(row.entry) == "table" and row.entry.list_row then
                -- The one place that leans on how KOReader builds a row: a
                -- row that cannot be redrawn stays the row KOReader built
                local ok, err = pcall(dress, row)
                if not ok and not warned then
                    warned = true
                    logger.warn("KOAssistant: a list row could not be drawn with its second line:", err)
                end
            end
        end
    end
end

--- A list shown on its own (a results window, a picker), built already:
--- when any of its rows carries a spec, draw them and give its pages as many
--- rows as two lines allow. A list with no such row is left as it was built.
--- (A list whose pages differ, like a browser's, calls install once and
--- states perPage page by page.)
--- @param menu table A KOReader Menu, after Menu:new
function ListRows.fit(menu)
    if type(menu) ~= "table" then return end
    local has_lines = false
    for _idx, item in ipairs(menu.item_table or {}) do
        if type(item) == "table" and item.list_row then has_lines = true break end
    end
    if not has_lines then return end
    ListRows.install(menu)
    local fit = ListRows.perPage(menu, menu.perpage)
    if fit then menu.items_per_page = fit end
    menu:updateItems(1)
end

return ListRows
