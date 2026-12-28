-- The lines and words of a page read from a picture of it (B1038,
-- koassistant/ui/page_words.lua), on invented pages of print drawn here: what a word
-- is in both directions, what a finger is on, how a pick is cut out and what in it is
-- somebody else's, a frame drawn by hand brought to whole words, the lines around a
-- word, a formula, all from one word to another, paragraphs, columns, and what is no print;
-- where some words begin and end, and all of them as KOReader keeps a page's words; which
-- words of a page a text has that goes on on the next one. How well it reads real pages is
-- measured elsewhere (docs/vision_plan.md 16, 19.4).
-- Pure. No API calls, no screen.

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

local TestRunner = require("test_runner"):new()
local PageWords = require("koassistant.ui.page_words")
local PrintPage = require("print_page")

print("\n=== The words of a page (page_words.lua) ===")

-- What was drawn, by name: `name(word)` gives "2.3" for the third word of the second
-- line drawn (of an Arabic line too: as it is read)
local function naming(rows)
    local function name(w)
        local best, most = "?", 0
        for i, row in ipairs(rows) do
            for k, box in ipairs(row) do
                local wide = math.min(w.r, box.r) - math.max(w.l, box.l) + 1
                local high = math.min(w.b, box.b) - math.max(w.t, box.t) + 1
                if wide > 0 and high > 0 and wide * high > most then best, most = i .. "." .. k, wide * high end
            end
        end
        return best
    end
    local function names(words)
        local list = {}
        for i, w in ipairs(words) do list[i] = name(w) end
        return table.concat(list, " ")
    end
    return name, names
end

local function box(b) return b.l .. "," .. b.t .. " " .. b.r .. "," .. b.b end
-- A frame of the page as pixels of the picture, its sides the first and last in it
local function px(page, f)
    local function at(v, whole) return math.floor(v * whole + 0.5) end
    return at(f.x0, page.w) .. "," .. at(f.y0, page.h) .. " " .. (at(f.x1, page.w) - 1) .. "," .. (at(f.y1, page.h) - 1)
end
local function frame(page, l, t, r, b) return { x0 = l / page.w, y0 = t / page.h, x1 = (r + 1) / page.w, y1 = (b + 1) / page.h } end
local function middle(page, b) return (b.l + b.r) / 2 / page.w, (b.t + b.b) / 2 / page.h end

