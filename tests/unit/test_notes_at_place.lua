-- B917 (ruled 2026-12-21): a request that keeps to the reader's place sends
-- no highlight and no note from a later page ("if it doesnt send book text,
-- why should it send notes pertaining to later, un sent book text").
--
-- One decision (BookSettings.notesStopAtPlace), one test of a highlight
-- (ContextExtractor.isAfterPlace), and three readers that ask them: the
-- dispatch's extraction, the question before it, a chat about an X-Ray entry.
-- The hand-off from the dispatch into the extraction is run here with the
-- dispatch's own expression, cut from its source.
--
-- Run: lua tests/unit/test_notes_at_place.lua  (or lua tests/run_tests.lua --unit)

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
package.loaded["ui/widget/buttondialog"] = package.loaded["ui/widget/buttondialog"] or {}
-- (what this file loads while its stand-in for a book's stored settings is in
-- place is unloaded at its end: the suite runs every file in one process)
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
local TestRunner = require("test_runner"):new()
local CE = require("koassistant.request.context_extractor")
local BookSettings = require("koassistant.books.book_settings")
local Gates = require("koassistant.request.privacy_gates")

local function read(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

print("Running: test_notes_at_place")
print("")

-- A reflowable book of 30 pages, the reader on page `at`; a page starts at "xp_pN"
local function makeDoc(at, opts)
    opts = opts or {}
    local doc = { info = { number_of_pages = 30, has_pages = false }, current = "xp_p" .. at, file = "/books/a.epub" }
    function doc:getXPointer() return self.current end
    function doc:getPageFromXPointer(xp) return tonumber(tostring(xp):match("xp_p(%d+)")) end
    function doc:getVisiblePageCount() return opts.two_pages and 2 or 1 end
    return doc
end
-- KOReader's list: highlights in book order, a page bookmark among them. The
-- stored `pageno` of the third is stale on purpose (an old layout's number).
local function marks()
    return {
        { drawer = "lighten", text = "early mark", page = "xp_p3", pageno = 3, chapter = "One" },
        { page = "xp_p5", text = "a page bookmark's words" },
        { drawer = "lighten", text = "mark on this page", page = "xp_p10", pageno = 10, chapter = "Two", note = "mine" },
        { drawer = "lighten", text = "later mark", page = "xp_p20", pageno = 2, chapter = "Four", note = "what happens next" },
        { drawer = "lighten", text = "last mark", page = "xp_p28", pageno = 28, chapter = "Five" },
    }
end
local function liveUi(at, opts)
    opts = opts or {}
    return { document = makeDoc(at, opts), annotation = { annotations = marks() },
        view = { view_mode = opts.scroll and "scroll" or "page", state = { page = at } } }
end

-- ── a highlight's page, and the reader's ─────────────────────────────────────

TestRunner:test("a highlight's page is read from its own place in the open book, never from a stale stored number", function()
    local doc = makeDoc(10)
    local later = marks()[4]
    TestRunner:assertEqual(CE.annotationPage(later, doc), 20, "the open layout's page")
    TestRunner:assertEqual(CE.annotationPage(later, nil), 2, "no document: the stored number")
    TestRunner:assertEqual(CE.annotationPage({ page = 7, pageno = 7 }, nil), 7, "a PDF's page is a number")
    TestRunner:assertEqual(CE.annotationPage({ text = "x" }, doc), nil, "not known")
end)

TestRunner:test("the reader's place is the last page in front of them", function()
    TestRunner:assertEqual(CE.lastPageOnScreen(liveUi(10)), 10, "one page")
    TestRunner:assertEqual(CE.lastPageOnScreen(liveUi(10, { two_pages = true })), 11, "two pages side by side")
    TestRunner:assertEqual(CE.lastPageOnScreen(liveUi(10, { scroll = true })), 11, "the continuous view shows into the next page")
    local pdf = { document = { info = { has_pages = true } }, view = { state = { page = 4 } } }
    TestRunner:assertEqual(CE.lastPageOnScreen(pdf), 4, "a PDF")
    pdf.view.page_scroll = true
    TestRunner:assertEqual(CE.lastPageOnScreen(pdf), 5, "a PDF in the continuous view")
    TestRunner:assertEqual(CE.lastPageOnScreen(nil), nil)
    TestRunner:assertEqual(CE.lastPageOnScreen({}), nil, "no document")
end)

TestRunner:test("a highlight is later only when it starts on a page after the place", function()
    local doc = makeDoc(10)
    local m = marks()
    TestRunner:assertFalse(CE.isAfterPlace(m[1], 10, doc), "before")
    TestRunner:assertFalse(CE.isAfterPlace(m[3], 10, doc), "on the page the reader is on")
    TestRunner:assertTrue(CE.isAfterPlace(m[4], 10, doc), "after, whatever its stale number says")
    TestRunner:assertFalse(CE.isAfterPlace(m[4], nil, doc), "no place: nothing is later")
    TestRunner:assertFalse(CE.isAfterPlace({ drawer = "lighten", text = "x" }, 10, doc), "a page not known stays")
end)

-- ── the formatters ───────────────────────────────────────────────────────────

TestRunner:test("with a place the formatters keep what is up to it, count the rest and say so in one line", function()
    local doc = makeDoc(10)
    local h = CE.formatHighlights(marks(), { up_to_page = 10, document = doc })
    TestRunner:assertEqual(h.count, 2)
    TestRunner:assertEqual(h.left_out, 2)
    TestRunner:assertEqual(#h.items, 2)
    TestRunner:assertTrue(h.formatted:find("early mark", 1, true) ~= nil)
    TestRunner:assertTrue(h.formatted:find("mark on this page", 1, true) ~= nil)
    TestRunner:assertTrue(h.formatted:find("later mark", 1, true) == nil, "the later highlight is not in the text")
    TestRunner:assertTrue(h.formatted:find("last mark", 1, true) == nil)
    TestRunner:assertTrue(h.formatted:find("Four", 1, true) == nil, "nor its chapter's title")
    TestRunner:assertTrue(h.formatted:find("(Not included: 2 highlights from pages after the reader's current place.)", 1, true) ~= nil,
        h.formatted)
    local a = CE.formatAnnotations(marks(), { up_to_page = 10, document = doc })
    TestRunner:assertEqual(a.count, 2)
    TestRunner:assertEqual(a.left_out, 2)
    TestRunner:assertTrue(a.formatted:find("[Note: mine]", 1, true) ~= nil, "the note of the page the reader is on")
    TestRunner:assertTrue(a.formatted:find("what happens next", 1, true) == nil, "a later highlight's note is not in the text")
    TestRunner:assertTrue(a.formatted:find("(Not included: 2 highlights (with their notes) from pages after", 1, true) ~= nil, a.formatted)
    TestRunner:assertEqual(CE.leftOutLine(1), "(Not included: 1 highlight from pages after the reader's current place.)")
    TestRunner:assertEqual(CE.leftOutLine(0), nil)
end)

TestRunner:test("with nothing kept the block is empty, so its section leaves the prompt", function()
    local doc = makeDoc(1)
    local h = CE.formatHighlights(marks(), { up_to_page = 1, document = doc })
    TestRunner:assertEqual(h.formatted, "")
    TestRunner:assertEqual(h.count, 0)
    TestRunner:assertEqual(h.left_out, 4)
    local a = CE.formatAnnotations(marks(), { up_to_page = 1, document = doc })
    TestRunner:assertEqual(a.formatted, "")
    TestRunner:assertEqual(a.left_out, 4)
end)

TestRunner:test("without a place nothing changes: every highlight, no line, the count's cap as before", function()
    local h = CE.formatHighlights(marks())
    TestRunner:assertEqual(h.count, 4)
    TestRunner:assertEqual(h.left_out, 0)
    TestRunner:assertTrue(h.formatted:find("Not included", 1, true) == nil)
    TestRunner:assertTrue(h.formatted:find("later mark", 1, true) ~= nil)
    h = CE.formatHighlights(marks(), { max_count = 1 })
    TestRunner:assertEqual(h.count, 1, "the cap")
    TestRunner:assertEqual(h.left_out, 0)
    -- with a place, the cap still holds for what is kept and the later ones are all counted
    h = CE.formatHighlights(marks(), { max_count = 1, up_to_page = 10, document = makeDoc(10) })
    TestRunner:assertEqual(h.count, 1)
    TestRunner:assertEqual(h.left_out, 2)
end)

-- ── a closed book's place ────────────────────────────────────────────────────

local stored = {}
local kept_docsettings = package.loaded["docsettings"]
package.loaded["docsettings"] = {
    open = function(_self, _path)
        return { readSetting = function(_s, key) return stored[key] end }
    end,
}

TestRunner:test("a closed book's place comes from what KOReader stored at its close", function()
    stored = { percent_finished = 10 / 30, doc_pages = 30 }
    TestRunner:assertEqual(CE.readSidecarPlacePage("/books/a.epub"), 10, "page 10 of 30, float-safe")
    stored = { percent_finished = 0.335, doc_pages = 30 }
    TestRunner:assertEqual(CE.readSidecarPlacePage("/books/a.epub"), 11, "a place inside page 11 (the continuous view)")
    stored = { last_page = 4, percent_finished = 0.9, doc_pages = 100 }
    TestRunner:assertEqual(CE.readSidecarPlacePage("/books/a.pdf"), 4, "a PDF's stored page")
    stored = { doc_pages = 30 }
    TestRunner:assertEqual(CE.readSidecarPlacePage("/books/a.epub"), nil, "no stored place: not known")
    stored = { percent_finished = 0.5 }
    TestRunner:assertEqual(CE.readSidecarPlacePage("/books/a.epub"), nil, "no page count: not known")
    TestRunner:assertEqual(CE.readSidecarPlacePage(nil), nil)
end)

-- ── the one decision ─────────────────────────────────────────────────────────

local function ds(values)
    return { readSetting = function(_self, key) return (values or {})[key] end }
end

TestRunner:test("notesStopAtPlace: true while spoiler protection holds for the run's book", function()
    TestRunner:assertTrue(BookSettings.notesStopAtPlace(ds(), {}), "the shipped default")
    TestRunner:assertTrue(BookSettings.notesStopAtPlace(ds(), { spoiler_free_chat = true }))
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds(), { spoiler_free_chat = false }), "off for all books")
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds({ koassistant_book_spoiler_free = false }), {}), "off for this book")
    TestRunner:assertTrue(BookSettings.notesStopAtPlace(ds({ koassistant_book_spoiler_free = true }), { spoiler_free_chat = false }),
        "on for this book")
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds({ summary = { status = "complete" } }), {}), "a finished book")
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds({ koassistant_book_research_mode = true }), {}), "research mode")
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds(), {}, { session = false }), "the chat's chip off")
    TestRunner:assertTrue(BookSettings.notesStopAtPlace(ds({ summary = { status = "complete" } }), {}, { session = true }),
        "the chat's chip on")
