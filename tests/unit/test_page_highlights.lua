-- KOReader's own selections and highlights on a page without text, and the highlight a
-- picked part of a page becomes (B1068, B1101; koassistant/ui/page_highlights.lua), around
-- stand-ins for KOReader's two functions:
--   * where it looks for the words of a page's picture it is given ours, while Read Pages
--     as Images is on for the open book, and a page is read once
--   * a highlight there is drawn where it was made, whatever the setting; on a page with
--     text that holds for a pick alone
--   * everything else, another document's pages included, stays KOReader's
-- What is seen of it on a page is a scenario's.
--
-- Run: lua tests/unit/test_page_highlights.lua  (or lua tests/run_tests.lua --unit)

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
local TestRunner = require("test_runner"):new()

-- What stands in here is taken off again at the end (one process runs every file)
local stood_in = {}
local function standIn(name, value)
    stood_in[#stood_in + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
    return value
end

print("\n=== KOReader's highlights on a page without text (page_highlights.lua) ===")

--------------------------------------------------------------------------------
-- KOReader, and what the module asks of ours
--------------------------------------------------------------------------------

local asked = {}                -- what KOReader's own two functions were called with
local function koreader(more)
    local Kopt = {
        getNativeTextBoxesFromScratch = function(_kopt, doc, page)
            asked[#asked + 1] = "words of " .. doc.file .. " " .. page
            return { "KOReader's words" }
        end,
        getPageBoxesFromPositions = function(_kopt, doc, page, pos0, pos1)
            asked[#asked + 1] = "boxes on " .. doc.file .. " " .. page .. " " .. tostring(pos0 ~= nil and pos1 ~= nil)
            return { "KOReader's boxes" }
        end,
    }
    for name, value in pairs(more or {}) do Kopt[name] = value or nil end
    return standIn("document/koptinterface", Kopt)
end

local kept = {}                 -- KOReader's cache of a document's things
standIn("document/doccache", {
    check = function(_self, key) return kept[key] end,
    insert = function(_self, key, item) kept[key] = item end,
})
standIn("cacheitem", { new = function(_self, o) assert(type(o.size) == "number", "KOReader's cache asks its size") return o end })

local mode, seen, opened, freed = "no_text", nil, 0, 0
standIn("koassistant.ui.page_hold", {
    mode = function() return mode end,
    seen = function(page) return seen and seen.page == page and seen or nil end,
})
local words = { { { x0 = 1 }, { x0 = 2 } }, { { x0 = 3 } } }
local function viewOf(page, what)
    return { page = page, finds = what ~= "cannot be looked at", textBoxes = function() return what == nil and words or nil end,
        free = function() freed = freed + 1 end }
end
local what_opens
standIn("koassistant.ui.page_capture", { open = function(_ui, page)
    opened = opened + 1
    return viewOf(page, what_opens)
end })
local has_words = false
standIn("koassistant.request.fixed_page", { hasWords = function() return has_words end })

local function reader(file, annotations)
    local doc = { file = file or "/b/scan.pdf", configurable = {} }
    return { ui = { paging = {}, document = doc, annotation = { annotations = annotations or {} } } }, doc
end

-- The module as KOReader's start has it
local function fresh()
    package.loaded["koassistant.ui.page_highlights"] = nil
    asked, kept, seen, opened, freed = {}, {}, nil, 0, 0
    mode, has_words, what_opens = "no_text", false, nil
    return require("koassistant.ui.page_highlights")
end
local function said()
    local all = table.concat(asked, "; ")
    asked = {}
    return all
end

--------------------------------------------------------------------------------
print("\n  [the words of a page]")

TestRunner:test("while the long press is on for the book KOReader is given our words, and a page is read once", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    local plugin, doc = reader()
    PageHighlights.install(plugin)
    TestRunner:assertEqual(Kopt:getNativeTextBoxesFromScratch(doc, 3), words)
    TestRunner:assertEqual(opened .. " " .. freed .. " " .. said(), "1 1 ", "the page was opened for it and closed again")
    TestRunner:assertEqual(Kopt:getNativeTextBoxesFromScratch(doc, 3), words)
    TestRunner:assertEqual(opened, 1, "KOReader's cache has them")
    -- a page the reader has touched is read already, and is not ours to close
    seen = viewOf(4)
    TestRunner:assertEqual(Kopt:getNativeTextBoxesFromScratch(doc, 4), words)
    TestRunner:assertEqual(opened .. " " .. freed, "1 1")
    mode = "always"
    TestRunner:assertEqual(Kopt:getNativeTextBoxesFromScratch(doc, 5), words, "on every page")
end)

TestRunner:test("off, where we find none, and for another document it finds them itself", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    local plugin, doc = reader()
    PageHighlights.install(plugin)
    local function own(d, page) return Kopt:getNativeTextBoxesFromScratch(d, page)[1] .. " | " .. said() end
    mode = "off"
    TestRunner:assertEqual(own(doc, 3), "KOReader's words | words of /b/scan.pdf 3")
    TestRunner:assertEqual(opened, 0, "nothing is read for it")
    mode = "no_text"
    for _i, none in ipairs({ "nothing on it", "cannot be looked at" }) do
        what_opens = none
        TestRunner:assertEqual(own(doc, 3), "KOReader's words | words of /b/scan.pdf 3", none)
        TestRunner:assertEqual(next(kept), nil)
    end
    TestRunner:assertEqual(opened .. " " .. freed, "2 2")
    what_opens = nil
    -- (a cover that is made in the background)
    TestRunner:assertEqual(own({ file = "/b/other.pdf", configurable = {} }, 1), "KOReader's words | words of /b/other.pdf 1")
    -- the setting is read at every page: turned on, no new start is needed
    TestRunner:assertEqual(Kopt:getNativeTextBoxesFromScratch(doc, 3), words)
end)

--------------------------------------------------------------------------------
print("\n  [where a highlight is drawn]")

-- A saved highlight: two places and the boxes it was made with
local function highlight(picked, page)
    local at = { page = page or 3, x = 10, y = 20, picked = picked }
    local to = { page = page or 3, x = 90, y = 20, picked = picked }
    return { drawer = "lighten", pos0 = at, pos1 = to, pboxes = { { x = 8, y = 12, w = 90, h = 16 } } }
end

TestRunner:test("on a page without text where it was made, whatever finds its words by then", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    local own, word, figure = highlight(), highlight("words"), highlight("part")
    local plugin, doc = reader(nil, { { page = 3, datetime = "a page bookmark" }, own, word, figure })
    PageHighlights.install(plugin)
    for _i, is in ipairs({ "no_text", "off" }) do
        mode = is
        for _k, item in ipairs({ own, word, figure }) do
            TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, item.pos0, item.pos1), item.pboxes, is)
        end
    end
    TestRunner:assertEqual(said(), "", "KOReader looks for nothing")
end)

TestRunner:test("on a page with text a pick alone: KOReader finds the words of its own highlights again", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    has_words = true
    local own, word, figure = highlight(), highlight("words"), highlight("part")
    local plugin, doc = reader(nil, { own, word, figure })
    PageHighlights.install(plugin)
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, own.pos0, own.pos1)[1], "KOReader's boxes")
    TestRunner:assertEqual(said(), "boxes on /b/scan.pdf 3 true", "asked as it was called")
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, word.pos0, word.pos1), word.pboxes)
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, figure.pos0, figure.pos1), figure.pboxes)
    TestRunner:assertEqual(said(), "")
