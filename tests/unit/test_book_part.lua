-- A part of the open book's text that goes with a typed message
-- (koassistant/ui/book_part.lua): what the question before it goes out calls
-- it, what the model is told it is, the question before a long or a cut text,
-- the list it is picked in and a part attached to a reply. The reading itself
-- (KOReader's pages) is the headless scenarios s46_whole_text_in_a_chat and
-- s53_book_text_attached; which pages a pick means is test_chip_scope.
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
local at_page, headings = 40, {}
local ContextExtractor = {
    currentPage = function() return at_page end,
    cutWords = function(from, to) return "cut: " .. from .. " to " .. to end,
    contents = function() return headings end,
    hasParts = function() return true end,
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

print("\n  [The list]")

-- The list as a window opens it, with a table of contents and the reader on
-- page 40 of a chapter that runs from 31 to 60. `picker` = what the section
-- picker answers, one entry a call (nil: the reader leaves it)
local FROM, UPTO = { title = "Two", page = 31 }, { title = "Three", page = 61 }
local CHAPTER = { title = "Two", start_page = 31, end_page = 60, starts_at = FROM, ends_at = UPTO }
local rec, picks, left, picker, asked_for
local function window(opts)
    picks, left, picker, asked_for = {}, 0, {}, {}
    headings, at_page = { FROM, UPTO }, 40
    reset()
    rec = Recorder.install()
    local plugin = {
        onKOAssistantSettings = function() end,
        _currentChapterInfo = function() return CHAPTER end,
        _showSectionPicker = function(_self, _action, o)
            asked_for[#asked_for + 1] = o.title
            local entry = table.remove(picker, 1)
            if entry then o.on_select(entry) else o.on_cancel() end
        end,
    }
    local o = {
        plugin = plugin, ui = ui, features = { enable_book_text_extraction = true }, provider = "openai",
        path = "/b/one.epub", none = "NONE", protected = false,
        on_pick = function(pick) picks[#picks + 1] = pick or "none" end,
        on_left = function() left = left + 1 end,
    }
    for k, v in pairs(opts or {}) do o[k] = v end
    return o
end
local function show(opts)
    BookPart.show(window(opts))
    return rec:texts()
end
local function top() local w = rec:top() return w and (w.title or w.text) or "" end
local function finding(fn)
    return function()
        local ok, err = pcall(fn)
        if rec then rec:restore() end
        rec = nil
        if not ok then error(err, 0) end
    end
end

TestRunner:test("its rows, the pick that stands marked, and what each pick is", finding(function()
    local rows = show({ current = { kind = "section", preset = "chapter" } })
    TestRunner:assertEqual(table.concat(rows, " | "), "○ NONE | ○ Current page | ○ Full document"
        .. " | ○ Up to current position (40%) | ● Current chapter | ○ Current chapter (to current position)"
        .. " | ○ From section… (to current position) | ○ Pick section range… | ○ Choose section… | Close")
    TestRunner:assertEqual(top(), "Text to include with your message")
    rec:tap("○ Full document")
    TestRunner:assertEqual(picks[1].kind, "full")
    TestRunner:assertEqual(picks[1].spoiler_consented, nil)
    TestRunner:assertEqual(#rec.stack, 0, "the list is gone")
    TestRunner:assertEqual(left, 0, "a pick is not a way out")
    rec:restore()
    show()
    rec:tap("○ Current chapter")
    TestRunner:assertEqual(picks[1].kind .. " " .. picks[1].preset .. " " .. picks[1].start_page .. "-" .. picks[1].end_page,
        "section chapter 31-60")
    TestRunner:assertEqual(picks[1].starts_at, FROM, "with the headings its text stands between")
    TestRunner:assertEqual(picks[1].ends_at, UPTO)
    rec:restore()
    show()
    rec:tap("○ Current chapter (to current position)")
    TestRunner:assertEqual(picks[1].kind .. " " .. picks[1].start_page, "from_section 31")
    TestRunner:assertEqual(picks[1].starts_at, FROM)
    rec:restore()
    show()
    rec:tap("● NONE")
    TestRunner:assertEqual(picks[1], "none", "no text: said to the window")
end))

TestRunner:test("on the first page, and in a document without contents, what says nothing has no row", finding(function()
    local o = window()
    at_page, headings = 1, {}
    BookPart.show(o)
    TestRunner:assertEqual(table.concat(rec:texts(), " | "), "● NONE | ○ Current page | ○ Full document | ○ Choose section… | Close")
end))

TestRunner:test("closed or tapped away: the window is told, nothing is picked", finding(function()
    show()
    rec:tap("Close")
    TestRunner:assertEqual(left .. " " .. #picks, "1 0")
    rec:restore()
    show()
    rec:tapOutside()
    TestRunner:assertEqual(left .. " " .. #picks, "1 0")
    -- the section picker left again
    rec:restore()
    show()
    rec:tap("○ Choose section…")
    TestRunner:assertEqual(left .. " " .. #picks, "1 0")
end))

TestRunner:test("text on Never: its rows say where that is set, the current page still goes; and the other way round", finding(function()
    show({ features = { enable_book_text_extraction = "never" } })
    rec:tap("○ Full document")
    TestRunner:assertTrue(top():find("This scope needs book text, which is set to Never", 1, true) ~= nil, top())
    TestRunner:assertEqual(#picks, 0)
    rec.UIManager:close(rec:top())
    rec:tap("○ Current page")
    TestRunner:assertEqual(picks[1].kind, "page")
    rec:restore()
    show({ features = { enable_book_text_extraction = true, nearby_text_sharing = "never" } })
    rec:tap("○ Current page")
    TestRunner:assertTrue(top():find("The current page counts as text around what you tap", 1, true) ~= nil, top())
    TestRunner:assertEqual(#picks, 0)
    -- on Ask it is offered: the send asks
    rec:restore()
    show({ features = {} })
    rec:tap("○ Full document")
    TestRunner:assertEqual(picks[1].kind, "full")
end))

TestRunner:test("protection on: the unread part goes along on the reader's word alone", finding(function()
    show({ protected = true })
    TestRunner:assertEqual(rec:has("○ Current chapter"), false, "the chapter they are in: only as far as they are")
    rec:tap("○ Full document")
    TestRunner:assertEqual(top(), "This covers parts you haven't read yet.")
    rec:tap("Cancel")
    TestRunner:assertEqual(#picks, 0)
    rec:restore()
    show({ protected = true })
    rec:tap("○ Full document")
    rec:tap("Continue")
    TestRunner:assertEqual(picks[1].kind, "full")
    TestRunner:assertEqual(picks[1].spoiler_consented, true)
    -- a section after the reader's page
    local later = { title = "Three", start_page = 61, end_page = 80, starts_at = UPTO }
    for _idx, yes in ipairs({ "Include it", "Cancel" }) do
        rec:restore()
        show({ protected = true })
        picker = { later }
        rec:tap("○ Choose section…")
        TestRunner:assertTrue(top():find("That section is beyond your current position", 1, true) ~= nil, top())
        rec:tap(yes)
        TestRunner:assertEqual(#picks .. " " .. left, yes == "Cancel" and "0 1" or "1 0")
    end
    -- a book read to its end has no unread part
    rec:restore()
    local o = window({ protected = true })
    progress = { formatted = "100%", decimal = 1 }
    BookPart.show(o)
    rec:tap("○ Full document")
    TestRunner:assertEqual(picks[1].kind, "full")
    TestRunner:assertEqual(picks[1].spoiler_consented, nil)
end))

TestRunner:test("sections picked in KOReader's contents: from one, one, two as a range; what cannot be says so", finding(function()
    local one = { title = "One", start_page = 1, end_page = 30 }
    local two = { title = "", start_page = 31, end_page = 60, starts_at = FROM, ends_at = UPTO }
    local three = { title = "Three", start_page = 61, end_page = 80, starts_at = UPTO }
    show()
    picker = { two }
    rec:tap("○ From section… (to current position)")
    TestRunner:assertEqual(picks[1].kind .. " " .. picks[1].title .. " " .. picks[1].start_page, "from_section Page 31 31",
        "a heading without words is shown by its page")
    rec:restore()
    show()
    picker = { three }
    rec:tap("○ From section… (to current position)")
    TestRunner:assertEqual(#picks .. " " .. left, "0 1")
    TestRunner:assertTrue(top():find("starts after your current position", 1, true) ~= nil, top())
    rec:restore()
    show()
    picker = { one, three }
    rec:tap("○ Pick section range…")
    TestRunner:assertEqual(table.concat(asked_for, " | "), "Range start: which section? | Range end: which section?")
    TestRunner:assertEqual(picks[1].title .. " " .. picks[1].start_page .. "-" .. picks[1].end_page, "One – Three 1-80")
    rec:restore()
    show()
    picker = { three, one }
    rec:tap("○ Pick section range…")
    TestRunner:assertEqual(#picks .. " " .. left, "0 1")
    TestRunner:assertEqual(top(), "The end section comes before the start section.")
end))

TestRunner:test("what a list calls a pick", function()
    reset()
    local function name(pick) return BookPart.nameOf(pick, ui, {}) end
    TestRunner:assertEqual(name({ kind = "page" }), "Current page")
    TestRunner:assertEqual(name({ kind = "full" }), "Full document")
    TestRunner:assertEqual(name({ kind = "to_position" }), "Up to current position (40%)")
    TestRunner:assertEqual(name({ kind = "section", title = "Two" }), "Two")
    TestRunner:assertEqual(name({ kind = "from_section", title = "Two" }), "Two (to current position)")
    TestRunner:assertEqual(name({ kind = "range", title = "One – Two" }), "One – Two")
    TestRunner:assertEqual(name({ kind = "section" }), "section")
end)

print("\n  [Attached to a message]")

local Attachments = require("koassistant.request.attachments")
local MessageHistory = require("koassistant.request.message_history")
ui.document.file = "/b/one.epub"
ui.doc_props = { title = "The Orchard", authors = "A. Mock\nB. Mock" }

-- The list as Attach opens it in a chat about `chat_path` (nil: no book's)
local drawn
local function attachList(chat_path, opts)
    local o = window()
    local spec = { ui = ui, features = { enable_book_text_extraction = true, spoiler_free_chat = false },
        provider = "openai", model = "gpt-4", chat_path = chat_path, done = function() drawn = drawn + 1 end }
    for k, v in pairs(opts or {}) do spec[k] = v end
    drawn = 0
    BookPart.attach(o.plugin, spec)
end
local function message() return (Attachments.buildMessage(Attachments.getList())) end

TestRunner:test("a pick's text is attached, one part at a time; another takes its place, No book text takes it off", finding(function()
    Attachments.clear()
    attachList("/b/one.epub")
    TestRunner:assertEqual(rec:texts()[1], "● No book text")
    rec:tap("○ Full document")
    TestRunner:assertEqual(Attachments.labels(Attachments.getList()), "Book text: Full document")
    TestRunner:assertEqual(drawn, 1, "the window is told")
    TestRunner:assertEqual(message(), "[Attached: the whole text of the book]\nthe words")
    TestRunner:assertEqual(BookPart.goesAlong({}), "attached")
    Attachments.add({ type = "note", label = "Note", text = "mine" })
    rec:restore()
    attachList("/b/one.epub")
    TestRunner:assertEqual(rec:texts()[3], "● Full document")
    rec:tap("○ Up to current position (40%)")
    TestRunner:assertEqual(Attachments.labels(Attachments.getList()), "Book text: Up to current position (40%), Note",
        "where the old one stood")
    rec:restore()
    attachList("/b/one.epub")
    rec:tap("○ No book text")
    TestRunner:assertEqual(Attachments.labels(Attachments.getList()), "Note")
    TestRunner:assertEqual(drawn, 1)
    TestRunner:assertEqual(BookPart.goesAlong({}), nil)
    rec:restore()
    attachList("/b/one.epub")
    rec:tap("● No book text")
    TestRunner:assertEqual(drawn, 0, "nothing changed: the window stays")
    Attachments.clear()
end))

TestRunner:test("a chat about something else is told which book it is; none is named where Book info says None", finding(function()
    Attachments.clear()
    attachList(nil)
    rec:tap("○ Full document")
    TestRunner:assertEqual(message(),
        '[Attached: the whole text of the book]\nBook: "The Orchard" by A. Mock, B. Mock\nthe words')
    Attachments.clear()
    rec:restore()
    attachList("/b/another.epub", { features = { enable_book_text_extraction = true, spoiler_free_chat = false, book_info_in_chat = "none" } })
    rec:tap("○ Full document")
    TestRunner:assertEqual(message(), "[Attached: the whole text of the book]\nthe words")
    Attachments.clear()
end))

TestRunner:test("the unread part: by the chat's own Spoiler button, in a chat about something else by the book's own setting", finding(function()
    local ON = { enable_book_text_extraction = true }
    local OFF = { enable_book_text_extraction = true, spoiler_free_chat = false }
    local function asks(chat_path, features, spoiler)
        Attachments.clear()
        if rec then rec:restore() end
        attachList(chat_path, { features = features, spoiler = spoiler })
        rec:tap("○ Full document")
        return Attachments.count() == 0 and top() == "This covers parts you haven't read yet."
    end
    TestRunner:assertEqual(asks("/b/one.epub", ON, true), true)
    TestRunner:assertEqual(asks("/b/one.epub", ON, false), false, "off for this chat")
    TestRunner:assertEqual(asks("/b/one.epub", ON, nil), true, "a chat with no button of its own: as shipped")
    TestRunner:assertEqual(asks("/b/another.epub", ON, false), true, "another book's chat: its button says nothing of this one")
    TestRunner:assertEqual(asks(nil, ON, false), true)
    TestRunner:assertEqual(asks(nil, OFF, true), false)
    Attachments.clear()
end))

TestRunner:test("a long or a cut text is asked about as it is attached; one that cannot be read says so", finding(function()
    Attachments.clear()
    local cut = { text = "a part", truncated = true, coverage_start = 0, coverage_end = 30 }
    for _idx, yes in ipairs({ "Cancel", "Attach this part" }) do
        if rec then rec:restore() end
        attachList("/b/one.epub")
        answer = cut
        rec:tap("○ Full document")
        TestRunner:assertEqual(table.concat(rec:texts(), " | "), "Cancel | Change the limit… | Attach this part")
        TestRunner:assertEqual(Attachments.count(), 0)
        rec:tap(yes)
        TestRunner:assertEqual(Attachments.count(), yes == "Cancel" and 0 or 1)
    end
    TestRunner:assertEqual(message(), "[Attached: text from the book]\na part", "never called the whole")
    Attachments.clear()
    rec:restore()
    attachList("/b/one.epub")
    answer = { text = "" }
    rec:tap("○ Full document")
    TestRunner:assertEqual(Attachments.count(), 0)
    TestRunner:assertEqual(top(), "Couldn't extract the text of this part.")
end))

TestRunner:test("a reply with a part attached searches nothing; without one it goes as it was", function()
    Attachments.clear()
    TestRunner:assertEqual(BookPart.without(nil), nil)
    local web = { web = true }
    TestRunner:assertEqual(BookPart.without(web), web)
    Attachments.add({ type = "book_text", label = "x", text = "y", pick = {} })
    TestRunner:assertEqual(BookPart.without(nil).tools, true)
    TestRunner:assertEqual(BookPart.without(nil).web, nil)
    TestRunner:assertEqual(BookPart.without(web).web, true)
    Attachments.clear()
    TestRunner:assertEqual(BookPart.goesAlong({ _session_scope = { kind = "full" } }), "scope")
end)

TestRunner:test("sent: its message, the cut said above the answer, the reminder off where the reader said yes", finding(function()
    local function sent(chat_path, pick)
        Attachments.clear()
        attachList(chat_path)
        answer = { text = "a part", truncated = true, coverage_start = 0, coverage_end = 30 }
        rec:tap("○ Full document")
        rec:tap("Attach this part")
        Attachments.getList()[1].pick = pick
        local history, features = MessageHistory:new(nil, nil), {}
        local kinds = Attachments.addTo(history, Attachments.getList(), features, chat_path)
        rec:restore()
        return history, features, kinds
    end
    local history, features, kinds = sent("/b/one.epub", { kind = "full", spoiler_consented = true })
    TestRunner:assertEqual(table.concat(kinds, ","), "book_text")
    local messages = history:getMessages()
    TestRunner:assertEqual(messages[#messages].content, "[Attached: text from the book]\na part")
    TestRunner:assertEqual(messages[#messages].is_context, true)
    TestRunner:assertEqual(history.book_text_coverage_end, 30)
    TestRunner:assertEqual(features._spoiler_scope_consent, true)
    features = select(2, sent("/b/one.epub", { kind = "full" }))
    TestRunner:assertEqual(features._spoiler_scope_consent, nil, "no yes was asked for")
    features = select(2, sent(nil, { kind = "full", spoiler_consented = true }))
    TestRunner:assertEqual(features._spoiler_scope_consent, nil, "a chat about no book has no such reminder")
    features = {}
    TestRunner:assertEqual(Attachments.addTo(MessageHistory:new(nil, nil), nil, features, nil), nil, "nothing attached: no message")
    Attachments.clear()
end))

-- A chat with one answer, and a reply sent in it with what is attached
local function replied(before)
    local history = MessageHistory:new(nil, nil)
    history.book_text_truncated, history.book_text_coverage_end = before, before and 40
    history:addUserMessage("Who is she?")
    history:addAssistantMessage("A keeper.", "m")
    Attachments.addTo(history, Attachments.getList(), {}, "/b/one.epub")
    Attachments.clear()
    history:addUserMessage("And then?")
    return history
end
local PART = { type = "book_text", label = "Book text: Full document", text = "a part", pick = { kind = "full" },
    path = "/b/one.epub", name = "text from the book", cut = "only part", cut_from = 70, cut_to = 100 }

TestRunner:test("a reply that brought nothing: out of the chat again and attached as before", function()
    for _idx, before in ipairs({ false, true }) do
        Attachments.clear()
        Attachments.add(PART)
        Attachments.add({ type = "note", label = "Note", text = "mine" })
        local history = replied(before or nil)
        TestRunner:assertEqual(#history:getMessages(), 4)
        TestRunner:assertEqual(history.book_text_coverage_end, 100, "sent: the cut is said")
        history:removeLastUserMessage()
        Attachments.takeBack(history)
        TestRunner:assertEqual(#history:getMessages(), 2, "the chat as it was before that reply")
        TestRunner:assertEqual(history:getLastMessage().content, "A keeper.")
        TestRunner:assertEqual(Attachments.labels(), "Book text: Full document, Note", "both, in their order")
        TestRunner:assertEqual(history.book_text_coverage_end, before and 40 or nil, "and what it said of its text before")
        TestRunner:assertEqual(history.book_text_truncated, before or nil)
        Attachments.takeBack(history)
        TestRunner:assertEqual(Attachments.count(), 2, "given back once")
    end
    Attachments.clear()
end)

TestRunner:test("an answered reply keeps what went with it, and so does a chat whose next reply fails", function()
    Attachments.clear()
    Attachments.add(PART)
    local history = replied()
    history:addAssistantMessage("She stays.", "m")
    history:addUserMessage("Why?")
    history:removeLastUserMessage()
    Attachments.takeBack(history)
    TestRunner:assertEqual(#history:getMessages(), 5)
    TestRunner:assertEqual(Attachments.count(), 0)
    Attachments.takeBack(nil)
end)

package.loaded["koassistant.request.context_extractor"] = kept
package.loaded["koassistant.ui.book_part"] = nil

print("")
print(string.rep("-", 50))
TestRunner:summary()
return TestRunner.failed == 0
