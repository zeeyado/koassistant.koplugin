--[[--
Which printed lines of a page are not of its text: the running head, the running foot, the page's
number, and what is printed beside the text in the margins.

A book prints them on page after page at the same height, and that is how they are told. Each of a
page's outermost rows is held against the rows at the same end of the four pages before it and the
four after. The page's number goes on as the pages do (by two where a page of the file shows two of
the book's, or its right-hand ones only), and one alone in its row does so wherever it stands; a title
is seen again, on every second page where left and right have their own. A row goes whole or not at
all, from the edge of the page inwards, and the first one that stays ends the search.

What a page of the text can have there stays: a poem's number or a day's date over it, a heading in
large type, a slide's heading, notes that are numbered on from page to page, and words that stand in
rows of their own inside the pages too (who speaks in a play, a word of a list). And nothing is lost
altogether: a row without the page's number is named apart on the first page that has it (the names of
a table's columns, the head of a letter), and whoever asks keeps it there unless the text goes on
across it (FixedPage).

Beside the text means outside of the block its long lines are set in. There a line that runs up the page
goes, if it is long or the pages around have it too; so does a number that goes on with the pages, and a
column of them that counts the lines. The numbers of a poem's lines, who speaks, a note at the side and
the names of a drawing's axes stay.

Measured on 104 PDFs and DjVus, 6,100 of their pages: 17,900 such lines are found, 4,200 of them beside
the text. Wrong among them are the names of a table's columns on a few pages and the numbers of the lines
in a play's prose; what is not found is mostly what a scan misread, and a panel with the paper's contents
beside each of its pages. Each part of the rule stands here because it changes real pages for the better
(docs/xray_pdf_plan.md says which).

Pure: the pages' lines in, the numbers of the lines out.

@module koassistant.request.page_heads
]]

local PageHeads = {}

-- Rows from either end of a page that can be one, and the pages on either side that are asked
local ROWS, AROUND = 3, 4
-- So much of a row must be known for the rest to go with it, and a piece of it that is not known has
-- no more characters than this
local KNOWN, STRANGE = 0.8, 24
-- Type this much larger than the text's is a heading's
local LARGER = 1.2
-- A row of no more words than this can be a speaker's name; seen so often inside the pages around, it is
local SHORT, INSIDE = 6, 2
-- So wide a piece, in shares of all that is printed across the page, is a line of the text, and so many
-- of them make the block it is set in
local LINE, BLOCK = 0.15, 5
-- A line up the margin that is seen on one page alone has at least so many characters
local STAMP = 10
-- A page's number stands beside the text with no more than so many others: a table's are a column
local FEW = 3
-- Numbers in the margin count the lines of the text where so many of the steps between them fit. They
-- are the print's own where so many of these lines begin in the middle of a sentence: a line of verse is
-- the poet's, and so is its number
local FITS, RUNS_ON, VERSE = 0.7, 0.4, 5

-- What a line says ----------------------------------------------------------------------------

-- The digits of other scripts (Arabic, Persian, Devanagari, full width) as plain ones
local DIGITS = {}
for i = 0, 9 do
    DIGITS["\217" .. string.char(160 + i)] = tostring(i)
    DIGITS["\219" .. string.char(176 + i)] = tostring(i)
    DIGITS["\224\165" .. string.char(166 + i)] = tostring(i)
    DIGITS["\239\188" .. string.char(144 + i)] = tostring(i)
end
local function plainDigits(text)
    if not text:find("[\128-\255]") then return text end
    return (text:gsub("[\217\219][\160-\185]", DIGITS):gsub("\224\165[\166-\175]", DIGITS)
        :gsub("\239\188[\144-\153]", DIGITS))
end

-- The number a word writes in Roman figures, nil for any other word
local FIGURES = { { 100, "c" }, { 90, "xc" }, { 50, "l" }, { 40, "xl" }, { 10, "x" }, { 9, "ix" },
    { 5, "v" }, { 4, "iv" }, { 1, "i" } }