-- Two paragraphs of a book: lines 1 to 4 and 5 to 7
local function book()
    local page = PrintPage.new(420, 260)
    local rows = page:paragraph(20, 30, { { 3, 5, 2, 7, 4, 6 }, { 4, 6, 3, 5, 2, 8, 3 }, { 5, 2, 7, 3, 6, 4, 4 }, { 6, 3, 4 } }, { indent = 24 })
    for _idx, row in ipairs(page:paragraph(20, 142, { { 5, 3, 6, 2, 4, 6 }, { 2, 7, 4, 3, 6, 5, 4 }, { 3, 5, 4 } }, { indent = 24 })) do
        rows[#rows + 1] = row
    end
    return page, rows
end
-- The same in Arabic: lines 1 to 3 and 4 to 5
local function arabic()
    local page = PrintPage.new(420, 200)
    return page, {
        page:arabic(376, 30, { { 26, 14 }, { 30 }, { 2, 24 }, { 40 }, { 20, 18 }, { 34 } }),
        page:arabic(400, 60, { { 34 }, { 2, 24 }, { 22, 2 }, { 36 }, { 28 }, { 18, 20 }, { 30 } }),
        page:arabic(400, 90, { { 24 }, { 38 }, { 2, 30 }, { 26, 14 } }),
        page:arabic(376, 120, { { 26, 14 }, { 36 }, { 2, 24 }, { 40 }, { 20, 18 }, { 34 } }),
        page:arabic(400, 150, { { 34 }, { 40 }, { 2, 24 } }),
    }
end

--------------------------------------------------------------------------------
print("\n  [lines and words]")

TestRunner:test("every word of a page stands whole and alone, in its line", function()
    local drawn, rows = book()
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines, 7)
    for i, line in ipairs(page.lines) do
        TestRunner:assertEqual(#line.words, #rows[i], "line " .. i)
        TestRunner:assertFalse(line.rtl)
        for k, w in ipairs(line.words) do
            TestRunner:assertEqual(box(w), box(rows[i][k]), i .. "." .. k)
            TestRunner:assertTrue(w.line == line and w.at == k)
        end
    end
end)

TestRunner:test("Arabic too: its gaps inside a word are no spaces, an alef alone is no word", function()
    local drawn, rows = arabic()
    local name = naming(rows)
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines, 5)
    for i, line in ipairs(page.lines) do
        TestRunner:assertTrue(line.rtl, "read from the right, by its letters alone")
        TestRunner:assertEqual(#line.words, #rows[i], "line " .. i)
        for k, w in ipairs(line.words) do
            TestRunner:assertEqual(name(w), i .. "." .. (#rows[i] + 1 - k))
            TestRunner:assertEqual(box(w), box(rows[i][#rows[i] + 1 - k]))
        end
    end
end)

-- Which words a line that was read has, against those of a line of real letter shapes:
-- "ok" for each that stands whole and alone (a dot more or less is nothing), as they are
-- drawn
local function against(line, row)
    local out = {}
    for i, want in ipairs(row) do
        local found, close = 0, false
        for _idx, w in ipairs(line and line.words or {}) do
            if math.min(w.r, want.r) - math.max(w.l, want.l) >= 3 then
                found = found + 1
                close = math.abs(w.l - want.l) <= 3 and math.abs(w.r - want.r) <= 3
            end
        end
        out[i] = found == 1 and close and "ok" or found == 1 and "joined" or found .. " parts"
    end
    return table.concat(out, " ")
end
local function allOk(row) return (("ok "):rep(#row):sub(1, -2)) end

TestRunner:test("Arabic set tightly: its letters say where a word ends, where a gap's width does not", function()
    local drawn, rows = PrintPage.new(560, 280), {}
    for i, name in ipairs({ "one", "two", "three", "four" }) do rows[i] = drawn:printed(name, 540, i * 56) end
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines, 4)
    for i, line in ipairs(page.lines) do
        TestRunner:assertTrue(line.rtl, "line " .. i .. " is read from the right")
        TestRunner:assertEqual(against(line, rows[i]), allOk(rows[i]), "line " .. i)
    end
    -- (and no width would do: inside words there is white as wide as between them)
    local inside, space = 0, 99
    for _idx, row in ipairs(rows) do
        for k, w in ipairs(row) do
            if k > 1 then space = math.min(space, row[k - 1].l - w.r - 1) end
            local white = 0
            for x = w.l, w.r do
                local ink = false
                for y = w.t, w.b do ink = ink or drawn.at(x, y) > 0 end
                white = ink and 0 or white + 1
                inside = math.max(inside, white)
            end
        end
    end
    TestRunner:assertTrue(inside >= space, "inside a word " .. inside .. ", between two " .. space)
end)

TestRunner:test("in a list of contents the dots are no letters: the words and the number stand alone", function()
    local drawn = PrintPage.new(560, 220)
    drawn:printed("one", 540, 50)
    drawn:printed("two", 540, 106)
    local row = drawn:printed("contents", 540, 162)
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(against(page.lines[3], row), "ok ok ok")
    TestRunner:assertTrue(page.lines[3].rtl)
end)

TestRunner:test("each line is read its own way, whatever the page: English among Arabic, Arabic among English", function()
    local drawn = PrintPage.new(560, 220)
    drawn:printed("one", 540, 50)
    local english = drawn:printed("english", 40, 106)
    drawn:printed("two", 540, 162)
    local page = PageWords.read(drawn)
    TestRunner:assertTrue(page.lines[1].rtl and page.lines[3].rtl)
    TestRunner:assertFalse(page.lines[2].rtl, "from the left")
    TestRunner:assertEqual(against(page.lines[2], english), "ok ok ok")

    -- one line of it in a book that is in English
    drawn = PrintPage.new(560, 330)
    drawn:paragraph(20, 30, { { 3, 5, 2, 7, 4, 6 }, { 4, 6, 3, 5, 2, 8, 3 }, { 5, 2, 7, 3, 6, 4, 4 } })
    local arabic_row = drawn:printed("three", 500, 150)
    drawn:paragraph(20, 190, { { 5, 3, 6, 2, 4, 6 }, { 2, 7, 4, 3, 6, 5, 4 }, { 3, 5, 4 } })
    page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines, 7)
    for i, line in ipairs(page.lines) do TestRunner:assertEqual(line.rtl, i == 4, "line " .. i) end
    TestRunner:assertEqual(against(page.lines[4], arabic_row), allOk(arabic_row))
end)

TestRunner:test("a word that stands whole over the tail of the one before it is still a word", function()
    local drawn = PrintPage.new(420, 200)
    local rows = drawn:paragraph(20, 30, { { 3, 5, 2, 7 }, { 4, 6, 1, 5 }, { 5, 2, 7, 3 } }, { space = 13 })
    local first, second = rows[2][2], rows[2][3]
    -- the tail of the second word runs on under the third one, a letter
    drawn:fill(first.r - 1, 68, first.r, 77):fill(first.r - 1, 76, second.r + 3, 77)
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines[2].words, 4)
    local w = page.lines[2].words[3]
    TestRunner:assertTrue(w.l == second.l and w.r == second.r and w.t <= second.t + 1 and w.b == second.b, box(w))
end)

TestRunner:test("a comma and the dots go with their word", function()
    local drawn, rows = book()
    local w = rows[4][3]
    drawn:fill(w.r + 3, w.b - 2, w.r + 4, w.b + 3)              -- a comma behind a line's last word
    drawn:fill(rows[2][5].l + 2, 53, rows[2][5].l + 3, 54)      -- a dot over a letter
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines[4].words, #rows[4])
    TestRunner:assertEqual(page.lines[4].words[3].r, w.r + 4)
    TestRunner:assertEqual(#page.lines[2].words, #rows[2])
    TestRunner:assertEqual(page.lines[2].words[5].t, 53)
end)

TestRunner:test("letters too small for their spaces are not read, and how high they are is said", function()
    local drawn = PrintPage.new(300, 200)
    -- letters of 6 pixels
    for y = 20, 160, 14 do
        for x = 20, 270, 4 do if x % 5 > 0 then drawn:fill(x, y, x + 1, y + 5) end end
    end
    local page, letter = PageWords.read(drawn, { least = PageWords.LEAST })
    TestRunner:assertEqual(tostring(page) .. " " .. letter, "nil 6")
    TestRunner:assertTrue(PageWords.read(drawn) ~= nil, "without the least height they are")
    -- the same print drawn twice as large is read
    page = PageWords.read((book()), { least = PageWords.LEAST })
    TestRunner:assertTrue(page ~= nil)
end)

TestRunner:test("a page with no print has no words, and nothing fails on it", function()
    for _idx, drawn in ipairs({ PrintPage.new(200, 200), PrintPage.new(200, 200):fill(20, 20, 180, 180), PrintPage.new(200, 200):border(20, 20, 180, 180) }) do
        local page = PageWords.read(drawn, { least = PageWords.LEAST })
        TestRunner:assertEqual(#page.lines, 0)
        TestRunner:assertEqual(PageWords.at(page, 0.5, 0.5), nil)
        local pick, words = PageWords.fit(page, { x0 = 0.2, y0 = 0.2, x1 = 0.6, y1 = 0.6 })
        TestRunner:assertEqual(#words, 0)
        TestRunner:assertEqual(px(page, pick.frame), "40,40 119,119", "a frame stays as it was drawn")
    end
end)

TestRunner:test("two columns are two texts", function()
    local drawn = PrintPage.new(420, 340)
    local lines = {}
    for i = 1, 10 do lines[i] = i % 2 == 1 and { 4, 6, 3, 2 } or { 3, 2, 5, 5 } end
    local left = drawn:paragraph(20, 30, lines)
    local right = drawn:paragraph(230, 30, lines)
    local rows = {}
    for i = 1, 10 do rows[i], rows[10 + i] = left[i], right[i] end
    local _name, names = naming(rows)
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines, 20)
    local word = PageWords.at(page, middle(drawn, right[4][2]))
    TestRunner:assertEqual(names(word.line.words), "14.1 14.2 14.3 14.4")
    TestRunner:assertEqual(names(word.line.next.words), "15.1 15.2 15.3 15.4", "and the line under it is its own column's")
end)

TestRunner:test("a heading set wide is words, not letters", function()
    local drawn, rows = book()
    -- one letter, a gap, one letter ..., and wider ones between its words
    local x, heading = 60, {}
    for _idx, n in ipairs({ 4, 3, 6 }) do
        local from = x
        for _i = 1, n do
            drawn:word(x, 200 + 28, 1, 1, 1)
            x = x + 6 + 7
        end
        heading[#heading + 1] = { l = from, t = 228, r = x - 8, b = 239 }
        x = x + 14
    end
    rows[#rows + 1] = heading
    local _name, names = naming(rows)
    local page = PageWords.read(drawn)
    local line = page.lines[#page.lines]
    TestRunner:assertEqual(names(line.words), "8.1 8.2 8.3")
end)

--------------------------------------------------------------------------------
print("\n  [what a finger is on]")

TestRunner:test("the word under it, or the nearest one within a fingertip", function()
    local drawn, rows = book()
    local name = naming(rows)
    local page = PageWords.read(drawn)
    local function at(x, y, reach)
        local w = PageWords.at(page, x / drawn.w, y / drawn.h, reach)
        return w and name(w) or "none"
    end
    TestRunner:assertEqual(at(80, 64), "2.2")
    TestRunner:assertEqual(at(105, 64), "2.2", "in the space behind it: the nearer one")
    TestRunner:assertEqual(at(109, 64), "2.3")
    TestRunner:assertEqual(at(80, 76), "2.2", "between two lines: the nearer one")
    TestRunner:assertEqual(at(80, 80), "3.2")
    local last = rows[4][3]
    TestRunner:assertEqual(at(last.r + 10, 120), "4.3", "a little beside a line's end")
    TestRunner:assertEqual(at(last.r + 30, 120), "none", "in the white behind it")
    TestRunner:assertEqual(at(last.r + 30, 120, 6), "4.3", "where a finger on its way is still about that line")
    TestRunner:assertEqual(at(200, 5), "none")
    TestRunner:assertEqual(at(200, 255), "none")
end)

-- Two lines, and under them a dark square with white rings in it, each around a dark bit
-- the size of a letter
local function withPhotograph()
    local drawn = PrintPage.new(420, 300)
    local rows = drawn:paragraph(20, 20, { { 4, 6, 3, 5, 2, 8, 3 }, { 5, 2, 7, 3, 6, 4, 4 } })
    drawn:fill(100, 100, 340, 280)
    for x = 160, 260, 12 do drawn:fill(x, 180, x + 9, 197, 0):fill(x + 2, 183, x + 7, 194) end
    return drawn, rows
end

TestRunner:test("print on a photograph is a bit of the picture, no word", function()
    local drawn, rows = withPhotograph()
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines, 3, "it looks like a line of letters")
    TestRunner:assertEqual(PageWords.at(page, 200 / drawn.w, 188 / drawn.h), nil)
    local _pick, words = PageWords.fit(page, frame(drawn, 150, 170, 280, 210))
    TestRunner:assertEqual(#words, 0, "a frame there goes to no word either")
    TestRunner:assertTrue(PageWords.at(page, middle(drawn, rows[1][2])) ~= nil)
end)

TestRunner:test("a word of a sentence is told from a label, a heading and a number in a table", function()
    local drawn, rows = book()
    local table_row = drawn:line(20, 236, { 2, 3, 2, 4, 2 }, { space = 50 })
    local page = PageWords.read(drawn)
    local function running(b) return PageWords.running(PageWords.at(page, middle(drawn, b))) end
    TestRunner:assertTrue(running(rows[2][3]))
    TestRunner:assertTrue(running(rows[1][2]), "the first line of a paragraph")
    TestRunner:assertFalse(running(table_row[3]), "its columns stand far apart")
    local alone = PrintPage.new(420, 100)
    local label = alone:line(150, 40, { 5, 4 })
    page = PageWords.read(alone)
    TestRunner:assertFalse(PageWords.running(PageWords.at(page, middle(alone, label[1]))))
end)

--------------------------------------------------------------------------------
print("\n  [paragraphs]")

TestRunner:test("a paragraph is all its lines: up to a short one, from one that begins further in", function()
    local drawn, rows = book()
    local _name, names = naming(rows)
    local page = PageWords.read(drawn)
    local first = "1.1 1.2 1.3 1.4 1.5 1.6 2.1 2.2 2.3 2.4 2.5 2.6 2.7 3.1 3.2 3.3 3.4 3.5 3.6 3.7 4.1 4.2 4.3"
    for _idx, row in ipairs({ 1, 3, 4 }) do
        TestRunner:assertEqual(names(PageWords.paragraph(page.lines[row])), first, "asked in line " .. row)
    end
    TestRunner:assertEqual(#PageWords.paragraph(page.lines[6]), 6 + 7 + 3)
end)

TestRunner:test("Arabic paragraphs begin further in from the right", function()
    local drawn, rows = arabic()
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#PageWords.paragraph(page.lines[2]), #rows[1] + #rows[2] + #rows[3])
    TestRunner:assertEqual(#PageWords.paragraph(page.lines[5]), #rows[4] + #rows[5])
end)

TestRunner:test("a wider space, larger letters and a rule each end a paragraph", function()
    local lines = { { 4, 6, 3, 5, 2, 8, 3 }, { 5, 2, 7, 3, 6, 4, 4 }, { 4, 6, 3, 5, 2, 8, 3 } }
    local drawn = PrintPage.new(420, 420)
    drawn:line(90, 20, { 4, 5 }, { size = 2 })          -- a heading
    drawn:paragraph(20, 80, lines)
    drawn:paragraph(20, 180, lines)                      -- after a wider space
    drawn:fill(20, 264, 150, 265)                        -- a rule, and a note under it
    drawn:paragraph(20, 276, lines)
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines, 10)
    local begins = {}
    for i, line in ipairs(page.lines) do if line.first then begins[#begins + 1] = i end end
    TestRunner:assertEqual(table.concat(begins, " "), "1 2 5 8")
end)

TestRunner:test("a line of tall letters is no larger type: its paragraph goes on, to a last word on a line of its own", function()
    local drawn = PrintPage.new(420, 200)
    drawn:paragraph(20, 30, { { 4, 6, 3, 5, 2, 8, 3 }, { 5, 2, 7, 3, 6, 4, 4 } })
    local x = 20
    for _idx, n in ipairs({ 5, 4, 7, 3, 6, 2, 5 }) do    -- ("hill", "bell")
        for _i = 1, n do
            drawn:word(x, 86, 1, 1, 3)
            x = x + PrintPage.LETTER
        end
        x = x + PrintPage.SPACE
    end
    drawn:line(20, 114, { 3 })
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines, 4)
    TestRunner:assertTrue(page.lines[3].letter > 1.45 * page.lines[4].letter, "the usual letter of the two is another")
    TestRunner:assertEqual(#PageWords.paragraph(page.lines[1]), 7 + 7 + 7 + 1)
end)

TestRunner:test("a few lines far apart are no paragraph, though every space on the page is that wide", function()
    local drawn = PrintPage.new(300, 420)
    for _idx, y in ipairs({ 20, 150, 280 }) do drawn:line(100, y, { 4, 3 }) end
    for _idx, line in ipairs(PageWords.read(drawn).lines) do TestRunner:assertTrue(line.first) end
end)

--------------------------------------------------------------------------------
print("\n  [how a pick is cut out]")

TestRunner:test("a word with a little paper around it; what reaches in from beside it is named", function()
    local drawn, rows = book()
    local page = PageWords.read(drawn)
    local word = PageWords.at(page, middle(drawn, rows[2][4]))
    local pick = PageWords.part(page, { word })
    local b, f = rows[2][4], pick.frame
    for _idx, room in ipairs({ b.l - f.x0 * drawn.w, b.t - f.y0 * drawn.h, f.x1 * drawn.w - b.r - 1, f.y1 * drawn.h - b.b - 1 }) do
        TestRunner:assertTrue(room >= 3 and room <= 8, px(drawn, f) .. " around " .. box(b))
    end
    TestRunner:assertEqual(#pick.boxes, 1)
    TestRunner:assertEqual(px(drawn, pick.boxes[1]), box(b))
    -- nothing of the word itself is ever out
    for _idx, out in ipairs(pick.out) do
        TestRunner:assertTrue(out.x1 <= pick.boxes[1].x0 or out.x0 >= pick.boxes[1].x1 or out.y1 <= pick.boxes[1].y0 or out.y0 >= pick.boxes[1].y1,
            px(drawn, out))
    end
end)

TestRunner:test("a passage has one frame and a box for each line; the words beside it in its lines are out", function()
    local drawn, rows = book()
    local _name, names = naming(rows)
    local page = PageWords.read(drawn)
    local a, b = PageWords.at(page, middle(drawn, rows[2][5])), PageWords.at(page, middle(drawn, rows[3][2]))
    local words = PageWords.between(page, a, b)
    TestRunner:assertEqual(names(words), "2.5 2.6 2.7 3.1 3.2")
    local pick = PageWords.part(page, words)
    TestRunner:assertEqual(#pick.boxes, 2)
    -- what is out covers the other words of the two lines
    local function isOut(w)
        local x, y = (w.l + w.r) / 2 / drawn.w, (w.t + w.b) / 2 / drawn.h
        for _idx, out in ipairs(pick.out) do if x > out.x0 and x < out.x1 and y > out.y0 and y < out.y1 then return true end end
        return false
    end
    for _idx, at in ipairs({ { 2, 1 }, { 2, 4 }, { 3, 3 }, { 3, 7 } }) do TestRunner:assertTrue(isOut(rows[at[1]][at[2]]), at[1] .. "." .. at[2]) end
    for _idx, at in ipairs({ { 2, 5 }, { 2, 7 }, { 3, 1 }, { 3, 2 } }) do TestRunner:assertFalse(isOut(rows[at[1]][at[2]]), at[1] .. "." .. at[2]) end
end)

TestRunner:test("a frame drawn by hand goes to whole words: in when more than half of one is inside", function()
    local drawn, rows = book()
    local _name, names = naming(rows)
    local page = PageWords.read(drawn)
    local a, c = rows[2][2], rows[2][4]
    -- from a third of the way into 2.2 to a third of the way into 2.4
    local pick, words = PageWords.fit(page, frame(drawn, a.l + 15, a.t + 1, c.l + 12, a.b - 2))
    TestRunner:assertEqual(names(words), "2.2 2.3")
    TestRunner:assertFalse(pick.drawn)
    local f = pick.frame
    TestRunner:assertTrue(f.x0 * drawn.w < a.l and f.x0 * drawn.w > a.l - 8, "its side stands before the word: " .. px(drawn, f))
    TestRunner:assertTrue(f.x1 * drawn.w > rows[2][3].r and f.x1 * drawn.w <= c.l + 3, px(drawn, f))
    -- over two lines, not all of their height
    pick, words = PageWords.fit(page, frame(drawn, rows[2][1].l, 60, rows[2][3].r, 95))
    TestRunner:assertEqual(names(words), "2.1 2.2 2.3 3.1 3.2 3.3")
    TestRunner:assertEqual(#pick.boxes, 2)
    -- a stroke inside one long word is about that word
    local long = rows[2][6]
    _name, words = PageWords.fit(page, frame(drawn, long.l + 10, long.t + 4, long.l + 25, long.t + 9))
    TestRunner:assertEqual(names(words), "2.6")
    -- in the white under the text there is nothing to go to
    pick, words = PageWords.fit(page, frame(drawn, 250, 215, 350, 250))
    TestRunner:assertEqual(#words, 0)
    TestRunner:assertEqual(px(drawn, pick.frame), "250,215 350,250")
end)

TestRunner:test("a tall sign that no line holds whole is whole in a frame drawn around it", function()
    local drawn = PrintPage.new(420, 220)
    drawn:paragraph(20, 20, { { 4, 6, 3, 5, 2, 8, 3 }, { 5, 2, 7, 3, 6, 4, 4 } })
    drawn:fill(120, 90, 125, 170)                       -- a bracket over three lines
    drawn:line(134, 124, { 3, 2 })
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.loose, 1)
    local pick, words = PageWords.fit(page, frame(drawn, 114, 84, 190, 166))
    TestRunner:assertTrue(#words >= 1, #words)
    TestRunner:assertTrue(pick.frame.y0 * drawn.h < 90 and pick.frame.y1 * drawn.h > 170 and pick.frame.y1 * drawn.h < 185, px(drawn, pick.frame))
end)

TestRunner:test("where something drawn stands the frame stays as it was drawn", function()
    local drawn = PrintPage.new(420, 300)
    local above = drawn:paragraph(20, 20, { { 4, 6, 3, 5, 2, 8, 3 }, { 5, 2, 7, 3, 6, 4, 4 } })
    drawn:border(100, 100, 300, 200)                    -- a plot
    local label = drawn:line(170, 212, { 3, 4 })        -- the name of its axis
    drawn:paragraph(20, 250, { { 4, 6, 3, 5, 2, 8, 3 } })
    local _name, names = naming({ above[1], above[2], label })
    local page = PageWords.read(drawn)
    local pick, words = PageWords.fit(page, frame(drawn, 90, 90, 312, 229))
    TestRunner:assertEqual(names(words), "3.1 3.2", "the label is in it")
    TestRunner:assertTrue(pick.drawn, "and it is no mere words")
    local f = pick.frame
    TestRunner:assertTrue(f.x0 * drawn.w <= 90.01 and f.x1 * drawn.w >= 312 and f.y0 * drawn.h <= 90.01, "the plot is whole: " .. px(drawn, f))
    TestRunner:assertTrue(f.y1 * drawn.h > label[1].b and f.y1 * drawn.h < 240, "and closes in under the label")
    -- a part of the plot alone
    pick, words = PageWords.fit(page, frame(drawn, 90, 120, 160, 180))
    TestRunner:assertEqual(#words .. " " .. tostring(pick.drawn) .. " " .. px(drawn, pick.frame), "0 true 90,120 160,180")
end)

--------------------------------------------------------------------------------
print("\n  [the lines around a word]")

TestRunner:test("so many above and below in its paragraph, with a frame around the word", function()
    local drawn, rows = book()
    local name = naming(rows)
    local page = PageWords.read(drawn)
    local word = PageWords.at(page, middle(drawn, rows[3][3]))
    TestRunner:assertEqual(name(word), "3.3")
    local lines = PageWords.around(page, { word }, 1, 1)
    TestRunner:assertEqual(#lines.boxes, 3)
    TestRunner:assertEqual(#lines.mark, 1)
    local m, b = lines.mark[1], rows[3][3]
    TestRunner:assertTrue(m.x0 * drawn.w < b.l and m.x1 * drawn.w > b.r and m.y0 * drawn.h < b.t and m.y1 * drawn.h > b.b, "the mark stands around it")
    TestRunner:assertTrue(m.x0 * drawn.w > rows[3][2].r and m.x1 * drawn.w < rows[3][4].l, "and touches neither neighbour")
    TestRunner:assertEqual(#PageWords.around(page, { word }, 2, 2).boxes, 4, "no further than the paragraph")
    TestRunner:assertEqual(#PageWords.around(page, { word }, 0, 0).boxes, 1, "its own line")
    -- nothing after the word: spoiler protection
    lines = PageWords.around(page, { word }, 1, nil)
    TestRunner:assertEqual(#lines.boxes, 2)
    TestRunner:assertEqual(px(drawn, lines.boxes[2]):match(" (%d+),"), tostring(b.r), "its line ends with it")
    -- and what stands behind it in that line, under the longer one above, is out
    for k = 4, 6 do
        local x, y, seen = (rows[3][k].l + rows[3][k].r) / 2 / drawn.w, (b.t + b.b) / 2 / drawn.h, false
        for _idx, out in ipairs(lines.out) do seen = seen or out.x0 < x and out.x1 > x and out.y0 < y and out.y1 > y end
        TestRunner:assertTrue(seen, "3." .. k)
    end
end)

TestRunner:test("a passage has a frame for each of its lines; what is alone, or in two paragraphs, has none", function()
    local drawn, rows = book()
    local page = PageWords.read(drawn)
    local function word(i, k) return PageWords.at(page, middle(drawn, rows[i][k])) end
    local words = PageWords.between(page, word(2, 5), word(3, 2))
    TestRunner:assertEqual(#PageWords.around(page, words, 1, 1).mark, 2)
    TestRunner:assertEqual(PageWords.around(page, PageWords.paragraph(word(2, 1).line), 2, 2), nil, "a whole paragraph")
    TestRunner:assertEqual(PageWords.around(page, PageWords.between(page, word(3, 2), word(5, 2)), 1, 1), nil, "over a paragraph's end")
    local alone = PrintPage.new(420, 100)
    local label = alone:line(150, 40, { 5 })
    page = PageWords.read(alone)
    TestRunner:assertEqual(PageWords.around(page, { PageWords.at(page, middle(alone, label[1])) }, 2, 2), nil, "one word alone")
end)

--------------------------------------------------------------------------------
print("\n  [a formula]")

-- Text; a formula that stands by itself, a fraction with its number; text. The rows
-- are the lines of text, then the formula's own: before the "=", over the bar, under it
local function withFormula(sign)
    local page = PrintPage.new(420, 330)
    local rows = page:paragraph(20, 30, { { 3, 5, 2, 7, 4, 6 }, { 4, 6, 3, 5, 2, 8, 3 }, { 5, 2, 7, 3, 6, 4, 4 }, { 6, 3, 4 } }, { indent = 24 })
    for _idx, row in ipairs(page:paragraph(20, 220, { { 2, 7, 4, 3, 6, 5, 4 }, { 5, 3, 6, 2, 4, 6 }, { 3, 5, 4 } })) do rows[#rows + 1] = row end
    rows[8], rows[9], rows[10] = page:line(120, 163, { 2 }), page:line(174, 148, { 3, 2 }), page:line(186, 176, { 3 })
    if sign ~= false then page:equals(144, 163) end
    page:fill(168, 169, 228, 170)                       -- the bar
    page:line(294, 163, { 1 })                          -- its number, at the end of the line
    return page, rows
end

TestRunner:test("what stands by itself and has an \"=\" is taken whole, from any of its parts", function()
    local drawn, rows = withFormula()
    local page = PageWords.read(drawn)
    for _idx, at in ipairs({ { 8, 1 }, { 9, 1 }, { 9, 2 }, { 10, 1 } }) do
        local pick, words = PageWords.formula(page, middle(drawn, rows[at[1]][at[2]]))
        TestRunner:assertTrue(pick ~= nil, at[1] .. "." .. at[2])
        TestRunner:assertTrue(#words >= 3, #words)
        local f = pick.frame
        TestRunner:assertTrue(f.x0 * drawn.w < 120 and f.x0 * drawn.w > 108 and f.x1 * drawn.w > 228 and f.x1 * drawn.w < 242, "its sides: " .. px(drawn, f))
        TestRunner:assertTrue(f.y0 * drawn.h < rows[9][2].t and f.y0 * drawn.h > rows[4][1].b and f.y1 * drawn.h > rows[10][1].b
            and f.y1 * drawn.h < rows[5][1].t, "top and foot: " .. px(drawn, f))
        TestRunner:assertEqual(#pick.boxes, 1, "one frame around all of it")
        TestRunner:assertEqual(#pick.out, 0)
    end
end)

TestRunner:test("without that sign it is words; and an \"=\" in a sentence makes no formula of it", function()
    local drawn, rows = withFormula(false)
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(PageWords.formula(page, middle(drawn, rows[9][1])), nil)
    TestRunner:assertEqual(PageWords.formula(page, middle(drawn, rows[2][3])), nil)
    drawn = PrintPage.new(420, 120)
    local before = drawn:line(20, 40, { 4, 6, 3, 5 })
    drawn:equals(before[4].r + 9, 40)
    drawn:line(before[4].r + 27, 40, { 2, 5, 3, 4 })
    drawn:line(20, 68, { 5, 2, 7, 3, 6, 4, 4 })
    page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.signs, 1, "the sign is seen")
    TestRunner:assertEqual(PageWords.formula(page, middle(drawn, before[4])), nil)
end)

-- Lines of text as wide as a column (16 to 400), and what `between` draws under the third
local function inColumn(between)
    local page = PrintPage.new(420, 330)
    local full = { { 6, 5, 7, 4, 6, 5, 5, 5 }, { 5, 7, 4, 6, 6, 5, 5, 5 }, { 7, 5, 5, 6, 4, 6, 5, 5 } }
    local rows = page:paragraph(16, 30, full)
    for _idx, row in ipairs(page:paragraph(16, 230, full)) do rows[#rows + 1] = row end
    return page, rows, between(page)
end

TestRunner:test("a long one, of parts as wide as words, is known by its place: in from both edges, nothing beside it", function()
    local drawn, rows, parts = inColumn(function(page)
        local list = { page:line(70, 150, { 1, 5 })[1] }
        page:equals(134, 150)
        for i, w in ipairs(page:line(152, 150, { 4, 1, 4, 5, 1 })) do list[i + 1] = w end
        list[#list + 1] = page:line(368, 150, { 3 })[1]       -- its number, at the column's edge
        return list
    end)
    local page = PageWords.read(drawn)
    for i = 1, #parts - 1 do
        local pick, words = PageWords.formula(page, middle(drawn, parts[i]))
        TestRunner:assertTrue(pick ~= nil, "part " .. i)
        local f = pick.frame
        TestRunner:assertTrue(f.x0 * drawn.w < 70 and f.x0 * drawn.w > 60 and f.x1 * drawn.w > parts[#parts - 1].r and f.x1 * drawn.w < 340,
            "its sides, without the number: " .. px(drawn, f))
        TestRunner:assertEqual(#words, 8)
    end
    TestRunner:assertEqual(PageWords.formula(page, middle(drawn, parts[#parts])), nil, "the number alone is no formula")
    TestRunner:assertEqual(PageWords.formula(page, middle(drawn, rows[2][3])), nil)
end)

TestRunner:test("a line of text with an \"=\" in it stays text: at the column's edge, or with text beside it", function()
    local drawn, _rows, parts = inColumn(function(page)
        local list = page:line(16, 150, { 5, 4 })
        page:equals(list[2].r + 9, 150)
        for _idx, w in ipairs(page:line(list[2].r + 27, 150, { 4, 5, 3 })) do list[#list + 1] = w end
        return list
    end)
    local page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.signs, 1)
    for i = 1, #parts do TestRunner:assertEqual(PageWords.formula(page, middle(drawn, parts[i])), nil, "part " .. i) end
end)

TestRunner:test("each line of a derivation is one, and what stands apart in a line belongs together", function()
    local drawn, _rows, parts = inColumn(function(page)
        local list = {}
        for i = 0, 2 do
            list[#list + 1] = page:line(80, 130 + i * 34, { 2 })[1]
            page:equals(104, 130 + i * 34)
            page:line(122, 130 + i * 34, { 3, 1, 3 })
            list[#list + 1] = page:line(260, 130 + i * 34, { 2 })[1]     -- after a wide space
        end
        return list
    end)
    local page = PageWords.read(drawn)
    for i = 1, 6 do
        local pick = PageWords.formula(page, middle(drawn, parts[i]))
        TestRunner:assertTrue(pick ~= nil, "part " .. i)
        local f, row = pick.frame, parts[i]
        TestRunner:assertTrue(f.x0 * drawn.w < 80 and f.x1 * drawn.w > 274, "all of the line: " .. px(drawn, f))
        TestRunner:assertTrue(f.y0 * drawn.h > row.t - 12 and f.y1 * drawn.h < row.b + 14, "and no other: " .. px(drawn, f))
    end
end)

TestRunner:test("the signs: strokes too thin to be black, and a stroke right under something as wide", function()
    local function signs(draw)
        local page = PrintPage.new(420, 160)
        page:paragraph(16, 30, { { 6, 5, 7, 4, 6, 5 }, { 5, 7, 4, 6, 6, 5 } })
        draw(page)
        return #PageWords.read(page).signs
    end
    TestRunner:assertEqual(signs(function() end), 0)
    TestRunner:assertEqual(signs(function(page) page:equals(100, 110) end), 1)
    TestRunner:assertEqual(signs(function(page) page:equals(100, 110, 75) end), 1, "grey")
    TestRunner:assertEqual(signs(function(page) page:fill(100, 113, 109, 114, 75) end), 0, "one stroke is a dash")
    TestRunner:assertEqual(signs(function(page) page:atMost(100, 110) end), 1)
    TestRunner:assertEqual(signs(function(page)
        page:fill(100, 104, 101, 115):fill(108, 104, 109, 115):fill(100, 104, 109, 105):fill(99, 119, 110, 120)
    end), 1, "a fraction")
    -- the grey edge of something black is no stroke of its own
    TestRunner:assertEqual(signs(function(page)
        page:fill(100, 112, 109, 112, 75):fill(100, 113, 109, 114):fill(100, 118, 109, 118, 75):fill(100, 119, 109, 130)
    end), 0)
end)

TestRunner:test("small dark pictures on the page are no letters: its print is still read", function()
    local drawn = PrintPage.new(420, 420)
    local rows = drawn:paragraph(16, 30, { { 6, 5, 7, 4, 6, 5 }, { 5, 7, 4, 6, 6, 5 }, { 3, 4 } })
    for i = 0, 7 do for k = 0, 7 do drawn:fill(40 + i * 36, 120 + k * 36, 63 + i * 36, 143 + k * 36) end end
    local page = PageWords.read(drawn)
    TestRunner:assertTrue(page.letter >= 12 and page.letter <= 18, page.letter)
    TestRunner:assertEqual(box(PageWords.at(page, middle(drawn, rows[1][3]))), box(rows[1][3]))
end)

TestRunner:test("the lines over and under it say what its letters stand for: they go along, with its number", function()
    local drawn, rows = withFormula()
    local page = PageWords.read(drawn)
    local pick = PageWords.formula(page, middle(drawn, rows[9][1]))
    local function within(lines, b)
        local f, x, y = lines.frame, (b.l + b.r) / 2 / drawn.w, (b.t + b.b) / 2 / drawn.h
        if x < f.x0 or x > f.x1 or y < f.y0 or y > f.y1 then return false end
        for _idx, out in ipairs(lines.out) do if out.x0 < x and out.x1 > x and out.y0 < y and out.y1 > y then return false end end
        return true
    end
    local function shown(lines)
        local list = {}
        for i = 1, 7 do if within(lines, rows[i][1]) then list[#list + 1] = i end end
        return table.concat(list, " ") .. (within(lines, { l = 294, r = 299, t = 163, b = 174 }) and " and its number" or "")
    end
    local lines = PageWords.aroundFormula(page, pick.frame, 2, 2)
    TestRunner:assertEqual(shown(lines), "3 4 5 6 and its number")
    TestRunner:assertEqual(#lines.mark, 1)
    TestRunner:assertEqual(px(drawn, lines.mark[1]), px(drawn, pick.frame), "the box stands around the formula")
    -- nothing after it: spoiler protection
    TestRunner:assertEqual(shown(PageWords.aroundFormula(page, pick.frame, 2, nil)), "3 4 and its number")
    -- one with nothing around it
    drawn = PrintPage.new(420, 100)
    local alone = drawn:line(150, 40, { 2 })
    drawn:equals(174, 40)
    drawn:line(192, 40, { 3 })
    page = PageWords.read(drawn)
    pick = PageWords.formula(page, middle(drawn, alone[1]))
    TestRunner:assertTrue(pick ~= nil)
    TestRunner:assertEqual(PageWords.aroundFormula(page, pick.frame, 2, 2), nil)
end)

--------------------------------------------------------------------------------
print("\n  [from one word to another]")

TestRunner:test("as they are read, whichever was touched first", function()
    local drawn, rows = book()
    local _name, names = naming(rows)
    local page = PageWords.read(drawn)
    local function word(i, k) return PageWords.at(page, middle(drawn, rows[i][k])) end
    TestRunner:assertEqual(names(PageWords.between(page, word(2, 2), word(2, 4))), "2.2 2.3 2.4")
    TestRunner:assertEqual(names(PageWords.between(page, word(2, 4), word(2, 2))), "2.2 2.3 2.4")
    TestRunner:assertEqual(names(PageWords.between(page, word(2, 2), word(2, 2))), "2.2")
    local over = "3.6 3.7 4.1 4.2 4.3 5.1 5.2"
    TestRunner:assertEqual(names(PageWords.between(page, word(3, 6), word(5, 2))), over, "into the next paragraph")
    TestRunner:assertEqual(names(PageWords.between(page, word(5, 2), word(3, 6))), over)
end)

TestRunner:test("in Arabic a line goes on to its left, and the next one begins at the right", function()
    local drawn, rows = arabic()
    local name = naming(rows)
    local page = PageWords.read(drawn)
    local function word(i, k) return PageWords.at(page, middle(drawn, rows[i][k])) end
    local seen = {}
    for _idx, w in ipairs(PageWords.between(page, word(1, 5), word(2, 2))) do seen[name(w)] = true end
    for _idx, id in ipairs({ "1.5", "1.6", "2.1", "2.2" }) do TestRunner:assertTrue(seen[id], id) seen[id] = nil end
    TestRunner:assertEqual(next(seen), nil, "and nothing else")
end)

TestRunner:test("from one column to the other: what stands in the rectangle between the two", function()
    local drawn = PrintPage.new(420, 340)
    local lines = {}
    for i = 1, 10 do lines[i] = i % 2 == 1 and { 4, 6, 3, 2 } or { 3, 2, 5, 5 } end
    local left, right = drawn:paragraph(20, 30, lines), drawn:paragraph(230, 30, lines)
    local rows = {}
    for i = 1, 10 do rows[i], rows[10 + i] = left[i], right[i] end
    local _name, names = naming(rows)
    local page = PageWords.read(drawn)
    local a, b = PageWords.at(page, middle(drawn, left[3][3])), PageWords.at(page, middle(drawn, right[4][1]))
    TestRunner:assertEqual(names(PageWords.between(page, a, b)), "3.3 3.4 13.1 4.4 14.1")
end)

--------------------------------------------------------------------------------
print("\n  [what KOReader keeps of them]")

TestRunner:test("where some words begin and end: in the first and in the last, as they are read", function()
    -- which word each of the two places is in
    local function ends(page, name, words)
        local at = PageWords.ends(page, words)
        TestRunner:assertEqual(#at, 2)
        return name(assert(PageWords.at(page, at[1].x, at[1].y))) .. " to " .. name(assert(PageWords.at(page, at[2].x, at[2].y)))
    end
    local drawn, rows = book()
    local name = naming(rows)
    local page = PageWords.read(drawn)
    local function word(i, k) return PageWords.at(page, middle(drawn, rows[i][k])) end
    TestRunner:assertEqual(ends(page, name, { word(2, 3) }), "2.3 to 2.3", "one word")
    TestRunner:assertEqual(ends(page, name, page.lines[2].words), "2.1 to 2.7", "a line")
    TestRunner:assertEqual(ends(page, name, PageWords.between(page, word(2, 4), word(3, 2))), "2.4 to 3.2", "over the end of a line")
    TestRunner:assertEqual(ends(page, name, PageWords.paragraph(word(2, 3).line)), "1.1 to 4.3", "a paragraph")
    -- each stands on its letters, whatever hangs under them or rises over them
    local at = PageWords.ends(page, { word(2, 3) })[1]
    local b = rows[2][3]
    TestRunner:assertTrue(at.x * 420 > b.l and at.x * 420 < b.r and at.y * 260 > 58 and at.y * 260 < 70, at.x * 420 .. "," .. at.y * 260)

    -- read from the right: it begins at the right
    drawn, rows = arabic()
    name, page = naming(rows), PageWords.read(drawn)
    TestRunner:assertEqual(ends(page, name, page.lines[2].words), "2.1 to 2.7", "a line")
    TestRunner:assertEqual(ends(page, name, PageWords.between(page, word(1, 5), word(2, 2))), "1.5 to 2.2")
    TestRunner:assertEqual(ends(page, name, PageWords.between(page, word(2, 2), word(1, 5))), "1.5 to 2.2", "whichever was touched first")
end)

TestRunner:test("a page's words as KOReader keeps them: its lines, each word in them as high as its line", function()
    local drawn, rows = book()
    local page = PageWords.read(drawn)
    local lines = PageWords.boxes(page, 210, 130)     -- (the page is half as large as its picture)
    TestRunner:assertEqual(#lines, #rows)
    for i, line in ipairs(lines) do
        TestRunner:assertEqual(#line, #rows[i], "line " .. i)
        for k, w in ipairs(line) do
            TestRunner:assertEqual(w.x0 .. " " .. w.x1, rows[i][k].l / 2 .. " " .. (rows[i][k].r + 1) / 2, i .. "." .. k)
            TestRunner:assertEqual(w.y0 .. " " .. w.y1, line.y0 .. " " .. line.y1, "as high as the line")
        end
        TestRunner:assertTrue(line.x0 <= line[1].x0 and line.x1 >= line[#line].x1, "the line holds them")
    end
    -- from the left there too, where the print is read from the right: KOReader turns to it itself
    drawn, rows = arabic()
    lines = PageWords.boxes(PageWords.read(drawn), 420, 200)
    TestRunner:assertEqual(#lines, #rows)
    TestRunner:assertEqual(lines[3][1].x0, rows[3][#rows[3]].l)
    for i, line in ipairs(lines) do
        for k = 2, #line do TestRunner:assertTrue(line[k].x0 > line[k - 1].x1, i .. "." .. k) end
    end
    -- what is a bit of a photograph is no word, and a line of nothing else is no line
    drawn, rows = withPhotograph()
    page = PageWords.read(drawn)
    TestRunner:assertEqual(#page.lines .. " " .. #PageWords.boxes(page, 420, 300), "3 " .. #rows)
    TestRunner:assertEqual(#PageWords.boxes(PageWords.read(PrintPage.new(300, 200)), 300, 200), 0, "an empty page")
end)

--------------------------------------------------------------------------------
print("\n  [over the end of a page]")

local FULL = { { 3, 5, 2, 7, 4, 6 }, { 4, 6, 3, 5, 2, 7 }, { 5, 2, 7, 3, 6, 4 }, { 6, 4, 2, 5, 3, 7 } }
-- `n` lines of print as wide as each other, another one first on each page
local function full(n, first)
    local lines = {}
    for i = 1, n do lines[i] = FULL[(i + first) % #FULL + 1] end
    return lines
end
-- A page, read: `draw(page)` returns its rows. word(i, k) = the word drawn as "i.k"
local function pageOf(w, h, draw)
    local drawn = PrintPage.new(w, h)
    local rows = draw(drawn)
    local page = PageWords.read(drawn)
    local _name, names = naming(rows)
    return { page = page, names = names, rows = rows,
        word = function(i, k) return assert(PageWords.at(page, middle(drawn, rows[i][k])), i .. "." .. k) end }
end
-- What the text has on the page it begins on, and on the next one
local function over(first, from, second, to)
    return first.names(PageWords.overEnd(first.page, from, second.page))
        .. " | " .. second.names(PageWords.overEnd(second.page, to, first.page, true))
end
-- Every word of a row
local function all(row, i)
    local list = {}
    for k = 1, #row do list[k] = i .. "." .. k end
    return table.concat(list, " ")
end

TestRunner:test("from a word to the end of its page, and from the top of the next one to another: no title, no number, nothing in the margin", function()
    local function draw(title, first)
        return function(page)
            local rows = page:paragraph(20, 70, full(8, first))
            rows[9] = page:line(150, 24, title)
            rows[10] = page:line(140, 340, { 2 })
            rows[11] = page:line(372, 126, { 4 })
            return rows
        end
    end
    local one, two = pageOf(420, 380, draw({ 6, 4 }, 0)), pageOf(420, 380, draw({ 3, 5, 2 }, 1))
    TestRunner:assertEqual(over(one, one.word(7, 3), two, two.word(2, 2)),
        "7.3 7.4 7.5 7.6 " .. all(one.rows[8], 8) .. " | " .. all(two.rows[1], 1) .. " 2.1 2.2")
    -- one word on each side
    TestRunner:assertEqual(over(one, one.word(8, 6), two, two.word(1, 1)), "8.6 | 1.1")
    -- a finger on the title itself, or on the margin: then that is wanted
    TestRunner:assertEqual(over(one, one.word(8, 6), two, two.word(9, 2)), "8.6 | 9.1 9.2")
end)

TestRunner:test("print from the edge to the edge of both pages is all text", function()
    local function draw(first) return function(page) return page:paragraph(20, 24, full(12, first)) end end
    local one, two = pageOf(320, 360, draw(0)), pageOf(320, 360, draw(2))
    TestRunner:assertEqual(over(one, one.word(12, 2), two, two.word(1, 3)), "12.2 12.3 12.4 12.5 12.6 | 1.1 1.2 1.3")
end)

TestRunner:test("the notes under a stroke are no part of it; who begins in a note goes on in the next page's", function()
    -- `n` lines of text, a stroke under them, and `under` lines more, so large
    local function draw(n, first, under, size, stroke)
        return function(page)
            local rows = page:paragraph(40, 60, full(n, first), { size = 3, pitch = 84 })
            local y = 60 + n * 84
            stroke(page, y - 6)
            for i, row in ipairs(page:paragraph(40, y + 40, full(under, first), { size = size, pitch = size == 3 and 84 or 72 })) do rows[n + i] = row end
            return rows
        end
    end
    local function level(page, y) page:fill(40, y, 400, y + 2) end
    local one, two = pageOf(850, 940, draw(7, 0, 3, 2, level)), pageOf(850, 940, draw(7, 1, 3, 2, level))
    TestRunner:assertEqual(over(one, one.word(7, 5), two, two.word(1, 2)), "7.5 7.6 | 1.1 1.2")
    TestRunner:assertEqual(over(one, one.word(10, 5), two, two.word(8, 2)), "10.5 10.6 | 8.1 8.2", "from note to note")
    -- print as large as the text's is no note: the text goes on under the stroke
    one = pageOf(850, 940, draw(7, 0, 2, 3, level))
    TestRunner:assertEqual(one.names(PageWords.overEnd(one.page, one.word(7, 6), two.page)),
        "7.6 " .. all(one.rows[8], 8) .. " " .. all(one.rows[9], 9))
    -- on a page that lies aslant the stroke is as high as a letter, and still one
    one = pageOf(850, 940, draw(7, 0, 3, 2, function(page, y)
        for x = 40, 808 do page:fill(x, y + math.floor((x - 40) / 32), x, y + 2 + math.floor((x - 40) / 32)) end
    end))
    TestRunner:assertEqual(#one.page.rules .. " and " .. #one.page.lines, "1 and 10")
    TestRunner:assertEqual(one.names(PageWords.overEnd(one.page, one.word(7, 6), two.page)), "7.6")
end)

TestRunner:test("columns of prose are read one after the other, the halves of a verse row by row", function()
    local function draw(words, first)
        return function(page)
            local lines = {}
            for i = 1, 8 do lines[i] = words[(i + first) % #words + 1] end
            local rows = page:paragraph(20, 30, lines)
            for i, row in ipairs(page:paragraph(230, 30, lines)) do rows[8 + i] = row end
            return rows
        end
    end
    local prose = { { 3, 2, 4, 3, 3, 3 }, { 2, 4, 3, 3, 4, 2 }, { 4, 3, 2, 3, 2, 4 } }
    local one, two = pageOf(440, 280, draw(prose, 0)), pageOf(440, 280, draw(prose, 1))
    -- the left column's last word: the right one is all to come
    local got = one.names(PageWords.overEnd(one.page, one.word(8, 6), two.page))
    TestRunner:assertEqual(got:sub(1, 12), "8.6 9.1 9.2 ")
    TestRunner:assertEqual(select(2, got:gsub("%S+", "")), 1 + 8 * 6)
    TestRunner:assertEqual(two.names(PageWords.overEnd(two.page, two.word(1, 2), one.page, true)), "1.1 1.2")
    local verse = { { 4, 6, 3, 2 }, { 3, 2, 5, 5 }, { 5, 4, 2, 4 } }
    one, two = pageOf(440, 280, draw(verse, 0)), pageOf(440, 280, draw(verse, 1))
    TestRunner:assertEqual(one.names(PageWords.overEnd(one.page, one.word(8, 4), two.page)), "8.4 " .. all(one.rows[16], 16))
end)

TestRunner:test("Arabic: from the right, and the next page begins at its right", function()
    local function draw(page)
        return {
            page:arabic(400, 60, { { 34 }, { 2, 24 }, { 22, 2 }, { 36 }, { 28 }, { 18, 20 }, { 30 } }),
            page:arabic(400, 90, { { 26, 14 }, { 36 }, { 2, 24 }, { 40 }, { 20, 18 }, { 34 }, { 30 } }),
            page:arabic(400, 120, { { 24 }, { 38 }, { 2, 30 }, { 26, 14 }, { 30 }, { 40 }, { 22, 2 } }),
            page:arabic(400, 150, { { 40 }, { 34 }, { 2, 24 }, { 20, 18 }, { 36 }, { 28 }, { 30 } }),
        }
    end
    local one, two = pageOf(420, 200, draw), pageOf(420, 200, draw)
    TestRunner:assertEqual(over(one, one.word(4, 6), two, two.word(1, 2)), "4.6 4.7 | 1.1 1.2")
end)

return TestRunner:summary()
