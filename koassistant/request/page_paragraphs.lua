--[[--
Which printed lines of a page begin a paragraph.

KOReader hands a page of a PDF or a DjVu over as its printed lines (fixed_page.lua), and nothing in
the file says where a paragraph begins. A reader tells by how the page is set, and so does this: a
line further down than usual or set in from the edge, one after a line that ended early though the
next word had room there, another size of type, another direction. Where a page gives no sign of it
(the last line of a paragraph is full, the next one begins at the edge at the usual distance) no
paragraph is found, and the text runs on.

Measured on 86 printed books whose paragraphs are known: 98 of 100 paragraphs found, in Latin and
Arabic script as in Chinese and Japanese; of 100 found at most 3 are none. Each rule stands here
because it changes real pages for the better (docs/xray_pdf_plan.md says which).

Pure: a page's lines in, those that begin a paragraph out.

@module koassistant.request.page_paragraphs
]]

local PageParagraphs = {}

-- Every measure below is a share of the height of the type on the line it is about.

-- What counts as one place on the page, or as one size of type
local SAME = 0.12
-- The space between two words
local SPACE = 0.25
-- What is left over at the end of a line that had room for one more word: next to nothing where the
-- text is set to an edge; where it is not, the edge is a guess (the longest line near it); two
-- characters in Chinese and Japanese, where signs may hang over the edge or be pushed off it
local LEFT_OVER = { justified = 0.15, ragged = 1.0, cjk = 2.0 }
-- A line that begins this much further in or out than the one before it does so on purpose
local STEP = 0.4
-- The space between two cells of a table, at the least
local CELL_GAP = 0.6
-- Type this much larger than most of the page's is a heading's, and a heading has no more lines
local HEADING, HEADING_LINES = 1.15, 8
-- A text whose lines are broken after a number of letters: so many of them are full by it, and few of
-- those that are full to the eye are not. (A space is about half as wide as a letter)
local FULL_LINES, NOT_SO, SPACE_LETTERS = 8, 0.2, 2

local function near(a, b, h) return math.abs(a - b) <= SAME * h end
-- lines of one direction and one size of type
local function alike(a, b) return a.leftwards == b.leftwards and near(a.h, b.h, math.max(a.h, b.h)) end

-- The value under which a share of the weight lies, in a list of { value, weight }
local function weighted(list, share)
    table.sort(list, function(a, b) return a[1] < b[1] end)
    local total, sum = 0, 0
    for _i, v in ipairs(list) do total = total + v[2] end
    for _i, v in ipairs(list) do
        sum = sum + v[2]
        if sum >= share * total then return v[1] end
    end
end

-- The place where most of the values lie, and how many do
local function commonest(values, h)
    table.sort(values)
    local place, times, first = nil, 0, 1
    for last = 1, #values do
        while values[last] - values[first] > SAME * h do first = first + 1 end
        if last - first + 1 > times then place, times = (values[first] + values[last]) / 2, last - first + 1 end
    end
    return place, times
end

-- How many letters of a word run from the right (Hebrew, Arabic and their kin, their joined forms),
-- how many from the left, and how many are Chinese or Japanese
local function letters(word)
    if not word:find("[\128-\255]") then return 0, select(2, word:gsub("%a", "")), 0 end
    local right = select(2, word:gsub("[\214-\223][\128-\191]", ""))
        + select(2, word:gsub("\239\172[\157-\191]", ""))
        + select(2, word:gsub("\239[\173-\183\185-\187][\128-\191]", ""))
    return right, select(2, word:gsub("[%a\195-\213]", "")),
        select(2, word:gsub("[\227-\233][\128-\191][\128-\191]", ""))
end

local function letterCount(word) return select(2, word:gsub("[^\128-\191]", "")) end

-- Rows ----------------------------------------------------------------------------------------

