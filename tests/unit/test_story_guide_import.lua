-- A story guide lined up with an OPEN book (koassistant/xray/story_guide_import.lua, B840):
-- where each chapter of the guide ends in the copy, kept as a place in the text, and the page
-- of whatever layout the book has now from which a reader has passed it.
--
-- The book is the unit fixture's invented text behind a stand-in document (a text cut into
-- pages, tests/lib/paged_text_doc.lua): the same text with other cuts is the same book at
-- another font size. The real page engine is tests/scenarios/s18_story_guide.lua.
--
-- Run: lua tests/unit/test_story_guide_import.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")
-- The question about a book's end measures the screen. The suite runs every file in one
-- process and earlier files leave a device without one: this file's own, put back at its end.
local device_before = package.loaded["device"]
package.loaded["device"] = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end } }

local TestRunner = require("test_runner"):new()
local StoryGuide = require("koassistant.xray.story_guide")
local Import = require("koassistant.xray.story_guide_import")
local Doc = require("paged_text_doc")

local function readFile(name)
    local f = assert(io.open(plugin_dir .. "/tests/fixtures/story_guide/" .. name, "rb"))
    local content = f:read("*a")
    f:close()
    return content
end

-- the book's parts: a "## " line opens one (the first is the edition's own pages)
local PARTS = {}
for line in readFile("book.txt"):gmatch("[^\n]*\n") do
    if line:sub(1, 3) == "## " then PARTS[#PARTS + 1] = "" end
    PARTS[#PARTS] = PARTS[#PARTS] .. line
end
local TEXT = table.concat(PARTS)
local GUIDE = assert(StoryGuide.read(readFile("guide.json")))

local function partStart(n)
    local bytes = 0
    for i = 1, n - 1 do bytes = bytes + #PARTS[i] end
    return bytes
end
local PART_STARTS = { 0, partStart(2), partStart(3), partStart(4), partStart(5) }

TestRunner:test("readBook: how the guide fits, and a place in the text for each chapter's end", function()
    local doc = Doc.new(TEXT, Doc.cuts(TEXT, PART_STARTS, 150))
    local result = Import.readBook(doc, GUIDE)
    TestRunner:assertEqual(result.fit.fit, "fits", "the same text")
    TestRunner:assertEqual(result.fit.found, result.fit.marks, "every landmark")
    TestRunner:assertEqual(result.fit.letters, GUIDE.book.letters, "the copy's letters")
    TestRunner:assertEqual(result.fit.anchors, nil, "the lining-up itself is not handed on")
    TestRunner:assertEqual(result.pages, doc.info.number_of_pages, "the pages read")
    TestRunner:assertEqual(#result.chapters, 4, "the guide's four chapters")
    for i = 1, 3 do
        TestRunner:assertEqual(result.chapters[i].xp, Doc.pointer(partStart(i + 2)), "chapter " .. i .. " ends where the next one starts")
        TestRunner:assertTrue(result.chapters[i].exact, "a page starts there")
    end
    TestRunner:assertEqual(result.chapters[4].xp, nil, "the last chapter ends with the book: no place a page could start at")
    TestRunner:assertEqual(result.chapters[4].page, nil, "and no page")
end)

TestRunner:test("readBook: a page with no start of its own stands where the next one does", function()
    -- an empty page (no start) right where the second chapter's end is
    local cuts = Doc.cuts(TEXT, PART_STARTS, 150)
    local at
    for page, bytes in ipairs(cuts) do
        if bytes == partStart(4) then at = page end
    end
    table.insert(cuts, at, partStart(4))
    local doc = Doc.new(TEXT, cuts, { no_start = { [at] = true } })
    local result = Import.readBook(doc, GUIDE)
    TestRunner:assertEqual(result.fit.fit, "fits", "the same text")
    TestRunner:assertEqual(result.chapters[2].page, at + 1, "the page after the one without a start")
    TestRunner:assertEqual(result.chapters[2].xp, Doc.pointer(partStart(4)), "and its place")
end)

TestRunner:test("readBook: a document with fixed pages is not read", function()
    local result, why = Import.readBook(Doc.new(TEXT, { 0, 300 }, { paged = true }), GUIDE)
    TestRunner:assertEqual(result, nil, "nothing")
    TestRunner:assertEqual(why, "paged", "and why")
end)

TestRunner:test("pagesNow: the same layout gives the same pages", function()
    local doc = Doc.new(TEXT, Doc.cuts(TEXT, PART_STARTS, 150))
    local result = Import.readBook(doc, GUIDE)
    local pages, stale = Import.pagesNow(doc, result.chapters)
    for i = 1, 3 do TestRunner:assertEqual(pages[i], result.chapters[i].page, "chapter " .. i) end
    TestRunner:assertEqual(pages[4], false, "the last chapter is passed by no page")
    TestRunner:assertFalse(stale, "nothing to line up again")
end)

TestRunner:test("pagesNow: in another layout, the first page that starts at or after the kept place", function()
    local result = Import.readBook(Doc.new(TEXT, Doc.cuts(TEXT, PART_STARTS, 150)), GUIDE)
    -- larger letters: pages cut by length alone, so the kept places fall inside pages
    local cuts = Doc.cuts(TEXT, { 0 }, 110)
    local pages, stale = Import.pagesNow(Doc.new(TEXT, cuts), result.chapters)
    TestRunner:assertFalse(stale, "the places are still in the book")
    local inside = 0
    for i = 1, 3 do
        local kept = partStart(i + 2)
        local page = pages[i]
        TestRunner:assertTrue(page and cuts[page] >= kept, "the page starts at or after the place (chapter " .. i .. ")")
        TestRunner:assertTrue(cuts[page - 1] < kept, "and the page before it does not (chapter " .. i .. ")")
        if cuts[page] > kept then inside = inside + 1 end
    end
    TestRunner:assertTrue(inside >= 2, "the places fall inside pages in this layout (" .. inside .. ")")
end)

TestRunner:test("pagesNow: a place inside the last page is passed by no page; a place that left the book is stale", function()
    local doc = Doc.new(TEXT, { 0, 400, 800 })
    local pages, stale = Import.pagesNow(doc, { { xp = Doc.pointer(400) }, { xp = Doc.pointer(900) }, {} })
    TestRunner:assertEqual(pages[1], 2, "a place a page starts at")
    TestRunner:assertEqual(pages[2], false, "inside the last page")
    TestRunner:assertEqual(pages[3], false, "a chapter with no place")
    TestRunner:assertFalse(stale, "neither is a reason to line up again")
    local _pages, gone = Import.pagesNow(doc, { { xp = Doc.pointer(#TEXT + 500) } })
    TestRunner:assertTrue(gone, "a place beyond the text: the book changed")
    local _pages2, odd = Import.pagesNow(doc, { { xp = "/body/DocFragment[9]/body/p[1]/text().0" } })
    TestRunner:assertTrue(odd, "a place this document does not know")
end)

TestRunner:test("lastPassed: the last chapter finished on a page", function()
    local pages = { 4, 9, 9, false }
    TestRunner:assertEqual(Import.lastPassed(pages, 1), 0, "none yet")
    TestRunner:assertEqual(Import.lastPassed(pages, 3), 0, "the page before the first end's page")
    TestRunner:assertEqual(Import.lastPassed(pages, 4), 1, "from that page on")
    TestRunner:assertEqual(Import.lastPassed(pages, 9), 3, "two chapters that end on one page")
    TestRunner:assertEqual(Import.lastPassed(pages, 500), 3, "a chapter that ends with the book is never passed by a page")
    TestRunner:assertEqual(Import.lastPassed({ false, 6 }, 7), 2, "a chapter whose place was lost counts as passed with a later one")
end)

package.loaded["device"] = device_before
return TestRunner:summary()
