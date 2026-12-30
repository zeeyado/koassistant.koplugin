-- Run options (koassistant/request/run_options.lua, B345, docs/run_options_plan.md): the
-- hold menu's "Run once with:" buttons per action and state, the dispatch-scoped
-- model stash (B295: a model written for one action never rides into the next),
-- the trust gate's mirror of the run option, and the saved-chat capture.
--
-- Run: lua tests/unit/test_run_options.lua  (or lua tests/run_tests.lua --unit)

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
end
setupPaths()
require("mock_koreader")
local RunOptions = require("koassistant.request.run_options")
local TestRunner = require("test_runner"):new()

local TIERS = { fast = "claude-haiku-4-5" }

local function state(over)
    local st = {
        base = { provider = "anthropic", model = "claude-sonnet-5" },
        tier_base = "anthropic",
        quick = { receptive = true, on = false },
        reasoning = { pinned = false, mode = "on", can_disable = true },
        web = { pinned = false, on = false, capable = true },
        book_info = { applies = false },
        configured = function() return true end,
        resolveTier = function(p, tier)
            if TIERS[tier] then return p, TIERS[tier] end
            return nil
        end,
        emoji = false,
    }
    for k, v in pairs(over or {}) do st[k] = v end
    return st
end

local function labels(buttons)
    local out = {}
    for _idx, b in ipairs(buttons) do out[#out + 1] = b.label end
    return table.concat(out, " | ")
end

local PROSE = { id = "explain", accept_quick_answer = true }

-- ---------------------------------------------------------------- buttons
TestRunner:test("book info: the half that changes the level in effect, only where it applies", function()
    local b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state({ book_info = { applies = true, level = "basic" } }))
    TestRunner:assertEqual(labels(b), "With Quick Answer | Without book information | claude-haiku-4-5 | Without reasoning | With Web Search",
        "the level in effect names the book: offer Without")
    b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state({ book_info = { applies = true, level = "none" } }))
    TestRunner:assertEqual(labels(b), "With Quick Answer | With book information | claude-haiku-4-5 | Without reasoning | With Web Search",
        "None in effect (the book, all books or the Quick switch): offer With")
    TestRunner:assertEqual(b[2].variant.book_info, "on", "the variant")
    b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state({ book_info = { applies = false } }))
    TestRunner:assertEqual(labels(b), "With Quick Answer | claude-haiku-4-5 | Without reasoning | With Web Search",
        "a general action, or one that cannot run without the title: no button")
    b = RunOptions.buttons(RunOptions.DEFAULTS, { id = "summary", use_response_caching = true },
        state({ book_info = { applies = true, level = "basic" } }))
    TestRunner:assertEqual(labels(b), "Without book information | claude-haiku-4-5",
        "an artifact builder takes the model and the book info, nothing else")
    local send = RunOptions.list({}, { send = true })
    for _idx, e in ipairs(send) do
        TestRunner:assertEqual(e.book_info, nil, "Send's menu has no book info entry")
    end
end)


TestRunner:test("With domain: first of all, only where the action leaves it out, never for an artifact or Send", function()
    local out = state({ domain = { applies = true, name = "History" } })
    local b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, out)
    TestRunner:assertEqual(labels(b), "With domain: History | With Quick Answer | claude-haiku-4-5 | Without reasoning | With Web Search")
    TestRunner:assertEqual(b[1].variant.domain, true, "the variant")
    out.emoji = true
    TestRunner:assertEqual(RunOptions.buttons(RunOptions.DEFAULTS, PROSE, out)[1].label, "\u{1F3DB}\u{FE0F} With domain: History")
    out.emoji = false
    TestRunner:assertEqual(labels(RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state({ domain = { applies = false } }))),
        "With Quick Answer | claude-haiku-4-5 | Without reasoning | With Web Search")
    TestRunner:assertEqual(labels(RunOptions.buttons(RunOptions.DEFAULTS, { id = "summary", use_response_caching = true }, out)),
        "claude-haiku-4-5", "an artifact builder takes the model")
    for _idx, e in ipairs(RunOptions.list({}, { send = true })) do
        TestRunner:assertEqual(e.domain, nil, "Send's window: the toolbar has a button for it")
    end
end)

TestRunner:test("defaults: a receptive prose action gets one button per pair", function()
    local b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state())
    TestRunner:assertEqual(labels(b), "With Quick Answer | claude-haiku-4-5 | Without reasoning | With Web Search",
        "labels")
    TestRunner:assertEqual(b[1].variant.quick, true, "quick on")
    TestRunner:assertEqual(b[3].variant.reasoning, "off", "reasoning off")
    TestRunner:assertEqual(b[4].variant.web, true, "web on")
end)

TestRunner:test("icons: the facet's own icon on every button when emoji icons are on", function()
    local b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state({ emoji = true }))
    TestRunner:assertEqual(labels(b),
        "\u{26A1} With Quick Answer | \u{1F916} claude-haiku-4-5 | \u{1F9E0} Without reasoning | \u{1F310} With Web Search",
        "labels")
end)

TestRunner:test("the Fast button carries the resolved provider and model, never the tier", function()
    local b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state())
    TestRunner:assertEqual(b[2].variant.provider, "anthropic", "provider")
    TestRunner:assertEqual(b[2].variant.model, "claude-haiku-4-5", "model")
    TestRunner:assertEqual(b[2].variant.tier, nil, "no tier on the request")
end)

TestRunner:test("each pair shows only the half that changes something; no reasoning-on button", function()
    local st = state({
        quick = { receptive = true, on = true },
        reasoning = { pinned = false, mode = "off", can_disable = true },
        web = { pinned = false, on = true, capable = true },
    })
    local b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, st)
    TestRunner:assertEqual(labels(b), "Without Quick Answer | claude-haiku-4-5 | Without Web Search", "labels")
    TestRunner:assertEqual(b[1].variant.quick, false, "quick off")
end)

TestRunner:test("the chip rule: what the action sets itself gets no button", function()
    local st = state({
        reasoning = { pinned = true, mode = "on", can_disable = true },
        web = { pinned = true, on = false, capable = true },
        quick = { receptive = false, on = false },
    })
    local b = RunOptions.buttons(RunOptions.DEFAULTS, { id = "eli5" }, st)
    TestRunner:assertEqual(labels(b), "claude-haiku-4-5", "model only")
end)

TestRunner:test("no reasoning button when the model cannot turn it off; no web when it cannot search", function()
    local st = state({
        reasoning = { pinned = false, mode = "on", can_disable = false },
        web = { pinned = false, on = false, capable = false },
    })
    local b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, st)
    TestRunner:assertEqual(labels(b), "With Quick Answer | claude-haiku-4-5", "labels")
end)

TestRunner:test("artifact actions take model buttons only", function()
    for _idx, a in ipairs({
        { id = "summary", use_response_caching = true, accept_quick_answer = true },
        { id = "xray", cache_as_xray = true },
        { id = "quiz", interactive_quiz = true },
        { id = "recap", update_prompt = "…" },
    }) do
        local b = RunOptions.buttons(RunOptions.DEFAULTS, a, state())
        TestRunner:assertEqual(labels(b), "claude-haiku-4-5", a.id)
        TestRunner:assertTrue(RunOptions.isModelOnly(a), a.id .. " is model-only")
    end
    TestRunner:assertFalse(RunOptions.isModelOnly(PROSE), "prose is not")
    -- A part of the book saved under a name of its own: the run's copy of the
    -- action has its caching flags off, and its answer is kept all the same
    -- (B1003). A bound that names no place to save in is no such part
    TestRunner:assertTrue(RunOptions.isModelOnly({ id = "counterarguments",
        _section_scope = { start_page = 3, end_page = 9, cache_key = "_section:arguments:c1" } }), "a saved part")
    TestRunner:assertFalse(RunOptions.isModelOnly({ id = "counterarguments",
        _section_scope = { start_page = 1, end_page = 9 } }), "a part that is only read")
end)