end)

TestRunner:test("notesStopAtPlace: false for a run that reaches past the place on the reader's own word", function()
    for _idx, flag in ipairs({ "_complete_analysis", "_update_to_full_progress", "_full_document_xray", "_spoiler_scope_consent" }) do
        TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds(), { [flag] = true }), flag)
    end
end)

TestRunner:test("notesStopAtPlace: false where there is no book to keep a place in", function()
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds(), {}, { context = "general" }))
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds(), {}, { context = "library" }))
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds(), { is_general_context = true }))
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds(), { is_library_context = true }))
    TestRunner:assertFalse(BookSettings.notesStopAtPlace(ds(), { _xray_entry_book = false }, { context = "highlight" }),
        "words selected in a general chat's window")
    TestRunner:assertTrue(BookSettings.notesStopAtPlace(ds(), { _xray_entry_book = "/books/b.epub" }, { context = "highlight" }),
        "another book's window: that book's protection")
end)

TestRunner:test("notesStopAtPlace does not read an action's skip_spoiler (Recap and Analyze Notes follow the place too)", function()
    local src = read("koassistant/books/book_settings.lua")
    local body = src:match("function BookSettings%.notesStopAtPlace%(.-\nend\n")
    TestRunner:assertTrue(body ~= nil, "the function")
    TestRunner:assertTrue(body:find("skip_spoiler", 1, true) == nil, "the flag is not read in the function's code")
    local Actions = require("koassistant.prompts.actions")
    for _idx, id in ipairs({ "recap", "analyze_highlights" }) do
        local action = Actions.getById and Actions.getById(id)
        if action then
            TestRunner:assertEqual(action.skip_spoiler, true, id .. " words its own reminder")
            TestRunner:assertTrue(action.use_highlights == true, id .. " takes highlights")
        end
    end
end)

