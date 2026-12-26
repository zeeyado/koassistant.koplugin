-- B974: one action, the same at every door (the maintainer, 2026-12-22: "all
-- actions shouod behave the same regardless of triggered from highlgiht menu
-- or input"). Until then the scope and source popup belonged to the input
-- window alone: a tap on Explain in Context in the highlight menu, the
-- dictionary popup, a gesture or a window's selection menu opened none and
-- decided the source by a rule of its own.
--
-- What is pinned here, through the plugin's real code:
--   * Dialogs.opensSourcePicker: THE rule whether a tap opens the popup
--   * Dialogs.defaultSource's `search`: what a run takes when nobody picked
--   * Dialogs.runWithSource: THE path from a pick to a run (the question
--     before the search, the scope the tools read, the fallback)
--   * Dialogs.executeDirectAction: the popup opens there for every direct
--     door, a pick re-enters and runs, Try again repeats the pick without
--     the popup, a closed popup leaves nothing behind
--   * KeptSource.step (B202, "Always run like this"): with a pick the reader
--     keeps for the action the tap runs at once, at both doors, and asks where
--     that pick cannot run (what is stored: tests/unit/test_kept_source.lua)
--   * the input window asks the same functions (its block cut from the source
--     and run)
--   * any other action flagged smart_retrieval keeps its silent gather, and
--     a source picked for a run is never replaced by one
--
-- Run: lua tests/unit/test_same_door.lua  (or lua tests/run_tests.lua --unit)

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
local KeptSource = require("koassistant.ui.kept_source")
local Actions = require("koassistant.prompts.actions")

local function read(rel)
    local f = assert(io.open(plugin_dir .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local function upvalueIndex(fn, name)
    local i = 1
    while true do
        local n = debug.getupvalue(fn, i)
        if not n then return nil end
        if n == name then return i end
        i = i + 1
    end
end
local function upvalue(fn, name)
    local i = upvalueIndex(fn, name)
    if not i then return nil end
    local _n, v = debug.getupvalue(fn, i)
    return v
end

print("Running: test_same_door")
print("")

-- ── stand-ins (every one put back at the file's end: one Lua process runs the suite) ──

-- the per-book settings: both copies of the reader (an earlier file may have
-- swapped the loaded module, and the dialogs module keeps the one it met)
local book_values = {}
local function ds()
    return { data = {}, readSetting = function(_self, key) return book_values[key] end }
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

-- the tool runner the dialogs module holds: can a run search (offer = all but
-- Never), does a tap gather unasked (the strict gate), and the gather itself
local BTR = upvalue(Dialogs.defaultSource, "BookToolRunner") or require("koassistant.tools.book_tool_runner")
local kept_allowed, kept_gather = BTR.smartRetrievalAllowed, BTR.gatherForAction
local can_search, standing_allow = true, true
local allowed_asked = {}
BTR.smartRetrievalAllowed = function(config, ui, opts)
    allowed_asked[#allowed_asked + 1] = { config = config, ui = ui, opts = opts }
    if opts and opts.offer then return can_search end
    return can_search and standing_allow
end
local gathers = {}
local gather_result = "PASSAGES"
local GATHER_INFO = { tool_calls = 2, trace = { "search_text: 1 query", "read_around: p. 9" } }
local gather_info = GATHER_INFO
BTR.gatherForAction = function(spec)
    -- what the tools may read is consumed by the gather itself
    local scope = spec.config.features._tool_reading_scope
    spec.config.features._tool_reading_scope = nil
    gathers[#gathers + 1] = { config = spec.config, scope = scope, question = spec.question }
    if gather_result == nil then
        spec.on_complete(nil, { cancelled = true })
    else
        spec.on_complete(gather_result, gather_info)
    end
end

-- the funnel's question: recorded; answered Continue, or left open (Cancel)
local DataAccess = require("koassistant.ui.data_access")
local kept_ask = DataAccess.askForDispatch
local asks = {}
local ask_mode = "nothing"   -- "nothing" = nothing to ask; "continue"; "cancel"
DataAccess.askForDispatch = function(plugin, action, features, ui, config, run_fn, _pictures, to)
    asks[#asks + 1] = { action = action, features = features, config = config, to = to,
        source = features._source_mode, scope = features._tool_reading_scope }
    if ask_mode == "nothing" then return false end
    if ask_mode == "continue" then run_fn() end
    return true
end

-- the dispatch a direct door ends in: executeDirectAction's own upvalue
local hpp_index = assert(upvalueIndex(Dialogs.executeDirectAction, "handlePredefinedPrompt"),
    "executeDirectAction dispatches through handlePredefinedPrompt")
local _hn, kept_hpp = debug.getupvalue(Dialogs.executeDirectAction, hpp_index)
local sent = {}
debug.setupvalue(Dialogs.executeDirectAction, hpp_index, function(action, text, _ui, config)
    local f = config.features or {}
    local scope = f._highlight_section_scope
    sent[#sent + 1] = {
        action = action, text = text, source = f._source_mode,
        scope = scope and { start_page = scope.start_page, end_page = scope.end_page } or nil,
        passages = f._forced_document_context, once = f._data_once, run_variant = f._run_variant,
        lookups = f._smart_retrieval_lookups,
    }
    -- the dispatch consumes what the door put there for it
    f._source_mode, f._highlight_section_scope, f._forced_document_context = nil, nil, nil
    f._smart_retrieval_lookups = nil
    f._data_once, f._run_variant = nil, nil
end)

local OPEN = "/books/a.epub"
local OTHER = "/books/b.epub"
-- A reflowable book of 30 pages, the reader on page `at`
local function liveUi(at)
    local doc = { info = { number_of_pages = 30, has_pages = false }, current = "xp_p" .. at, file = OPEN }
    function doc:getXPointer() return self.current end
    function doc:getPageFromXPointer(xp) return tonumber(tostring(xp):match("xp_p(%d+)")) end
    function doc:getVisiblePageCount() return 1 end
    return { document = doc, doc_props = { title = "A Book" },
        view = { view_mode = "page", state = { page = at } } }
end

-- the popup a door opens: recorded with what it was handed
local popups = {}
-- what the reader keeps for all books, by action
local kept_for_all
local function plugin(ui)
    return {
        ui = ui,
        settings = { readSetting = function(_s, key)
            return key == "features" and { action_sources = kept_for_all } or nil
        end },
        _showUnifiedActionPopup = function(_self, action, action_id, opts)
            popups[#popups + 1] = { action = action, action_id = action_id, opts = opts }
        end,
    }
end
local function config(features)
    local f = { provider = "anthropic", enable_book_text_extraction = true }
    for k, v in pairs(features or {}) do f[k] = v end
    return { provider = "anthropic", model = "m", features = f }
end
local function reset()
    popups, sent, asks, gathers, allowed_asked = {}, {}, {}, {}, {}
    can_search, standing_allow, ask_mode, gather_result = true, true, "nothing", "PASSAGES"
    book_values, kept_for_all = {}, nil
end

local EXPLAIN = assert(Actions.getById("explain_in_context"))
local ANALYZE = assert(Actions.getById("analyze_in_context"))
local THEMATIC = assert(Actions.getById("thematic_connection"))
local KEY_ARGUMENTS = assert(Actions.getById("key_arguments"))
local function with(action, extra)
    local copy = {}
    for k, v in pairs(action) do copy[k] = v end
    for k, v in pairs(extra or {}) do copy[k] = v end
    return copy
end

-- ── the rule: does a tap open the popup ─────────────────────────────────────

TestRunner:test("opensSourcePicker: a passage of the open book, for an action that has the popup", function()
    local O = Dialogs.opensSourcePicker
    local ui = liveUi(10)
    for _idx, action in ipairs({ EXPLAIN, ANALYZE, THEMATIC }) do
        TestRunner:assertEqual(O(action, {}, ui), true, action.id)
    end
    TestRunner:assertEqual(O(with(EXPLAIN, { source_selection = false }), {}, ui), false, "an action without the popup")
    TestRunner:assertEqual(O(Actions.getById("explain"), {}, ui), false)
    TestRunner:assertEqual(O(EXPLAIN, {}, nil), false, "no book open: nothing to pick from")
    TestRunner:assertEqual(O(EXPLAIN, {}, { document = nil }), false)
    TestRunner:assertEqual(O(EXPLAIN, { _xray_entry_book = OTHER }, ui), false,
        "words selected in another book's window: the popup reads the open book")
    TestRunner:assertEqual(O(EXPLAIN, { _xray_entry_book = false }, ui), false, "a general chat's window: no book")
    TestRunner:assertEqual(O(EXPLAIN, { _xray_entry_book = OPEN }, ui), true, "a window about the open book")
    TestRunner:assertEqual(O(EXPLAIN, { is_book_context = true }, ui), false,
        "a run on the book itself opens its popup at its own pre-flight")
    TestRunner:assertEqual(O(EXPLAIN, { is_general_context = true }, ui), false)
    TestRunner:assertEqual(O(EXPLAIN, { is_library_context = true }, ui), false)
    TestRunner:assertEqual(O(nil, {}, ui), false)
end)

-- ── the default: what a run takes when nobody picked ────────────────────────

TestRunner:test("defaultSource: the search is the default where a run can search", function()
    reset()
    local ui = liveUi(10)
    local cfg = config()
    local function pick(action, opts, c)
        c = c or cfg
        opts = opts or {}
        opts.provider = "anthropic"
        opts.config = c
        return Dialogs.defaultSource(action, c.features, ui, opts)
    end
    local d = pick(EXPLAIN)
    TestRunner:assertEqual(d.search, true)
    TestRunner:assertEqual(d.source, "full_text", "what a run that cannot gather falls back on")
    TestRunner:assertEqual(d.scope.end_page, 10, "up to the reader's place while the run keeps to it")
    local asked = allowed_asked[#allowed_asked]
    TestRunner:assertEqual(asked.opts and asked.opts.offer, true, "the text on Ask counts: the run asks first")
    TestRunner:assertEqual(asked.config, cfg, "judged for the configuration the search runs on")
    TestRunner:assertEqual(pick(ANALYZE).search, true)
    TestRunner:assertEqual(pick(THEMATIC).search, nil, "an action that does not offer the search")
    can_search = false
    TestRunner:assertEqual(pick(EXPLAIN).search, nil, "a model without tools, book tools not possible here")
    TestRunner:assertEqual(pick(EXPLAIN).source, "full_text")
    can_search = true
    -- no Text Search switch has a say, a chat's Text button included: an action's source is its own pick
    TestRunner:assertEqual(pick(EXPLAIN, { tools = false }).search, true)
    TestRunner:assertEqual(pick(EXPLAIN, nil, config({ enable_book_tools = false, _session_book_tools = false })).search, true)
    -- the Quick preset's Book tools off, for an action that takes the preset
    local takes = with(EXPLAIN, { accept_quick_answer = true })
    TestRunner:assertEqual(pick(takes, { quick_on = true }).search, nil)
    TestRunner:assertEqual(pick(takes, { quick_on = false }).search, true)
    TestRunner:assertEqual(pick(with(EXPLAIN, { accept_quick_answer = false }), { quick_on = true }).search, true)
    TestRunner:assertEqual(pick(takes, { quick_on = true }, config({ quick_preset_tools_off = false })).search, true,
        "a preset that leaves book tools alone")
    -- asked only with the run's configuration: the dispatch and the question read the text's part
    allowed_asked = {}
    TestRunner:assertEqual(Dialogs.defaultSource(EXPLAIN, cfg.features, ui, { provider = "anthropic" }).search, nil)
    TestRunner:assertEqual(#allowed_asked, 0)
    -- a run on the book itself has no search row to stand for
    local on_book = config({ is_book_context = true, book_metadata = { file = OPEN } })
    TestRunner:assertEqual(pick(with(EXPLAIN, { context = "both" }), nil, on_book).search, nil)
    -- the book's text on Never: nothing of the book goes
    local never = config({ enable_book_text_extraction = "never" })
    TestRunner:assertEqual(pick(EXPLAIN, nil, never), nil)
    -- spoiler protection off: the whole text is the fallback, and the tools read all of it
    local open = config({ spoiler_free_chat = false })
    d = pick(EXPLAIN, nil, open)
    TestRunner:assertEqual(d.search, true)
    TestRunner:assertEqual(d.scope, nil)
end)

-- ── a pick's run ────────────────────────────────────────────────────────────

local function runSpec(action, cfg, ui, extra)
    local ran = {}
    local spec = {
        action = action, action_id = action.id, text = "the passage", ui = ui,
        plugin = plugin(ui), config = cfg, book = OPEN,
        run = function()
            local f = cfg.features
            ran[#ran + 1] = { source = f._source_mode, scope = f._highlight_section_scope,
                passages = f._forced_document_context, tools_scope = f._tool_reading_scope, once = f._data_once,
                lookups = f._smart_retrieval_lookups }
        end,
    }
    for k, v in pairs(extra or {}) do spec[k] = v end
    return spec, ran
end

TestRunner:test("runWithSource: the text, a summary or nothing, with the scope the pick names", function()
    reset()
    local ui = liveUi(10)
    local cfg = config()
    local spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "full_text", scope = "full" })
    TestRunner:assertEqual(#ran, 1)
    TestRunner:assertEqual(ran[1].source, "full_text")
    TestRunner:assertEqual(ran[1].scope, nil, "the whole text")
    cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "full_text", scope = "read_so_far" })
    TestRunner:assertEqual(ran[1].scope.start_page, 1)
    TestRunner:assertEqual(ran[1].scope.end_page, 10, "up to the reader's place")
    TestRunner:assertEqual(ran[1].scope.to_place, true)
    cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "full_text", scope = "section",
        section_entry = { start_page = 4, end_page = 7 } })
    TestRunner:assertEqual(ran[1].scope.start_page, 4)
    TestRunner:assertEqual(ran[1].scope.end_page, 7)
    cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "full_text", scope = "from_section",
        section_entry = { start_page = 6, end_page = 20 } })
    TestRunner:assertEqual(ran[1].scope.start_page, 6)
    TestRunner:assertEqual(ran[1].scope.end_page, 10, "from the section's start to the reader's place")
    for _idx, source in ipairs({ "summary", "ai_knowledge" }) do
        cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
        Dialogs.runWithSource(spec, { source = source, scope = "full" })
        TestRunner:assertEqual(ran[1].source, source)
    end
    TestRunner:assertEqual(#asks, 0, "the dispatch asks for these, as before")
    TestRunner:assertEqual(#gathers, 0)
    -- the popup's Allow once goes on the run's configuration, for the run's book
    cfg = config({ enable_book_text_extraction = "ask" }); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "full_text", scope = "full", data_once = { book_text = true } })
    TestRunner:assertEqual(ran[1].once.book, OPEN)
    TestRunner:assertEqual(ran[1].once.kinds.book_text, true)
end)

-- B991: the reading half (handlePredefinedPrompt) was there from the start, the
-- writing half never was, so an answer made with the search never said so. The
-- whole hand-off is run: the run's own code writes, the dispatch's and the
-- answer's lines are cut from the source, and the answer's window text is the
-- chat's own.
TestRunner:test("a search's lookups reach the line under the answer and Show Sources", function()
    reset()
    local src = read("koassistant/ui/dialogs.lua")
    local take = src:match("\n(    local source_mode = config%.features and config%.features%._source_mode\n.-\n    end\n)"
        .. "    %-%- A run that names no source")
    local carry = src:match("\n(    if smart_retrieval_lookups then\n.-\n    end\n)")
    local fold = src:match("\n(        if success and message_data%._smart_retrieval_lookups then\n.-\n        end\n)"
        .. "        %-%- Plain boolean for cache metadata")
    TestRunner:assertTrue(take ~= nil, "where the dispatch takes what the door put there")
    TestRunner:assertTrue(carry ~= nil, "where the run keeps it")
    TestRunner:assertTrue(fold ~= nil, "where the answer takes it")
    local answer_provenance = assert(load("local config, message_data, success, web_search_used = ...\n"
        .. take .. carry .. fold .. "return web_search_used"))
    local MessageHistory = require("koassistant.request.message_history")
    -- the run's features at its dispatch, the answer's window text and what Show Sources is handed
    local function answered(web_search_used)
        local ui = liveUi(10)
        local cfg = config()
        local shown, entries, left
        local spec = runSpec(EXPLAIN, cfg, ui, { run = function()
            local prov = answer_provenance(cfg, {}, true, web_search_used)
            left = cfg.features._smart_retrieval_lookups
            local history = MessageHistory:new(nil, "Explain in Context")
            history:addUserMessage("the passage", true)
            history:addAssistantMessage("The answer.", "a model", nil, nil, prov)
            shown = history:createResultText("the passage", { features = {} })
            entries = history:getProvenanceEntries()
        end })
        Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "read_so_far" })
        return shown, entries, left
    end
    local shown, entries, left = answered(nil)
    TestRunner:assertTrue(shown:find("*[Text search (2)](", 1, true) ~= nil, shown)
    TestRunner:assertEqual(#entries, 1)
    TestRunner:assertEqual(entries[1].trace[1], "search_text: 1 query")
    TestRunner:assertEqual(left, nil, "consumed: the next run's answer names its own search only")
    -- beside a web search of the same answer
    shown = answered(true)
    TestRunner:assertTrue(shown:find("*%[Web search%]%([^)]*%) · %[Text search %(2%)%]") ~= nil, shown)
    -- the readable text sent whole: said as that
    gather_info = { tool_calls = 0, trace = { "whole text" }, whole_text = true }
    shown = answered(nil)
    TestRunner:assertTrue(shown:find("*[Whole text](", 1, true) ~= nil, shown)
    -- no lookup was made: nothing is claimed
    gather_info = { tool_calls = 0, trace = {} }
    shown, entries = answered(nil)
    TestRunner:assertEqual(shown:find("*[", 1, true), nil, shown)
    TestRunner:assertEqual(#entries, 0)
    gather_info = GATHER_INFO
end)

TestRunner:test("runWithSource: the search asks first, then gathers within the picked scope, then runs", function()
    reset()
    local ui = liveUi(10)
    local cfg = config()
    local spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "full" })
    TestRunner:assertEqual(#asks, 1, "the run's question comes before anything reads the book")
    TestRunner:assertEqual(asks[1].source, "smart_retrieval", "and names the search")
    TestRunner:assertEqual(asks[1].scope, nil, "what the tools may read is set only past the question")
    TestRunner:assertEqual(asks[1].features, cfg.features, "asked on the run's own features")
    TestRunner:assertEqual(#gathers, 1)
    TestRunner:assertEqual(gathers[1].scope, "full", "Full document: the tools read the whole book")
    TestRunner:assertEqual(#ran, 1)
    TestRunner:assertEqual(ran[1].source, "smart_retrieval")
    TestRunner:assertEqual(ran[1].passages, "PASSAGES")
    TestRunner:assertEqual(ran[1].scope, nil, "the tools own the bound: no extraction range rides along")
    TestRunner:assertEqual(ran[1].tools_scope, nil, "consumed by the gather")
    -- Up to current position: the tools are held to the reader's place
    reset(); cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "read_so_far" })
    TestRunner:assertEqual(gathers[1].scope, "current")
    TestRunner:assertEqual(ran[1].scope, nil)
    -- a section, a range of sections, from a section to the reader's place: that part is
    -- what the tools read, wherever the reader is in it (B148)
    local PART = { start_page = 14, end_page = 17 }
    local FROM = { start_page = 6, end_page = 8 }
    for _idx, case in ipairs({
        { { scope = "section", section_entry = PART }, 14, 17 },
        { { scope = "range", section_entry = PART }, 14, 17 },
        { { scope = "from_section", section_entry = FROM }, 6, 10 },
    }) do
        reset(); cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
        case[1].source = "smart_retrieval"
        Dialogs.runWithSource(spec, case[1])
        TestRunner:assertEqual(type(gathers[1].scope), "table", case[1].scope)
        TestRunner:assertEqual(gathers[1].scope.start_page, case[2], case[1].scope)
        TestRunner:assertEqual(gathers[1].scope.end_page, case[3], case[1].scope)
        TestRunner:assertEqual(ran[1].passages, "PASSAGES", case[1].scope)
        TestRunner:assertEqual(ran[1].scope, nil, "the passages stand in for the part's text")
        TestRunner:assertEqual(asks[1].scope, nil, "and nothing is set before the question")
    end
    -- from the book's first section on: all that was read
    reset(); cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "from_section",
        section_entry = { start_page = 1, end_page = 3 } })
    TestRunner:assertEqual(gathers[1].scope, "current")
    -- the question answered Continue: the gather follows it
    reset(); ask_mode = "continue"; cfg = config({ enable_book_text_extraction = "ask" })
    spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "full" })
    TestRunner:assertEqual(#gathers, 1)
    TestRunner:assertEqual(#ran, 1)
    -- the question cancelled: nothing reads the book and nothing runs
    reset(); ask_mode = "cancel"; cfg = config({ enable_book_text_extraction = "ask" })
    spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "full" })
    TestRunner:assertEqual(#asks, 1)
    TestRunner:assertEqual(#gathers, 0)
    TestRunner:assertEqual(#ran, 0)
    TestRunner:assertEqual(cfg.features._tool_reading_scope, nil, "and no reading scope is left for a later chat")
    -- a search that is stopped: the run does not happen and its transients go
    reset(); gather_result = nil; cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "full", data_once = { book_text = true } })
    TestRunner:assertEqual(#gathers, 1)
    TestRunner:assertEqual(#ran, 0)
    TestRunner:assertEqual(cfg.features._source_mode, nil)
    TestRunner:assertEqual(cfg.features._data_once, nil, "the popup's Allow once is not the next run's (B651)")
end)

TestRunner:test("runWithSource: a run option's model runs the search too, or the text goes instead", function()
    reset()
    local ui = liveUi(10)
    local cfg = config()
    local rv = { provider = "openai", model = "gpt-x" }
    local spec, ran = runSpec(EXPLAIN, cfg, ui, { run_variant = rv })
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "full" })
    TestRunner:assertEqual(gathers[1].config.provider, "openai", "the gather runs on the run option's model")
    TestRunner:assertEqual(gathers[1].config.model, "gpt-x")
    TestRunner:assertTrue(gathers[1].config ~= cfg, "on a copy")
    TestRunner:assertEqual(gathers[1].config.features, cfg.features, "that shares the run's features")
    TestRunner:assertEqual(asks[1].config.provider, "openai", "and the question is judged for it")
    TestRunner:assertEqual(asks[1].to, "openai", "and names it")
    TestRunner:assertEqual(ran[1].passages, "PASSAGES")
    -- that model cannot search: the book's text, the part the scope names
    reset(); can_search = false; cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui, { run_variant = rv })
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "read_so_far" })
    TestRunner:assertEqual(#gathers, 0)
    TestRunner:assertEqual(#asks, 0, "the dispatch asks for the text")
    TestRunner:assertEqual(ran[1].source, "full_text", "never a run with no source (B935)")
    TestRunner:assertEqual(ran[1].scope.end_page, 10)
    -- and of a picked section that section's text, never more than was picked
    reset(); can_search = false; cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui, { run_variant = rv })
    Dialogs.runWithSource(spec, { source = "smart_retrieval", scope = "section",
        section_entry = { start_page = 14, end_page = 17 } })
    TestRunner:assertEqual(#gathers, 0)
    TestRunner:assertEqual(ran[1].source, "full_text")
    TestRunner:assertEqual(ran[1].scope.start_page .. "-" .. ran[1].scope.end_page, "14-17")
end)

TestRunner:test("runDefaultSource: a run nobody picked for takes what the popup would open with", function()
    reset()
    local ui = liveUi(10)
    local cfg = config()
    local spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#asks, 1)
    TestRunner:assertEqual(gathers[1].scope, "current", "the run keeps to the reader's place: so do the tools")
    TestRunner:assertEqual(ran[1].source, "smart_retrieval")
    -- protection off: the whole book
    reset(); cfg = config({ spoiler_free_chat = false }); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(gathers[1].scope, "full")
    -- no search: nothing is recorded here, the dispatch asks the same function for the text
    reset(); can_search = false; cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 0)
    TestRunner:assertEqual(#asks, 0)
    TestRunner:assertEqual(#ran, 1)
    TestRunner:assertEqual(ran[1].source, nil)
    -- the chat's Text button off: the search all the same, as the popup would have opened
    reset(); cfg = config({ _session_book_tools = false }); spec, ran = runSpec(EXPLAIN, cfg, ui)
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 1)
    TestRunner:assertEqual(ran[1].source, "smart_retrieval")
    -- the Quick preset, an action without the search
    -- (Quick on by default, the book's own value of it, a long press's pick, the window's chip)
    local QUICK = with(EXPLAIN, { accept_quick_answer = true })
    local function quickRun(features, extra)
        reset()
        cfg = config(features)
        spec, ran = runSpec(QUICK, cfg, ui, extra)
    end
    quickRun({ quick_answer_default = true })
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 0, "Quick on by default")
    TestRunner:assertEqual(#ran, 1)
    quickRun(); book_values = { koassistant_book_quick_answer = true }
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 0, "on for this book")
    quickRun(nil, { run_variant = { quick = true } })
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 0, "picked at a long press")
    quickRun(nil, { from_window = { state = { _quick_answer_active = true, _session_quick_answer = true } } })
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 0, "on in the window")
    quickRun({ quick_answer_default = true }, { from_window = { state = { _quick_answer_active = false } } })
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 1, "turned off in the window: the search")
    quickRun({ quick_answer_default = true }, { run_variant = { quick = false } })
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 1, "turned off at a long press: the search")
    reset(); cfg = config(); spec, ran = runSpec(THEMATIC, cfg, ui)
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(#gathers, 0)
    TestRunner:assertEqual(#ran, 1)
    -- a run option's model decides whether it can search
    reset(); cfg = config(); spec, ran = runSpec(EXPLAIN, cfg, ui, { run_variant = { provider = "openai", model = "x" } })
    Dialogs.runDefaultSource(spec, {})
    TestRunner:assertEqual(allowed_asked[1].config.provider, "openai")
    TestRunner:assertEqual(gathers[1].config.provider, "openai")
end)

-- ── the direct doors: the highlight menu, the dictionary popup, a gesture, a
--    lookup window, text selected in a window (all through executeDirectAction) ──

local function tap(action, cfg, ui, opts)
    local p = plugin(ui)
    Dialogs.executeDirectAction(ui, action, "the passage", cfg, p, opts)
    return p
end

TestRunner:test("a direct tap opens the scope and source popup, and nothing runs before a pick", function()
    reset()
    local ui = liveUi(10)
    local cfg = config()
    tap(EXPLAIN, cfg, ui)
    TestRunner:assertEqual(#popups, 1, "the popup opens at a direct door")
    TestRunner:assertEqual(popups[1].action, EXPLAIN)
    TestRunner:assertEqual(popups[1].action_id, "explain_in_context")
    TestRunner:assertEqual(popups[1].opts.for_highlight, true)
    TestRunner:assertEqual(popups[1].opts.search_default, true, "it opens with the search picked: the default's own answer")
    TestRunner:assertEqual(type(popups[1].opts.on_execute), "function")
    TestRunner:assertEqual(type(popups[1].opts.on_cancel), "function")
    TestRunner:assertEqual(#sent, 0, "nothing is sent")
    TestRunner:assertEqual(#asks, 0, "nothing is asked")
    TestRunner:assertEqual(#gathers, 0, "and nothing reads the book")
    -- the same for the other two, each with its own default
    reset(); tap(ANALYZE, config(), ui)
    TestRunner:assertEqual(popups[1].opts.search_default, true)
    reset(); tap(THEMATIC, config(), ui)
    TestRunner:assertEqual(#popups, 1)
    TestRunner:assertEqual(popups[1].opts.search_default, false, "Thematic Connection has no search row")
    -- a place that cannot search: the popup opens with the text
    reset(); can_search = false; tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(popups[1].opts.search_default, false)
    -- the Quick preset's Book tools off: offered, not picked
    reset(); book_values = { koassistant_book_quick_answer = true }
    tap(with(EXPLAIN, { accept_quick_answer = true }), config(), ui)
    TestRunner:assertEqual(popups[1].opts.search_default, false)
    reset(); tap(with(EXPLAIN, { accept_quick_answer = true }), config(), ui,
        { run_variant = { quick = false } })
    TestRunner:assertEqual(popups[1].opts.search_default, true, "a run option that turns Quick off for this run")
    -- the run's Spoiler posture reaches the popup
    reset(); tap(EXPLAIN, config({ _spoiler_free_active = false }), ui)
    TestRunner:assertEqual(popups[1].opts.session_spoiler, false)
end)

TestRunner:test("a pick in that popup runs as the same pick runs from the input window", function()
    reset()
    local ui = liveUi(10)
    local cfg = config()
    tap(EXPLAIN, cfg, ui)
    popups[1].opts.on_execute({ source = "full_text", scope = "read_so_far" })
    TestRunner:assertEqual(#popups, 1, "no second popup")
    TestRunner:assertEqual(#sent, 1)
    TestRunner:assertEqual(sent[1].action, EXPLAIN)
    TestRunner:assertEqual(sent[1].text, "the passage")
    TestRunner:assertEqual(sent[1].source, "full_text")
    TestRunner:assertEqual(sent[1].scope.end_page, 10)
    -- the summary, AI knowledge only
    for _idx, source in ipairs({ "summary", "ai_knowledge" }) do
        reset(); cfg = config(); tap(EXPLAIN, cfg, ui)
        popups[1].opts.on_execute({ source = source, scope = "full" })
        TestRunner:assertEqual(sent[1].source, source)
        TestRunner:assertEqual(#gathers, 0, "a picked source is what goes")
    end
    -- the search: the question, the gather, the request
    reset(); cfg = config(); tap(EXPLAIN, cfg, ui)
    popups[1].opts.on_execute({ source = "smart_retrieval", scope = "full" })
    TestRunner:assertEqual(#asks, 1)
    TestRunner:assertEqual(gathers[1].scope, "full")
    TestRunner:assertEqual(sent[1].source, "smart_retrieval")
    TestRunner:assertEqual(sent[1].passages, "PASSAGES")
    -- the popup's Allow once rides the pick, for the open book
    reset(); cfg = config({ enable_book_text_extraction = "ask" }); tap(EXPLAIN, cfg, ui)
    popups[1].opts.on_execute({ source = "full_text", scope = "full", data_once = { book_text = true } })
    TestRunner:assertEqual(sent[1].once.book, OPEN)
    TestRunner:assertEqual(sent[1].once.kinds.book_text, true)
    -- a run option stays with the run
    reset(); cfg = config()
    local rv = { provider = "openai", model = "x" }
    tap(EXPLAIN, cfg, ui, { run_variant = rv })
    TestRunner:assertEqual(cfg.features._run_variant, nil, "not parked on the configuration while the popup is open")
    popups[1].opts.on_execute({ source = "full_text", scope = "full" })
    TestRunner:assertEqual(sent[1].run_variant, rv)
end)

TestRunner:test("a run started with its pick opens no popup, and a retry asks for the data again", function()
    reset()
    local ui = liveUi(10)
    local cfg = config({ enable_book_text_extraction = "ask" })
    local pick = { source = "summary", scope = "full", data_once = { book_text = true } }
    local opts = { source_pick = pick }
    tap(EXPLAIN, cfg, ui, opts)
    TestRunner:assertEqual(#popups, 0, "Try again repeats the pick without the popup")
    TestRunner:assertEqual(sent[1].source, "summary")
    TestRunner:assertEqual(sent[1].once.kinds.book_text, true, "the first try rides the popup's Allow once")
    TestRunner:assertEqual(pick.data_once, nil, "which was that try's alone")
    tap(EXPLAIN, cfg, ui, opts)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(sent[2].source, "summary")
    TestRunner:assertEqual(sent[2].once, nil, "the retry's dispatch asks")
end)

TestRunner:test("a popup closed without a run leaves nothing behind", function()
    reset()
    local ui = liveUi(10)
    local cfg = config({ _selection_context_window = { before = "a", after = "b" }, _web_search_active = false })
    tap(EXPLAIN, cfg, ui)
    TestRunner:assertTrue(cfg.features._selection_context_window ~= nil, "kept for the run while the popup is open")
    TestRunner:assertEqual(cfg.features._web_search_active, false)
    popups[1].opts.on_cancel()
    TestRunner:assertEqual(cfg.features._selection_context_window, nil, "the text around the selection")
    TestRunner:assertEqual(cfg.features._web_search_active, nil, "a retry's web pick")
    TestRunner:assertEqual(#sent, 0)
end)

-- ── a pick the reader keeps for the action ("Always run like this") ─────────

local ACTION_KEY = require("koassistant.books.book_settings").SOURCE_PREFIX .. EXPLAIN.id
local function keepForAll(value) kept_for_all = { [EXPLAIN.id] = value } end

TestRunner:test("a kept search: the tap asks what it must, searches and runs, with no popup", function()
    reset(); keepForAll("smart_retrieval")
    local ui = liveUi(10)
    tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(#asks, 1, "the question before the search, where there is one to ask")
    TestRunner:assertEqual(asks[1].source, "smart_retrieval", "and it names the search")
    TestRunner:assertEqual(gathers[1].scope, "current", "up to the reader's place while protection holds")
    TestRunner:assertEqual(sent[1].source, "smart_retrieval")
    -- where protection is off: the whole book
    reset(); keepForAll("smart_retrieval")
    tap(EXPLAIN, config({ spoiler_free_chat = false }), ui)
    TestRunner:assertEqual(gathers[1].scope, "full")
    reset(); keepForAll("smart_retrieval")
    tap(EXPLAIN, config({ _spoiler_free_active = false }), ui)
    TestRunner:assertEqual(gathers[1].scope, "full", "off for this chat alone")
    -- the scope kept with it, whatever protection says
    reset(); keepForAll("smart_retrieval/full")
    tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(gathers[1].scope, "full")
    reset(); keepForAll("smart_retrieval/read_so_far")
    tap(EXPLAIN, config({ spoiler_free_chat = false }), ui)
    TestRunner:assertEqual(gathers[1].scope, "current")
    -- the question cancelled: nothing runs, and the pick stays kept
    reset(); keepForAll("smart_retrieval"); ask_mode = "cancel"
    tap(EXPLAIN, config({ enable_book_text_extraction = "ask" }), ui)
    TestRunner:assertEqual(#gathers + #sent + #popups, 0)
end)

TestRunner:test("the text, AI knowledge and a summary, kept: what the same pick in the popup would send", function()
    reset(); keepForAll("full_text")
    local ui = liveUi(10)
    tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(#popups + #gathers, 0)
    TestRunner:assertEqual(sent[1].source, "full_text")
    TestRunner:assertEqual(sent[1].scope.end_page, 10, "up to the reader's place")
    reset(); keepForAll("full_text"); tap(EXPLAIN, config({ spoiler_free_chat = false }), ui)
    TestRunner:assertEqual(sent[1].scope, nil, "protection off: whole")
    reset(); keepForAll("full_text/full"); tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(sent[1].scope, nil, "kept whole")
    -- an action whose text stops at the reader's place by itself is bounded by nothing here
    reset(); keepForAll("full_text")
    tap(with(EXPLAIN, { prompt = "Explain.\n\n{book_text_section}" }), config(), ui)
    TestRunner:assertEqual(sent[1].source, "full_text")
    TestRunner:assertEqual(sent[1].scope, nil)
    reset(); keepForAll("ai_knowledge"); tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(sent[1].source, "ai_knowledge")
    TestRunner:assertEqual(sent[1].scope, nil)
    -- a summary: the saved one, never one made unasked
    local CACHE = "koassistant.artifacts.action_cache"
    local kept_cache = package.loaded[CACHE]
    local summary = { result = "It is about.", used_book_text = true }
    package.loaded[CACHE] = { getSummaryCache = function(file) return file == OPEN and summary or nil end }
    reset(); keepForAll("summary"); tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(sent[1].source, "summary")
    TestRunner:assertEqual(#popups, 0)
    summary = nil
    reset(); keepForAll("summary"); tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(#sent, 0)
    TestRunner:assertEqual(#popups, 1, "none yet: the popup")
    TestRunner:assertEqual(popups[1].opts.kept.cant, "no_summary")
    TestRunner:assertEqual(popups[1].opts.kept.start.source, "summary", "which opens on making one")
    -- the one there is was made from the text, which is on Never by now: it may not go
    summary = { result = "It is about.", used_book_text = true }
    reset(); keepForAll("summary"); tap(EXPLAIN, config({ enable_book_text_extraction = "never" }), ui)
    TestRunner:assertEqual(#sent, 0)
    TestRunner:assertEqual(popups[1].opts.kept.cant, "cant")
    TestRunner:assertEqual(popups[1].opts.kept.start, nil)
    package.loaded[CACHE] = kept_cache
end)

TestRunner:test("a kept pick that cannot run here opens the popup, which says so", function()
    local ui = liveUi(10)
    -- a model that cannot search
    reset(); keepForAll("smart_retrieval"); can_search = false
    tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(#sent, 0, "nothing else goes in its place")
    TestRunner:assertEqual(#popups, 1)
    TestRunner:assertEqual(popups[1].opts.kept.cant, "cant")
    TestRunner:assertEqual(popups[1].opts.kept.start, nil, "it opens on its own default")
    TestRunner:assertEqual(popups[1].opts.search_default, false)
    -- the text on Never
    reset(); keepForAll("full_text"); tap(EXPLAIN, config({ enable_book_text_extraction = "never" }), ui)
    TestRunner:assertEqual(#sent, 0)
    TestRunner:assertEqual(popups[1].opts.kept.cant, "cant")
    -- on Ask it can: the dispatch asks
    reset(); keepForAll("full_text"); tap(EXPLAIN, config({ enable_book_text_extraction = "ask" }), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(sent[1].source, "full_text")
    -- a search kept for an action that has no search any more, a source for one that needs the text
    reset(); keepForAll("smart_retrieval"); tap(with(EXPLAIN, { smart_retrieval = false }), config(), ui)
    TestRunner:assertEqual(popups[1].opts.kept.cant, "cant")
    for _idx, value in ipairs({ "ai_knowledge", "summary" }) do
        reset(); keepForAll(value); tap(with(EXPLAIN, { requires = { "book_text" } }), config(), ui)
        TestRunner:assertEqual(popups[1].opts.kept.cant, "cant", value)
    end
    -- the place not known: a pick that ends there cannot run, one of the whole text can
    local nowhere = liveUi(10)
    nowhere.view, nowhere.document.getXPointer = nil, function() return nil end
    nowhere.document.getPageFromXPointer = function() return nil end
    TestRunner:assertEqual(Dialogs.rangeToPlace(nowhere), nil, "the fixture: no place")
    reset(); keepForAll("full_text/read_so_far"); tap(EXPLAIN, config(), nowhere)
    TestRunner:assertEqual(popups[1].opts.kept.cant, "cant")
    reset(); keepForAll("full_text/full"); tap(EXPLAIN, config(), nowhere)
    TestRunner:assertEqual(#popups, 0)
    -- judged for the model the run goes to, not the main one
    reset(); keepForAll("smart_retrieval")
    tap(EXPLAIN, config(), ui, { run_variant = { provider = "openai", model = "x" } })
    TestRunner:assertEqual(allowed_asked[1].config.provider, "openai")
    TestRunner:assertEqual(gathers[1].config.provider, "openai")
end)

TestRunner:test("which place counts: the book's own pick, its Ask every time, the one for all books", function()
    local ui = liveUi(10)
    reset(); keepForAll("smart_retrieval"); book_values = { [ACTION_KEY] = "full_text" }
    tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(sent[1].source, "full_text")
    reset(); keepForAll("smart_retrieval"); book_values = { [ACTION_KEY] = "ask" }
    tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(#sent, 0)
    TestRunner:assertEqual(popups[1].opts.kept.value, nil, "asked, as if nothing were kept")
    TestRunner:assertEqual(popups[1].opts.kept.cant, nil)
    -- another action's is its own, and nothing kept opens the popup with its row
    reset(); keepForAll("smart_retrieval"); tap(ANALYZE, config(), ui)
    TestRunner:assertEqual(#popups, 1)
    TestRunner:assertEqual(popups[1].opts.kept.action, ANALYZE)
    TestRunner:assertEqual(popups[1].opts.kept.value, nil)
end)

TestRunner:test("Scope and source… in the long-press menu: the popup all the same, on the kept pick", function()
    reset(); keepForAll("full_text/full")
    local ui = liveUi(10)
    local once = { pick_source = true }
    tap(EXPLAIN, config(), ui, { run_variant = once })
    TestRunner:assertEqual(#sent, 0)
    TestRunner:assertEqual(#popups, 1)
    local kept = popups[1].opts.kept
    TestRunner:assertEqual(kept.cant, nil)
    TestRunner:assertEqual(kept.start.source, "full_text")
    TestRunner:assertEqual(kept.start.scope, "full")
    TestRunner:assertEqual(kept.layer, "global")
    -- its pick runs once, and the next tap runs as kept
    popups[1].opts.on_execute({ source = "ai_knowledge", scope = "full" })
    TestRunner:assertEqual(#popups, 1)
    TestRunner:assertEqual(sent[1].source, "ai_knowledge")
    tap(EXPLAIN, config(), ui)
    TestRunner:assertEqual(sent[2].source, "full_text")
    -- with nothing to pick from, the row's option changes nothing
    reset(); tap(EXPLAIN, config({ _xray_entry_book = OTHER }), ui, { run_variant = once })
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(#sent, 1)
end)

TestRunner:test("a kept pick stands over Quick and over the chat's Text button", function()
    reset(); keepForAll("smart_retrieval"); book_values = { koassistant_book_quick_answer = true }
    local ui = liveUi(10)
    local takes = with(EXPLAIN, { accept_quick_answer = true })
    TestRunner:assertEqual(Dialogs.sourceForRun({ action = takes, config = config(), ui = ui }, {}).search, nil,
        "the fixture: Quick leaves the search out of what the popup starts on")
    tap(takes, config({ _session_book_tools = false }), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(#gathers, 1)
end)

-- The marks after an action's name are the doors' own decision
TestRunner:test("a kept pick and the marks: what a tap takes, and both where it asks", function()
    local ui = liveUi(10)
    local function source(features, session)
        return KeptSource.tapSource({ action = EXPLAIN, config = config(features), ui = ui, plugin = plugin(ui) }, session)
    end
    reset()
    TestRunner:assertEqual(source(), nil, "nothing kept: the popup asks")
    for _idx, value in ipairs({ "smart_retrieval", "full_text", "ai_knowledge" }) do
        keepForAll(value)
        TestRunner:assertEqual(source(), value)
    end
    keepForAll("full_text/full"); TestRunner:assertEqual(source(), "full_text")
    TestRunner:assertEqual(source({ enable_book_text_extraction = "never" }), nil, "it cannot run: the popup asks")
    keepForAll("smart_retrieval"); can_search = false
    TestRunner:assertEqual(source(), nil)
    TestRunner:assertEqual(source({ _xray_entry_book = OTHER }), nil, "words of another book: nothing to pick")
    TestRunner:assertEqual(#popups + #sent + #gathers + #asks, 0, "asking runs nothing")
end)

TestRunner:test("where there is nothing to pick, no popup opens", function()
    reset()
    local ui = liveUi(10)
    -- words selected in a window about another book: that book is not open
    tap(EXPLAIN, config({ _xray_entry_book = OTHER }), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(#gathers, 0, "the tools search the open book: not this run's")
    TestRunner:assertEqual(#sent, 1)
    -- a general chat's window
    reset(); tap(EXPLAIN, config({ _xray_entry_book = false }), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(#sent, 1)
    -- a run on the book itself comes here with its own popup's pick
    reset()
    tap(KEY_ARGUMENTS, config({ is_book_context = true, book_metadata = { file = OPEN }, _source_mode = "summary" }), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(sent[1].source, "summary")
    -- an action without the popup
    reset(); tap(assert(Actions.getById("explain")), config(), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(#asks, 0)
    TestRunner:assertEqual(#gathers, 0)
    TestRunner:assertEqual(#sent, 1)
end)

-- An action of custom_actions.lua flagged smart_retrieval that has no popup
-- (the wiki: "On book and library actions there is no row: the flag makes the
-- action gather passages silently") keeps that, and its mark says so
-- (tests/unit/test_action_display_text.lua: book_gather).
TestRunner:test("any other flagged action keeps its silent gather, and a picked source stands", function()
    reset()
    local ui = liveUi(10)
    local own = { id = "config_my_search", text = "My Search", context = "book", use_book_text = true,
        smart_retrieval = true, prompt = "Find it.\n\n{document_context_section}" }
    local function onBook(extra)
        local f = { is_book_context = true, book_metadata = { file = OPEN } }
        for k, v in pairs(extra or {}) do f[k] = v end
        return config(f)
    end
    tap(own, onBook(), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(#asks, 0, "silent: the book's text is on Allow")
    TestRunner:assertEqual(#gathers, 1)
    TestRunner:assertEqual(allowed_asked[#allowed_asked].opts, nil, "the strict gate")
    TestRunner:assertEqual(sent[1].passages, "PASSAGES")
    -- the text on Ask: no gather, the dispatch asks and sends the text
    reset(); standing_allow = false; tap(own, onBook(), ui)
    TestRunner:assertEqual(#gathers, 0)
    TestRunner:assertEqual(#sent, 1)
    TestRunner:assertEqual(sent[1].passages, nil)
    -- a source picked for this run (a book action's own popup) is never replaced
    reset(); tap(with(own, { source_selection = true }), onBook({ _source_mode = "ai_knowledge" }), ui)
    TestRunner:assertEqual(#gathers, 0, "AI knowledge only stays AI knowledge only")
    TestRunner:assertEqual(sent[1].source, "ai_knowledge")
    -- a passage's action flagged alone (no popup): the same silent gather
    reset(); tap(with(own, { context = "highlight" }), config(), ui)
    TestRunner:assertEqual(#popups, 0)
    TestRunner:assertEqual(#gathers, 1)
end)

-- ── the input window asks the same functions ────────────────────────────────

TestRunner:test("the input window's source branch asks the one rule and takes the one path", function()
    local src = read("koassistant/ui/dialogs.lua")
    local branch = src:match("\n        %-%- Unified action popup, where there is something to pick (.-\n)        runAction%(%)\n    end\n")
    TestRunner:assertTrue(branch ~= nil, "the branch")
    -- run on the real decision, as a tap in the window finds it
    local run_branch = assert(load("local action, plugin, configuration, ui_instance, run_variant, from_window, "
        .. "session_spoiler_free, sourceSpec, showSourcePopup = ...\n"
        .. "local Constants, ActionServiceModule = require('koassistant.core.constants'), "
        .. "require('koassistant.prompts.action_service')\n-- " .. branch .. "return 'fell through'"))
    local kept_with, kept_default = Dialogs.runWithSource, Dialogs.runDefaultSource
    local did
    Dialogs.runWithSource = function(spec, pick) did = { "run", spec, pick } end
    Dialogs.runDefaultSource = function(spec, opts) did = { "default", spec, opts } end
    local ui = liveUi(10)
    local function tapWindow(action, features, chip, variant)
        did = nil
        local left = run_branch(action, plugin(ui), config(features), ui, variant, { state = {} }, chip,
            function() return "the spec" end,
            function(is_highlight, kept) did = { "popup", is_highlight, kept } end)
        TestRunner:assertEqual(left, nil, "the branch ends the tap")
        return did
    end
    reset()
    local d = tapWindow(EXPLAIN, nil, true)
    TestRunner:assertEqual(d[1], "popup"); TestRunner:assertEqual(d[2], true)
    TestRunner:assertEqual(d[3].action, EXPLAIN, "with the row for the action's own pick")
    keepForAll("smart_retrieval")
    d = tapWindow(EXPLAIN, nil, true)
    TestRunner:assertEqual(d[1], "run"); TestRunner:assertEqual(d[2], "the spec")
    TestRunner:assertEqual(d[3].source .. " " .. d[3].scope, "smart_retrieval read_so_far")
    TestRunner:assertEqual(tapWindow(EXPLAIN, nil, false)[3].scope, "full", "the window's Spoiler chip off")
    TestRunner:assertEqual(tapWindow(EXPLAIN, nil, true, { pick_source = true })[1], "popup", "asked for at a long press")
    can_search = false
    d = tapWindow(EXPLAIN, nil, true)
    TestRunner:assertEqual(d[1], "popup"); TestRunner:assertEqual(d[3].cant, "cant")
    TestRunner:assertEqual(tapWindow(EXPLAIN, { _xray_entry_book = OTHER }, true)[1], "default", "nothing to pick")
    -- a run on the book itself opens its popup, with no row for a passage's pick
    d = tapWindow(KEY_ARGUMENTS, { is_book_context = true }, true)
    TestRunner:assertEqual(d[1], "popup"); TestRunner:assertEqual(d[2], false); TestRunner:assertEqual(d[3], nil)
    -- one of the reader's own, for selected text and for a book: in a book's
    -- window it is a run on the book
    local function own(fields)
        local action = { id = "ui_1", text = "Mine", context = "both", prompt = "{document_context_section}",
            use_book_text = true, source_selection = true }
        for key, value in pairs(fields or {}) do action[key] = value end
        return action
    end
    d = tapWindow(own(), { is_book_context = true }, true)
    TestRunner:assertEqual(d[1], "popup"); TestRunner:assertEqual(d[2], false, "the book's popup")
    d = tapWindow(own(), nil, true)
    TestRunner:assertEqual(d[1], "popup"); TestRunner:assertEqual(d[2], true, "a passage's")
    -- where there is nothing to pick the tap goes on to the plain run
    local function runsOn(action, features)
        return run_branch(action, plugin(ui), config(features), ui, nil, { state = {} }, nil,
            function() return "the spec" end, function() error("no popup here") end) == "fell through"
    end
    TestRunner:assertTrue(runsOn(own({ context = "highlight+general" }), { is_general_context = true }), "a chat of its own")
    TestRunner:assertTrue(runsOn(own({ context = "library" }), { is_library_context = true }), "the library")
    TestRunner:assertTrue(runsOn(own({ use_book_text = false })), "the text is set to No on the action's page")
    TestRunner:assertTrue(runsOn(own({ prompt = "About {title}." })), "a prompt with no place for the text")
    Dialogs.runWithSource, Dialogs.runDefaultSource = kept_with, kept_default
    -- and a direct door: one block, one rule, one path
    local door = src:match("\nlocal function executeDirectAction%(ui, action, highlighted_text, configuration, plugin, opts%)(.-)\nend\n")
    TestRunner:assertTrue(door ~= nil, "executeDirectAction")
    TestRunner:assertEqual(select(2, door:gsub("_showUnifiedActionPopup%(", "")), 1, "the popup is opened in one place")
    TestRunner:assertEqual(select(2, door:gsub("runWithSource%(", "")), 2, "the popup's pick, and a kept one")
    TestRunner:assertEqual(select(2, door:gsub("runDefaultSource%(", "")), 1)
    -- no door of main.lua or of a window decides the source itself any more
    for _idx, rel in ipairs({ "main.lua", "koassistant/ui/chatgptviewer.lua" }) do
        local other = read(rel)
        TestRunner:assertEqual(other:find("runSmartRetrieval", 1, true), nil, rel)
        TestRunner:assertEqual(other:find("gatherForAction", 1, true), nil, rel)
    end
end)

TestRunner:summary()

-- stand-ins put back
debug.setupvalue(Dialogs.executeDirectAction, hpp_index, kept_hpp)
DataAccess.askForDispatch = kept_ask
BTR.smartRetrievalAllowed, BTR.gatherForAction = kept_allowed, kept_gather
for _idx, t in ipairs(sds_tables) do t.resolve = kept_resolve[t] end

return TestRunner.failed == 0
