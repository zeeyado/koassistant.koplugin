-- B935: a passage's run that names no source for {document_context_section}
-- (a direct tap on Explain in Context, Analyze in Context or Thematic
-- Connection, a copy of one of them, a custom action with the placeholder)
-- read the book's text and sent none of it: the section fills in by the
-- source alone, and with none it stayed empty.
-- B941: the same for a run on the book itself, which only a copy or the
-- reader's own action starts without a source (a copy of Key Arguments has
-- no source popup).
--
-- One decision (Dialogs.defaultSource) and two readers that ask it: the
-- dispatch, whose own block is cut from the source and run here, and the
-- question before it, whose amount must name what the dispatch sends.
--
-- Run: lua tests/unit/test_default_source.lua  (or lua tests/run_tests.lua --unit)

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
local TestRunner = require("test_runner"):new()
local Dialogs = require("koassistant.ui.dialogs")
local DataAccess = require("koassistant.ui.data_access")
local CE = require("koassistant.request.context_extractor")
local MessageBuilder = require("koassistant.request.message_builder")
local Actions = require("koassistant.prompts.actions")

local function read(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local function upvalue(fn, name)
    local i = 1
    while true do
        local n, v = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == name then return v end
        i = i + 1
    end
end

print("Running: test_default_source")
print("")

-- The book's own values, as its settings file would hold them. Both copies of
-- the per-book reader are stood in for (an earlier file of the suite may have
-- swapped the loaded module, and the dialogs module keeps the one it met).
local BookSettings = upvalue(Dialogs.defaultSource, "BookSettings") or require("koassistant.books.book_settings")
local book_values = {}
local function ds()
    return { readSetting = function(_self, key) return book_values[key] end }
end
local sds_tables, kept_resolve = {}, {}
for _idx, t in ipairs({ upvalue(Dialogs.defaultSource, "SafeDocSettings"),
        require("koassistant.storage.doc_settings") }) do
    if t and not kept_resolve[t] then
        sds_tables[#sds_tables + 1] = t
        kept_resolve[t] = t.resolve
        t.resolve = function() return ds() end
    end
end

local OPEN = "/books/a.epub"
-- A reflowable book of 30 pages, the reader on page `at`; a page starts at "xp_pN"
local function liveUi(at, opts)
    opts = opts or {}
    local doc = { info = { number_of_pages = 30, has_pages = false }, current = "xp_p" .. at, file = OPEN }
    function doc:getXPointer() return self.current end
    function doc:getPageFromXPointer(xp) return tonumber(tostring(xp):match("xp_p(%d+)")) end
    function doc:getVisiblePageCount() return opts.two_pages and 2 or 1 end
    return { document = doc, view = { view_mode = opts.scroll and "scroll" or "page", state = { page = at } } }
end
local EXPLAIN = assert(Actions.getById("explain_in_context"))
local THEMATIC = assert(Actions.getById("thematic_connection"))
-- A copy of Key Arguments as Duplicate makes it: the prompt and the data
-- flags, no source popup
local KEY_ARGUMENTS = assert(Actions.getById("key_arguments"))
local COPY = { id = "ui_1", context = "book", text = "Key Arguments Copy", prompt = KEY_ARGUMENTS.prompt,
    use_book_text = true, skip_spoiler = true }
-- the features of a run on the open book itself
local function onBook(extra)
    local f = { is_book_context = true, book_metadata = { file = OPEN, title = "A Book" } }
    for k, v in pairs(extra or {}) do f[k] = v end
    return f
end
local SO_FAR_LEAD = "only up to the reader's current position"
local function pick(action, features, ui, opts)
    opts = opts or {}
    opts.provider = opts.provider or "openai"
    return Dialogs.defaultSource(action, features or {}, ui or liveUi(10), opts)
end

-- ── the pages up to the reader's place ──────────────────────────────────────

TestRunner:test("rangeToPlace: the book's start up to the last page in front of the reader", function()
    local r = Dialogs.rangeToPlace(liveUi(10))
    TestRunner:assertEqual(r.start_page, 1)
    TestRunner:assertEqual(r.end_page, 10)
    TestRunner:assertEqual(r.to_place, true)
    TestRunner:assertEqual(Dialogs.rangeToPlace(liveUi(10, { two_pages = true })).end_page, 11,
        "two pages side by side: the passage can stand on the second")
    TestRunner:assertEqual(Dialogs.rangeToPlace(liveUi(10, { scroll = true })).end_page, 11, "the continuous view")
    local pdf = { document = { info = { has_pages = true }, file = OPEN }, view = { state = { page = 4 } } }
    TestRunner:assertEqual(Dialogs.rangeToPlace(pdf).end_page, 4, "a PDF")
end)

TestRunner:test("rangeToPlace: from a section's start it is a chosen part, and never runs backwards", function()
    local r = Dialogs.rangeToPlace(liveUi(10), 6)
    TestRunner:assertEqual(r.start_page, 6)
    TestRunner:assertEqual(r.end_page, 10)
    TestRunner:assertEqual(r.to_place, nil, "not the book up to the place")
    r = Dialogs.rangeToPlace(liveUi(10), 12)
    TestRunner:assertEqual(r.end_page, 12, "a section that starts after the place: its first page")
    TestRunner:assertEqual(Dialogs.rangeToPlace(nil), nil, "no reader")
    TestRunner:assertEqual(Dialogs.rangeToPlace({}), nil, "no page known")
end)

-- ── the one decision ─────────────────────────────────────────────────────────

TestRunner:test("a passage's run with no source sends the book's text up to the reader's place", function()
    book_values = {}
    for _idx, case in ipairs({
        { name = "the text on Ask (as shipped)", features = {} },
        { name = "the text on Allow", features = { enable_book_text_extraction = true } },
        { name = "the open book's own window", features = { _xray_entry_book = OPEN } },
    }) do
        local d = pick(EXPLAIN, case.features)
        TestRunner:assertTrue(d ~= nil, case.name)
        TestRunner:assertEqual(d.source, "full_text", case.name)
        TestRunner:assertEqual(d.scope.start_page, 1, case.name)
        TestRunner:assertEqual(d.scope.end_page, 10, case.name)
        TestRunner:assertEqual(d.scope.to_place, true, case.name)
    end
    -- an action that never searches the book has the same default
    local d = pick(THEMATIC, {})
    TestRunner:assertEqual(d and d.source, "full_text", "Thematic Connection")
    TestRunner:assertEqual(d.scope.end_page, 10)
end)

TestRunner:test("the whole text where the run does not keep to the place", function()
    book_values = {}
    local d = pick(EXPLAIN, { spoiler_free_chat = false })
    TestRunner:assertEqual(d and d.source, "full_text", "protection off for all books")
    TestRunner:assertEqual(d.scope, nil, "no range: the whole text")
    d = pick(EXPLAIN, {}, nil, { session = false })
    TestRunner:assertEqual(d.scope, nil, "the chat's Spoiler chip off")
    d = pick(EXPLAIN, { spoiler_free_chat = false }, nil, { session = true })
    TestRunner:assertEqual(d.scope and d.scope.end_page, 10, "the chip on over the setting")
    d = pick(EXPLAIN, { _spoiler_scope_consent = true })
    TestRunner:assertEqual(d.scope, nil, "the reader confirmed reaching past the place")
    book_values = { [BookSettings.KEY_SPOILER_FREE] = false }
    d = pick(EXPLAIN, {})
    TestRunner:assertEqual(d.scope, nil, "protection off for this book")
    book_values = {}
end)

TestRunner:test("no default where nothing of the book may go", function()
    book_values = {}
    TestRunner:assertEqual(pick(EXPLAIN, { enable_book_text_extraction = "never" }), nil, "Never for all books")
    TestRunner:assertEqual(pick(EXPLAIN, { _data_once = { book = OPEN, kinds = { book_text = false } } }), nil,
        "declined for this run (Continue without)")
    book_values = { [BookSettings.KEY_TEXT_EXTRACTION] = false }
    TestRunner:assertEqual(pick(EXPLAIN, { enable_book_text_extraction = true }), nil, "Never for this book")
    book_values = {}
end)

TestRunner:test("a run on the book with no source: its text up to the place, worded as a run so far", function()
    book_values = {}
    for _idx, case in ipairs({
        { name = "the text on Ask (as shipped)", features = onBook() },
        { name = "the text on Allow", features = onBook({ enable_book_text_extraction = true }) },
        { name = "a run that names no book: the open one", features = { is_book_context = true } },
    }) do
        local d = pick(COPY, case.features)
        TestRunner:assertTrue(d ~= nil, case.name)
        TestRunner:assertEqual(d.source, "full_text", case.name)
        TestRunner:assertEqual(d.scope.start_page, 1, case.name)
        TestRunner:assertEqual(d.scope.end_page, 10, case.name)
        TestRunner:assertEqual(d.scope.to_place, true, case.name)
        TestRunner:assertEqual(d.so_far and d.so_far.kind, "so_far", case.name)
        TestRunner:assertEqual(d.so_far.position, "33%", case.name .. ": page 10 of 30")
    end
    -- the position may not go: the scope names no place
    local d = pick(COPY, onBook({ enable_basic_stats = false }))
    TestRunner:assertEqual(d.scope and d.scope.end_page, 10, "the text still stops at the place")
    TestRunner:assertEqual(d.so_far and d.so_far.kind, "so_far")
    TestRunner:assertEqual(d.so_far.position, nil, "no percent where the position is off")
    -- a passage's run is about the passage: no wording of its own
    TestRunner:assertEqual(pick(EXPLAIN, {}).so_far, nil, "a passage's run")
end)

TestRunner:test("a run on the book: the whole text where it does not keep to the place, nothing where nothing may go", function()
    book_values = {}
    local d = pick(COPY, onBook({ spoiler_free_chat = false }))
    TestRunner:assertEqual(d and d.source, "full_text", "protection off for all books")
    TestRunner:assertEqual(d.scope, nil, "no range: the whole text")
    TestRunner:assertEqual(d.so_far, nil, "and the prompt as written")
    d = pick(COPY, onBook(), nil, { session = false })
    TestRunner:assertEqual(d.scope, nil, "the chat's Spoiler chip off")
    -- a part the reader chose (a section run sets this) is never cut at the place
    d = pick(COPY, onBook({ _full_document_xray = true }))
    TestRunner:assertEqual(d.scope, nil, "a run on a chosen part")
    TestRunner:assertEqual(d.so_far, nil)
    -- nothing of the book may go: no source, and the run is still worded
    -- for the place it keeps to (the popup's "Up to current position" with
    -- AI knowledge); without protection there is nothing to say
    for _idx, case in ipairs({
        { name = "Never for all books", features = onBook({ enable_book_text_extraction = "never" }) },
        { name = "declined for this run (Continue without)",
            features = onBook({ _data_once = { book = OPEN, kinds = { book_text = false } } }) },
        { name = "Never for this book", features = onBook({ enable_book_text_extraction = true }),
            book = { [BookSettings.KEY_TEXT_EXTRACTION] = false } },
    }) do
        book_values = case.book or {}
        d = pick(COPY, case.features)
        TestRunner:assertTrue(d ~= nil, case.name)
        TestRunner:assertEqual(d.source, nil, case.name .. ": no text goes")
        TestRunner:assertEqual(d.scope, nil, case.name)
        TestRunner:assertEqual(d.so_far and d.so_far.position, "33%", case.name .. ": worded for the place")
        case.features.spoiler_free_chat = false
        TestRunner:assertEqual(pick(COPY, case.features), nil, case.name .. ", protection off")
    end
    book_values = {}
    -- a run that saves the book's result for the whole work (an action of
    -- custom_actions.lua can) is never cut at the place: what it saves is
    -- not a part's
    local saved = { id = "config_8", context = "book", prompt = COPY.prompt, use_book_text = true,
        use_response_caching = true }
    d = pick(saved, onBook())
    TestRunner:assertEqual(d and d.source, "full_text", "an action that saves the book's result")
    TestRunner:assertEqual(d.scope, nil, "the whole text, under protection too")
    TestRunner:assertEqual(d.so_far, nil, "and the prompt as written")
    TestRunner:assertEqual(pick(saved, onBook({ enable_book_text_extraction = "never" })), nil,
        "nothing to word where no text may go")
    -- a saved result that follows the reader's position is a part's
    local placed = { id = "config_9", context = "book", prompt = COPY.prompt, use_book_text = true,
        use_response_caching = true, use_reading_progress = true }
    d = pick(placed, onBook())
    TestRunner:assertEqual(d.scope and d.scope.end_page, 10, "a result kept up to the position")
    TestRunner:assertEqual(d.so_far and d.so_far.kind, "so_far")
    -- the built-ins that read another placeholder keep their own way
    TestRunner:assertEqual(pick(assert(Actions.getById("summarize_full_document")), onBook()), nil,
        "Summary reads {full_document_section}")
    TestRunner:assertEqual(pick(assert(Actions.getById("recap")), onBook()), nil, "Recap reads {book_text_section}")
end)

TestRunner:test("no default for a run that is not about the open book", function()
    book_values = {}
    TestRunner:assertEqual(pick(COPY, { is_book_context = true, book_metadata = { file = "/books/b.epub" } }), nil,
        "a run on another book (the text is read from the open one)")
    TestRunner:assertEqual(Dialogs.defaultSource(COPY, onBook(), nil, { provider = "openai" }), nil,
        "a run on a closed book")
    TestRunner:assertEqual(pick(EXPLAIN, { is_general_context = true }), nil)
    TestRunner:assertEqual(pick(EXPLAIN, { is_library_context = true }), nil)
    TestRunner:assertEqual(pick(EXPLAIN, { _xray_entry_book = "/books/b.epub" }), nil, "another book's window")
    TestRunner:assertEqual(pick(EXPLAIN, { _xray_entry_book = false }), nil, "a general chat's window")
    TestRunner:assertEqual(Dialogs.defaultSource(EXPLAIN, {}, nil, { provider = "openai" }), nil, "no book open")
    TestRunner:assertEqual(Dialogs.defaultSource(EXPLAIN, {}, { document = { file = OPEN } }, { provider = "openai" }), nil,
        "the run keeps to a place that is not known: nothing rather than the whole text")
end)

TestRunner:test("no default for an action that reads no text for that section", function()
    book_values = {}
    TestRunner:assertEqual(pick({ id = "a", prompt = "{highlighted_text}\n{book_text_section}", use_book_text = true }, {}), nil,
        "another placeholder")
    TestRunner:assertEqual(pick({ id = "a", prompt = "{highlighted_text}\n{document_context_section}" }, {}), nil,
        "the placeholder without the text flag: nothing is read")
    local copy = { id = "config_3", prompt = EXPLAIN.prompt, use_book_text = true }
    TestRunner:assertEqual((pick(copy, {}) or {}).source, "full_text", "a copy of the built-in (it has no source popup)")
end)

-- ── the dispatch's own block, cut from the source ────────────────────────────

local dialogs_src = read("koassistant/ui/dialogs.lua")
local block = dialogs_src:match(
    '\n(    if source_mode == nil and %(context == "highlight" or context == "book"%) then\n.-\n    end)\n    %-%- Smart retrieval %(D3%): thread')
local run_block
if block then
    run_block = assert(load("local source_mode, highlight_section, context, prompt, temp_config, config, ui, "
        .. "effectiveDispatchProvider = ...\n" .. block .. "\nreturn source_mode, highlight_section, prompt", "the dispatch's block"))
end
-- @return the source, the range the extraction stops at, the action as the
-- run goes on with it
local function dispatch(source_mode, highlight_section, context, features, action)
    return run_block(source_mode, highlight_section, context, action or EXPLAIN,
        { provider = "openai", features = features or {} }, { features = {} }, liveUi(10),
        Dialogs.effectiveDispatchProvider)
end

TestRunner:test("the dispatch takes the default where no source was picked, and leaves a pick alone", function()
    book_values = {}
    TestRunner:assertTrue(block ~= nil, "the dispatch's block is where the test expects it")
    local source, scope = dispatch(nil, nil, "highlight")
    TestRunner:assertEqual(source, "full_text")
    TestRunner:assertEqual(scope and scope.end_page, 10)
    TestRunner:assertEqual(scope.to_place, true)
    source, scope = dispatch(nil, nil, "highlight", { spoiler_free_chat = false })
    TestRunner:assertEqual(source, "full_text")
    TestRunner:assertEqual(scope, nil, "the whole text")
    source, scope = dispatch("ai_knowledge", nil, "highlight")
    TestRunner:assertEqual(source, "ai_knowledge", "the popup's pick stays")
    TestRunner:assertEqual(scope, nil)
    local chosen = { start_page = 3, end_page = 5 }
    source, scope = dispatch("full_text", chosen, "highlight")
    TestRunner:assertEqual(scope, chosen, "and so does its part")
    source = dispatch("smart_retrieval", nil, "highlight")
    TestRunner:assertEqual(source, "smart_retrieval")
    local _src, _scope, went = dispatch(nil, nil, "highlight")
    TestRunner:assertEqual(went, EXPLAIN, "a passage's prompt is not touched")
    source = dispatch(nil, nil, "general", { is_general_context = true })
    TestRunner:assertEqual(source, nil, "a general run")
    source = dispatch(nil, nil, "highlight", { enable_book_text_extraction = "never" })
    TestRunner:assertEqual(source, nil, "Never: nothing, and the prompt's fallback sentence says so")
    -- the block sits after the read of the source transients and before the
    -- code that acts on the source (the summary is dropped for a text source)
    local at = dialogs_src:find(block, 1, true)
    TestRunner:assertTrue(at > dialogs_src:find("local source_mode = config.features and config.features._source_mode", 1, true))
    TestRunner:assertTrue(at < dialogs_src:find("        message_data._source_mode = source_mode", 1, true))
end)

TestRunner:test("the dispatch of a run on the book: the text to the place, and the prompt worded as a run so far", function()
    book_values = {}
    local source, scope, went = dispatch(nil, nil, "book", onBook(), COPY)
    TestRunner:assertEqual(source, "full_text")
    TestRunner:assertEqual(scope and scope.end_page, 10)
    TestRunner:assertEqual(scope.to_place, true)
    TestRunner:assertTrue(went ~= COPY, "the run goes on with a copy of the action")
    TestRunner:assertEqual(COPY.prompt, KEY_ARGUMENTS.prompt, "the action itself is as it was")
    TestRunner:assertEqual(went.prompt, Actions.scopedPrompt(COPY, { kind = "so_far", position = "33%" }),
        "worded by the one function for a run on part of a work")
    TestRunner:assertTrue(went.prompt:find(SO_FAR_LEAD .. " (33%).", 1, true) ~= nil, went.prompt:sub(1, 160))
    -- what the model reads: the lead, the text with its label, no fallback sentence
    local msg = MessageBuilder.build({ prompt = went, context = "book", data = {
        book_metadata = { title = "A Book" }, _source_mode = source,
        full_document = "THE BOOK SO FAR", full_document_label = CE.sectionTextLabel(scope) } })
    TestRunner:assertTrue(msg:find(SO_FAR_LEAD, 1, true) ~= nil, msg:sub(1, 200))
    TestRunner:assertTrue(msg:find("Text from the beginning up to the reader's current page:\nTHE BOOK SO FAR", 1, true) ~= nil, msg)
    TestRunner:assertTrue(msg:find("No document text was provided", 1, true) == nil, "no fallback sentence beside the text")
    -- before the fix: the text read, the section empty, and no sentence either
    local before = MessageBuilder.build({ prompt = COPY, context = "book", data = {
        book_metadata = { title = "A Book" }, full_document = "THE WHOLE BOOK" } })
    TestRunner:assertTrue(before:find("THE WHOLE BOOK", 1, true) == nil and before:find("No document text", 1, true) == nil,
        "the fault this guards: with no source the builder sends neither the text nor the sentence")

    -- without protection: the whole text, the prompt as written
    source, scope, went = dispatch(nil, nil, "book", onBook({ spoiler_free_chat = false }), COPY)
    TestRunner:assertEqual(source, "full_text")
    TestRunner:assertEqual(scope, nil, "the whole text")
    TestRunner:assertEqual(went, COPY, "no copy, no other wording")
    -- the popup's pick of a built-in stays as it is
    source, scope, went = dispatch("ai_knowledge", nil, "book", onBook(), KEY_ARGUMENTS)
    TestRunner:assertEqual(source, "ai_knowledge")
    TestRunner:assertEqual(scope, nil)
    TestRunner:assertEqual(went, KEY_ARGUMENTS)
    -- Never: no text, the prompt's fallback sentence says so, and the run
    -- is still worded for the place it keeps to
    source, scope, went = dispatch(nil, nil, "book", onBook({ enable_book_text_extraction = "never" }), COPY)
    TestRunner:assertEqual(source, nil)
    TestRunner:assertEqual(scope, nil)
    TestRunner:assertTrue(went.prompt:find(SO_FAR_LEAD .. " (33%).", 1, true) ~= nil, went.prompt:sub(1, 160))
    msg = MessageBuilder.build({ prompt = went, context = "book", data = { book_metadata = { title = "A Book" } } })
    TestRunner:assertTrue(msg:find(SO_FAR_LEAD, 1, true) ~= nil and msg:find("No document text was provided", 1, true) ~= nil,
        "the lead and the fallback sentence")
    source, scope, went = dispatch(nil, nil, "book",
        onBook({ enable_book_text_extraction = "never", spoiler_free_chat = false }), COPY)
    TestRunner:assertEqual(source, nil, "Never without protection: nothing")
    TestRunner:assertEqual(went, COPY)
    -- the position off: the wording names no place
    source, scope, went = dispatch(nil, nil, "book", onBook({ enable_basic_stats = false }), COPY)
    TestRunner:assertTrue(went.prompt:find(SO_FAR_LEAD .. ".\n", 1, true) ~= nil, went.prompt:sub(1, 160))
    TestRunner:assertTrue(went.prompt:find("33%", 1, true) == nil, "no percent")
end)

TestRunner:test("with the default the prompt carries the text, labelled as the book up to the reader's page", function()
    book_values = {}
    local source, scope = dispatch(nil, nil, "highlight")
    local function sent(src, label)
        return MessageBuilder.build({ prompt = EXPLAIN, context = "highlight", data = {
            highlighted_text = "a passage", book_metadata = { title = "A Book" },
            _source_mode = src, full_document = "THE BOOK SO FAR", full_document_label = label } })
    end
    local msg = sent(source, CE.sectionTextLabel(scope))
    TestRunner:assertTrue(msg:find("Text from the beginning up to the reader's current page:\nTHE BOOK SO FAR", 1, true) ~= nil, msg)
    TestRunner:assertTrue(msg:find("No document text was provided", 1, true) == nil, "no fallback sentence beside the text")
    -- the whole text keeps its own label
    TestRunner:assertTrue(sent("full_text", nil):find("Full document:\nTHE BOOK SO FAR", 1, true) ~= nil)
    TestRunner:assertEqual(CE.sectionTextLabel({ start_page = 6, end_page = 10 }), "Text of the selected pages:",
        "a chosen part")
    TestRunner:assertEqual(CE.sectionTextLabel({ start_page = 1, end_page = 10, to_place = true, label = "III" }),
        'Text of section "III":', "a named section keeps its name")
end)

-- ── the question before the dispatch names what goes ─────────────────────────

local captured
local kept_with = DataAccess.withAccess
DataAccess.withAccess = function(_plugin, _action, opts) captured = opts end
local function question(features, action)
    captured = nil
    local f = features or {}
    local asked = DataAccess.askForDispatch(nil, action or EXPLAIN, f, liveUi(10),
        { provider = "openai", features = f }, function() end)
    return asked, captured
end
local function textNeed(opts)
    for _idx, n in ipairs(opts.needs or {}) do
        if n.kind == "book_text" then return n end
    end
end

TestRunner:test("the question names the amount the dispatch will send, and the text stays optional", function()
    book_values = {}
    local asked, opts = question({})
    TestRunner:assertEqual(asked, true, "the text is on Ask: asked")
    TestRunner:assertTrue(tostring(opts.amounts.book_text):find("text from this book, up to your", 1, true) ~= nil,
        tostring(opts.amounts.book_text))
    local need = textNeed(opts)
    TestRunner:assertTrue(need ~= nil, "the text is among what the run wants")
    TestRunner:assertFalse(need.required, "nobody picked the text: Continue without stays possible")
    -- without protection the whole text goes, and the question says so
    asked, opts = question({ spoiler_free_chat = false })
    TestRunner:assertEqual(asked, true)
    TestRunner:assertEqual(opts.amounts.book_text, "the whole text of this book")
    TestRunner:assertFalse(textNeed(opts).required)
    -- the popup's own picks keep their words
    asked, opts = question({ _source_mode = "full_text", _highlight_section_scope = { start_page = 3, end_page = 5 } })
    TestRunner:assertEqual(opts.amounts.book_text, "text from this book, the part you chose")
    asked, opts = question({ _source_mode = "full_text", _highlight_section_scope = Dialogs.rangeToPlace(liveUi(10)) })
    TestRunner:assertTrue(tostring(opts.amounts.book_text):find("text from this book, up to your", 1, true) ~= nil,
        "the popup's Up to current position: " .. tostring(opts.amounts.book_text))
    asked, opts = question({ _source_mode = "full_text" })
    TestRunner:assertEqual(opts.amounts.book_text, "the whole text of this book")
    TestRunner:assertTrue(textNeed(opts).required, "a picked text source is required, as before")
    -- allowed already: nothing to ask
    asked = question({ enable_book_text_extraction = true })
    TestRunner:assertEqual(asked, false)
end)

TestRunner:test("the question of a run on the book names the amount too", function()
    book_values = {}
    local asked, opts = question(onBook(), COPY)
    TestRunner:assertEqual(asked, true, "the text is on Ask: asked")
    TestRunner:assertTrue(tostring(opts.amounts.book_text):find("text from this book, up to your", 1, true) ~= nil,
        tostring(opts.amounts.book_text))
    TestRunner:assertFalse(textNeed(opts).required, "nobody picked the text: Continue without stays possible")
    -- without protection the whole text goes, and the question says so (it
    -- said "up to your position" for a run that read the whole book)
    asked, opts = question(onBook({ spoiler_free_chat = false }), COPY)
    TestRunner:assertEqual(asked, true)
    TestRunner:assertEqual(opts.amounts.book_text, "the whole text of this book")
    TestRunner:assertFalse(textNeed(opts).required)
    -- an action that saves the book's result: the whole text, protected or not
    asked, opts = question(onBook(), { id = "config_8", context = "book", prompt = COPY.prompt,
        use_book_text = true, use_response_caching = true })
    TestRunner:assertEqual(opts.amounts.book_text, "the whole text of this book")
    -- the reader's own notes on Ask while the text is on Never: the answer
    -- that words the run (no source) names no amount of text as whole
    local NOTES = { id = "ui_2", context = "book", prompt = COPY.prompt .. "\n{highlights_section}",
        use_book_text = true, use_highlights = true }
    asked, opts = question(onBook({ enable_book_text_extraction = "never" }), NOTES)
    TestRunner:assertEqual(asked, true, "the highlights are on Ask: asked")
    TestRunner:assertEqual(textNeed(opts).state, "never", "the text is not asked for")
    TestRunner:assertTrue(opts.amounts.book_text ~= "the whole text of this book", tostring(opts.amounts.book_text))
end)

-- ── a pick's run reads the same range, at every door (B974) ────────────────

TestRunner:test("a picked source's so-far scopes and its no-search fallback use the same pieces", function()
    local body = dialogs_src:match("\nlocal function runWithSource%(spec, pick%)(.-)\nend\n")
    TestRunner:assertTrue(body ~= nil, "runWithSource")
    TestRunner:assertTrue(body:find("rangeToPlace(spec.ui,", 1, true) ~= nil,
        "the so-far scopes are rangeToPlace's")
    TestRunner:assertTrue(body:find("_source_mode = nil", 1, true) == nil,
        "a model that cannot search no longer leaves the run without a source")
    TestRunner:assertTrue(body:find('features._source_mode = "full_text"', 1, true) ~= nil)
    TestRunner:assertTrue(body:find("features._highlight_section_scope = picked_scope", 1, true) ~= nil,
        "with the part the popup's scope names")
    -- the input window's Run takes that one path for a passage's action, as
    -- every direct door does (tests/unit/test_same_door.lua runs both)
    local window = dialogs_src:match("local function runActionWithSource%(popup_state, is_hl%)(.-)\n        end\n")
    TestRunner:assertTrue(window ~= nil, "runActionWithSource")
    TestRunner:assertTrue(window:find('require("koassistant.ui.dialogs").runWithSource(sourceSpec(), popup_state)',
        1, true) ~= nil)
end)

-- stand-ins put back
DataAccess.withAccess = kept_with
for _idx, t in ipairs(sds_tables) do t.resolve = kept_resolve[t] end

TestRunner:summary()
return TestRunner.failed == 0
