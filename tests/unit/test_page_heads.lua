-- Which printed lines of a page stand over, under or beside its text (koassistant/request/page_heads.lua,
-- B1117, B1137): running titles, page numbers, a journal's address up the margin, the numbers of the lines
-- in a copy for review. A PDF or a DjVu hands them out among the lines of the text, so every request about
-- one had them in the middle of its sentences.
--
-- Every book below is drawn: its pages say what is printed over and under twenty rows of text that are
-- nowhere the same. The rule was measured on printed books (docs/xray_pdf_plan.md); here stands one small
-- book for each thing that goes, and one for each thing it must not take for one.
--
-- Run: lua tests/unit/test_page_heads.lua  (or lua tests/run_tests.lua --unit)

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
local PageHeads = require("koassistant.request.page_heads")

print("")
print(string.rep("=", 50))
print("  Unit Tests: what is printed over, under and beside a page's text")
print(string.rep("=", 50))

-- The books -----------------------------------------------------------------------------------

-- A number in letters, none of them a Roman figure
local NAMES = { [0] = "ona", "tva", "tresa", "fyra", "fem", "sex", "sju", "otta", "nea", "tea" }
local function inLetters(n) return (tostring(n):gsub("%d", function(d) return NAMES[tonumber(d)] end)) end

-- A piece of a row: its text at the left edge, in the middle or at the right edge; big = its type
local function piece(at)
    return function(text, big) return { text = text, at = at, big = big or 1 } end
end
local left, middle, right = piece("left"), piece("middle"), piece("right")

local function width(word) return 5 * select(2, word:gsub("[^\128-\191]", "")) end