-- ── the extraction, and the hand-off from the dispatch ───────────────────────

local ALLOW = { enable_highlights_sharing = true, enable_annotations_sharing = true }
local function settings(extra)
    local s = {}
    for k, v in pairs(ALLOW) do s[k] = v end
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
end
local function extractor(ui, extra)
    local ex = CE:new(ui, settings(extra))
    -- (the reading statistics and the per-book values need more of a reader than this test has)
    ex.getReadingStats = function() return {} end
    ex.getBookPrivacyOverrides = function() return {} end
    return ex
end
local TAKES = { use_highlights = true, use_annotations = true, prompt = "{highlights_section}{annotations_section}" }

TestRunner:test("extractForAction: with the setting, later highlights and notes are not in the data", function()
    local data = extractor(liveUi(10), { _notes_stop_at_place = true }):extractForAction(TAKES)
    TestRunner:assertTrue(data.highlights:find("early mark", 1, true) ~= nil)
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) == nil)
    TestRunner:assertTrue(data.annotations:find("what happens next", 1, true) == nil)
    TestRunner:assertTrue(data.annotations:find("[Note: mine]", 1, true) ~= nil)
    TestRunner:assertEqual(data._notes_left_out, 2)
    TestRunner:assertEqual(data._notes_kept, 2)
