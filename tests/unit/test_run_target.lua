--[[
Where a run goes (B1012): the question before the reader's data goes out, the
search of the book and the answer name ONE company and one model, whatever
picked them.

An action can have a model of its own at another company, its speed tier can be
pinned to one there, the Quick preset can name one, and one can be picked at a
long press or for a chat. Until B1012 the search ran on the main model wherever
the answer came from: the question named one company, and the passages of the
book went to another. Each place that comes before the request worked it out
in its own way; they ask one function now (Dialogs.runTarget), and what is
pinned here is that it says what the dispatch then does.

- from a tap to the request, through the plugin's real code: who the question
  names, where the search's rounds go, where the answer comes from, for every
  way to pick a model and for every door
- a model that cannot search gets the book's text, and no other one searches
- a window's configuration that still carries its last run's model
- the text and the search a popup opens with, for a direct tap and a window
- a summary made on the way by another model than the answer's: both named
- a page sent to be translated, the AI Wiki of an X-Ray entry

Run: lua tests/unit/test_run_target.lua  (or lua tests/run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/koassistant/api/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")

-- One Lua process runs every test file, and an earlier one may have left the
-- plugin's modules loaded around stand-ins of its own: this file loads its own
-- copies and puts the earlier ones back at its end.
local loaded_before = {}
for name, mod in pairs(package.loaded) do
    if name:match("^koassistant%.") then loaded_before[name] = mod end
end
for name in pairs(loaded_before) do package.loaded[name] = nil end
local stood_in = {}
local function standIn(name, value)
    stood_in[#stood_in + 1] = { name = name, value = package.loaded[name] }
    package.loaded[name] = value
end
standIn("ui/network/manager", { runWhenConnected = function(_self, fn) fn() end, isOnline = function() return true end })
standIn("docsettings", { open = function() return { readSetting = function() end } end,
    getSidecarDir = function() return "/nowhere" end })
local saved_reader_settings = rawget(_G, "G_reader_settings")
_G.G_reader_settings = { readSetting = function(_s, _key, default) return default end,
    isTrue = function() return false end, nilOrTrue = function() return true end }

local Recorder = require("ui_recorder")
local rec = Recorder.install()
local TestRunner = require("test_runner"):new()

local MC = require("koassistant.request.model_constraints")
local MO = require("koassistant.request.model_overrides")
local ML = require("koassistant.request.model_lists")
local Actions = require("koassistant.prompts.actions")
local SDS = require("koassistant.storage.doc_settings")
local BTR = require("koassistant.tools.book_tool_runner")
local DataAccess = require("koassistant.ui.data_access")
local Dialogs = require("koassistant.ui.dialogs")
MO._setUserForTests(false)
MO._setDerivedForTests(false)

print("Running: test_run_target")
print("")

-- ── what the tests share ────────────────────────────────────────────────────

local BOOK = "/books/open.epub"
local book_values = {}
SDS.resolve = function() return { readSetting = function(_s, key) return book_values[key] end } end

local ui
do
    local doc = { info = { number_of_pages = 30, has_pages = false }, file = BOOK }
    function doc.getXPointer() return "xp_p10" end
    function doc.getPageFromXPointer(_d, xp) return tonumber(tostring(xp):match("xp_p(%d+)")) or 1 end
    function doc.getCurrentPage() return 10 end
    function doc.getVisiblePageCount() return 1 end
    ui = { document = doc, doc_props = { title = "B" }, view = { view_mode = "page", state = { page = 10 } } }
end

-- the book's text, where a run sends it
do
    local CE = require("koassistant.request.context_extractor")
    local function text() return { text = "THE TEXT OF THE BOOK", char_count = 20, truncated = false } end
    CE.getFullDocumentText, CE.getPageRangeText, CE.getBookText = text, text, text
end

-- the scope and source popup of main.lua, recorded with what it was opened with
local popups = {}
-- (what the reader keeps for the action, for all books: a tap then runs at once)
local kept_source = "smart_retrieval"
local plugin = {
    ui = ui, settings = { saveSetting = function() end, flush = function() end,
        readSetting = function(_s, key)
            return key == "features" and { action_sources = { explain_in_context = kept_source } } or nil
        end },
    getProviderDisplayName = function(_self, id) return "[" .. tostring(id) .. "]" end,
    _showUnifiedActionPopup = function(_self, action, _id, opts) popups[#popups + 1] = { action = action, opts = opts } end,
}

-- the search's rounds, and the answer's request: where each one goes
local searched, answered = {}, {}
BTR.gatherForAction = function(spec)
    searched[#searched + 1] = { provider = spec.config.provider, model = MC.dispatchModel(spec.config) }
    spec.config.features._tool_reading_scope = nil
    spec.on_complete("PASSAGES", { tool_calls = 1, trace = { "search_text: 1 query" } })
end
local last_config
BTR.queryWith = function(_query_fn, _messages, config)
    last_config = config
    answered[#answered + 1] = { provider = config.provider, model = MC.dispatchModel(config) }
end

local function reset()
    kept_source = "smart_retrieval"
    popups, searched, answered = {}, {}, {}
    rec.stack, rec.shown = {}, {}
    book_values = {}
    MO.setGlobalTierPins(nil)
end

-- an action about a passage that can search the book
local function with(action, extra)
    local copy = {}
    for k, v in pairs(action) do copy[k] = v end
    for k, v in pairs(extra or {}) do copy[k] = v end
    return copy
end
local EXPLAIN = assert(Actions.getById("explain_in_context"))
local PLAIN = with(EXPLAIN, { accept_quick_answer = false, model_tier = false })
PLAIN.model_tier = nil
local QUICK = with(PLAIN, { accept_quick_answer = true })
TestRunner:assertTrue(EXPLAIN.smart_retrieval == true and EXPLAIN.source_selection == true, "the fixture: it searches")

local MAIN = { provider = "anthropic", model = "claude-sonnet-5-6" }
local G = { provider = "gemini", model = "gemini-3.8-flash" }
local O = { provider = "openai", model = "gpt-5.5" }
for _idx, m in ipairs({ MAIN, G, O }) do
    TestRunner:assertTrue(MC.supportsCapability(m.provider, m.model, "tools"), "the fixture: " .. m.model .. " can search")
end
local PRESET = { quick_preset_model_mode = "model", quick_preset_provider = G.provider, quick_preset_model = G.model,
    quick_preset_tools_off = false }

local function config(features)
    -- (book text left on Ask: every run asks before anything goes out)
    local f = { provider = MAIN.provider, enable_book_text_extraction = "ask", spoiler_free_chat = false }
    for k, v in pairs(features or {}) do f[k] = v end
    return { provider = MAIN.provider, model = MAIN.model, provider_settings = {}, features = f }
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
local dispatch = assert(upvalue(Dialogs.executeDirectAction, "handlePredefinedPrompt"), "the dispatch")

-- the two doors of a passage's action
local DOORS = {
    -- the highlight menu, a gesture, the dictionary popup, a window's selection
    direct = function(action, cfg, case)
        Dialogs.executeDirectAction(ui, action, "the passage", cfg, plugin,
            case.run_variant and { run_variant = case.run_variant } or nil)
    end,
    -- a tap in the input window: its picks reach the configuration at the dispatch
    window = function(action, cfg, case)
        local state = { _quick_answer_active = false }
        for k, v in pairs(case.window or {}) do state[k] = v end
        local from_window = { state = state }
        local spec = {
            action = action, action_id = action.id, text = "the passage", ui = ui, plugin = plugin, config = cfg,
            book = BOOK, run_variant = case.run_variant, from_window = from_window,
            run = function()
                Dialogs.putWindowState(cfg.features, from_window)
                cfg.features._run_variant = case.run_variant
                dispatch(action, "the passage", ui, cfg, nil, plugin, nil, function() end)
            end,
        }
        local step, pick = require("koassistant.ui.kept_source").step(spec)
        TestRunner:assertEqual(step, "run", "the pick the reader keeps can run on this model")
        Dialogs.runWithSource(spec, pick)
    end,
}

--- One run: the question's first line, answered with Allow once; then the search and the answer.
local function run(door, action, cfg, case)
    local asked = {}
    DOORS[door](action, cfg, case)
    for _i = 1, 4 do
        local top = rec:top()
        if not (top and top.title and rec:has("Allow once")) then break end
        asked[#asked + 1] = top.title:match("^[^\n]*")
        rec:tap("Allow once")
    end
    return asked
end

local function modelOf(target)
    return MC.dispatchModel({ provider = target.provider, model = target.model, features = {} })
end

-- ── from a tap to the request ───────────────────────────────────────────────

-- action, features, a long press's pick, the window's picks, who answers, the doors it can happen at
local PICKS = {
    { "nothing picked: the main model", PLAIN, to = MAIN },
    { "the action's own provider and model", with(PLAIN, G), to = G },
    { "the action's own provider, its default model", with(PLAIN, { provider = "gemini" }), to = { provider = "gemini" } },
    { "the action's speed tier, pinned at another company", with(PLAIN, { model_tier = "fast" }), pins = { fast = G }, to = G },
    { "a model picked at a long press", PLAIN, run_variant = O, to = O },
    { "a model picked at a long press, over the action's own", with(PLAIN, G), run_variant = O, to = O },
    { "a model picked at a long press, over a pinned tier", with(PLAIN, { model_tier = "fast" }), pins = { fast = G },
        run_variant = O, to = O },
    { "Quick on by default, its preset at another company", QUICK, with(PRESET, { quick_answer_default = true }),
        to = G, doors = { "direct" } },
    { "Quick on for this book", QUICK, PRESET, book = { koassistant_book_quick_answer = true }, to = G, doors = { "direct" } },
    { "Quick picked at a long press", QUICK, PRESET, run_variant = { quick = true }, to = G },
    { "Quick turned off at a long press", QUICK, with(PRESET, { quick_answer_default = true }),
        run_variant = { quick = false }, to = MAIN },
    { "Quick on by default, for an action that does not take it", PLAIN, with(PRESET, { quick_answer_default = true }), to = MAIN },
    { "Quick on in the window", QUICK, PRESET, window = { _quick_answer_active = true, _session_quick_answer = true },
        to = G, doors = { "window" } },
    { "Quick on by default, turned off in the window", QUICK, with(PRESET, { quick_answer_default = true }), to = MAIN,
        doors = { "window" } },
    { "a model picked in the window", PLAIN, window = { _model_override_active = O, _session_model = O }, to = O,
        doors = { "window" } },
    { "a model picked in the window, for an action with its own", with(PLAIN, G),
        window = { _model_override_active = O, _session_model = O }, to = G, doors = { "window" } },
    { "a chat's model left on the shared settings, at a direct tap", PLAIN, { _session_model = O }, to = MAIN,
        doors = { "direct" } },
}

TestRunner:test("the question, the search and the answer name one company and one model, whatever picked them", function()
    for _idx, case in ipairs(PICKS) do
        for _d, door in ipairs(case.doors or { "direct", "window" }) do
            local what = case[1] .. " (" .. door .. ")"
            reset()
            book_values = case.book or {}
            if case.pins then MO.setGlobalTierPins(case.pins) end
            local cfg = config(case[3])
            -- what every place before the request is told
            local from_window
            if door == "window" then
                from_window = { state = with({ _quick_answer_active = false }, case.window) }
            end
            local told = Dialogs.runTarget(case[2], cfg,
                { run_variant = case.run_variant, from_window = from_window, ui = ui })
            TestRunner:assertEqual(told.provider, case.to.provider, what .. ": runTarget's company")
            TestRunner:assertEqual(modelOf(told), modelOf(case.to), what .. ": runTarget's model")

            local asked = run(door, case[2], cfg, case)
            TestRunner:assertEqual(#asked, 1, what .. ": one question")
            TestRunner:assertEqual(asked[1], case[2].text .. " will send to [" .. case.to.provider .. "]:", what .. ": who it names")
            TestRunner:assertEqual(#searched, 1, what .. ": the book is searched")
            TestRunner:assertEqual(searched[1].provider, case.to.provider, what .. ": where the search goes")
            TestRunner:assertEqual(searched[1].model, modelOf(case.to), what .. ": the search's model")
            TestRunner:assertEqual(#answered, 1, what .. ": one answer")
            TestRunner:assertEqual(answered[1].provider, case.to.provider, what .. ": where the answer comes from")
            TestRunner:assertEqual(answered[1].model, modelOf(case.to), what .. ": the answer's model")
        end
    end
end)

TestRunner:test("a model that cannot search gets the book's text, and nobody else searches for it", function()
    local P = { provider = "perplexity" }
    TestRunner:assertFalse(MC.supportsCapability("perplexity", modelOf(P), "tools"), "the fixture: it cannot")
    for _d, door in ipairs({ "direct", "window" }) do
        reset()
        local action = with(PLAIN, P)
        local cfg = config()
        TestRunner:assertEqual((require("koassistant.ui.kept_source").step({ action = action, config = cfg, ui = ui,
            plugin = plugin })), "ask", "a search the reader keeps cannot run here: the popup says so")
        kept_source = "full_text"
        local asked = run(door, action, cfg, {})
        TestRunner:assertEqual(#searched, 0, door .. ": no search")
        TestRunner:assertEqual(#asked, 1, door)
        TestRunner:assertEqual(asked[1], action.text .. " will send to [perplexity]:", door .. ": and the question names it")
        TestRunner:assertEqual(answered[1].provider, "perplexity", door)
        -- the source popup opens with the text picked, its search row off for this model
        TestRunner:assertEqual(Dialogs.sourceForRun({ action = action, config = config(), ui = ui }, {}).search, nil)
        local target = Dialogs.runTarget(action, config(), { ui = ui })
        TestRunner:assertEqual(select(2, BTR.smartRetrievalAllowed(target.config, ui, { offer = true })), "provider")
    end
end)

TestRunner:test("the search picked for a model that turned out not to search: the text goes, and the reader is told", function()
    -- (the popup of a run whose row was offered can no longer say otherwise: the pick is judged again at its run)
    reset()
    local cfg = config()
    local ran
    Dialogs.runWithSource({ action = with(PLAIN, { provider = "perplexity" }), action_id = "x", text = "the passage",
        ui = ui, plugin = plugin, config = cfg, book = BOOK, run = function() ran = cfg.features._source_mode end },
        { source = "smart_retrieval", scope = "full" })
    TestRunner:assertEqual(#searched, 0)
    TestRunner:assertEqual(ran, "full_text", "the text instead")
    TestRunner:assertTrue(rec.shown[1] ~= nil and rec.shown[1].text:find("can't search the text", 1, true) ~= nil,
        "said in a line")
end)

TestRunner:test("the book's text on Never for the run's own company: refused by name, and no text goes in its place", function()
    reset()
    -- the main provider is trusted and may have the text; the action's own may not
    local cfg = config({ enable_book_text_extraction = "never", trusted_providers = { "anthropic" },
        trusted_book_text = "allow" })
    TestRunner:assertEqual((BTR.smartRetrievalAllowed(cfg, ui, { offer = true })), true, "the fixture: the main one may search")
    local ran = 0
    Dialogs.runWithSource({ action = with(PLAIN, G), action_id = "x", text = "the passage", ui = ui, plugin = plugin,
        config = cfg, book = BOOK, run = function() ran = ran + 1 end }, { source = "smart_retrieval", scope = "full" })
    TestRunner:assertEqual(#searched, 0, "the passages do not go to the trusted one either: the answer is not its")
    TestRunner:assertEqual(ran, 0, "nothing runs")
    TestRunner:assertTrue(rec:top() ~= nil and rec:top().title:find("Never", 1, true) ~= nil, "the refusal, with its door")
    TestRunner:assertEqual(cfg.features._source_mode, nil, "and nothing is left for the next run")
end)

-- ── a window's configuration, with what its last run wrote ──────────────────

TestRunner:test("a run from an answer's window starts from the reader's model, not from the last run's", function()
    reset()
    run("direct", PLAIN, config(), { run_variant = O })
    TestRunner:assertEqual(answered[1].provider, "openai", "the first run, on a model picked for it")
    local window_config = last_config
    TestRunner:assertEqual(window_config.provider, "openai", "its window's configuration stands on that model")
    TestRunner:assertTrue(window_config.features._model_stash ~= nil, "with what it stood on before")
    -- another action from that window, nothing picked
    window_config.features._data_once = nil
    TestRunner:assertEqual(Dialogs.runTarget(PLAIN, window_config, { ui = ui }).provider, "anthropic")
    searched, answered = {}, {}
    local asked = run("direct", PLAIN, window_config, {})
    TestRunner:assertEqual(asked[1], PLAIN.text .. " will send to [anthropic]:", "the question")
    TestRunner:assertEqual(searched[1].provider, "anthropic", "the search")
    TestRunner:assertEqual(searched[1].model, MAIN.model)
    TestRunner:assertEqual(answered[1].provider, "anthropic", "the answer")
    TestRunner:assertEqual(answered[1].model, MAIN.model)
    -- a typed message from a configuration goes where it stands
    TestRunner:assertEqual(Dialogs.runTarget(nil, { provider = "openai", model = "gpt-5.5", features = {} }, {}).provider, "openai")
end)

TestRunner:test("runTarget writes nothing, and its configuration shares the run's settings", function()
    reset()
    local cfg = config({ quick_answer_default = true, quick_preset_model_mode = "model",
        quick_preset_provider = G.provider, quick_preset_model = G.model, _session_model = O })
    local before = {}
    for k, v in pairs(cfg.features) do before[k] = v end
    local target = Dialogs.runTarget(QUICK, cfg, { ui = ui, run_variant = { web = false } })
    for k, v in pairs(cfg.features) do TestRunner:assertEqual(before[k], v, k) end
    for k in pairs(before) do TestRunner:assertTrue(cfg.features[k] ~= nil, k) end
    TestRunner:assertEqual(cfg.provider, MAIN.provider)
    TestRunner:assertEqual(cfg.model, MAIN.model)
    TestRunner:assertTrue(target.features ~= cfg.features, "the features it judged are a copy")
    TestRunner:assertEqual(target.features._quick_answer_active, true, "with the direct tap's Quick default on it")
    TestRunner:assertEqual(target.quick, true)
    TestRunner:assertEqual(target.config.provider, G.provider, "the search's configuration")
    TestRunner:assertEqual(target.config.model, G.model)
    TestRunner:assertTrue(target.config.features == cfg.features,
        "it shares the run's settings: what a search leaves there is found by the dispatch")
    TestRunner:assertTrue(Dialogs.runTarget(PLAIN, cfg, { ui = ui }).config == cfg, "the same model: the configuration itself")
end)

-- ── what the source popup opens with ────────────────────────────────────────

TestRunner:test("the source popup opens with the search or the text by the model the run goes to, at both doors", function()
    -- main cannot search, the action's own model can
    reset()
    local cfg = config()
    cfg.provider, cfg.model, cfg.features.provider = "perplexity", nil, "perplexity"
    kept_source = nil
    local action = with(PLAIN, G)
    TestRunner:assertEqual(Dialogs.sourceForRun({ action = action, config = cfg, ui = ui }, {}).search, true)
    Dialogs.executeDirectAction(ui, action, "the passage", cfg, plugin, nil)
    TestRunner:assertEqual(#popups, 1)
    TestRunner:assertEqual(popups[1].opts.search_default, true, "a direct tap's popup opens with the search")
    -- the other way round
    reset()
    kept_source = nil
    action = with(PLAIN, { provider = "perplexity" })
    Dialogs.executeDirectAction(ui, action, "the passage", config(), plugin, nil)
    TestRunner:assertEqual(popups[1].opts.search_default, false, "with the text")
    -- Quick at a long press leaves the search out at both doors alike (its preset says so as shipped)
    reset()
    local quick = with(QUICK, {})
    local features = { quick_preset_model_mode = "none" }
    local spec = { action = quick, config = config(features), ui = ui, run_variant = { quick = true } }
    TestRunner:assertEqual(Dialogs.sourceForRun(spec, {}).search, nil, "a direct tap")
    spec.from_window = { state = { _quick_answer_active = false } }
    TestRunner:assertEqual(Dialogs.sourceForRun(spec, {}).search, nil, "the input window")
    spec.run_variant = nil
    TestRunner:assertEqual(Dialogs.sourceForRun(spec, {}).search, true, "and with it off, the search")
end)

-- ── a summary made on the way ───────────────────────────────────────────────

-- The popup lives in main.lua: its Run button's question, cut from the source
-- (from the copy it judges on to where it asks), run on the real modules.
local main_src
do
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    main_src = f:read("*a")
    f:close()
end

TestRunner:test("a section's summary made first by another model than the answer's: the question names both", function()
    local popup = main_src:sub((main_src:find("\nfunction AskGPT:_showUnifiedActionPopup(", 1, true)))
    local target_fn = assert(popup:match("\n  (local function runTarget%(%)\n.-\n  end)\n"), "where the run goes")
    local a = assert(popup:find('            local DA = require("koassistant.ui.data_access")\n', 1, true))
    local b = assert(popup:find("            local function askAtRun()\n", a, true))
    local chunk = assert(load(table.concat({
        "local configuration, opts, action, action_id, self_ref, state, T, _ = ...",
        "local reading_progress, is_to_position, scope_spoiler_free, covers_unread = nil, false, false, false",
        target_fn,
        popup:sub(a, b - 1),
        "return da_opts, DA.needsFor(action, da_opts)",
    }, "\n"), "=the popup's question"))
    local T = function(s, one, two) return (s:gsub("%%1", tostring(one)):gsub("%%2", tostring(two))) end
    local function ask(action, features, source, opts)
        reset()
        return chunk(config(features), opts or {}, action, action.id, plugin,
            { source = source, scope = "section", section_label = "Chapter 3" }, T, function(s) return s end)
    end
    local function stateOf(needs, kind)
        for _idx, n in ipairs(needs) do if n.kind == kind then return n.state, n.required end end
    end
    -- the answer from Gemini, the summary by the usual model
    local o, needs = ask(with(PLAIN, G), nil, "section_summary")
    TestRunner:assertEqual(o.provider, "gemini", "the answer's")
    TestRunner:assertEqual(o.provider_name, "[anthropic], to make the summary, and to [gemini], for the answer")
    TestRunner:assertEqual(o.providers[1], "anthropic")
    TestRunner:assertEqual(o.providers[2], "gemini")
    TestRunner:assertEqual(stateOf(needs, "book_text"), "ask")
    -- the stricter of the two decides: Allow for a trusted Gemini, Ask for the other
    o, needs = ask(with(PLAIN, G), { trusted_providers = { "gemini" }, trusted_book_text = "allow" }, "section_summary")
    TestRunner:assertEqual(stateOf(needs, "book_text"), "ask", "the summary's company is still asked for")
    -- and Never for it is Never
    o, needs = ask(with(PLAIN, G), { trusted_providers = { "gemini" }, trusted_book_text = "allow",
        enable_book_text_extraction = "never" }, "section_summary")
    local state, required = stateOf(needs, "book_text")
    TestRunner:assertEqual(state, "never")
    TestRunner:assertEqual(required, true, "so the run is refused, not the summary made")
    -- one company for both: its name alone
    o = ask(PLAIN, nil, "section_summary")
    TestRunner:assertEqual(o.provider, "anthropic")
    TestRunner:assertEqual(o.provider_name, nil)
    TestRunner:assertEqual(o.providers, nil)
    -- the section's own text: nobody makes a summary, the answer's company alone
    o = ask(with(PLAIN, G), nil, "full_text")
    TestRunner:assertEqual(o.provider, "gemini")
    TestRunner:assertEqual(o.provider_name, nil)
    -- a model picked in the window or at a long press is the answer's, never the summary's
    o = ask(PLAIN, nil, "section_summary", { run_variant = O })
    TestRunner:assertEqual(o.provider_name, "[anthropic], to make the summary, and to [openai], for the answer")
    -- what is attached in the window goes with the answer (B1025): judged for
    -- the answer's company alone, however the summary's stands
    local Attachments = require("koassistant.request.attachments")
    Attachments.clear()
    Attachments.add({ type = "notebook", label = "Notebook", text = "Mara limps.", path = BOOK })
    local window = { from_window = { state = { _attachments_active = true } } }
    o, needs = ask(with(PLAIN, G), { trusted_providers = { "gemini" }, trusted_notebook = "allow",
        enable_notebook_sharing = "never" }, "section_summary", window)
    TestRunner:assertEqual(#o.attached, 1, "the popup's run takes it along")
    TestRunner:assertEqual(stateOf(needs, "notebook"), "allow")
    o, needs = ask(with(PLAIN, G), nil, "section_summary", window)
    state, required = stateOf(needs, "notebook")
    TestRunner:assertEqual(state, "ask")
    TestRunner:assertEqual(required, true, "the reader put it there")
    o = ask(with(PLAIN, G), nil, "section_summary")
    TestRunner:assertEqual(o.attached, nil, "a run from no window has nothing attached")
    Attachments.clear()
end)

TestRunner:test("who makes a summary on the way is who its request goes to", function()
    reset()
    local summarize = Actions.book.summarize_full_document
    for _idx, c in ipairs({ { nil, "the main model" }, { { [summarize.model_tier or "standard"] = G }, "a pinned tier" } }) do
        reset()
        MO.setGlobalTierPins(c[1])
        local cfg = config({ enable_book_text_extraction = true, is_book_context = true,
            book_metadata = { title = "B", author = "", file = BOOK }, _session_model = O,
            _run_variant = O, quick_answer_default = true })
        local who = Dialogs.summaryProvider(cfg, ui)
        -- (_generateSummaryAndContinue's copy: nothing of the run that waits for it)
        cfg.features._session_model, cfg.features._run_variant = nil, nil
        dispatch(summarize, nil, ui, cfg, nil, plugin, nil, function() end, cfg.features.book_metadata)
        TestRunner:assertEqual(#answered, 1, c[2])
        TestRunner:assertEqual(who, answered[1].provider, c[2])
    end
end)

TestRunner:test("a summary made on the way is made as the reader set that action up on its page", function()
    reset()
    local ContextExtractor = require("koassistant.request.context_extractor")
    local UIManager = require("ui/uimanager")
    local extract, later = ContextExtractor.extractForAction, UIManager.scheduleIn
    ContextExtractor.extractForAction = function() return { full_document = "The ferry crossed at dusk." } end
    UIManager.scheduleIn = function() end
    -- the reader's side of the plugin: that action has a model and a prompt of theirs
    local theirs = with(Actions.book.summarize_full_document, { provider = G.provider, model = G.model,
        model_tier = false, prompt = "Sum it up in ten lines. {full_document_section}" })
    theirs.model_tier = nil
    plugin.action_service = { getAction = function(_self, _context, id)
        return id == "summarize_full_document" and theirs or nil
    end }
    local asked
    local query = BTR.queryWith
    BTR.queryWith = function(fn, messages, cfg, ...)
        asked = messages[#messages].content
        for i = 1, #messages do
            if tostring(messages[i].content):find("Sum it up in ten lines.", 1, true) then asked = messages[i].content end
        end
        return query(fn, messages, cfg, ...)
    end
    local cfg = config({ enable_book_text_extraction = true, is_book_context = true,
        book_metadata = { title = "B", author = "", file = BOOK } })
    local ok, err = pcall(function()
        TestRunner:assertEqual(Dialogs.summaryProvider(cfg, ui, plugin), G.provider, "the question before it names their company")
        TestRunner:assertEqual(Dialogs.summaryProvider(cfg, ui), MAIN.provider, "with no plugin at hand, the action as it ships")
        Dialogs.generateSummaryCache(ui, cfg, plugin, cfg.features.book_metadata, function() end)
        TestRunner:assertEqual(#answered, 1)
        TestRunner:assertEqual(answered[1].provider .. " " .. answered[1].model, G.provider .. " " .. G.model)
        TestRunner:assertTrue(tostring(asked):find("Sum it up in ten lines.", 1, true) ~= nil, "and their words: " .. tostring(asked))
    end)
    plugin.action_service, BTR.queryWith = nil, query
    ContextExtractor.extractForAction, UIManager.scheduleIn = extract, later
    if not ok then error(err, 0) end
end)

-- ── the other questions that come before a request ──────────────────────────

TestRunner:test("a page to translate and an X-Ray entry's AI Wiki: the question names the action's own company", function()
    -- the two calls as they stand in the source, on the real function
    TestRunner:assertTrue(main_src:find("or Dialogs.runTarget(translate_action, { provider = provider, features = features }, "
        .. "{ ui = self.ui }).provider,", 1, true) ~= nil, "Translate Page")
    local f = assert(io.open(PLUGIN_DIR .. "/koassistant/xray/xray_browser.lua", "r"))
    local browser = f:read("*a")
    f:close()
    TestRunner:assertTrue(browser:find("local provider = Dialogs.runTarget(wiki_action, config, { ui = self.ui }).provider\n", 1, true) ~= nil
        and browser:find("features = config.features, provider = provider,", 1, true) ~= nil, "AI Wiki")
    reset()
    local translate = assert(Actions.getById("translate"))
    local function who(action, features, provider)
        return Dialogs.runTarget(action, { provider = provider or "anthropic", features = features or {} }, { ui = ui }).provider
    end
    TestRunner:assertEqual(who(translate), "anthropic", "as shipped: the main one")
    TestRunner:assertEqual(who(with(translate, G)), "gemini", "a model of its own")
    TestRunner:assertEqual(who(with(translate, G), { _run_variant = O }), "openai", "one picked for this page")
    MO.setGlobalTierPins({ [translate.model_tier] = O })
    TestRunner:assertEqual(who(translate), "openai", "its tier pinned elsewhere")
    TestRunner:assertEqual(who(with(translate, G)), "gemini", "which an action with its own model does not follow")
end)

TestRunner:test("an X-Ray's start names a model picked for it, over a pinned speed tier", function()
    reset()
    -- (its four askers in main.lua take the pick first, then the one precedence)
    local n = select(2, main_src:gsub("run_provider or Gates%.dispatchProvider%(", ""))
    TestRunner:assertEqual(n, 3, "the requirement check, the background state, a build started by hand")
    TestRunner:assertTrue(main_src:find("provider = opts.run_variant and opts.run_variant.provider\n"
        .. "          or Gates.dispatchProvider(cf, action, action.provider or cf.provider),", 1, true) ~= nil, "an update by hand")
    TestRunner:assertEqual(main_src:find("run_provider or action.provider", 1, true), nil, "never as the base of the precedence")
end)

TestRunner:test("DataAccess.needsFor: several companies, the strictest answer of each kind", function()
    reset()
    local action = { id = "x", use_highlights = true, use_book_text = true, requires = { "book_text" },
        prompt = "{book_text_section}" }
    local features = { enable_book_text_extraction = "ask", trusted_providers = { "gemini" }, trusted_book_text = "allow",
        enable_highlights_sharing = "never", trusted_highlights = "allow" }
    local function states(providers, extra)
        local out = {}
        for _idx, n in ipairs(DataAccess.needsFor(action, { features = with(features, extra), provider = "gemini",
                providers = providers, path = BOOK, ui = ui })) do
            out[n.kind] = n.state
        end
        return out
    end
    local one = states(nil)
    TestRunner:assertEqual(one.book_text, "allow")
    TestRunner:assertEqual(one.highlights, "allow")
    local two = states({ "anthropic", "gemini" })
    TestRunner:assertEqual(two.book_text, "ask")
    TestRunner:assertEqual(two.highlights, "never")
    -- allowed once: for the run, whoever it goes to
    local once = states({ "anthropic", "gemini" }, { _data_once = { book = BOOK, kinds = { book_text = true } } })
    TestRunner:assertEqual(once.book_text, "allow")
end)

-- ── put everything back ─────────────────────────────────────────────────────

MO.setGlobalTierPins(nil)
rec:restore()
for name in pairs(package.loaded) do
    if name:match("^koassistant%.") then package.loaded[name] = nil end
end
for i = #stood_in, 1, -1 do package.loaded[stood_in[i].name] = stood_in[i].value end
_G.G_reader_settings = saved_reader_settings
for name, mod in pairs(loaded_before) do package.loaded[name] = mod end
TestRunner:assertTrue(ML ~= nil, "loaded")

local success = TestRunner:summary()
return success
