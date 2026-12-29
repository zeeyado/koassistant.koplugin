-- A page of a PDF or a DjVu as text (koassistant/request/fixed_page.lua, B956). KOReader hands
-- such a page over as printed lines of words with their boxes, and four copies of one loop put a
-- space between any two of them: "don’t" reached every request as "don’ t" and a Chinese page as
-- single characters, a word broken at a line's end stayed broken, a DjVu had no text at all
-- (its page cannot be asked, its document can) and one page that could not be loaded emptied the
-- whole range. The boxes below are the shapes KOReader's own frontend gives (measured on real files).
--
-- Run: lua tests/unit/test_fixed_page.lua  (or lua tests/run_tests.lua --unit)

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
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

local TestRunner = require("test_runner"):new()
local FixedPage = require("koassistant.request.fixed_page")
local ContextExtractor = require("koassistant.request.context_extractor")
local logger = require("koassistant.core.logger")

print("")
print(string.rep("=", 50))
print("  Unit Tests: a page of a PDF or a DjVu as text")
print(string.rep("=", 50))

-- A printed line, ten units high: each word with the gap before it in shares of the height.
-- { "don’", 0, "t" } is one word in two pieces; a number left out is an ordinary space (0.25).
local function line(row, pieces, leftwards)
    local out, x, gap = {}, 0, 0
    for _i, piece in ipairs(pieces) do
        if type(piece) == "number" then
            gap = piece * 10
        else
            local w = 5 * select(2, piece:gsub("[^\128-\191]", ""))
            x = x + gap
            local x0, x1 = x, x + w
            if leftwards then x0, x1 = -x - w, -x end
            out[#out + 1] = { word = piece, x0 = x0, x1 = x1, y0 = row * 12, y1 = row * 12 + 10 }
            x, gap = x + w, 2.5
        end
    end
    return out
end
local function page(...)
    local lines = {}
    for i, pieces in ipairs({ ... }) do lines[i] = line(i, pieces) end
    return lines
end

TestRunner:test("a word KOReader cut after a typeset sign is one word again", function()
    TestRunner:assertEqual(FixedPage.join(page({ "“", 0, "Don’", 0, "t", "go,”", "she", "said." })), "“Don’t go,” she said.")
    TestRunner:assertEqual(FixedPage.join(page({ "a", "long—", 0, "very", "long", "road" })), "a long—very long road")
    TestRunner:assertEqual(FixedPage.join(page({ "O’", 0.02, "Brien" })), "O’Brien", "a hair's width between the boxes is no space")
end)

TestRunner:test("a space after such a sign stays, in a tight font too", function()
    TestRunner:assertEqual(FixedPage.join(page({ "the", "boys’", 0.14, "house" })), "the boys’ house")
    TestRunner:assertEqual(FixedPage.join(page({ "1914", "–", "1918" })), "1914 – 1918")
    TestRunner:assertEqual(FixedPage.join(page({ "and", "so…", 0.1, "on" })), "and so… on")
end)

TestRunner:test("after any other letter KOReader ends a word at a space only", function()
    TestRunner:assertEqual(FixedPage.join(page({ "two", 0.02, "words" })), "two words", "however narrow it is set")
    TestRunner:assertEqual(FixedPage.join(page({ "short-", "and", "long-term" })), "short- and long-term")
end)

TestRunner:test("a line that runs from the right: the gap is measured on the other side", function()
    -- (Persian writes a joiner inside a word, and KOReader cuts after it)
    local lines = { line(1, { "می\226\128\140", 0, "خواهم", "بروم" }, true) }
    TestRunner:assertEqual(FixedPage.join(lines), "می\226\128\140خواهم بروم")
end)

TestRunner:test("Chinese and Japanese run on, Korean keeps its spaces", function()
    TestRunner:assertEqual(FixedPage.join(page({ "林", 0.1, "冲", 0, "说", 0, "：", 0.4, "好", 0, "。" })), "林冲说：好。")
    TestRunner:assertEqual(FixedPage.join(page({ "日", 0, "本", 0, "の本", 0.3, "です" })), "日本の本です")
    TestRunner:assertEqual(FixedPage.join(page({ "서울에서", "만난", "사람" })), "서울에서 만난 사람")
    TestRunner:assertEqual(FixedPage.join(page({ "图", 0, "一", 2.5, "第", 0, "三", 0, "章" })), "图一 第三章", "two cells of a table")
    TestRunner:assertEqual(FixedPage.join(page({ "用", 0.2, "Lua", "写", 0, "的" })), "用 Lua 写的", "a word of another script keeps its space")
end)

TestRunner:test("a word the print broke at a line's end is one word", function()
    TestRunner:assertEqual(FixedPage.join(page({ "for", "exam-" }, { "ple", "here" })), "for example here")
    TestRunner:assertEqual(FixedPage.join(page({ "for", "exam\194\173" }, { "ple", "here" })), "for example here", "the soft hyphen")
    TestRunner:assertEqual(FixedPage.join(page({ "for", "exam\226\128\144" }, { "ple", "here" })), "for example here", "the hyphen of its own code")
end)

TestRunner:test("a hyphen of the word's own stays: a double name, a year, a number", function()
    TestRunner:assertEqual(FixedPage.join(page({ "with", "Jean-" }, { "Luc", "and" })), "with Jean-Luc and")
    TestRunner:assertEqual(FixedPage.join(page({ "in", "1914-" }, { "1918", "only" })), "in 1914-1918 only")
    TestRunner:assertEqual(FixedPage.join(page({ "a", "20-" }, { "year-old", "car" })), "a 20-year-old car")
    TestRunner:assertEqual(FixedPage.join(page({ "with", "Jean\194\173" }, { "Luc" })), "with Jean-Luc", "written as a soft one")
end)

TestRunner:test("a dash at a line's end is no hyphen", function()
    TestRunner:assertEqual(FixedPage.join(page({ "he", "came", "-" }, { "late" })), "he came - late")
    TestRunner:assertEqual(FixedPage.join(page({ "he", "came--" }, { "late" })), "he came-- late")
    TestRunner:assertEqual(FixedPage.join(page({ "he", "came—" }, { "late" })), "he came— late")
    TestRunner:assertEqual(FixedPage.join(page({ "see", "p-" }, { "(two)" })), "see p- (two)", "nothing it could go on with")
end)

TestRunner:test("lines are joined by a space, Chinese ones by none", function()
    TestRunner:assertEqual(FixedPage.join(page({ "one", "line" }, { "and", "the", "next" })), "one line and the next")
    TestRunner:assertEqual(FixedPage.join(page({ "林" }, { "冲" })), "林冲", "a name over a line's end is found again")
end)

TestRunner:test("one printed row in several lines (a table's cells) is read as a row", function()
    local left, right = line(1, { "well-" }), line(1, { "known" })
    for _i, w in ipairs(right) do w.x0, w.x1 = w.x0 + 80, w.x1 + 80 end
    TestRunner:assertEqual(FixedPage.join({ left, right }), "well- known", "no line's end stands between them")
    local a, b = line(1, { "姓", 0, "名" }), line(1, { "林", 0, "冲" })
    for _i, w in ipairs(b) do w.x0, w.x1 = w.x0 + 80, w.x1 + 80 end
    TestRunner:assertEqual(FixedPage.join({ a, b }), "姓名 林冲")
end)

TestRunner:test("words without boxes, empty ones and other things in a line do no harm", function()
    TestRunner:assertEqual(FixedPage.join({ { { word = "don’" }, { word = "t" } } }), "don’ t", "no box, no guess")
    TestRunner:assertEqual(FixedPage.join({ { { word = "" }, { word = "one" }, { x0 = 1 }, "text", { word = "word" } }, "x", {} }), "one word")
    TestRunner:assertEqual(FixedPage.join({}), "")
    TestRunner:assertEqual(FixedPage.join({ { { word = "a chunk " }, { word = "of a DjVu" } } }), "a chunk of a DjVu", "a word that brings its space")
end)

TestRunner:test("one printed line by itself", function()
    TestRunner:assertEqual(FixedPage.lineText(line(1, { "She", "won’", 0, "t", "exam-" })), "She won’t exam-", "its end is left as printed")
    TestRunner:assertEqual(FixedPage.lineText({}), "")
end)

-- Two paragraphs over four lines: the second one is set in, and "asked" had room in the line before it
local TWO = { { "The", "keeper", "wrote", "the", "for-" }, { "gotten", "toll", "down." }, { 1.5, "Nobody", "asked", "him" }, { "what", "it", "was", "for." } }
local TWO_TEXT = "The keeper wrote the forgotten toll down.\nNobody asked him what it was for."

TestRunner:test("a line break stands before each paragraph, in every text of a page alike (B711)", function()
    local PageParagraphs = require("koassistant.request.page_paragraphs")
    local lines = page(table.unpack(TWO))
    TestRunner:assertEqual(FixedPage.join(lines), "The keeper wrote the forgotten toll down. Nobody asked him what it was for.", "the lines alone run on")
    TestRunner:assertEqual(FixedPage.join(lines, PageParagraphs.starts(lines)), TWO_TEXT)
    local function answers(got) return { provider = "mupdf", getPageText = function() return got end } end
    TestRunner:assertEqual(FixedPage.text(answers(lines), 1), TWO_TEXT)
    TestRunner:assertEqual(FixedPage.text(answers("a text"), 1), "a text", "a document that answers with its text")
    TestRunner:assertEqual(FixedPage.text(answers(nil), 1), "")
    -- a page's text beside its printed lines (the signs of a paper)
    local text, printed = FixedPage.textAndLines(answers(lines), 1)
    TestRunner:assertEqual(text, TWO_TEXT)
    TestRunner:assertEqual(table.concat(printed, "|"), "The keeper wrote the for-|gotten toll down.|Nobody asked him|what it was for.")
end)

-- A document as KOReader's are: `lines(p)` = what the engine gives for a page
local function pdf(pages, lines, more)
    local doc = { provider = "mupdf", info = { number_of_pages = pages, has_pages = true },
        getPageText = function(_self, p) return lines(p) end }
    for k, v in pairs(more or {}) do doc[k] = v end
    return doc
end
-- A DjVu's: KOReader's general getPageText asks the page object, which has no such function
local function djvu(pages, lines)
    return pdf(pages, lines, { provider = "djvulibre",
        getPageText = function() error("document.lua:597: attempt to call method 'getPageText' (a nil value)") end,
        getPageTextBoxes = function(_self, p) return lines(p) end })
end
local function extractor(doc, at)
    return ContextExtractor:new({ document = doc, view = { state = { page = at or doc.info.number_of_pages } } },
        { enable_book_text_extraction = true })
end
-- Pages of one line each. Their numbers are in letters (none of them a Roman figure): a line that says
-- the same on every page but for a number that goes on with them is a running head (page_heads.lua)
local function inLetters(p)
    return (tostring(p):gsub("%d", function(d) return ("abdefghjkn"):sub(d + 1, d + 1) end))
end
local function numbered(p) return page({ "Text", "of", "page", inLetters(p) .. "." }) end
-- What the pages of these numbers say, one after the other
local function said_by(...)
    local out = {}
    for i, p in ipairs({ ... }) do out[i] = "Text of page " .. inLetters(p) .. "." end
    return table.concat(out, "\n")
end
local function warnings(fn)
    local said, was = {}, logger.warn
    logger.warn = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        said[#said + 1] = table.concat(parts, " ")
    end
    local ok, err = pcall(fn)
    logger.warn = was
    if not ok then error(err, 0) end
    return said
end

TestRunner:test("a DjVu has its text, from every one of the four extractions", function()
    local ex = extractor(djvu(4, numbered), 3)
    TestRunner:assertEqual(ex:getBookText().text, said_by(1, 2, 3), "up to the reader")
    TestRunner:assertEqual(ex:getFullDocumentText().text, said_by(1, 2, 3, 4), "the whole book")
    TestRunner:assertEqual(ex:getPageRangeText(2, 3).text, said_by(2, 3), "a section")
    TestRunner:assertEqual(ex:getBookTextRange(0.75, 1).text, said_by(4), "what was read since")
end)

TestRunner:test("what follows a text that ended on a page begins with the next page, so that nothing is read twice", function()
    local ex = extractor(pdf(20, numbered), 7)
    local read = {}
    for _i, part in ipairs({ ex:getBookText(), ex:getBookTextRange(7 / 20, 8 / 20), ex:getBookTextRange(8 / 20, 15 / 20),
        ex:getBookTextRange(15 / 20, 1) }) do read[#read + 1] = part.text end
    TestRunner:assertEqual(table.concat(read, "\n"), ex:getFullDocumentText().text, "to the reader, then three updates")
    TestRunner:assertEqual(read[2], said_by(8), "one page on")
    -- a checkpoint made from nothing starts with the first page
    TestRunner:assertEqual(ex:getBookTextRange(0, 2 / 20).text, said_by(1, 2))
end)

TestRunner:test("a page that cannot be loaded costs its own text, not the book's", function()
    local doc = pdf(5, function(p)
        if p == 3 then error("cannot open page #3") end
        return numbered(p)
    end)
    local ex = extractor(doc)
    local said = warnings(function()
        local whole = ex:getFullDocumentText()
        TestRunner:assertEqual(whole.text, said_by(1, 2, 4, 5))
        TestRunner:assertEqual(whole.char_count, #whole.text)
    end)
    TestRunner:assertEqual(#said, 1, "one line in the log for the range")
    TestRunner:assertTrue(said[1]:find("1 of 5", 1, true) ~= nil and said[1]:find("cannot open page #3", 1, true) ~= nil, said[1])
    said = warnings(function()
        TestRunner:assertEqual(ex:getBookText().char_count > 0, true)
        TestRunner:assertEqual(ex:getPageRangeText(3, 4).text, said_by(4))
        TestRunner:assertEqual(ex:getPageRangeText(3, 3).char_count, 0, "a range of that page alone is empty")
        TestRunner:assertEqual(ex:getBookTextRange(0.4, 0.8).text, said_by(4))
    end)
    TestRunner:assertEqual(#said, 4)
end)

TestRunner:test("the pages the reader has hidden are left out", function()
    local doc = pdf(4, numbered, { hasHiddenFlows = function() return true end,
        getPageFlow = function(_self, p) return p == 2 and 1 or 0 end })
    TestRunner:assertEqual(FixedPage.rangeText(doc, 1, 4), said_by(1, 3, 4))
end)

TestRunner:test("a byte budget stops the reading at the page that fills it", function()
    local read = 0
    local doc = pdf(50, function(p) read = read + 1; return numbered(p) end)
    TestRunner:assertEqual(FixedPage.rangeText(doc, 1, 50, 30), said_by(1, 2))
    TestRunner:assertEqual(read, 7, "besides these two the five that tell what is printed over them and how the second goes on")
end)

-- The letters of a font whose file does not say which letters its signs are: KOReader answers with
-- the sign for "no letter known" for each, some files with signs of their own making, some with
-- control codes. On the screen such a page looks like any other.
local NONE, OWN, PLANE, CODE = "\239\191\189", "\238\128\165", "\243\176\130\129", "\194\129"

TestRunner:test("are a text's letters missing: more than half of its signs", function()
    local missing = FixedPage.lettersMissing
    for _i, sign in ipairs({ NONE, OWN, "\239\163\191", PLANE, CODE, "\1", "\127" }) do
        TestRunner:assertEqual(missing(sign:rep(3) .. " " .. sign:rep(5) .. "\n" .. sign), true, "sign " .. _i)
    end
    TestRunner:assertEqual(missing(NONE:rep(4) .. " " .. OWN:rep(3) .. " " .. CODE:rep(2) .. " 12 of 34"), true, "of every kind, with a page number")
    for _i, text in ipairs({ "", "   \n", "She went home.", "\228\187\138\229\164\169\229\164\169\230\176\148\229\190\136\229\165\189\227\128\130",
        "\217\131\216\170\216\167\216\168", "f\195\188r \226\128\156sie\226\128\157 \226\130\172 5" }) do
        TestRunner:assertEqual(missing(text), false, "text " .. _i)
    end
    TestRunner:assertEqual(missing(nil), false)
    -- a formula's signs and a bullet of a font's own among words
    TestRunner:assertEqual(missing(OWN .. " one item " .. OWN .. " another " .. NONE:rep(6)), false)
    TestRunner:assertEqual(missing("ab" .. NONE:rep(2)), false, "just half")
    TestRunner:assertEqual(missing("ab" .. NONE:rep(3)), true, "and one more")
end)

TestRunner:test("a page whose letters are missing is a page without text, wherever it is read", function()
    local lost = page({ NONE:rep(3), NONE:rep(5) }, { NONE:rep(4), NONE:rep(2) })
    local function mixed(p) return p == 2 and lost or numbered(p) end
    for _i, doc in ipairs({ pdf(3, mixed), djvu(3, mixed) }) do
        local ex = extractor(doc)
        TestRunner:assertEqual(ex:getFullDocumentText().text, said_by(1, 3), "it costs its own text alone, as a blank page")
        TestRunner:assertEqual(ex:getPageRangeText(2, 2).char_count, 0)
        TestRunner:assertEqual(ex:getBookTextRange(1 / 3, 1).text, said_by(3), "what was read since")
        TestRunner:assertEqual(FixedPage.text(doc, 2), "")
    end
    local seen = pdf(2, function() return lost end, { configurable = {},
        getPageTextBoxes = function() return lost end, getTextBoxes = function() return lost end })
    TestRunner:assertEqual(FixedPage.hasText(seen, 1), false, "nothing for a long press to select")
    TestRunner:assertEqual(extractor(seen):getVisiblePageText().text, "", "nor to translate")
    -- a book of such pages is one without text: the question before the send
    local data = extractor(seen):extractForAction({ use_book_text = true, prompt = "{book_text_section}" })
    TestRunner:assertEqual(data.book_text_extraction_empty, true)
    TestRunner:assertEqual(data.extraction_empty_at_start, nil, "and no book that is not begun")
end)

-- A part of the book cut at its headings. KOReader keeps a heading's page alone, not its place on
-- it: it is looked for among the printed lines. A sheet = its lines, each
-- { x, y, "the line", height (10) }, five units wide a letter; "|" cuts a line into two of KOReader's.
local function sheet(rows)
    local lines = {}
    for _i, row in ipairs(rows) do
        local x, y, height = row[1], row[2], row[4] or 10
        for piece in (row[3] .. "|"):gmatch("([^|]*)|") do
            local one = {}
            for word in piece:gmatch("%S+") do
                local w = 5 * select(2, word:gsub("[^\128-\191]", ""))
                one[#one + 1] = { word = word, x0 = x, x1 = x + w, y0 = y, y1 = y + height }
                x = x + w + 5
            end
            lines[#lines + 1] = one
            x = x + 20
        end
    end
    return lines
end
local function between(rows, from, upto)
    local kept, from_found, upto_found = FixedPage.between(sheet(rows), from, upto)
    local out = {}
    for i, one in ipairs(kept) do out[i] = FixedPage.lineText(one) end
    return table.concat(out, " / "), from_found, upto_found
end

TestRunner:test("a part begins at its heading and ends above the next one", function()
    local rows = { { 0, 0, "the end of what stood before." }, { 0, 20, "2 Method" }, { 0, 40, "We asked them." },
        { 0, 60, "3 Results" }, { 0, 80, "They said no." } }
    TestRunner:assertEqual(between(rows, "2 Method"), "2 Method / We asked them. / 3 Results / They said no.")
    TestRunner:assertEqual(between(rows, nil, "2 Method"), "the end of what stood before.")
    TestRunner:assertEqual(between(rows, "2 Method", "3 Results"), "2 Method / We asked them.")
    local text, from, upto = between(rows, "2 Method", "4 Discussion")
    TestRunner:assertEqual(text, "2 Method / We asked them. / 3 Results / They said no.", "a title that is not there cuts nothing")
    TestRunner:assertTrue(from)
    TestRunner:assertFalse(upto, "and says so")
    text, from = between(rows, "Conclusion")
    TestRunner:assertEqual(#text > 0 and from, false)
    TestRunner:assertEqual(text, "the end of what stood before. / 2 Method / We asked them. / 3 Results / They said no.", "the whole page")
end)

TestRunner:test("the contents and the page word a heading each in its own way", function()
    local function found(title, ...)
        local rows = { { 0, 0, "Before it." } }
        for i, printed in ipairs({ ... }) do rows[i + 1] = { 0, 20 * i, printed } end
        rows[#rows + 1] = { 0, 200, "After it." }
        return between(rows, title) ~= between(rows) and between(rows, title)
    end
    TestRunner:assertEqual(found("Method", "2.1 Method"), "2.1 Method / After it.", "a number on the page alone")
    TestRunner:assertEqual(found("2.1 Method", "Method"), "Method / After it.", "or in the contents alone")
    TestRunner:assertEqual(found("Chapter 4: The Lamp", "THE LAMP"), "THE LAMP / After it.", "in capitals")
    TestRunner:assertEqual(found("The Lamp", "CHAPTER 4", "The Lamp"), "The Lamp / After it.", "the line of its own words")
    TestRunner:assertEqual(found("Results", "IV. Results"), "IV. Results / After it.")
    TestRunner:assertEqual(found("Results", "3|Results"), "3 / Results / After it.", "its number in a box of its own")
    TestRunner:assertEqual(found("The Long Way Down to the Sea", "The Long Way", "Down to the Sea"),
        "The Long Way / Down to the Sea / After it.", "over two lines")
    TestRunner:assertEqual(found("The office's first year", "The of\239\172\129ce\226\128\153s \239\172\129rst year"),
        "The of\239\172\129ce\226\128\153s \239\172\129rst year / After it.", "joined letters and typeset signs")
    TestRunner:assertEqual(found("La fêlure", "LA FÊLURE"), package.loaded["ffi/utf8proc"] and "LA FÊLURE / After it." or false)
    TestRunner:assertEqual(found("第一章\227\128\128緒論", "第一章 緒論"), "第一章緒論 / After it.", "a wide space")
    TestRunner:assertEqual(found("...", "..."), false, "a title without a letter is not looked for")
    TestRunner:assertEqual(found("Method", "Methods and means"), false, "another heading that begins with its letters")
    TestRunner:assertEqual(found("Method", "the method"), false, "nor one that ends with them")
end)

TestRunner:test("a heading set at the head of its paragraph", function()
    local rows = { { 0, 0, "Before it." }, { 0, 20, "Participants. We asked twelve people," }, { 0, 40, "all of them at home." } }
    TestRunner:assertEqual(between(rows, "Participants"), "Participants. We asked twelve people, / all of them at home.")
    rows[1][3] = "participants came late, and"
    TestRunner:assertEqual(between(rows, "Participants"), "Participants. We asked twelve people, / all of them at home.",
        "never a sentence that only has its word")
    rows = { { 0, 0, "Tools are what we need." }, { 0, 20, "So we took them." } }
    TestRunner:assertEqual(select(2, between(rows, "Tools")), false, "nor a short title, which any sentence can begin with")
end)

TestRunner:test("the running head repeats the title, and is not the heading", function()
    TestRunner:assertEqual(between({ { 0, 0, "METHOD", 8 }, { 0, 20, "of before." }, { 0, 40, "Method", 14 }, { 0, 60, "We asked." } },
        "Method"), "Method / We asked.", "in a smaller type")
    TestRunner:assertEqual(between({ { 0, 0, "Method" }, { 0, 20, "of before." }, { 0, 40, "Method" }, { 0, 60, "We asked." } },
        "Method"), "Method / We asked.", "in the same type, above it")
    TestRunner:assertEqual(between({ { 0, 0, "Method", 14 }, { 0, 20, "We asked." }, { 0, 40, "Method" }, { 0, 60, "is a word." } },
        "Method"), "Method / We asked. / Method / is a word.", "a heading at the page's top, its word again in the text")
end)

TestRunner:test("a page's number is no heading, whatever a chapter is called", function()
    local poem = { { 0, 0, "7" }, { 0, 20, "The lamp must stay lit." }, { 100, 200, "7" } }
    TestRunner:assertEqual(between(poem, "7"), "7 / The lamp must stay lit. / 7", "poem 7 on page 7")
    TestRunner:assertEqual(select(2, between({ { 0, 0, "Seven" }, { 0, 20, "The lamp." }, { 100, 200, "17" } }, "7")), false,
        "nor does 17 end with a chapter's name")
end)

TestRunner:test("two columns: beside the heading's own the lines' order in the file decides", function()
    -- the left column whole, then the right one, a footer over both at the end
    local rows = { { 0, 0, "Left one." }, { 0, 20, "Left two." }, { 0, 40, "Left three." },
        { 200, 0, "Right one." }, { 200, 20, "3 Results" }, { 200, 40, "Right three." }, { 0, 60, "The journal of lamps and of nothing else at all" } }
    TestRunner:assertEqual(between(rows, "3 Results"), "3 Results / Right three. / The journal of lamps and of nothing else at all",
        "the whole left column stands before it, however low")
    TestRunner:assertEqual(between(rows, nil, "3 Results"), "Left one. / Left two. / Left three. / Right one.")
    rows[2][3], rows[5][3] = "2 Method", "Right two."
    TestRunner:assertEqual(between(rows, nil, "2 Method"), "Left one.", "and the right one after it, however high")
end)

TestRunner:test("a page whose lines stand in the file in another order", function()
    local rows = { { 0, 40, "3 Results" }, { 0, 60, "They said no." }, { 0, 0, "2 Method" }, { 0, 20, "We asked them." } }
    TestRunner:assertEqual(between(rows, "2 Method", "3 Results"), "2 Method / We asked them.", "in one column the height decides")
    TestRunner:assertEqual(between(rows, "3 Results"), "3 Results / They said no.")
end)

TestRunner:test("two headings found the wrong way round: only the first is believed", function()
    local rows = { { 0, 0, "Notes" }, { 0, 20, "One." }, { 0, 40, "Method" }, { 0, 60, "Two." } }
    local text, _from, upto = between(rows, "Method", "Notes")
    TestRunner:assertEqual(text, "Method / Two.")
    TestRunner:assertFalse(upto)
    TestRunner:assertEqual(between(rows, "Notes", "Notes"), "Notes / One. / Method / Two.", "two of one name")
end)

TestRunner:test("lines without boxes, empty ones and other things do no harm to the search", function()
    local lines = { { { word = "Before." } }, {}, "x", { { word = "Method" } }, { { word = "We" }, { word = "asked." } } }
    local kept, found = FixedPage.between(lines, "Method")
    TestRunner:assertTrue(found)
    TestRunner:assertEqual(FixedPage.join(kept), "Method We asked.", "the file's order alone")
    TestRunner:assertEqual(#FixedPage.between({}, "Method", "Results"), 0)
end)

TestRunner:test("a run of pages between two headings", function()
    local sheets = {
        { { 0, 0, "One before." }, { 0, 20, "2 Method" }, { 0, 40, "We asked them." } },
        { { 0, 0, "Some of them twice." } },
        { { 0, 0, "The last of it." }, { 0, 20, "3 Results" }, { 0, 40, "They said no." } },
    }
    local function doc(more) return pdf(3, function(p) return sheet(sheets[p]) end, more) end
    local METHOD, RESULTS = { title = "2 Method", page = 1 }, { title = "3 Results", page = 3 }
    TestRunner:assertEqual(FixedPage.rangeText(doc(), 1, 2, nil, METHOD, RESULTS),
        "2 Method\nWe asked them.\nSome of them twice.\nThe last of it.", "its last lines stand on the page after its last page")
    TestRunner:assertEqual(FixedPage.rangeText(doc(), 1, 2), "One before. 2 Method\nWe asked them.\nSome of them twice.", "whole pages without them")
    TestRunner:assertEqual(FixedPage.rangeText(doc(), 3, 3, nil, RESULTS), "3 Results They said no.")
    TestRunner:assertEqual(FixedPage.rangeText(doc(), 1, 2, nil, METHOD, { title = "4 Closing", page = 3 }),
        "2 Method\nWe asked them.\nSome of them twice.", "not found there: nothing of that page")
    local last_of_it = table.remove(sheets[3], 1)
    TestRunner:assertEqual(FixedPage.rangeText(doc(), 1, 2, nil, METHOD, RESULTS),
        "2 Method\nWe asked them.\nSome of them twice.", "the next heading on top of its page: no empty line for it")
    table.insert(sheets[3], 1, last_of_it)
    TestRunner:assertEqual(FixedPage.rangeText(doc({ hasHiddenFlows = function() return true end,
        getPageFlow = function(_self, p) return p == 3 and 1 or 0 end }), 1, 2, nil, METHOD, RESULTS),
        "2 Method\nWe asked them.\nSome of them twice.", "nor of a page the reader has hidden")
    local said = warnings(function()
        local broken = pdf(3, function(p) if p == 3 then error("cannot open page #3") end return sheet(sheets[p]) end)
        TestRunner:assertEqual(FixedPage.rangeText(broken, 1, 2, nil, METHOD, RESULTS), "2 Method\nWe asked them.\nSome of them twice.")
    end)
    TestRunner:assertEqual(#said, 1, "the page that could not be read is told")
end)

-- A long run of pages in a run that can wait: a child process reads the rest (waiting.lua).
-- body(seen) with a clock of its own; seen.app and seen.child = the pages each has read
local function slowly(opts, body)
    local keys = { "koassistant.ui.waiting", "ui/time", "ffi/mupdf" }
    local saved = {}
    for _i, k in ipairs(keys) do saved[k] = package.loaded[k] end
    local seen = { app = {}, child = {}, asked = {}, now = 0, opened = {} }
    local in_child = false
    package.loaded["ui/time"] = { now = function() return seen.now end, to_ms = function(t) return t end }
    package.loaded["koassistant.ui.waiting"] = {
        canWait = function() return opts.mode or "message" end,
        beside = function(text, task)
            seen.asked[#seen.asked + 1] = text
            if opts.none then return false end
            if opts.silent then return true end
            in_child = true
            local got = task()
            in_child = false
            return true, got
        end,
    }
    package.loaded["ffi/mupdf"] = { openDocument = function(file)
        seen.opened[#seen.opened + 1] = file
        return { needsPassword = function() return opts.locked == true end }
    end }
    -- a page takes 20 ms
    function seen.doc(pages, lines, more)
        local doc = pdf(pages, function(p)
            seen.now = seen.now + 20
            local by = in_child and seen.child or seen.app
            by[#by + 1] = p
            return (lines or numbered)(p)
        end, more)
        doc.file, doc._document = "/book.pdf", "the app's"
        return doc
    end
    local ok, err = pcall(body, seen)
    for _i, k in ipairs(keys) do package.loaded[k] = saved[k] end
    FixedPage.shared_file = nil
    if not ok then error(err, 0) end
end
local function through(n, first)
    local pages = {}
    for p = first or 1, n do pages[#pages + 1] = p end
    return said_by(table.unpack(pages))
end

TestRunner:test("a long run: the app reads for a moment, a child process the rest", function()
    slowly({}, function(seen)
        local doc = seen.doc(100)
        TestRunner:assertEqual(FixedPage.rangeText(doc, 1, 100), through(100))
        TestRunner:assertEqual(#seen.app, 15, "0.3 s of it")
        TestRunner:assertEqual(#seen.child, 85)
        TestRunner:assertEqual(seen.child[1], 16)
        TestRunner:assertEqual(table.concat(seen.asked, "|"), "Reading pages 1–100… (tap to cancel)")
        TestRunner:assertEqual(seen.opened[1], "/book.pdf", "the child opens the file anew")
        TestRunner:assertEqual(FixedPage.shared_file, "the app's", "and keeps hold of the shared one")
    end)
    slowly({}, function(seen)
        TestRunner:assertEqual(FixedPage.rangeText(seen.doc(40), 1, 40), through(40))
        TestRunner:assertTrue(#seen.asked == 0 and #seen.app == 40, "half a second more is not worth a message")
    end)
    slowly({ mode = "quiet" }, function(seen)
        TestRunner:assertEqual(FixedPage.rangeText(seen.doc(40), 1, 40), through(40))
        TestRunner:assertTrue(#seen.app == 15 and #seen.child == 25, "in a run nobody watches it is")
    end)
end)

TestRunner:test("where no child can do it the app reads on, and the text is the same", function()
    for _i, opts in ipairs({ { none = true }, { silent = true }, { locked = true } }) do
        slowly(opts, function(seen)
            TestRunner:assertEqual(FixedPage.rangeText(seen.doc(100), 1, 100), through(100))
            TestRunner:assertTrue(#seen.app == 100 and #seen.asked == 1, "asked once, not at every page")
        end)
    end
end)

TestRunner:test("what the child reads: no hidden page for its text, and the headings' pages cut at their headings", function()
    slowly({}, function(seen)
        local doc = seen.doc(100, function(p)
            if p == 1 or p == 61 then
                return sheet({ { 0, 0, "Before " .. p }, { 0, 20, "Heading " .. p }, { 0, 40, "After " .. p } })
            end
            return numbered(p)
        end, { hasHiddenFlows = function() return true end, getPageFlow = function(_self, p) return p == 50 and 1 or 0 end })
        local text = FixedPage.rangeText(doc, 1, 60, nil, { title = "Heading 1", page = 1 }, { title = "Heading 61", page = 61 })
        TestRunner:assertEqual(text:match("^[^\n]*"), "Heading 1 After 1")
        TestRunner:assertEqual(text:match("[^\n]*$"), "Before 61", "the lines above the next heading, on the page after")
        TestRunner:assertTrue(text:find(said_by(49, 51), 1, true) ~= nil, "a hidden page is none of it")
        TestRunner:assertEqual(#seen.child + #seen.app, 66, "each page once, the five after the last one too: " .. #seen.child)
        TestRunner:assertEqual(#seen.app, 15, "nothing is left for the app to read after it")
    end)
    slowly({}, function(seen)
        local text = FixedPage.rangeText(seen.doc(100), 1, 100, 400)
        TestRunner:assertTrue(#text >= 400 and #text < 440, "a byte budget holds in the child too: " .. #text)
        TestRunner:assertTrue(#seen.child < 18, "no page more is read there than those that tell about the last one: " .. #seen.child)
    end)
end)

TestRunner:test("a page the child cannot read costs its own text alone", function()
    slowly({}, function(seen)
        local doc = seen.doc(100, function(p)
            if p == 70 then error("cannot open page #70") end
            return numbered(p)
        end)
        local text
        local said = warnings(function() text = FixedPage.rangeText(doc, 1, 100) end)
        TestRunner:assertTrue(text:find(said_by(69, 71), 1, true) ~= nil and text:sub(-#said_by(100)) == said_by(100))
        TestRunner:assertTrue(#said == 1 and said[1]:find("1 of 100", 1, true) ~= nil, said[1])
    end)
end)

TestRunner:test("the pages read last are kept while the document is open", function()
    slowly({}, function(seen)
        local doc = seen.doc(50)
        FixedPage.rangeText(doc, 1, 50)
        TestRunner:assertEqual(#seen.app, 50, "each page is read once, although nine others are asked about it")
        TestRunner:assertEqual(#seen.asked, 0, "fifty pages at 20 ms: no message")
        TestRunner:assertEqual(FixedPage.rangeText(doc, 21, 50), through(50, 21))
        TestRunner:assertEqual(#seen.app, 50, "an update's new part is not read again")
        FixedPage.rangeText(seen.doc(50), 1, 1)
        TestRunner:assertEqual(#seen.app, 56, "another document is another one")
        local laid_out = seen.doc(3, nil, { is_reflowable = true, reflowable_font_size = 22 })
        FixedPage.rangeText(laid_out, 1, 3)
        FixedPage.rangeText(laid_out, 1, 3)
        TestRunner:assertEqual(#seen.app, 59)
        laid_out.reflowable_font_size = 24
        FixedPage.rangeText(laid_out, 1, 3)
        TestRunner:assertEqual(#seen.app, 62, "a text laid out by its font size is read as it is now")
    end)
    slowly({ none = true }, function(seen)
        local doc = seen.doc(8, function(p) return page({ string.rep(inLetters(p), 300 * 1024) }) end)
        FixedPage.rangeText(doc, 1, 8)
        collectgarbage()
        local first = #seen.app
        FixedPage.rangeText(doc, 1, 6)
        TestRunner:assertEqual(#seen.app, first, "two megabytes of it, six of these pages")
        FixedPage.rangeText(doc, 1, 8)
        TestRunner:assertTrue(#seen.app > first, "and no more")
    end)
end)

TestRunner:test("a child process has a file of its own, where the engine reads from the file", function()
    slowly({}, function(seen)
        for _i, provider in ipairs({ "djvulibre", "crengine", "picdocument" }) do
            TestRunner:assertEqual(FixedPage.ownFile({ provider = provider, _document = "x" }), true)
        end
        TestRunner:assertEqual(#seen.opened, 0, "these keep what they read to themselves")
        local doc = { provider = "mupdf", file = "/a.pdf", is_reflowable = true, _document = "the app's" }
        TestRunner:assertEqual(FixedPage.ownFile(doc), false, "laid out by the window it was opened in")
        doc.is_reflowable = false
        TestRunner:assertEqual(FixedPage.ownFile(doc), true)
        TestRunner:assertTrue(type(doc._document) == "table", "read from here on")
    end)
    slowly({ locked = true }, function()
        local doc = { provider = "mupdf", file = "/a.pdf", _document = "the app's" }
        TestRunner:assertEqual(FixedPage.ownFile(doc), false, "opened with a password nobody kept")
        TestRunner:assertEqual(doc._document, "the app's")
    end)
end)

TestRunner:test("every child process that reads the open book opens it anew", function()
    -- who starts one, and whether it reads the book the app has open
    local reads_book = { ["koassistant/request/fixed_page.lua"] = true, ["koassistant/tools/book_tools.lua"] = true,
        ["koassistant/xray/xray_browser.lua"] = true, ["koassistant/xray/xray_index.lua"] = true }
    local others = { "api/base", "api/openai_codex_oauth", "chat/chat_history_dialog", "images/image_generator", "request/gpt_query",
        "request/stream_handler", "storage/cloud_backup", "storage/cloud_sync", "storage/update_checker", "ui/backup_windows",
        "ui/waiting", "books/book_details", -- (which takes what KOReader holds of the open book)
        "xray/story_guide_ui" } -- (of an EPUB alone)
    for _i, name in ipairs(others) do reads_book["koassistant/" .. name .. ".lua"] = false end
    local list = assert(io.popen("ls '" .. PLUGIN_DIR .. "'/*.lua '" .. PLUGIN_DIR .. "'/koassistant/*/*.lua"))
    for path in list:lines() do
        local f = assert(io.open(path, "r"))
        local text = f:read("*a"):gsub("%-%-[^\n]*", "")
        f:close()
        local name = path:sub(#PLUGIN_DIR + 2)
        local starts = text:find("runInSubProcess[,%(]") or text:find("[rR]unInSubprocess%(") or text:find("Waiting%.beside%(")
            or text:find("%.child%(")
        if starts then
            TestRunner:assertTrue(reads_book[name] ~= nil, name .. " starts a child process: does it read the open book?")
            if reads_book[name] then
                TestRunner:assertTrue(text:find("ownFile%([%w%.]*doc%w*%)") ~= nil, name .. " reads the app's file")
            end
        end
    end
    list:close()
end)

TestRunner:test("a DOI in a DjVu, and one that runs over a line's end", function()
    local DOIResolver = require("koassistant.books.doi_resolver")
    TestRunner:assertEqual(DOIResolver.readFirstPage(djvu(1, function()
        return page({ "doi:10.1016/j.neuroimage.2023.119955" })
    end)), "10.1016/j.neuroimage.2023.119955")
    TestRunner:assertEqual(DOIResolver.readFirstPage(pdf(1, function()
        return page({ "10.1007/978-3-" }, { "030-12345-6_7", "Springer" })
    end)), "10.1007/978-3-030-12345-6_7")
end)

TestRunner:test("a page word by word: put together the pieces are its text, each with its printed word", function()
    local lines = page({ "“", 0, "Don’", 0, "t", "go,”", "she", "said", "exam-" }, { "ple", "of", "林", 0, "冲", 0, "。" })
    local doc = pdf(1, function() return lines end)
    local pieces, text = FixedPage.pieces(doc, 1), {}
    for i, piece in ipairs(pieces) do text[i] = piece.text end
    TestRunner:assertEqual(table.concat(text, "|"), "“|Don’|t |go,” |she |said |exam|ple |of |林|冲|。")
    TestRunner:assertEqual(table.concat(text), FixedPage.text(doc, 1))
    TestRunner:assertTrue(pieces[7].word == lines[1][7] and pieces[8].word == lines[2][1],
        "a word the print broke is two of them, each where it is printed")
    -- its paragraphs too: the index counts its places in the one text, the underlines read the other
    doc, text = pdf(1, function() return page(table.unpack(TWO)) end), {}
    for i, piece in ipairs(FixedPage.pieces(doc, 1)) do text[i] = piece.text end
    TestRunner:assertEqual(table.concat(text), TWO_TEXT)
    TestRunner:assertEqual(FixedPage.text(doc, 1), TWO_TEXT)
    text = {}
    for i, piece in ipairs(FixedPage.pieces(doc, 1, { 1 })) do text[i] = piece.text end
    TestRunner:assertEqual(table.concat(text), "gotten toll down.\nNobody asked him what it was for.", "without its first line")
    TestRunner:assertEqual(FixedPage.text(doc, 1, { 1 }), table.concat(text))
    TestRunner:assertEqual(#FixedPage.pieces(pdf(1, function() return page({ NONE:rep(4), "a" }) end), 1), 0, "letters missing: none")
    TestRunner:assertEqual(#FixedPage.pieces(pdf(1, function() return nil end), 1), 0, "a picture: none")
end)

-- Pages of eight printed lines: `outer(p)` = the first and the last of them, the rest is the page's own
-- but for one line that stands on every page. Its last line ends early, unless the text `runs_on`
local function headed(total, outer, broken, runs_on)
    return pdf(total, function(p)
        if p == broken then error("cannot open page #" .. p) end
        local first, last = outer(p)
        local n = inLetters(p)
        return page(first, { "bread" .. n, "and", "salt" }, { "oil" .. n, "and", "wood" }, { "he", "said", "nothing", "more" },
            { "wine" .. n, "for", "two" }, { "beer" .. n, "for", "all" },
            runs_on and { "corn" .. n, "and", "oats", "or" } or { "corn" .. n, "too." }, last)
    end)
end
local function bodies(doc, first, last)
    local out, left = {}, {}
    FixedPage.eachBody(doc, first, last, function(p, text, left_out)
        out[#out + 1] = p .. ": " .. text
        left[#left + 1] = p .. ":" .. (left_out and table.concat(left_out, ".") or "")
        local ok, again = pcall(FixedPage.text, doc, p, left_out)
        TestRunner:assertEqual(text, ok and again or "", "read again it is the same text")
        local same, body = pcall(FixedPage.body, doc, p)
        TestRunner:assertEqual(text, same and body or "", "and so is the page in front of the reader")
    end)
    return out, table.concat(left, " ")
end

TestRunner:test("what a book prints over and under the text of its pages is no part of what is read there (B1117)", function()
    local doc = headed(12, function(p)
        if p % 2 == 0 then return { tostring(p), "The", "Long", "Road" }, { "Printed", "in", "Ulm" } end
        return { "THE", "FERRY", tostring(p) }, { tostring(p) }
    end)
    local out, left = bodies(doc, 1, 12)
    TestRunner:assertEqual(left, "1:1.8 2:1 3:1.8 4:1.8 5:1.8 6:1.8 7:1.8 8:1.8 9:1.8 10:1.8 11:1.8 12:1.8",
        "a line without the page's number stays where it stands for the first time")
    TestRunner:assertEqual(out[6], "6: breadh and salt oilh and wood he said nothing more wineh for two beerh for all cornh too.",
        "what is said on every page inside it stays")
    TestRunner:assertTrue(FixedPage.text(doc, 6):find("^6 The Long Road breadh") ~= nil, "the page's whole text has them")
    -- whatever run is asked for: a few pages in the middle of the book, its last one
    TestRunner:assertEqual(select(2, bodies(doc, 6, 7)), "6:1.8 7:1.8")
    TestRunner:assertEqual(select(2, bodies(doc, 12, 12)), "12:1.8")
    -- the text of a run of them, and of the one in front of the reader (Translate Page)
    local ex = extractor(doc, 6)
    local text = ex:getPageRangeText(5, 7).text
    TestRunner:assertEqual(text, (out[5] .. "\n" .. out[6] .. "\n" .. out[7]):gsub("%f[%d]%d: ", ""))
    doc.configurable, doc.getPageTextBoxes = {}, doc.getPageText
    local seen = ex:getVisiblePageText()
    TestRunner:assertEqual(seen.text, (out[6]:gsub("^6: ", "")))
    TestRunner:assertEqual(seen.char_count, #seen.text)
    doc.configurable.forced_ocr = 1
    TestRunner:assertEqual(ex:getVisiblePageText().text, "", "KOReader's Forced OCR on: the page's words are not to be believed")
end)

TestRunner:test("a chapter's title over its pages stays once, on the first of them, unless the text goes on across it", function()
    local function chapters(runs_on)
        return headed(16, function(p)
            return { p <= 8 and "Ferry" or "Storm", p <= 8 and "Night" or "Morning" }, { tostring(p) }
        end, nil, runs_on)
    end
    TestRunner:assertEqual(select(2, bodies(chapters(false), 7, 10)), "7:1.8 8:1.8 9:8 10:1.8")
    TestRunner:assertEqual(select(2, bodies(chapters(true), 7, 10)), "7:1.8 8:1.8 9:1.8 10:1.8",
        "over a paragraph's middle it is printed like any other")
end)

TestRunner:test("a short document, a page that cannot be read, and pages that are no lines", function()
    local function same() return { "The", "Long", "Road" }, { "end" } end
    TestRunner:assertEqual(select(2, bodies(headed(4, same), 1, 4)), "1: 2:1.8 3:1.8 4:1.8")
    TestRunner:assertEqual(select(2, bodies(headed(2, same), 1, 2)), "1: 2:", "two pages tell nothing")
    local doc, out, left = headed(12, same, 6), nil, nil
    local said = warnings(function() out, left = bodies(doc, 5, 8) end)
    TestRunner:assertEqual(left, "5:1.8 6: 7:1.8 8:1.8")
    TestRunner:assertEqual(out[2]:sub(1, 3), "6: ", "it costs its own text")
    TestRunner:assertTrue(#said == 1 and said[1]:find("cannot open page #6", 1, true) ~= nil, "one line in the log")
    -- a document that answers with a text instead of lines, a picture, a blank page
    local odd = pdf(9, function(p) return p % 3 == 0 and "plain text" or p % 3 == 1 and {} or nil end)
    TestRunner:assertEqual(table.concat(bodies(odd, 1, 3), "/"), "1: /2: /3: plain text")
end)

-- Pages of fourteen lines nobody else has, with what stands up the margin: beside(p) = its words, nil for
-- none; the last line breaks off in a word, and the next page goes on with it
local STRIP = { "ferry-press.example/books", "Rows", "12:", "4" }
local function stripped(total, beside, outer)
    return pdf(total, function(p)
        local rows = {}
        for r = 1, 14 do
            rows[r] = { r == 1 and "gotten" or "row" .. inLetters(r), "of", "page" .. inLetters(p), "says", "this", "of", r == 14 and "for-" or "them" }
        end
        if outer then
            table.insert(rows, 1, { "THE", "FERRY", "BOOK" })
            rows[#rows + 1] = { tostring(p + 3) }
        end
        local lines, y, up = page(table.unpack(rows)), 200, {}
        for i, word in ipairs(beside(p) or {}) do
            up[i] = { word = word, x0 = 240, x1 = 250, y0 = y - 5 * #word, y1 = y }
            y = y - 5 * #word - 3
        end
        if up[1] then lines[#lines + 1] = up end
        return lines
    end)
end

TestRunner:test("what is printed up the margin is no part of the text, and the paragraph goes on past it (B1137)", function()
    local doc = stripped(12, function(p) return p > 2 and STRIP or nil end)
    TestRunner:assertEqual(select(2, bodies(doc, 1, 5)), "1: 2: 3:15 4:15 5:15")
    TestRunner:assertTrue(FixedPage.text(doc, 4):find("ferry-press.example/books Rows 12: 4", 1, true) ~= nil, "it is in the page's own text")
    local text = FixedPage.rangeText(doc, 3, 5)
    TestRunner:assertEqual(select(2, text:gsub("says this of forgotten of page", "")), 2, "the word that was cut in two, twice: " .. text)
    TestRunner:assertEqual(text:find("\n", 1, true), nil, "one paragraph over three pages")
    TestRunner:assertEqual(text:find("ferry-press", 1, true), nil)
end)

TestRunner:test("which lines of a page whoever selects by hand does not mean (B1138)", function()
    local read = 0
    local function counted(...)
        local doc = stripped(...)
        local own = doc.getPageText
        doc.getPageText = function(...) read = read + 1; return own(...) end
        return doc, own
    end
    local function named(doc, own, p, over)
        local out = {}
        for i in pairs(FixedPage.notOfText(doc, p, own(doc, p), over) or {}) do out[#out + 1] = i end
        table.sort(out)
        return table.concat(out, ".")
    end
    -- a line of the title, fourteen of the text, the page's number, the address
    local doc, own = counted(12, function() return STRIP end, true)
    TestRunner:assertEqual(named(doc, own, 5), "17")
    TestRunner:assertEqual(read, 0, "an address says it by itself: no other page is read")
    TestRunner:assertEqual(named(doc, own, 5, true), "1.16.17", "over the page's end the title and the number too")
    TestRunner:assertTrue(read > 0 and read <= 8, "for which the pages around it are asked: " .. read)
    TestRunner:assertEqual(named(doc, own, 1, true), "1.16.17", "on the first page that has the title as well")
    read = 0
    TestRunner:assertEqual(named(doc, own, 5) .. " " .. named(doc, own, 5, true), "17 1.16.17")
    TestRunner:assertEqual(read, 0, "asked again it is known")
    doc, own = counted(12, function() return nil end)
    TestRunner:assertEqual(FixedPage.notOfText(doc, 5, own(doc, 5)), false, "a page with its text alone")
    TestRunner:assertEqual(read, 0)
    -- a word that every second page has: the pages around tell
    doc, own = counted(12, function(p) return p % 2 == 1 and { "KEEPERS" } or nil end)
    TestRunner:assertEqual(named(doc, own, 5) .. "/" .. named(doc, own, 6), "15/")
    TestRunner:assertTrue(read > 0, "and are read for it")
end)

TestRunner:test("whether KOReader finds text on a page, by its own test", function()
    local got = { [1] = { {}, {} }, [2] = { {} }, [3] = {} }
    local document = { configurable = {}, getPageTextBoxes = function(_self, p)
        if p == 5 then error("no such page") end
        return got[p]
    end }
    TestRunner:assertEqual(FixedPage.hasText(document, 1), true)
    TestRunner:assertEqual(FixedPage.hasText(document, 2), false, "a scanner's stamp")
    TestRunner:assertEqual(FixedPage.hasText(document, 3), false)
    TestRunner:assertEqual(FixedPage.hasText(document, 4), false, "a picture has no answer at all")
    TestRunner:assertEqual(FixedPage.hasText(document, 5), false, "a page that cannot be read")
    got[4] = { { { word = NONE:rep(4) } }, { { word = NONE:rep(9) } } }
    TestRunner:assertEqual(FixedPage.hasText(document, 4), false, "one whose letters are missing")
    -- the words are the file's all the same: KOReader draws a highlight there by them
    TestRunner:assertEqual(FixedPage.hasWords(document, 4), got[4])
    TestRunner:assertEqual(FixedPage.hasWords(document, 1), got[1])
    for p = 2, 5 do if p ~= 4 then TestRunner:assertEqual(FixedPage.hasWords(document, p), false, "page " .. p) end end
    -- (its own switch: the letters are read from the page's picture)
    document.configurable.forced_ocr = 1
    TestRunner:assertEqual(FixedPage.hasText(document, 1), false)
    TestRunner:assertEqual(FixedPage.hasWords(document, 1), false)
end)

TestRunner:test("one reader of a page-based document's words: nobody else loops over them", function()
    local found = {}
    local list = assert(io.popen("ls '" .. PLUGIN_DIR .. "'/*.lua '" .. PLUGIN_DIR .. "'/koassistant/*/*.lua"))
    for path in list:lines() do
        local f = assert(io.open(path, "r"))
        local n = 0
        for text in f:lines() do
            n = n + 1
            -- (an HTML widget's page is a page object, `page:getPageText()`, and another thing)
            local code = text:gsub("%-%-.*$", "")
            if code:find("[dD]oc%w*[:%.]getPageText[^%w]") or code:find("getPageTextBoxes") then
                local name = path:sub(#PLUGIN_DIR + 2)
                -- (right_to_left.lua puts right what KOReader hands out, for every reader of it)
                if name ~= "koassistant/request/fixed_page.lua" and name ~= "koassistant/request/right_to_left.lua" then
                    found[#found + 1] = name .. ":" .. n
                end
            end
        end
        f:close()
    end
    list:close()
    TestRunner:assertEqual(table.concat(found, ", "), "", "FixedPage.text or rangeText reads the page")
end)

return TestRunner:summary()
