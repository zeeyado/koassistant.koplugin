--[[--
The lines and words of a page, read from a picture of it (B1038): where each word
stands, whatever the page's file says about its text. A scan says nothing, and
some files say the wrong thing.

How it reads: the ink is joined into pieces (a letter, a dot, a group of joined
Arabic letters), the pieces that are no print are left out (a border, a rule, a
photograph), the rows where print is densest are followed across the page (a line;
it may run aslant), and each line is cut where the gaps are wide: how wide that is
is worked out from the page's own gaps. Arabic has gaps inside its words, often as
wide as its spaces: there the letters beside a gap say it (arabic_print.lua).

The picture (`ink`) is page_ink.lua's: { w, h, at = function(x, y) -> how dark a
pixel is, 0 (the paper) to 255 }. A letter should be about a dozen pixels high in
it (PageWords.LETTER): a space between two small words has to be a few pixels.

    local page = PageWords.read(ink)
    local word = PageWords.at(page, x, y)           -- what a finger is on
    PageWords.part(page, { word })                  -- { frame, out }: how it is cut out
    PageWords.fit(page, frame)                      -- a frame drawn by hand, to whole words
    PageWords.between(page, word, other)            -- the words from one to another, as they are read
    PageWords.around(page, { word }, 2, 2)          -- the lines it stands in, and where in them
    PageWords.formula(page, x, y)                   -- the formula at a place, or nil
    PageWords.aroundFormula(page, frame, 2, 2)      -- the lines over and under that

A `part` is { frame = page_frame.lua's (shares of the page), out = the frames in it
that hold somebody else's words, boxes = the lines of what was picked }: a frame has
four straight sides, and a passage does not.

Pure: no KOReader requires.

@module koassistant.ui.page_words
]]

local ArabicPrint = require("koassistant.ui.arabic_print")

local PageWords = {}

--- How high a letter should be in the picture that is read, in pixels, and how high
--- it must be: in smaller print the spaces run together.
PageWords.LETTER, PageWords.LEAST = 12, 11

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs

--------------------------------------------------------------------------------
-- Pieces of ink
--------------------------------------------------------------------------------

-- How dark a pixel must be to count as ink: a share of what the page's print is
local function levelOf(ink)
    local count, seen = {}, 0
    for v = 0, 255 do count[v] = 0 end
    for y = 0, ink.h - 1, 3 do
        for x = y % 2, ink.w - 1, 2 do
            local v = floor(ink.at(x, y))
            if v >= 40 then
                count[min(v, 255)] = count[min(v, 255)] + 1
                seen = seen + 1
            end
        end
    end
    local left = seen * 0.2
    for v = 255, 0, -1 do
        left = left - count[v]
        if left <= 0 then return max(40, v * 0.45) end
    end
    return 90
end