TestRunner:test("Fast equal to what the action runs on, a missing tier, a keyless provider: hidden", function()
    local b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE,
        state({ base = { provider = "anthropic", model = "claude-haiku-4-5" } }))
    TestRunner:assertFalse(labels(b):find("claude-haiku", 1, true) ~= nil, "Fast equals the base")
    b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state({ resolveTier = function() return nil end }))
    TestRunner:assertEqual(labels(b), "With Quick Answer | Without reasoning | With Web Search", "no fast placement")
    b = RunOptions.buttons(RunOptions.DEFAULTS, PROSE, state({
        resolveTier = function(_p, tier) if tier == "fast" then return "groq", "llama-fast" end end,
        configured = function(p) return p ~= "groq" end,
    }))
    TestRunner:assertFalse(labels(b):find("llama", 1, true) ~= nil, "keyless global tier pin")
end)

-- ---------------------------------------------------------------- recent picks

TestRunner:test("recent picks fill the model spots ahead of Fast: at most three, each model once", function()
    local recent = {
        { provider = "openai", model = "gpt-6-luna" },
        { provider = "anthropic", model = "claude-sonnet-5" },   -- what a tap uses: skipped
        { provider = "anthropic", model = "claude-haiku-4-5" },  -- the Fast model: shown once
        { provider = "groq", model = "llama-x" },                -- keyless: skipped
    }
    local st = state({ configured = function(p) return p ~= "groq" end })
    local b = RunOptions.buttons(RunOptions.list({ run_recent_models = recent }), PROSE, st)
    TestRunner:assertEqual(labels(b), "With Quick Answer | gpt-6-luna | claude-haiku-4-5 | Without reasoning | With Web Search",
        "recents first, Fast deduped, base and keyless skipped")
    recent = {
        { provider = "openai", model = "a" }, { provider = "openai", model = "b" },
        { provider = "openai", model = "c" }, { provider = "openai", model = "d" },
    }
    b = RunOptions.buttons(RunOptions.list({ run_recent_models = recent }), { id = "xray", cache_as_xray = true }, state())
    TestRunner:assertEqual(labels(b), "a | b | c", "three spots; Fast waits for a free one")
end)

