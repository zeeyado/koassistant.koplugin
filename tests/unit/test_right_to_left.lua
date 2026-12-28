-- Where a PDF's words are put right (koassistant/request/right_to_left.lua, B1041): KOReader's own two
-- functions that hand out a page's words, its marks between two places of a page, and the arrows that
-- move an end of a saved highlight. The rule itself, what a line reads as, is test_print_order.lua's.
--
-- KOReader and its engine are stand-ins here: a page is drawn as its lines of letters, and KOReader's
-- words are made of them as it makes them, in the engine's order. The real ones: a scenario in the app.
--
-- Run: lua tests/unit/test_right_to_left.lua  (or lua tests/run_tests.lua --unit)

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

print("")
print(string.rep("=", 50))
print("  Unit Tests: a PDF's lines from right to left, put right in KOReader")
print(string.rep("=", 50))

-- Stand-ins --------------------------------------------------------------------------------------------

local STOOD = { "document/pdfdocument", "document/document", "document/koptinterface",
    "apps/reader/modules/readerhighlight", "ui/geometry", "ffi/utf8proc", "util",
    "koassistant.core.logger", "koassistant.request.page_letters", "koassistant.request.right_to_left",
    "koassistant.request.fixed_page", "koassistant.ui.page_selection" }
local before = {}
for _i, name in ipairs(STOOD) do before[name] = package.loaded[name] end
local function putBack()
    for _i, name in ipairs(STOOD) do package.loaded[name] = before[name] end
end

local CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local function code(ch)
    local a, b, c = ch:byte(1, 3)
    if a < 0x80 then return a end
    if a < 0xe0 then return (a - 0xc0) * 64 + b - 0x80 end
    return (a - 0xe0) * 4096 + (b - 0x80) * 64 + c - 0x80
end

