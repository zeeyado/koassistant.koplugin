-- Which printed lines of a page begin a paragraph (koassistant/request/page_paragraphs.lua, B711).
-- A PDF or a DjVu knows lines, not paragraphs: a page's text used to reach every request as one
-- long paragraph, and Translate Page showed it as one.
--
-- Every page below is drawn as it is printed, one row a line, and says itself what is expected:
-- ">" before a row = it begins a paragraph, "|" = it goes on. The rule was measured on printed books
-- (docs/xray_pdf_plan.md); here stands one small page for each of its signs, and for what each of
-- them must not be taken in by.
--
-- Run: lua tests/unit/test_page_paragraphs.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

local TestRunner = require("test_runner"):new()
local PageParagraphs = require("koassistant.request.page_paragraphs")

print("")
print(string.rep("=", 50))
print("  Unit Tests: the paragraphs of a printed page")
print(string.rep("=", 50))

local CHAR = "[\1-\127\194-\244][\128-\191]*"

-- The drawing as KOReader hands the page over. A character is 5 wide and 10 high, a row stands 14
-- below the one before; an empty row is half of that more.
--   "#" in a row cuts it in two lines side by side; "~" at its end = it ends as drawn
--   opts.edge   = the column text is set to: a row that comes within eight of it is stretched to it
--   opts.big    = { [row] = n } type n times as large
--   opts.script = "ar" / "zh": each letter as one of that script; Arabic runs from the right
--   opts.at     = { x, y } where the page begins
--   opts.wide   = { [letter] = n } letters that are n times as wide, and narrow ones
local LETTER = { ar = "\216\168", zh = "\229\173\151" }
local function draw(text, opts)
    opts = opts or {}
    local lines, expected, rows, y = {}, {}, 0, opts.at and opts.at[2] or 0
    local left = opts.at and opts.at[1] or 0
    local function width(text_part)
        local n = 0
        for sign in text_part:gmatch(CHAR) do n = n + (opts.wide and opts.wide[sign] or 1) end
        return n
    end
    for row in (text .. "\n"):gmatch("([^\n]*)\n") do
        local mark, body = row:match("^([>|])(.*)$")
        if not mark then
            y = y + 7
        else
            rows = rows + 1
            local size = opts.big and opts.big[rows] or 1
            local wide, high = 5 * size, 10 * size
            y = y + 14 * size
            local exact = body:find("~$")
            body = body:gsub("~$", "")
            local words, column = {}, 0
            for space, word in body:gmatch("( *)([^ ]+)") do
                column = column + width(space)
                local signs = width(word)
                if word == "#" then words[#words + 1] = "#"
                else
                    local said = word
                    if opts.script and not opts.plain then said = word:gsub("%a", LETTER[opts.script]) end
                    words[#words + 1] = { word = said, x0 = column * wide, x1 = (column + signs) * wide, y0 = y - high, y1 = y }
                end
                column = column + signs
            end
            local last = words[#words]
            local edge = opts.edge and opts.edge * 5
            if edge and not exact and #words > 1 and last ~= "#" and last.x1 < edge and last.x1 >= edge - 40 then
                local more = (edge - last.x1) / (#words - 1)
                for i, w in ipairs(words) do
                    if w ~= "#" then w.x0, w.x1 = w.x0 + (i - 1) * more, w.x1 + (i - 1) * more end
                end
            end
            local line, first = {}, nil
            local function close()
                if #line == 0 then return end
                lines[#lines + 1] = line
                first = first or line
                line = {}
            end
            for _i, w in ipairs(words) do
                if w == "#" then close()
                else
                    w.x0, w.x1 = w.x0 + left, w.x1 + left
                    if opts.script == "ar" and not opts.plain then w.x0, w.x1 = 1000 - w.x1, 1000 - w.x0 end
                    line[#line + 1] = w
                end
            end
            close()
            expected[#expected + 1] = { line = first, begins = mark == ">", text = body }
        end
    end
    return lines, expected
end

-- What the rule says of each row against what the drawing says
local function compare(lines, expected, what)
    local starts = PageParagraphs.starts(lines)
    local wrong = {}
    for i, row in ipairs(expected) do
        if (starts[row.line] ~= nil) ~= row.begins then
            wrong[#wrong + 1] = "row " .. i .. (row.begins and " begins one: " or " (" .. tostring(starts[row.line]) .. ") does not: ") .. row.text
        end
    end
    TestRunner:assertEqual(table.concat(wrong, "\n"), "", what)
    return starts
end
local function check(text, opts, what)
    local lines, expected = draw(text, opts)
    return compare(lines, expected, what), lines, expected
end

TestRunner:test("a first line is set in, and the line before it is full", function()
    check([[
|    The keeper wrote the toll down before the boat was made
|fast, and nobody on the quay asked what it was for that year,
|since everybody knew it well and had no use for another sum.
>    The next day the river stood high and the boat stayed in,
|and the keeper wrote nothing down at all, for the first time
|in all the years that anybody on the quay could remember it.
>    Then the frost came.]], { edge = 62 })
end)

TestRunner:test("no first line is set in: the line before ended though the next word had room", function()
    check([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for.
>The next day the river stood high and the boat stayed in, so
|that the keeper wrote nothing down at all, for the first time
|in all the years.
>Then the frost came.
>It stayed.]], { edge = 62 })
end)

TestRunner:test("text that is not set to an edge: a line's end says something only where a word had room", function()
    check([[
|The keeper wrote the toll down before the boat was
|made fast, and nobody on the quay asked what it was for
|that year, since everybody knew it well and had no use
|for another sum in the book.
>The next day the river stood high, so the boat stayed
|in, and the keeper wrote nothing down at all, for the
|first time in years.
>Then the frost came.]])
end)

-- A font of wide and narrow letters
local WIDE = { m = 1.6, w = 1.5, M = 1.7, W = 1.9, i = 0.45, l = 0.45, t = 0.55, f = 0.55, r = 0.65, s = 0.9,
    ["."] = 0.5, [","] = 0.5, [":"] = 0.5, [" "] = 0.5 }

TestRunner:test("lines broken after a number of letters end anywhere: their letters tell which are full", function()
    -- a plain text, 58 letters a line
    local starts, _lines, expected = check([[
|The mill on the hill had two wheels, and when the wind
|went round at noon the miller wound them both with one
|hand. Still, it is a little thing till it tilts, and till
|it tilts it is still. Women from the town brought their
|wheat on mules, one sack each week, and whoever came home
|late would warn whoever came after of mud. Nobody weighed
|it twice.
>When the summer was over the mill stood still for a month,
|and the miller mended whatever the wind had worn. His will
|is thin, still it is his: it lists little, it fills a
|line. Then the women came with the new wheat, and the
|wheels went round once more.
>    In the first frost his little mill still tilts a bit:
|then it stands still until the wheat comes in once more.]], { wide = WIDE })
    TestRunner:assertEqual(starts[expected[8].line], "room", "the line before it had room, by its letters and to the eye")
end)

TestRunner:test("in any other text a line's width tells, however many letters it has", function()
    check([[
|When the summer was over the mill stood empty for a
|month, and the owner mended whatever the wind had
|worn down. Nobody came home from the war before the
|snow. On some days one woman would come and ask him
|about the wheat, and he would say that he knew no more
|than she. Still, it is his: it lists a little, it tilts.
>However much they owned, nobody worked on the hill any
|more. Women from town drove the mules home, and
|whoever came down the road saw them. Once more he
|wondered whether anybody would remember the summer
|when both wheels went round.]], { wide = WIDE })
end)

TestRunner:test("set to an edge, a line that ends before it is a last one, however little is left over", function()
    check([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year, since
|everybody knew it and had no use for another sum in it.~
>Nevertheless the river stood high on the next day and so the
|boat stayed in, and the keeper wrote nothing down at all, for
|the first time in years.]], { edge = 62 })
end)

TestRunner:test("a paragraph that is not set to the edge, on a page that is", function()
    check([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year, since
|everybody knew it well and had no use for another sum in the
|big book, which was nearly full by the end of that year and
|smelled of the river and of the lamp.
>The keeper of the other quay never kept a book of any kind,~
|though a stranger who had crossed on two days running once~
|asked about it, having paid another toll on each of them,~
|without an answer.]], { edge = 62 })
end)

TestRunner:test("a gap, where the last line is full and the next one begins at the edge", function()
    check([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year, since
|everybody knew it well and had no use for another sum in it.

>The next day the river stood high and the boat stayed in, and
|the keeper wrote nothing down at all, for the first time ever
|in all the years.]], { edge = 62 })
end)

TestRunner:test("entries whose other lines hang under the first", function()
    check([[
|Aldous, M. The tolls of the lower river, and who paid
|    them. Three lists, with a map of the quays and lamps.
>Brandt, L. Ferries and their keepers. A new count of the
|    boats, corrected by the author with a second appendix
|    of tolls.
>Corvin, T. The lamp on the quay, and other tales from the
|    river, told by a keeper who had seen most of it happen.
>Dorn, A. A short book of frosts.]], { edge = 58 })
end)

TestRunner:test("an entry's second line stands under the text and not under its number", function()
    check([[
|1.  See the second list of the lower river, where the toll
|    is given twice.
>2.  The keeper of the other quay said so himself, and wrote
|    it down.
>3.  Lost.]])
    check([[
|–  See the second list of the lower river, where the toll is
|   given twice.
>–  The keeper of the other quay said so himself, and wrote it
|   down.]])
end)

TestRunner:test("a quotation set in as far as a first line is one paragraph; lines of speech are one each", function()
    check([[
|    The keeper wrote the toll down before the boat was made
|fast, and nobody on the quay asked what it was for that year,
|since the first page of the book said it to everyone:
>    Whoever crosses pays on the way over, and whoever comes
|    back pays nothing, be it the same day or the next one or
|    a year from then, as long as the book shows it.
>Nobody had ever tried it with a year, as far as anybody knew,
|and the keeper would have liked to see it once.
>    And so it stood there.]], { edge = 62 })
    check([[
|    The keeper wrote the toll down before the boat was made
|fast, and nobody on the quay asked what it was for that year.
>    “Is that the toll of the last year or of this one?”~
>    “It is the toll of this one, and it was so in the last.”~
>    “Then I have paid too much on every day of that year.”~
>    The keeper turned the page and looked at it for a while,
|and then turned it back, and said nothing more about it then,
|since nobody had ever asked for any of that money back again,
|and there was no page for it in the book, which began with a
|list of the boats and ended with one of the keepers who came
|before.
>    It had been a wet year.]], { edge = 62 })
end)

TestRunner:test("two columns: the second goes on where the first one ends", function()
    local lines, expected = draw([[
|    The keeper wrote the toll
|down before the boat was made
|fast, and nobody asked what it
|was for.
>    The next day the river was
|high, and the boat stayed in,
|and the keeper wrote nothing]], { edge = 30 })
    local right, more = draw([[
|down at all, for the first time
|in all the years.
>    Then the frost came and it
|stayed for a month.]], { edge = 31, at = { 200, 0 } })
    for _i, line in ipairs(right) do lines[#lines + 1] = line end
    for _i, row in ipairs(more) do expected[#expected + 1] = row end
    compare(lines, expected)
end)

TestRunner:test("a heading in larger type: one paragraph, though its lines break where it looks well", function()
    check([[
|and the keeper wrote nothing down at all, for the first time
|in all the years.

>The Tolls of the Lower River
|and of its Tributaries

>The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year.]], { edge = 62, big = { [3] = 1.5, [4] = 1.5 } })
end)

TestRunner:test("text in larger type than most of the page (a list of sources below it) is no heading", function()
    local big, rows = {}, {}
    for i = 1, 10 do big[i] = 1.3 end
    for i = 1, 5 do
        rows[#rows + 1] = (i == 1 and "|" or ">") .. "    The keeper wrote the toll down before the boat"
        rows[#rows + 1] = "|was made, and nobody asked for it at that quay."
    end
    rows[#rows + 1] = ""
    for i = 1, 14 do
        rows[#rows + 1] = ">Aldous, M. The tolls of the lower river, number " .. i .. ", a list."
        rows[#rows + 1] = "|    With a map of the quays and of the lamps on them all."
    end
    check(table.concat(rows, "\n"), { big = big })
end)

TestRunner:test("a table's rows are apart; two lines with a wide space at one place are no table", function()
    check([[
|1907  #  The first ferry  #  12
>1908  #  The second one   #  14
>1909  #  None that year   #   0]])
    check([[
|The keeper wrote the toll down before the boat was made fast,
|and  nobody  on  the  quay  asked.  #  What it was for, no one
|knew  either  on  that  day,  sir.  #  Since then the book has
|been kept by another man, who asks everybody for their names.]], { edge = 62 })
end)

TestRunner:test("a word the print broke is never cut in two", function()
    local starts = check([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year. No-
|body asked in the next one, and in the year after it the for-
|gotten tolls.]], { edge = 62 })
    TestRunner:assertEqual(next(starts), nil)
    -- (beside a picture, where the next line is set in as a first line is)
    check([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year. No-
|        body asked in the next one, and in the year after it
|        nobody came down to that quay at all, nor to the for-
|gotten tolls of the year before, which stood in the same book
|and were as high.]], { edge = 62 })
end)

TestRunner:test("beside a picture the lines run to an edge of their own", function()
    check([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year, since
|everybody knew it well and had no use for another sum in it,
|nor for the book itself, in which he~
|had written the tolls of all of them~
|since the first of the boats, or for~
|the lamp that stood beside the book.~
|In a year it was all gone, and so was the keeper who wrote in
|it, and a new one came to that quay who asked everybody for a
|name and wrote them down.]], { edge = 62 })
end)

TestRunner:test("lines in the middle: a title over two of them, and what stands below it", function()
    check([[
|                 The Tolls of the Lower
|                 Riverside, and of Others

>                      by a keeper

>        with a map of the quays, by another hand
|                 who had seen them all]])
end)

TestRunner:test("a word whose box is taller (a sign from another font) is no other size of type", function()
    local lines, expected = draw([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year, since
|everybody knew it well and had no use for another sum in it.]], { edge = 62 })
    for _i, w in ipairs(lines[2]) do w.y0 = w.y0 - 3 end
    compare(lines, expected)
end)

TestRunner:test("from the right: first lines set in, last lines, and a dash that stands at a line's head", function()
    local text = [[
|    The keeper wrote the toll down before the boat was made
|fast, and nobody on the quay asked what it was for that year,
|since everybody knew it well and had no use for another sum.
>    The next day the river stood high and the boat stayed in,
|and the keeper wrote nothing down.
>Then the frost came.]]
    check(text, { edge = 62, script = "ar" })
    -- a line of speech: KOReader glues the dash at its head to the end of its last word
    local lines, expected = draw([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for.
>What was it for, in all those years?
>For the lamp.]], { edge = 62, script = "ar" })
    lines[2][#lines[2]].word = lines[2][#lines[2]].word .. "-"
    lines[3][#lines[3]].word = lines[3][#lines[3]].word .. "-"
    compare(lines, expected, "a dash is no hyphen there")
end)

TestRunner:test("from the right: a first word whose box reaches to the far end of its line", function()
    -- (KOReader gives a word the box of all its signs, and its full stop stands at the other end)
    local lines, expected = draw([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what.
>It was for the lamp.]], { edge = 62, script = "ar" })
    lines[3][1].x0 = lines[3][#lines[3]].x0
    compare(lines, expected)
end)

TestRunner:test("the other direction is another paragraph, but not a full line of it in the middle of one", function()
    local lines, expected = draw([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for.]], { edge = 62, script = "ar" })
    -- the same place on the page, in Latin letters
    local latin, more = draw([[
>The keeper wrote the toll down before the boat was made fast.]], { edge = 62, at = { 690, 28 } })
    lines[#lines + 1], expected[#expected + 1] = latin[1], more[1]
    compare(lines, expected, "a translation under its text")
    local arabic
    arabic, expected = draw([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that year, since
|everybody knew it well and had no use for another sum in it,
|and nobody ever asked for it again.]], { edge = 62, script = "ar" })
    for _i, w in ipairs(arabic[2]) do w.word = "Toll" end
    compare(arabic, expected, "a title in Latin letters within a line")
end)

TestRunner:test("Chinese: first lines two characters in, and a last line", function()
    -- (a line of such a text comes as its single characters, with nothing between them)
    local lines, expected = {}, {}
    local function row(n, from, upto, begins)
        local line = {}
        for i = from, upto do
            line[#line + 1] = { word = "\229\173\151", x0 = i * 10, x1 = i * 10 + 10, y0 = n * 16, y1 = n * 16 + 10 }
        end
        lines[#lines + 1] = line
        expected[#expected + 1] = { line = line, begins = begins == true, text = "row " .. n }
    end
    row(1, 2, 29) row(2, 0, 29) row(3, 0, 29)
    row(4, 2, 29, true) row(5, 0, 29) row(6, 0, 11)
    row(7, 2, 29, true) row(8, 0, 29)
    row(9, 0, 20)
    row(10, 0, 29, true) row(11, 0, 5)
    compare(lines, expected)
end)

TestRunner:test("of a page's first line, and of one line alone, nothing is said", function()
    TestRunner:assertEqual(next((PageParagraphs.starts({}))), nil)
    TestRunner:assertEqual(next((PageParagraphs.starts((draw("|    Only this."))))), nil)
    local lines = draw("|    Set in, and the first.\n|And a second one that runs on for longer than the first did.")
    TestRunner:assertEqual(PageParagraphs.starts(lines)[lines[1]], nil)
end)

TestRunner:test("words without boxes, empty lines and other things in a page do no harm", function()
    local lines, expected = draw([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for.
>The next day the river stood high.]], { edge = 62 })
    table.insert(lines, 1, { { word = "no box" } })
    table.insert(lines, 3, {})
    table.insert(lines, 4, "text")
    table.insert(lines, 5, { { word = "", x0 = 0, x1 = 1, y0 = 0, y1 = 1 }, { x0 = 1 }, "x" })
    table.insert(lines, { { word = "flat", x0 = 0, x1 = 20, y0 = 60, y1 = 60 } })
    table.remove(expected)
    compare(lines, expected)
    TestRunner:assertEqual(next((PageParagraphs.starts({ { { word = "no" } }, { { word = "box" } } }))), nil)
end)

-- From one page to the next -----------------------------------------------------------------------

-- Two pages, each drawn by itself: what does the rule say of the place where the one ends and the
-- other begins? nil = the paragraph goes on
local function rowsOf(text, opts)
    local _starts, rows = PageParagraphs.starts((draw(text, opts)))
    return rows
end
local function seam(before, after, opts, opts_after)
    return PageParagraphs.seam(rowsOf(before, opts), rowsOf(after, opts_after or opts))
end

local FULL = [[
|    The keeper wrote the toll down before the boat was made
|fast, and nobody on the quay asked what it was for that year,
|since everybody knew it well and had no use for another sum.
|    The next day the river stood high and the boat stayed in,
|and the keeper wrote nothing down at all, for the first time]]
local NEXT = [[
|in all the years that anybody on the quay could remember it,
|so that the page of that day stands empty in the ledger, and
|whoever turns to it now takes it for one that was forgotten.
|    Then the frost came, and the boat was drawn up on land to
|be tarred, which took the men of the quay two weeks or more.]]

TestRunner:test("a page ends in the middle of a paragraph: it goes on in the next page (B1117)", function()
    TestRunner:assertEqual(seam(FULL, NEXT, { edge = 62 }), nil, "a full line, and one that begins at the edge")
    TestRunner:assertEqual(seam(FULL, NEXT, { edge = 62 }, { edge = 62, at = { 90, 40 } }), nil,
        "left and right pages have margins of their own")
    TestRunner:assertEqual(seam(FULL, NEXT, { edge = 62, script = "ar" }, { edge = 62, script = "ar", at = { 40, 0 } }), nil,
        "lines from the right")
end)

TestRunner:test("a page ends with a paragraph's last line", function()
    TestRunner:assertEqual(seam(FULL .. "\n|in his life.~", NEXT, { edge = 62 }), "short", "it ends before the edge")
    TestRunner:assertEqual(seam(FULL .. "\n|in his life.~", NEXT, { edge = 62, script = "ar" }), "short")
    -- (not set to an edge: the longest line near it tells)
    TestRunner:assertEqual(seam([[
|The keeper wrote the toll down before the boat was made fast,
|and nobody on the quay asked what it was for that
|year, since everybody there knew it well enough and had
|no use for a sum.]], [[
|The next day the river stood high and the boat stayed
|in, so that he wrote nothing down at all, for the first time
|in his life, and shut the book again before it
|was noon, and went up to the house, where the fire was out.]]), "room", "the next word had room in it")
    TestRunner:assertEqual(seam(FULL, NEXT:gsub("^|in all", "|    In"), { edge = 62 }), "indent",
        "a full line, and a first line that is set in")
end)

TestRunner:test("a word the page's end cuts in two goes on whatever the print looks like", function()
    TestRunner:assertEqual(seam(FULL .. "\n|in his whole for-~", NEXT:gsub("^|in all", "|gotten"), { edge = 62 }), nil)
end)

TestRunner:test("a heading on either side, another size of type, another direction", function()
    local sign, size = seam(FULL, "|A New Year\n\n" .. NEXT, { edge = 62 }, { edge = 62, big = { 1.5 } })
    TestRunner:assertEqual(sign, "size", "a chapter's title begins the next page")
    TestRunner:assertTrue(math.abs(size - 1.5) < 0.01, "and by how much it is larger: " .. tostring(size))
    TestRunner:assertEqual(seam(FULL .. "\n\n|1 A note about the toll of those years, in small print, to~", NEXT,
        { edge = 62, big = { [6] = 0.8 } }, { edge = 62 }), "size", "a note at the page's foot")
    TestRunner:assertEqual(seam(FULL, NEXT, { edge = 62 }, { edge = 62, script = "ar" }), "direction")
end)

TestRunner:test("too little print to tell by, and none", function()
    TestRunner:assertEqual(seam("|Nobody asked", "|what it was"), "few", "two pages of a line each")
    TestRunner:assertEqual(seam(FULL, "|in all the years that anybody on the quay could remember it.", { edge = 62 }), "few",
        "six rows in all")
    TestRunner:assertEqual(seam("|Nobody asked Jean-", "|Luc what it was"), nil, "but for a word that is cut in two")
    TestRunner:assertEqual(PageParagraphs.seam({}, rowsOf(NEXT)), "empty")
    TestRunner:assertEqual(PageParagraphs.seam(rowsOf(FULL), {}), "empty")
end)

TestRunner:test("two columns: the last one of the page goes on in the first one of the next", function()
    local function columns(left, right, opts)
        local lines, more = draw(left, { edge = opts.edge }), draw(right, { edge = opts.edge, at = { 400, 0 } })
        for _i, line in ipairs(more) do lines[#lines + 1] = line end
        return select(2, PageParagraphs.starts(lines))
    end
    local short = NEXT .. "\n|or so they said.~"
    TestRunner:assertEqual(PageParagraphs.seam(columns(short, FULL, { edge = 62 }), columns(NEXT, short, { edge = 62 })), nil,
        "though the first column ends with a short line")
    TestRunner:assertEqual(PageParagraphs.seam(columns(FULL, short, { edge = 62 }), columns(NEXT, FULL, { edge = 62 })), "short")
end)

return TestRunner:summary()
