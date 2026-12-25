--[[--
What the letters of a line of print say: where an Arabic word ends, and whether they are
Arabic at all.

A gap's width does not say where a word ends: a letter that joins nothing behind it (an
alef, a dal, a ra, a waw) leaves a gap inside a word, and in much of what is printed a
space is no wider than that. The letters at both sides of the gap say it, as they do to
a reader: a shape that only ends a word, a tail that begins one.

So every gap is looked at twice. First by itself: the ink of the two letters beside
it, in small cells, and how wide it is. Then among the others, now that it is known
about where the words end: how wide the spaces of its line and of the page are, how
long the word would be. The looks are small networks, taught on invented pages in
fifty typefaces, and so is a third one that says of the same letters whether they are
Arabic; what they know is in arabic_print_net.lua.

    ArabicPrint.script(line, runs, strip, own, cut)         -- above 0: it is Arabic
    local look = ArabicPrint.look(line, runs, strip, own, cut)      -- a line of Arabic
    local ends = ArabicPrint.ends({ look, .. })     -- of a page: ends[k][i]: a word ends before group i

`line` and `runs` are page_words.lua's: line.letters = its groups of joined letters
from left to right, each with the pieces of ink it is of.

Pure: no KOReader requires.

@module koassistant.ui.arabic_print
]]

local Net = require("koassistant.ui.arabic_print_net")

local ArabicPrint = {}

local floor, ceil, max, min, exp = math.floor, math.ceil, math.max, math.min, math.exp

-- The cells a group's end is seen in, in letter heights: ROWS of them from TOP (over
-- the row the letters stand on) down, COLS from LEFT (outside its edge) inwards
local ROWS, HIGH, TOP = 8, 0.4, -1.9
local COLS, WIDE, LEFT = 6, 0.2, -0.3
local CELLS = ROWS * COLS

local function clip(v, low, high) return v < low and low or v > high and high or v end

local function tanh(v)
    if v > 15 then return 1 elseif v < -15 then return -1 end
    local e = exp(2 * v)
    return (e - 1) / (e + 1)
end

-- What a network says to the things it is told: to those that are not nothing, thing
-- at[i] being val[i], for i = 1 to n
local function ask(net, at, val, n)
    local sum = net.bias
    for h, row in ipairs(net) do
        local s = row.bias
        for i = 1, n do s = s + row[at[i]] * val[i] end
        sum = sum + net.out[h] * tanh(s)
    end
    return sum
end

-- A thing told as a number, against what is usual
local function usual(net, k, v) return clip((v - net.mean[k]) / net.spread[k], -4, 4) end

-- The ink at the ends of a line's groups: for each group asked for (at = { [group] =
-- its place, from 0 }; nil = for all, group i at i - 1) the cells of its left end, then
-- those of its right end, each the share of it that is ink, row by row, from the edge
-- inwards. One list for the page (runs.cells), filled again for each line.
local function inkAt(line, runs, strip, at)
    local u, letters, of = line.letter, line.letters, {}
    local cells, sums = runs.cells or {}, runs.sums or {}
    runs.cells, runs.sums = cells, sums
    local places = 0
    for i, p in ipairs(letters) do
        if not at or at[i] then
            places = places + 1
            for _idx, piece in ipairs(p.of) do of[piece] = i end
        end
    end
    -- A run of ink begins somewhere in a row of cells and ends further in: up to the
    -- edge c of a cell it covers c - from, once it has begun, less c - to, once it has
    -- ended. So the two are counted where they lie, and added up along the row.
    -- (One edge more is kept for what lies further in: nobody reads that.)
    local EDGES = COLS + 2
    for k = 1, places * 2 * ROWS * EDGES * 2 do sums[k] = 0 end
    local x0, x1, rows, piece = runs.x0, runs.x1, runs.row, runs.piece
    local in_cells, off = 1 / (WIDE * u), LEFT / WIDE
    local function count(row, v, sign)
        local k = (row * EDGES + min(max(ceil(v), 0), COLS + 1)) * 2
        sums[k + 1], sums[k + 2] = sums[k + 1] + sign, sums[k + 2] + sign * v
    end
    for _idx, r in ipairs(line.runs) do
        local i = of[piece[r]]
        if i then
            local a, b = x0[r], x1[r] + 1
            local s = floor((a + b - 1) / 2 / strip) + 1
            s = s < line.from and line.from or s > line.to and line.to or s
            local row = floor(((rows[r] - line[s]) / u - TOP) / HIGH)
            if row >= 0 and row < ROWS then
                local p, place = letters[i], (at and at[i] or i - 1) * 2 * ROWS + row
                count(place, (a - p.l) * in_cells - off, 1)
                count(place, (b - p.l) * in_cells - off, -1)
                count(place + ROWS, (p.r + 1 - b) * in_cells - off, 1)
                count(place + ROWS, (p.r + 1 - a) * in_cells - off, -1)
            end
        end
    end
    local share = 1 / (HIGH * u)
    for row = 0, places * 2 * ROWS - 1 do
        local k = row * EDGES * 2
        local n, from = sums[k + 1], sums[k + 2]
        local covered = -from
        for edge = 1, COLS do
            n, from = n + sums[k + edge * 2 + 1], from + sums[k + edge * 2 + 2]
            local now = n * edge - from
            cells[row * COLS + edge], covered = (now - covered) * share, now
        end
    end
    return cells
