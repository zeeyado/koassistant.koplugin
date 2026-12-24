-- A text that one of the reader's two limits cut says so (B1058).
--
-- Settings → Privacy & Data → Text Extraction has two limits. Max Text Characters told the AI and
-- the reader when it left out a part. Max Pages (PDF, DjVu, comics) said nothing: of a PDF longer
-- than it the first pages stayed out of every whole-document run, and nobody was told. And a
-- section over the character limit was announced as "0%–0% of the document".
--
-- Every text now goes out through ContextExtractor.tellCut, and the reader's words are
-- ContextExtractor.cutWords. Pages the reader hid (Hidden Flows) are never read, so they do not
-- count towards Max Pages.
--
-- Run: lua tests/unit/test_text_limits.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local util = require("util")
local before = rawget(util, "getFormattedSize")
-- (KOReader's own: a comma between the thousands)
util.getFormattedSize = function(size)
    local s = tostring(size):reverse():gsub("(%d%d%d)", "%1,")
    return (s:reverse():gsub("^,", ""))
end

local TestRunner = require("test_runner"):new()
local ContextExtractor = require("koassistant.request.context_extractor")

-- A book of fixed pages, each saying its number; `hidden` = the pages out of the main flow
local function extractor(pages, limits, opts)
    opts = opts or {}
    local hidden = opts.hidden
    local doc = {
        info = { number_of_pages = pages, has_pages = true },
        getPageText = function(_d, p) return opts.blank and "" or "page" .. p .. "." end,
    }
    if hidden then
        local function flow(p) return hidden(p) and 1 or 0 end
        doc.hasHiddenFlows = function() return true end
        doc.getPageFlow = function(_d, p) return flow(p) end
        doc.getTotalPagesInFlow = function()
            local n = 0
            for p = 1, pages do n = n + (flow(p) == 0 and 1 or 0) end
            return n
        end
        doc.getPageNumberInFlow = function(_d, page)
            local n = 0
            for p = 1, page do n = n + (flow(p) == 0 and 1 or 0) end
            return n
        end
    end
    limits.enable_book_text_extraction = true
    return ContextExtractor:new({ document = doc, view = { state = { page = opts.at or pages } } }, limits)
end
-- The first and the last page a text holds
local function span(text)
    local first, last
    for p in text:gmatch("page(%d+)%.") do first = first or tonumber(p); last = tonumber(p) end
    return tostring(first) .. "-" .. tostring(last)
end
local function by(result)
    local c = result.cut_by or {}
    return (c.pages and "pages " .. c.pages or "") .. (c.pages and c.chars and ", " or "")
        .. (c.chars and "characters " .. c.chars or "")
end
local function expect(result, want)
    TestRunner:assertEqual(span(result.text), want.pages, "the pages in the text")
    TestRunner:assertEqual(result.truncated, want.cut ~= nil, "marked as cut")
    TestRunner:assertEqual(by(result), want.cut or "", "the limit that cut it")
    if want.cut then
        TestRunner:assertEqual(result.coverage_start .. "-" .. result.coverage_end, want.covers, "the part it covers")
        if want.notice then
            TestRunner:assertEqual(result.text:sub(1, #want.notice), want.notice, "what the AI is told")
        end
    else
        TestRunner:assertEqual(result.text:find("[", 1, true), nil, "no notice for the AI")
    end
end

print("\n  [A text over a limit (B1058)]")

TestRunner:test("the whole of a PDF longer than Max Pages: the last pages, and both are told", function()
    expect(extractor(60, { max_pdf_pages = 30 }):getFullDocumentText(), { pages = "31-60", cut = "pages 30",
        covers = "50-100", notice = "[Document text covers ~50%-100%. Earlier content truncated" })
end)

TestRunner:test("a PDF exactly as long as the limit is whole", function()
    expect(extractor(30, { max_pdf_pages = 30 }):getFullDocumentText(), { pages = "1-30" })
    expect(extractor(60, { max_pdf_pages = 30 }, { at = 30 }):getBookText(), { pages = "1-30" })
end)

TestRunner:test("up to the reader's place, and the new text of an update", function()
    expect(extractor(60, { max_pdf_pages = 30 }, { at = 45 }):getBookText(), { pages = "16-45", cut = "pages 30",
        covers = "25-75", notice = "[Book text covers ~25%-75%." })
    expect(extractor(60, { max_pdf_pages = 30 }):getBookTextRange(10 / 60, 1), { pages = "31-60", cut = "pages 30",
        covers = "50-100", notice = "[New content covers ~50%-100%." })
end)

TestRunner:test("a page more than the limit is never told as \"from 0%\"", function()
    expect(extractor(2001, { max_pdf_pages = 2000 }):getFullDocumentText(),
        { pages = "2-2001", cut = "pages 2000", covers = "1-100" })
end)

TestRunner:test("hidden pages do not count: twenty hidden at the end of fifty leave thirty to read", function()
    local appendix = { hidden = function(p) return p > 30 end }
    expect(extractor(50, { max_pdf_pages = 30 }, appendix):getFullDocumentText(), { pages = "1-30" })
    expect(extractor(50, { max_pdf_pages = 20 }, appendix):getFullDocumentText(),
        { pages = "11-30", cut = "pages 20", covers = "34-100" })
end)

TestRunner:test("the characters cut, and the two limits together", function()
    local r = extractor(60, { max_book_text_chars = 200 }):getFullDocumentText()
    TestRunner:assertEqual(by(r), "characters 200")
    TestRunner:assertTrue(r.coverage_start > 50 and r.coverage_end == 100, "its end is kept")
    r = extractor(60, { max_pdf_pages = 30, max_book_text_chars = 100 }):getFullDocumentText()
    TestRunner:assertEqual(by(r), "pages 30, characters 100")
    TestRunner:assertTrue(r.coverage_start > 75, "less than either limit alone would leave: from " .. r.coverage_start .. "%")
end)

TestRunner:test("a section has no page limit, and says which part of the document is sent", function()
    expect(extractor(60, { max_pdf_pages = 10 }):getPageRangeText(21, 40), { pages = "21-40" })
    local r = extractor(60, { max_book_text_chars = 80 }):getPageRangeText(31, 60)
    TestRunner:assertEqual(by(r), "characters 80")
    TestRunner:assertTrue(r.coverage_start > 50 and r.coverage_end == 100,
        "until B1058 it was 0% to 0%: " .. tostring(r.coverage_start) .. "-" .. tostring(r.coverage_end))
end)

TestRunner:test("a scan longer than the limit holds no text, and no notice makes it look as if it did", function()
    local r = extractor(60, { max_pdf_pages = 30 }, { blank = true }):getFullDocumentText()
    TestRunner:assertEqual(r.char_count, 0, "the question about a file without text goes by this")
    TestRunner:assertEqual(r.truncated, false)
end)

TestRunner:test("what the run is handed: the part and the limit, for the text up to a place and for the whole", function()
    local ex = extractor(60, { max_pdf_pages = 30 }, { at = 45 })
    local data = ex:extractForAction({ use_book_text = true, prompt = "{book_text_section}" })
    TestRunner:assertEqual(data.book_text_truncated and data.book_text_coverage_start .. " " .. data.book_text_cut_by.pages, "25 30")
    data = ex:extractForAction({ use_book_text = true, prompt = "{document_context_section}" })
    TestRunner:assertEqual(data.full_document_truncated and data.full_document_coverage_start .. " " .. data.full_document_cut_by.pages, "50 30")
end)

TestRunner:test("the reader's words name the limit as the settings do", function()
    TestRunner:assertEqual(ContextExtractor.cutWords(43, 100, { pages = 2000 }),
        "Only part of the text would be sent: from 43% to 100% of this document. The rest is over your limit: Max Pages (2,000).")
    TestRunner:assertEqual(ContextExtractor.cutWords(60, 100, { pages = 2000, chars = 4000000 }):match("over your limit: (.*)"),
        "Max Pages (2,000), Max Text Characters (4,000,000).")
end)

rawset(util, "getFormattedSize", before)

return TestRunner:summary()
