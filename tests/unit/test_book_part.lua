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
local kept = package.loaded["koassistant.request.context_extractor"]
local ContextExtractor = {
    reachOf = require("koassistant.request.context_extractor").reachOf,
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
    TestRunner:assertEqual(words({ kind = "from_section", title = "Two" }), 'book_text: the text of "Two" from this book, up to your position')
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
    TestRunner:assertEqual(block.label, "The whole text of the work:")
    TestRunner:assertEqual(block.text, "the words")
    TestRunner:assertEqual(block.kind, "book_text")
    TestRunner:assertEqual(block.cut, nil)
end)

TestRunner:test("a limit cut it: never called the whole, and the reader is told", function()
    reset()
    answer = { text = "[note]\n\nthe words", truncated = true, coverage_start = 30, coverage_end = 100 }
    local block = read({ kind = "full" }, false)
    TestRunner:assertEqual(block.label, "Text from the work:")
    TestRunner:assertEqual(block.cut, "cut: 30 to 100")
    local MessageHistory = require("koassistant.request.message_history")
    local history = MessageHistory:new(nil, nil)
    history:addUserMessage("the text", true)
    BookPart.tellChat(history, block)
    local above = history:createResultText(nil, { features = {} })
    TestRunner:assertTrue(above:find("The AI read part of this document: 30% to 100%.", 1, true) ~= nil,
        "and the chat says so above the answer: " .. above)
    history = MessageHistory:new(nil, nil)
    BookPart.tellChat(history, { text = "whole" })
    TestRunner:assertEqual(history.book_text_truncated, nil, "a whole text says nothing")
end)

TestRunner:test("protection on: with a yes to the unread part whole, without one up to the page", function()
    reset()
    TestRunner:assertEqual(read({ kind = "full", spoiler_consented = true }, true).label, "The whole text of the work:")
    TestRunner:assertEqual(asked[1], "full")
    local block = read({ kind = "full" }, true)
    TestRunner:assertEqual(asked[1] .. asked[3] .. "-" .. asked[4], "range1-40")
    TestRunner:assertEqual(block.label, "Text from the beginning to the reader's current position (40%):")
end)

