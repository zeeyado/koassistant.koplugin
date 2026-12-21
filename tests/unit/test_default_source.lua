-- B935: a passage's run that names no source for {document_context_section}
-- (a direct tap on Explain in Context, Analyze in Context or Thematic
-- Connection, a copy of one of them, a custom action with the placeholder)
-- read the book's text and sent none of it: the section fills in by the
-- source alone, and with none it stayed empty.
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

TestRunner:test("no default for a run that is no passage of the open book", function()
    book_values = {}
    TestRunner:assertEqual(pick(EXPLAIN, { is_book_context = true }), nil, "a book-level run names its source in the popup")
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
    '\n(    if source_mode == nil and context == "highlight" then\n.-\n    end)\n    %-%- Smart retrieval %(D3%): thread')
local run_block
if block then
    run_block = assert(load("local source_mode, highlight_section, context, prompt, temp_config, config, ui, "
        .. "effectiveDispatchProvider = ...\n" .. block .. "\nreturn source_mode, highlight_section", "the dispatch's block"))
end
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
    source = dispatch(nil, nil, "book", { is_book_context = true })
    TestRunner:assertEqual(source, nil, "a book-level run")
    source = dispatch(nil, nil, "highlight", { enable_book_text_extraction = "never" })
    TestRunner:assertEqual(source, nil, "Never: nothing, and the prompt's fallback sentence says so")
    -- the block sits after the read of the source transients and before the
    -- code that acts on the source (the summary is dropped for a text source)
    local at = dialogs_src:find(block, 1, true)
    TestRunner:assertTrue(at > dialogs_src:find("local source_mode = config.features and config.features._source_mode", 1, true))
    TestRunner:assertTrue(at < dialogs_src:find("        message_data._source_mode = source_mode", 1, true))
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
    TestRunner:assertTrue(msg:find("Text of the book up to the reader's current page:\nTHE BOOK SO FAR", 1, true) ~= nil, msg)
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

-- ── the input window's Run reads the same range ──────────────────────────────

TestRunner:test("the source popup's so-far scopes and its no-search fallback use the same pieces", function()
    local body = dialogs_src:match("local function runActionWithSource%(popup_state, is_hl%)(.-)\n        end\n")
    TestRunner:assertTrue(body ~= nil, "runActionWithSource")
    TestRunner:assertTrue(body:find('require("koassistant.ui.dialogs").rangeToPlace(ui_instance,', 1, true) ~= nil,
        "the so-far scopes are rangeToPlace's")
    TestRunner:assertTrue(body:find("_source_mode = nil", 1, true) == nil,
        "a model that cannot search no longer leaves the run without a source")
    TestRunner:assertTrue(body:find('configuration.features._source_mode = "full_text"', 1, true) ~= nil)
    TestRunner:assertTrue(body:find("configuration.features._highlight_section_scope = picked_scope", 1, true) ~= nil,
        "with the part the popup's scope names")
end)

-- stand-ins put back
DataAccess.withAccess = kept_with
for _idx, t in ipairs(sds_tables) do t.resolve = kept_resolve[t] end

TestRunner:summary()
return TestRunner.failed == 0
