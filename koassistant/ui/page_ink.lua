--[[--
What a touch on a page means (B085), read from a small picture of the page.

KOReader has two searches of its own for a page of a PDF or DjVu: one for a thing
with a border (made for the panels of a comic), one for a block of text. This
file adds what they leave out: a box that is small, a table that lines across
alone mark, a chart that has two axes and no border, a drawing with nothing
around it; the numbers, the names and the caption beside each. And it sees to it
that a frame does not cut through a drawing. `PageInk.find` puts them in order.

The picture (`ink`) is { w, h, at = function(x, y) -> how dark a pixel is, 0 (the
paper) to 255 }; what is worked out from it is kept in it for the next touch.
Frames are page_frame.lua's. The measures below are shares of the page's longer
side where nothing else is said.

Pure: no KOReader requires.

@module koassistant.ui.page_ink
]]

local Frame = require("koassistant.ui.page_frame")

local PageInk = {}

local LETTER, HAIR = 90, 35     -- how dark a letter is, and a thin line
local BESIDE = 0.014            -- a label begins no further from its drawing than this
local NAME = 0.032              -- and the name of an axis no further from its numbers
local CLEAR = 0.009             -- the white paper behind it (the gap between two lines of print is half of this)
-- how far out labels go: a chart's numbers and the name of its axis, a title, a caption
local OUT = { l = 0.08, r = 0.08, t = 0.025, b = 0.04 }
local AXIS, RULE = 0.06, 0.25   -- the least length of a line: a small chart's axis; a table's (of the page's width)
local ROUND = 0.006             -- the white paper around a drawing that stands by itself
local LEAST, MOST = 0.06, 0.6   -- how high and wide such a drawing is at least; how much of the page it may cover
local LINE, STROKE = 0.05, 0.025    -- a drawing's lines are at least this long, across and down (no print is)

-- A frame as pixels: the first and last column and row in it
local function boxOf(frame, ink)
    return {
        l = math.floor(frame.x0 * ink.w), r = math.ceil(frame.x1 * ink.w) - 1,
        t = math.floor(frame.y0 * ink.h), b = math.ceil(frame.y1 * ink.h) - 1,
    }
end
local function frameOf(box, ink)
    return Frame.between(box.l / ink.w, box.t / ink.h, (box.r + 1) / ink.w, (box.b + 1) / ink.h)
end
-- The pixel a place is on
local function pixelOf(x, y, ink)
    return math.min(ink.w - 1, math.floor(x * ink.w)), math.min(ink.h - 1, math.floor(y * ink.h))
end

local SIDES = { "l", "b", "r", "t" }
-- How one side of a box is walked: whether it stands upright, which way is out,
-- where it begins and ends, and how far the page goes that way and along it
local function sideOf(box, side, ink)
    local upright = side == "l" or side == "r"
    local out = (side == "r" or side == "b") and 1 or -1
    if upright then return true, out, box.t, box.b, ink.w, ink.h end
    return false, out, box.l, box.r, ink.h, ink.w
end

--------------------------------------------------------------------------------
-- What stands beside a drawing
--------------------------------------------------------------------------------

--- A drawing's frame with what stands right beside it and belongs to it: the
--- numbers and names of a chart's axes, its title, a line or two of caption. On
--- each side a band is taken in that begins close by, is thin, has white paper
--- behind it and is no wider than the drawing. A paragraph goes on too far for
--- that or runs past the drawing's ends, and the border of a next drawing is a
--- line from end to end: none of them is touched.
function PageInk.withLabels(frame, ink)
    local long = math.max(ink.w, ink.h)
    local box = boxOf(frame, ink)
    local own = math.ceil(long * 0.004)     -- the drawing's own edge
    local function take(side, near)
        local upright, step, from, to, depth, length = sideOf(box, side, ink)
        local first, last = upright and "t" or "l", upright and "b" or "r"
        -- whether there is ink `out` pixels beside the drawing, at `i` along its side
        local function dark(out, i)
            local at = box[side] + step * out
            return at >= 0 and at < depth and ink.at(upright and at or i, upright and i or at) >= LETTER
        end
        local reached
        for out = own + 1, math.floor(long * OUT[side]) + math.ceil(long * CLEAR) do
            local count = 0
            for i = from, to do if dark(out, i) then count = count + 1 end end
            if count > 0.6 * (to - from) then return end
            if count >= 2 then
                if not reached and out > long * near or out > long * OUT[side] then return end
                reached = out
            elseif reached and out - reached >= long * CLEAR then
                break
            elseif not reached and out > long * near then
                return
            end
            if out == math.floor(long * OUT[side]) + math.ceil(long * CLEAR) then return end
        end
        if not reached then return end
        -- A number at the end of an axis stands half past the drawing: half its
        -- width under it, half its height beside it. Print that goes on past
        -- that is a line of the text around the drawing.
        local past = math.floor(long * (upright and 0.006 or BESIDE))
        local gap = upright and 2 or math.floor(long * CLEAR)
        local ends = {}
        for _idx, name in ipairs({ first, last }) do
            local way = name == last and 1 or -1
            local i, seen = box[name], box[name]
            while i + way >= 0 and i + way < length and math.abs(i + way - seen) <= gap do
                i = i + way
                for out = own + 1, reached do if dark(out, i) then seen = i break end end
            end
            if math.abs(seen - box[name]) > past then return end
            ends[name] = seen
        end
        box[side] = math.max(0, math.min(depth - 1, box[side] + step * reached))
        box[first], box[last] = ends[first], ends[last]
        return true
    end
    local took = {}
    for _idx, side in ipairs(SIDES) do took[side] = take(side, BESIDE) end
    -- once more: the name of an axis stands beyond its numbers, and further from
    -- them than they do from the drawing (what stands over a title is text)
    for _idx, side in ipairs(SIDES) do take(side, took[side] and side ~= "t" and NAME or BESIDE) end
    return frameOf(box, ink)
end

--------------------------------------------------------------------------------
-- What straight lines mark
--------------------------------------------------------------------------------

-- The thin lines across the page that pass over or under a column, from the top
-- down: { y0, y1 = how thick, x0, x1 = from where to where }, each at least as
-- long as a small chart's axis.
local function linesAcross(px, ink)
    ink.lines = ink.lines or {}
    if ink.lines[px] then return ink.lines[px] end
    local w, h = ink.w, ink.h
    local least, thin = math.max(w, h) * AXIS, math.max(3, h * 0.004)
    local function dark(x, y) return y >= 0 and y < h and x >= 0 and x < w and ink.at(x, y) >= HAIR end
    -- in a photograph or another dark thing no line begins: it is dark all round
    local round = math.ceil(thin / 2) + 1
    local function inside(row)
        for off = -round, round do
            if not dark(px - 4, row + off) or not dark(px + 4, row + off) then return false end
        end
        return true
    end
    -- a line is followed from the column, a little up or down where the page was
    -- scanned aslant; print ends within a letter or two
    local function follow(at, step)
        local col, row, seen = px, at, px
        while col + step >= 0 and col + step < w do
            col = col + step
            local slack = 1 + math.abs(col - px) * 0.02
            if dark(col, row) then
                seen = col
            elseif at - (row - 1) <= slack and dark(col, row - 1) then
                row, seen = row - 1, col
            elseif row + 1 - at <= slack and dark(col, row + 1) then
                row, seen = row + 1, col
            elseif math.abs(col - seen) > 1 then
                break
            end
        end
        return seen
    end
    local found = {}
    for row = 0, h - 1 do
        if dark(px, row) and not inside(row) then
            local x0, x1 = follow(row, -1), follow(row, 1)
            if x1 - x0 >= least then
                local before = found[#found]
                if before and row - before.y1 <= 1 then
                    before.y1, before.x0, before.x1 = row, math.min(before.x0, x0), math.max(before.x1, x1)
                else
                    found[#found + 1] = { y0 = row, y1 = row, x0 = x0, x1 = x1 }
                end
            end
        end
    end
    local lines = {}
    for _idx, line in ipairs(found) do
        if line.y1 - line.y0 <= thin then lines[#lines + 1] = line end
    end
    ink.lines[px] = lines
    return lines
end

-- Asks `judge` about the lines around a place, those as long as the nearest one
-- above it first: judge(same, here) is handed lines that begin and end alike, and
-- which of them is the last above the place; it answers with the first and the
-- last line of what the place is in, or nil.
local function amongLines(x, y, ink, judge)
    local px, py = pixelOf(x, y, ink)
    local lines = {}
    for _idx, line in ipairs(linesAcross(px, ink)) do
        if line.x1 - line.x0 >= ink.w * RULE then lines[#lines + 1] = line end
    end
    for i = #lines, 1, -1 do
        local above = lines[i]
        if above.y0 <= py then
            local same, here = {}, nil
            for _idx, line in ipairs(lines) do
                if math.abs(line.x0 - above.x0) <= ink.w * 0.02 and math.abs(line.x1 - above.x1) <= ink.w * 0.02 then
                    same[#same + 1] = line
                    if line.y0 <= py then here = #same end
                end
            end
            local from, to
            if same[here] == above then from, to = judge(same, here) end
            if from then return frameOf({ l = above.x0, r = above.x1, t = same[from].y0, b = same[to].y1 }, ink) end
        end
    end
    return nil
end

-- Whether a line runs down each side from one of the lines to the next: a box
local function closed(same, i, ink)
    if not (same[i] and same[i + 1]) then return false end
    local top, bottom = same[i].y1, same[i + 1].y0
    -- (the small marks of a chart's axis stand out a little: the side is further in)
    local function side(at, inward)
        for off = -1, math.floor(ink.w * 0.02) do
            local col, on = at + inward * off, 0
            if col >= 0 and col < ink.w then
                for row = top, bottom do if ink.at(col, row) >= HAIR then on = on + 1 end end
                if on >= 0.95 * (bottom - top + 1) then return true end
            end
        end
        return false
    end
    return side(same[i].x0, 1) and side(same[i].x1, -1)
end

--- The box a place is in: lines above and below it, and a line down each side
--- between them. It finds what is too small for KOReader's own search (a plot in
--- a narrow column). A chart's grid and a table's inner lines are inside it.
--- @return table|nil frame
function PageInk.boxAround(x, y, ink)
    return amongLines(x, y, ink, function(same, here)
        if not closed(same, here, ink) then return nil end
        local from, to = here, here + 1
        while closed(same, from - 1, ink) do from = from - 1 end
        while closed(same, to, ink) do to = to + 1 end
        return from, to
    end)
end

--- The table a place is in, where lines across are all that marks it, as in most
--- papers: one over its head, one under it, one at the end (and perhaps one over
--- a last row), all of the same length. A place in the text between two such
--- lines is in no table: what stands over a table's rows is its head. Nor is one
--- between two boxes (the panels of a comic).
--- @return table|nil frame
function PageInk.betweenLines(x, y, ink)
    return amongLines(x, y, ink, function(same, here)
        -- between two of them stands a head or a last row (short), or the rows
        local function between(i)
            if not (same[i] and same[i + 1]) then return nil end
            local tall = (same[i + 1].y0 - same[i].y1) / ink.h
            return tall <= 0.08 and "short" or tall <= 0.5 and "rows" or nil
        end
        local kind = between(here)
        if not kind or kind == "rows" and between(here - 1) ~= "short" then return nil end
        local from, to = here, here + 1
        local function on(want)
            if between(to) == want then to = to + 1 return true end
        end
        local function back(want)
            if between(from - 1) == want then from = from - 1 return true end
        end
        while back("short") do end
        while on("short") do end
        if kind == "short" then
            if between(from - 1) == "rows" and between(from - 2) == "short" then
                back("rows")
                while back("short") do end
            elseif on("rows") then
                while on("short") do end
            end
        end
        if to - from < 2 then return nil end
        for i = from, to - 1 do if closed(same, i, ink) then return nil end end
        return from, to
    end)
end

--- The chart a place is in that has two axes and no border: a line along its
--- foot, and one up its left side that meets it in the corner.
--- @return table|nil frame
function PageInk.onAxes(x, y, ink)
    local px, py = pixelOf(x, y, ink)
    local corner = math.max(ink.w, ink.h) * 0.01
    -- the page on its side: its lines down are lines across (of one, y0 and y1
    -- are the columns and x0 and x1 the rows)
    ink.turned = ink.turned or { w = ink.h, h = ink.w, at = function(row, col) return ink.at(col, row) end }
    for _idx, foot in ipairs(linesAcross(px, ink)) do
        if foot.y1 >= py then
            local ups = linesAcross(py, ink.turned)
            for i = #ups, 1, -1 do
                local up = ups[i]
                if up.y0 <= px and math.abs(up.x1 - foot.y1) <= corner and math.abs(up.y0 - foot.x0) <= corner then
                    return frameOf({ l = up.y0, r = foot.x1, t = up.x0, b = foot.y1 }, ink)
                end
            end
        end
    end
    return nil
end

--------------------------------------------------------------------------------
-- What white paper marks
--------------------------------------------------------------------------------

-- A box pushed outwards until there is white paper on every side of it
local function spread(box, ink)
    local gap = math.ceil(math.max(ink.w, ink.h) * ROUND)
    local moved
    repeat
        moved = false
        for _idx, side in ipairs(SIDES) do
            local upright, step, from, to, depth = sideOf(box, side, ink)
            local out = gap
            while out > 0 do
                local at = box[side] + step * out
                local inked = false
                if at >= 0 and at < depth then
                    for i = from, to do
                        if ink.at(upright and at or i, upright and i or at) >= HAIR then inked = true break end
                    end
                end
                if inked then box[side], out, moved = at, gap, true else out = out - 1 end
            end
        end
    until not moved
    return box
end

-- Whether a box holds a drawing: a straight line goes through half of it or more,
-- across or down (an axis, a border, a line of a table), or lines longer than any
-- letter's go both ways. A block of print has none of that: the line over its
-- footnotes is short and goes one way, and what is no higher than a line of print
-- is not looked at (a word of joined letters may look like a line).
local function drawing(box, ink)
    local long = math.max(ink.w, ink.h)
    if math.min(box.r - box.l, box.b - box.t) < long * LEAST then return false end
    local lines = 0
    for _idx, side in ipairs({ "t", "l" }) do
        local upright, _out, from, to = sideOf(box, side, ink)
        local half, least = (to - from + 1) * 0.5, long * (upright and STROKE or LINE)
        local longest = 0
        for at = box[side], upright and box.r or box.b do
            local run = 0
            for i = from, to do
                run = ink.at(upright and at or i, upright and i or at) >= HAIR and run + 1 or 0
                if run > longest then longest = run end
            end
            if longest >= half then return true end
        end
        if longest >= least then lines = lines + 1 end
    end
    return lines == 2
end

-- How a box stands to what is drawn there: whether its four sides are lines
-- themselves (it is a border), and whether something drawn goes on past a side
-- that is none (it cuts through that).
local function sidesOn(box, ink)
    local border, cut = true, false
    for _idx, side in ipairs(SIDES) do
        local upright, step, from, to, depth, length = sideOf(box, side, ink)
        local function dark(off, i)
            local at = box[side] + step * off
            return at >= 0 and at < depth and i >= 0 and i < length and ink.at(upright and at or i, upright and i or at) >= HAIR
        end
        local on, across = 0, false
        for i = from, to do
            local steps = 0
            for off = -1, 2 do
                -- (a curve goes across aslant)
                if dark(off, i) or steps > 0 and (dark(off, i - 1) or dark(off, i + 1)) then steps = steps + 1 end
            end
            if steps > 0 then on = on + 1 end
            if steps == 4 then across = true end
        end
        if on < 0.9 * (to - from + 1) then
            border = false
            cut = cut or across
        end
    end
    return border, cut
end

-- The whole of the drawing a frame holds a part of, with its labels. Nil where
-- there is no drawing, or it would be too much of the page (`most`) to be one.
local function wholeDrawing(frame, ink, most)
    local box = spread(boxOf(frame, ink), ink)
    if not drawing(box, ink) then return nil end
    local whole = frameOf(box, ink)
    if Frame.share(whole) > (most or MOST) then return nil end
    -- (its numbers may be in it by now, and the name behind them is then too far
    -- off for a label: what stands beside the part belongs to it as well)
    local a, b = PageInk.withLabels(frame, ink), PageInk.withLabels(whole, ink)
    return Frame.between(math.min(a.x0, b.x0), math.min(a.y0, b.y0), math.max(a.x1, b.x1), math.max(a.y1, b.y1))
end

--- What stands around a place with white paper on every side.
--- @return table|nil frame
function PageInk.standing(x, y, ink)
    local px, py = pixelOf(x, y, ink)
    local function dark(cx, cy)
        return cx >= 0 and cx < ink.w and cy >= 0 and cy < ink.h and ink.at(cx, cy) >= HAIR
    end
    -- the ink nearest to the place, ring by ring
    for far = 0, math.floor(math.max(ink.w, ink.h) * 0.1) do
        for i = -far, far do
            local cx, cy
            if dark(px + i, py - far) then cx, cy = px + i, py - far
            elseif dark(px + i, py + far) then cx, cy = px + i, py + far
            elseif dark(px - far, py + i) then cx, cy = px - far, py + i
            elseif dark(px + far, py + i) then cx, cy = px + far, py + i end
            if cx then
                local frame = frameOf(spread({ l = cx, r = cx, t = cy, b = cy }, ink), ink)
                return Frame.contains(frame, x, y) and Frame.share(frame) <= MOST and frame or nil
            end
        end
    end
    return nil
end

--------------------------------------------------------------------------------
-- What a touch means
--------------------------------------------------------------------------------

--- The frame of what a place on a page is in, or nil, and whether that is a drawing
--- (a figure, a table, a box) and not a block of text. The first of:
---   1. the thing KOReader's search for a border finds, or the whole of the
---      drawing that is a part of;
---   2. a box, a chart on two axes, a table between lines;
---   3. the drawing whose numbers, names or caption the place is on;
---   4. the block of text KOReader finds; where its frame would cut through a
---      drawing, the whole of that;
---   5. what stands around the place with white paper on every side.
--- @param asked table  { panel = the frame of KOReader's search for a border, or
---   nil; block = function() -> the frame of its block of text, or nil; comic =
---   whether the pages are a comic's (what KOReader finds is then taken as it is:
---   a panel is all its search is made for, and the next one may touch it) }
function PageInk.find(x, y, ink, asked)
    if asked.panel then
        local open = not asked.comic and not sidesOn(boxOf(asked.panel, ink), ink)
        return open and wholeDrawing(asked.panel, ink, math.min(MOST, 2 * Frame.share(asked.panel)))
            or PageInk.withLabels(asked.panel, ink), true
    end
    -- what lines mark at a place (a chart's grid is no table: its axes are asked
    -- first; two sides of a comic's panel are no axes)
    local function marked(at_x, at_y)
        local frame = PageInk.boxAround(at_x, at_y, ink)
        if frame then return PageInk.withLabels(frame, ink) end
        frame = not asked.comic and PageInk.onAxes(at_x, at_y, ink)
        -- (a curve may go on past the ends of the axes)
        if frame then return wholeDrawing(frame, ink) or PageInk.withLabels(frame, ink) end
        frame = PageInk.betweenLines(at_x, at_y, ink)
        return frame and PageInk.withLabels(frame, ink)
    end
    -- what white paper marks there, where it is a drawing (each one looked at once)
    local looked = {}
    local function standing(at_x, at_y)
        for _idx, seen in ipairs(looked) do if Frame.contains(seen, at_x, at_y) then return nil end end
        local frame = PageInk.standing(at_x, at_y, ink)
        looked[#looked + 1] = frame
        return frame and wholeDrawing(frame, ink)
    end
    local frame = marked(x, y)
    if frame then return frame, true end
    local block = asked.block()
    -- a line or two of print, or nothing: it may belong to a drawing beside it
    local long = math.max(ink.w, ink.h)
    if not asked.comic and (not block or math.min((block.x1 - block.x0) * ink.w, (block.y1 - block.y0) * ink.h) <= long * 0.04) then
        for _idx, at in ipairs({ marked, standing }) do
            for _idx2, side in ipairs(SIDES) do
                local dx = side == "l" and 1 or side == "r" and -1 or 0
                local dy = side == "t" and 1 or side == "b" and -1 or 0
                for part = 1, 3 do
                    local far = long * (OUT[side] + 0.005) * part / 3
                    local at_x, at_y = x + dx * far / ink.w, y + dy * far / ink.h
                    if at_x > 0 and at_x < 1 and at_y > 0 and at_y < 1 then
                        frame = at(at_x, at_y)
                        if frame and Frame.contains(frame, x, y) then return frame, true end
                    end
                end
            end
        end
    end
    if block then
        local _border, cuts = sidesOn(boxOf(block, ink), ink)
        frame = cuts and not asked.comic and wholeDrawing(block, ink) or nil
        return frame or block, frame ~= nil
    end
    frame = PageInk.standing(x, y, ink)
    return frame and PageInk.withLabels(frame, ink), frame ~= nil and drawing(boxOf(frame, ink), ink)
end

return PageInk