local function roman(word)
    word = word:lower()
    if #word > 8 or not word:match("^[ivxlc]+$") then return nil end
    local sum, rest = 0, word
    for _i, f in ipairs(FIGURES) do
        while rest:sub(1, #f[2]) == f[2] do sum, rest = sum + f[1], rest:sub(#f[2] + 1) end
    end
    if rest ~= "" then return nil end
    local written, left = {}, sum
    for _i, f in ipairs(FIGURES) do
        while left >= f[1] do written[#written + 1], left = f[2], left - f[1] end
    end
    return table.concat(written) == word and sum or nil
end

-- Letters and digits alone
local function bare(text)
    return (text:gsub("\226[\128-\175][\128-\191]", ""):gsub("\194[\128-\191]", "")
        :gsub("\227\128[\128-\191]", ""):gsub("\239\191\189", ""):gsub("\238[\128-\191][\128-\191]", "")
        :gsub("\239[\128-\163][\128-\191]", ""):gsub("[%s%p%c]", ""))
end

-- A line's words and how many characters they have. A word: { t = its letters or digits, n = the
-- number it is, roman, small = Roman figures in small letters, box }
local function read(line)
    local words, chars = {}, 0
    for i = 1, #line do
        local w = line[i]
        if type(w) == "table" and type(w.word) == "string" then
            for piece in plainDigits(w.word):gsub("%d+", " %0 "):gmatch("%S+") do
                local t = bare(piece)
                if t ~= "" then
                    local digits = t:match("^%d+$")
                    local figures = not digits and roman(t) or nil
                    words[#words + 1] = { t = t:upper(), n = digits and #t <= 6 and tonumber(t) or figures,
                        roman = figures ~= nil, small = figures and t == t:lower(), box = w }
                    chars = chars + select(2, t:gsub("[^\128-\191]", ""))
                end
            end
        end
    end
    return words, chars
end

-- The numbers a line begins or ends with
local function numbersAt(words)
    local out, first, last = {}, words[1], words[#words]
    if first and first.n then out[1] = first end
    if last ~= first and last.n then out[#out + 1] = last end
    return out
end

-- What the words say, one text for one that is printed "Miller" or "MILLER."
local function said(words)
    local out = {}
    for i, word in ipairs(words) do out[i] = word.t end
    return table.concat(out, " ")
end

-- A page's outermost rows ---------------------------------------------------------------------

-- One of KOReader's lines: its box and the height of its type
local function pieceOf(line, i)
    local p, heights, n = nil, 0, 0
    for k = 1, type(line) == "table" and #line or 0 do
        local w = line[k]
        if type(w) == "table" and w.x0 and w.x1 and w.y0 and w.y1 then
            p = p or { line = i, x0 = w.x0, y0 = w.y0, x1 = w.x1, y1 = w.y1 }
            p.x0, p.y0 = math.min(p.x0, w.x0), math.min(p.y0, w.y0)
            p.x1, p.y1 = math.max(p.x1, w.x1), math.max(p.y1, w.y1)
            heights, n = heights + w.y1 - w.y0, n + 1
        end
    end
    if p then p.h, p.y, p.width = heights / n, (p.y0 + p.y1) / 2, p.x1 - p.x0 end
    return p
end

-- The size most of a page is set in
local function sizeOf(pieces)
    table.sort(pieces, function(a, b) return a.h < b.h end)
    local printed, sum = 0, 0
    for _i, p in ipairs(pieces) do printed = printed + p.width end
    for _i, p in ipairs(pieces) do
        sum = sum + p.width
        if sum >= printed / 2 then return p.h end
    end
    return 0
end

-- Does a line run up the page, or down it? A single narrow letter is higher than wide too
local function isTurned(p, line)
    return p.y1 - p.y0 > 3 * p.width and (#line > 1
        or type(line[1].word) == "string" and select(2, line[1].word:gsub("[^\128-\191]", "")) > 3)
end

-- The block a page's text is set in: { x0, x1 }, nil where too few lines say so (a cover, a picture, a
-- slide). A head or a foot can be wider than the text, so the outermost rows are not asked.
local function blockOf(rows, lines, across)
    local x0, x1, count = math.huge, -math.huge, 0
    for i = ROWS + 1, #rows - ROWS do
        for _i, p in ipairs(rows[i]) do
            if p.width >= LINE * across and #lines[p.line] > 1 then
                x0, x1, count = math.min(x0, p.x0), math.max(x1, p.x1), count + 1
            end
        end
    end
    return count >= BLOCK and { x0 = x0, x1 = x1 } or nil
end

-- On which side of the block a piece stands, outside of it: "left" | "right" | nil
local function sideOf(p, block)
    return p.x1 <= block.x0 + 1 and "left" or p.x0 >= block.x1 - 1 and "right" or nil
end

-- Is a turned line beside the block the name of a drawing's axis? Something short stands right beside it
-- then, towards the text (the axis' numbers), where a stamp has nothing or the lines of the text
local function namesAxis(p, side, pieces, across)
    local short, long = 0, 0
    for _i, q in ipairs(pieces) do
        local gap = side == "left" and q.x0 - p.x1 or p.x0 - q.x1
        if gap > -p.width and gap < 3 * p.width and math.min(p.y1, q.y1) > math.max(p.y0, q.y0) then
            if q.width < LINE * across then short = short + 1 else long = long + 1 end
        end
    end
    return short > 1 and short > long
end

-- Do the numbers on one side of the block count the lines of its text? What this page says of it: how many
-- of the steps from one to the next `fit` the distance from line to line, of how many; how many of the lines
-- beside them begin with a `small` letter, of how many that have small ones; and the column they stand in
local function countsOf(numbers, rows, lines, block, side, across)
    local beside, gaps = {}, {}
    for _i, row in ipairs(rows) do
        for _j, p in ipairs(row) do
            if p.width >= LINE * across and #lines[p.line] > 1
                    and (side == "left" and p.x0 <= block.x0 + LINE * across
                        or side == "right" and p.x1 >= block.x1 - LINE * across) then
                if beside[1] then gaps[#gaps + 1] = p.y - beside[#beside].y end
                beside[#beside + 1] = p
            end
        end
    end
    table.sort(gaps)
    local line_to_line = gaps[math.ceil(#gaps / 2)] or 0
    local got = { fit = 0, steps = #numbers - 1, small = 0, cased = 0, x0 = math.huge, x1 = -math.huge }
    table.sort(numbers, function(a, b) return a.y < b.y end)
    for i, p in ipairs(numbers) do
        got.x0, got.x1 = math.min(got.x0, p.x0), math.max(got.x1, p.x1)
        local on = i > 1 and p.number - numbers[i - 1].number or 0
        if on > 0 and math.abs((p.y - numbers[i - 1].y) / on - line_to_line) <= 0.3 * line_to_line then
            got.fit = got.fit + 1
        end
    end
    for _i, p in ipairs(beside) do
        local letter = lines[p.line][1].word
        letter = type(letter) == "string" and letter:match("^%p*(%a)")
        if letter then
            got.cased = got.cased + 1
            if letter == letter:lower() then got.small = got.small + 1 end
        end
    end
    return got
end

--- What the pages around are asked about: a page's outermost rows, and what stands beside its text. A row
--- is the pieces that stand side by side (KOReader cuts a printed line where it has a wide space).
--- @param lines table the page's printed lines, each an array of { word, x0, y0, x1, y1 }
--- @return table
function PageHeads.look(lines)
    local pieces, turned = {}, {}
    local x0, x1 = math.huge, -math.huge
    for i, line in ipairs(lines) do
        local p = pieceOf(line, i)
        if p and isTurned(p, line) then
            turned[#turned + 1] = p
        elseif p then
            pieces[#pieces + 1] = p
            x0, x1 = math.min(x0, p.x0), math.max(x1, p.x1)
        end
    end
    local size = sizeOf(pieces)
    table.sort(pieces, function(a, b)
        if a.y ~= b.y then return a.y < b.y end
        return a.line < b.line
    end)
    local rows = {}
    for _i, p in ipairs(pieces) do
        local row = rows[#rows]
        local main = row and row.main
        if main and math.min(main.y1, p.y1) - math.max(main.y0, p.y0)
                > 0.5 * math.min(main.y1 - main.y0, p.y1 - p.y0) then
            row[#row + 1] = p
            if p.width > main.width then row.main = p end
        else
            rows[#rows + 1] = { p, main = p }
        end
    end
    local outer = { top = {}, foot = {}, rows = #rows, size = size, x0 = x0, x1 = x1 }
    local block = blockOf(rows, lines, x1 - x0)
    -- what is turned; the numbers that stand alone in their line; what stands level on either side of the
    -- block and may be the page's number, with a word at most; and signs without a letter, such as "|"
    outer.block, outer.turned, outer.numbers, outer.counts = block, {}, {}, {}
    outer.left, outer.right, outer.signs = {}, {}, {}
    for _i, p in ipairs(turned) do
        p.words, p.chars = read(lines[p.line])
        if p.chars > 0 then
            local side = block and sideOf(p, block)
            p.stamp = side and p.chars >= STAMP and not namesAxis(p, side, pieces, x1 - x0)
            outer.turned[#outer.turned + 1] = p
        end
    end
    local alone = { left = {}, right = {} }
    for _i, p in ipairs(pieces) do
        local line, side = lines[p.line], block and sideOf(p, block)
        local number = #line == 1 and type(line[1].word) == "string" and plainDigits(line[1].word):match("^%d+$")
        if number then
            p.number = tonumber(number)
            outer.numbers[#outer.numbers + 1] = p
            if side then table.insert(alone[side], p) end
        elseif #line == 1 and select(2, read(line)) == 0 then
            outer.signs[#outer.signs + 1] = p
        end
        if side then
            p.words = read(line)
            if #p.words <= 2 and numbersAt(p.words)[1] then table.insert(outer[side], p) end
        end
    end
    for side, numbers in pairs(alone) do
        if #numbers > 1 then outer.counts[side] = countsOf(numbers, rows, lines, block, side, x1 - x0) end
    end
    local function add(list, row)
        if #list == ROWS then return end
        if not row.chars then
            row.chars, row.tall = 0, 0
            for _i, p in ipairs(row) do
                p.words, p.chars = read(lines[p.line])
                row.chars, row.tall = row.chars + p.chars, math.max(row.tall, p.h)
            end
        end
        -- (a rule or an ornament is no row of its own)
        if row.chars > 0 then list[#list + 1] = row end
    end
    for i = 1, #rows do add(outer.top, rows[i]) end
    for i = #rows, 1, -1 do add(outer.foot, rows[i]) end
    -- how often each short row between them is there
    outer.inside = {}
    for _i, row in ipairs(rows) do
        if not row.chars and #row == 1 and #lines[row[1].line] <= SHORT then
            local text = said((read(lines[row[1].line])))
            outer.inside[text] = (outer.inside[text] or 0) + 1
        end
    end
    return outer
end

-- What the pages around say -------------------------------------------------------------------

local function sameHeight(a, b)
    return math.abs(a.y - b.y) <= math.max(a.y1 - a.y0, b.y1 - b.y0)
end

-- By how much a number goes on from page to page, where it does as a page's number: 1 or 2
local function stepOf(a, b, pages)
    if not a.n or not b.n or a.roman ~= b.roman then return nil end
    local step = (b.n - a.n) / pages
    return (step == 1 or step == 2 and not a.roman) and step or nil
end

-- Do two lines say the same, so many pages apart? A number in them may go on with the pages: the
-- word it is and its step come back too
local function sayTheSame(a, b, pages)
    if #a ~= #b or #a == 0 then return false end
    local number, step
    for i, word in ipairs(a) do
        local other = b[i]
        if word.t ~= other.t then
            local by = stepOf(word, other, pages)
            -- (what looks like Roman figures in a title may be a word)
            if not by or word.roman and #a > 1 and not (word.small and other.small) then return false end
            number, step = word, by
        end
    end
    return true, number, step
end

-- Asks them about a piece of a row, once:
--   same = how many have it; before = an earlier one does; close = one of the four nearest does
--   own  = on how many a number of it goes on with the pages; number = that word; whole = the rest
--          of the piece is the same there
--   there = how many pages there are to ask
local function ask(outerOf, page, end_, p)
    if p.same then return end
    local same, own, there = 0, { 0, 0 }, 0
    local numbers = numbersAt(p.words)
    for off = -AROUND, AROUND do
        local other = off ~= 0 and outerOf(page + off)
        if other and other.rows > 0 then
            there = there + 1
            local has, goes = false, {}
            for _i, row in ipairs(other[end_]) do
                for _j, q in ipairs(row) do
                    if sameHeight(p, q) then
                        local equal, number, step = sayTheSame(p.words, q.words, off)
                        has = has or equal
                        if number then p.whole, p.number, goes[step] = true, number, true end
                        for _k, a in ipairs(numbers) do
                            for _l, b in ipairs(numbersAt(q.words)) do
                                step = stepOf(a, b, off)
                                if step then
                                    goes[step] = true
                                    if not p.whole then p.number = a end
                                end
                            end
                        end
                    end
                end
            end
            if has then
                same = same + 1
                p.before = p.before or off < 0
                p.close = p.close or math.abs(off) <= 2
            end
            for step = 1, 2 do if goes[step] then own[step] = own[step] + 1 end end
        end
    end
    p.same, p.own, p.there = same, math.max(own[1], own[2]), there
end

-- Does a number of this piece go on with the pages? One that stands alone in its row needs fewer to
-- say so
local function counts(p, row)
    if #row == 1 and #p.words == 1 then return p.own >= 2 end
    return p.own >= math.min(3, math.max(2, p.there))
end
-- And is it the page's number? Words in the same piece must be seen again with it: "30." before a
-- note goes on too, where each page has one note
local function hasPageNumber(p, row) return counts(p, row) and (#p.words == 1 or p.whole == true) end

-- On how many of the pages around does this number go on, in their outermost rows? Wherever those stand:
-- a chapter's first page has its number under the text though the others have it over theirs, and on a
-- page that was scanned askew it is a little higher
local function goesOn(outerOf, page, number)
    local pages = { 0, 0 }
    for off = -AROUND, AROUND do
        local other, steps = off ~= 0 and outerOf(page + off), {}
        for _i, end_ in ipairs({ "top", "foot" }) do
            for _j, p in ipairs(other and other[end_][1] or {}) do
                for _k, n in ipairs(numbersAt(p.words)) do steps[stepOf(number, n, off) or 0] = true end
            end
        end
        for step = 1, 2 do if steps[step] then pages[step] = pages[step] + 1 end end
    end
    return math.max(pages[1], pages[2])
end

-- A page's number at the top stands at the outer end of its row, not in the middle of the page: "18"
-- or "Sonnet 18" over a poem goes on with the pages too, and so does "January 14" over a day
local function standsOutside(p, here)
    local box, third = p.number.box, (here.x1 - here.x0) / 3
    local middle = (box.x0 + box.x1) / 2
    return middle < here.x0 + third and box.x0 <= p.x0 + 0.1
        or middle > here.x1 - third and box.x1 >= p.x1 - 0.1
end

-- Do the pages around have their running heads where this row stands: a page's number, and a title
-- that is seen again?
local function amongHeads(outerOf, page, end_, row)
    local pages = 0
    for off = -AROUND, AROUND do
        local other = off ~= 0 and outerOf(page + off)
        for _i, r in ipairs(other and other[end_] or {}) do
            if sameHeight(row.main, r.main) and math.abs(r.main.h - row.main.h) < 0.1 * row.main.h then
                local title, number = false, false
                for _j, p in ipairs(r) do
                    ask(outerOf, page + off, end_, p)
                    title = title or p.same >= 2 and p.chars >= 6
                    number = number or hasPageNumber(p, r)
                end
                if title and number then pages = pages + 1 end
                break
            end
        end
    end
    return pages >= 2
end

-- Do the row's words stand in rows of their own inside this page and those around it?
local function standsInside(outerOf, page, row)
    if #row > 1 or #row[1].words > SHORT then return false end
    local text, times = said(row[1].words), 0
    for off = -AROUND, AROUND do
        local other = outerOf(page + off)
        times = times + (other and other.inside[text] or 0)
    end
    return times >= INSIDE
end

-- Is a row of the page one of them?
-- @return "out" | "first" (the first page that has it) | nil
-- @return table|nil the piece with the page's number
local function judge(outerOf, page, end_, rank, row, foot_number, isWide)
    local here = outerOf(page)
    local number, goes_on
    local everywhere, before = true, false
    for _i, p in ipairs(row) do
        ask(outerOf, page, end_, p)
        if hasPageNumber(p, row) then number = p elseif counts(p, row) then goes_on = p end
        before = before or p.before
        -- (on every page around, before it and after it)
        if p.chars > 0 and not (p.same > AROUND and p.same == p.there) then everywhere = false end
    end
    local alone = not number and #row == 1 and #row[1].words == 1 and row[1].words[1]
    if alone and alone.n and goesOn(outerOf, page, alone) >= 3 then
        number = row[1]
        number.number = alone
    end
    -- two numbers go on with the pages: the one at the foot is the page's, the other one the text's (a
    -- poem's, a day's), or it is a journal's own beside its title
    if number and end_ == "top" and foot_number and #number.words <= 2 and number.number.n ~= foot_number then
        if #row == 1 then return nil end
        number = nil
    end
    local outermost = end_ == "top" and rank == 1
    -- a title seen on this page alone, in one piece with the page's number
    if not number and goes_on and outermost and #row <= 2 and standsOutside(goes_on, here)
            and amongHeads(outerOf, page, end_, row) then
        number = goes_on
    end

    -- how much of the row is known
    local known, telling, unknown = 0, number ~= nil, {}
    for _i, p in ipairs(row) do
        if p == number or number and #p.words == 1 and hasPageNumber(p, row)
                or p.same >= 2 and (p.close or number)
                or p.same == 1 and number and p.chars >= 6 then
            known = known + p.chars
            telling = telling or p.chars >= 3
        elseif p.chars > 0 then
            unknown[#unknown + 1] = p
        end
    end
    if not telling then return nil end
    if #unknown > 0 and #unknown <= 2 and number and outermost and amongHeads(outerOf, page, end_, row) then
        -- (that title in a piece of its own)
        for i = #unknown, 1, -1 do
            if math.abs(unknown[i].y - row.main.y) <= 0.5 * row.main.h then
                known = known + unknown[i].chars
                table.remove(unknown, i)
            end
        end
    end
    if known < KNOWN * row.chars then return nil end
    for _i, p in ipairs(unknown) do
        -- (a note's last line can stand beside the foot, a little higher)
        if p.chars > STRANGE or math.abs(p.y - row.main.y) > 0.2 * row.main.h then return nil end
    end

    if number then
        if end_ == "top" and #row == 1 and #number.words <= 2 and not standsOutside(number, here) then return nil end
        return "out", number
    end
    if standsInside(outerOf, page, row) then return nil end
    if not everywhere then
        if end_ == "top" then
            -- (a page of small print has its head in the usual size)
            local size = here.size
            for off = -AROUND, AROUND do
                local other = outerOf(page + off)
                if other and other.rows > 3 then size = math.max(size, other.size) end
            end
            if row.tall > LARGER * size then return nil end
        end
        if isWide(page) then return nil end
    end
    return before and "out" or "first"
end

-- Beside the text ----------------------------------------------------------------------------

-- The pages around, the nearest first: whoever selects on a page by hand has not read them yet
-- @param see function see(that page's outermost rows, how far on it is): true = enough is known
local function outward(outerOf, page, see)
    for off = 1, AROUND do
        for sign = -1, 1, 2 do
            local other = outerOf(page + sign * off)
            if other and see(other, sign * off) then return end
        end
    end
end

-- On how many of the pages around is this piece at its place, and how many pages there were, up to where
-- that is `settled`. `isIt` says how a piece is it (true, or by how much its number goes on), and those
-- that are it in the same way count
local function seenAround(outerOf, page, list, settled, isIt)
    local seen, there, most = {}, 0, 0
    outward(outerOf, page, function(other, off)
        if other.rows > 0 then there = there + 1 end
        for _i, q in ipairs(other[list]) do
            local how = isIt(q, off)
            if how then
                seen[how] = (seen[how] or 0) + 1
                most = math.max(most, seen[how])
                break
            end
        end
        return settled(most, there)
    end)
    return most, there
end
local function twice(seen) return seen >= 2 end
-- (left and right pages can have it on their own side: the two nearest of each)
local function twiceOrNot(seen, there) return seen >= 2 or seen == 0 and there >= 4 end
local function missedTwice(seen, there) return there - seen >= 2 end

-- The column in which numbers on this side count the lines of the text: { x0, x1 }, nil where there is none.
-- The pages around say it too: one with few lines, or with headings alone, cannot by itself, and a table's
-- numbers can fit its lines on one page
local function countLines(outerOf, page, side)
    local fit, steps, small, cased = 0, 0, 0, 0
    local x0, x1 = math.huge, -math.huge
    local function add(other)
        local got = other.counts[side]
        if got then
            fit, steps, small, cased = fit + got.fit, steps + got.steps, small + got.small, cased + got.cased
            if got.fit >= FITS * got.steps then x0, x1 = math.min(x0, got.x0), math.max(x1, got.x1) end
        end
    end
    add(outerOf(page))
    -- (verse says so by itself)
    if cased >= VERSE and small == 0 then return nil end
    outward(outerOf, page, add)
    return steps >= 3 and fit >= FITS * steps and cased > 0 and small >= RUNS_ON * cased
        and { x0 = x0, x1 = x1 } or nil
end

--- The lines of a page that are printed beside its text, in the margins: what runs up them (a journal's
--- address, a stamp), the page's number, the numbers of the lines in a copy for review. The rest stays: the
--- numbers of a poem's lines, who speaks, a note at the side, the names of a drawing's axes.
--- @param outerOf function as for PageHeads.find. Asked for the pages around only where this one has
---   something at its side that it cannot tell by itself
--- @param page number
--- @return table { [number of a line] = true }
--- @return table|nil the page's number where it stands there: { n, roman }
function PageHeads.beside(outerOf, page)
    local out, here = {}, outerOf(page)
    if not here then return out end
    local number
    for _i, side in ipairs({ "left", "right" }) do
        for _j, p in ipairs(#here[side] <= FEW and here[side] or {}) do
            local goes_on
            if twice(seenAround(outerOf, page, side, twiceOrNot, function(q, off)
                -- (a poem has its 5 and its 10 at the same heights on every page: no step)
                local _same, word, step = sayTheSame(p.words, q.words, off)
                if not (step and sameHeight(p, q) and math.abs(q.x0 + q.x1 - p.x0 - p.x1) <= 2 * p.h) then return nil end
                goes_on = word
                return step
            end)) then
                out[p.line] = true
                number = goes_on
            end
        end
    end
    for _i, side in ipairs({ "left", "right" }) do
        -- (two at the side, or two on a page of so few lines that it has none)
        local column = (here.counts[side] or not here.block and here.numbers[2]) and countLines(outerOf, page, side)
        for _j, p in ipairs(column and here.numbers or {}) do
            if p.x0 >= column.x0 - 1 and p.x1 <= column.x1 + 1 then out[p.line] = true end
        end
    end
    -- (a page that has no block of its own, a cover or one of pictures, has that of the pages around)
    local block = here.block
    if here.turned[1] and not block then
        outward(outerOf, page, function(other)
            block = other.block
            return block
        end)
    end
    for _i, p in ipairs(here.turned) do
        if not p.stamp then
            local at_side = block and sideOf(p, block)
            local seen, there = seenAround(outerOf, page, "turned", at_side and twiceOrNot or missedTwice, function(q, off)
                return math.abs(q.x0 - p.x0) < p.width and sayTheSame(p.words, q.words, off)
            end)
            -- (between the text and a panel at the side it is on every page; the name of an axis can be on some)
            p.stamp = at_side and twice(seen) or seen >= AROUND and not missedTwice(seen, there)
        end
        if p.stamp then
            out[p.line] = true
            -- (what stands between its words)
            for _j, sign in ipairs(here.signs) do
                if sign.x0 >= p.x0 - 1 and sign.x1 <= p.x1 + 1 then out[sign.line] = true end
            end
        end
    end
    return out, number
end

--- The lines of a page that are printed over or under its text, and beside it.
--- @param outerOf function outerOf(page) = that page's outermost rows (PageHeads.look), nil where
---   there is no such page. Asked for the four pages before and the four after; for the four beyond
---   them where a title is seen on this page alone
--- @param page number
--- @param isWide function isWide(page): is it wider than high, as a slide is?
--- @return table { [number of a line] = true }
--- @return table { [number of a line] = "top" | "foot" }: the lines of a row that may be one too, and
---   this is the first page to have it
--- @return table { [number of a line] = true }: those of the first that stand beside the text
--- @return table|nil the page's number as it is printed, { n, roman = in Roman figures? }
function PageHeads.find(outerOf, page, isWide)
    local out, first = {}, {}
    local here = outerOf(page)
    if not here then return out, first end
    local foot_number, printed
    for _i, end_ in ipairs({ "foot", "top" }) do
        for rank, row in ipairs(here[end_]) do
            local verdict, number = judge(outerOf, page, end_, rank, row, foot_number, isWide)
            if not verdict then break end
            for _j, p in ipairs(row) do
                if verdict == "out" then out[p.line] = true else first[p.line] = end_ end
            end
            if verdict == "first" then break end
            if number then printed = printed or number.number end
            if number and end_ == "foot" and #row == 1 and #number.words == 1 then foot_number = number.number.n end
        end
    end
    local side, number_beside = PageHeads.beside(outerOf, page)
    for i in pairs(side) do
        out[i], first[i] = true, nil
    end
    return out, first, side, printed or number_beside
end

return PageHeads