end)

TestRunner:test("what is no saved highlight is KOReader's: a selection on its way, another document, one without boxes", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    local item, bare = highlight("words"), highlight("words")
    bare.pboxes = nil
    local plugin, doc = reader(nil, { item, bare })
    PageHighlights.install(plugin)
    -- (the same place, but not that highlight's own ends)
    local live = highlight("words")
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, live.pos0, live.pos1)[1], "KOReader's boxes")
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, bare.pos0, bare.pos1)[1], "KOReader's boxes")
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3)[1], "KOReader's boxes")
    local other = { file = "/b/other.pdf", configurable = {} }
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(other, 3, item.pos0, item.pos1)[1], "KOReader's boxes")
    TestRunner:assertEqual(#asked, 4)
end)

TestRunner:test("a highlight over two pages: each page's own part of it", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    local first, second = highlight(nil, 3), highlight(nil, 4)
    local over = { drawer = "lighten", pos0 = first.pos0, pos1 = second.pos1, pboxes = first.pboxes, ext = { [3] = first, [4] = second } }
    local plugin, doc = reader(nil, { over })
    PageHighlights.install(plugin)
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, first.pos0, first.pos1), first.pboxes)
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 4, second.pos0, second.pos1), second.pboxes)
end)

TestRunner:test("and one we picked over two pages, on pages with text too", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    has_words = true
    local first, second = highlight("words", 3), highlight("words", 4)
    second.pboxes = { { x = 5, y = 30, w = 40, h = 16 } }
    -- (as HighlightNote keeps it: its ends are copies of the parts')
    local over = { drawer = "lighten", pos0 = highlight("words", 3).pos0, pos1 = highlight("words", 4).pos1,
        ext = { [3] = first, [4] = second } }
    local plugin, doc = reader(nil, { over })
    PageHighlights.install(plugin)
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, first.pos0, first.pos1), first.pboxes)
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 4, second.pos0, second.pos1), second.pboxes)
    TestRunner:assertEqual(said(), "", "KOReader looks for nothing")