-- One of KOReader's lines: its box, the height of its type and where that stands
local function rowOf(line)
    if type(line) ~= "table" then return nil end
    local row = { line = line, words = {}, x0 = math.huge, x1 = -math.huge, y0 = math.huge, y1 = -math.huge,
        right = 0, left = 0, cjk = 0, weight = 0, letters = -1 }
    local heights = {}
    for i = 1, #line do
        local w = line[i]
        if type(w) == "table" and type(w.word) == "string" and w.word ~= "" and w.x0 and w.x1 and w.y0 and w.y1 then
            row.words[#row.words + 1] = w
            row.x0, row.x1 = math.min(row.x0, w.x0), math.max(row.x1, w.x1)
            row.y0, row.y1 = math.min(row.y0, w.y0), math.max(row.y1, w.y1)
            heights[#heights + 1] = { w.y1 - w.y0, math.min(#w.word, 12) }
            local right, left, cjk = letters(w.word)
            row.right, row.left, row.cjk = row.right + right, row.left + left, row.cjk + cjk
            row.weight = row.weight + #w.word
            row.letters = row.letters + 1 + letterCount(w.word)   -- (and a space before each word but the first)
        end
    end
    if #row.words == 0 then return nil end
    -- (the low end of its words' heights: one with a sign from another font has a taller box)
    row.h = math.max(weighted(heights, 0.3), 0.01)
    local feet = {}
    for _i, w in ipairs(row.words) do
        if near(w.y1 - w.y0, row.h, row.h) then feet[#feet + 1] = { w.y1, #w.word } end
    end
    row.foot = weighted(feet, 0.5) or row.y1
    row.cells = { { row.x0, row.x1 } }
    return row
end

-- The page's printed rows. A line with a wide space in it (a table's, a verse of two halves) comes
-- from KOReader as two lines side by side: one row of two cells.
local function rowsOf(lines)
    local rows = {}
    for _i, line in ipairs(lines) do
        local row = rowOf(line)
        local last = rows[#rows]
        if row and last and math.min(last.y1, row.y1) - math.max(last.y0, row.y0) > 0.5 * math.min(last.y1 - last.y0, row.y1 - row.y0)
                and math.min(last.x1, row.x1) - math.max(last.x0, row.x0) < 0.3 * math.min(last.x1 - last.x0, row.x1 - row.x0) then
            last.cells[#last.cells + 1] = row.cells[1]
            for _j, w in ipairs(row.words) do last.words[#last.words + 1] = w end
            last.x0, last.x1 = math.min(last.x0, row.x0), math.max(last.x1, row.x1)
            last.y0, last.y1 = math.min(last.y0, row.y0), math.max(last.y1, row.y1)
            last.right, last.left, last.cjk = last.right + row.right, last.left + row.left, last.cjk + row.cjk
            last.letters = last.letters + 1 + row.letters
            if row.weight > last.weight then last.h, last.foot, last.weight = row.h, row.foot, row.weight end
        elseif row then
            rows[#rows + 1] = row
        end
    end
    local right, left = 0, 0
    for _i, row in ipairs(rows) do right, left = right + row.right, left + row.left end
    for i, row in ipairs(rows) do
        table.sort(row.cells, function(a, b) return a[1] < b[1] end)
        if row.right ~= row.left then row.leftwards = row.right > row.left
        elseif rows[i - 1] then row.leftwards = rows[i - 1].leftwards
        else row.leftwards = right > left end
        -- from here on a row runs from `from` to `to`, each in its own direction
        if row.leftwards then row.from, row.to = -row.x1, -row.x0 else row.from, row.to = row.x0, row.x1 end
        row.is_cjk = row.cjk > 0 and 2 * row.cjk > row.left
        -- a word the print broke goes on in the next line. (In a line from the right a dash at its head
        -- is handed over at the end of its last word: there only a word in Latin letters is a broken one)
        local word = row.words[#row.words].word
        if row.leftwards then row.broken = word:find("%a%-$") ~= nil
        else row.broken = (word:find("[%w\128-\255]%-$") or word:find("\226\128\144$") or word:find("\194\173$")) ~= nil end
    end
    return rows
end

-- The width of a row's first word with whatever is glued to it. Kept with it: where the second word
-- begins, and what the first one is
local function firstWord(row)
    if row.first_width then return row.first_width end
    local spans, dx = {}, row.dx or 0
    for i, w in ipairs(row.words) do
        spans[i] = row.leftwards and { -w.x1 - dx, -w.x0 - dx, w.word } or { w.x0 + dx, w.x1 + dx, w.word }
    end
    table.sort(spans, function(a, b) return a[1] < b[1] end)
    local upto, word = spans[1][2], spans[1][3]
    for i = 2, #spans do
        local from = spans[i][1]
        if from - upto > 0.08 * row.h then row.second = from break end
        -- (in a line from the right the first word's box can reach to the far end, where its full stop stands)
        if from < upto - 0.3 * row.h then upto, row.second = from - 0.2 * row.h, from break end
        upto, word = math.max(upto, spans[i][2]), word .. spans[i][3]
    end
    row.first_word = word
    row.first_width = math.max(upto - spans[1][1], 0.3 * row.h)
    -- (such a text is broken after any character)
    if row.is_cjk then row.first_width = math.min(spans[1][2] - spans[1][1], row.h) end
    return row.first_width
end

-- How the page is set --------------------------------------------------------------------------

-- Rows one under the other: a column, or what stands of it between two pictures
local function runsOf(rows)
    local runs, run = {}, nil
    for i, row in ipairs(rows) do
        local last = rows[i - 1]
        if not (run and row.foot > last.foot + 0.3 * last.h
                and math.min(row.x1, last.x1) > math.max(row.x0, last.x0) - last.h) then
            run = { x0 = row.x0, x1 = row.x1 }
            runs[#runs + 1] = run
        end
        run[#run + 1] = row
        run.x0, run.x1 = math.min(run.x0, row.x0), math.max(run.x1, row.x1)
        row.run, row.at = run, #run
    end
    return runs
end

-- Of the rows of one size in a run: where they begin and end as a rule, whether they are set to an
-- edge, and how far one stands below the other
local function bodyOf(run, row)
    local body, from, to, pitches = { rows = {} }, {}, {}, {}
    for i, other in ipairs(run) do
        if not other.body and alike(row, other) then
            body.rows[#body.rows + 1] = other
            from[#from + 1], to[#to + 1] = other.from, other.to
            local next_row = run[i + 1]
            if next_row and alike(other, next_row) then pitches[#pitches + 1] = next_row.foot - other.foot end
        end
    end
    for _i, other in ipairs(body.rows) do other.body = body end
    table.sort(pitches)
    body.pitch = pitches[math.max(1, math.floor(#pitches * 0.3))]
    body.from = commonest(from, row.h)
    local edge, times = commonest(to, row.h)
    body.justified = times >= 3 and times >= 0.4 * #body.rows
    body.to = body.justified and edge or to[#to]
    return body
end

-- Stretches: rows of one size one under the other that begin at one place. One that begins further
-- in than the body does holds first lines, each of a paragraph of its own, or something with a
-- margin of its own (a quotation, a list).
local function markStretches(run)
    local stretch, block
    for i, row in ipairs(run) do
        local last = run[i - 1]
        local same = last and alike(last, row)
        if not (same and near(last.from, row.from, row.h)) then stretch = {} end
        if not same then block = { rows = 0 } end
        stretch[#stretch + 1] = row
        block.rows = block.rows + 1
        row.stretch, row.of_stretch, row.block = stretch, #stretch, block
    end
end
local function kindOf(row)
    local body = row.body
    if near(row.from, body.from, row.h) then return "body" end
    -- how often a row that begins here stands alone among the body's
    local alone, times = 0, 0
    for _i, other in ipairs(body.rows) do
        if other.of_stretch == 1 and near(other.from, row.from, row.h) then
            times = times + 1
            if #other.stretch == 1 then alone = alone + 1 end
        end
    end
    return row.from > body.from and (alone >= 2 or alone == times) and "first" or "own"
end

-- Is this a page whose shorter lines stand in the middle?
local function isCentered(runs)
    local short, middle = 0, 0
    for _i, run in ipairs(runs) do
        for _j, row in ipairs(run) do
            if row.x1 - row.x0 < run.x1 - run.x0 - 2 * row.h then
                short = short + 1
                if math.abs(row.x0 + row.x1 - run.x0 - run.x1) <= 0.5 * row.h then middle = middle + 1 end
            end
        end
    end
    return middle >= 3 and middle > 0.5 * short
end

-- The edge the lines around a row run to
local function edgeOf(row)
    if row.edge then return row.edge end
    local run, at = row.run, row.at
    local function endsThere(i) return run[i] and alike(run[i], row) and near(run[i].to, row.to, row.h) end
    if row.body.justified then
        -- (beside a picture the edge is another one: three lines running end there)
        if endsThere(at - 1) and (endsThere(at - 2) or endsThere(at + 1)) or endsThere(at + 1) and endsThere(at + 2) then
            row.edge = row.to
        else
            row.edge = math.max(row.body.to, row.to)
        end
    else
        -- not set to an edge: the longest line near it, of those with the same margin
        row.edge = row.to
        for i = math.max(1, at - 8), math.min(#run, at + 8) do
            local other = run[i]
            if other.to > row.edge and other.leftwards == row.leftwards and (near(other.from, row.from, row.h)
                    or row.stretch.kind ~= "own" and other.stretch.kind ~= "own") then
                row.edge = other.to
            end
        end
    end
    return row.edge
end

-- Would the next row's first word have gone into this one, by its width?
local function hadWidth(row, next_row, edge)
    local left_over = row.is_cjk and LEFT_OVER.cjk or row.body.justified and LEFT_OVER.justified or LEFT_OVER.ragged
    return row.to + (SPACE + left_over) * row.h + firstWord(next_row) <= (edge or edgeOf(row))
end

-- By its letters, where a line has `most` of them? The spaces that set a first line in count too
local function hadLetters(row, next_row, most)
    local n = row.letters
    if row.stretch.kind == "first" then n = n + SPACE_LETTERS * (row.from - row.body.from) * n / (row.to - row.from) end
    firstWord(next_row)
    return n + 1 + letterCount(next_row.first_word) <= most
end

-- How many letters a line has at most where the lines were broken by their number, as an editor or a
-- mail breaks a plain text. Printed in a font of wide and narrow letters such lines end anywhere, the
-- full ones too: only the letters tell
local function mostLetters(body)
    if body.most == nil then
        local most, full, not_so = 0, 0, 0
        for _i, row in ipairs(body.rows) do most = math.max(most, row.letters) end
        for _i, row in ipairs(body.rows) do
            local after = row.run[row.at + 1]
            if after and alike(row, after) then
                if not hadLetters(row, after, most) then full = full + 1
                elseif not hadWidth(row, after) then not_so = not_so + 1 end
            end
        end
        body.most = full >= FULL_LINES and not_so <= NOT_SO * full and most
    end
    return body.most
end

-- Would the next row's first word have gone into this one?
local function hadRoom(row, next_row, edge)
    if not hadWidth(row, next_row, edge) then return false end
    local most = not (edge or row.is_cjk or row.body.justified) and mostLetters(row.body)
    return not most or hadLetters(row, next_row, most)
end

-- Two lines of a heading, or of a page set that way, that stand in the middle
local function bothCentered(page, a, b)
    return (page.centered or a.h > 1.08 * page.h) and math.abs(a.from + a.to - b.from - b.to) <= 0.5 * a.h
        and math.abs(a.from - b.from) > 0.3 * a.h
end

-- Lines step in and out: at first lines, which are set in, or at the lines of an entry, which hang
-- under its first. The line before a step out is full at the one and ends early at the other.
local function stepsOf(page)
    local steps = {}
    for _i, run in ipairs(page.runs) do
        for i = 2, #run do
            local a, b = run[i - 1], run[i]
            local step = b.from - a.from
            if alike(a, b) and math.abs(step) > STEP * a.h and math.abs(step) < 5 * a.h and not bothCentered(page, a, b) then
                local full = near(a.to, a.body.to, a.h) or not hadRoom(a, b, a.body.to)
                steps[#steps + 1] = { width = math.abs(step), row = a, first_line = (step < 0) == full }
            end
        end
    end
    return steps
end

-- Is the outer one of these two the first line of an entry whose other lines hang?
local function hangs(page, a, b)
    local width, first_line, hanging = math.abs(b.from - a.from), 0, 0
    for _i, step in ipairs(page.steps) do
        if alike(step.row, a) and near(step.width, width, 2 * a.h) then
            if step.first_line then first_line = first_line + 1 else hanging = hanging + 1 end
        end
    end
    return hanging >= 2 and hanging > first_line
end

-- Everything about a page that a single line does not show; nil where there is nothing to tell apart
local function lookAt(rows)
    if #rows < 2 then return nil end
    local page = { rows = rows, runs = runsOf(rows) }
    local pitches, heights = {}, {}
    for _i, run in ipairs(page.runs) do
        for _j, row in ipairs(run) do
            heights[#heights + 1] = { row.h, row.weight }
            if not row.body then
                local body = bodyOf(run, row)
                if body.pitch then pitches[#pitches + 1] = body.pitch / row.h end
            end
        end
        markStretches(run)
    end
    for _i, row in ipairs(rows) do row.stretch.kind = row.stretch.kind or kindOf(row) end
    table.sort(pitches)
    page.pitch = pitches[math.floor((#pitches + 1) / 2)] or 1.3
    page.h = weighted(heights, 0.5)
    page.centered = isCentered(page.runs)
    page.steps = stepsOf(page)
    return page
end

-- The signs of a new paragraph -----------------------------------------------------------------

-- Lines one under the other that are all set in as far as a first line: paragraphs of a line each,
-- or a quotation that is set in as far? Its lines are full
local function eachItsOwn(a, b)
    local stretch = b.stretch
    if a.stretch ~= stretch then return true end
    -- the last of them, where the body goes on right under it
    local after = b.run[b.at + 1]
    if b.of_stretch == #stretch and after and after.stretch.kind == "body" and not hadRoom(b, after)
            and after.foot - b.foot < (b.body.pitch or 0) + 0.3 * b.h then
        return true
    end
    if stretch.full == nil then
        local full = 0
        for i = 1, #stretch - 1 do
            if not hadRoom(stretch[i], stretch[i + 1]) then full = full + 1 end
        end
        stretch.full = full >= 0.5 * (#stretch - 1)
    end
    return not stretch.full
end

-- Have two rows cells that line up?
local function lineUp(a, b)
    if not a or not b or #a.cells < 2 or #b.cells < 2 then return false end
    for i = 2, #a.cells do
        local one = a.cells[i]
        for j = 2, one[1] - a.cells[i - 1][2] > CELL_GAP * a.h and #b.cells or 0 do
            local other = b.cells[j]
            if other[1] - b.cells[j - 1][2] > CELL_GAP * a.h
                    and (near(one[1], other[1], 2 * a.h) or near(one[2], other[2], 2 * a.h)) then
                return true
            end
        end
    end
    return false
end

-- Why row `b` begins a paragraph after row `a`, or nil
local function sign(page, a, b)
    local h, below = a.h, a.run == b.run
    local apart = b.foot - a.foot
    if a.leftwards ~= b.leftwards then
        -- the other direction: another paragraph, unless it is a full line in the middle of one (a
        -- title in Latin letters in an Arabic text)
        local full = below and a.x0 < a.run.x0 + h and a.x1 > a.run.x1 - h
        return (not full or apart > page.pitch * math.max(h, b.h) + 0.3 * h) and "direction" or nil
    end
    if a.broken then return nil end
    if not alike(a, b) then
        -- another size of type: a heading, a note, a quotation. A line all of whose words hold a sign
        -- from another font looks taller too, and is told by all the rest: it follows at the usual
        -- distance, begins at the same place, and the line before it is full
        local pitch = math.max(a.body.pitch or 0, b.body.pitch or 0)
        if pitch == 0 then pitch = page.pitch * math.max(h, b.h) end
        return (not below or apart > pitch + 0.2 * h or not near(a.from, b.from, h) or hadRoom(a, b)) and "size" or nil
    end
    if below and a.body.pitch and apart > a.body.pitch + math.max(0.3 * h, 0.25 * a.body.pitch) then return "gap" end
    -- a table's rows: cells that line up in three of them (in two it happens by chance)
    if below and lineUp(a, b) and (lineUp(a.run[a.at - 1], a) or lineUp(b, b.run[b.at + 1])) then return "table" end
    local step = b.from - a.from
    firstWord(a)
    -- an entry's second line, under the text and not under its number
    if below and step > STEP * h and a.second and near(b.from, a.second, 2 * h)
            and (not a.first_word:find("[%w\128-\255]") or a.first_word:find("^[%(%[]?%w%w?%w?%w?[%.%)%]]+$")) then
        return nil
    end
    -- a heading over several lines is broken where it looks well
    if below and h > HEADING * page.h and a.block.rows <= HEADING_LINES and a.to - a.from > 0.5 * (edgeOf(a) - a.from) then
        return nil
    end
    if below and bothCentered(page, a, b) then
        return a.to - a.from + SPACE * h + firstWord(b) <= b.to - b.from and "room" or nil
    end
    -- in text set to an edge a line that ends before it is a last one. That the text is, and not this
    -- one paragraph of it otherwise, the line before or after shows: it ends at the edge
    if a.body.justified and a.stretch.kind == "body" and a.to < edgeOf(a) - (a.is_cjk and LEFT_OVER.cjk or 0.3) * h then
        local before, after = a.run[a.at - 1], a.run[a.at + 1]
        if before and near(before.to, edgeOf(a), h) or after and near(after.to, edgeOf(a), h) then return "short" end
    end
    if hadRoom(a, b) then return "room" end
    if below and step > STEP * h then return not hangs(page, a, b) and "indent" or nil end
    if below and step < -STEP * h then return hangs(page, a, b) and "entry" or nil end
    return b.stretch.kind == "first" and eachItsOwn(a, b) and "indent" or nil
end

--- The lines of a page that begin a paragraph. The page's first line is none of them: whether it
--- goes on from the page before is not for this page to say (PageParagraphs.seam).
--- @param lines table array of lines as KOReader hands them over, each an array of
---   { word, x0, y0, x1, y1 }; the whole page's, since the lines around one tell what it is
--- @return table  { [the line's own table] = the sign it was told by }
--- @return table  the page's rows, for `seam`
function PageParagraphs.starts(lines)
    local found, rows = {}, rowsOf(lines)
    local page = lookAt(rows)
    for i = 2, page and #rows or 0 do
        found[rows[i].line] = sign(page, rows[i - 1], rows[i])
    end
    return found, rows
end

-- From one page to the next ----------------------------------------------------------------------

-- So many rows of either page tell how the text is set at the seam, and with fewer than these on both
-- together nothing does but a word cut in two: a page's one line is full only beside others
local AT_SEAM, TOO_FEW = 14, 9

-- A row as it would stand elsewhere on a page
local function moved(row, dx, dy)
    local cells, along = {}, row.leftwards and -dx or dx
    for i, cell in ipairs(row.cells) do cells[i] = { cell[1] + dx, cell[2] + dx } end
    return { line = row.line, words = row.words, dx = dx, cells = cells, x0 = row.x0 + dx, x1 = row.x1 + dx,
        y0 = row.y0 + dy, y1 = row.y1 + dy, foot = row.foot + dy, from = row.from + along, to = row.to + along,
        h = row.h, weight = row.weight, letters = row.letters, right = row.right, left = row.left, cjk = row.cjk,
        leftwards = row.leftwards, is_cjk = row.is_cjk, broken = row.broken }
end

--- Does a page's first line begin a paragraph, or does the one at the end of the page before go on
--- in it? The first column of the one page is put under the last column of the other, at the usual
--- distance and edge to edge (left and right pages have margins of their own), and its first line is
--- asked about like any other.
--- @param before table the rows of the page before (starts)
--- @param after table the page's own
--- @return string|nil the sign it was told by; nil = the paragraph goes on, for all that the print
---   shows
--- @return number|nil for the sign "size": how the size of the one line stands to the other's
function PageParagraphs.seam(before, after)
    local last, first = before[#before], after[1]
    if not (last and first) then return "empty" end
    if last.leftwards ~= first.leftwards then return "direction" end
    if not alike(last, first) then return "size", first.h / last.h end
    -- (a page of one row has no column)
    local a, b = last.run or before, first.run or after
    local one, two = last.body or { from = last.from }, first.body or { from = first.from }
    local dx = one.from - two.from
    if last.leftwards then dx = -dx end
    local dy = last.foot + (one.pitch or two.pitch or 1.3 * last.h) - first.foot
    local rows = {}
    for i = math.max(1, #a - AT_SEAM + 1), #a do rows[#rows + 1] = moved(a[i], 0, 0) end
    local at = #rows + 1
    for i = 1, math.min(#b, AT_SEAM) do rows[#rows + 1] = moved(b[i], dx, dy) end
    return sign(lookAt(rows), rows[at - 1], rows[at]) or not last.broken and #rows < TOO_FEW and "few" or nil
end

return PageParagraphs
