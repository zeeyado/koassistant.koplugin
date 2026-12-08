-- A book read page by page (ContextExtractor.pageTexts): the pages together are the whole text,
-- nothing twice and nothing left out, also where the engine has no start for a page or cannot
-- tell the book's end. Both were measured in the real engine (a MOBI whose last page has no
-- start: its last 30 letters went missing from a plain page-by-page read; an AZW3 whose last
-- page is a picture); tests/scenarios/s18_story_guide.lua holds the same on real pages.
--
-- Run: lua tests/unit/test_page_texts.lua  (or lua tests/run_tests.lua --unit)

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
-- The question about a book's end measures the screen. The suite runs every file in one
-- process and earlier files leave a device without one: this file's own, put back at its end.
local device_before = package.loaded["device"]
package.loaded["device"] = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } }

local TestRunner = require("test_runner"):new()
local ContextExtractor = require("koassistant.request.context_extractor")
local Doc = require("paged_text_doc")

local TEXT = "One two three four five. Six seven eight nine ten. Eleven twelve thirteen fourteen. The end."
local CUTS = { 0, 25, 51, 84 }

local function allPages(doc)
    local text_of, starts, total = ContextExtractor.pageTexts(doc)
    local pages = {}
    for page = 1, total do pages[page] = text_of(page) end
    return pages, starts, total
end

TestRunner:test("each page runs from its start to the next page's start, the last one to the book's end", function()
    local pages, starts, total = allPages(Doc.new(TEXT, CUTS))
    TestRunner:assertEqual(total, 4, "pages")
    TestRunner:assertEqual(pages[1], "One two three four five. ", "the first page")
    TestRunner:assertEqual(pages[4], "The end.", "the last page reaches the book's end")
    TestRunner:assertEqual(table.concat(pages), TEXT, "together they are the text")
    TestRunner:assertEqual(starts[3], Doc.pointer(51), "a page's start is handed over")
end)

TestRunner:test("a last page with no start: the page before it reads on to the book's end", function()
    local pages, starts = allPages(Doc.new(TEXT, { 0, 25, 51, 84, 84 }, { no_start = { [5] = true } }))
    TestRunner:assertEqual(pages[4], "The end.", "the last page with text keeps its text")
    TestRunner:assertEqual(pages[5], "", "the page without a start holds nothing")
    TestRunner:assertEqual(starts[5], false, "and is told to have no start")
    TestRunner:assertEqual(table.concat(pages), TEXT, "together they are the text")
end)

TestRunner:test("a page with no start in the middle: nothing twice, nothing left out", function()
    local pages = allPages(Doc.new(TEXT, { 0, 25, 25, 51, 84 }, { no_start = { [3] = true } }))
    TestRunner:assertEqual(pages[2], "Six seven eight nine ten. ", "the page before it reads to the next page that has a start")
    TestRunner:assertEqual(pages[3], "", "the page without a start holds nothing")
    TestRunner:assertEqual(table.concat(pages), TEXT, "together they are the text")
end)

TestRunner:test("where the engine cannot tell the book's end, the last page holds nothing", function()
    local pages = allPages(Doc.new(TEXT, CUTS, { no_end = true }))
    TestRunner:assertEqual(pages[4], "", "the last page")
    TestRunner:assertEqual(table.concat(pages), TEXT:sub(1, 84), "the pages before it are whole")
end)

TestRunner:test("the book's end is asked for once, and the reader's place is where it was", function()
    local doc = Doc.new(TEXT, CUTS)
    doc.page = 2
    local asked = 0
    local real = doc.getTextFromPositions
    doc.getTextFromPositions = function(...)
        asked = asked + 1
        return real(...)
    end
    local text_of = ContextExtractor.pageTexts(doc)
    text_of(4)
    text_of(4)
    TestRunner:assertEqual(asked, 1, "one question about the end")
    TestRunner:assertEqual(doc.page, 2, "the reader's page")
end)

TestRunner:test("a document with fixed pages is not read this way", function()
    TestRunner:assertEqual(ContextExtractor.pageTexts(Doc.new(TEXT, CUTS, { paged = true })), nil, "a PDF")
    TestRunner:assertEqual(ContextExtractor.pageTexts({ info = { number_of_pages = 0 } }), nil, "no pages")
    TestRunner:assertEqual(ContextExtractor.pageTexts(nil), nil, "no document")
end)

package.loaded["device"] = device_before
return TestRunner:summary()