TestRunner:test("list(): the defaults with recent picks ahead of Fast; bad entries skipped", function()
    local l = RunOptions.list({})
    TestRunner:assertEqual(#l, #RunOptions.DEFAULTS, "no recents: the defaults")
    l = RunOptions.list({ run_recent_models = { { provider = "openai", model = "gpt-6-luna" }, "junk", { provider = 1 } } })
    local fast_at
    for i, e in ipairs(l) do if e.tier == "fast" then fast_at = i end end
    TestRunner:assertEqual(l[fast_at - 1].model, "gpt-6-luna", "recent before Fast")
    TestRunner:assertEqual(l[fast_at - 2].book_info, "on", "after the Quick and book info pairs")
    TestRunner:assertEqual(#l, #RunOptions.DEFAULTS + 1, "junk dropped")
end)

TestRunner:test("addRecent: a new pick goes first, a known one keeps its place, the oldest drops", function()
    local l = RunOptions.addRecent({}, "openai", "a")
    TestRunner:assertEqual(l[1].model, "a", "first pick")
    l = RunOptions.addRecent(l, "openai", "b")
    TestRunner:assertEqual(l[1].model .. l[2].model, "ba", "newest first")
    TestRunner:assertEqual(RunOptions.addRecent(l, "openai", "a"), nil, "reuse changes nothing")
    for _idx, m in ipairs({ "c", "d", "e", "f" }) do l = RunOptions.addRecent(l, "openai", m) end
    TestRunner:assertEqual(#l, RunOptions.RECENT_KEEP, "capped")
    TestRunner:assertEqual(l[#l].model, "b", "oldest dropped")
    TestRunner:assertEqual(RunOptions.addRecent(l, nil, "x"), nil, "needs a provider")
end)

TestRunner:test("rememberPick saves the pick to the settings; a known pick writes nothing", function()
    local saved, flushed = nil, 0
    local features = {}
    local plugin = { settings = {
        readSetting = function(_self, key) if key == "features" then return features end end,
        saveSetting = function(_self, key, value) if key == "features" then saved = value end end,
        flush = function() flushed = flushed + 1 end,
    } }
    RunOptions.rememberPick(plugin, "openai", "gpt-6-luna")
    TestRunner:assertEqual(saved and saved.run_recent_models[1].model, "gpt-6-luna", "saved")
    TestRunner:assertEqual(flushed, 1, "flushed")
    RunOptions.rememberPick(plugin, "openai", "gpt-6-luna")
    TestRunner:assertEqual(flushed, 1, "no second write")
end)

TestRunner:test("favorites fill the spots first, then recents, then Fast; each model once", function()
    local features = {
        favorite_models = { { provider = "openai", model = "gpt-6-sol" }, { provider = "openai", model = "gpt-6-luna" } },
        run_recent_models = { { provider = "openai", model = "gpt-6-luna" }, { provider = "xai", model = "grok-4.7" } },
    }
    local b = RunOptions.buttons(RunOptions.list(features), { id = "xray", cache_as_xray = true }, state())
    TestRunner:assertEqual(labels(b), "gpt-6-sol | gpt-6-luna | grok-4.7", "favorites, then a recent not already there")
    features.favorite_models = { { provider = "openai", model = "gpt-6-sol" } }
    features.run_recent_models = nil
    b = RunOptions.buttons(RunOptions.list(features), { id = "xray", cache_as_xray = true }, state())
    TestRunner:assertEqual(labels(b), "gpt-6-sol | claude-haiku-4-5", "Fast fills the free spot")
end)

TestRunner:test("the Send list: models and Without reasoning, no Quick or web", function()
    local b = RunOptions.buttons(RunOptions.list({}, { send = true }), PROSE, state())
    TestRunner:assertEqual(labels(b), "claude-haiku-4-5 | Without reasoning", "send")
end)

TestRunner:test("toggledFavorites adds at the end and removes; favoriteMark marks with a heart", function()
    local l, on = RunOptions.toggledFavorites({}, "openai", "a")
    TestRunner:assertTrue(on, "added")
    l = RunOptions.toggledFavorites(l, "openai", "b")
    TestRunner:assertEqual(l[1].model .. l[2].model, "ab", "added at the end")
    l, on = RunOptions.toggledFavorites(l, "openai", "a")
    TestRunner:assertFalse(on, "removed")
    TestRunner:assertEqual(#l, 1, "one left")
    local f = { favorite_models = l }
    TestRunner:assertEqual(RunOptions.favoriteMark(f, "openai", "b"), "\u{2665} ", "heart")
    TestRunner:assertEqual(RunOptions.favoriteMark(f, "openai", "a"), "", "no mark")
    TestRunner:assertEqual(RunOptions.favoriteMark(f, "anthropic", "b"), "", "same id, other provider")
end)

TestRunner:test("toggleFavorite saves the list both ways", function()
    local saved = 0
    local features = {}
    local plugin = { settings = {
        readSetting = function(_self, key) if key == "features" then return features end end,
        saveSetting = function(_self, key, value) if key == "features" then features = value; saved = saved + 1 end end,
        flush = function() end,
    } }
    TestRunner:assertTrue(RunOptions.toggleFavorite(plugin, "openai", "gpt-6-luna"), "on")
    TestRunner:assertTrue(RunOptions.isFavorite(features, "openai", "gpt-6-luna"), "saved on")
    TestRunner:assertFalse(RunOptions.toggleFavorite(plugin, "openai", "gpt-6-luna"), "off")
    TestRunner:assertFalse(RunOptions.isFavorite(features, "openai", "gpt-6-luna"), "saved off")
    TestRunner:assertEqual(saved, 2, "two writes")
end)

-- ---------------------------------------------------------------- live state

-- stateFor runs inside the hold menu's pcall: a wrong call there would only
-- hide the buttons, so drive it against the real resolvers here.
local function fakePlugin(features)
    return {
        settings = { readSetting = function(_self, key) if key == "features" then return features end end },
        getCurrentProvider = function() return features.provider end,
        getCurrentModel = function() return features.model end,
        hasAnyRealApiKey = function() return true end,
        isProviderConfigured = function(_self, p) return p == features.provider end,
    }
end

TestRunner:test("stateFor: live state for an unpinned prose action yields tier buttons on the active provider", function()
    local ModelLists = require("koassistant.request.model_lists")
    local fast = ModelLists.resolveTierModel("anthropic", "fast")
    TestRunner:assertTrue(fast ~= nil, "anthropic has a fast tier")
    local plugin = fakePlugin({ provider = "anthropic", model = ModelLists.anthropic[1] })
    local st = RunOptions.stateFor(plugin, PROSE, { surface = "highlight" })
    TestRunner:assertEqual(st.base.provider, "anthropic", "base provider")
    local b = RunOptions.buttons(RunOptions.list({}), PROSE, st)
    local found = false
    for _idx, x in ipairs(b) do
        if x.variant.model == fast then found = true end
    end
    TestRunner:assertTrue(found or ModelLists.anthropic[1] == fast, "Fast button targets the fast tier")
end)

TestRunner:test("stateFor: Without book information is offered for a one-request result, never for the X-Ray", function()
    -- an X-Ray is built and continued by many requests (a chain of checkpoints
    -- drops a run option, the steps built while reading and every later update
    -- never had it): the choice could hold for the first request at most
    local plugin = fakePlugin({ provider = "anthropic", model = "claude-sonnet-5" })
    plugin._openBookDS = function() return { readSetting = function() return nil end } end
    local Actions = require("koassistant.prompts.actions")
    local summary = Actions.getById("summarize_full_document")
    local xray = Actions.getById("xray")
    TestRunner:assertTrue(summary ~= nil and xray ~= nil, "both built-ins exist")
    TestRunner:assertFalse(RunOptions.spansRequests(summary), "a summary is one request")
    TestRunner:assertTrue(RunOptions.spansRequests(xray), "an X-Ray is many")
    local st = RunOptions.stateFor(plugin, summary, { surface = "panel" })
    TestRunner:assertTrue(st.book_info.applies, "the summary's hold menu offers the choice")
    st = RunOptions.stateFor(plugin, xray, { surface = "panel" })
    TestRunner:assertFalse(st.book_info.applies, "the X-Ray's does not")
    local b = RunOptions.buttons(RunOptions.list({}), xray, st)
    for _idx, x in ipairs(b) do
        TestRunner:assertEqual(x.variant.book_info, nil, "no book info button: " .. tostring(x.label))
    end
    -- the reason, kept true: a chain's steps do not take the run option
    local f = assert(io.open(assert(package.searchpath("main", package.path)), "r"))
    local main_src = f:read("*a")
    f:close()
    TestRunner:assertTrue(main_src:find("run_variant = one_shot and build_opts and build_opts.run_variant or nil", 1, true) ~= nil,
        "a checkpoint chain still drops the run option (when it carries one, this rule can go)")
end)

TestRunner:test("stateFor: a pinned action's base is its pin; the input dialog's chips are the session", function()
    local plugin = fakePlugin({ provider = "anthropic", model = "claude-sonnet-5" })
    local st = RunOptions.stateFor(plugin, { id = "x", provider = "openai", model = "gpt-5.5" },
        { surface = "input", session = { quick = false, web = true } })
    TestRunner:assertEqual(st.base.provider, "openai", "pin provider")
    TestRunner:assertEqual(st.base.model, "gpt-5.5", "pin model")
    TestRunner:assertEqual(st.tier_base, "openai", "tiers resolve on the pin's provider")
    TestRunner:assertTrue(st.web.on, "session web chip")
end)

TestRunner:test("stateFor: web search once, whatever an action does about it by itself; an Always takes no word (B1198)", function()
    local function web(action, over, opts)
        local features = require("plain_words")({ provider = "anthropic", model = "claude-sonnet-5" })
        for k, v in pairs(over or {}) do features[k] = v end
        local st = RunOptions.stateFor(fakePlugin(features), action, opts or { surface = "highlight" })
        local names = {}
        for _idx, b in ipairs(RunOptions.buttons({ { web = true }, { web = false } }, action, st)) do names[#names + 1] = b.label end
        return (st.web.pinned and "always" or st.web.never and "never" or "follows") .. ": " .. table.concat(names, ", ")
    end
    local ON = { enable_web_search = true }
    local function act(value) return { id = "x", context = "highlight", enable_web_search = value } end
    TestRunner:assertEqual(web(act(nil)), "follows: With Web Search")
    TestRunner:assertEqual(web(act(nil), ON), "follows: Without Web Search")
    TestRunner:assertEqual(web(act(false)), "never: With Web Search")
    TestRunner:assertEqual(web(act(false), ON), "never: With Web Search", "the setting is on and it does not search: once it may")
    TestRunner:assertEqual(web(act("automatic"), ON), "never: With Web Search")
    TestRunner:assertEqual(web(act(true)), "always: ")
    TestRunner:assertEqual(web(act(true), ON), "always: ")
    TestRunner:assertEqual(web(act(false), { provider = "ollama", model = "llama3.2" }), "never: ", "a model that cannot")
    -- one that keeps its result is built as it says, and Google searches nothing
    TestRunner:assertEqual(web({ id = "s", context = "book", use_response_caching = true, enable_web_search = false }), "never: ")
    local translate = require("koassistant.prompts.actions").getById("translate")
    TestRunner:assertEqual(web(translate), "never: With Web Search")
    TestRunner:assertEqual(web(translate, { translate_engine = "machine" }), "never: ")
    TestRunner:assertEqual(web({ id = "t", context = "highlight", passage_as_text = true, enable_web_search = false }), "never: ",
        "the answer is the passage itself")
    -- an Automatic from the source the reader keeps for it: without the book's text it follows
    local source = { id = "explain_in_context", context = "highlight", enable_web_search = "automatic", use_book_text = true,
        source_selection = true }
    TestRunner:assertEqual(web(source, { enable_web_search = true, action_sources = { explain_in_context = "ai_knowledge" } }),
        "follows: Without Web Search")
    TestRunner:assertEqual(web(source, { enable_web_search = true, action_sources = { explain_in_context = "smart_retrieval" } }),
        "never: With Web Search")
end)

TestRunner:test("stateFor: a chat's own model is the base for a reply's Send; tiers resolve on its provider", function()
    local plugin = fakePlugin({ provider = "anthropic", model = "claude-sonnet-5" })
    local st = RunOptions.stateFor(plugin, { id = "send", accept_quick_answer = true },
        { base = { provider = "openai", model = "gpt-6-luna" }, session = { quick = false } })
    TestRunner:assertEqual(st.base.provider .. "/" .. st.base.model, "openai/gpt-6-luna", "chat model")
    TestRunner:assertEqual(st.tier_base, "openai", "tier base")
end)

-- On a picture of the page (B085) the menu offers no model that reads none, and
-- Translate no Google: a picture is a model's to read.
TestRunner:test("stateFor on a picture: models that read none and the engine of Translate are left out", function()
    local ModelConstraints = require("koassistant.request.model_constraints")
    local ModelLists = require("koassistant.request.model_lists")
    local blind = ModelLists.zai[1]
    TestRunner:assertEqual(ModelConstraints.readsPictures("zai", blind), false, "the example reads none")
    local sees = ModelLists.anthropic[1]
    TestRunner:assertEqual(ModelConstraints.readsPictures("anthropic", sees), true, "and this one does")
    local plugin = fakePlugin({ provider = "openai", model = ModelLists.openai[1] })
    plugin.isProviderConfigured = function() return true end
    local list = {
        { provider = "zai", model = blind }, { provider = "anthropic", model = sees },
        { provider = "custom_mine", model = "nobody-knows" },
    }
    local function offered(picture)
        local st = RunOptions.stateFor(plugin, PROSE, { surface = "highlight", picture = picture })
        local names = {}
        for _idx, x in ipairs(RunOptions.buttons(list, PROSE, st)) do names[#names + 1] = x.variant.model end
        return table.concat(names, " ")
    end
    TestRunner:assertEqual(offered(nil), blind .. " " .. sees .. " nobody-knows", "on a selection all of them")
    TestRunner:assertEqual(offered(true), sees .. " nobody-knows",
        "on a picture all but the one known to read none (a model nobody knows is the reader's to try)")
    -- who translates
    local translate = require("koassistant.prompts.actions").getById("translate")
    TestRunner:assertTrue(RunOptions.stateFor(plugin, translate, { surface = "highlight" }).engine.applies,
        "a selection: Google or the AI")
    TestRunner:assertFalse(RunOptions.stateFor(plugin, translate, { surface = "highlight", picture = true }).engine.applies,
        "a picture: the AI alone")
end)

-- The model kept for what is picked from a page (B1100): the hold menu on a pick
-- offers what a run there changes, so its buttons are judged against that one.
TestRunner:test("stateFor on something picked from a page: the model the reader keeps for those is the one in use", function()
    local plugin = fakePlugin({ provider = "deepseek", model = "deepseek-v4-pro",
        picture_model = { provider = "anthropic", model = "claude-haiku-5-5" } })
    local function base(action, opts)
        local st = RunOptions.stateFor(plugin, action, opts)
        return st.base.provider .. "/" .. tostring(st.base.model)
    end
    local PIC = { surface = "highlight", picture = true }
    TestRunner:assertEqual(base(PROSE, PIC), "anthropic/claude-haiku-5-5")
    TestRunner:assertEqual(base(PROSE, { surface = "highlight" }), "deepseek/deepseek-v4-pro", "on words the reader's model")
    TestRunner:assertEqual(base({ id = "x", context = "highlight", provider = "gemini", model = "gemini-3.8-flash" }, PIC),
        "gemini/gemini-3.8-flash", "an action with a model of its own that reads pictures")
    -- a Send names its own: the picture may be one attached to a chat, which is that
    -- chat's model's to read
    TestRunner:assertEqual(base({ id = "send" }, { send = true, picture = true }), "deepseek/deepseek-v4-pro")
    TestRunner:assertEqual(base({ id = "send" }, { send = true, picture = true,
        base = { provider = "anthropic", model = "claude-haiku-5-5" } }), "anthropic/claude-haiku-5-5")
end)

-- "With domain: …" (B1077): the domain in effect once, for an action that leaves it
-- out or has another of its own; and what is on, whatever the action takes of it.
local MINE = { id = "mine", name = "Mine", context = "The reader's field is law." }
local function withDomain(over)
    local features = { provider = "anthropic", model = "claude-sonnet-5", selected_domain = "mine",
        custom_domains = { MINE } }
    for k, v in pairs(over or {}) do features[k] = v end
    return features
end

TestRunner:test("stateFor: With domain for an action that leaves it out or has another", function()
    local function applies(action, over, opts)
        return RunOptions.stateFor(fakePlugin(withDomain(over)), action, opts or { surface = "highlight" }).domain.applies
    end
    local LEFT_OUT = { id = "x", context = "highlight", skip_domain = true }
    TestRunner:assertTrue(applies(LEFT_OUT), "it leaves the domain out")
    TestRunner:assertEqual(RunOptions.stateFor(fakePlugin(withDomain()), LEFT_OUT, { surface = "highlight" }).domain.name, "Mine",
        "by its name, for the button and for what the action does not use")
    TestRunner:assertTrue(applies({ id = "x", context = "highlight", domain = "synthesis" }), "it has another of its own")
    TestRunner:assertFalse(applies({ id = "x", context = "highlight", domain = "mine" }), "its own is the reader's")
    TestRunner:assertFalse(applies({ id = "x", context = "highlight" }), "it takes it anyway")
    TestRunner:assertFalse(applies(LEFT_OUT, { selected_domain = false }), "no domain is on")
    TestRunner:assertFalse(applies(LEFT_OUT, { custom_domains = {} }), "one that was deleted")
    TestRunner:assertFalse(applies({ id = "x", context = "highlight", skip_domain = true, passage_as_text = true }),
        "the answer is the passage itself")
    -- (what Google translates goes out with nothing; the AI's Translate takes it)
    local translate = require("koassistant.prompts.actions").getById("translate")
    TestRunner:assertTrue(applies(translate), "Translate with the AI")
    TestRunner:assertFalse(applies(translate, { translate_engine = "machine" }), "with Google")
    -- Quick that leaves the domain out leaves none to run with
    local quick = { surface = "highlight", session = { quick = true } }
    TestRunner:assertTrue(applies({ id = "x", context = "highlight", skip_domain = true, accept_quick_answer = true }, nil, quick))
    TestRunner:assertFalse(applies({ id = "x", context = "highlight", skip_domain = true, accept_quick_answer = true },
        { quick_preset_skip_domain = true }, quick))
    -- the book's own domain, for an action about it; none of it for one about nothing
    local plugin = fakePlugin(withDomain({ selected_domain = false }))
    plugin._openBookDS = function()
        return { readSetting = function(_self, key) if key == "koassistant_book_domain" then return "mine" end end }
    end
    TestRunner:assertTrue(RunOptions.stateFor(plugin, LEFT_OUT, { surface = "highlight" }).domain.applies, "the book's")
    TestRunner:assertFalse(RunOptions.stateFor(plugin, { id = "x", context = "general", skip_domain = true },
        { surface = "input", ctx = "general" }).domain.applies, "a general chat's action is about no book")
end)

TestRunner:test("stateFor: what the reader has on, whether the action takes it or not", function()
    local function standing(action, over, session)
        local on = RunOptions.stateFor(fakePlugin(withDomain(over)), action,
            { surface = "input", ctx = "highlight", session = session }).standing
        return tostring(on.domain) .. " " .. tostring(on.web) .. " " .. tostring(on.quick)
    end
    local NONE = { id = "x", context = "highlight", skip_domain = true, enable_web_search = false }
    TestRunner:assertEqual(standing(NONE), "mine nil nil")
    TestRunner:assertEqual(standing(NONE, { enable_web_search = true }), "mine true nil", "though it never searches")
    TestRunner:assertEqual(standing(NONE, nil, { quick = true, web = true }), "mine true true", "the window's buttons")
    TestRunner:assertEqual(standing(NONE, { enable_web_search = true }, { quick = false, web = false }), "mine nil nil")
    TestRunner:assertEqual(standing(NONE, { selected_domain = false }), "nil nil nil")
    -- a model that cannot search has no Web Search to leave out
    TestRunner:assertFalse(require("koassistant.request.model_constraints").supportsWebSearch("ollama", "llama3.2"))
    TestRunner:assertEqual(standing(NONE, { provider = "ollama", model = "llama3.2", enable_web_search = true }), "mine nil nil")
end)

-- ---------------------------------------------------------------- stash

-- createTempConfig's copy: two levels deep, nested per-provider tables shared
local function copy2(src)
    local t = {}
    for k, v in pairs(src) do
        if type(v) ~= "table" then
            t[k] = v
        else
            t[k] = {}
            for k2, v2 in pairs(v) do t[k][k2] = v2 end
        end
    end
    return t
end

TestRunner:test("B295: a pinned action's model does not ride into the next action", function()
    local viewer = {
        provider = "openai", model = "gpt-pin",
        provider_settings = { openai = { model = "gpt-pin" }, anthropic = { model = "claude-sonnet-5" } },
        features = {
            _model_stash = { orig = { provider = "anthropic", model = "claude-sonnet-5" }, ps = { openai = false } },
            _quick_reply_orig = { provider = "openai" },
            _before_quick = { web = true },
            _run_model = { provider = "openai", model = "gpt-pin" },
            _run_reasoning = "off",
        },
    }
    local inherited_stash = viewer.features._model_stash
    local temp = copy2(viewer)
    RunOptions.beginDispatch(temp, viewer, { id = "dictionary" })
    TestRunner:assertEqual(temp.provider, "anthropic", "provider restored")
    TestRunner:assertEqual(temp.model, "claude-sonnet-5", "model restored")
    TestRunner:assertEqual(temp.provider_settings.openai.model, nil, "pin bucket restored")
    TestRunner:assertEqual(viewer.provider_settings.openai.model, "gpt-pin", "source untouched")
    TestRunner:assertTrue(temp.features._model_stash ~= inherited_stash, "fresh stash")
    TestRunner:assertEqual(inherited_stash.ps.openai, false, "inherited stash not mutated")
    TestRunner:assertEqual(temp.features._model_stash.orig.provider, "anthropic", "new orig")
    TestRunner:assertEqual(temp.features._quick_reply_orig, nil, "old reply baseline dropped")
    TestRunner:assertEqual(temp.features._before_quick, nil, "and what Quick had turned off in that chat")
    TestRunner:assertEqual(temp.features._run_model, nil, "old run model dropped")
    TestRunner:assertEqual(temp.features._run_reasoning, nil, "old run reasoning dropped")
end)

TestRunner:test("no inherited stash: createTempConfig's pin write is undone for the caller to re-apply", function()
    local source = {
        provider = "anthropic", model = "claude-sonnet-5",
        provider_settings = { anthropic = { model = "claude-sonnet-5" } },
        features = {},
    }
    local temp = copy2(source)
    temp.provider = "openai"                                -- createTempConfig's pin
    temp.provider_settings.openai = { model = "gpt-pin" }
    RunOptions.beginDispatch(temp, source, { id = "x", provider = "openai", model = "gpt-pin" })
    TestRunner:assertEqual(temp.provider, "anthropic", "provider back to the source")
    TestRunner:assertEqual(temp.provider_settings.openai, nil, "pin bucket back to the source")
    TestRunner:assertEqual(temp.features._model_stash.orig.model, "claude-sonnet-5", "orig recorded")
end)

TestRunner:test("stashBucket keeps the first value of a dispatch", function()
    local cfg = { provider_settings = { anthropic = { model = "a1" } }, features = {} }
    RunOptions.beginDispatch(cfg, { provider_settings = cfg.provider_settings }, nil)
    RunOptions.stashBucket(cfg, "anthropic")
    cfg.provider_settings.anthropic = { model = "a2" }
    RunOptions.stashBucket(cfg, "anthropic")
    RunOptions.stashBucket(cfg, "gemini")
    TestRunner:assertEqual(cfg.features._model_stash.ps.anthropic, "a1", "first value")
    TestRunner:assertEqual(cfg.features._model_stash.ps.gemini, false, "absent bucket = false")
end)

TestRunner:test("a tier hint's model is undone at the next dispatch (the old tier stash's job)", function()
    local base = {
        provider = "anthropic", model = "claude-sonnet-5",
        provider_settings = { anthropic = { model = "claude-sonnet-5" } },
        features = {},
    }
    -- Dispatch 1 (quick_define: fast tier)
    local d1 = copy2(base)
    RunOptions.beginDispatch(d1, base, { id = "quick_define" })
    RunOptions.stashBucket(d1, "anthropic")
    d1.model = "claude-haiku-4-5"
    d1.provider_settings.anthropic = { model = "claude-haiku-4-5" }
    -- Dispatch 2 from the viewer's config (action swap to an unhinted action)
    local d2 = copy2(d1)
    RunOptions.beginDispatch(d2, d1, { id = "dictionary" })
    TestRunner:assertEqual(d2.model, "claude-sonnet-5", "model restored")
    TestRunner:assertEqual(d2.provider_settings.anthropic.model, "claude-sonnet-5", "bucket restored")
end)

-- ---------------------------------------------------------------- trust gate + saved state

local Dialogs = require("koassistant.ui.dialogs")

TestRunner:test("trust gate: a run option's picked model beats the action's pin", function()
    local p = Dialogs.effectiveDispatchProvider(
        { _run_variant = { provider = "openai", model = "gpt-5.5" } },
        { id = "translate", provider = "deepseek" }, "deepseek")
    TestRunner:assertEqual(p, "openai", "run option provider")
end)

TestRunner:test("trust gate: a run option's Quick part replaces the chip, accept-gated, never on artifacts", function()
    local preset = { quick_preset_model_mode = "model", quick_preset_provider = "gemini",
        quick_preset_model = "gemini-fast" }
    local f = { _run_variant = { quick = false }, _quick_answer_active = true }
    for k, v in pairs(preset) do f[k] = v end
    TestRunner:assertEqual(Dialogs.effectiveDispatchProvider(f, { accept_quick_answer = true }, "anthropic"),
        "anthropic", "Without Quick suppresses the preset model")
    f = { _run_variant = { quick = true } }
    for k, v in pairs(preset) do f[k] = v end
    TestRunner:assertEqual(Dialogs.effectiveDispatchProvider(f, { accept_quick_answer = true }, "anthropic"),
        "gemini", "Quick answer applies the preset model")
    TestRunner:assertEqual(Dialogs.effectiveDispatchProvider(f,
        { accept_quick_answer = true, use_response_caching = true }, "anthropic"),
        "anthropic", "artifact action ignores the Quick part")
end)

-- ---------------------------------------------------------------- the bake

local function bake(features, action, provider, model)
    local cfg = {
        provider = provider or "anthropic", model = model or "claude-sonnet-5",
        provider_settings = {}, features = features,
    }
    local trust = Dialogs.effectiveDispatchProvider(features, action, cfg.provider)
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
    return cfg, trust
end

TestRunner:test("bake: a picked model beats the action's pin, and the trust gate agrees", function()
    local f = { _run_variant = { provider = "openai", model = "gpt-5.5" } }
    local cfg, trust = bake(f, { id = "translate", provider = "deepseek" }, "deepseek", nil)
    TestRunner:assertEqual(cfg.provider, "openai", "provider")
    TestRunner:assertEqual(cfg.model, "gpt-5.5", "model")
    TestRunner:assertEqual(trust, cfg.provider, "trust gate = dispatch")
    TestRunner:assertEqual(f._run_variant, nil, "consumed")
    TestRunner:assertEqual(f._run_model.provider, "openai", "recorded for the saved chat")
end)

TestRunner:test("bake: the model kept for what is picked from a page does the run, and stays its chat's (B1100)", function()
    local kept = { provider = "openai", model = "gpt-5.5" }
    local f = { picture_model = kept, _picture = { label = "Image: a word", record = { id = "x" } } }
    local cfg, trust = bake(f, { id = "translate", model_tier = "fast" }, "anthropic", "claude-sonnet-5")
    TestRunner:assertEqual(cfg.provider .. "/" .. cfg.model, "openai/gpt-5.5")
    TestRunner:assertEqual(trust, "openai", "trust gate = dispatch")
    TestRunner:assertEqual(f._run_model.provider .. "/" .. f._run_model.model, "openai/gpt-5.5",
        "recorded: its replies and the saved chat stay on it")
    TestRunner:assertTrue(f._run_model ~= kept, "a copy, never the setting's own table")
    -- a chat whose model was picked for it stays on that one, whatever is kept
    f = { picture_model = kept, _picture = { label = "Image: a word", record = { id = "x" } },
        _model_override_active = { provider = "gemini", model = "gemini-3.8-flash" } }
    cfg = bake(f, { id = "explain" }, "anthropic", "claude-sonnet-5")
    TestRunner:assertEqual(cfg.provider .. "/" .. cfg.model, "gemini/gemini-3.8-flash")
    TestRunner:assertEqual(f._run_model, nil)
end)

TestRunner:test("bake: the trust gate matches the dispatch provider for Quick parts", function()
    local preset = { quick_preset_model_mode = "model", quick_preset_provider = "gemini",
        quick_preset_model = "gemini-fast" }
    local cases = {
        { f = { _run_variant = { quick = true } }, a = { id = "explain", accept_quick_answer = true } },
        { f = { _run_variant = { quick = false }, _quick_answer_active = true },
          a = { id = "explain", accept_quick_answer = true } },
        { f = { _run_variant = { quick = true } }, a = { id = "summary", use_response_caching = true } },
        { f = { _run_variant = { quick = true, provider = "openai", model = "gpt-5.5" } },
          a = { id = "explain", accept_quick_answer = true } },
    }
    for i, c in ipairs(cases) do
        for k, v in pairs(preset) do c.f[k] = v end
        local cfg, trust = bake(c.f, c.a)
        TestRunner:assertEqual(trust, cfg.provider, "case " .. i)
    end
end)

TestRunner:test("bake: a web pick holds under Quick and marks the facet touched", function()
    local f = { _run_variant = { web = true }, _quick_answer_active = true }
    local cfg = bake(f, { id = "explain", accept_quick_answer = true })
    TestRunner:assertEqual(cfg.enable_web_search, true, "web stays on")
    TestRunner:assertEqual(f._session_web_touched, true, "replies keep it")
end)

-- The domain's own way: the dispatch looks it up (its lines, cut from dialogs.lua and
-- run), the bake builds with what it hands on.
local function domainOf(features, action)
    local fh = assert(io.open(assert(package.searchpath("koassistant.ui.dialogs", package.path)), "r"))
    local src = fh:read("*a")
    fh:close()
    local from = assert(src:find("    local domain_context = nil\n    local skip_domain = prompt and prompt.skip_domain\n", 1, true))
    local last = "            domain_context = domain.context\n        end\n    end\n"
    local _start, to = assert(src:find(last, from, true))
    return assert(load("local prompt, temp_config, config, per_book_ds = ...\n" .. src:sub(from, to)
        .. "return domain_context"))(action, { features = features }, { features = features }, nil)
end

TestRunner:test("With domain: the reader's own goes out, whatever the action says of its domain", function()
    local LEFT_OUT = { id = "x", context = "highlight", skip_domain = true }
    local OWN = { id = "x", context = "highlight", domain = "synthesis" }
    local picked = withDomain({ _run_variant = { domain = true } })
    TestRunner:assertEqual(domainOf(withDomain(), LEFT_OUT), nil, "a tap leaves it out")
    TestRunner:assertEqual(domainOf(picked, LEFT_OUT), MINE.context)
    TestRunner:assertTrue(domainOf(withDomain(), OWN) ~= MINE.context, "a tap takes the action's own")
    TestRunner:assertEqual(domainOf(picked, OWN), MINE.context)
    TestRunner:assertEqual(domainOf(picked, { id = "summary", skip_domain = true, use_response_caching = true }), nil,
        "an artifact is built as its action says")
    -- Quick that leaves the domain out of what it answers leaves this one in: it was asked for
    local function system(features, action)
        local cfg = { provider = "anthropic", model = "claude-sonnet-5", provider_settings = {}, features = features }
        Dialogs._buildUnifiedRequestConfig(cfg, domainOf(features, action), action, nil)
        return cfg.system.text or ""
    end
    local quick = { _quick_answer_active = true, quick_preset_skip_domain = true }
    local TAKES = { id = "explain", context = "highlight", skip_domain = true, accept_quick_answer = true }
    TestRunner:assertTrue(system(withDomain(quick), { id = "explain", accept_quick_answer = true }):find(MINE.context, 1, true) == nil,
        "Quick leaves it out")
    quick._run_variant = { domain = true }
    TestRunner:assertTrue(system(withDomain(quick), TAKES):find(MINE.context, 1, true) ~= nil, "asked for: it is in")
end)

TestRunner:test("the book's Background goes by the action's own word, not by its domain; With domain brings the domain alone (B1181)", function()
    -- (the copy the builder has: a test before this one may have loaded another)
    local SafeDocSettings
    for i = 1, 60 do
        local name, value = debug.getupvalue(Dialogs._buildUnifiedRequestConfig, i)
        if name == "SafeDocSettings" then SafeDocSettings = value end
    end
    local resolve = SafeDocSettings.resolve
    SafeDocSettings.resolve = function()
        return { readSetting = function(_self, key)
            if key == "koassistant_book_background" then return "I read it for the trade routes." end
        end }
    end
    local function has(action, variant)
        local features = withDomain({ book_metadata = { file = "/books/a.epub" }, _run_variant = variant })
        local cfg = { provider = "anthropic", model = "claude-sonnet-5", provider_settings = {}, features = features }
        Dialogs._buildUnifiedRequestConfig(cfg, domainOf(features, action), action, nil)
        return (cfg.system.text or ""):find("trade routes", 1, true) ~= nil
    end
    local ok, err = pcall(function()
        TestRunner:assertTrue(has({ id = "x", context = "book" }), "an action that takes the domain")
        TestRunner:assertTrue(has({ id = "x", context = "book", skip_domain = true }), "and one that takes none")
        local LEFT_OUT = { id = "x", context = "book", skip_domain = true, skip_background = true }
        TestRunner:assertFalse(has(LEFT_OUT), "one that leaves the note out")
        TestRunner:assertFalse(has(LEFT_OUT, { domain = true }), "the domain was asked for, not the note")
    end)
    SafeDocSettings.resolve = resolve
    if not ok then error(err, 0) end
end)

TestRunner:test("bake: an artifact action takes the model only", function()
    local f = { _run_variant = { provider = "openai", model = "gpt-5.5", quick = true, web = true, reasoning = "on" } }
    local cfg = bake(f, { id = "summary", use_response_caching = true })
    TestRunner:assertEqual(cfg.provider, "openai", "model applies")
    TestRunner:assertEqual(f._session_quick_answer, nil, "no Quick")
    TestRunner:assertEqual(f._run_reasoning, nil, "no reasoning")
    TestRunner:assertFalse(cfg.enable_web_search == true, "no web")
end)

TestRunner:test("bake: an action's own reasoning wins over the run option's", function()
    local f = { _run_variant = { reasoning = "on" } }
    local cfg = bake(f, { id = "eli5", reasoning_config = "off" }, "anthropic", "claude-sonnet-5")
    TestRunner:assertEqual(cfg.api_params._reasoning.mode, "off", "action's off stands")
    TestRunner:assertEqual(f._run_reasoning, nil, "not recorded for the chat")
end)

TestRunner:test("replies in a Quick chat stay on the run option's model", function()
    local f = { _session_quick_answer = true, quick_preset_model_mode = "model",
        quick_preset_provider = "gemini", quick_preset_model = "gemini-fast",
        _run_model = { provider = "openai", model = "gpt-5.5" }, _run_reasoning = "on" }
    local cfg = { provider = "openai", model = "gpt-5.5", provider_settings = {},
        api_params = {}, features = f }
    Dialogs.applyQuickReplyOverrides(cfg, nil)
    TestRunner:assertEqual(cfg.provider, "openai", "not the preset's provider")
    TestRunner:assertEqual(cfg.model, "gpt-5.5", "not the preset's model")
end)

-- ---------------------------------------------------------------- attachments

TestRunner:test("attachments: a notebook reaches only a provider allowed to have it", function()
    local A = require("koassistant.request.attachments")
    local saved = A.notebookOverrideFor
    local override = nil
    A.notebookOverrideFor = function() return override end
    local ok, err = pcall(function()
        local list = { { type = "notebook", path = "/b.epub" }, { type = "note", text = "x" } }
        local f = { enable_notebook_sharing = false, trusted_providers = { "ollama" } }
        local out = A.forProvider(list, f, "openai")
        TestRunner:assertEqual(#out, 1, "notebook left out for an untrusted provider")
        TestRunner:assertEqual(out[1].type, "note", "the rest stays")
        TestRunner:assertEqual(#A.forProvider(list, f, "ollama"), 2, "trusted keeps it")
        override = false
        TestRunner:assertEqual(#A.forProvider(list, f, "ollama"), 1, "the book's deny beats trusted")
        override = true
        TestRunner:assertEqual(#A.forProvider(list, f, "openai"), 2, "the book's allow")
    end)
    A.notebookOverrideFor = saved
    if not ok then error(err, 0) end
end)

TestRunner:test("saved chat state keeps a run option's model and reasoning; a chat pick wins", function()
    local CHM = require("koassistant.chat.chat_history_manager")
    local cs = CHM.captureControlState({ features = {
        _run_model = { provider = "openai", model = "gpt-5.5" }, _run_reasoning = "off" } })
    TestRunner:assertEqual(cs.model.provider, "openai", "model")
    TestRunner:assertEqual(cs.reasoning.force, "off", "reasoning")
    cs = CHM.captureControlState({ features = {
        _run_model = { provider = "openai", model = "gpt-5.5" },
        _session_model = { provider = "anthropic", model = "claude-opus-5-5" } } })
    TestRunner:assertEqual(cs.model.provider, "anthropic", "a later chat pick wins")
end)

TestRunner:test("namesBook: the book-info run option is offered only where the book's name goes", function()
    local NB = RunOptions.namesBook
    TestRunner:assertEqual(NB({ context = "highlight", include_book_context = false,
        prompt = "Translate: {highlighted_text}" }), false, "Translate never names the book")
    TestRunner:assertEqual(NB({ context = "highlight", prompt = "Define: {highlighted_text}" }),
        false, "a highlight action without the flag or a placeholder")
    TestRunner:assertEqual(NB({ context = "highlight", include_book_context = true,
        prompt = "Explain: {highlighted_text}" }), true, "include_book_context")
    TestRunner:assertEqual(NB({ context = "highlight", prompt = "In \"{title}\": {highlighted_text}" }),
        true, "a title placeholder")
    TestRunner:assertEqual(NB({ context = "highlight", prompt = "{highlighted_text}{author_clause}" }),
        true, "an author placeholder")
    TestRunner:assertEqual(NB({ context = "book", prompt = "Summarize." }), true, "a book action")
    TestRunner:assertEqual(NB({ context = "both", prompt = "Connect: {highlighted_text}" }), true,
        "a highlight-and-book action")
    TestRunner:assertEqual(NB(nil), false, "no action")
end)

TestRunner:test("webSearchPreview: the message's web flag is what the bake decides (B588)", function()
    local function copy(t)
        local out = {}
        for k, v in pairs(t) do
            if type(v) == "table" then
                local c = {}
                for k2, v2 in pairs(v) do c[k2] = v2 end
                out[k] = c
            else
                out[k] = v
            end
        end
        return out
    end
    local function effective(cfg)
        if cfg.enable_web_search ~= nil then return cfg.enable_web_search == true end
        if cfg.features.enable_web_search ~= nil then return cfg.features.enable_web_search == true end
        return cfg.provider == "perplexity"
    end
    local quick_action = { id = "explain", accept_quick_answer = true }
    local plain, never = { id = "explain" }, { id = "explain", enable_web_search = false }
    local cases = {
        { "a run option's web off beats the global on", plain, { _run_variant = { web = false }, enable_web_search = true }, false },
        { "a run option's web on", plain, { _run_variant = { web = true } }, true },
        { "Quick turns web off for an action that takes the preset", quick_action, { _quick_answer_active = true, enable_web_search = true }, false },
        { "Quick leaves an action that does not take it alone", plain, { _quick_answer_active = true, enable_web_search = true }, true },
        { "the action's own pin beats Quick", { id = "x", accept_quick_answer = true, enable_web_search = true }, { _quick_answer_active = true }, true },
        { "a run option's web pick touched the facet: Quick stands down", quick_action, { _quick_answer_active = true, _run_variant = { web = true } }, true },
        { "the chat's toggle", plain, { _web_search_active = true }, true },
        { "the chat's toggle off beats the global on", plain, { _web_search_active = false, enable_web_search = true }, false },
        { "nothing set: the global default", plain, { enable_web_search = true }, true },
        { "nothing set, no global: off", plain, {}, false },
        { "a Never holds over the setting and the window's button", never, { enable_web_search = true, _web_search_active = true }, false },
        { "With Web Search takes it in for the one run", never, { _run_variant = { web = true } }, true },
        { "and holds under Quick", { id = "x", accept_quick_answer = true, enable_web_search = false },
            { _quick_answer_active = true, _run_variant = { web = true } }, true },
        { "an Always is one, whatever was picked for the run", { id = "x", enable_web_search = true }, { _run_variant = { web = false } }, true },
        { "Automatic is a never, but where the dispatch lifted it", { id = "x", enable_web_search = "automatic" }, { enable_web_search = true }, false },
        { "a result that is kept is made as its action says", { id = "s", use_response_caching = true, enable_web_search = false },
            { _run_variant = { web = true } }, false },
    }
    for _idx, c in ipairs(cases) do
        local label, action, features, want = c[1], c[2], c[3], c[4]
        local preview = Dialogs.webSearchPreview(action, copy(features), "anthropic")
        TestRunner:assertEqual(preview, want, label .. " (preview)")
        local cfg = bake(copy(features), action, "anthropic", nil)
        TestRunner:assertEqual(effective(cfg), want, label .. " (the bake)")
    end
    TestRunner:assertEqual(Dialogs.webSearchPreview(plain, {}, "perplexity"), true, "Perplexity searches by default")
    TestRunner:assertEqual(Dialogs.webSearchPreview(plain, { enable_web_search = false }, "perplexity"), false, "unless turned off")
end)

-- B798: with web search on, the prompt carried its web wording whatever the
-- request's model could do (the message's "search the web to verify", the
-- system text's "running a web search"). Both now hold only where the provider
-- and model the request is sent with can search; the setting itself is untouched.
local PROSE_NUDGE = require("koassistant.prompts.templates").WEB_SEARCH_PROSE_NUDGE

local function copyFeatures(t)
    local out = {}
    for k, v in pairs(t) do
        if type(v) == "table" then
            local c = {}
            for k2, v2 in pairs(v) do c[k2] = v2 end
            out[k] = c
        else
            out[k] = v
        end
    end
    return out
end

TestRunner:test("the web wording goes only to a provider and model that can search (B798)", function()
    local plain = { id = "wiki" }
    local on = { enable_web_search = true }
    local cases = {
        -- label, action, features, provider, model, wanted
        { "a provider with its own search", plain, on, "anthropic", "claude-sonnet-5", true },
        { "a provider without web search", plain, on, "mistral", "mistral-large-latest", false },
        { "another provider without web search", plain, on, "groq", "openai/gpt-oss-120b", false },
        { "DeepSeek's flash model", plain, on, "deepseek", "deepseek-flash", true },
        { "DeepSeek's default model (none named)", plain, on, "deepseek", nil, true },
        { "DeepSeek's pro model, which refuses the tool", plain, on, "deepseek", "deepseek-v4-pro", false },
        { "a Gemini model without grounding", plain, on, "gemini", "gemini-2.0-flash", false },
        { "an action that forces web on, on a provider without search",
            { id = "fact_check", enable_web_search = true }, {}, "mistral", "mistral-large-latest", false },
        { "the chat's Web chip on a model without search", plain, { _web_search_active = true },
            "deepseek", "deepseek-v4-pro", false },
        { "a run option's model that cannot search", plain,
            { enable_web_search = true, _run_variant = { provider = "deepseek", model = "deepseek-v4-pro" } },
            "anthropic", "claude-sonnet-5", false },
        { "a run option's model that can, from one that cannot", plain,
            { enable_web_search = true, _run_variant = { provider = "anthropic", model = "claude-sonnet-5" } },
            "deepseek", "deepseek-v4-pro", true },
        { "the chat's picked model that cannot search", plain,
            { enable_web_search = true, _model_override_active = { provider = "mistral", model = "mistral-large-latest" } },
            "anthropic", "claude-sonnet-5", false },
        { "web search off: nothing to gate", plain, {}, "anthropic", "claude-sonnet-5", false },
    }
    for _idx, c in ipairs(cases) do
        local label, action, features, provider, model, want = c[1], c[2], c[3], c[4], c[5], c[6]
        TestRunner:assertEqual(Dialogs.webSearchPreview(action, copyFeatures(features), provider, model), want,
            label .. " (the message's wording)")
        local cfg = { provider = provider, model = model, provider_settings = {}, features = copyFeatures(features) }
        Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
        local said = cfg.system and cfg.system.text and cfg.system.text:find(PROSE_NUDGE, 1, true) ~= nil
        TestRunner:assertEqual(said == true, want, label .. " (the system text's sentence)")
    end
    -- the reader's setting is not rewritten: the handler still reads it
    local cfg = { provider = "mistral", model = "mistral-large-latest", provider_settings = {},
        features = { enable_web_search = true } }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, plain, nil)
    TestRunner:assertEqual(cfg.features.enable_web_search, true, "the global setting stays as set")
    TestRunner:assertTrue(cfg.enable_web_search ~= false, "and the request's own flag is not forced off")
end)

TestRunner:test("dispatchTarget names the provider and model the bake sends to (B798)", function()
    local Gates = require("koassistant.request.privacy_gates")
    local MC = require("koassistant.request.model_constraints")
    local ML = require("koassistant.request.model_lists")
    local fast_provider, fast_model = ML.resolveTierTarget("anthropic", "fast")
    TestRunner:assertTrue(fast_model ~= nil and fast_provider == "anthropic",
        "the fixture: anthropic has a fast tier of its own")
    local preset = { quick_preset_model_mode = "model", quick_preset_provider = "gemini",
        quick_preset_model = "gemini-3.8-flash" }
    local KEPT = { provider = "anthropic", model = "claude-haiku-5-5" }
    local function PICKED(more)
        local f = more or {}
        f.picture_model, f._picture = KEPT, { label = "Image: a word on page 3", record = { id = "x" } }
        return f
    end
    local cases = {
        { "nothing picked", { id = "explain" }, {}, "anthropic", "claude-sonnet-5" },
        { "no model named: the provider's default", { id = "explain" }, {}, "deepseek", nil },
        { "a run option's model", { id = "explain" },
            { _run_variant = { provider = "openai", model = "gpt-5.5" } }, "anthropic", "claude-sonnet-5" },
        { "a run option's model beats the action's pin", { id = "translate", provider = "deepseek" },
            { _run_variant = { provider = "openai", model = "gpt-5.5" } }, "deepseek", nil },
        { "the action's own provider and model", { id = "x", provider = "deepseek", model = "deepseek-v4-pro" },
            {}, "deepseek", "deepseek-v4-pro" },
        { "the action's own provider, no model", { id = "x", provider = "deepseek" }, {}, "deepseek", nil },
        { "the action's own provider with a tier hint", { id = "x", provider = "anthropic", model_tier = "fast" },
            {}, "anthropic", nil },
        { "the chat's picked model", { id = "explain" },
            { _model_override_active = { provider = "openai", model = "gpt-5.5" } }, "anthropic", "claude-sonnet-5" },
        { "the chat's picked model does not move an action's own provider", { id = "x", provider = "deepseek" },
            { _model_override_active = { provider = "openai", model = "gpt-5.5" } }, "deepseek", nil },
        { "the Quick preset's model, for an action that takes Quick", { id = "explain", accept_quick_answer = true },
            { _quick_answer_active = true, quick_preset_model_mode = preset.quick_preset_model_mode,
              quick_preset_provider = preset.quick_preset_provider, quick_preset_model = preset.quick_preset_model },
            "anthropic", "claude-sonnet-5" },
        -- an action that saves a result never takes the preset, whatever its
        -- flag says (the bake refuses it): the gate must name the provider the
        -- request goes to, not the preset's (B970)
        { "the Quick preset is not taken by an action that saves a result",
            { id = "x", accept_quick_answer = true, use_response_caching = true },
            { _quick_answer_active = true, quick_preset_model_mode = preset.quick_preset_model_mode,
              quick_preset_provider = preset.quick_preset_provider, quick_preset_model = preset.quick_preset_model },
            "anthropic", "claude-sonnet-5" },
        { "nor from the chip's state", { id = "x", accept_quick_answer = true, update_prompt = "more" },
            { _session_quick_answer = true, quick_preset_model_mode = preset.quick_preset_model_mode,
              quick_preset_provider = preset.quick_preset_provider, quick_preset_model = preset.quick_preset_model },
            "anthropic", "claude-sonnet-5" },
        { "nor from a run option's Quick", { id = "x", accept_quick_answer = true, cache_as_summary = true },
            { _run_variant = { quick = true }, quick_preset_model_mode = preset.quick_preset_model_mode,
              quick_preset_provider = preset.quick_preset_provider, quick_preset_model = preset.quick_preset_model },
            "anthropic", "claude-sonnet-5" },
        { "a tier hint inside the provider", { id = "translate", model_tier = "fast" }, {}, "anthropic", "claude-sonnet-5" },
        { "a tier hint with tiers switched off", { id = "translate", model_tier = "fast" },
            { use_action_tiers = false }, "anthropic", "claude-sonnet-5" },
        { "a tier the provider has no model for", { id = "translate", model_tier = "ultrafast" }, {}, "deepseek", "deepseek-v4-pro" },
        -- the model kept for what is picked from a page (B1100): under a run
        -- option's and one picked for the chat, over everything else
        { "the kept model, on something picked from a page", { id = "explain" }, PICKED(), "deepseek", "deepseek-v4-pro" },
        { "the kept model says nothing of a run about words", { id = "explain" },
            { picture_model = KEPT }, "deepseek", "deepseek-v4-pro" },
        { "a typed question about a pick", nil, PICKED(), "deepseek", "deepseek-v4-pro" },
        { "a run option's model beats the kept one", { id = "explain" },
            PICKED{ _run_variant = { provider = "openai", model = "gpt-5.5" } }, "deepseek", "deepseek-v4-pro" },
        { "a run option without a model leaves it", { id = "explain", accept_quick_answer = true },
            PICKED{ _run_variant = { quick = true } }, "deepseek", "deepseek-v4-pro" },
        { "the chat's picked model beats the kept one", { id = "explain" },
            PICKED{ _model_override_active = { provider = "openai", model = "gpt-5.5" } }, "deepseek", "deepseek-v4-pro" },
        { "the kept model beats the Quick preset's", { id = "explain", accept_quick_answer = true },
            PICKED{ _quick_answer_active = true, quick_preset_model_mode = preset.quick_preset_model_mode,
              quick_preset_provider = preset.quick_preset_provider, quick_preset_model = preset.quick_preset_model },
            "deepseek", "deepseek-v4-pro" },
        { "and an action's tier hint", { id = "translate", model_tier = "fast" }, PICKED(), "openai", "gpt-5.5" },
        { "an action's own model that reads pictures keeps its action",
            { id = "x", provider = "gemini", model = "gemini-3.8-flash" }, PICKED(), "deepseek", "deepseek-v4-pro" },
        { "one that reads none does not", { id = "x", provider = "deepseek", model = "deepseek-v4-pro" },
            PICKED(), "openai", "gpt-5.5" },
    }
    for _idx, c in ipairs(cases) do
        local label, action, features, provider, model = c[1], c[2], c[3], c[4], c[5]
        local want_provider, want_model = Gates.dispatchTarget(copyFeatures(features), action, provider, model,
            Dialogs.resolveQuickPresetModel)
        local cfg = { provider = provider, model = model, provider_settings = {}, features = copyFeatures(features) }
        Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
        TestRunner:assertEqual(want_provider, cfg.provider, label .. ": the provider")
        TestRunner:assertEqual(
            MC.dispatchModel({ provider = want_provider, model = want_model, features = cfg.features }),
            MC.dispatchModel(cfg), label .. ": the model")
        TestRunner:assertEqual(Gates.dispatchProvider(copyFeatures(features), action, provider,
            Dialogs.resolveQuickPresetModel), want_provider, label .. ": dispatchProvider is its provider half")
    end
end)

TestRunner:test("the bake consumes the run option: a second bake on the same config needs it put back", function()
    -- launchArtifactChat bakes, asks the stamps' question, and bakes again on
    -- re-entry: the pick must be restored between, or the second bake runs
    -- on the main model with reasoning on
    local f = { is_book_context = true, _run_variant = { provider = "openai", model = "gpt-5.5", reasoning = "off" } }
    local cfg = { provider = "anthropic", provider_settings = {}, features = f }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, nil, nil)
    TestRunner:assertEqual(cfg.provider, "openai", "bake 1: the pick")
    TestRunner:assertEqual(f._run_variant, nil, "consumed")
    local d1 = cfg.api_params and cfg.api_params._reasoning
    TestRunner:assertEqual(d1 and d1.option, "low", "No reasoning = the lowest effort on a model that cannot turn it off (bake 1)")
    TestRunner:assertEqual(f._run_reasoning, "off", "the pick recorded for the window")
    -- without the pick put back the second bake sends nothing (the model's own default)
    Dialogs._buildUnifiedRequestConfig(cfg, nil, nil, nil)
    local d2 = cfg.api_params and cfg.api_params._reasoning
    TestRunner:assertEqual(d2 and d2.send_nothing, true, "bake 2 without the pick: the default")
    TestRunner:assertEqual(f._run_reasoning, nil)
    f._run_variant = { provider = "openai", model = "gpt-5.5", reasoning = "off" }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, nil, nil)
    local d3 = cfg.api_params and cfg.api_params._reasoning
    TestRunner:assertEqual(cfg.provider, "openai", "bake 3 with the pick put back")
    TestRunner:assertEqual(d3 and d3.option, "low", "the pick again")
    TestRunner:assertEqual(f._run_reasoning, "off")
end)

TestRunner:test("the preview reads the request's own config copy, not the consumed source (the sweep of 2026-11-06)", function()
    -- handlePredefinedPrompt consumes the run option and the chat's web toggle
    -- from the SOURCE config at its entry; the copy (temp_config) keeps them,
    -- so the message's flag must be read there or every pick reads as unset
    local f = assert(io.open("koassistant/ui/dialogs.lua"))
    local src = f:read("*a")
    f:close()
    TestRunner:assertTrue(src:find("message_data.web_search_active = webSearchPreview(prompt, temp_config.features,", 1, true) ~= nil,
        "the call site passes temp_config.features")
    TestRunner:assertTrue(src:find("webSearchPreview(prompt, config.features,", 1, true) == nil,
        "never the consumed source")
end)

return TestRunner:summary()
