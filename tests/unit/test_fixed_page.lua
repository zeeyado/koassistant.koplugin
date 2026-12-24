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

TestRunner:test("one printed line by itself (Translate Page keeps the lines apart)", function()
    TestRunner:assertEqual(FixedPage.lineText(line(1, { "She", "won’", 0, "t", "exam-" })), "She won’t exam-", "its end is left as printed")
    TestRunner:assertEqual(FixedPage.lineText({}), "")
    local doc = { getTextBoxes = function() return page({ "She", "won’", 0, "t", "exam-" }, { "ple" }) end }
    local got = ContextExtractor:new({ document = doc, view = { state = { page = 1 } } }, {}):getVisiblePageText()
    TestRunner:assertEqual(got.text, "She won’t exam-\nple")
    TestRunner:assertEqual(got.printed_lines, true)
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
local function numbered(p) return page({ "Text", "of", "page", tostring(p) .. "." }) end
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
    TestRunner:assertEqual(ex:getBookText().text, "Text of page 1.\nText of page 2.\nText of page 3.", "up to the reader")
    TestRunner:assertEqual(ex:getFullDocumentText().text:sub(-16), "\nText of page 4.", "the whole book")
    TestRunner:assertEqual(ex:getPageRangeText(2, 3).text, "Text of page 2.\nText of page 3.", "a section")
    TestRunner:assertEqual(ex:getBookTextRange(0.5, 1).text, "Text of page 2.\nText of page 3.\nText of page 4.", "what was read since")
end)

TestRunner:test("a page that cannot be loaded costs its own text, not the book's", function()
    local doc = pdf(5, function(p)
        if p == 3 then error("cannot open page #3") end
        return numbered(p)
    end)
    local ex = extractor(doc)
    local said = warnings(function()
        local whole = ex:getFullDocumentText()
        TestRunner:assertEqual(whole.text, "Text of page 1.\nText of page 2.\nText of page 4.\nText of page 5.")
        TestRunner:assertEqual(whole.char_count, #whole.text)
    end)
    TestRunner:assertEqual(#said, 1, "one line in the log for the range")
    TestRunner:assertTrue(said[1]:find("1 of 5", 1, true) ~= nil and said[1]:find("cannot open page #3", 1, true) ~= nil, said[1])
    said = warnings(function()
        TestRunner:assertEqual(ex:getBookText().char_count > 0, true)
        TestRunner:assertEqual(ex:getPageRangeText(3, 4).text, "Text of page 4.")
        TestRunner:assertEqual(ex:getPageRangeText(3, 3).char_count, 0, "a range of that page alone is empty")
        TestRunner:assertEqual(ex:getBookTextRange(0.6, 0.8).text, "Text of page 4.")
    end)
    TestRunner:assertEqual(#said, 4)
end)

TestRunner:test("the pages the reader has hidden are left out", function()
    local doc = pdf(4, numbered, { hasHiddenFlows = function() return true end,
        getPageFlow = function(_self, p) return p == 2 and 1 or 0 end })
    TestRunner:assertEqual(FixedPage.rangeText(doc, 1, 4), "Text of page 1.\nText of page 3.\nText of page 4.")
end)

TestRunner:test("a byte budget stops the reading at the page that fills it", function()
    local read = 0
    local doc = pdf(50, function(p) read = read + 1; return numbered(p) end)
    TestRunner:assertEqual(FixedPage.rangeText(doc, 1, 50, 30), "Text of page 1.\nText of page 2.")
    TestRunner:assertEqual(read, 2, "no page more is read")
end)

TestRunner:test("a DOI in a DjVu, and one that runs over a line's end", function()
    local DOIResolver = require("koassistant.books.doi_resolver")
    TestRunner:assertEqual(DOIResolver.extractDOIFromPage(djvu(1, function()
        return page({ "doi:10.1016/j.neuroimage.2023.119955" })
    end)), "10.1016/j.neuroimage.2023.119955")
    TestRunner:assertEqual(DOIResolver.extractDOIFromPage(pdf(1, function()
        return page({ "10.1007/978-3-" }, { "030-12345-6_7", "Springer" })
    end)), "10.1007/978-3-030-12345-6_7")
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
    -- (its own switch: the letters are read from the page's picture)
    document.configurable.forced_ocr = 1
    TestRunner:assertEqual(FixedPage.hasText(document, 1), false)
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
                if name ~= "koassistant/request/fixed_page.lua" then found[#found + 1] = name .. ":" .. n end
            end
        end
        f:close()
    end
    list:close()
    TestRunner:assertEqual(table.concat(found, ", "), "", "FixedPage.text or rangeText reads the page")
end)

return TestRunner:summary()