end

-- What is told of a line's gaps: a function(i) that gives, of the gap before its group i,
-- the things that are not nothing (at, val, n: `ask`), and what the second look needs.
-- places = `inkAt`'s, where only some of the gaps are looked at.
local function teller(line, runs, strip, own, cut, places)
    local letters, net = line.letters, Net.first
    local cells = inkAt(line, runs, strip, places)
    local widths = {}
    for i = 2, #letters do widths[i - 1] = letters[i].gap end
    table.sort(widths)
    local count = #widths
    local function widthAt(share) return clip(widths[clip(floor(share * count + 0.5), 1, count)], -0.5, 1.2) end
    local middle, wider, narrower = widthAt(0.5), widthAt(0.75), widthAt(0.25)
    local function long(p) return min(4, (p.r - p.l + 1) / line.letter) / 2 end
    local at, val = {}, {}
    return function(i)
        -- (read from the right: b ends what is before the gap, a begins what is behind it)
        local a, b, after = letters[i - 1], letters[i], letters[i + 1]
        local gap = { gap = clip(b.gap, -0.6, 1.5), bare = clip(b.bare, -0.2, 1.5), own = own, before = long(b), behind = long(a) }
        local n = 0
        local left, right = 2 * CELLS * (places and places[i] or i - 1), 2 * CELLS * (places and places[i - 1] or i - 2) + CELLS
        for k = 1, CELLS do
            local ink = cells[left + k]
            if ink > 0.001 then n = n + 1; at[n], val[n] = k, ink end
            ink = cells[right + k]
            if ink > 0.001 then n = n + 1; at[n], val[n] = CELLS + k, ink end
        end
        local told = { gap.gap, gap.bare, own, cut, middle, wider, narrower, gap.before, gap.behind,
            after and clip(after.gap, -0.6, 1.5) or 1.5, i > 2 and clip(a.gap, -0.6, 1.5) or 1.5, clip(count / 40, 0, 1.5) }
        for k, v in ipairs(told) do n = n + 1; at[n], val[n] = 2 * CELLS + k, usual(net, k, v) end
        return at, val, n, gap
    end
end

-- How many of a line's gaps are asked which script it is in: more say the same
local ENOUGH = 12