-- A line of letters as the engine has it: `printed` = its text from the left, each letter 5 wide and a
-- space 3, on the height `y`. "_" = a gap of 20.
local function draw(printed, y, block)
    local line, x = { block = block or 1 }, 50
    for ch in printed:gmatch(CHAR) do
        if ch == "_" then
            x = x + 20
        else
            local width = ch == " " and 3 or 5
            line[#line + 1] = { c = code(ch), text = ch, x0 = x, x1 = x + width, y = y }
            x = x + width
        end
    end
    return line
end
local function mirrored(text)
    local out = {}
    for ch in text:gmatch(CHAR) do table.insert(out, 1, ch) end
    return table.concat(out)
end
local M = mirrored

-- KOReader's words of such a line: letters up to a space, in the order they come
local function wordsOf(line)
    local words, word = { x0 = math.huge, x1 = -math.huge, y0 = line[1].y - 8, y1 = line[1].y + 3 }, nil
    for _i, ch in ipairs(line) do
        if ch.text == " " then
            word = nil
        else
            if not word then
                word = { word = "", x0 = ch.x0, x1 = ch.x1, y0 = words.y0, y1 = words.y1 }
                words[#words + 1] = word
            end
            word.word = word.word .. ch.text
            word.x0, word.x1 = math.min(word.x0, ch.x0), math.max(word.x1, ch.x1)
            words.x0, words.x1 = math.min(words.x0, ch.x0), math.max(words.x1, ch.x1)
        end
    end
    return words
end

local asked, opened, closed, problem, warned
package.loaded["koassistant.request.page_letters"] = {
    lines = function(page, take, without_texts)
        asked = asked + 1
        if problem then error(problem) end
        local out = {}
        for i, line in ipairs(without_texts and page.stands or page.letters) do
            out[i] = { block = line.block, across = true, slope = 0 }
            for _k, ch in ipairs(line) do
                take(out[i], { c = ch.c, bidi = ch.bidi or 0, flags = ch.flags or 0, size = 10, origin = { x = ch.x0, y = ch.y },
                    quad = { ul = { x = ch.x0, y = ch.y - 8 }, ll = { x = ch.x0, y = ch.y + 3 }, lr = { x = ch.x1, y = ch.y + 3 } } },
                    { x0 = math.min(ch.x0, ch.x1), x1 = math.max(ch.x0, ch.x1), y0 = ch.y - 8, y1 = ch.y + 3 })
            end
        end
        return out
    end,
}
package.loaded["koassistant.core.logger"] = { dbg = function() end, info = function() end, err = function() end,
    warn = function() warned = warned + 1 end }
package.loaded["ui/geometry"] = { new = function(_self, o) return o end }
package.loaded["ffi/utf8proc"] = { lowercase_NFKC_Casefold = function() return "\217\132\216\167" end } -- lam and alef
package.loaded["util"] = { unicodeCodepointToUtf8 = function() return "\239\187\187" end } -- the one shape of the two

-- KOReader's classes, made anew for each test, and the module installed on them
local Document, Pdf, Kopt, Highlight, RightToLeft
local pages, features
local function pageOf(...)
    local page = { letters = { ... }, own = {} }
    for i, line in ipairs(page.letters) do page.own[i] = wordsOf(line) end
    return page
end
local function start(opts)
    opts = opts or {}
    asked, opened, closed, problem, warned = 0, 0, 0, nil, 0
    pages, features = {}, {}
    Document = { getPageText = function(_document, pageno) return pages[pageno].own end }
    Pdf = setmetatable({ getPageTextBoxes = function(_document, pageno) return pages[pageno].own end }, { __index = Document })
    Kopt = {
        -- (one mark for each line, from the first word's left edge to the last one's right)
        getTextFromBoxes = function(_kopt, lines, pos0, pos1)
            local function at(pos)
                for i, line in ipairs(lines) do
                    for j, word in ipairs(line) do
                        if pos.x >= word.x0 and pos.x <= word.x1 and pos.y >= word.y0 and pos.y <= word.y1 then return i, j end
                    end
                end
            end
            local i0, j0 = at(pos0)
            local i1, j1 = at(pos1)
            local text, boxes = {}, {}
            for i = i0, i1 do
                for j = i == i0 and j0 or 1, i == i1 and j1 or #lines[i] do text[#text + 1] = lines[i][j].word end
                for _k = 1, opts.marks or 1 do boxes[#boxes + 1] = { koreader = true } end
            end
            return { text = table.concat(text, " "), boxes = boxes }
        end,
    }
    Highlight = { updateHighlightPaging = function() return "KOReader's own" end }
    package.loaded["document/document"] = Document
    package.loaded["document/pdfdocument"] = Pdf
    package.loaded["document/koptinterface"] = Kopt
    package.loaded["apps/reader/modules/readerhighlight"] = Highlight
    package.loaded["koassistant.request.right_to_left"] = nil
    RightToLeft = require("koassistant.request.right_to_left")
    if not opts.not_installed then
        RightToLeft.install({ ui = { paging = {} }, settings = { readSetting = function() return features end } })
    end
end
local document = setmetatable({ _document = { openPage = function(_self, pageno)
    opened = opened + 1
    local page = pages[pageno]
    return setmetatable({ close = function() closed = closed + 1 end }, { __index = page })
end } }, { __index = function(_self, key) return Pdf[key] end })

local function show(lines)
    local out = {}
    for _i, line in ipairs(lines) do
        local words = {}
        for _k, word in ipairs(line) do words[#words + 1] = word.word end
        out[#out + 1] = (line.right_to_left and "> " or "") .. table.concat(words, " ")
    end
    return table.concat(out, "\n")
end

local ARABIC, LATIN = "وصل القطار إلى المدينة", "The train came to the city"

-- A page's words -----------------------------------------------------------------------------------------

TestRunner:test("both of KOReader's functions hand out the words as they are read, and a Latin line as it was", function()
    start()
    pages[1] = pageOf(draw(LATIN, 100), draw(M(ARABIC), 120), draw(M("في الأحساء"), 140))
    for _i, name in ipairs({ "getPageTextBoxes", "getPageText" }) do
        local lines = document[name](document, 1)
        TestRunner:assertEqual(show(lines), LATIN .. "\n> " .. ARABIC .. "\n> في الأحساء")
        TestRunner:assertEqual(lines[1], pages[1].own[1])
        TestRunner:assertTrue(lines.right_to_left and lines.size > 0)
    end
    -- (read once for as long as KOReader keeps its own)
    TestRunner:assertEqual(opened .. " " .. closed .. " " .. asked, "1 1 1")
end)

TestRunner:test("a word has KOReader's fields, its place, and the first one stands at the right", function()
    start()
    pages[1] = pageOf(draw(M("في الأحساء"), 100), draw(LATIN, 120))
    local line = document:getPageTextBoxes(1)[1]
    TestRunner:assertEqual(#line, 2)
    TestRunner:assertEqual(line[1].word .. " " .. line[1].x0 .. " " .. line[1].x1 .. " " .. line[1].y0 .. " " .. line[1].y1, "في 88 98 92 103")
    TestRunner:assertEqual(line[2].x0 .. " " .. line[2].x1, "50 85")
    TestRunner:assertEqual(line.x0 .. " " .. line.x1 .. " " .. line.y0 .. " " .. line.y1, "50 98 92 103")
end)

TestRunner:test("a page without right-to-left letters is not looked at", function()
    start()
    pages[1] = pageOf(draw(LATIN, 100), draw("1895", 120))
    TestRunner:assertEqual(document:getPageTextBoxes(1), pages[1].own)
    pages[2] = { letters = {}, own = {} }
    TestRunner:assertEqual(document:getPageText(2), pages[2].own)
    TestRunner:assertEqual(opened, 0)
end)

TestRunner:test("the switch is asked at every page: off, KOReader's own words come", function()
    start()
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    TestRunner:assertTrue(RightToLeft.isOn())
    TestRunner:assertTrue(document:getPageText(1) ~= pages[1].own)
    features.repair_right_to_left = false
    TestRunner:assertFalse(RightToLeft.isOn())
    TestRunner:assertEqual(document:getPageText(1), pages[1].own)
    TestRunner:assertEqual(document:getPageTextBoxes(1), pages[1].own)
    features.repair_right_to_left = nil
    TestRunner:assertTrue(document:getPageText(1) ~= pages[1].own)
    TestRunner:assertEqual(opened, 1)
end)

TestRunner:test("whose pages are looked at, for whoever keeps their words", function()
    start()
    TestRunner:assertTrue(RightToLeft.reads({ provider = "mupdf" }))
    TestRunner:assertFalse(RightToLeft.reads({ provider = "mupdf", is_reflowable = true }))
    TestRunner:assertFalse(RightToLeft.reads({ provider = "djvulibre" }))
    features.repair_right_to_left = false
    TestRunner:assertFalse(RightToLeft.reads({ provider = "mupdf" }))
    -- (no book open: as shipped)
    RightToLeft.forget()
    TestRunner:assertTrue(RightToLeft.isOn())
end)

TestRunner:test("an EPUB this engine opens is left alone", function()
    start()
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    local epub = setmetatable({ is_reflowable = true, _document = document._document }, { __index = Pdf })
    TestRunner:assertEqual(epub:getPageText(1), pages[1].own)
    TestRunner:assertEqual(opened, 0)
end)

TestRunner:test("a page that is not made up as KOReader's lines are stays KOReader's", function()
    start()
    -- (another engine's words: a line more, a line of another width)
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    table.insert(pages[1].own, wordsOf(draw("one more", 140)))
    TestRunner:assertEqual(document:getPageText(1), pages[1].own)
    pages[2] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    pages[2].own[2].x1 = pages[2].own[2].x1 + 1
    TestRunner:assertEqual(document:getPageText(2), pages[2].own)
end)

TestRunner:test("a page of one printed line in several parts comes as two: KOReader takes a page of one line for one without text", function()
    start()
    pages[1] = pageOf(draw(M("في الأحساء"), 100), draw("     " .. M("ولد الشاعر"), 100))
    for _k, ch in ipairs(pages[1].letters[2]) do ch.x0, ch.x1 = ch.x0 + 36, ch.x1 + 36 end
    pages[1].own[2] = wordsOf(pages[1].letters[2])
    local lines = document:getPageText(1)
    TestRunner:assertEqual(show(lines), "> ولد الشاعر\n> في الأحساء")
    -- (each half where its words stand)
    TestRunner:assertTrue(lines[2].x0 < lines[2].x1 and lines[2].x1 < lines[1].x0 and lines[1].x0 < lines[1].x1)
end)

TestRunner:test("a page that cannot be read is KOReader's, said once in the log, and closed again", function()
    start()
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    problem = "no such call"
    TestRunner:assertEqual(document:getPageText(1), pages[1].own)
    TestRunner:assertEqual(document:getPageText(1), pages[1].own)
    TestRunner:assertEqual(opened .. " " .. closed .. " " .. warned, "1 1 1")
end)

TestRunner:test("a page with texts beside its shapes is read twice, and only such a one", function()
    start()
    local page = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    page.stands = { page.letters[1], page.letters[2] }
    -- (the engine's own reading has the letters of the first word without a width, where the word begins)
    local said = {}
    for i, ch in ipairs(page.letters[1]) do
        said[i] = i > 20 and { c = ch.c, text = ch.text, x0 = page.letters[1][20].x1 + 1, x1 = page.letters[1][20].x1 + 1, y = ch.y } or ch
    end
    page.letters = { said, page.letters[2] }
    page.letters[1].block = 1
    page.own = { wordsOf(said), page.own[2] }
    pages[1] = page
    document:getPageText(1)
    TestRunner:assertEqual(asked, 2)
end)

TestRunner:test("a letter with a code of its own for its shape is the plain letter, one of two letters both", function()
    start()
    local line = draw("ب " .. M("في"), 100)
    line[1].c, line[1].text = 0xfefb, "\239\187\187"
    pages[1] = pageOf(line, draw(LATIN, 120))
    TestRunner:assertEqual(show(document:getPageText(1)), "> في لا\n" .. LATIN)
end)

TestRunner:test("the parent's function is looked up at each call, and the classes are wrapped once", function()
    start()
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    local wrapped = Pdf.getPageTextBoxes
    RightToLeft.install({ ui = { paging = {} }, settings = { readSetting = function() return features end } })
    TestRunner:assertEqual(Pdf.getPageTextBoxes, wrapped)
    local other = pageOf(draw(LATIN, 100), draw(LATIN, 120))
    Document.getPageText = function() return other.own end
    TestRunner:assertEqual(document:getPageText(1), other.own)
end)

TestRunner:test("a book that is no paged document installs nothing", function()
    start({ not_installed = true })
    local own = rawget(Pdf, "getPageTextBoxes")
    RightToLeft.install({ ui = { rolling = {} } })
    TestRunner:assertEqual(rawget(Pdf, "getPageTextBoxes"), own)
    TestRunner:assertEqual(rawget(Pdf, "getPageText"), nil)
end)

-- The marks of a selection ---------------------------------------------------------------------------------

local function middle(line, i) return { x = (line[i].x0 + line[i].x1) / 2, y = (line[i].y0 + line[i].y1) / 2 } end
local function boxes(marks)
    local out = {}
    for _i, mark in ipairs(marks) do
        out[#out + 1] = mark.koreader and "KOReader's" or string.format("%d-%d", mark.x, mark.x + mark.w)
    end
    return table.concat(out, ", ")
end

TestRunner:test("what is marked in a line is what is taken, from the first word to the last", function()
    start()
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    local lines = document:getPageTextBoxes(1)
    local line = lines[1]
    -- (the first word stands from 139 to 154, the second 106 to 136, the third 88 to 103, the last 50 to 85)
    TestRunner:assertEqual(boxes(RightToLeft.marks(line, 1, 4)), "50-154")
    TestRunner:assertEqual(boxes(RightToLeft.marks(line, 2, 3)), "88-136")
    TestRunner:assertEqual(boxes(RightToLeft.marks(line, 1, 1)), "139-154")
    TestRunner:assertEqual(boxes(RightToLeft.marks(line, 4, 4)), "50-85")
end)

TestRunner:test("a line that mixes directions is marked where the words stand, in two pieces where it must be", function()
    start()
    pages[1] = pageOf(draw("The word " .. M("كتاب جديد") .. " means a new book", 100), draw(LATIN, 120))
    local line = document:getPageTextBoxes(1)[1]
    TestRunner:assertEqual(show({ line }), "> The word كتاب جديد means a new book")
    -- "word" and the first word of the phrase, which stands at the phrase's far end
    TestRunner:assertEqual(boxes(RightToLeft.marks(line, 2, 3)), "68-88, 114-134")
    TestRunner:assertEqual(boxes(RightToLeft.marks(line, 2, 4)), "68-134")
end)

TestRunner:test("KOReader's marks between two places: ours in the lines put right, its own in the others", function()
    start()
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120), draw(M("في الأحساء"), 140))
    local lines = document:getPageTextBoxes(1)
    local got = Kopt:getTextFromBoxes(lines, middle(lines[1], 2), middle(lines[3], 1))
    TestRunner:assertEqual(got.text, "القطار إلى المدينة " .. LATIN .. " في")
    TestRunner:assertEqual(boxes(got.boxes), "50-136, KOReader's, 88-98")
    TestRunner:assertEqual(got.boxes[1].y .. " " .. got.boxes[1].h, "92 11")
    -- within one line
    got = Kopt:getTextFromBoxes(lines, middle(lines[1], 2), middle(lines[1], 3))
    TestRunner:assertEqual(boxes(got.boxes), "88-136")
    -- a page that is KOReader's
    pages[2] = pageOf(draw(LATIN, 100), draw(LATIN, 120))
    lines = document:getPageTextBoxes(2)
    TestRunner:assertEqual(boxes(Kopt:getTextFromBoxes(lines, middle(lines[1], 2), middle(lines[2], 1)).boxes), "KOReader's, KOReader's")
end)

TestRunner:test("a KOReader that marks a line in pieces itself keeps its marks", function()
    start({ marks = 2 })
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(LATIN, 120))
    local lines = document:getPageTextBoxes(1)
    TestRunner:assertEqual(boxes(Kopt:getTextFromBoxes(lines, middle(lines[1], 2), middle(lines[1], 3)).boxes), "KOReader's, KOReader's")
end)

-- The arrows of a saved highlight --------------------------------------------------------------------------

local function readerOf()
    return { ui = { paging = { current_page = 1 }, document = { getTextBoxes = function(_self, pageno) return document:getPageTextBoxes(pageno) end } } }
end

TestRunner:test("an end of a saved highlight moves a word on or back as the text is read", function()
    start()
    pages[1] = pageOf(draw(M(ARABIC), 100), draw(M("في الأحساء"), 120))
    local lines = document:getPageTextBoxes(1)
    local highlight = { pos0 = middle(lines[1], 2), pos1 = middle(lines[1], 3), text = "القطار إلى" }
    local reader = readerOf()
    local function move(side, direction) return Highlight.updateHighlightPaging(reader, highlight, side, direction) end
    TestRunner:assertEqual(move(1, 1), true)
    TestRunner:assertEqual(highlight.text, "القطار إلى المدينة")
    TestRunner:assertEqual(boxes(highlight.pboxes), "50-136")
    TestRunner:assertEqual(move(0, -1), true)
    TestRunner:assertEqual(highlight.text, ARABIC)
    -- (over the line's end)
    TestRunner:assertEqual(move(1, 1), true)
    TestRunner:assertEqual(highlight.text, ARABIC .. " في")
    TestRunner:assertEqual(boxes(highlight.pboxes), "50-154, 88-98")
    TestRunner:assertEqual(move(1, 1), true)
    -- the page's first and last word
    TestRunner:assertEqual(move(1, 1), false)
    TestRunner:assertEqual(move(0, -1), false)
    for _i = 1, 5 do TestRunner:assertEqual(move(0, 1), true) end
    TestRunner:assertEqual(highlight.text, "الأحساء")
    -- one word is left: neither end goes past the other
    TestRunner:assertEqual(move(0, 1), false)
    TestRunner:assertEqual(move(1, -1), false)
    TestRunner:assertEqual(highlight.text, "الأحساء")
end)

TestRunner:test("a highlight over two pages moves its end on that end's own page", function()
    start()
    pages[1] = pageOf(draw(LATIN, 100), draw(M(ARABIC), 120))
    pages[2] = pageOf(draw(M("في الأحساء"), 100), draw(LATIN, 120))
    local one, two = document:getPageTextBoxes(1), document:getPageTextBoxes(2)
    local function at(line, i, page) local pos = middle(line, i) pos.page = page return pos end
    local highlight = { pos0 = at(one[2], 3, 1), pos1 = at(two[1], 1, 2), text = "",
        ext = { [1] = { pos0 = middle(one[2], 3), pos1 = middle(one[2], 4) }, [2] = { pos0 = middle(two[1], 1), pos1 = middle(two[1], 1) } } }
    local reader = readerOf()
    TestRunner:assertEqual(Highlight.updateHighlightPaging(reader, highlight, 0, -1), true)
    TestRunner:assertEqual(highlight.text, "القطار إلى المدينة في", "and a space between the pages")
    TestRunner:assertEqual(highlight.pos0.x .. " " .. highlight.pos0.page, middle(one[2], 2).x .. " 1")
    TestRunner:assertEqual(boxes(highlight.ext[1].pboxes), "50-136")
    -- the other end is on the other page: KOReader's own answer
    TestRunner:assertEqual(Highlight.updateHighlightPaging(reader, highlight, 1, 1), "KOReader's own")
    reader.ui.paging.current_page = 2
    TestRunner:assertEqual(Highlight.updateHighlightPaging(reader, highlight, 1, 1), true)
    TestRunner:assertEqual(highlight.text, "القطار إلى المدينة في الأحساء")
end)

TestRunner:test("a page that is KOReader's keeps KOReader's arrows", function()
    start()
    pages[1] = pageOf(draw(LATIN, 100), draw(LATIN, 120))
    local lines = document:getPageTextBoxes(1)
    local highlight = { pos0 = middle(lines[1], 1), pos1 = middle(lines[1], 2) }
    TestRunner:assertEqual(Highlight.updateHighlightPaging(readerOf(), highlight, 0, 1), "KOReader's own")
end)

putBack()

return TestRunner:summary()