end)

TestRunner:test("extractForAction: without the setting everything goes, and nothing is reported", function()
    local data = extractor(liveUi(10)):extractForAction(TAKES)
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) ~= nil)
    TestRunner:assertTrue(data.annotations:find("what happens next", 1, true) ~= nil)
    TestRunner:assertEqual(data._notes_left_out, nil)
    TestRunner:assertEqual(data._notes_kept, nil)
end)

TestRunner:test("extractForAction: the reader at the last highlight's page leaves nothing out", function()
    local data = extractor(liveUi(28), { _notes_stop_at_place = true }):extractForAction(TAKES)
    TestRunner:assertTrue(data.highlights:find("last mark", 1, true) ~= nil)
    TestRunner:assertEqual(data._notes_left_out, nil)
end)

TestRunner:test("extractForAction: every highlight later means an empty block and a count for the dispatch's question", function()
    local data = extractor(liveUi(1), { _notes_stop_at_place = true }):extractForAction(TAKES)
    TestRunner:assertEqual(data.highlights, "")
    TestRunner:assertEqual(data.annotations, "")
    TestRunner:assertEqual(data._notes_left_out, 4)
    TestRunner:assertEqual(data._notes_kept, 0)
    -- the line above the answer names the true reason (the reader HAS highlights)
    local said = table.concat(data._unavailable_data or {}, " | ")
    TestRunner:assertTrue(said:find("highlights (all on later pages)", 1, true) ~= nil, said)
    TestRunner:assertTrue(said:find("annotations (all on later pages)", 1, true) ~= nil, said)
    TestRunner:assertTrue(said:find("none found", 1, true) == nil, said)
end)