--- How surely the letters of a line are Arabic (above 0) or not (below).
--- @param strip number  how wide the strips are that the line's rows are kept for
--- @param own, cut number  how wide a space is in this line and on its page, by the
---   gaps' widths alone
--- @return number|nil  nil: it has too few letters to say
function ArabicPrint.script(line, runs, strip, own, cut)
    local list, asked, places, n_places = {}, {}, {}, 0
    for i = 2, #line.letters do
        if not (line.letters[i - 1].dot or line.letters[i].dot) then list[#list + 1] = i end
    end
    if #list < 3 then return nil end
    local count = min(#list, ENOUGH)
    for k = 1, count do
        local i = list[floor((k - 0.5) * #list / count) + 1]
        asked[k] = i
        for group = i - 1, i do
            if not places[group] then places[group], n_places = n_places, n_places + 1 end
        end
    end
    local tell, sum = teller(line, runs, strip, own, cut, places), 0
    for k = 1, count do
        local at, val, n = tell(asked[k])
        sum = sum + ask(Net.script, at, val, n)
    end
    return sum / count
end

--- The first look at a line of Arabic, of two groups or more: at each of its gaps by
--- itself (the parameters are those of `script`).
--- @return table  what `ends` needs of its gaps, from the left
function ArabicPrint.look(line, runs, strip, own, cut)
    local tell, gaps = teller(line, runs, strip, own, cut), {}
    for i = 2, #line.letters do
        local at, val, n, gap = tell(i)
        gap.score = ask(Net.first, at, val, n)
        gaps[i - 1] = gap
    end
    return gaps
end

-- The second look at one line; page = the page's likely spaces and other gaps, how many
-- and their widths added up
local function again(line, page, net, at)
    local count = #line
    local spaces, space, inner, inside = 0, 0, 0, 0
    for _idx, g in ipairs(line) do
        spaces, space = spaces + g.likely, space + g.likely * g.gap
        inner, inside = inner + 1 - g.likely, inside + (1 - g.likely) * g.gap
    end
    -- how long the word is that would end, or begin, at each gap (in letter heights)
    local behind, before, long = {}, {}, 0
    for j = 1, count do
        local g, last = line[j], line[j - 1]
        long = g.behind * 2 + (last and (1 - last.likely) * (long + last.gap) or 0)
        behind[j] = long
    end
    for j = count, 1, -1 do
        local g, last = line[j], line[j + 1]
        long = g.before * 2 + (last and (1 - last.likely) * (long + last.gap) or 0)
        before[j] = long
    end
    local function score(j) return line[j] and clip(line[j].score, -8, 8) / 4 or 2 end
    local function width(j) return line[j] and line[j].gap or 2 end
    local ends, val = {}, {}
    for j, g in ipairs(line) do
        -- (the gap itself is not among those it is measured by)
        local p, q, w = g.likely, 1 - g.likely, g.gap
        local page_space = (page.space - p * w + 0.3) / (page.spaces - p + 1)
        local page_inside = (page.inside - q * w + 0.1) / (page.inner - q + 1)
        local a_space = (space - p * w + page_space) / (spaces - p + 1)
        local an_inside = (inside - q * w + 2 * page_inside) / (inner - q + 2)
        local told = { score(j), w, g.bare, a_space, an_inside, page_space, page_inside,
            clip((w - an_inside) / max(a_space - an_inside, 0.05), -2, 3), w - a_space, w - an_inside,
            (spaces - p) / 10, (inner - q) / 20, score(j + 1), score(j - 1), score(j + 2), score(j - 2),
            width(j + 1), width(j - 1), g.before, g.behind,
            min(behind[j], 12) / 4, min(before[j], 12) / 4, min(behind[j] + before[j], 16) / 6, g.own }
        for k, v in ipairs(told) do val[k] = usual(net, k, v) end
        ends[j + 1] = ask(net, at, val, #told) > 0
    end
    return ends
end

--- Where the words end in the lines of Arabic of a page: the second look, at all of them
--- together.
--- @param looks table  what `look` gave for each of them
--- @return table  for each: { [i] = whether a word ends before its group i }
function ArabicPrint.ends(looks)
    local page = { spaces = 0, space = 0, inner = 0, inside = 0 }
    for _idx, line in ipairs(looks) do
        for _i, g in ipairs(line) do
            g.likely = 1 / (1 + exp(-clip(g.score, -30, 30)))
            page.spaces, page.space = page.spaces + g.likely, page.space + g.likely * g.gap
            page.inner, page.inside = page.inner + 1 - g.likely, page.inside + (1 - g.likely) * g.gap
        end
    end
    local at, all = {}, {}
    for k = 1, #Net.second.mean do at[k] = k end
    for k, line in ipairs(looks) do all[k] = again(line, page, Net.second, at) end
    return all
end

return ArabicPrint
