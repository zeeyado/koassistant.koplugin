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
pays only for the page on screen; `detail` is handed the number of lines the
row shows of it (1 or 2), so a caller can word more for a taller row. A list
of such rows is shown with fewer rows to a page than a list of names (perPage;
a list shown on its own: fit), every row the same height.

A list takes one of three looks (LOOKS), named on the list itself as
`menu.list_rows_look` (fit takes it as its second argument): "compact", the
rows as close as their two lines allow; "roomy", the row's text two points
larger with white around the lines; "two_lines", the larger text over a detail
of up to two lines, cut with a mark where it runs on. A list that names none
is compact.
A row with a spec is its words alone: its right column (`mandatory`) and its
state widget are not drawn, and a row marked `dim` keeps its grey.

A heading over a group of such rows says so, and nothing else:

    item.list_row = { heading = true }

Its text is then written in regular weight, low on the line that opens the
group, with the white of its row above it: among rows whose texts are bold,
a bold heading would read as one more of them.

KOReader's own word at a row's right end (`mandatory`, a list without second
lines) is fitted here too: one text as its row is made (fitRight), or every
row's by the list itself, as it draws them (updateItems).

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
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = require("device").screen
local logger = require("koassistant.core.logger")

local ListRows = {}

-- KOReader's list writes a row's text in this face (MenuItem.font), the word
-- at its right end in the other (MenuItem.infont); a full page of ours has
-- them at these sizes
local FONT, RIGHT_FONT = "smallinfofont", "infont"
local TEXT_SIZE, RIGHT_SIZE = 18, 14
-- Between the row's text and the word beside it
local SEPARATOR = "  ·  "
-- The word at the right end never takes more of the row than this
local RIGHT_MAX_SHARE = 0.45
-- A list keeps its rows when the screen turns: one cut for the wide side never
-- takes more than this of the narrow one
local TURNED_MAX_SHARE = 0.7
local ELLIPSIS = "…"
-- A detail of several lines sets them closer than KOReader's text box does
-- by itself (in em, over the letters' own size)
local BOX_LINE_HEIGHT = 0.15

--- The looks a list of such rows can take. `larger`: the points a row's text
--- is written larger than the list's own size; `lines`: the lines its detail
--- may take; `air`: the white around a row's lines beyond the row's usual
--- padding, as a share of one line of detail.
ListRows.LOOKS = {
    compact = { larger = 0, lines = 1, air = 0 },
    roomy = { larger = 2, lines = 1, air = 0.5 },
    two_lines = { larger = 2, lines = 2, air = 0.25 },
}

--- The word at a row's right end (a list item's `mandatory`), cut so that the
--- row's own text keeps its room. KOReader lays the right end out first and
--- gives the text whatever is left: a long one starves the text, and one longer
--- than the row drives its width below zero, which ends the app. So it is
--- MEASURED, never counted (a letter of one script is twice as wide as
--- another's), cut between whole characters, and never takes more than its
--- share of the row, a short text beside it or not.
---
--- A word cut once, as its row is made, is cut for a full page of ours and
--- fits it however the screen is held. One cut each time its row is drawn
--- (`mandatory_func`) names the width the row has now: content_width.
--- @param name string|nil The row's text (measured, never cut here: the list
---   cuts it if what is left is still too small)
--- @param right string|nil The word at the right end
--- @param opts table|nil { min_chars = the fewest characters it is cut to (5),
---   max_share = more or less of the row than RIGHT_MAX_SHARE,
---   kept = words that stand whole beside it at the row's end,
---   narrow = cut for the narrow side of the screen (a list with
---   `items_max_lines`: updateItems);
---   of another row than a full page's: content_width = its width inside its
---   paddings, text_face, mandatory_face, padding = the white between the
---   two, bold }
--- @return string "" when there is none
function ListRows.fitRight(name, right, opts)
    if type(right) ~= "string" or right == "" then return "" end
    opts = opts or {}
    local text_face = opts.text_face or Font:getFace(FONT, TEXT_SIZE)
    local mandatory_face = opts.mandatory_face or Font:getFace(RIGHT_FONT, RIGHT_SIZE)
    local function widthOf(words, face)
        local w = TextWidget:new{ text = words, face = face, bold = opts.bold }
        local size = w:getSize().w
        w:free()
        return size
    end
    local wide = Screen:getWidth() - 2 * Size.padding.fullscreen
    local narrow = math.min(wide, Screen:getHeight() - 2 * Size.padding.fullscreen)
    local content_width = opts.content_width or (opts.narrow and narrow) or wide
    local kept = opts.kept and widthOf(opts.kept, mandatory_face) or 0
    local budget = content_width * (opts.max_share or RIGHT_MAX_SHARE)
    if not opts.content_width then budget = math.min(budget, narrow * TURNED_MAX_SHARE - kept) end
    local leftover = content_width - widthOf(name or "", text_face)
        - (opts.padding or Size.span.horizontal_default) - kept
    -- The smaller of what the text leaves and the share, but never less than
    -- the caller's fewest characters
    local avail = math.min(budget, math.max(leftover, 0))
    local chars = require("util").splitToChars(right)
    local min_chars = math.min(opts.min_chars or 5, #chars)
    avail = math.max(avail, widthOf(table.concat(chars, "", 1, min_chars), mandatory_face))
    if widthOf(right, mandatory_face) <= avail then return right end
    -- The longest beginning that fits with the mark (a search over whole characters)
    local lo, hi, best = min_chars, #chars, nil
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local candidate = table.concat(chars, "", 1, mid) .. ELLIPSIS
        if widthOf(candidate, mandatory_face) <= avail then
            best = candidate
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    return best or (table.concat(chars, "", 1, min_chars) .. ELLIPSIS)
end

-- A row of this list as fitRight has to know it, from the list's own numbers
-- the way KOReader takes them when it builds the row (MenuItem:init, a box
-- with the row's key before its text included)
local function rowOf(menu, item)
    local width = menu.item_dimen.w - 2 * Size.padding.fullscreen
    if menu.is_enable_shortcut then
        width = width - math.floor(menu.item_dimen.h * 4 / 5) - Size.span.horizontal_default
    end
    return {
        content_width = width,
        text_face = Font:getFace(FONT, menu.font_size),
        mandatory_face = Font:getFace(RIGHT_FONT, menu.items_mandatory_font_size or (menu.font_size - 4)),
        bold = item.bold == true,
        max_share = 1, -- (what the row's text is for: it may have all the text leaves)
    }
end

--- A list whose rows say at their right end what they are for (what a button
--- does, what a column holds): handed to Menu:new as `updateItems`. The words
--- are cut when their row is built, at the list's own sizes, so every name
--- stays whole, no language and no screen ends the app, and a turned screen
--- gives the words back. Not for a list with `items_max_lines`: KOReader
--- counts the lines of those rows from the uncut words, before it builds any
--- and again at every turn, so there they are cut as the row is made, for the
--- narrow side (fitRight's `narrow`).
--- @param menu table A KOReader Menu
function ListRows.updateItems(menu, ...)
    for _idx, item in ipairs(menu.item_table or {}) do
        if type(item.mandatory) == "string" and not item.mandatory_func then
            item.mandatory_func = function()
                return ListRows.fitRight(item.text, item.mandatory, rowOf(menu, item))
            end
        end
    end
    return require("ui/widget/menu").updateItems(menu, ...)
end

local function lookOf(name)
    return ListRows.LOOKS[name] or ListRows.LOOKS.compact
end

--- The sizes of a row's parts in a list written at `font_size`.
--- @param font_size number|nil The list's own size
--- @param look string|nil A key of LOOKS
--- @return table { title, beside, detail, right }: beside = the word beside
---   the text and a group's heading, at the list's own size
function ListRows.sizes(font_size, look)
    font_size = font_size or 18
    return {
        title = font_size + lookOf(look).larger,
        beside = font_size,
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

-- The height of one line in a detail of several lines (KOReader's text box
-- works it out the same way)
local function boxLine(size)
    return math.floor((1 + BOX_LINE_HEIGHT) * Font:getFace(FONT, size).size + 0.5)
end

--- The height a row needs in a list written at `font_size`: its text, its
--- detail and the look's white.
--- @param look string|nil A key of LOOKS
function ListRows.rowHeight(font_size, linesize, look)
    local l = lookOf(look)
    local sizes = ListRows.sizes(font_size, look)
    local one = lineHeight(sizes.detail)
    local detail = l.lines > 1 and l.lines * boxLine(sizes.detail) or one
    return lineHeight(sizes.title, true) + detail + math.floor(l.air * one)
        + 2 * Size.span.vertical_default + (linesize or Size.line.medium)
end

--- How many such rows a list shows on a page in its look
--- (`menu.list_rows_look`): as many as fit its height, and never more than
--- its rows of one line (`plain_perpage`: a reader who set KOReader's lists
--- to fewer, taller rows keeps them).
--- @param menu table A KOReader Menu that has been laid out once
--- @param plain_perpage number|nil
--- @param look string|nil another look than the list has now: a page about to be shown
--- @return number|nil nil while the list has no height yet
function ListRows.perPage(menu, plain_perpage, look)
    if type(menu) ~= "table" then return nil end
    local available = menu.available_height
    -- A KOReader before v2024.07 keeps the list's height to itself: its rows
    -- times their height is that height, a few pixels short
    if type(available) ~= "number" and type(menu.perpage) == "number"
            and type(menu.item_dimen) == "table" and type(menu.item_dimen.h) == "number" then
        available = menu.perpage * menu.item_dimen.h
    end
    if type(available) ~= "number" or available <= 0 then return nil end
    local fit = math.max(1, math.floor(available
        / ListRows.rowHeight(menu.font_size, menu.linesize, look or menu.list_rows_look)))
    if type(plain_perpage) == "number" and plain_perpage >= 1 then
        fit = math.min(fit, plain_perpage)
    end
    return fit
end

local function value(v, arg)
    if type(v) == "function" then return v(arg) end
    return v
end

local function text(v, arg)
    v = value(v, arg)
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
        face = Font:getFace(FONT, ListRows.sizes(row.font_size).beside),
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

-- Draw a row's spec inside the row KOReader built for it, in its list's look
local function dress(row, look)
    local spec = row.entry and row.entry.list_row
    local frame = row._underline_container
    if type(spec) ~= "table" or type(frame) ~= "table" or not frame[1] then return end
    local w, h = row.content_width, row.dimen and row.dimen.h
    if type(w) ~= "number" or type(h) ~= "number" or w <= 0 then return end

    if spec.heading then return dressHeading(row, frame, w, h) end

    local sizes = ListRows.sizes(row.font_size, look)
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
            face = Font:getFace(FONT, sizes.beside),
            padding = 0,
        }
        local beside = TextWidget:new{
            text = beside_text,
            face = Font:getFace(FONT, sizes.beside),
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
    -- A row too low for two lines (a list set to many rows a page) keeps the
    -- first; a detail of several lines takes as many as the row has room for
    if h >= line_h + lineHeight(sizes.detail) then
        local box_line = boxLine(sizes.detail)
        local shown = math.min(lookOf(look).lines, math.floor((h - line_h) / box_line))
        if shown < 1 then shown = 1 end
        local detail_text = text(spec.detail, shown)
        if detail_text and shown > 1 then
            table.insert(lines, TextBoxWidget:new{
                text = detail_text,
                face = Font:getFace(FONT, sizes.detail),
                width = w,
                height = shown * box_line,
                height_adjust = true,
                height_overflow_show_ellipsis = true,
                line_height = BOX_LINE_HEIGHT,
                auto_para_direction = true,
            })
        elseif detail_text then
            table.insert(lines, TextWidget:new{
                text = detail_text,
                face = Font:getFace(FONT, sizes.detail),
                padding = 0,
                auto_para_direction = true,
                max_width = w,
            })
        end
    end

    local stock = frame[1]
    frame[1] = LeftContainer:new{ dimen = Geom:new{ w = w, h = h }, lines }
    if type(stock.free) == "function" then stock:free() end
end

local warned = false

--- Whether a tap on a row of a list of contents is on the sign that opens and
--- closes the chapters inside it: KOReader's own rule for its contents, the
--- row's first third, which is the right one where the interface is mirrored
--- (B627: there both ends of the row did it).
--- @param pos table|nil Where in the row, as KOReader's list hands it on: { x, y }, shares of the row
--- @return boolean
function ListRows.onBranchSign(pos)
    if not (pos and pos.x) then return false end
    if require("ui/bidi").mirroredUILayout() then return pos.x > 0.7 end
    return pos.x < 0.3
end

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
                local ok, err = pcall(dress, row, self.list_rows_look)
                if not ok and not warned then
                    warned = true
                    logger.warn("KOAssistant: a list row could not be drawn with its second line:", err)
                end
            end
        end
    end
end

--- A list shown on its own (a results window, a picker), built already:
--- when any of its rows carries a spec, draw them in `look` and give its
--- pages as many rows as that look allows. A list with no such row is left as
--- it was built. (A list whose pages differ, like a browser's, calls install
--- once, names its look and states perPage page by page.)
--- @param menu table A KOReader Menu, after Menu:new
--- @param look string|nil A key of LOOKS (default: compact)
function ListRows.fit(menu, look)
    if type(menu) ~= "table" then return end
    local has_lines = false
    for _idx, item in ipairs(menu.item_table or {}) do
        if type(item) == "table" and item.list_row then has_lines = true break end
    end
    if not has_lines then return end
    menu.list_rows_look = look
    ListRows.install(menu)
    local plain = menu.perpage
    -- Asked again when the screen gets another shape (full_page.lua)
    menu.rows_for_height = function(self) return ListRows.perPage(self, plain) end
    local fit = menu:rows_for_height()
    if fit then menu.items_per_page = fit end
    menu:updateItems(1)
end

--- A full page of such rows over whatever is on the screen, with a ☰ of its own:
--- a list of things that are opened, changed or picked by a tap and stay on the
--- page (koassistant/ui/panel_editor.lua, gesture_targets.lua).
-- @param o table
--   title, subtitle  of the page
--   items            KOReader's, each with its `callback` and its list_row
--   rows             function() -> the rows of its ☰ (koassistant/ui/icon_menu.lua)
--   plugin           the plugin's instance
--   on_close         function|nil runs when the reader closes it
--   on_hold          function(item): a long press on a row
--   on_return        function|nil the arrow back, for a page with pages in it
-- @return table KOReader's Menu
function ListRows.page(o)
    local menu
    menu = require("ui/widget/menu"):new{
        -- (a title too long for its line is set smaller, not cut: two models' names differ at their end)
        title = o.title, title_shrink_font_to_fit = true, subtitle = o.subtitle, item_table = o.items,
        covers_fullscreen = true, is_borderless = true, is_popout = false,
        single_line = true, items_font_size = TEXT_SIZE, items_mandatory_font_size = RIGHT_SIZE,
        onScreenResize = require("koassistant.ui.full_page").onScreenResize,
        title_bar_fm_style = true,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            require("koassistant.ui.icon_menu").show(menu, o.rows(), o.plugin)
        end,
        -- (KOReader's own runs close_callback after every tap on a row)
        onMenuSelect = function(_menu, item)
            if item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_menu, item)
            o.on_hold(item)
            return true
        end,
        onReturn = o.on_return,
        close_callback = o.on_close,
    }
    -- Rows with a second line are fewer to a page, on a turned screen too
    local plain = menu.perpage
    menu.rows_for_height = function(self) return ListRows.perPage(self, plain) end
    ListRows.install(menu)
    menu.items_per_page = menu:rows_for_height()
    menu:_recalculateDimen()
    menu:switchItemTable(nil, o.items)
    require("ui/uimanager"):show(menu)
    return menu
end

return ListRows