-- The page's ink as runs along its rows: run i covers x0[i] to x1[i] in row[i];
-- first[y] is the first run of a row (first[h] is one past the last). faint = the
-- flat strokes too thin to be as dark as print, a few pixels long: { l, r, y }.
local function runsOf(ink, level)
    local x0, x1, row, first, n = {}, {}, {}, {}, 0
    local w, at = ink.w, ink.at
    local low, faint = level * 0.65, {}
    for y = 0, ink.h - 1 do
        first[y] = n + 1
        local from, grey = -1, -1
        for x = 0, w - 1 do
            local v = at(x, y)
            if v >= level then
                if from < 0 then from = x end
                grey = -2
            else
                if from >= 0 then
                    n = n + 1
                    x0[n], x1[n], row[n] = from, x - 1, y
                    from = -1
                end
                if v < low then
                    if grey >= 0 and x - grey >= 5 then faint[#faint + 1] = { l = grey, r = x - 1, y = y } end
                    grey = -1
                elseif grey == -1 then
                    grey = x
                end
            end
        end
        if from >= 0 then
            n = n + 1
            x0[n], x1[n], row[n] = from, w - 1, y
        end
    end
    first[ink.h] = n + 1
    return { n = n, x0 = x0, x1 = x1, row = row, first = first, w = w, h = ink.h, faint = faint, low = low }
end

-- Runs that touch, corners included, joined into pieces: { l, t, r, b, ink }.
-- runs.piece[i] is the piece a run belongs to.
local function piecesOf(runs)
    local parent, x0, x1, first = {}, runs.x0, runs.x1, runs.first
    for i = 1, runs.n do parent[i] = i end
    local function root(i)
        while parent[i] ~= i do
            parent[i] = parent[parent[i]]
            i = parent[i]
        end
        return i
    end
    for y = 1, runs.h - 1 do
        local a, a_end, b, b_end = first[y - 1], first[y] - 1, first[y], first[y + 1] - 1
        while a <= a_end and b <= b_end do
            if x0[a] <= x1[b] + 1 and x0[b] <= x1[a] + 1 then
                local ra, rb = root(a), root(b)
                if ra < rb then parent[rb] = ra elseif rb < ra then parent[ra] = rb end
            end
            if x1[a] < x1[b] then a = a + 1 else b = b + 1 end
        end
    end
    local pieces, of, piece = {}, {}, {}
    for i = 1, runs.n do
        local r = root(i)
        local p = of[r]
        if not p then
            p = { l = x0[i], r = x1[i], t = runs.row[i], b = runs.row[i], ink = 0 }
            of[r] = p
            pieces[#pieces + 1] = p
        end
        if x0[i] < p.l then p.l = x0[i] end
        if x1[i] > p.r then p.r = x1[i] end
        p.b = runs.row[i]
        p.ink = p.ink + x1[i] - x0[i] + 1
        piece[i] = p
    end
    runs.piece = piece
    return pieces
end

-- The median of what a list holds, each value counted by its weight; with a share, the
-- value under which that much of the weight lies
local function weightedMedian(list, share)
    if #list == 0 then return nil end
    table.sort(list, function(a, b) return a[1] < b[1] end)
    local total = 0
    for _idx, v in ipairs(list) do total = total + v[2] end
    local left = total * (share or 0.5)
    for _idx, v in ipairs(list) do
        left = left - v[2]
        if left <= 0 then return v[1] end
    end
    return list[#list][1]
end

-- How high a letter is on this page: the height half of its ink is in pieces of.
-- (By the ink, not by the number: marks and dots are many and small.)
local function letterHeight(pieces, runs)
    local most_h, most_w = max(runs.w, runs.h) * 0.07, runs.w * 0.4
    local list, blocks = {}, {}
    for _idx, p in ipairs(pieces) do
        local w, h = p.r - p.l + 1, p.b - p.t + 1
        if h >= 3 and h <= most_h and w <= most_w then
            -- (small dark pictures are full of ink, which no letter is)
            local to = min(w, h) >= 10 and p.ink > w * h * 0.6 and blocks or list
            to[#to + 1] = { h, p.ink }
        end
    end
    return weightedMedian(list) or weightedMedian(blocks)
end

-- The signs only a formula has: two short strokes of one length, one right over the
-- other ("="), and a stroke right under something as wide as it is (a fraction, or
-- one of the signs for "at least" and "at most"). In small print a stroke is a line of grey or
-- two, that touches nothing darker.
local function signsOf(ink, runs, pieces, letter)
    local least, most, give = letter * 0.55, letter * 1.8, max(2, letter * 0.25)
    local rows, over = {}, {}
    for _idx, p in ipairs(pieces) do
        local w, h = p.r - p.l + 1, p.b - p.t + 1
        if w >= least and w <= most then
            if h <= letter * 0.3 and p.ink >= w * h * 0.6 then
                rows[#rows + 1] = { l = p.l, t = p.t, r = p.r, b = p.b }
            elseif h >= letter * 0.4 and h <= letter * 1.6 and p.ink <= w * h * 0.5 then
                over[p.l] = over[p.l] or {}
                over[p.l][#over[p.l] + 1] = p
            end
        end
    end
    for _idx, p in ipairs(runs.faint) do
        if p.r - p.l + 1 >= least and p.r - p.l + 1 <= most then
            rows[#rows + 1] = { l = p.l, t = p.y, r = p.r, b = p.y, faint = true }
        end
    end
    table.sort(rows, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        return a.l < b.l
    end)
    local function alike(a, b) return abs(a.l - b.l) + abs(a.r - b.r) <= give end
    local function isWhite(p, y)
        if y < 0 or y >= ink.h then return true end
        for x = p.l, p.r do if ink.at(x, y) >= runs.low then return false end end
        return true
    end
    local strokes, signs = {}, {}
    for _idx, p in ipairs(rows) do
        local into
        for i = #strokes, 1, -1 do
            if strokes[i].t < p.t - letter then break end
            if p.t - strokes[i].b <= 1 and alike(strokes[i], p) then into = strokes[i] break end
        end
        if into then
            into.b, into.faint = max(into.b, p.b), into.faint and p.faint
        else
            strokes[#strokes + 1] = p
        end
    end
    for i = #strokes, 1, -1 do
        local s = strokes[i]
        if s.b - s.t + 1 > max(2, letter * 0.3) or s.faint and not (isWhite(s, s.t - 1) and isWhite(s, s.b + 1)) then table.remove(strokes, i) end
    end
    for i, a in ipairs(strokes) do
        for k = i + 1, #strokes do
            local b = strokes[k]
            if b.t - a.b > letter * 0.6 then break end
            if b.t - a.b > max(1, letter * 0.12) and alike(a, b) then
                signs[#signs + 1] = { l = min(a.l, b.l), t = a.t, r = max(a.r, b.r), b = b.b }
            end
        end
        for l = a.l - floor(give), a.l + floor(give) do
            for _i, p in ipairs(over[l] or {}) do
                if a.t > p.b and a.t - p.b <= letter * 0.4 and alike(a, p) then
                    signs[#signs + 1] = { l = min(a.l, p.l), t = p.t, r = max(a.r, p.r), b = a.b, over = true }
                end
            end
        end
    end
    return signs
end

-- What is no print is left out: pieces far larger than letters (a border, a
-- drawing, a photograph), rules, and specks.
local function markPrint(runs, pieces, letter)
    local tall, wide, speck = letter * 5, max(letter * 14, runs.w * 0.3), max(2, letter * letter * 0.012)
    local rules = {}
    for _idx, p in ipairs(pieces) do
        local w, h = p.r - p.l + 1, p.b - p.t + 1
        -- a rule: long and thin, either way (on a page that lies aslant a long one is
        -- as high as a letter)
        local rule = w > letter * 6 and h < letter * 0.35
        if rule or w > wide and h < letter * 0.9 and p.ink < w * letter * 0.25 then rules[#rules + 1] = p end
        p.print = h <= tall and w <= wide and p.ink > speck and not rule and not (h > letter * 2.5 and w < letter * 0.3)
        p.drawn = not p.print and p.ink > speck
    end
    return rules
end

--------------------------------------------------------------------------------
-- Lines
--------------------------------------------------------------------------------

-- The page taken in upright strips and cells: how much ink of print is where, and
-- how much of what is no print (drawn)
local function gridOf(runs, letter)
    local strip = max(2, floor(letter))
    local cell = max(2, floor(letter))
    local h, strips, cells = runs.h, ceil(runs.w / strip), ceil(runs.h / cell)
    local stride = strips + 1
    local sums, inked, drawn = {}, {}, {}
    for i = 0, h * stride + strips do sums[i] = 0 end
    -- (a few empty cells all around: who looks beside a cell need not ask for the edge)
    local wide = strips + 8
    for i = 0, (cells + 6) * wide do inked[i] = 0 end
    for c = 0, cells do drawn[c] = {} end
    local x0, x1, piece, row = runs.x0, runs.x1, runs.piece, runs.row
    for i = 1, runs.n do
        local print = piece[i].print
        if print or piece[i].drawn then
            local base, c = row[i] * stride, floor(row[i] / cell)
            for s = floor(x0[i] / strip), floor(x1[i] / strip) do
                local from, to = max(x0[i], s * strip), min(x1[i], (s + 1) * strip - 1)
                if print then
                    sums[base + s + 1] = sums[base + s + 1] + to - from + 1
                    inked[(c + 3) * wide + s + 5] = 1
                else
                    drawn[c][s + 1] = (drawn[c][s + 1] or 0) + to - from + 1
                end
            end
        end
    end
    for y = 0, h - 1 do
        local base = y * stride
        for s = 1, strips do sums[base + s] = sums[base + s] + sums[base + s - 1] end
    end
    -- how far the print around a cell goes on beside it, to the left and to the right, up
    -- to paper that is white over about two lines; 0 = the cell stands in such paper
    local from, to = {}, {}
    for c = 0, cells - 1 do
        local base, first, last = (c + 3) * wide + 4, 0, 0
        for k = base + 1, base + strips do
            local ink = inked[k] + inked[k - wide] + inked[k + wide] + inked[k - 2 * wide] + inked[k + 2 * wide]
            first = ink > 0 and (first > 0 and first or k - base) or 0
            from[k] = first
        end
        for k = base + strips, base + 1, -1 do
            last = from[k] > 0 and (last > 0 and last or k - base) or 0
            to[k] = last
        end
    end
    -- sums[y * stride + s]: the ink of a row in the strips up to s;
    -- inked, from, to[(c + 3) * wide + 4 + s]: of cell c in strip s
    return { strip = strip, cell = cell, strips = strips, cells = cells, stride = stride, sums = sums, inked = inked,
        from = from, to = to, wide = wide, drawn = drawn, h = h }
end

-- Whether a strip is the white space between two columns there: print on both its
-- sides in the lines above and below as well
local function betweenColumns(grid, s, c)
    local seen, inked, wide = 0, grid.inked, grid.wide
    for _idx, step in ipairs({ -1, 1 }) do
        local at = c + step
        local k = (at + 3) * wide + 4 + s
        while at >= 0 and at < grid.cells and abs(at - c) <= 14 and inked[k] == 0 do
            if inked[k - 1] + inked[k - 2] + inked[k - 3] + inked[k - 4] > 0
                and inked[k + 1] + inked[k + 2] + inked[k + 3] + inked[k + 4] > 0 then seen = seen + 1 end
            at, k = at + step, k + step * wide
        end
    end
    return seen >= 7
end

-- The rows where print is densest, strip by strip: { { y, v = how dense, above =
-- the thinnest row between it and the one before it, low = how dense that is }, .. }.
-- The strips around a strip are added to it, but not across white paper that goes
-- on over two lines: what stands behind that may be another column.
local function peaksOf(grid, letter)
    local h, strips, stride, sums, cell = grid.h, grid.strips, grid.stride, grid.sums, grid.cell
    local reach = max(1, floor(letter * 5 / grid.strip + 0.5))
    local half = max(1, floor(letter * 0.45))
    -- raw[y + over]: how dense row y is, with white rows over and under the page
    local peaks, raw, over = {}, {}, half + 1
    for i = 0, h + 2 * over do raw[i] = 0 end
    for s = 1, strips do
        for c = 0, grid.cells - 1 do
            local k = (c + 3) * grid.wide + 4 + s
            local top, bottom = c * cell, min(h, (c + 1) * cell) - 1
            if grid.from[k] == 0 then
                for y = top, bottom do raw[y + over] = 0 end
            else
                local a, b = max(grid.from[k], s - reach) - 1, min(grid.to[k], s + reach)
                local whole = (b - a) * grid.strip
                for y = top, bottom do raw[y + over] = (sums[y * stride + b] - sums[y * stride + a]) / whole end
            end
        end
        -- smoothed over about a letter's height, and its peaks: up and down count
        -- where they are a good part of what is there
        local list, sum = {}, 0
        for y = 0, half - 1 do sum = sum + raw[y + over] end
        local rising, best, at, low, low_at = true, 0, nil, 0, 0
        for y = 0, h - 1 do
            sum = sum + raw[y + half + over] - raw[y - half - 1 + over]
            local v = sum / (2 * half + 1)
            if rising then
                if v > best then best, at = v, y end
                if at and best >= 0.015 and v < best * 0.6 then
                    list[#list + 1] = { y = at, v = best, above = low_at, low = low }
                    rising, low, low_at = false, v, y
                end
            else
                if v < low then low, low_at = v, y end
                if v > low / 0.6 + 0.01 then rising, best, at = true, v, y end
            end
        end
        peaks[s] = list
    end
    return peaks
end

-- The peaks of neighbouring strips joined into lines: { [strip] = row, from, to }
local function follow(peaks, grid, letter)
    local lines, open = {}, {}
    local near, skip = letter * 0.5, 3
    for s = 1, grid.strips do
        local list, taken, still = peaks[s], {}, {}
        for _idx, line in ipairs(open) do
            -- the nearest peak, unless another line is nearer to it
            local y, best, far = line[line.to], nil, near
            for k, p in ipairs(list) do
                if abs(p.y - y) <= far then best, far = k, abs(p.y - y) end
            end
            if best and (not taken[best] or taken[best].far > far) then
                if taken[best] then still[#still + 1] = taken[best].line end
                taken[best] = { line = line, far = far }
            else
                still[#still + 1] = line
            end
        end
        local next_open = {}
        for k, p in ipairs(list) do
            local line = taken[k] and taken[k].line
            if line then
                for gone = line.to + 1, s - 1 do line[gone] = line[line.to] end
            else
                line = { from = s }
                lines[#lines + 1] = line
            end
            line[s], line.to = p.y, s
            p.line = line
            next_open[#next_open + 1] = line
        end
        for _idx, line in ipairs(still) do
            -- a wide space: the line goes on behind it, unless a column ends here
            if s - line.to < skip and not betweenColumns(grid, s, floor(line[line.to] / grid.cell)) then
                next_open[#next_open + 1] = line
            end
        end
        open = next_open
    end
    return lines
end

-- Whose ink each run is: the line whose rows it stands in, strip by strip. Fills
-- line.runs and line.letter (how high its letters are).
local function shareOut(runs, pieces, peaks, grid, letter)
    local x0, x1, row, piece = runs.x0, runs.x1, runs.row, runs.piece
    local function lineAt(x, y)
        local list = peaks[min(grid.strips, floor(x / grid.strip) + 1)]
        local found = list[1]
        for k = 2, #list do
            if y >= list[k].above then found = list[k] else break end
        end
        -- (what stands far off, a page number under the last line, is not the line's)
        return found and abs(found.y - y) <= letter * 2 and found.line or nil
    end
    for i = 1, runs.n do
        if piece[i].print then
            local line = lineAt((x0[i] + x1[i]) / 2, row[i])
            if line then
                line.runs = line.runs or {}
                line.runs[#line.runs + 1] = i
            end
        end
    end
    for _idx, p in ipairs(pieces) do
        if p.print and p.b - p.t + 1 >= letter * 0.35 then
            local line = lineAt((p.l + p.r) / 2, (p.t + p.b) / 2)
            if line then
                line.heights = line.heights or {}
                line.heights[#line.heights + 1] = { p.b - p.t + 1, p.ink }
            end
        end
    end
end

-- One line that was followed as two becomes one again: a piece that goes on where
-- another ends (raised figures threw it off its row), or that lies in another's
-- rows (the marks over a large heading, the feet of a few letters).
local function joinUp(lines, runs, letter)
    for _idx, line in ipairs(lines) do
        line.letter = weightedMedian(line.heights)
        local l, r, t, b = runs.w, 0, runs.h, 0
        for _i, i in ipairs(line.runs) do
            l, r = min(l, runs.x0[i]), max(r, runs.x1[i])
            t, b = min(t, runs.row[i]), max(b, runs.row[i])
        end
        line.box = { l = l, r = r, t = t, b = b }
    end
    -- the longer ones first: the others are pieces of them
    table.sort(lines, function(a, b)
        local wa, wb = a.box.r - a.box.l, b.box.r - b.box.l
        if wa ~= wb then return wa > wb end
        return a.box.t < b.box.t
    end)
    local function belongs(a, b)
        local size = max(a.letter, b.letter)
        local shared = min(a.box.r, b.box.r) - max(a.box.l, b.box.l)
        if shared > 0.5 * (b.box.r - b.box.l) then
            local s = floor((max(a.from, b.from) + min(a.to, b.to)) / 2)
            local apart = abs((a[max(a.from, min(a.to, s))]) - (b[max(b.from, min(b.to, s))]))
            local inside = min(a.box.b, b.box.b) - max(a.box.t, b.box.t) >= 0.8 * (b.box.b - b.box.t)
            return inside and (apart <= 0.6 * size or a.letter >= 1.5 * b.letter and apart <= 1.2 * a.letter)
        end
        -- side by side: no further apart than a wide space, and about in one row
        if -shared > 1.2 * letter or -shared < -0.5 * size or size > 2.2 * min(a.letter, b.letter) then return false end
        local left, right = a, b
        if b.box.l < a.box.l then left, right = b, a end
        return abs(left[left.to] - right[right.from]) <= 0.9 * size
    end
    local kept, changed = {}, true
    while changed do
        changed, kept = false, {}
        for _idx, line in ipairs(lines) do
            local into
            for _i, a in ipairs(kept) do
                if belongs(a, line) then into = a break end
            end
            if into then
                for _i, i in ipairs(line.runs) do into.runs[#into.runs + 1] = i end
                for _i, h in ipairs(line.heights) do into.heights[#into.heights + 1] = h end
                for s = line.from, line.to do into[s] = into[s] or line[s] end
                into.from, into.to = min(into.from, line.from), max(into.to, line.to)
                for s = into.from + 1, into.to do into[s] = into[s] or into[s - 1] end
                into.letter = weightedMedian(into.heights)
                local x, y = into.box, line.box
                into.box = { l = min(x.l, y.l), r = max(x.r, y.r), t = min(x.t, y.t), b = max(x.b, y.b) }
                changed = true
            else
                kept[#kept + 1] = line
            end
        end
        lines = kept
    end
    -- (how high its letters are that reach up, an "l" or a "d")
    for _idx, line in ipairs(kept) do line.tall = weightedMedian(line.heights, 0.8) end
    return kept
end

--------------------------------------------------------------------------------
-- Words
--------------------------------------------------------------------------------

-- A line's letters from left to right, those that stand over each other together:
-- { l, r = from where to where in the rows of the letters, out_l, out_r = the same
-- with the tails under those rows, t, b = its rows with those, of = its pieces, gap =
-- the white before it, bare = the same between the letters alone, in letter heights }.
-- Vowel marks over and under the line reach across the spaces, and so does the arm of
-- a kaf: they are out.
local function lettersOf(line, runs, grid)
    local x0, x1, row, piece = runs.x0, runs.x1, runs.row, runs.piece
    local around, under = line.letter * 0.55, line.letter * 1.1
    local ends, stands = {}, {}
    for _idx, i in ipairs(line.runs) do
        local s = floor((x0[i] + x1[i]) / 2 / grid.strip) + 1
        local off = row[i] - line[max(line.from, min(line.to, s))]
        if off >= -around and off <= under then
            local p = ends[piece[i]]
            if not p then
                p = { out_l = x0[i], out_r = x1[i], t = row[i], b = row[i], of = { piece[i] } }
                ends[piece[i]] = p
            end
            p.out_l, p.out_r = min(p.out_l, x0[i]), max(p.out_r, x1[i])
            p.t, p.b = min(p.t, row[i]), max(p.b, row[i])
            if off <= around then
                if not p.l then stands[#stands + 1] = p end
                p.l, p.r = min(p.l or x0[i], x0[i]), max(p.r or x1[i], x1[i])
            end
        end
    end
    table.sort(stands, function(a, b) return a.l < b.l end)
    local letters = {}
    for _idx, p in ipairs(stands) do
        local last = letters[#letters]
        if last and p.l <= last.r + 1 then
            last.r, last.out_l, last.out_r = max(last.r, p.r), min(last.out_l, p.out_l), max(last.out_r, p.out_r)
            last.t, last.b = min(last.t, p.t), max(last.b, p.b)
            last.of[#last.of + 1] = p.of[1]
        else
            letters[#letters + 1] = p
        end
    end
    for i = 2, #letters do
        local a, b = letters[i - 1], letters[i]
        b.gap = (b.out_l - a.out_r - 1) / line.letter
        b.bare = (b.l - a.r - 1) / line.letter
    end
    return letters
end

-- How wide a gap between two words is at least, in letter heights: the gaps of a
-- page come in two heaps, those inside words and those between them, and this is
-- the emptiest place between the heaps.
local function wideFrom(gaps)
    local FROM, TO, BIN = 0.15, 1.0, 0.05
    local usual = 0.38
    if #gaps < 12 then return usual end
    local heap, total = {}, 0
    for i = 0, 40 do heap[i] = 0 end
    for _idx, g in ipairs(gaps) do
        local at = min(39, max(0, g) / BIN - 0.5)
        -- (shared between the two nearest bins: a small print's gaps are one, two
        -- or three pixels, and nothing in between)
        local low = max(0, floor(at))
        local part = max(0, at - low)
        heap[low] = heap[low] + 1 - part
        heap[low + 1] = heap[low + 1] + part
        total = total + 1
    end
    local best, cut = nil, usual
    for i = floor(FROM / BIN + 0.5), floor(TO / BIN + 0.5) do
        local left, right, high_left, high_right = 0, 0, 0, 0
        for k = 0, i - 1 do left, high_left = left + heap[k], max(high_left, heap[k]) end
        for k = i + 1, 40 do right, high_right = right + heap[k], max(high_right, heap[k]) end
        if left >= total * 0.12 and right >= total * 0.08 then
            -- how low the valley is against the lower one of the two heaps
            -- (a little for being far from the usual place)
            local here = (heap[i] + 0.25 * (heap[i - 1] + heap[i + 1])) / min(high_left, high_right) + 0.2 * abs(i * BIN - usual)
            if not best or here < best then best, cut = here, (i + 0.5) * BIN end
        end
    end
    return cut
end

-- The same for one line. Its spaces are alike, since a printer stretches or
-- squeezes all of them: the cut that sets its two heaps furthest apart is the
-- line's, unless it is far from the page's (a line of one word has one heap).
local function wideIn(line, cut)
    local list, total = {}, 0
    for i = 2, #line.letters do
        local gap = min(0.9, max(0, line.letters[i].gap))
        list[#list + 1] = gap
        total = total + gap
    end
    if #list < 5 then return cut end
    table.sort(list)
    local best, at, below = 0, cut, 0
    for i = 1, #list - 1 do
        below = below + list[i]
        local mid = (list[i] + list[i + 1]) / 2
        if list[i + 1] > list[i] and mid >= cut * 0.45 and mid <= cut * 1.6 then
            local apart = (total - below) / (#list - i) - below / i
            local score = i * (#list - i) * apart * apart * (1 - 0.15 * abs(mid / cut - 1))
            if score > best then best, at = score, mid end
        end
    end
    return at
end

-- A line's words: { l, t, r, b } from left to right. ends = before which letters one
-- ends, where that is known; without it the widths of the gaps say it.
local function wordsOf(line, runs, cut, ends)
    local words = {}
    for i, p in ipairs(line.letters) do
        local begins = i == 1
        if ends then
            begins = begins or ends[i]
        else
            -- (a tail may reach under the next word: the letters themselves are then
            -- far apart, further than a tail inside a word sets them)
            begins = begins or p.gap >= cut or p.bare >= cut * 1.5
        end
        if begins then
            words[#words + 1] = { l = p.out_l, t = p.t, r = p.out_r, b = p.b, letters = 1 }
        else
            local w = words[#words]
            w.l, w.r, w.letters = min(w.l, p.out_l), max(w.r, p.out_r), w.letters + 1
            w.t, w.b = min(w.t, p.t), max(w.b, p.b)
        end
    end
    -- everything of the line belongs to a word: its marks and dots over and under,
    -- a comma right behind it
    local x0, x1, row, read = runs.x0, runs.x1, runs.row, runs.read
    local beside = cut * line.letter
    for _idx, i in ipairs(line.runs) do
        local mid = (x0[i] + x1[i]) / 2
        local word, far
        for _i, w in ipairs(words) do
            local d = mid < w.l and w.l - mid or mid > w.r and mid - w.r or 0
            if not far or d < far then word, far = w, d end
        end
        read[i] = far <= beside
        if read[i] then
            word.t, word.b = min(word.t, row[i]), max(word.b, row[i])
            if far > 0 then word.l2, word.r2 = min(word.l2 or x0[i], x0[i]), max(word.r2 or x1[i], x1[i]) end
        end
    end
    for _idx, w in ipairs(words) do
        w.l, w.r = min(w.l, w.l2 or w.l), max(w.r, w.r2 or w.r)
        w.l2, w.r2 = nil, nil
    end
    return words
end

-- A heading set wide has a gap behind every letter: where a line comes out as
-- letters standing alone, evenly apart, its words are cut where the gaps between
-- those are wide (and it is one word where none is)
local function spacedOut(line, words, cut)
    local widths, gaps, alone = {}, {}, 0
    for i, w in ipairs(words) do
        widths[i] = { w.r - w.l + 1, 1 }
        if w.letters == 1 then alone = alone + 1 end
        if i > 1 then gaps[#gaps + 1] = (w.l - words[i - 1].r - 1) / line.letter end
    end
    if #words < 5 or alone < #words * 0.75 or weightedMedian(widths) > line.letter * 1.1 then return nil end
    table.sort(gaps)
    local usual = gaps[floor((#gaps + 1) / 2)]
    if usual > 1 then return nil end        -- a row of figures in a table
    -- (figures and narrow letters among words: their gaps are not all alike)
    local all = {}
    for i = 2, #line.letters do all[#all + 1] = line.letters[i].gap end
    table.sort(all)
    if all[max(1, floor(#all * 0.2))] < all[floor((#all + 1) / 2)] * 0.6 then return nil end
    for i = floor((#gaps + 1) / 2), #gaps - 1 do
        if gaps[i + 1] > gaps[i] * 1.5 then return (gaps[i] + gaps[i + 1]) / 2 end
    end
    return max(cut, gaps[#gaps] + 0.01)
end

-- What stands beside the text (a note in the margin, a column of a few lines) was
-- followed as one line with it: cut where a wide gap ends at the edge at which the
-- other lines around begin, or begins where they end.
local function partAside(lines, runs)
    local out = {}
    -- how many lines near a row begin (or end) at a column
    local function edgeAt(side, x, line)
        local seen, give = 0, line.letter * 0.5
        for _idx, other in ipairs(lines) do
            if other ~= line and abs(other[side] - x) <= give and abs(other.t - line.t) <= line.letter * 30 then seen = seen + 1 end
        end
        return seen
    end
    for _idx, line in ipairs(lines) do
        local from = 1
        local cuts = {}
        for i = 2, #line.words do
            local a, b = line.words[i - 1], line.words[i]
            if b.l - a.r - 1 >= line.letter and (edgeAt("l", b.l, line) >= 3 or edgeAt("r", a.r, line) >= 3) then
                cuts[#cuts + 1] = i
            end
        end
        if #cuts == 0 then
            out[#out + 1] = line
        else
            cuts[#cuts + 1] = #line.words + 1
            for _i, to in ipairs(cuts) do
                local part = { from = line.from, to = line.to, letter = line.letter, tall = line.tall, words = {}, letters = {}, runs = {} }
                for s = line.from, line.to do part[s] = line[s] end
                for k = from, to - 1 do part.words[#part.words + 1] = line.words[k] end
                part.l, part.r = part.words[1].l, part.words[#part.words].r
                for _k, p in ipairs(line.letters) do
                    if p.l >= part.l and p.r <= part.r then part.letters[#part.letters + 1] = p end
                end
                for _k, i in ipairs(line.runs) do
                    if runs.x1[i] >= part.l and runs.x0[i] <= part.r then part.runs[#part.runs + 1] = i end
                end
                part.whole = line
                out[#out + 1] = part
                from = to
            end
        end
    end
    return out
end

--------------------------------------------------------------------------------
-- Which way a line is read, and what is one paragraph
--------------------------------------------------------------------------------

-- line.mid = how far the middle of a line's ink is from its densest row, line.solid =
-- how many letters it has: the dots that lead to a page number are none (p.dot)
local function shapeOf(line, runs, strip)
    line.solid = 0
    for _idx, p in ipairs(line.letters) do
        p.dot = max(p.r - p.l, p.b - p.t) + 1 <= line.letter * 0.4
        if not p.dot then line.solid = line.solid + 1 end
    end
    local ink, offs = 0, 0
    for _idx, i in ipairs(line.whole and line.whole.runs or line.runs) do
        local s = floor((runs.x0[i] + runs.x1[i]) / 2 / strip) + 1
        local dark = runs.x1[i] - runs.x0[i] + 1
        ink, offs = ink + dark, offs + (runs.row[i] - line[max(line.from, min(line.to, s))]) * dark
    end
    line.mid = offs / ink
end

-- Which way each line is read, by what its letters say (script = arabic_print.lua's,
-- of a line): line.arabic = it is Arabic script, line.rtl = it is read from the right,
-- line.sure = its letters leave no doubt. hint = the book is read from the right.
local function directions(lines, hint, script)
    local sum, count = 0, 0
    for _idx, line in ipairs(lines) do
        line.told = script(line)
        if line.told then sum, count = sum + line.told * line.solid, count + line.solid end
    end
    -- the page has a say where a line is too short to tell, or tells little (5: all
    -- its lines are surely Arabic, -5: none is)
    local page = count > 0 and sum / count or 0
    for _idx, line in ipairs(lines) do
        local told = line.told or 0
        line.arabic = told + 0.3 * page > 0.5
        -- (a page of a book read from the right that is not in Arabic: Hebrew)
        line.rtl = line.arabic or hint == true and page <= 0
        line.sure = line.solid >= 6 and (line.arabic and told > 3 or not line.rtl and told < -3)
    end
end

-- The words of the lines of Arabic, by their letters: the gaps alone cut them
-- until here. Returns those lines.
local function arabicWords(lines, runs, cut, look)
    local list, looks = {}, {}
    for _idx, line in ipairs(lines) do
        if line.arabic and #line.letters > 1 then
            list[#list + 1], looks[#looks + 1] = line, look(line)
        end
    end
    for k, ends in ipairs(ArabicPrint.ends(looks)) do list[k].words = wordsOf(list[k], runs, cut, ends) end
    return list
end

-- The line right under each line, in the same column: line.next, line.before,
-- line.pitch = how far apart the two are, line.ruled = a rule stands between them
local function chain(lines, rules)
    table.sort(lines, function(a, b)
        local ya, yb = a.t + a.b, b.t + b.b
        if ya ~= yb then return ya < yb end
        return a.l < b.l
    end)
    local function overlap(a, b) return min(a.r, b.r) - max(a.l, b.l) end
    -- (rows asked where both lines are, for a page that lies aslant)
    local function apart(a, b)
        local s = floor((max(a.from, b.from) + min(a.to, b.to)) / 2)
        return b[max(b.from, min(b.to, s))] + b.mid - a[max(a.from, min(a.to, s))] - a.mid
    end
    for i, a in ipairs(lines) do
        local best, far
        for k = i + 1, #lines do
            local b = lines[k]
            local d = apart(a, b)
            if far and b.t > a.b + far * 2 then break end
            if d > 0 and overlap(a, b) >= 0.5 * min(a.r - a.l, b.r - b.l) and (not far or d < far) then best, far = b, d end
        end
        if best and (not best.before or best.before_far > far) then
            if best.before then best.before.next = nil end
            best.before, best.before_far, a.next, a.pitch = a, far, best, far
        end
    end
    for _idx, a in ipairs(lines) do
        local b = a.next
        if b then
            for _i, rule in ipairs(rules) do
                if rule.t * 2 > a.t + a.b and rule.b * 2 < b.t + b.b
                    and min(rule.r, max(a.r, b.r)) - max(rule.l, min(a.l, b.l)) > a.letter * 4 then
                    a.ruled = true
                    break
                end
            end
        end
    end
end

-- Where a paragraph begins inside a block (lines of one kind, evenly apart): behind
-- a line that ends early, though the next word had room there, and at a line that
-- begins further in than the others. In a list that hangs, at one that does not.
local function breaksIn(block)
    local l, r, from_right, letters = block[1].l, block[1].r, 0, {}
    for i, line in ipairs(block) do
        l, r = min(l, line.l), max(r, line.r)
        from_right = from_right + (line.rtl and 1 or -1)
        letters[i] = { line.letter, 1 }
    end
    local letter = weightedMedian(letters)
    -- how far in a line begins and ends
    local begins, ends = {}, {}
    local centred, sided = 0, 0
    for i, line in ipairs(block) do
        begins[i], ends[i] = line.l - l, r - line.r
        if from_right > 0 then begins[i], ends[i] = ends[i], begins[i] end
        local free = begins[i] + ends[i]
        if free > 2 * letter then
            if abs(begins[i] - ends[i]) < max(letter, free * 0.15) then centred = centred + 1 else sided = sided + 1 end
        end
    end
    centred = centred > sided
    local function further(i) return begins[i] > letter * 0.8 end
    -- which lines stand further in: those a paragraph begins with, or all the others
    local pairs_in, pairs_out, late_in, late_out, count_in = 0, 0, 0, 0, 0
    for i = 1, #block do
        if further(i) then late_in, count_in = late_in + ends[i], count_in + 1 else late_out = late_out + ends[i] end
        if i > 1 and further(i) and further(i - 1) then pairs_in = pairs_in + 1 end
        if i > 1 and not further(i) and not further(i - 1) then pairs_out = pairs_out + 1 end
    end
    local hangs = count_in > 0 and (pairs_in > pairs_out
        or pairs_in == pairs_out and late_in / count_in > late_out / max(1, #block - count_in))
    -- (in ragged text a line may end a word early: there it has to be more)
    local full = 0
    for i = 1, #block do if ends[i] < letter * 0.5 then full = full + 1 end end
    local more = not centred and #block >= 3 and full * 2 < #block and (r - l) * 0.15 or 0
    local early = {}
    for i = 2, #block do
        local line = block[i]
        local word = line.rtl and line.words[#line.words] or line.words[1]
        local free = ends[i - 1] + (centred and begins[i - 1] or 0)
        early[i] = free > max(max(word.r - word.l + 1, letter * 2) + letter * 0.7, more)
        line.first = early[i] or not centred and further(i) == not hangs and (hangs or not further(i - 1) or i == #block or not further(i + 1)) or false
    end
    -- lines that are all broken on purpose are verse, or a list: they stay together
    local i = 2
    while i <= #block do
        local to = i
        while early[to] do to = to + 1 end
        if to - i >= 3 then for k = i, to - 1 do block[k].first = false end end
        i = max(to, i) + 1
    end
end

-- How far apart two lines of one paragraph are at most, in letter heights
local FAR = 7

-- Whether two lines are set in two sizes. Which letter is a line's usual one hangs on its
-- words, an "o" here and an "l" there: larger type is larger in those and in the tall ones.
-- (The pieces of Arabic are whole groups of letters, of any height.)
local function twoSizes(a, b)
    if a.rtl and b.rtl then return max(a.letter, b.letter) > 1.7 * min(a.letter, b.letter) end
    if a.letter < b.letter then a, b = b, a end
    return a.letter > 1.35 * b.letter and a.tall > 1.35 * b.tall
end

-- Where a paragraph begins: line.first
local function breaks(lines)
    -- how far apart the lines around a line are, those of about its size
    local function usual(line)
        local list = {}
        for _idx, way in ipairs({ "before", "next" }) do
            local at = line.before
            for _i = 1, 5 do
                at = at and at[way]
                if at and at.next and not twoSizes(at, line) then
                    list[#list + 1] = at.pitch
                end
            end
        end
        table.sort(list)
        return list[floor(#list * 0.35 + 0.5)] or list[1]
    end
    for _idx, line in ipairs(lines) do
        local a = line.before
        if not a then
            line.first = true
        else
            local letter = max(a.letter, line.letter)
            local other = usual(line)
            -- (where a page has a few lines far apart, that is no usual distance)
            line.first = a.ruled or a.pitch > (other and min(max(1.35 * other, 1.6 * letter), FAR * letter) or 3.8 * letter)
                or twoSizes(a, line)
                or a.rtl ~= line.rtl and a.sure and line.sure
        end
    end
    local blocks = {}
    for _idx, line in ipairs(lines) do
        if line.first then
            local block = { line }
            while block[#block].next and not block[#block].next.first do block[#block + 1] = block[#block].next end
            blocks[#blocks + 1] = block
        end
    end
    for _idx, block in ipairs(blocks) do breaksIn(block) end
end

--- The lines and words of a page.
--- @param opts table|nil  { rtl = true: the book is in a script read from the right,
---   least = how high a letter must be: with smaller ones nothing is read }
--- @return table|nil { w, h = the picture's, letter = how high a letter is, lines = {
---   { l, t, r, b, letter, words = { { l, t, r, b, line }, .. }, rtl, next, before,
---   first = begins a paragraph, [strip] = its row there }, .. }, loose = { { l, t, r,
---   b, drawn }, .. } the pieces that are in no word, or not whole (drawn: no print),
---   signs = what only a formula has, "=" and a stroke under something (over = true),
---   rules = the strokes across the page, strip, cell, drawn }, in pixels of the
---   picture, first to last included
--- @return number|nil letter  where the letters are too small: how high they are
function PageWords.read(ink, opts)
    local runs = runsOf(ink, levelOf(ink))
    runs.read = {}      -- which of them are in a word
    local pieces = piecesOf(runs)
    local letter = letterHeight(pieces, runs)
    if letter and opts and opts.least and letter < opts.least then return nil, letter end
    if not letter then
        return { lines = {}, loose = {}, signs = {}, rules = {}, w = ink.w, h = ink.h, letter = 1, strip = 1, cell = 1, drawn = {} }
    end
    local rules = markPrint(runs, pieces, letter)
    local grid = gridOf(runs, letter)
    local peaks = peaksOf(grid, letter)
    local found = follow(peaks, grid, letter)
    shareOut(runs, pieces, peaks, grid, letter)
    local with, lines, gaps = {}, {}, {}
    for _idx, line in ipairs(found) do
        if line.runs and line.heights then with[#with + 1] = line end
    end
    for _idx, line in ipairs(joinUp(with, runs, letter)) do
        line.letters = lettersOf(line, runs, grid)
        if #line.letters > 0 then
            for i = 2, #line.letters do gaps[#gaps + 1] = line.letters[i].gap end
            lines[#lines + 1] = line
        end
    end
    local cut = wideFrom(gaps)
    local function around(line)
        line.l, line.r, line.t, line.b = nil, nil, nil, nil
        for _i, w in ipairs(line.words) do
            w.line = line
            line.l, line.r = min(line.l or w.l, w.l), max(line.r or w.r, w.r)
            line.t, line.b = min(line.t or w.t, w.t), max(line.b or w.b, w.b)
        end
    end
    for _idx, line in ipairs(lines) do
        local own = wideIn(line, cut)
        line.words = wordsOf(line, runs, own)
        local wider = spacedOut(line, line.words, own)
        if wider then line.words = wordsOf(line, runs, wider) end
        around(line)
    end
    lines = partAside(lines, runs)
    for _idx, line in ipairs(lines) do
        around(line)
        shapeOf(line, runs, grid.strip)
    end
    local function asked(what) return function(line) return what(line, runs, grid.strip, wideIn(line, cut), cut) end end
    directions(lines, opts and opts.rtl, asked(ArabicPrint.script))
    for _idx, line in ipairs(arabicWords(lines, runs, cut, asked(ArabicPrint.look))) do around(line) end
    chain(lines, rules)
    breaks(lines)
    -- (what only the reading needed goes: the page is kept while it is on the screen)
    for _idx, line in ipairs(lines) do
        line.runs, line.heights, line.tall, line.letters, line.box, line.whole, line.told = nil, nil, nil, nil, nil, nil, nil
        for i, w in ipairs(line.words) do w.at, w.letters = i, nil end
    end
    local loose = {}
    for i, read in pairs(runs.read) do
        local p = runs.piece[i]
        if read then p.read = (p.read or 0) + runs.x1[i] - runs.x0[i] + 1 end
    end
    for _idx, p in ipairs(pieces) do
        if (p.print or p.drawn) and (p.read or 0) < p.ink then
            loose[#loose + 1] = { l = p.l, t = p.t, r = p.r, b = p.b, drawn = p.drawn }
        end
    end
    local strokes = {}
    for i, p in ipairs(rules) do strokes[i] = { l = p.l, t = p.t, r = p.r, b = p.b } end
    return { lines = lines, loose = loose, signs = signsOf(ink, runs, pieces, letter), rules = strokes, letter = letter, cut = cut, w = ink.w, h = ink.h,
        strip = grid.strip, cell = grid.cell, drawn = grid.drawn }
end

--------------------------------------------------------------------------------
-- What is picked
--------------------------------------------------------------------------------

-- The row a line's letters stand on, at a column
local function rowAt(page, line, x)
    return line[max(line.from, min(line.to, floor(x / page.strip) + 1))] + line.mid
end

-- How much of a box is ink that is no print, 0 to 1
local function drawnIn(page, l, t, r, b)
    local cell, strip, sum = page.cell, page.strip, 0
    if r < l or b < t then return 0 end
    for c = floor(t / cell), floor(b / cell) do
        local row = page.drawn[c]
        local rows = min(b, (c + 1) * cell - 1) - max(t, c * cell) + 1
        for s = floor(l / strip), floor(r / strip) do
            local amount = row and row[s + 1]
            if amount then
                sum = sum + amount * rows * (min(r, (s + 1) * strip - 1) - max(l, s * strip) + 1) / (cell * strip)
            end
        end
    end
    return sum / ((r - l + 1) * (b - t + 1))
end

-- Whether what looks like a word is one: in a photograph, or where print is white
-- on black, it is a bit of the picture
local function isPrint(page, w)
    return drawnIn(page, w.l, w.t, w.r, w.b) <= 0.2
end

--- The word at a place (0 to 1), or nil where none is near enough for a fingertip.
--- @param reach number|nil  how far beside a line's end the finger may be, in letters
---   (1 for a touch; more for one on its way)
function PageWords.at(page, x, y, reach)
    x, y, reach = x * page.w, y * page.h, reach or 1
    local line, far
    for _idx, one in ipairs(page.lines) do
        local beyond = max(0, one.l - x, x - one.r)
        local d = abs(rowAt(page, one, x) - y)
        if beyond <= reach * one.letter and d <= one.letter * 1.4 and (not far or d + beyond < far) then
            line, far = one, d + beyond
        end
    end
    if not line then return nil end
    local word, off
    for _idx, w in ipairs(line.words) do
        local d = max(0, w.l - x, x - w.r)
        if not off or d < off then word, off = w, d end
    end
    return off <= reach * line.letter and isPrint(page, word) and word or nil
end

--- The words of a line's paragraph, from its first line to its last.
function PageWords.paragraph(line)
    while line.before and not line.first do line = line.before end
    local words = {}
    repeat
        for _idx, w in ipairs(line.words) do words[#words + 1] = w end
        line = line.next
    until not line or line.first
    return words
end

--- Whether a word stands in running text: not a label, a heading, or a number in a
--- table (whose columns stand far apart).
function PageWords.running(word)
    local line, gaps = word.line, {}
    if #line.words < 5 then return false end
    for i = 2, #line.words do gaps[i - 1] = line.words[i].l - line.words[i - 1].r - 1 end
    table.sort(gaps)
    if gaps[ceil(#gaps / 2)] > line.letter * 1.1 then return false end
    return #line.words >= 8 or not line.first or line.next ~= nil and not line.next.first
end

-- A box as a frame of the page
local function frameOf(page, l, t, r, b)
    local function share(v, whole) return max(0, min(1, v / whole)) end
    return { x0 = share(l, page.w), y0 = share(t, page.h), x1 = share(r + 1, page.w), y1 = share(b + 1, page.h) }
end

-- What of a box lies beside another one: its largest rest, or nil
local function beside(o, k)
    if o.r < k.l or o.l > k.r or o.b < k.t or o.t > k.b then return o end
    local best, most
    local function rest(l, t, r, b)
        local size = (r - l + 1) * (b - t + 1)
        if r >= l and b >= t and (not most or size > most) then best, most = { l = l, t = t, r = r, b = b }, size end
    end
    rest(o.l, o.t, k.l - 1, o.b)
    rest(k.r + 1, o.t, o.r, o.b)
    rest(o.l, o.t, o.r, k.t - 1)
    rest(o.l, k.b + 1, o.r, o.b)
    return best
end

-- The part a box { l, t, r, b } cuts out around some words: the others in it are out
local function partIn(page, box, picked, rows)
    local out, boxes = {}, {}
    for _idx, line in ipairs(page.lines) do
        if line.r >= box.l and line.l <= box.r and line.b >= box.t and line.t <= box.b then
            for _i, w in ipairs(line.words) do
                if not picked[w] and w.r >= box.l and w.l <= box.r and w.b >= box.t and w.t <= box.b and isPrint(page, w) then
                    -- (a pixel more: a letter's edge is grey)
                    local rest = { l = max(box.l, w.l - 1), t = max(box.t, w.t - 1), r = min(box.r, w.r + 1), b = min(box.b, w.b + 1) }
                    for _k, row in ipairs(rows) do rest = rest and beside(rest, row) end
                    if rest then out[#out + 1] = frameOf(page, rest.l, rest.t, rest.r, rest.b) end
                end
            end
        end
    end
    for i, row in ipairs(rows) do boxes[i] = frameOf(page, row.l, row.t, row.r, row.b) end
    return { frame = frameOf(page, box.l, box.t, box.r, box.b), out = out, boxes = boxes }
end

-- A box (or none yet) grown over another one
local function join(box, o)
    box = box or { l = o.l, t = o.t, r = o.r, b = o.b }
    box.l, box.t, box.r, box.b = min(box.l, o.l), min(box.t, o.t), max(box.r, o.r), max(box.b, o.b)
    return box
end

-- A box with a little paper around it
local function padded(page, box, letter)
    local side, over = letter * 0.4, letter * 0.25
    return { l = max(0, floor(box.l - side)), t = max(0, floor(box.t - over)),
        r = min(page.w - 1, ceil(box.r + side)), b = min(page.h - 1, ceil(box.b + over)) }
end

-- Some words' boxes, one for each line, the box around all of them, and how high
-- their letters are
local function rowsOf(page, words)
    local rows, of, all, letter = {}, {}, nil, 0
    for _idx, w in ipairs(words) do
        local line = w.line
        -- (a tall sign in a line makes no large print of it)
        local size = min(line.letter, page.letter * 2.5)
        -- (a dash or a comma alone still stands in a line)
        local at, half = rowAt(page, line, (w.l + w.r) / 2), size * 0.6
        local t, b = min(w.t, floor(at - half)), max(w.b, ceil(at + half))
        local row = join(of[line], { l = w.l, t = t, r = w.r, b = b })
        if not of[line] then of[line], rows[#rows + 1] = row, row end
        all, letter = join(all, row), max(letter, size)
    end
    return rows, all, letter
end

--- How some words are cut out of the page, with a little paper around them.
--- @return table { frame, out, boxes } as the head of this file says
function PageWords.part(page, words)
    local picked = {}
    for _idx, w in ipairs(words) do picked[w] = true end
    local rows, box, letter = rowsOf(page, words)
    return partIn(page, padded(page, box, letter), picked, rows)
end

--- Where some words begin and where they end, as they are read: the middle of the first
--- one and of the last one, each in the row its letters stand on.
--- @param words table  as `part` takes them, line by line
--- @return table { { x, y }, { x, y } }, 0 to 1
--- @return table first, table last  these two words
function PageWords.ends(page, words)
    local first, last = words[1], words[#words]
    for _idx, w in ipairs(words) do
        local rtl = w.line.rtl
        if w.line == first.line and (rtl and w.at > first.at or not rtl and w.at < first.at) then first = w end
        if w.line == last.line and (rtl and w.at < last.at or not rtl and w.at > last.at) then last = w end
    end
    local function middle(w)
        local x = (w.l + w.r + 1) / 2
        return { x = x / page.w, y = (rowAt(page, w.line, x) + 0.5) / page.h }
    end
    return { middle(first), middle(last) }, first, last
end

--- The page's words as KOReader keeps the ones of a page (KoptInterface:getTextBoxes): a
--- list of lines { x0, y0, x1, y1, { x0, y0, x1, y1 }, .. }, from the left, each word as
--- high as its line. (No line of it is without a word: KOReader would stumble over one.)
--- @param w, h number  the page's size in its own measure
function PageWords.boxes(page, w, h)
    local by_x, by_y, lines = w / page.w, h / page.h, {}
    for _idx, line in ipairs(page.lines) do
        local box = { x0 = line.l * by_x, y0 = line.t * by_y, x1 = (line.r + 1) * by_x, y1 = (line.b + 1) * by_y }
        for _i, word in ipairs(line.words) do
            if isPrint(page, word) then
                box[#box + 1] = { x0 = word.l * by_x, y0 = box.y0, x1 = (word.r + 1) * by_x, y1 = box.y1 }
            end
        end
        if box[1] then lines[#lines + 1] = box end
    end
    return lines
end

-- Whether what a line is made of is as narrow as letters and signs are, not as words
local function isNarrow(line)
    local widths = {}
    for i, w in ipairs(line.words) do widths[i] = w.r - w.l + 1 end
    table.sort(widths)
    return widths[ceil(#widths / 2)] <= line.letter * 1.35
end

-- How many lines a line's paragraph has
local function linesOf(line)
    while line.before and not line.first do line = line.before end
    local n = 1
    while line.next and not line.next.first do n, line = n + 1, line.next end
    return n
end

-- The number at a column's far edge that a line ends with, or nil: its last word, far
-- from the one before
local function numberOf(page, line, edge)
    local n, letter = #line.words, page.letter
    local last, one = line.words[n], line.words[n - 1]
    if one and abs(last.r - edge) <= letter * 1.5 and last.r - last.l <= letter * 7 and last.l - one.r >= letter * 2.5 then return last end
end

-- The column a line stands in, by the page's lines of text over and under it: { l, r },
-- from where they begin to how far they reach. nil where no two begin at one edge.
local function columnOf(page, line)
    local letter, wide = page.letter, {}
    for _idx, o in ipairs(page.lines) do
        if o ~= line and #o.words >= 5 and o.r - o.l >= letter * 20
            and min(o.r, line.r) - max(o.l, line.l) >= 0.5 * min(o.r - o.l, line.r - line.l) then
            wide[#wide + 1] = o
        end
    end
    -- how many share an edge with one, how far those reach, and how near the nearest is
    local function sharing(side, one)
        local n, r, near = 0, 0, page.h
        for _idx, o in ipairs(wide) do
            if abs(o[side] - one[side]) <= letter * 0.5 then
                n, r, near = n + 1, max(r, o.r), min(near, max(o.t - line.b, line.t - o.b))
            end
        end
        return n, r, near
    end
    local far, most = 0, 1
    for _idx, o in ipairs(wide) do
        local n = sharing("r", o)
        if n > most then far, most = o.r, n elseif most == 1 then far = max(far, o.r) end
    end
    local best, count
    for _idx, o in ipairs(wide) do
        if not numberOf(page, o, far) then
            local n, r, near = sharing("l", o)
            -- (a list, or a passage, stands further in than the text and reaches as far)
            if n >= 2 and r >= far - letter * 2 then
                local around = near <= letter * 15 and o.l <= line.l + letter * 0.5
                if not best or around and (not best.around or o.l > best.l) or not best.around and not around and n > count then
                    best, count = { l = o.l, r = far, around = around }, n
                end
            end
        end
    end
    return best
end

--- The formula at a place, where one stands by itself: in from both edges of its
--- column with no text beside it, or made of single letters; and it has a sign only a
--- formula has. A fraction is read as two lines or three, and the limits of a sum as
--- lines of their own or as nothing: what stands close over and under goes with it.
--- The number beside it does not.
--- @return table|nil { frame, out, boxes }
--- @return table|nil words  the ones in it
function PageWords.formula(page, x, y)
    local letter, at = page.letter, PageWords.at(page, x, y)
    local seed, far = at and at.line, nil
    if not seed then
        for _idx, line in ipairs(page.lines) do
            local d = max(0, line.l - x * page.w, x * page.w - line.r) + max(0, line.t - y * page.h, y * page.h - line.b)
            if d <= letter * 2 and (not far or d < far) then seed, far = line, d end
        end
        if not seed then return nil end
    end
    local column = columnOf(page, seed)
    -- where a line begins and ends, its number left out
    local function extent(line)
        local number = column and numberOf(page, line, column.r)
        if number then return line.l, line.words[#line.words - 1].r, number end
        if column and #line.words == 1 and abs(line.r - column.r) <= letter * 1.5 and line.r - line.l <= letter * 7
            and line.l - column.l >= letter * 10 then return line.l, nil, line.words[1] end
        return line.l, line.r
    end
    local function may(line)
        local l, r = extent(line)
        if not r then return false end
        if not column then return linesOf(line) <= 2 and (isNarrow(line) or not PageWords.running(line.words[1])) end
        local begins, ends = l - column.l, column.r - r
        if line.rtl then begins, ends = ends, begins end
        return begins >= letter * 6 or begins >= letter * 3 and ends >= letter * 2 or linesOf(line) == 1 and isNarrow(line)
    end
    local _l, _r, number = extent(seed)
    if at and at == number or not may(seed) then return nil end
    local box, words, picked, met = nil, {}, {}, {}
    local function add(o)
        met[o] = true
        if not o.words then box = join(box, o) return end
        local _from, _to, its_number = extent(o)
        for _idx, w in ipairs(o.words) do
            if w ~= its_number then box, words[#words + 1], picked[w] = join(box, w), w, true end
        end
    end
    add(seed)
    -- (a piece of a line of text is not the formula's)
    local function isFree(o)
        for _idx, line in ipairs(page.lines) do
            if o.l <= line.r and o.r >= line.l and o.t + o.b >= line.t * 2 and o.t + o.b <= line.b * 2 and not may(line) then
                return false
            end
        end
        return o.b - o.t <= letter * 8 and o.r - o.l <= letter * 40
    end
    local more
    repeat
        more = false
        for _idx, line in ipairs(page.lines) do
            local l, r = extent(line)
            if not met[line] and r then
                local side, over = max(l - box.r, box.l - r), max(line.t - box.b, box.t - line.b)
                -- what stands in its rows is part of it, or it is a part of a line of text itself
                local mid = (line.t + line.b) / 2
                local in_rows = mid >= box.t and mid <= box.b
                    and (column and r >= column.l - letter and l <= column.r + letter or not column and side <= letter * 3)
                -- (a small line over or under it is a limit)
                local limit = #line.words <= 3 and l >= box.l - letter and r <= box.r + letter
                if not may(line) then
                    if in_rows then return nil end
                elseif in_rows or side <= letter * 1.2 and over <= letter * (limit and 0.9 or 0.6) then
                    add(line)
                    more = true
                end
            end
        end
        for _idx, o in ipairs(page.loose) do
            local in_rows = o.t + o.b >= box.t * 2 and o.t + o.b <= box.b * 2
            if not met[o] and max(o.l - box.r, box.l - o.r) <= letter * (in_rows and 1.6 or 0.6) and max(o.t - box.b, box.t - o.b) <= letter * 0.9 and isFree(o) then
                add(o)
                more = true
            end
        end
    until not more
    for _idx, s in ipairs(page.signs) do
        if s.l >= box.l and s.r <= box.r and s.t >= box.t and s.b <= box.b then
            local part = partIn(page, padded(page, box, letter), picked, { box })
            part.boxes = { part.frame }
            return part, words
        end
    end
    return nil
end

--- A frame drawn by hand, fitted to the words: one that is more than half inside is
--- in as a whole, any other is out. The sides then stand around the words, except
--- where something drawn is between: there they stay as they were drawn.
--- @param frame table  page_frame.lua's
--- @return table { frame, out, boxes, drawn = whether it holds something drawn }
--- @return table words  the ones that are in
function PageWords.fit(page, frame)
    local l, t, r, b = frame.x0 * page.w, frame.y0 * page.h, frame.x1 * page.w, frame.y1 * page.h
    local words, picked = {}, {}
    for _idx, line in ipairs(page.lines) do
        if line.r >= l and line.l <= r and line.b >= t and line.t <= b then
            for _i, w in ipairs(line.words) do
                local at, half = rowAt(page, line, (w.l + w.r) / 2), line.letter * 0.6
                if min(r, w.r + 1) - max(l, w.l) >= 0.5 * (w.r - w.l + 1)
                    and min(b, at + half) - max(t, at - half) >= half and isPrint(page, w) then
                    words[#words + 1], picked[w] = w, true
                end
            end
        end
    end
    local box = { l = floor(l), t = floor(t), r = ceil(r) - 1, b = ceil(b) - 1 }
    -- (more than a dot of it)
    local function drawn(from_l, from_t, to_r, to_b)
        return drawnIn(page, from_l, from_t, to_r, to_b) * (to_r - from_l + 1) * (to_b - from_t + 1) > page.letter
    end
    -- (a stroke inside one long word is about that word)
    if #words == 0 and drawnIn(page, box.l, box.t, box.r, box.b) == 0 then
        local word = PageWords.at(page, (frame.x0 + frame.x1) / 2, (frame.y0 + frame.y1) / 2)
        if word then words[1], picked[word] = word, true end
    end
    if #words == 0 then
        local part = partIn(page, box, picked, {})
        part.frame, part.drawn = frame, drawn(box.l, box.t, box.r, box.b)
        return part, words
    end
    local rows, around, letter = rowsOf(page, words)
    -- (print that is in no word: the limits of a sum)
    for _idx, o in ipairs(page.loose) do
        local x, y = (o.l + o.r) / 2, (o.t + o.b) / 2
        if not o.drawn and x >= l and x <= r and y >= t and y <= b then around = join(around, o) end
    end
    around = padded(page, around, letter)
    if drawn(box.l, box.t, around.l - 1, box.b) then around.l = min(around.l, box.l) end
    if drawn(around.r + 1, box.t, box.r, box.b) then around.r = max(around.r, box.r) end
    if drawn(box.l, box.t, box.r, around.t - 1) then around.t = min(around.t, box.t) end
    if drawn(box.l, around.b + 1, box.r, box.b) then around.b = max(around.b, box.b) end
    local part = partIn(page, around, picked, rows)
    part.drawn = drawn(around.l, around.t, around.r, around.b)
    return part, words
end

--- The lines some words stand in, with those above and below them in the same
--- paragraph, for somebody who is to know what they mean there.
--- @param above number  how many lines before theirs, at most
--- @param below number|nil  and after theirs; nil = nothing after the words
--- @return table|nil { frame, out, boxes, mark = where the words stand, a frame for
---   each line of theirs }; nil when they are all there is, or not in one paragraph
function PageWords.around(page, words, above, below)
    local mine, first, last = {}, words[1].line, words[1].line
    for _idx, w in ipairs(words) do
        local line = w.line
        local m = mine[line] or { from = w.at, to = w.at }
        m.from, m.to = min(m.from, w.at), max(m.to, w.at)
        mine[line] = m
    end
    while first.before and not first.first and mine[first.before] do first = first.before end
    while last.next and not last.next.first and mine[last.next] do last = last.next end
    local theirs = last
    for _i = 1, above do if first.before and not first.first then first = first.before end end
    for _i = 1, below or 0 do if last.next and not last.next.first then last = last.next end end
    local all, at, met = {}, first, {}
    while at do
        local ends = not below and at == theirs and mine[at]
        for i, w in ipairs(at.words) do
            if not ends or at.rtl and i >= ends.from or not at.rtl and i <= ends.to then all[#all + 1] = w end
        end
        met[at] = true
        if at == last then break end
        at = at.next
    end
    for line in pairs(mine) do if not met[line] then return nil end end
    if #all <= #words then return nil end
    local part = PageWords.part(page, all)
    part.mark = {}
    local rows, _box, letter = rowsOf(page, words)
    local side, over = letter * 0.25, letter * 0.15
    for i, row in ipairs(rows) do part.mark[i] = frameOf(page, row.l - side, row.t - over, row.r + side, row.b + over) end
    return part
end

--- The same for a formula: the lines of text over and under it, where it is said
--- what its letters stand for.
--- @param frame table  the formula's
--- @return table|nil  as around's
function PageWords.aroundFormula(page, frame, above, below)
    local box = { l = frame.x0 * page.w, t = frame.y0 * page.h, r = frame.x1 * page.w - 1, b = frame.y1 * page.h - 1 }
    local all, met = join(nil, box), false
    local function add(way, most)
        local line, far
        for _idx, one in ipairs(page.lines) do
            local d = way == "before" and box.t - one.b or one.t - box.b
            if d > -page.letter * 0.5 and d <= page.letter * FAR and one.l <= box.r and one.r >= box.l and (not far or d < far) then
                line, far = one, d
            end
        end
        for _i = 1, most do
            if not line then break end
            all, met, line = join(all, line), true, line[way]
        end
    end
    add("before", above)
    add("next", below or 0)
    if not met then return nil end
    -- (the formula's number stands beside it)
    local picked = {}
    for _idx, line in ipairs(page.lines) do
        if line.l >= all.l and line.r <= all.r and line.t >= all.t and line.b <= all.b then
            for _i, w in ipairs(line.words) do picked[w] = true end
        end
    end
    local part = partIn(page, padded(page, all, page.letter), picked, {})
    part.mark = { frame }
    return part
end

--- The words from one to another as they are read: the rest of the first one's line,
--- the lines between, and the last one's line up to it.
--- @return table words
function PageWords.between(page, a, b)
    local words = {}
    local function add(line, from, to)
        for i = from, to do words[#words + 1] = line.words[i] end
    end
    if a.line == b.line then
        add(a.line, min(a.at, b.at), max(a.at, b.at))
        return words
    end
    local first, last = a, b
    if rowAt(page, a.line, a.l) > rowAt(page, b.line, b.l) then first, last = b, a end
    local lines, at = {}, first.line
    while at and at ~= last.line do lines[#lines + 1], at = at, at.next end
    if at then
        for i, line in ipairs(lines) do
            if i > 1 then add(line, 1, #line.words)
            elseif line.rtl then add(line, 1, first.at) else add(line, first.at, #line.words) end
        end
        if last.line.rtl then add(last.line, last.at, #last.line.words) else add(last.line, 1, last.at) end
        return words
    end
    -- one does not lead down to the other (two columns, a figure between them): what
    -- stands in the rectangle from one to the other
    local l, r = min(a.l, b.l), max(a.r, b.r)
    local top, bottom = rowAt(page, first.line, first.l), rowAt(page, last.line, last.l)
    for _idx, line in ipairs(page.lines) do
        for _i, w in ipairs(line.words) do
            local mid, row = (w.l + w.r) / 2, rowAt(page, line, w.l)
            if mid >= l and mid <= r and row >= top - line.letter * 0.5 and row <= bottom + line.letter * 0.5 then
                words[#words + 1] = w
            end
        end
    end
    return words
end

--------------------------------------------------------------------------------
-- A text that goes on on the next page
--------------------------------------------------------------------------------

local function median(list)
    table.sort(list)
    return list[ceil(#list / 2)]
end

-- Whether one of two lines stands over the other, not beside it
local function isOver(a, b) return a.l <= b.r and b.l <= a.r end

-- What of a page may be its text: the lines in the width of the long ones, and a number
-- that hangs right beside one of them. body.bits = the lines of a letter or two that are
-- in no other line's row, and not as far from one as the lines are apart: what a scan's
-- dark edge is read as. They say nothing about where the text begins and ends.
local function bodyOf(page)
    local l, r, from_right, letters, pitches = page.w, 0, 0, {}, {}
    for _idx, line in ipairs(page.lines) do
        from_right = from_right + (line.rtl and #line.words or -#line.words)
        if #line.words >= 4 then
            l, r = min(l, line.l), max(r, line.r)
            if line.next and #line.next.words >= 4 then pitches[#pitches + 1] = line.pitch end
        end
    end
    if r < l then l, r = 0, page.w end
    local letter, pitch, lines, bits = page.letter, median(pitches) or 2 * page.letter, {}, {}
    -- whether a line stands in a longer one's row (how far beside it), or one line from it
    local function placeOf(line)
        local x, near, follows = (line.l + line.r) / 2, nil, false
        local at = rowAt(page, line, x)
        for _idx, one in ipairs(page.lines) do
            if one.r - one.l > 3 * letter then
                local far, side = abs(rowAt(page, one, x) - at), max(line.l - one.r, one.l - line.r)
                if far <= 0.4 * letter and (not near or side < near) then near = side end
                if side <= 0 and abs(far - pitch) <= 0.15 * pitch then follows = true end
            end
        end
        return near, follows
    end
    for _idx, line in ipairs(page.lines) do
        local near, follows
        if line.r - line.l <= 3 * letter then near, follows = placeOf(line) end
        if line.r >= l and line.l <= r or near and near <= 3 * letter then
            lines[#lines + 1], bits[line] = line, line.r - line.l <= 3 * letter and not near and not follows
            for _i = 1, #line.words do letters[#letters + 1] = line.letter end
        end
    end
    return { page = page, lines = lines, bits = bits, l = l, r = r, letter = median(letters) or letter, pitch = pitch, rtl = from_right > 0 }
end

-- Lines put in rows, from the top of a page down or from its foot up
local function inRows(lines, from_foot, without)
    local list, rows = {}, {}
    for _idx, line in ipairs(lines) do
        if not (without and without[line]) then list[#list + 1] = line end
    end
    table.sort(list, function(a, b)
        local ya, yb = a.t + a.b, b.t + b.b
        if ya == yb then return a.l < b.l end
        if from_foot then return ya > yb end
        return ya < yb
    end)
    for _idx, line in ipairs(list) do
        local row, mid = rows[#rows], (line.t + line.b) / 2
        if row and abs(row.mid - mid) < min(row.letter, line.letter) * 0.8 then
            row.l, row.r, row.letter = min(row.l, line.l), max(row.r, line.r), max(row.letter, line.letter)
            row[#row + 1] = line
        else
            rows[#rows + 1] = { line, l = line.l, r = line.r, mid = mid, letter = line.letter }
        end
    end
    for _idx, row in ipairs(rows) do
        row.words = {}
        for _i, line in ipairs(row) do
            for _k, w in ipairs(line.words) do row.words[#row.words + 1] = w end
        end
        table.sort(row.words, function(a, b) return a.l < b.l end)
    end
    return rows
end

-- The row at a page's head or foot that is none of its text, told by the page beside
-- it: both have one at that height, and it is a number, or the same words, or it
-- stands apart from the text.
local function outerRow(body, other, at_foot)
    local ends = {}
    for i, one in ipairs({ body, other }) do
        local rows = inRows(one.lines, at_foot, one.bits)
        local row, nearest = rows[1], rows[2]
        if #rows < 3 then return nil end
        local apart = abs(row.mid - nearest.mid) >= 1.35 * one.pitch
        for _idx, rule in ipairs(one.page.rules) do
            local y = (rule.t + rule.b) / 2
            if y > min(row.mid, nearest.mid) and y < max(row.mid, nearest.mid) then apart = true end
        end
        ends[i] = { row = row, y = row.mid / one.page.h, letter = one.letter / one.page.h,
            short = #row.words <= 3 and row.r - row.l <= 8 * one.letter, apart = apart and row.letter <= 1.5 * one.letter }
    end
    local mine, its = ends[1], ends[2]
    if abs(mine.y - its.y) > max(mine.letter, its.letter) then return nil end
    if mine.short and its.short or mine.apart and its.apart then return mine.row end
    local a, b = mine.row, its.row
    if #a.words < 2 or #a.words ~= #b.words then return nil end
    for i, w in ipairs(a.words) do
        local o = b.words[i]
        if max(abs(w.l - a.l - o.l + b.l), abs(w.r - a.l - o.r + b.l)) > 0.5 * min(a.letter, b.letter) then return nil end
    end
    return a
end

-- The notes at a page's foot: under a stroke that begins where the lines do, in smaller
-- print. More than one such part, each under its own stroke: all of them.
local function notesOf(body)
    local page, lines, from = body.page, body.lines, nil
    local rules = {}
    for _idx, rule in ipairs(page.rules) do
        if (body.rtl and body.r - rule.r or rule.l - body.l) <= 0.05 * (body.r - body.l) and rule.t >= 0.4 * page.h then
            rules[#rules + 1] = (rule.t + rule.b) / 2
        end
    end
    table.sort(rules)
    -- how high the words between two heights are, how far apart the lines, how many lines
    local function sizes(top, bottom)
        local high, pitches, n = {}, {}, 0
        for _idx, line in ipairs(lines) do
            local y = (line.t + line.b) / 2
            if y > top and y < bottom then
                n = n + 1
                for _i, w in ipairs(line.words) do high[#high + 1] = w.b - w.t + 1 end
                if line.next and line.next.t + line.next.b < 2 * bottom and #line.words >= 4 then pitches[#pitches + 1] = line.pitch end
            end
        end
        return median(high), median(pitches), n
    end
    for i = #rules, 1, -1 do
        local high, pitch, n = sizes(0, rules[i])
        local its_high, its_pitch, its_n = sizes(rules[i], rules[i + 1] or page.h)
        if n < 3 or its_n > 0 and not (its_high <= 0.75 * high or its_high <= 0.95 * high and pitch and (its_pitch or pitch) <= 0.85 * pitch) then break end
        if its_n > 0 then from = rules[i] end
    end
    local notes = {}
    for _idx, line in ipairs(lines) do
        if from and (line.t + line.b) / 2 > from then notes[line] = true end
    end
    return notes
end

-- The columns some lines stand in, from the left, or nil where there are none: columns
-- of prose are read one after the other, the two halves of a verse and the cells of a
-- table row by row. (Those are short, and stand level with each other.)
local function columnsOf(lines)
    local pieces, words, offs = {}, 0, {}
    for i, a in ipairs(lines) do
        local far, one
        for k, b in ipairs(lines) do
            if i ~= k and not isOver(a, b) and min(a.b, b.b) - max(a.t, b.t) > 0.5 * min(a.b - a.t, b.b - b.t) then
                local d = (b.t + b.b - a.t - a.b) / 2
                if not far or abs(d) < abs(far) then far, one = d, b end
            end
        end
        if far then
            pieces[#pieces + 1], words = a, words + #a.words
            -- (from the left one to the right one: on a page that lies aslant all are as far apart)
            offs[#offs + 1] = { d = a.l < one.l and far or -far, letter = min(a.letter, one.letter) }
        end
    end
    if #pieces < 4 then return nil end
    table.sort(offs, function(a, b) return a.d < b.d end)
    local usual, level = offs[ceil(#offs / 2)].d, 0
    for _idx, o in ipairs(offs) do
        if abs(o.d - usual) <= 0.4 * o.letter then level = level + 1 end
    end
    if words < 6 * #pieces and level >= 0.8 * #offs then return nil end
    table.sort(pieces, function(a, b) return a.l < b.l end)
    local columns = {}
    for _idx, line in ipairs(pieces) do
        local c = columns[#columns]
        if c and line.l <= c.r then c.r = max(c.r, line.r) else columns[#columns + 1] = { l = line.l, r = line.r } end
    end
    return columns[2] and columns or nil
end

-- Lines in the order they are read: between two that go across the columns, one
-- column after the other.
local function inOrder(lines, rtl)
    local columns, order, band = columnsOf(lines), {}, {}
    local function close()
        for i = rtl and #band or 1, rtl and 1 or #band, rtl and -1 or 1 do
            for _k, line in ipairs(band[i]) do order[#order + 1] = line end
        end
        band = {}
    end
    for _idx, row in ipairs(inRows(lines)) do
        table.sort(row, function(a, b)
            if rtl then return a.l > b.l end
            return a.l < b.l
        end)
        for _k, line in ipairs(row) do
            local at, across
            for i, c in ipairs(columns or {}) do
                if min(line.r, c.r) - max(line.l, c.l) > line.letter * 0.5 then at, across = at or i, at ~= nil end
            end
            if not at or across then
                close()
                order[#order + 1] = line
            else
                for i = #band + 1, #columns do band[i] = {} end
                table.insert(band[at], line)
            end
        end
    end
    close()
    return order
end

--- The lines of a page's text in the order they are read, as somebody reads over its
--- end: without the title and the number around it, what stands in the margin, a
--- scan's specks, and the notes at its foot.
--- @param other table  the page before or after it: a title and a number stand on both
--- @param word table|nil  a word that is in it whatever its line looks like; one in the
---   notes: then these are the notes
--- @return table lines
--- @return table out  { [line] = "outer" | "notes" | "beside" }: the page's other lines
function PageWords.text(page, other, word)
    local body, there = bodyOf(page), bodyOf(other)
    local out, lines = {}, {}
    for _idx, line in ipairs(page.lines) do out[line] = "beside" end
    for _idx, line in ipairs(body.lines) do out[line] = nil end
    for _idx, at_foot in ipairs({ false, true }) do
        for _i, line in ipairs(outerRow(body, there, at_foot) or {}) do out[line] = "outer" end
    end
    local top, bottom, rest = page.h, 0, {}
    for _idx, line in ipairs(body.lines) do
        if not out[line] and not body.bits[line] then top, bottom = min(top, line.t), max(bottom, line.b) end
    end
    for _idx, line in ipairs(body.lines) do
        if not out[line] and (line.b < top or line.t > bottom) then out[line] = "beside" end
        if not out[line] then rest[#rest + 1] = line end
    end
    body.lines = rest
    local notes = notesOf(body)
    local in_notes = word and notes[word.line] or false
    for line in pairs(out) do if word and line == word.line then out[line] = nil end end
    for _idx, line in ipairs(page.lines) do
        if not out[line] then
            if (notes[line] or false) == in_notes or word and line == word.line then lines[#lines + 1] = line else out[line] = "notes" end
        end
    end
    return inOrder(lines, body.rtl), out
end

--- The words from one on to the end of its page, for a text that goes on on the page
--- after it; or those from the beginning of the page on to that one.
--- @param other table  that page after it, or the one before it
--- @param onto boolean|nil  true: up to the word
--- @return table words
function PageWords.overEnd(page, word, other, onto)
    -- (asked anew for each word a finger passes: what the page has is the same)
    local kept = page.text
    if not kept or kept.other ~= other then
        kept = { other = other }
        kept.lines, kept.out = PageWords.text(page, other)
        page.text = kept
    end
    local words, met = {}, onto or false
    for _idx, line in ipairs(kept.out[word.line] and (PageWords.text(page, other, word)) or kept.lines) do
        local here = line == word.line
        if here and not onto then met = true end
        for i = line.rtl and #line.words or 1, line.rtl and 1 or #line.words, line.rtl and -1 or 1 do
            local w = line.words[i]
            -- (what the line has before the word, or after it)
            local before = line.rtl and i > word.at or not line.rtl and i < word.at
            local after = line.rtl and i < word.at or not line.rtl and i > word.at
            if met and not (here and (onto and after or not onto and before)) and (w == word or isPrint(page, w)) then
                words[#words + 1] = w
            end
        end
        if here and onto then break end
    end
    return words
end

return PageWords
