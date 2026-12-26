--[[
Answer now (B547): the same request once more, to be answered at once.

Beside Stop, while a model thinks, searches the web or searches the text of a
book, stands a button that has the answer come without the rest of that. What
goes out then is a copy of the request (koassistant/request/answer_now.lua),
sent by the router itself, so that the chat, its settings and its next reply
stay as they were. This file checks:

- the request a tap sends, as every provider's real handler builds it from a
  chat baked for real: thinking off, or a model's lowest level
- where there is nothing to leave out, and so no button
- the web search, and the plugin's own words about searching, which go with it
- that the config and the messages it is handed stay as they are
- which answers have the button: the bake's mark, a chat's replies, the copy
  the send funnel hands on
- the mark a text search leaves for the answer after it, used up once
- the router: one more request, told to the window that waits, one answer for
  the caller; a refused setting and a Stop after it; the same with streaming
  off, where the answer comes in one piece

The two windows are checked in test_stream_ratelimit_marker.lua, what a tap
does to a text search in test_book_tool_runner.lua.

Run: lua tests/unit/test_answer_now.lua  (or lua tests/run_tests.lua --unit)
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
end
setupPaths()
require("mock_koreader")
-- (every file of the suite runs in one process: what this one loads goes at its
-- end, or a later file meets our modules on this file's stand-ins)
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
package.loaded["ui/widget/buttondialog"] = package.loaded["ui/widget/buttondialog"] or {}

local AnswerNow = require("koassistant.request.answer_now")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local Templates = require("koassistant.prompts.templates")
local Actions = require("koassistant.prompts.actions")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local TestRunner = require("test_runner"):new()

local dialogs_ok, Dialogs = pcall(require, "koassistant.ui.dialogs")
if not dialogs_ok then
    local why = Dialogs
    Dialogs = { _buildUnifiedRequestConfig = function() error("dialogs did not load: " .. tostring(why)) end }
end

ModelOverrides._setUserForTests(false)     -- no custom_models.lua from disk
ModelOverrides._setDerivedForTests(false)  -- nothing learned or fetched from disk

print("")
print(string.rep("=", 50))
print("  Answer now (B547)")
print(string.rep("=", 50))

-- ── Helpers ─────────────────────────────────────────────────────────────────

-- A table as one line of text, its keys in order
local function dump(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _idx, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. dump(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

local ASK = { { role = "user", content = "Who is this?" } }

-- An action of the reader's own that takes Quick and follows the web setting
-- (the built-ins that take Quick never search)
local MINE = { id = "mine", text = "Mine", context = "highlight", accept_quick_answer = true,
    prompt = "Explain this: {highlighted_text} {hallucination_nudge}" }
local function mineWith(fields)
    local copy = {}
    for k, v in pairs(MINE) do copy[k] = v end
    for k, v in pairs(fields) do copy[k] = v end
    return copy
end

-- What a reader typed, as it is baked: the real bake on a fresh config
local function typed(provider, model, features, action)
    local cfg = { provider = provider, model = model, provider_settings = {}, api_key = "test",
        features = features or {} }
    if cfg.features.enable_web_search == nil then cfg.features.enable_web_search = false end
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
    return cfg
end

-- With a lesson a provider's refusal taught, in memory only (B953): this model
-- cannot stop thinking
local ALWAYS = { version = 1, anthropic = { ["claude-haiku-5-5"] = {
    fetched = 0, params = {}, learned = { can_disable = false } } } }

-- The parts of a body that say how much is thought and whether it is searched
local WATCHED = { "thinking", "output_config", "reasoning", "reasoning_effort", "tools", "plugins" }
local function told(body)
    local parts = {}
    for _idx, k in ipairs(WATCHED) do
        if body[k] ~= nil then parts[#parts + 1] = k .. " " .. dump(body[k]) end
    end
    local generation = body.generationConfig or {}
    if generation.thinkingConfig then parts[#parts + 1] = "thinkingConfig " .. dump(generation.thinkingConfig) end
    return #parts > 0 and table.concat(parts, " ") or "nothing"
end
local function bodyOf(provider, cfg, messages)
    return require("koassistant.api." .. provider):buildRequestBody(messages or ASK, cfg).body
end

-- ── Thinking ────────────────────────────────────────────────────────────────

print("  [the thinking]")

TestRunner:test("each provider is asked for no thinking, or for a model's lowest level", function()
    for _idx, case in ipairs({
        -- a model that always thinks: its lowest level
        { "anthropic", "claude-opus-5-6", "thinking {display=summarized,type=adaptive}",
            "thinking {display=omitted,type=adaptive} output_config {effort=low}" },
        { "openai", "gpt-6.2-sol", "nothing", "reasoning_effort low" },
        { "gemini", "gemini-3.8-flash", "thinkingConfig {includeThoughts=true}",
            "thinkingConfig {includeThoughts=true,thinkingLevel=LOW}" },
        -- one that can go without: off, in the provider's own words
        { "anthropic", "claude-haiku-5-5", "thinking {display=summarized,type=adaptive}", "thinking {type=disabled}" },
        { "anthropic", "claude-sonnet-5-5", "thinking {display=summarized,type=adaptive}",
            "thinking {type=between_tools}" },
        { "openai", "gpt-6.1-terra", "nothing", "reasoning_effort none" },
        { "deepseek", "deepseek-flash", "nothing", "thinking {type=disabled}" },
        -- a model behind a gateway that nobody described: it may think
        { "openrouter", "newlab/m1", "nothing", "reasoning {enabled=false}" },
    }) do
        local provider, model, before, after = case[1], case[2], case[3], case[4]
        local cfg = typed(provider, model)
        TestRunner:assertEqual(told(bodyOf(provider, cfg)), before, model .. ", as it is set")
        TestRunner:assertTrue(AnswerNow.canSkip(cfg), model .. " has the button")
        local now, messages = AnswerNow.request(cfg, ASK)
        TestRunner:assertEqual(told(bodyOf(provider, now, messages)), after, model .. ", at once")
    end
end)

TestRunner:test("a level the reader picked is left out too", function()
    local cfg = typed("anthropic", "claude-haiku-5-5",
        { reasoning_prefs = { models = { ["anthropic/claude-haiku-5-5"] = { state = "on", effort = "max" } } } })
    local before = told(bodyOf("anthropic", cfg))
    TestRunner:assertTrue(before:find("effort=max", 1, true) ~= nil, "the fixture: set to its highest: " .. before)
    TestRunner:assertEqual(told(bodyOf("anthropic", (AnswerNow.request(cfg, ASK)))), "thinking {type=disabled}")
end)

TestRunner:test("nothing to leave out, no button", function()
    for _idx, case in ipairs({
        { "thinking is off already", "anthropic", "claude-haiku-5-5", { reasoning_prefs = { stance = "minimal" } } },
        { "a model at its lowest level already", "anthropic", "claude-opus-5-6",
            { reasoning_prefs = { stance = "minimal" } } },
        { "a model whose thinking no request can set", "anthropic", "claude-fable-5-1" },
        { "one that always thinks and takes no setting", "kimi", "kimi-k3.1-pro" },
        { "a model of a server that says nothing about it", "ollama", "llama3" },
    }) do
        local cfg = typed(case[2], case[3], case[4])
        TestRunner:assertFalse(AnswerNow.canSkip(cfg), case[1])
        -- a tap that comes anyway (the window was open when a refusal taught
        -- the plugin that this model takes no such setting) still asks again
        local now, messages = AnswerNow.request(cfg, ASK)
        TestRunner:assertEqual(told(bodyOf(case[2], now, messages)), told(bodyOf(case[2], cfg)), case[1] .. ": as it was")
        TestRunner:assertEqual(now._answering_now, true, case[1] .. ": and it is a request to send")
    end
    TestRunner:assertFalse(AnswerNow.canSkip(nil))
    TestRunner:assertFalse(AnswerNow.canSkip({}), "a config that names no provider")
end)

TestRunner:test("what a refusal taught about a model holds for the request at once", function()
    -- "off" was refused once: from then on its lowest level is asked for
    ModelOverrides._setDerivedForTests(ALWAYS)
    local ok, err = pcall(function()
        local cfg = typed("anthropic", "claude-haiku-5-5")
        local off = ModelConstraints.resolveReasoning("anthropic", "claude-haiku-5-5", { session_override = { force = "off" } })
        TestRunner:assertTrue(off.mode == "on" and off.effort ~= nil, "the fixture: the model cannot stop thinking")
        local said = told(bodyOf("anthropic", (AnswerNow.request(cfg, ASK))))
        TestRunner:assertTrue(said:find("disabled", 1, true) == nil and said:find("effort=" .. off.effort, 1, true) ~= nil, said)
    end)
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)

-- ── The web ─────────────────────────────────────────────────────────────────

print("  [the web search]")

TestRunner:test("the web search goes, in the request and in what is set", function()
    local cfg = typed("anthropic", "claude-fable-5-1", { enable_web_search = true })
    TestRunner:assertTrue(told(bodyOf("anthropic", cfg)):find("web_search", 1, true) ~= nil, "the fixture searches")
    TestRunner:assertTrue(AnswerNow.canSkip(cfg), "a model whose thinking cannot be set has the button for the web alone")
    local now, messages = AnswerNow.request(cfg, ASK)
    TestRunner:assertEqual(told(bodyOf("anthropic", now, messages)):find("web_search", 1, true), nil)
    TestRunner:assertEqual(now.enable_web_search, false)
end)

TestRunner:test("on is not enough: the model must be able to search", function()
    TestRunner:assertFalse(AnswerNow.canSkip(typed("ollama", "llama3", { enable_web_search = true })))
    -- a request with no value of its own goes by the reader's setting, and
    -- where they never set one Perplexity searches as it comes
    local function plain(provider, model, features)
        return { provider = provider, model = model, features = features or {}, api_params = {} }
    end
    TestRunner:assertTrue(AnswerNow.canSkip(plain("anthropic", "claude-fable-5-1", { enable_web_search = true })))
    TestRunner:assertFalse(AnswerNow.canSkip(plain("anthropic", "claude-fable-5-1")))
    local own = plain("perplexity")
    TestRunner:assertEqual((AnswerNow.request(own, ASK)).enable_web_search, false, "Perplexity's own search")
    own.enable_web_search = false
    TestRunner:assertEqual((AnswerNow.request(own, ASK)).system, nil)
end)

TestRunner:test("the plugin's own words about searching go with it, every one of them", function()
    -- the system prompt of a chat, then of an action, with the web and without
    for _idx, action in ipairs({ false, MINE }) do
        local on = typed("anthropic", "claude-opus-5-6", { enable_web_search = true }, action or nil)
        local off = typed("anthropic", "claude-opus-5-6", { enable_web_search = false }, action or nil)
        TestRunner:assertTrue(on.system.text ~= off.system.text, "the fixture: they differ")
        TestRunner:assertEqual((AnswerNow.request(on, ASK)).system.text, off.system.text,
            action and "an action's system prompt" or "a chat's system prompt")
    end
    -- an action's question
    local MessageBuilder = require("koassistant.request.message_builder")
    local function question(web)
        return MessageBuilder.build({ prompt = MINE, context = "highlight",
            data = { highlighted_text = "the old mill", web_search_active = web } })
    end
    TestRunner:assertTrue(question(true) ~= question(false), "the fixture: they differ")
    local cfg = typed("anthropic", "claude-opus-5-6", { enable_web_search = true })
    local _now, messages = AnswerNow.request(cfg, { { role = "user", content = question(true) } })
    TestRunner:assertEqual(messages[1].content, question(false), "an action's question")
    -- a prompt may hold them twice; what is no text is left alone
    local web, plain = Templates.HALLUCINATION_NUDGE_WEB, Templates.HALLUCINATION_NUDGE
    TestRunner:assertEqual(Templates.withoutSearchWords(web .. " and " .. web), plain .. " and " .. plain)
    TestRunner:assertEqual(Templates.withoutSearchWords(nil), nil)
    TestRunner:assertEqual(Templates.withoutSearchWords("Who searched the web?"), "Who searched the web?",
        "the reader's own words")
end)

TestRunner:test("no other sentence of ours tells a model to search", function()
    -- A new one belongs in Templates.withoutSearchWords. A sentence that asks
    -- itself "if web search is available", or speaks of what a search brought
    -- (the spoiler lines), may stay
    local root = debug.getinfo(1, "S").source:match("@?(.*)"):match("(.+)/tests/unit/[^/]+$") or "."
    local known = {
        [Templates.WEB_SEARCH_PROSE_NUDGE] = true, [Templates.HALLUCINATION_NUDGE_WEB] = true,
        [Templates.LOOKUPS_EMPTY_WEB] = true,
    }
    for name, text in pairs(Templates) do
        if type(text) == "string" and not known[text] then
            local low = text:lower()
            for _idx, words in ipairs({ "search the web", "web search", "searching the web", "search online" }) do
                local at = low:find(words, 1, true)
                TestRunner:assertTrue(not at or low:find("if web search is available", 1, true)
                    or low:find("from web search results", 1, true) or low:find("in web search results", 1, true),
                    name .. " speaks of searching")
            end
        end
    end
    for _idx, file in ipairs({ "/koassistant/tools/book_tool_runner.lua", "/koassistant/prompts/actions.lua",
            "/koassistant/prompts/system_prompts.lua", "/koassistant/request/message_builder.lua" }) do
        local f = assert(io.open(root .. file, "r"))
        local n = 0
        for line in f:lines() do
            n = n + 1
            local code = line:gsub("%-%-.*$", ""):lower()
            TestRunner:assertTrue(not code:find("search the web", 1, true), file .. ":" .. n .. " says it itself")
        end
        f:close()
    end
end)

-- ── A copy ──────────────────────────────────────────────────────────────────

print("  [a copy]")

TestRunner:test("the chat's own config and messages stay as they are", function()
    local cfg = typed("anthropic", "claude-opus-5-6", { enable_web_search = true })
    cfg._can_answer_now = true
    local history = {
        { role = "user", content = "[Question]\nWho is this?\n\n" .. Templates.HALLUCINATION_NUDGE_WEB, is_context = true },
        { role = "assistant", content = "A ferryman." },
        { role = "user", content = "And his brother?" },
    }
    local before, said = dump(cfg), dump(history)
    local now, messages = AnswerNow.request(cfg, history)
    TestRunner:assertEqual(dump(cfg), before, "the config")
    TestRunner:assertEqual(dump(history), said, "the messages")
    TestRunner:assertTrue(now ~= cfg and messages ~= history)
    TestRunner:assertTrue(messages[2] == history[2] and messages[3] == history[3], "what needs no change is shared")
    TestRunner:assertEqual(messages[1].is_context, true, "and the changed one keeps all it carries")
    TestRunner:assertEqual(now.features, cfg.features, "the settings are the chat's")
    TestRunner:assertEqual(tostring(now._answering_now) .. " " .. tostring(now._can_answer_now), "true nil",
        "told to the window that waits, which offers no second one")
end)

-- ── Which answers have it ───────────────────────────────────────────────────

print("  [which answers have it]")

TestRunner:test("what is typed, and every action but the saved ones and those made to search the web", function()
    local h = Actions.highlight
    for _idx, case in ipairs({
        { "typed", nil, true },
        { "Explain", h.explain, true }, { "ELI5", h.eli5, true }, { "Elaborate", h.elaborate, true },
        { "Connect", h.connect, true }, { "Simplify", h.simplify, true },
        { "Find Similar", Actions.book.similar_books, true }, { "Recommend", Actions.library.recommend_books, true },
        { "an action of the reader's", mineWith({ accept_quick_answer = false }), true },
        { "one they let take Quick", MINE, true },
        { "Fact Check", h.fact_check, false }, { "Current Context", h.current_context, false },
        { "Reviews", Actions.book.book_reviews, false }, { "News Update", Actions.general.news_update, false },
        { "one of the reader's that always searches", mineWith({ accept_quick_answer = false, enable_web_search = true }), false },
        { "one that always searches and takes Quick", mineWith({ enable_web_search = true }), true },
        { "one that is saved, whatever it says", mineWith({ use_response_caching = true }), false },
        { "an X-Ray", Actions.book.xray, false }, { "AI Wiki, kept with the book", h.wiki, false },
    }) do
        local cfg = typed("anthropic", "claude-opus-5-6", {}, case[2])
        TestRunner:assertEqual(cfg.features._can_answer_now, case[3], case[1])
        TestRunner:assertEqual(AnswerNow.offered(cfg, ASK), case[3], case[1] .. ", as it is sent")
    end
end)

TestRunner:test("every reply is typed, in the chat of an action that has none too", function()
    local cfg = typed("anthropic", "claude-opus-5-6", {}, Actions.highlight.fact_check)
    TestRunner:assertFalse(AnswerNow.offered(cfg, ASK), "its answer")
    TestRunner:assertTrue(AnswerNow.offered(cfg, {
        ASK[1], { role = "assistant", content = "It echoes the first chapter." }, { role = "user", content = "How?" },
    }), "a reply")
end)

TestRunner:test("never an answer that is read by the plugin or taken whole", function()
    for name, cfg in pairs({
        ["one nobody sees (a quiz)"] = { features = { _can_answer_now = true, hidden_streaming = true } },
        ["one that is data (an X-Ray)"] = { features = { _can_answer_now = true, plain_streaming = true } },
        ["one its run can only take whole"] = { _whole_answer = true, features = { _can_answer_now = true } },
    }) do
        TestRunner:assertFalse(AnswerNow.offered(cfg, ASK), name)
    end
    TestRunner:assertFalse(AnswerNow.offered(nil, ASK))
    TestRunner:assertFalse(AnswerNow.offered({}, nil), "a config with nothing on it")
end)

TestRunner:test("the send funnel says it on the copy that goes out", function()
    local sent
    local function direct(_messages, cfg, callback) sent = cfg; callback(true, "fine") end
    local cfg = typed("perplexity", nil)
    BookToolRunner.queryWith(direct, ASK, cfg, function() end)
    TestRunner:assertEqual(sent._can_answer_now, true)
    TestRunner:assertEqual(cfg._can_answer_now, nil, "the chat's own config is left alone")
    TestRunner:assertEqual(sent.features, cfg.features)
end)

TestRunner:test("a text search ended by the button has its answer asked for at once, that one alone", function()
    local sent, wire = {}, {}
    local function direct(messages, cfg, callback)
        sent[#sent + 1] = cfg; wire[#wire + 1] = messages; callback(true, "fine")
    end
    local cfg = typed("anthropic", "claude-haiku-5-5", { enable_web_search = true }, MINE)
    cfg.features._answering_now = true   -- (runSmartRetrieval's mark)
    local question = { { role = "user", content = "Explain.\n" .. Templates.HALLUCINATION_NUDGE_WEB } }
    BookToolRunner.queryWith(direct, question, cfg, function() end)
    TestRunner:assertEqual(sent[1]._answering_now, true)
    TestRunner:assertEqual(sent[1]._can_answer_now, nil, "one tap is enough")
    TestRunner:assertEqual(told(bodyOf("anthropic", sent[1], wire[1])), "thinking {type=disabled}", "no thinking, no web")
    TestRunner:assertEqual(wire[1][1].content, "Explain.\n" .. Templates.HALLUCINATION_NUDGE, "nor the words about it")
    TestRunner:assertEqual(cfg.features._answering_now, nil, "used up")
    -- a reply in the same chat: as it is set
    question[2], question[3] = { role = "assistant", content = "A mill." }, { role = "user", content = "Whose?" }
    BookToolRunner.queryWith(direct, question, cfg, function() end)
    TestRunner:assertEqual(sent[2]._answering_now, nil)
    local said = told(bodyOf("anthropic", sent[2], wire[2]))
    TestRunner:assertTrue(said:find("adaptive", 1, true) ~= nil and said:find("web_search", 1, true) ~= nil, said)
end)

-- ── The router ──────────────────────────────────────────────────────────────

print("  [the router]")

local Handler = require("koassistant.api.anthropic")   -- (its body builder, behind the stand-in below)
local SAVED = { "ui/network/manager", "koassistant.api.anthropic", "ui/uimanager", "ui/widget/infomessage",
    "ui/widget/notification", "koassistant.request.gpt_query", "koassistant.request.stream_handler", "apikeys" }
local saved = {}
for _idx, k in ipairs(SAVED) do saved[k] = package.loaded[k] end

-- What went out, and what each streaming window was told
local wire, windows
-- What the reader and the provider do in each window, in order:
-- "now" = a tap on Answer now, "stop" = a tap on Stop, "words" = an answer, any
-- other text = the provider's refusal
local script
package.loaded["apikeys"] = {}
package.loaded["koassistant.api.anthropic"] = { query = function(_self, messages, cfg)
    wire[#wire + 1] = { cfg = cfg, messages = messages, body = Handler:buildRequestBody(messages, cfg).body }
    local function child() end
    if cfg.features.enable_streaming ~= false then return child end
    return { _background_fn = child, _non_streaming = true,
        _response_parser = function(parsed) return true, parsed.answer end }
end }
package.loaded["ui/network/manager"] = { runWhenConnected = function(_self, cb) return cb() end }
local shown
local function widget(kind) return { new = function(_self, o) o._kind = kind; return o end } end
package.loaded["ui/widget/infomessage"] = widget("info")
package.loaded["ui/widget/notification"] = widget("notification")
package.loaded["ui/uimanager"] = {
    show = function(_self, w) shown[#shown + 1] = w end, close = function() end, unschedule = function() end,
    forceRePaint = function() end, scheduleIn = function(_self, _sec, fn) if fn then fn() end end,
}
package.loaded["koassistant.request.stream_handler"] = { new = function()
    local handler = {}
    function handler.showStreamDialog(self, _fn, _provider, _model, settings, done)
        windows[#windows + 1] = settings
        local step = script[#windows]
        if step == "now" then
            -- (as the window does: the close behind the button is the reader's)
            self.answer_now_requested, self.user_interrupted = true, true
            done(false, nil, "Request cancelled by user.")
        elseif step == "stop" then
            self.user_interrupted = true
            done(false, nil, "Request cancelled by user.")
        elseif step == "words" then
            done(true, "A ferryman.", nil, "He thought.")
        else
            done(false, nil, step)
        end
    end
    return handler
end }
package.loaded["koassistant.request.gpt_query"] = nil
local Query = require("koassistant.request.gpt_query")
local KEYS = { readSetting = function() return { api_keys = { anthropic = "k" } } end }

local function send(cfg, steps, messages)
    wire, windows, shown, script = {}, {}, {}, steps
    local answers = {}
    Query.query(messages or ASK, cfg, function(ok, answer, err, reasoning)
        answers[#answers + 1] = { ok = ok, answer = answer, err = err, reasoning = reasoning }
    end, KEYS)
    return answers
end

TestRunner:test("a tap sends the same question once more, and the caller gets one answer", function()
    local cfg = typed("anthropic", "claude-haiku-5-5", { enable_web_search = true })
    cfg._can_answer_now = true
    local before = dump(cfg)
    local answers = send(cfg, { "now", "words" })
    TestRunner:assertEqual(#wire, 2, "two requests")
    TestRunner:assertTrue(told(wire[1].body):find("web_search", 1, true) ~= nil, "the first as it is set")
    TestRunner:assertEqual(told(wire[2].body), "thinking {type=disabled}", "the second: no thinking, no web")
    TestRunner:assertEqual(dump(wire[2].messages), dump(ASK), "the same question")
    TestRunner:assertEqual(wire[2].cfg.model .. " " .. wire[2].cfg.provider, wire[1].cfg.model .. " anthropic", "the same model")
    TestRunner:assertEqual(#answers, 1, "one answer, no cancel before it")
    TestRunner:assertEqual(answers[1].answer .. " " .. tostring(answers[1].ok), "A ferryman. true")
    TestRunner:assertEqual(windows[1].answer_now, true, "the first window has the button")
    TestRunner:assertEqual(windows[1].answering_now, false)
    TestRunner:assertEqual(windows[2].answer_now, false, "the second has none")
    TestRunner:assertEqual(windows[2].answering_now, true, "and says what it waits for")
    TestRunner:assertEqual(#shown, 0, "nothing else is said")
    -- (the router puts the provider's key on the config it is handed)
    cfg.api_key = "test"
    TestRunner:assertEqual(dump(cfg), before, "the chat's own config is as it was")
end)

TestRunner:test("no mark, or nothing to leave out: no button", function()
    local cfg = typed("anthropic", "claude-haiku-5-5")
    send(cfg, { "words" })
    TestRunner:assertEqual(windows[1].answer_now, false, "a send that was not marked")
    cfg = typed("anthropic", "claude-haiku-5-5", { reasoning_prefs = { stance = "minimal" } })
    cfg._can_answer_now = true
    send(cfg, { "words" })
    TestRunner:assertEqual(windows[1].answer_now, false, "one that thinks of nothing first")
end)

TestRunner:test("Stop after it is Stop", function()
    local cfg = typed("anthropic", "claude-haiku-5-5")
    cfg._can_answer_now = true
    local answers = send(cfg, { "now", "stop" })
    TestRunner:assertEqual(#wire, 2)
    TestRunner:assertEqual(#answers, 1)
    TestRunner:assertTrue(require("koassistant.core.constants").isUserCancel(answers[1].err), tostring(answers[1].err))
end)

TestRunner:test("a refusal of the second request is answered as every refusal is", function()
    -- the provider says that this model cannot stop thinking: kept, and sent
    -- again at its lowest level, still at once
    local learned = {}
    local real_learn = ModelConstraints.learnFromRefusal
    ModelConstraints.learnFromRefusal = function(provider, model, refusal)
        learned[#learned + 1] = provider .. " " .. model .. " " .. refusal.setting
        ModelOverrides._setDerivedForTests(ALWAYS)
        return true
    end
    local ok, err = pcall(function()
        local cfg = typed("anthropic", "claude-haiku-5-5", { enable_web_search = true })
        cfg._can_answer_now = true
        local answers = send(cfg, { "now",
            'HTTP 400: "thinking.type.disabled" is not supported for this model. Use "thinking.type.adaptive" '
                .. 'and "output_config.effort" to control thinking behavior.', "words" })
        TestRunner:assertEqual(table.concat(learned, ","), "anthropic claude-haiku-5-5 reasoning_off",
            "the fixture: read as a refusal of off")
        TestRunner:assertEqual(#wire, 3)
        local said = told(wire[3].body)
        TestRunner:assertTrue(said:find("disabled", 1, true) == nil and said:find("effort=low", 1, true) ~= nil, said)
        TestRunner:assertEqual(said:find("web_search", 1, true), nil, "and still without the web")
        TestRunner:assertEqual(windows[3].answering_now, true)
        TestRunner:assertEqual(answers[1] and answers[1].answer, "A ferryman.")
    end)
    ModelConstraints.learnFromRefusal = real_learn
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)

--- With streaming off: a small window (its options land in `windows`) waits for
--- an answer that is read from a pipe in one piece. `act(answers, ended, read)`
--- is what happens while it stands; read() lets the answers come, `ended` holds
--- the requests that were ended before theirs.
local function sendWhole(cfg, act)
    local ffi, ffiutil = require("ffi"), require("ffi/util")
    local UI, Stream = package.loaded["ui/uimanager"], package.loaded["koassistant.request.stream_handler"]
    local schedule, bit, cast, text, read, fcntl, run, terminate, status = UI.scheduleIn, package.loaded["bit"],
        ffi.cast, ffi.string, ffi.C.read, ffi.C.fcntl, ffiutil.runInSubProcess, ffiutil.terminateSubProcess,
        Stream.showToolStatusDialog
    local queue, ended, answers, children, left = {}, {}, {}, 0, {}
    local WHOLE = '{"answer":"A ferryman."}'
    UI.scheduleIn = function(_self, _sec, fn) queue[#queue + 1] = fn end
    package.loaded["bit"] = { bor = function(a) return a end }
    ffi.cast = function(_type, v) return v end
    ffi.string = function() return WHOLE end
    ffi.C.fcntl = function() return -1 end
    ffi.C.read = function(fd)
        local n = left[fd]
        left[fd] = 0
        return n
    end
    ffiutil.runInSubProcess = function()
        children = children + 1
        left[children] = #WHOLE
        return children, children
    end
    ffiutil.terminateSubProcess = function(pid) ended[#ended + 1] = pid end
    Stream.showToolStatusDialog = function(opts)
        windows[#windows + 1] = opts
        return { setText = function() end, close = function() opts.gone = true end }
    end
    wire, windows, shown, script = {}, {}, {}, {}
    cfg._background = require("koassistant.ui.background_tasks").offer({ kind = "chat", title = "A chat" }):carrier()
    local ok, err = pcall(function()
        Query.query(ASK, cfg, function(success, answer, why)
            answers[#answers + 1] = { ok = success, answer = answer, err = why }
        end, KEYS)
        act(answers, ended, function()
            for _round = 1, 20 do
                if #answers > 0 or #queue == 0 then break end
                table.remove(queue, 1)()
            end
        end)
    end)
    UI.scheduleIn, package.loaded["bit"], ffi.cast, ffi.string, ffi.C.read, ffi.C.fcntl = schedule, bit, cast, text, read, fcntl
    ffiutil.runInSubProcess, ffiutil.terminateSubProcess = run, terminate
    Stream.showToolStatusDialog = status
    if not ok then error(err, 0) end
end

TestRunner:test("with streaming off the window that waits has the button too", function()
    local cfg = typed("anthropic", "claude-haiku-5-5", { enable_web_search = true, enable_streaming = false })
    cfg._can_answer_now = true
    sendWhole(cfg, function(answers, ended, read)
        TestRunner:assertEqual(#windows, 1)
        TestRunner:assertTrue(windows[1].initial_text:find("Loading...", 1, true) ~= nil, windows[1].initial_text)
        windows[1].on_answer_now()
        TestRunner:assertEqual(table.concat(ended, ","), "1", "the first request is ended")
        TestRunner:assertEqual(windows[1].gone, true, "and its window gone")
        TestRunner:assertEqual(#answers, 0, "with no word to anybody")
        TestRunner:assertEqual(#wire, 2)
        TestRunner:assertTrue(told(wire[1].body):find("web_search", 1, true) ~= nil, "the first as it is set")
        TestRunner:assertEqual(told(wire[2].body), "thinking {type=disabled}", "the second: no thinking, no web")
        TestRunner:assertTrue(windows[2].initial_text:find("Answering now", 1, true) ~= nil, windows[2].initial_text)
        TestRunner:assertEqual(windows[2].on_answer_now, nil, "one tap is enough")
        TestRunner:assertEqual(type(windows[2].on_stop) .. " " .. type(windows[2].on_background), "function function")
        read()
        TestRunner:assertEqual(#answers, 1, "one answer")
        TestRunner:assertEqual(tostring(answers[1].answer), "A ferryman.")
        TestRunner:assertEqual(windows[2].gone, true)
    end)
end)

TestRunner:test("with streaming off: no mark, nothing to leave out, or an answer that is there", function()
    local function waits(features, marked)
        features.enable_streaming = false
        local cfg = typed("anthropic", "claude-haiku-5-5", features)
        cfg._can_answer_now = marked
        return cfg
    end
    sendWhole(waits({}, nil), function() TestRunner:assertEqual(windows[1].on_answer_now, nil, "not marked") end)
    sendWhole(waits({ reasoning_prefs = { stance = "minimal" } }, true), function()
        TestRunner:assertEqual(windows[1].on_answer_now, nil, "one that thinks of nothing first")
    end)
    sendWhole(waits({}, true), function(answers, ended, read)
        read()
        TestRunner:assertEqual(#answers, 1)
        windows[1].on_answer_now()
        TestRunner:assertEqual(#wire .. " " .. #ended .. " " .. #answers, "1 0 1", "a tap that comes too late does nothing")
    end)
end)

for _idx, k in ipairs(SAVED) do package.loaded[k] = saved[k] end
ModelOverrides._setUserForTests(nil)
ModelOverrides._setDerivedForTests(nil)
local mine = {}
for name in pairs(package.loaded) do
    if not loaded_before[name] and (name:find("^koassistant%.") or name == "ui/widget/buttondialog") then
        mine[#mine + 1] = name
    end
end
for _idx, name in ipairs(mine) do package.loaded[name] = nil end

return TestRunner:summary()