end)

TestRunner:test("where KOReader lays the page's text out anew its words are looked for there, and a figure is nowhere", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    local word, figure = highlight("words"), highlight("part")
    local plugin, doc = reader(nil, { word, figure })
    doc.configurable.text_wrap = 1
    PageHighlights.install(plugin)
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, word.pos0, word.pos1)[1], "KOReader's boxes")
    TestRunner:assertEqual(#asked, 1)
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, figure.pos0, figure.pos1), nil)
    TestRunner:assertEqual(#asked, 1)
end)

--------------------------------------------------------------------------------
print("\n  [the wrappers]")

TestRunner:test("put on once, for the book that is open; when it is closed everything is KOReader's again", function()
    local Kopt = koreader()
    local PageHighlights = fresh()
    local item = highlight("words")
    local first, doc = reader("/b/one.pdf", { item })
    local second, other = reader("/b/two.pdf")
    PageHighlights.install(first)
    local wrapped = Kopt.getPageBoxesFromPositions
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, item.pos0, item.pos1), item.pboxes)
    PageHighlights.forget()
    TestRunner:assertEqual(Kopt:getPageBoxesFromPositions(doc, 3, item.pos0, item.pos1)[1], "KOReader's boxes")
    TestRunner:assertEqual(Kopt:getNativeTextBoxesFromScratch(doc, 3)[1], "KOReader's words")
    PageHighlights.install(second)
    TestRunner:assertEqual(Kopt.getPageBoxesFromPositions, wrapped, "no second wrapper over the first")
    TestRunner:assertEqual(Kopt:getNativeTextBoxesFromScratch(other, 1), words)
    TestRunner:assertEqual(Kopt:getNativeTextBoxesFromScratch(doc, 3)[1], "KOReader's words", "the book that was open before")
end)

TestRunner:test("nothing is touched for a book whose text flows, and on a KOReader without these functions", function()
    local Kopt = koreader()
    local before = Kopt.getPageBoxesFromPositions
    fresh().install({ ui = { rolling = {}, document = { file = "/b/story.epub" } } })
    TestRunner:assertEqual(Kopt.getPageBoxesFromPositions, before)
    fresh().install({})
    TestRunner:assertEqual(Kopt.getPageBoxesFromPositions, before, "no book open")
    -- (every KOReader the plugin runs on has both: should one go, its pages are as it has them)
    Kopt = koreader({ getNativeTextBoxesFromScratch = false })
    before = Kopt.getPageBoxesFromPositions
    fresh().install((reader()))
    TestRunner:assertEqual(Kopt.getPageBoxesFromPositions, before)
end)

for i = #stood_in, 1, -1 do package.loaded[stood_in[i].name] = stood_in[i].value end
package.loaded["koassistant.ui.page_highlights"] = nil

return TestRunner:summary()