TestRunner:test("extractForAction: a book with no highlight at all still says none found", function()
    local ui = liveUi(1)
    ui.annotation.annotations = {}
    local data = extractor(ui, { _notes_stop_at_place = true }):extractForAction(TAKES)
    local said = table.concat(data._unavailable_data or {}, " | ")
    TestRunner:assertTrue(said:find("highlights (none found)", 1, true) ~= nil, said)
    TestRunner:assertTrue(said:find("later pages", 1, true) == nil, said)
end)

TestRunner:test("extractForAction: an action that reads highlights alone names what it lacks once", function()
    -- the highlights block and the notes block both met "none found" for the
    -- highlights, and the notice above an answer named them twice
    local ui = liveUi(1)
    ui.annotation.annotations = {}
    local data = extractor(ui, {}):extractForAction({ id = "recap_like", use_highlights = true, prompt = "{highlights}" })
    TestRunner:assertEqual(table.concat(data._unavailable_data or {}, " | "), "highlights (none found)")
end)

TestRunner:test("extractForAction: a closed book is cut at its stored place, by the numbers its highlights carry", function()
    local list = marks()
    list[4].pageno = 20  -- (as KOReader stores it at the book's close)
    stored = { annotations = list, percent_finished = 10 / 30, doc_pages = 30 }
    local ex = CE:new(nil, settings({ document_path = "/books/a.epub", _notes_stop_at_place = true }))
    ex.getBookPrivacyOverrides = function() return {} end
    local data = ex:extractForAction(TAKES)
    TestRunner:assertTrue(data.highlights:find("mark on this page", 1, true) ~= nil)
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) == nil)
    TestRunner:assertEqual(data._notes_left_out, 2)
    -- a closed book whose place is not known keeps everything
    stored = { annotations = list }
    ex = CE:new(nil, settings({ document_path = "/books/a.epub", _notes_stop_at_place = true }))
    ex.getBookPrivacyOverrides = function() return {} end
    data = ex:extractForAction(TAKES)
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) ~= nil)
    TestRunner:assertEqual(data._notes_left_out, nil)
end)

-- The dispatch hands the decision to the extractor as one of its settings. Its
-- own expression, cut from the source at both extractors (the open book's and
-- the closed book's), is evaluated here and its value is what the extractor
-- above is given, through the same privacy copy.
local dialogs_src = read("koassistant/ui/dialogs.lua")
local HANDOFF = "_notes_stop_at_place = (BookSettings%.notesStopAtPlace%(per_book_ds, config%.features,%s*"
    .. "{ session = temp_config%.features and temp_config%.features%._spoiler_free_active, context = context }%)),"

TestRunner:test("the dispatch hands its decision to both extractors, and the extraction follows it", function()
    local count = select(2, dialogs_src:gsub(HANDOFF, ""))
    TestRunner:assertEqual(count, 2, "the open book's extractor and the closed book's")
    local expr = dialogs_src:match(HANDOFF)
    local decide = assert(load("local BookSettings, per_book_ds, config, temp_config, context = ...; return " .. expr))
    local function run(book, features, session, context)
        local stop = decide(BookSettings, ds(book), { features = features },
            { features = { _spoiler_free_active = session } }, context)
        local ex = CE:new(liveUi(10), Gates.copyPrivacy(settings(), { _notes_stop_at_place = stop }))
        ex.getReadingStats = function() return {} end
        ex.getBookPrivacyOverrides = function() return {} end
        return ex:extractForAction(TAKES)
    end
    local data = run({}, {}, nil, "book")
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) == nil, "protected: left out")
    TestRunner:assertEqual(data._notes_left_out, 2)
    data = run({ koassistant_book_spoiler_free = false }, {}, nil, "book")
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) ~= nil, "protection off for the book: sent")
    data = run({}, {}, false, "highlight")
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) ~= nil, "the chat's chip off: sent")
    data = run({}, { _complete_analysis = true }, nil, "book")
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) ~= nil, "a complete run: sent")
    data = run({}, {}, nil, "general")
    TestRunner:assertTrue(data.highlights:find("later mark", 1, true) ~= nil, "a general run: sent")