TestRunner:test("the other picks: their pages, their names", function()
    reset()
    local function label(pick, protected) return read(pick, protected).label end
    TestRunner:assertEqual(label({ kind = "to_position" }),
        "Text from the beginning to the reader's current position (40%):")
    TestRunner:assertEqual(label({ kind = "from_section", start_page = 5, title = "Two" }),
        'Text from the start of the section "Two" to the reader\'s current position (40%):')
    TestRunner:assertEqual(label({ kind = "section", start_page = 5, end_page = 60, title = "Two" }, false),
        'Text of the section "Two":')
    TestRunner:assertEqual(asked[3] .. "-" .. asked[4], "5-60")
    TestRunner:assertEqual(label({ kind = "section", start_page = 5, end_page = 60, title = "Two" }, true),
        'Text of the section "Two", trimmed to the reader\'s current position (40%):')
    TestRunner:assertEqual(asked[3] .. "-" .. asked[4], "5-40")
    TestRunner:assertEqual(label({ kind = "range", start_page = 5, end_page = 60, from_title = "Two", to_title = "Six" }, false),
        'Text from the section "Two" through "Six":')
    TestRunner:assertEqual(label({ kind = "range", start_page = 5, end_page = 60, from_title = "Two", to_title = "Six" }, true),
        'Text from the section "Two" through "Six", trimmed to the reader\'s current position (40%):')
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
    TestRunner:assertEqual(top(), "Text to send along")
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
    TestRunner:assertEqual(message(), "[Attached: the whole text of the work]\nthe words")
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
        '[Attached: the whole text of the work]\nTitle: "The Orchard" by A. Mock, B. Mock\nthe words')
    Attachments.clear()
    rec:restore()
    attachList("/b/another.epub", { features = { enable_book_text_extraction = true, spoiler_free_chat = false, book_info_in_chat = "none" } })
    rec:tap("○ Full document")
    TestRunner:assertEqual(message(), "[Attached: the whole text of the work]\nthe words")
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
    TestRunner:assertEqual(message(), "[Attached: text from the work]\na part", "never called the whole")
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
    TestRunner:assertEqual(messages[#messages].content, "[Attached: text from the work]\na part")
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

print("\n  [Going along by itself: Send with Every Request]")

local Actions = require("koassistant.prompts.actions")
local ON = { enable_book_text_extraction = true }
local function with(more)
    local f = {}
    for k, v in pairs(ON) do f[k] = v end
    for k, v in pairs(more or {}) do f[k] = v end
    return f
end
local function pickWords(pick)
    if not pick then return tostring(pick) end
    return table.concat({ pick.kind, tostring(pick.start_page or ""), tostring(pick.end_page or ""), pick.standing or "by hand" }, " ")
end

TestRunner:test("what each value sends here and now, by the reader's place", finding(function()
    local function stands(value, protected, features)
        local o = window()
        rec:restore()
        return pickWords(BookPart.standing({ plugin = o.plugin, ui = ui, provider = "openai", protected = protected,
            features = with(features or { text_along = value }) }))
    end
    TestRunner:assertEqual(stands(nil), "nil", "as shipped: nothing")
    TestRunner:assertEqual(stands("none"), "nil")
    TestRunner:assertEqual(stands("full", false), "full   full")
    TestRunner:assertEqual(stands("full", true), "to_position   full", "protected: up to their place")
    TestRunner:assertEqual(stands("to_position", false), "to_position   to_position")
    TestRunner:assertEqual(stands("chapter", false), "section 31 60 chapter")
    TestRunner:assertEqual(stands("chapter", true), "from_section 31  chapter")
    TestRunner:assertEqual(stands(nil, false, { text_along = "full", enable_book_text_extraction = "never" }), "nil",
        "the text on Never")
    TestRunner:assertEqual(stands(nil, false, { text_along = "full", enable_book_text_extraction = false }), "full   full",
        "on Ask it stands: the send asks")
    -- the first page, a text without chapters, a book read to its end
    local o = window()
    rec:restore()
    at_page = 1
    local function here(value, protected)
        return pickWords(BookPart.standing({ plugin = o.plugin, ui = ui, provider = "openai", protected = protected,
            features = with({ text_along = value }) }))
    end
    TestRunner:assertEqual(here("to_position", true), "nil", "nothing read yet")
    TestRunner:assertEqual(here("full", true), "nil")
    at_page = 40
    o.plugin._currentChapterInfo = function() return nil end
    TestRunner:assertEqual(here("chapter", false), "nil", "no chapter here")
    progress = { formatted = "100%", decimal = 1 }
    TestRunner:assertEqual(here("full", true), "full   full", "a book read to its end has no unread part")
end))

TestRunner:test("the Scope button: filled as the window opens and with each change of protection; a pick there stays", finding(function()
    local o = window()
    rec:restore()
    local f = with({ text_along = "full" })
    local function draw(protected)
        BookPart.seed(f, { plugin = o.plugin, ui = ui, features = f, provider = "openai", protected = protected })
        return pickWords(f._session_scope)
    end
    TestRunner:assertEqual(draw(true), "to_position   full")
    TestRunner:assertEqual(draw(false), "full   full", "the Spoiler button was turned off")
    f._session_scope = { kind = "page" }
    TestRunner:assertEqual(draw(false), "page   by hand")
    f._session_scope = false
    TestRunner:assertEqual(draw(false), "false", "none, by hand")
    f._session_scope, f.text_along = nil, nil
    TestRunner:assertEqual(draw(false), "nil")
end))

TestRunner:test("in the list it is the marked row, which changes nothing; another row is a pick for this chat", finding(function()
    show({ current = { kind = "to_position", standing = "full" } })
    TestRunner:assertEqual(top(), "Text to send along\nPicked by Send with Every Request. A pick here is for this chat.")
    rec:tap("● Up to current position (40%)")
    TestRunner:assertEqual(#picks .. " " .. left, "0 1", "nothing is made of it")
    rec:restore()
    show({ current = { kind = "to_position", standing = "full" } })
    rec:tap("○ NONE")
    TestRunner:assertEqual(picks[1], "none")
    rec:restore()
    show({ current = { kind = "to_position" } })
    TestRunner:assertEqual(top(), "Text to send along")
end))

TestRunner:test("which actions send it: the ones on a passage that take no text of their own", function()
    local takes = {}
    for id, action in pairs(Actions.highlight) do
        if BookPart.takes(action) then takes[#takes + 1] = id end
    end
    table.sort(takes)
    TestRunner:assertEqual(table.concat(takes, " "), "connect connect_with_notes counterpoint current_context elaborate"
        .. " eli5 explain fact_check grammar quick_explain simplify summarize wiki")
    TestRunner:assertEqual(BookPart.takes(Actions.special.explain_figure), true, "and the one on a picture of the page")
    TestRunner:assertEqual(BookPart.takes(Actions.special.read_as_text), false)
    TestRunner:assertEqual(BookPart.takes(Actions.special.translate), false)
    TestRunner:assertEqual(BookPart.takes(Actions.special.quick_define), false)
    TestRunner:assertEqual(BookPart.takes(nil), false)
    TestRunner:assertEqual(BookPart.takes({ id = "x", local_handler = "y" }), false)
    TestRunner:assertEqual(BookPart.takes({ id = "x", prompt = "p", use_surrounding_context = false }), false,
        "one set to take nothing around its passage")
end)

local EXPLAIN = Actions.highlight.explain
-- A run on a passage of the open book, from the highlight menu unless `more` says otherwise
local function run(more, action, opts)
    local o = window()
    rec:restore()
    local features = with({ text_along = "to_position" })
    for k, v in pairs(more or {}) do features[k] = v end
    local spec = { plugin = o.plugin, ui = ui, provider = "openai" }
    for k, v in pairs(opts or {}) do spec[k] = v end
    return features, spec, action or EXPLAIN
end

TestRunner:test("what a run sends: the window's pick, else the setting; nothing for a run that is about no passage of the book", finding(function()
    local function of(more, action)
        local features, spec, act = run(more, action)
        return pickWords((BookPart.ofRun(act, features, spec)))
    end
    TestRunner:assertEqual(of(), "to_position   to_position")
    TestRunner:assertEqual(of({ _text_along = { kind = "section", start_page = 5, end_page = 9 } }), "section 5 9 by hand")
    TestRunner:assertEqual(of({ _text_along = false }), "nil", "none in that window, or a run nobody started by hand")
    TestRunner:assertEqual(of({ is_book_context = true }), "nil", "an action on the book itself")
    TestRunner:assertEqual(of({ is_general_context = true }), "nil")
    TestRunner:assertEqual(of({ _xray_context_prefix = "an entry" }), "nil", "a chat about an X-Ray entry")
    TestRunner:assertEqual(of({ _non_document_selection = true }), "nil", "words of a window")
    TestRunner:assertEqual(of({ _xray_entry_book = "/b/another.epub" }), "nil", "words of another book")
    TestRunner:assertEqual(of(nil, Actions.highlight.explain_in_context), "nil", "it has a source of its own")
    TestRunner:assertEqual(of({ text_along = "none" }), "nil")
end))

TestRunner:test("read for a run: with the reader's yes alone, and labelled without their place", finding(function()
    local features, spec, action = run({ _text_along = nil })
    local block = BookPart.forRun(action, features, spec)
    TestRunner:assertEqual(block.label, "Text from the beginning to the reader's current position:",
        "the start of the request is the same for the next question")
    TestRunner:assertEqual(block.standing, "to_position")
    features, spec, action = run({ enable_book_text_extraction = false })
    TestRunner:assertEqual(BookPart.forRun(action, features, spec), nil, "on Ask, and not allowed for this run")
    features, spec, action = run({ enable_book_text_extraction = false, _data_once = { book = "/b/one.epub", kinds = { book_text = true } } })
    TestRunner:assertEqual(BookPart.forRun(action, features, spec).text, "the words", "allowed once")
    features, spec, action = run({ _data_once = { book = "/b/one.epub", kinds = { book_text = false } } })
    TestRunner:assertEqual(BookPart.forRun(action, features, spec), nil, "Continue without")
    -- a pick of the window's: used once, and one that cannot be read says so
    features, spec, action = run({ _text_along = { kind = "to_position" } })
    block = BookPart.forRun(action, features, spec)
    TestRunner:assertEqual(block.label, "Text from the beginning to the reader's current position (40%):")
    TestRunner:assertEqual(features._text_along, nil)
    features, spec, action = run({ _text_along = { kind = "page" } })
    answer = { text = "" }
    rec = Recorder.install()
    TestRunner:assertEqual(BookPart.forRun(action, features, spec), nil)
    TestRunner:assertEqual(top(), "The part of the text you picked could not be read. Sent without it.")
    rec:restore()
    features, spec, action = run()
    answer = { text = "" }
    rec = Recorder.install()
    TestRunner:assertEqual(BookPart.forRun(action, features, spec), nil)
    TestRunner:assertEqual(#rec.stack, 0, "what goes along by itself stays behind without a word")
end))

-- The question before a run's request (DataAccess.askForDispatch), the part of the text in it
local function question(more, action, act, pictures)
    local features, spec
    features, spec, action = run(more, action)
    local r = Recorder.install()
    local ran = 0
    local asked_it = require("koassistant.ui.data_access").askForDispatch(spec.plugin, action, features, ui,
        { provider = "openai", features = features }, function() ran = ran + 1 end, pictures)
    local dialog = r.stack[#r.stack]
    local title, buttons = dialog and (dialog.title or dialog.text) or "", table.concat(r:texts(), " | ")
    if act then act(r) end
    r:restore()
    return { asked = asked_it, ran = ran, title = title, buttons = buttons, features = features }
end
local function lines(title)
    local out = {}
    for line in title:gmatch("\u{2022} ([^\n]+)") do out[#out + 1] = line end
    return table.concat(out, " / ")
end

TestRunner:test("the question names it: what goes along by itself can be left out, what was picked cannot", finding(function()
    local ASK = { enable_book_text_extraction = false }
    local q = question(ASK)
    TestRunner:assertEqual(q.asked, true)
    TestRunner:assertEqual(lines(q.title), "text from this book, up to your position (40%)", q.title)
    TestRunner:assertTrue(q.buttons:find("Allow once", 1, true) ~= nil, q.buttons)
    TestRunner:assertTrue(q.buttons:find("Continue without", 1, true) ~= nil, "the action can do without: " .. q.buttons)
    q = question(ASK, nil, function(r) r:tap("Continue without") end)
    TestRunner:assertEqual(q.ran, 1)
    TestRunner:assertEqual(q.features._data_once.kinds.book_text, false, "and that run sends none")
    q = question(ASK, nil, function(r) r:tap("Allow once") end)
    TestRunner:assertEqual(q.ran, 1)
    TestRunner:assertEqual(q.features._data_once.kinds.book_text, true)
    -- picked by hand in the window it was started from
    q = question({ enable_book_text_extraction = false, _text_along = { kind = "section", title = "Two", start_page = 31, end_page = 60 } })
    TestRunner:assertEqual(lines(q.title), "the text of \"Two\" from this book", q.title)
    TestRunner:assertEqual(q.buttons:find("Continue without", 1, true), nil, q.buttons)
    -- the current page is the text around what you tap
    q = question({ nearby_text_sharing = "ask", _text_along = { kind = "page" } })
    TestRunner:assertTrue(lines(q.title):find("the text of your current page", 1, true) ~= nil, q.title)
end))

TestRunner:test("nothing to ask: allowed, nothing goes along, or the setting's text on Never", finding(function()
    for name, more in pairs({
        allowed = {},
        none = { enable_book_text_extraction = false, text_along = "none" },
        ["none in the window"] = { enable_book_text_extraction = false, _text_along = false },
        never = { enable_book_text_extraction = "never" },
    }) do
        local q = question(more)
        TestRunner:assertEqual(q.asked, false, name .. ": " .. q.title)
    end
    -- a part picked by hand while the text is on Never: refused, not left out in silence
    local q = question({ enable_book_text_extraction = "never", _text_along = { kind = "to_position" } })
    TestRunner:assertEqual(q.asked, true)
    TestRunner:assertEqual(q.ran, 0)
    TestRunner:assertTrue(q.title:find("Never", 1, true) ~= nil, q.title)
end))

-- (beside something attached that was made of the same kind, and through the real
-- dispatch: test_attach_asks.lua)

-- The question before a very long text that goes along
local function longQuestion(text, opts, document)
    local r = Recorder.install()
    local did = {}
    local spec = { ui = { document = document or {} }, features = {}, provider = "openai", model = "unknown-model",
        cancel = function() did[#did + 1] = "cancel" end }
    for k, v in pairs(opts or {}) do spec[k] = v end
    local up = BookPart.askLong({}, { text = text, standing = "full" }, spec,
        function() did[#did + 1] = "with" end, function() did[#did + 1] = "without" end)
    local dialog = r.stack[#r.stack]
    return { up = up, title = dialog and dialog.title or "", rows = table.concat(r:texts(), " | "),
        tap = function(words) r:tap(words) end, outside = function() r:tapOutside() end,
        did = function() return table.concat(did, " ") end, over = function() r:restore() end }
end

TestRunner:test("a very long text that goes along is asked about once while the document is open", function()
    local LONG = string.rep("x", 500001)
    local q = longQuestion("short")
    q.over()
    TestRunner:assertEqual(q.up, false)
    local document = {}
    q = longQuestion(LONG, nil, document)
    TestRunner:assertEqual(q.rows, "Cancel | Change what goes along… | Send without it | Send")
    TestRunner:assertEqual(q.title, "Send with Every Request adds ~500K characters (~125K-250K tokens) of this text to each request.")
    q.tap("Send without it")
    q.over()
    TestRunner:assertEqual(q.did(), "without")
    q = longQuestion(LONG, nil, document)
    TestRunner:assertEqual(q.up, true, "that was no yes")
    q.outside()
    q.over()
    TestRunner:assertEqual(q.did(), "cancel")
    q = longQuestion(LONG, nil, document)
    q.tap("Send")
    q.over()
    TestRunner:assertEqual(q.did(), "with")
    q = longQuestion(LONG, nil, document)
    q.over()
    TestRunner:assertEqual(q.up, false, "a yes holds for this text")
    q = longQuestion(LONG)
    q.over()
    TestRunner:assertEqual(q.up, true, "for no other")
    q = longQuestion(LONG, { features = { suppress_large_extraction_warning = true } })
    q.over()
    TestRunner:assertEqual(q.up, false)
    -- more than the model takes: each time
    local ModelConstraints = require("koassistant.request.model_constraints")
    local checkContextWindow = ModelConstraints.checkContextWindow
    ModelConstraints.checkContextWindow = function(_provider, _model, chars) return chars > 50000, 8000 end
    for _i = 1, 2 do
        q = longQuestion(string.rep("x", 60000), { model = "small" }, document)
        TestRunner:assertEqual(q.up, true)
        TestRunner:assertTrue(q.title:find("exceeds the current model's context window (small: ~8K tokens)", 1, true) ~= nil, q.title)
        q.tap("Send")
        q.over()
    end
    ModelConstraints.checkContextWindow = checkContextWindow
end)

TestRunner:test("in the chat: first in what is sent, a line of it in what is saved; what was picked by hand is kept", function()
    local function chat()
        local h = MessageHistory:new(nil, nil)
        h:addUserMessage("[Context]\n[User Question]\nWho is she?", true)
        return h
    end
    local h = chat()
    local all = BookPart.putAlong(h, { label = "The whole text of the work:", text = "the words", kind = "book_text", standing = "full" })
    TestRunner:assertEqual(all, true, "nothing is left to look up")
    TestRunner:assertEqual(h:getMessages()[2].content, "[Sent along, not kept with the saved chat: The whole text of the work]")
    TestRunner:assertEqual(MessageHistory.wireMessages(h:getMessages())[1].content, "The whole text of the work:\nthe words")
    TestRunner:assertEqual(BookPart.putAlong(chat(), { label = "L:", text = "t", standing = "chapter" }), false,
        "the rest of the book can be looked up")
    -- a run's: the kind it is goes on the record
    local data, went = { _attached_kinds = { "notebook" } }, 0
    local function join(history, block)
        return BookPart.joinRun({}, history, block, { ui = { document = {} }, features = {}, provider = "openai",
            model = "unknown-model", data = data }, function() went = went + 1 end)
    end
    h = chat()
    TestRunner:assertEqual(join(h, { label = "L:", text = "t", kind = "book_text", standing = "to_position" }), false)
    TestRunner:assertEqual(went, 0, "no question: the caller goes on")
    TestRunner:assertEqual(#h:getMessages() .. " " .. table.concat(data._attached_kinds, ","), "2 book_text,notebook")
    h = chat()
    join(h, { label = "Text of the section \"Two\":", text = "by hand", kind = "book_text" })
    TestRunner:assertEqual(h:getMessages()[2].content, "Text of the section \"Two\":\nby hand")
    -- (one a limit of the reader's cut is asked about first, as at the window's own Send)
    h, went = chat(), 0
    local r = Recorder.install()
    TestRunner:assertEqual(join(h, { label = "L:", text = "by hand", kind = "book_text", cut = "ONLY A PART", cut_from = 1, cut_to = 2 }), true)
    TestRunner:assertEqual(#h:getMessages(), 1)
    r:tap("Send this part")
    r:restore()
    TestRunner:assertEqual(#h:getMessages() .. " " .. went .. " " .. h.book_text_coverage_end, "2 1 2", "in the chat, and the send goes on")
end)

TestRunner:test("the search of the text: off beside it, but on beside the chapter that goes along by itself", function()
    Attachments.clear()
    TestRunner:assertEqual(BookPart.goesAlong({ _session_scope = { kind = "to_position", standing = "full" } }), "scope")
    TestRunner:assertEqual(BookPart.goesAlong({ _session_scope = { kind = "section", standing = "chapter" } }), nil)
    TestRunner:assertEqual(BookPart.goesAlong({ _session_scope = { kind = "section" } }), "scope", "a chapter picked by hand")
    TestRunner:assertEqual(BookPart.goesAlong({ _session_scope = false }), nil)
end)

print("\n  [How far the chat's text goes, for the search of its replies]")

TestRunner:test("a part from the text's first page on says how far it goes; any other says nothing", function()
    local function reach(pick, protected, got)
        reset()
        answer = got or answer
        local r = read(pick, protected).reach
        return r and table.concat({ r.file, r.page, r.pages }, " ")
    end
    TestRunner:assertEqual(reach({ kind = "full" }, false), "/b/one.epub 100 100")
    TestRunner:assertEqual(reach({ kind = "full", spoiler_consented = true }, true), "/b/one.epub 100 100")
    TestRunner:assertEqual(reach({ kind = "full" }, true), "/b/one.epub 40 100", "ended at the reader's page")
    TestRunner:assertEqual(reach({ kind = "to_position" }, false), "/b/one.epub 40 100")
    TestRunner:assertEqual(reach({ kind = "section", start_page = 1, end_page = 30 }, false), "/b/one.epub 30 100")
    TestRunner:assertEqual(reach({ kind = "section", start_page = 1, end_page = 30, starts_at = FROM }, false), nil,
        "from a heading on: what stands above it is missing")
    TestRunner:assertEqual(reach({ kind = "section", start_page = 1, end_page = 30, ends_at = UPTO }, false), nil,
        "its last page only as far as the next heading")
    TestRunner:assertEqual(reach({ kind = "section", start_page = 5, end_page = 30 }, false), nil)
    TestRunner:assertEqual(reach({ kind = "from_section", start_page = 5 }, false), nil)
    TestRunner:assertEqual(reach({ kind = "page" }, false), nil)
    local cut = { text = "a part", truncated = true, coverage_start = 0, coverage_end = 30 }
    TestRunner:assertEqual(reach({ kind = "full" }, false, cut), nil, "a limit cut it")
    TestRunner:assertEqual(reach({ kind = "to_position" }, false, cut), nil)
end)

TestRunner:test("the chat knows it wherever a part goes in: by itself, with a run, attached; out again with it", finding(function()
    local function holds(history) return MessageHistory.textUpTo(history:getMessages(), "/b/one.epub", 100) end
    local function chat()
        local h = MessageHistory:new(nil, nil)
        h:addUserMessage("Who is she?", true)
        return h
    end
    reset()
    local h = chat()
    TestRunner:assertEqual(holds(h), nil)
    BookPart.putAlong(h, read({ kind = "to_position", standing = "full" }, true))
    TestRunner:assertEqual(holds(h), 40)
    for _idx, standing in ipairs({ "full", false }) do
        h = chat()
        BookPart.joinRun({}, h, read({ kind = "full", standing = standing or nil }, false), { ui = ui, features = {},
            provider = "openai", model = "unknown-model", data = {} }, function() end)
        TestRunner:assertEqual(holds(h), 100, standing and "along by itself" or "picked by hand")
    end
    h = chat()
    BookPart.putAlong(h, read({ kind = "section", start_page = 31, end_page = 60, standing = "chapter" }, false))
    TestRunner:assertEqual(holds(h), nil, "a chapter")
    Attachments.clear()
    attachList("/b/one.epub")
    rec:tap("\u{25CB} Full document")
    h = chat()
    Attachments.addTo(h, Attachments.getList(), {}, "/b/one.epub")
    Attachments.clear()
    TestRunner:assertEqual(holds(h), 100, "attached")
    Attachments.takeBack(h)
    TestRunner:assertEqual(holds(h), nil, "a reply that brought nothing: out again")
    Attachments.clear()
end))

package.loaded["koassistant.request.context_extractor"] = kept
package.loaded["koassistant.ui.book_part"] = nil

print("")
print(string.rep("-", 50))
TestRunner:summary()
return TestRunner.failed == 0