-- A printed line: a letter is 5 wide, a space 3, a line 10 high; the text runs from 40 to 360
local function line(text, at, y, big)
    big = big or 1
    local long = -3
    for word in text:gmatch("%S+") do long = long + width(word) + 3 end
    long = long * big
    local x = at == "left" and 40 or at == "right" and 360 - long or at == "middle" and 200 - long / 2 or at
    local out = {}
    for word in text:gmatch("%S+") do
        out[#out + 1] = { word = word, x0 = x, x1 = x + width(word) * big, y0 = y, y1 = y + 10 * big }
        x = x + (width(word) + 3) * big
    end
    return out
end

-- Words that run up the page from y on, each over the one before it
local function upward(text, x, y)
    local out = {}
    for word in text:gmatch("%S+") do
        out[#out + 1] = { word = word, x0 = x, x1 = x + 10, y0 = y - width(word), y1 = y }
        y = y - width(word) - 3
    end
    return out
end

-- Where a row of the text stands
local function heightOf(r) return 60 + r * 20 end

-- book(total, function(page) return { top = { row, .. }, foot = { row, .. }, text = { "a row", .. }, side = "up the margin" } end)
--   top    = the rows over the text, from the edge of the page inwards; a row = { piece, .. }
--   foot   = the rows under it, from the edge inwards
--   text   = twenty rows nobody else has, where it is not said
--   beside = lines wherever they are made (line, upward)
local function book(total, of)
    local pages, looked = {}, {}
    for p = 1, total do
        local made, lines = of(p), {}
        for i, row in ipairs(made and made.top or {}) do
            for _i, a in ipairs(row) do lines[#lines + 1] = line(a.text, a.at, 15 + (i - 1) * 14, a.big) end
        end
        for r = 1, made and made.text and #made.text or made and not made.text and 20 or 0 do
            local said = made.text and made.text[r] or "Row " .. inLetters(r) .. " of page " .. inLetters(p) .. " has this to say of the toll and the boat"
            lines[#lines + 1] = line(said, 40, heightOf(r))
        end
        local foot = made and made.foot or {}
        for i = #foot, 1, -1 do
            for _i, a in ipairs(foot[i]) do lines[#lines + 1] = line(a.text, a.at, 575 - (i - 1) * 14, a.big) end
        end
        if made and made.side then lines[#lines + 1] = upward(made.side, 10, 500) end
        for _i, other in ipairs(made and made.beside or {}) do lines[#lines + 1] = other end
        pages[p] = made and lines
    end
    local asked = { most = 0 }
    return {
        total = total, pages = pages, asked = asked,
        outerOf = function(p)
            if asked.of then asked.most = math.max(asked.most, math.abs(p - asked.of)) end
            if pages[p] and not looked[p] then looked[p] = PageHeads.look(pages[p]) end
            return looked[p]
        end,
    }
end

-- What goes on a page, as it is printed: "THE BOOK / 12"; "(top) THE BOOK" = the first page to have it
local function outOf(b, p, wide)
    b.asked.of = p
    local out, first = PageHeads.find(b.outerOf, p, function() return wide or false end)
    local said = {}
    for i, words in ipairs(b.pages[p] or {}) do
        local text = {}
        for k, w in ipairs(words) do text[k] = w.word end
        if out[i] or first[i] then
            said[#said + 1] = (first[i] and "(" .. first[i] .. ") " or "") .. table.concat(text, " ")
        end
    end
    return table.concat(said, " / ")
end

-- Every page against what is said of it: expected(page) = "" where all of it stays
local function check(b, expected, what, wide)
    local wrong = {}
    for p = 1, b.total do
        local got, want = outOf(b, p, wide), expected(p)
        if got ~= want then wrong[#wrong + 1] = "page " .. p .. " [" .. got .. "], not [" .. want .. "]" end
    end
    TestRunner:assertEqual(table.concat(wrong, "\n"), "", what)
end

local function nothing() return "" end

-- What goes -----------------------------------------------------------------------------------

TestRunner:test("the page's number, under the text or over it, wherever the counting begins", function()
    check(book(9, function(p) return { foot = { { middle(tostring(p)) } } } end), tostring, "under the text")
    check(book(9, function(p) return { top = { { p % 2 == 0 and left(tostring(p + 131)) or right(tostring(p + 131)) } } } end),
        function(p) return tostring(p + 131) end, "over it, at the outer edge")
    check(book(9, function(p) return { foot = { { middle("- " .. p .. " -") } } } end),
        function(p) return "- " .. p .. " -" end, "with an ornament around it")
    check(book(9, function(p) return { foot = { { middle("Page " .. p .. " of 9") } } } end),
        function(p) return "Page " .. p .. " of 9" end, "in a line of its own words")
end)

TestRunner:test("in Roman figures, in the digits of another script, two of them on a sheet", function()
    local front = { "vii", "viii", "ix", "x", "xi", "xii" }
    check(book(12, function(p) return { foot = { { middle(front[p] or tostring(p - 6)) } } } end),
        function(p) return front[p] or tostring(p - 6) end, "a book's first pages, and the text after them")
    local arabic = { "\217\161\217\162", "\217\161\217\163", "\217\161\217\164", "\217\161\217\165", "\217\161\217\166" }
    check(book(5, function(p) return { foot = { { middle(arabic[p]) } } } end), function(p) return arabic[p] end, "12 to 16")
    check(book(8, function(p) return { foot = { { left(tostring(2 * p)), right(tostring(2 * p + 1)) } } } end),
        function(p) return 2 * p .. " / " .. 2 * p + 1 end, "two pages of a book on one of the file")
end)

TestRunner:test("and which number it is, for whoever names the page (B1132)", function()
    local function numbers(b)
        local out = {}
        for p = 1, b.total do
            local number = select(4, PageHeads.find(b.outerOf, p, function() return false end))
            out[p] = number and (number.roman and "r" or "") .. number.n or "."
        end
        return table.concat(out, " ")
    end
    TestRunner:assertEqual(numbers(book(6, function(p) return { foot = { { middle(tostring(p + 40)) } } } end)), "41 42 43 44 45 46")
    TestRunner:assertEqual(numbers(book(6, function(p)
        return { top = { { p % 2 == 0 and left(p + 40 .. " THE FERRY BOOK") or right("THE TOLL " .. p + 40) } } }
    end)), "41 42 43 44 45 46", "beside a title")
    local ROMAN = { "iv", "v", "vi", "vii", "viii", "ix" }
    TestRunner:assertEqual(numbers(book(6, function(p) return { foot = { { middle(ROMAN[p]) } } } end)), "r4 r5 r6 r7 r8 r9")
    TestRunner:assertEqual(numbers(book(6, function(p) return p ~= 3 and { foot = { { middle(tostring(p + 40)) } } } or {} end)),
        "41 42 . 44 45 46", "none is printed on the third")
    TestRunner:assertEqual(numbers(book(6, function() return { top = { { middle("THE FERRY BOOK") } } } end)), ". . . . . .")
end)

TestRunner:test("titles of the left pages and the right ones, the number beside them", function()
    local function head(p) return p % 2 == 0 and p .. " THE FERRY BOOK" or "THE KEEPER'S YEARS " .. p end
    check(book(10, function(p) return { top = { { p % 2 == 0 and left(head(p)) or right(head(p)) } } } end), head, "in one piece")
    check(book(10, function(p)
        return { top = { p % 2 == 0 and { left(tostring(p)), middle("THE FERRY BOOK") }
            or { middle("THE KEEPER'S YEARS"), right(tostring(p)) } } }
    end), function(p) return p % 2 == 0 and p .. " / THE FERRY BOOK" or "THE KEEPER'S YEARS / " .. p end,
        "cut in pieces by the space between")
end)

TestRunner:test("a title without a number: the first page that has it is named apart", function()
    check(book(10, function() return { top = { { middle("THE FERRY BOOK") } } } end),
        function(p) return p == 1 and "(top) THE FERRY BOOK" or "THE FERRY BOOK" end)
    check(book(10, function(p) return { foot = { p > 3 and { left("Draft of the third of May") } or nil } } end),
        function(p) return p > 4 and "Draft of the third of May" or p == 4 and "(foot) Draft of the third of May" or "" end,
        "from the fourth page on")
    check(book(10, function(p) return p % 2 == 1 and {} or { top = { { middle("THE FERRY BOOK") } } } end),
        function(p) return p == 2 and "(top) THE FERRY BOOK" or p % 2 == 0 and "THE FERRY BOOK" or "" end,
        "on every second page, and nothing of the others")
end)

TestRunner:test("a chapter's first page has none, a page cannot be read, another is blank", function()
    check(book(12, function(p)
        if p == 5 then return nil end
        if p == 6 then return { text = {} } end
        return p == 8 and {} or { top = { { left(p .. " THE FERRY BOOK") } } }
    end), function(p) return (p == 5 or p == 6 or p == 8) and "" or p .. " THE FERRY BOOK" end)
end)

TestRunner:test("a chapter's first page has its number under the text, the others over it", function()
    check(book(14, function(p)
        if p % 6 == 1 then return { foot = { { middle(tostring(p + 30)) } } } end
        return { top = { { p % 2 == 0 and left(p + 30 .. " THE FERRY BOOK") or right("THE KEEPER'S YEARS " .. p + 30) } } }
    end), function(p) return p % 6 == 1 and tostring(p + 30) or p % 2 == 0 and p + 30 .. " THE FERRY BOOK" or "THE KEEPER'S YEARS " .. p + 30 end)
    check(book(14, function(p)
        return p == 7 and { foot = { { middle("12") } } } or { top = { { left(p + 30 .. " THE FERRY BOOK") } } }
    end), function(p) return p == 7 and "" or p + 30 .. " THE FERRY BOOK" end, "another number there is the text's")
end)

TestRunner:test("pages scanned askew: each has its number a little higher or lower", function()
    local b = book(9, function(p) return { foot = { { middle(tostring(p)) } } } end)
    for p = 1, 9 do
        for _i, w in ipairs(b.pages[p][21]) do w.y0, w.y1 = w.y0 - p * 37 % 90, w.y1 - p * 37 % 90 end
    end
    check(b, tostring)
end)

TestRunner:test("a title seen on one page alone, where the pages around have theirs with a number", function()
    local titles = { "THE QUAY", "THE BOAT", "THE TOLL", "THE FROST", "THE MILL", "THE WELL", "THE ROAD", "THE SALT", "THE WIND", "THE LAMP" }
    local function pieces(p)
        return p % 2 == 0 and { left(tostring(p)), middle("THE FERRY BOOK") } or { middle(titles[p]), right(tostring(p)) }
    end
    check(book(10, function(p) return { top = { pieces(p) } } end),
        function(p) return p % 2 == 0 and p .. " / THE FERRY BOOK" or titles[p] .. " / " .. p end, "in a piece of its own")
    local function whole(p) return p % 2 == 0 and p .. " THE FERRY BOOK" or titles[p] .. " " .. p end
    check(book(10, function(p) return { top = { { p % 2 == 0 and left(whole(p)) or right(whole(p)) } } } end), whole,
        "in one piece with the number")
end)

TestRunner:test("a journal's own number beside its title, and the file's number at the foot", function()
    check(book(9, function(p)
        return { top = { { left(tostring(p + 131)), right("ANNALS OF THE FERRY") } }, foot = { { middle(tostring(p)) } } }
    end), function(p)
        return p == 1 and "(top) 132 / (top) ANNALS OF THE FERRY / 1" or p + 131 .. " / ANNALS OF THE FERRY / " .. p
    end)
end)

TestRunner:test("two rows of them, both ends of the page, and a line up the margin", function()
    check(book(9, function(p)
        return { top = { { left("THE FERRY BOOK"), right("Vol. 3") }, { left("Second printing, corrected") } },
            foot = { { middle(tostring(p)) }, { middle("Not to be sold") } }, side = "Lent by the mill for a week" }
    end), function(p)
        local first = p == 1
        -- (the first one named apart ends the search at its end of the page)
        return first and "(top) THE FERRY BOOK / (top) Vol. 3 / (foot) Not to be sold / 1 / Lent by the mill for a week"
            or "THE FERRY BOOK / Vol. 3 / Second printing, corrected / Not to be sold / " .. p .. " / Lent by the mill for a week"
    end)
end)

TestRunner:test("a small piece nobody knows goes with its row, a longer one keeps it", function()
    local function of(words) return book(9, function(p)
        return { foot = { p == 5 and { left("Printed for the ferry of the lower town and its keepers"), right(words) }
            or { left("Printed for the ferry of the lower town and its keepers") } } }
    end) end
    TestRunner:assertEqual(outOf(of("5 May"), 5), "Printed for the ferry of the lower town and its keepers / 5 May")
    TestRunner:assertEqual(outOf(of("and nobody else had asked"), 5), "", "words of the text stand beside it")
end)

-- Beside the text -----------------------------------------------------------------------------

-- Twenty rows of prose: most begin in the middle of a sentence. In verse none does
local function rowsOf(p, verse)
    local rows = {}
    for r = 1, 20 do
        rows[r] = ((verse or r % 4 == 1) and "The" or "the") .. " keeper of day " .. inLetters(p * 20 + r) .. " had this to say of the toll"
    end
    return rows
end
-- Numbers beside the rows, in the left margin or the right one: numberOf(row) = nil where there is none
local function counted(numberOf, x)
    local out = {}
    for r = 1, 20 do
        local n = numberOf(r)
        if n then out[#out + 1] = line(tostring(n), x or 12, heightOf(r)) end
    end
    return out
end
local function eachRow(r) return r end
local function everyFifth(r) return r % 5 == 0 and r or nil end
local ALL = "1 / 2 / 3 / 4 / 5 / 6 / 7 / 8 / 9 / 10 / 11 / 12 / 13 / 14 / 15 / 16 / 17 / 18 / 19 / 20"

TestRunner:test("what runs up the margin: an address on the pages, the name of a part, a stamp on one alone", function()
    local address = "ferry-press.example/books Rows 12: 4 to 40"
    check(book(9, function(p) return p > 1 and { beside = { upward(address, p % 2 == 0 and 375 or 10, 560) } } or {} end),
        function(p) return p > 1 and address or "" end, "at the outer edge, on all but the first page")
    check(book(9, function(p) return p % 2 == 0 and { beside = { upward("KEEPERS", 375, 160) } } or {} end),
        function(p) return p % 2 == 0 and "KEEPERS" or "" end, "one word, on every second page")
    check(book(9, function(p) return p == 1 and { side = "ferry:1234.5678v1 3 May" } or {} end),
        function(p) return p == 1 and "ferry:1234.5678v1 3 May" or "" end, "a stamp on the first page")
    check(book(9, function(p) return p == 4 and { side = "Fig. 3" } or {} end), nothing, "something short, seen once")
    check(book(9, function()
        return { beside = { upward("Paper for the ferry", 375, 560), line("|", 377, 400), upward("Paper for the ferry", 375, 380), line("|", 340, 480) } }
    end), function() return "Paper for the ferry / | / Paper for the ferry" end, "the sign between its words, and none elsewhere")
end)

TestRunner:test("a line up between the text and a panel at the side goes where every page has it", function()
    local function panel(p, words)
        local rows = {}
        for r = 1, 6 do rows[r] = line("Go to row " .. inLetters(p * 6 + r), 400, heightOf(3 * r)) end
        rows[7] = upward(words, 380, 420)
        return { beside = rows }
    end
    check(book(9, function(p) return panel(p, "Paper for the ferry") end), function() return "Paper for the ferry" end)
    check(book(9, function(p) return (p == 3 or p == 4 or p == 7) and panel(p, "Depth in feet") or {} end), nothing,
        "on some pages it is the text's")
end)

TestRunner:test("the name of a drawing's axis stays, and so do the axis' numbers", function()
    -- (in the place of eight rows of the text)
    local function drawn(p)
        local rows, out = rowsOf(p), { upward("Height of the water in feet", 2, heightOf(14)) }
        for r = 7, 14 do rows[r] = "" end
        for i = 1, 5 do out[#out + 1] = line(tostring(i * 10), 16, heightOf(15) - i * 31) end
        return { text = rows, beside = out }
    end
    check(book(9, function(p) return p == 5 and drawn(p) or {} end), nothing, "on one page")
    check(book(9, function(p) return (p == 5 or p == 6) and drawn(p) or {} end), nothing, "on two")
end)

TestRunner:test("the page's number beside the text", function()
    check(book(9, function(p) return { beside = { line(tostring(p + 3), p % 2 == 0 and 12 or 372, 300) } } end),
        function(p) return tostring(p + 3) end, "at the outer edge, halfway down")
    check(book(9, function(p) return { beside = { line(p + 3 .. " Ferry", 366, 300) } } end),
        function(p) return p + 3 .. " Ferry" end, "with a word")
    local other = { 61, 64, 62, 67, 60, 69, 63, 68, 65 }
    check(book(9, function(p) return { beside = { line(tostring(other[p]), 372, 300) } } end), nothing,
        "a number that does not go on with the pages")
    check(book(9, function(p)
        local cells = {}
        for r = 1, 8 do cells[r] = line(tostring(p + r * 10), 372, heightOf(2 * r)) end
        return { beside = cells }
    end), nothing, "a table's column: each of its numbers goes on with the pages")
end)

TestRunner:test("the numbers of the lines in a copy for review", function()
    check(book(5, function(p) return { text = rowsOf(p), beside = counted(eachRow) } end),
        function() return ALL end, "each line has one, every page begins anew")
    check(book(5, function(p) return { text = rowsOf(p), beside = counted(everyFifth, 372) } end),
        function() return "5 / 10 / 15 / 20" end, "every fifth, in the right margin")
    check(book(5, function(p)
        return { text = rowsOf(p), beside = counted(function(r) return (p - 1) * 20 + r end) }
    end), function(p)
        local all = {}
        for r = 1, 20 do all[r] = (p - 1) * 20 + r end
        return table.concat(all, " / ")
    end, "counted on from page to page")
    check(book(5, function(p)
        local few = { "Remarks", "The end" }
        return { text = p == 3 and few or rowsOf(p), beside = counted(function(r) return (p ~= 3 or r < 3) and r or nil end) }
    end), function(p) return p == 3 and "1 / 2" or ALL end, "a page with two lines is told by the others")
end)

TestRunner:test("the numbers of verse stay, and so do those of a list", function()
    check(book(5, function(p) return { text = rowsOf(p, true), beside = counted(everyFifth, 372) } end), nothing,
        "every fifth line of a poem")
    check(book(5, function(p) return { text = rowsOf(p, true), beside = counted(eachRow) } end), nothing, "each line of a list")
    check(book(5, function(p)
        return { text = rowsOf(p), beside = counted(function(r) return r % 3 == 1 and (r + 2) / 3 or nil end) }
    end), nothing, "a list whose items have three lines")
    check(book(5, function(p)
        return { text = rowsOf(p), beside = counted(function(r) return r % 7 == 0 and "Porter" or nil end, 5) }
    end), nothing, "who speaks, beside what they say")
end)

TestRunner:test("what stands beside the text is told apart from what stands over and under it", function()
    local b = book(9, function(p) return { top = { { left("THE FERRY BOOK") } }, foot = { { middle(tostring(p)) } }, side = "Lent by the mill for a week" } end)
    local function named(page)
        local said = {}
        for i in pairs(select(3, PageHeads.find(b.outerOf, page, function() return false end))) do said[#said + 1] = b.pages[page][i][1].word end
        return table.concat(said, " ")
    end
    TestRunner:assertEqual(named(4), "Lent")
    TestRunner:assertEqual(#b.pages[4], 23)
end)

-- What stays ----------------------------------------------------------------------------------

TestRunner:test("a poem's number and a day's date over the text go on with the pages too", function()
    check(book(12, function(p) return { top = { { middle(tostring(p + 17)) } }, foot = { { middle(tostring(p + 40)) } } } end),
        function(p) return tostring(p + 40) end, "a poem a page: its foot has the page's number")
    check(book(12, function(p) return { top = { { left(tostring(p + 117)) } }, foot = { { middle(tostring(p + 40)) } } } end),
        function(p) return tostring(p + 40) end, "a hymn a page, its number at the edge")
    check(book(12, function(p) return { top = { { middle("Sonnet " .. p + 17) } } } end), nothing, "and one without page numbers")
    check(book(12, function(p) return { top = { { left("January " .. p) } }, foot = { { middle(tostring(p + 40)) } } } end),
        function(p) return tostring(p + 40) end, "a day a page")
end)

TestRunner:test("a heading in large type over several pages", function()
    check(book(12, function() return { top = { { left("Exercises", 1.5) } } } end), function(p)
        -- (on every page of a file it is printed over the text, whatever its size: but for the file's ends)
        return p > 1 and p < 12 and "Exercises" or ""
    end, "on every page")
    check(book(9, function(p) return p % 2 == 0 and { top = { { left("Exercises", 1.5) } } } or {} end), nothing, "on some")
    check(book(9, function(p) return p % 2 == 0 and { top = { { left("Exercises") } } } or {} end),
        function(p) return p == 2 and "(top) Exercises" or p % 2 == 0 and "Exercises" or "" end, "in the text's own size it is a title")
end)

TestRunner:test("a slide's heading, that goes on over the next slides", function()
    local slides = book(9, function(p) return { top = { { left(p < 5 and "What we found" or "What comes next") } } } end)
    check(slides, nothing, "pages wider than high", true)
    check(slides, function(p) return (p == 1 and "(top) What we found") or (p == 5 and "(top) What comes next") or (p < 5 and "What we found") or "What comes next" end,
        "and pages of a book", false)
end)

TestRunner:test("notes numbered on from page to page, one on each", function()
    check(book(9, function(p)
        return { foot = { { left(p + 29 .. " On page " .. inLetters(p) .. " the keeper says it of the toll") } } }
    end), nothing)
end)

TestRunner:test("who speaks in a play, at a page's first row or its last", function()
    -- a name a line, the words under it; MILLER begins four of the pages and ends one
    local who = { "MILLER", "SELMA", "Porter", "MILLER", "PORTER", "SELMA", "MILLER", "OLD FERRYMAN", "MILLER" }
    local function play(p)
        local rows = {}
        for r = 1, 9 do
            rows[2 * r - 1] = who[(p * 5 + r) % 9 + 1]
            rows[2 * r] = "Words " .. inLetters(r) .. " of page " .. inLetters(p) .. ", said aloud"
        end
        rows[1] = (p == 3 or p == 5 or p == 6 or p == 8) and "MILLER" or rows[1]
        return rows
    end
    local tops, names = 0, 0
    for p = 1, 12 do
        for r, text in ipairs(play(p)) do
            if text == "MILLER" then
                names = names + 1
                if r == 1 then tops = tops + 1 end
            end
        end
    end
    TestRunner:assertTrue(tops >= 4 and names > 20, "the play is what it says: " .. tops .. ", " .. names)
    check(book(12, function(p) return { text = play(p), foot = { { middle(tostring(p)) } } } end), tostring)
    check(book(12, function(p) return { text = play(p) } end), nothing, "without page numbers")
    check(book(12, function(p) return { top = { { left("A PLAY"), right(tostring(p)) } }, text = play(p) } end),
        function(p) return "A PLAY / " .. p end, "its running title goes")
end)

TestRunner:test("a word that stands in every second row of a list", function()
    check(book(9, function(p)
        local rows = {}
        for r = 1, 10 do rows[2 * r - 1], rows[2 * r] = "Paid", "The toll of day " .. inLetters(p * 10 + r) end
        return { text = rows }
    end), nothing)
end)

TestRunner:test("what is seen once, on one page alone or on a file of two", function()
    check(book(9, function(p) return p == 4 and { top = { { middle("THE FERRY BOOK") } } } or {} end), nothing)
    check(book(2, function(p) return { top = { { middle("THE FERRY BOOK") } }, foot = { { middle(tostring(p)) } } } end), nothing)
    check(book(1, function() return { foot = { { middle("1") } } } end), nothing)
end)

TestRunner:test("the text's own rows, whatever stands over them", function()
    -- the first row of each page begins alike, and one word is the same on all
    check(book(9, function(p)
        return { top = { { left("THE FERRY BOOK"), right(tostring(p)) } }, text = { "The keeper " .. inLetters(p), "said nothing", "of " .. inLetters(p) } }
    end), function(p) return "THE FERRY BOOK / " .. p end)
end)

-- How it is asked -----------------------------------------------------------------------------

TestRunner:test("a page is told by the four before it and the four after, twice as far for a title seen once", function()
    local plain = book(30, function(p) return { top = { { left(p .. " THE FERRY BOOK") } } } end)
    outOf(plain, 15)
    TestRunner:assertEqual(plain.asked.most, 4)
    local once = book(30, function(p)
        return { top = { { p == 15 and right("A FROST " .. p) or left(p .. " THE FERRY BOOK") } } }
    end)
    TestRunner:assertEqual(outOf(once, 15), "A FROST 15")
    TestRunner:assertEqual(once.asked.most, 8)
end)

TestRunner:test("lines without a word, a word without its place: nothing breaks", function()
    local b = book(6, function(p) return { foot = { { middle(tostring(p)) } } } end)
    for p = 1, 6 do
        table.insert(b.pages[p], 1, {})
        table.insert(b.pages[p], { { word = "lost" }, "no word" })
        table.insert(b.pages[p], { { x0 = 40, x1 = 60, y0 = 1, y1 = 11 } })
        table.insert(b.pages[p], { { word = "\226\128\162", x0 = 100, x1 = 105, y0 = 5, y1 = 15 } })
    end
    check(b, tostring, "an ornament over the text is no row of its own")
    TestRunner:assertEqual(#PageHeads.look({}).top, 0)
end)

return TestRunner:summary()