end)

TestRunner:test("the dispatch says what was left out as the request goes, and asks when nothing is left for an action that needs highlights", function()
    local send = dialogs_src:match("local function sendQuery%(%)(.-)\n    end\n")
    TestRunner:assertTrue(send ~= nil, "sendQuery")
    TestRunner:assertTrue(send:find("message_data._notes_left_out", 1, true) ~= nil, "the notice reads the count")
    TestRunner:assertTrue(send:find("not message_data._background_request", 1, true) ~= nil, "never by a run nobody watches")
    local ask_at = dialogs_src:find("Step 0.4 (B917)", 1, true)
    local empty_at = dialogs_src:find("Step 0.5 (A8)", 1, true)
    TestRunner:assertTrue(ask_at ~= nil and empty_at ~= nil and ask_at < empty_at, "the question comes first in the chain")
    local ask = dialogs_src:sub(ask_at, empty_at)
    TestRunner:assertTrue(ask:find('req == "highlights"', 1, true) ~= nil, "only an action that requires highlights")
    TestRunner:assertTrue(ask:find("(message_data._notes_kept or 0) == 0", 1, true) ~= nil, "only when nothing is kept")
    TestRunner:assertTrue(ask:find("runPreSendWarnings()", 1, true) ~= nil, "Send without them goes on through the chain")
    TestRunner:assertTrue(ask:find("—", 1, true) == nil or ask:match('_%("[^"]*—') == nil, "no em dash in what the reader reads")
end)

-- ── the question before the dispatch, and a chat about an X-Ray entry ────────

TestRunner:test("the question's amounts and a chat about an X-Ray entry ask the same rule", function()
    local da = read("koassistant/ui/data_access.lua")
    TestRunner:assertTrue(da:find("notesStopAtPlace", 1, true) ~= nil, "the question asks the one decision")
    TestRunner:assertTrue(da:find("CE.isHighlight(a) and not CE.isAfterPlace(a, notes_up_to, ui.document)", 1, true) ~= nil)
    TestRunner:assertEqual(select(2, da:gsub("if sendable%(a%) then", "")), 2, "the amounts and what there is to ask about")
    -- a count smaller than the book's says why
    TestRunner:assertTrue(da:find("if later > 0 then", 1, true) ~= nil
        and da:find('_("your highlights up to this page (%1)")', 1, true) ~= nil
        and da:find('_("your notes on highlights up to this page (%1)")', 1, true) ~= nil,
        "the amounts say they stop at this page when later highlights are left out")
    local xb = read("koassistant/xray/xray_browser.lua")
    TestRunner:assertTrue(xb:find("item_highlights, chat_highlights = findItemHighlights(item, self.ui, chat_up_to)", 1, true) ~= nil)
    TestRunner:assertTrue(xb:find("for _idx, hl in ipairs(chat_highlights) do", 1, true) ~= nil, "the chat's block is built from the sendable ones")
    TestRunner:assertTrue(xb:find("local chat_up_to = self:_spoilerGate()", 1, true) ~= nil, "at the browser's own gate")
end)

-- stand-ins put back, and the modules that met them unloaded
package.loaded["docsettings"] = kept_docsettings
for name in pairs(package.loaded) do
    if not loaded_before[name] and type(name) == "string" and name:match("^koassistant%.") then
        package.loaded[name] = nil
    end
end

TestRunner:summary()
return TestRunner.failed == 0
