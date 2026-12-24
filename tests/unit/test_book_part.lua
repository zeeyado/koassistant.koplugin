-- A part of the open book's text that goes with a typed message
-- (koassistant/ui/book_part.lua): what the question before it goes out calls
-- it, what the model is told it is, and the question before a long or a cut
-- text. The reading itself (KOReader's pages) is the headless scenario
-- s46_whole_text_in_a_chat; which pages a pick means is test_chip_scope.
--
-- Run: lua tests/unit/test_book_part.lua  (or lua tests/run_tests.lua --unit)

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
local Recorder = require("ui_recorder")

print("")
print(string.rep("=", 50))
print("  Unit Tests: a part of the book's text for a typed message")
print(string.rep("=", 50))

-- The extractor as this module uses it: what it was asked for, and an answer
local asked, answer, progress
local ContextExtractor = {
    currentPage = function() return 40 end,
    cutWords = function(from, to) return "cut: " .. from .. " to " .. to end,
}
function ContextExtractor:new(ui, settings)
    local o = { ui = ui, settings = settings }
    function o:getReadingProgress() return progress end
    function o:getFullDocumentText() asked = { "full", self.settings }; return answer end
    function o:getPageRangeText(from, to, options) asked = { "range", self.settings, from, to, options }; return answer end
    function o:getVisiblePageText() asked = { "page", self.settings }; return answer end
    return o
end
local kept = package.loaded["koassistant.request.context_extractor"]
package.loaded["koassistant.request.context_extractor"] = ContextExtractor
package.loaded["koassistant.ui.book_part"] = nil
local BookPart = require("koassistant.ui.book_part")

local ui = { document = { info = { number_of_pages = 100 } } }
local function reset()
    asked, answer, progress = nil, { text = "the words" }, { formatted = "40%", decimal = 0.4 }
end
local function read(pick, protected)
    return BookPart.read(pick, { ui = ui, features = { max_book_text_chars = 9, max_pdf_pages = 8 }, protected = protected })
end

print("\n  [What the question calls it]")

TestRunner:test("each pick by what it is", function()
    reset()
    local function words(pick)
        local kind, amount = BookPart.asked(pick, ui, {})
        return kind .. ": " .. amount
    end
    TestRunner:assertEqual(words({ kind = "page" }), "nearby_text: the text of your current page")
    TestRunner:assertEqual(words({ kind = "full" }), "book_text: the whole text of this book")
    TestRunner:assertEqual(words({ kind = "to_position" }), "book_text: text from this book, up to your position (40%)")
    TestRunner:assertEqual(words({ kind = "section", title = "Two" }), 'book_text: the text of "Two" from this book')
    TestRunner:assertEqual(words({ kind = "range", title = "One – Two" }), 'book_text: the text of "One – Two" from this book')
    TestRunner:assertEqual(words({ kind = "from_section", title = "Two" }), "book_text: text from this book, the scope you picked")
    TestRunner:assertEqual(words({ kind = "section" }), "book_text: text from this book, the scope you picked", "a heading without words")
    progress = nil
    TestRunner:assertEqual(words({ kind = "to_position" }), "book_text: text from this book, up to your reading position")
end)

print("\n  [What is read, and what the model is told it is]")

TestRunner:test("the whole text: by the reader's own two limits, as the whole", function()
    reset()
    local block = read({ kind = "full" }, false)
    TestRunner:assertEqual(asked[1], "full")
    TestRunner:assertEqual(asked[2].max_book_text_chars, 9)
    TestRunner:assertEqual(asked[2].max_pdf_pages, 8)
    TestRunner:assertEqual(block.label, "The whole text of the book:")
    TestRunner:assertEqual(block.text, "the words")
    TestRunner:assertEqual(block.kind, "book_text")
    TestRunner:assertEqual(block.cut, nil)
end)

TestRunner:test("a limit cut it: never called the whole, and the reader is told", function()
    reset()
    answer = { text = "[note]\n\nthe words", truncated = true, coverage_start = 30, coverage_end = 100 }
    local block = read({ kind = "full" }, false)
    TestRunner:assertEqual(block.label, "Text from the book:")
    TestRunner:assertEqual(block.cut, "cut: 30 to 100")
    local MessageHistory = require("koassistant.request.message_history")
    local history = MessageHistory:new(nil, nil)
    BookPart.tellCut(history, block)
    local above = history:createResultText(nil, { features = {} })
    TestRunner:assertTrue(above:find("The AI read part of this document: 30% to 100%.", 1, true) ~= nil,
        "and the chat says so above the answer: " .. above)
    history = MessageHistory:new(nil, nil)
    BookPart.tellCut(history, { text = "whole" })
    TestRunner:assertEqual(history.book_text_truncated, nil, "a whole text says nothing")
end)

TestRunner:test("protection on: with a yes to the unread part whole, without one up to the page", function()
    reset()
    TestRunner:assertEqual(read({ kind = "full", spoiler_consented = true }, true).label, "The whole text of the book:")
    TestRunner:assertEqual(asked[1], "full")
    local block = read({ kind = "full" }, true)
    TestRunner:assertEqual(asked[1] .. asked[3] .. "-" .. asked[4], "range1-40")
    TestRunner:assertEqual(block.label, "Text from the book, from the beginning to the reader's current position (40%):")
end)

TestRunner:test("the other picks: their pages, their names", function()
    reset()
    local function label(pick, protected) return read(pick, protected).label end
    TestRunner:assertEqual(label({ kind = "to_position" }),
        "Text from the book, from the beginning to the reader's current position (40%):")
    TestRunner:assertEqual(label({ kind = "from_section", start_page = 5, title = "Two" }),
        'Text from the book, from the start of the section "Two" to the reader\'s current position (40%):')
    TestRunner:assertEqual(label({ kind = "section", start_page = 5, end_page = 60, title = "Two" }, false),
        'Text of the section "Two" from the book:')
    TestRunner:assertEqual(asked[3] .. "-" .. asked[4], "5-60")
    TestRunner:assertEqual(label({ kind = "section", start_page = 5, end_page = 60, title = "Two" }, true),
        'Text of the section "Two" from the book, trimmed to the reader\'s current position (40%):')
    TestRunner:assertEqual(asked[3] .. "-" .. asked[4], "5-40")
    TestRunner:assertEqual(label({ kind = "range", start_page = 5, end_page = 60, from_title = "Two", to_title = "Six" }, false),
        'Text from the book, from the section "Two" through "Six":')
    TestRunner:assertEqual(label({ kind = "range", start_page = 5, end_page = 60, from_title = "Two", to_title = "Six" }, true),
        'Text from the book, from the section "Two" through "Six", trimmed to the reader\'s current position (40%):')
    TestRunner:assertEqual(label({ kind = "page" }), "Text of the reader's current page:")
    TestRunner:assertEqual(read({ kind = "page" }).kind, "nearby_text")
end)

TestRunner:test("a section's two headings go to the reading, and the reader's page while protection holds", function()
    reset()
    local from, upto = { title = "Two", page = 5 }, { title = "Three", page = 31 }
    local section = { kind = "section", start_page = 5, end_page = 30, title = "Two", starts_at = from, ends_at = upto }
    local function options(protected)
        read(section, protected)
        return asked[5]
    end
    local got = options(false)
    TestRunner:assertEqual(got.starts_at, from, "its own heading")
    TestRunner:assertEqual(got.ends_at, upto, "the next one")
    TestRunner:assertEqual(got.place, nil, "protection off: it ends where it ends")
    got = options(true)
    TestRunner:assertEqual(got.ends_at, upto, "a section the reader has behind them")
    TestRunner:assertEqual(got.place, 40, "with their page, past which nothing is read")
    section.end_page = 60
    got = options(true)
    TestRunner:assertEqual(got.starts_at, from, "one they are in: from its heading")
    TestRunner:assertEqual(got.ends_at, nil, "to their page")
    section.spoiler_consented = true
    got = options(true)
    TestRunner:assertEqual(got.ends_at, upto, "a yes to the unread part: whole")
    TestRunner:assertEqual(got.place, nil)
end)

TestRunner:test("nothing to send: why", function()
    reset()
    local function why(pick, protected) return tostring(select(2, read(pick, protected))) end
    TestRunner:assertEqual(why({ kind = "section", start_page = 50, end_page = 60 }, true), "beyond_position")
    TestRunner:assertEqual(why({ kind = "section" }, true), "nothing")
    answer = { text = "" }
    TestRunner:assertEqual(why({ kind = "full" }, false), "empty")
    TestRunner:assertEqual(why({ kind = "page" }, false), "page")
end)

print("\n  [The question before a long text]")

local function sizeQuestion(block, opts, plugin)
    local rec = Recorder.install()
    local went = 0
    opts = opts or {}
    opts.features, opts.smaller = opts.features or {}, "SMALLER"
    local up = BookPart.askSize(plugin, block, opts, function() went = went + 1 end)
    local dialog = rec.stack[#rec.stack]
    return {
        up = up, title = dialog and dialog.title or "", rows = dialog and table.concat(rec:texts(), " | ") or "",
        tap = function(text) rec:tap(text) end, went = function() return went end, over = function() rec:restore() end,
    }
end

TestRunner:test("a short text goes without one", function()
    local q = sizeQuestion({ text = "short" })
    q.over()
    TestRunner:assertEqual(q.up, false)
    TestRunner:assertEqual(q.went(), 0, "the caller sends it")
end)

TestRunner:test("a long one: its size, how to send less, Continue; and none where the reader turned it off", function()
    local text = string.rep("x", 500001)
    local q = sizeQuestion({ text = text })
    local rows, title = q.rows, q.title
    q.tap("Continue")
    q.over()
    TestRunner:assertEqual(q.up, true)
    TestRunner:assertEqual(rows, "Cancel | Continue")
    TestRunner:assertTrue(title:find("~500K characters (~125K-250K tokens)", 1, true) ~= nil and title:find("SMALLER", 1, true) ~= nil, title)
    TestRunner:assertEqual(q.went(), 1)
    q = sizeQuestion({ text = text }, { features = { suppress_large_extraction_warning = true } })
    q.over()
    TestRunner:assertEqual(q.up, false)
end)

TestRunner:test("more than the model takes: named, whatever the size", function()
    local q = sizeQuestion({ text = string.rep("x", 60000) }, { provider = "openai", model = "gpt-4" })
    q.over()
    local exceeded = require("koassistant.request.model_constraints").checkContextWindow("openai", "gpt-4", 60000)
    TestRunner:assertEqual(q.up, exceeded and true or false)
    if exceeded then TestRunner:assertTrue(q.title:find("exceeds the current model's context window", 1, true) ~= nil, q.title) end
end)

TestRunner:test("a cut one: what goes, the way to the limit, and the part it is; none where the reader turned it off", function()
    local opened
    local plugin = { onKOAssistantSettings = function(_self, id) opened = id end }
    local q = sizeQuestion({ text = "short", cut = "ONLY A PART" }, nil, plugin)
    local rows, title = q.rows, q.title
    q.tap("Change the limit…")
    q.over()
    TestRunner:assertEqual(rows, "Cancel | Change the limit… | Send this part")
    TestRunner:assertEqual(title:sub(1, 11), "ONLY A PART")
    TestRunner:assertEqual(title:find("Large text", 1, true), nil, "not long: nothing about its size")
    TestRunner:assertEqual(opened, "text_extraction")
    TestRunner:assertEqual(q.went(), 0, "nothing is sent on the way to the limit")
    q = sizeQuestion({ text = "short", cut = "ONLY A PART" }, { features = { suppress_truncation_warning = true } }, plugin)
    q.over()
    TestRunner:assertEqual(q.up, false)
end)

package.loaded["koassistant.request.context_extractor"] = kept
package.loaded["koassistant.ui.book_part"] = nil

print("")
print(string.rep("-", 50))
TestRunner:summary()
return TestRunner.failed == 0
