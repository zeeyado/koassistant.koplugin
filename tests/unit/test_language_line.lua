--[[
Unit tests: the line that names the answer language at the end of an action's
request (B891).

A small model takes an answer's language from the request itself: Anthropic's
fast model answered Quick Explain in English on an Arabic book although the
system text said "Always respond in Arabic"; one line at the request's end,
"Respond in Arabic.", mended it every time it was tried
(docs/research/2026-12-07/prs_131_136/language_test/). The line goes only on
the first request of a built-in action tapped with nothing typed; whatever the
reader types is answered by the system text's own rule (the language they write
in, when it is one of theirs). Checked here:

- the rule (SystemPrompts.answerLanguageLine): typed words, no instruction, a
  prompt that names a language itself, skip_language_line, the reader's own
  actions; which built-ins get it
- the bake (Dialogs._buildUnifiedRequestConfig) says which language its
  instruction names, and drops a line left on a config it is handed
- the wire (BookToolRunner.decorateLanguageLine through queryWith): the line is
  the request's last message, on a copy, never on a reply
- the hand-off: handlePredefinedPrompt's own lines, cut from dialogs.lua and run
  on a real bake, then the send funnel: a tapped action, typed words, a reply

Run: lua tests/unit/test_language_line.lua  (or lua tests/run_tests.lua --unit)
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
package.loaded["ui/widget/buttondialog"] = package.loaded["ui/widget/buttondialog"] or {}

local SystemPrompts = require("koassistant.prompts.system_prompts")
local Actions = require("koassistant.prompts.actions")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local TestRunner = require("test_runner"):new()

local dialogs_ok, Dialogs = pcall(require, "koassistant.ui.dialogs")
if not dialogs_ok then
    local why = Dialogs
    Dialogs = { _buildUnifiedRequestConfig = function() error("dialogs did not load: " .. tostring(why)) end }
end

print("")
print(string.rep("=", 50))
print("  The answer language at an action's end (B891)")
print(string.rep("=", 50))

local LINE = "Respond in Arabic."

-- ── The rule ────────────────────────────────────────────────────────────────

print("  [the rule]")

TestRunner:test("a built-in action tapped with nothing typed gets the line, in the instruction's language", function()
    local quick = Actions.highlight.quick_explain
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(quick, "Arabic", nil), LINE, "nothing typed")
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(quick, "Arabic", ""), LINE, "an empty box")
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(quick, "Arabic", "  \n "), LINE, "only spaces")
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(quick, "German", nil), "Respond in German.", "German")
end)

TestRunner:test("typed words, no instruction, or no action: no line", function()
    local quick = Actions.highlight.quick_explain
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(quick, "Arabic", "what does this mean?"), nil,
        "words typed with the action")
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(quick, nil, nil), nil, "no language instruction")
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(quick, "", nil), nil, "an empty language")
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(nil, "Arabic", nil), nil, "a typed question (no action)")
end)

TestRunner:test("the reader's own action: no line (its words may ask for a language)", function()
    local custom = { id = "config_1", builtin = false, prompt = "Explain this in French: {highlighted_text}" }
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(custom, "English", nil), nil, "a custom action")
    local unmarked = { id = "config_2", prompt = "Explain: {highlighted_text}" }
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(unmarked, "English", nil), nil, "no builtin mark")
end)

TestRunner:test("a prompt that names its answer's language itself: no line", function()
    for _idx, placeholder in ipairs(SystemPrompts.OWN_LANGUAGE_PLACEHOLDERS) do
        local a = { id = "x", builtin = true, prompt = "Do it. " .. placeholder }
        TestRunner:assertEqual(SystemPrompts.answerLanguageLine(a, "Arabic", nil), nil, placeholder .. " in the prompt")
        local u = { id = "y", builtin = true, prompt = "Do it.", update_prompt = "Again. " .. placeholder }
        TestRunner:assertEqual(SystemPrompts.answerLanguageLine(u, "Arabic", nil), nil, placeholder .. " in the update prompt")
    end
    local said = { id = "z", builtin = true, prompt = "Keep the entries' own language.", skip_language_line = true }
    TestRunner:assertEqual(SystemPrompts.answerLanguageLine(said, "Arabic", nil), nil, "skip_language_line")
end)

TestRunner:test("a template-based action is read through its template", function()
    local Templates = require("koassistant.prompts.templates")
    Templates.highlight.__b891_named = "Answer in {response_language}."
    Templates.highlight.__b891_plain = "Explain {highlighted_text}."
    local named = SystemPrompts.answerLanguageLine({ id = "t1", builtin = true, template = "__b891_named" }, "Arabic", nil)
    local plain = SystemPrompts.answerLanguageLine({ id = "t2", builtin = true, template = "__b891_plain" }, "Arabic", nil)
    Templates.highlight.__b891_named = nil
    Templates.highlight.__b891_plain = nil
    TestRunner:assertEqual(named, nil, "a template that names the language")
    TestRunner:assertEqual(plain, LINE, "a template that does not")
end)

TestRunner:test("the quiz's instructions name {response_language} (so {quiz_instructions} counts)", function()
    local text = require("koassistant.quiz.quiz_prompt").build({})
    TestRunner:assertTrue(type(text) == "string" and text:find("{response_language}", 1, true) ~= nil,
        "quiz_prompt.build names the language")
end)

TestRunner:test("which built-ins get it: the ones that set no language of their own", function()
    local function gets(ctx, id)
        local a = Actions[ctx][id]
        local language = (not a.skip_language_instruction) and "Arabic" or nil
        return SystemPrompts.answerLanguageLine(a, language, nil) ~= nil
    end
    for _idx, id in ipairs({ "quick_explain", "explain", "eli5", "elaborate", "wiki", "grammar", "fact_check" }) do
        TestRunner:assertTrue(gets("highlight", id), "highlight " .. id)
    end
    for _idx, id in ipairs({ "book_info", "recap", "summarize_full_document", "xray_simple" }) do
        TestRunner:assertTrue(gets("book", id), "book " .. id)
    end
    TestRunner:assertTrue(gets("library", "compare_books"), "library compare_books")
    for _idx, pair in ipairs({ { "book", "xray" }, { "book", "quiz" }, { "special", "translate" },
            { "special", "quick_define" }, { "special", "dictionary" }, { "special", "dictionary_deep" } }) do
        TestRunner:assertTrue(not gets(pair[1], pair[2]), pair[1] .. " " .. pair[2] .. " sets its own language")
    end
end)

-- ── The bake ────────────────────────────────────────────────────────────────

print("  [the bake]")

local function config(features, provider)
    return { provider = provider or "anthropic", model = "claude-haiku-5-5", provider_settings = {},
        features = features, api_key = "test" }
end

-- (spoiler protection off: its own line would come before ours; the order
-- with it on is its own test below)
local function arabic(protected)
    return { interaction_languages = { "English", "Arabic" }, primary_language = "Arabic",
        spoiler_free_chat = protected == true }
end

TestRunner:test("the bake names the language its instruction names", function()
    local cfg = config(arabic())
    Dialogs._buildUnifiedRequestConfig(cfg, nil, Actions.highlight.quick_explain, nil)
    TestRunner:assertEqual(cfg.system.response_language, "Arabic", "the language")
    TestRunner:assertTrue(cfg.system.text:find("Always respond in Arabic.", 1, true) ~= nil, "the instruction says it")
    local tr = config(arabic())
    Dialogs._buildUnifiedRequestConfig(tr, nil, Actions.special.translate, nil)
    TestRunner:assertEqual(tr.system.response_language, nil, "Translate has no instruction, and no language")
end)

TestRunner:test("a config baked for anything else drops a line left on it", function()
    local f = arabic()
    f._answer_language_line = LINE
    local cfg = config(f)
    Dialogs._buildUnifiedRequestConfig(cfg, nil, nil, nil)
    TestRunner:assertEqual(cfg.features._answer_language_line, nil, "a typed question's bake")
end)

-- ── The wire ────────────────────────────────────────────────────────────────

print("  [the wire]")

TestRunner:test("decorateLanguageLine: the first request gets the line last, on a copy", function()
    local msgs = {
        { role = "user", content = "[Context]\n...\n[Request]\nExplain this.", is_context = true },
        { role = "user", content = "[Attached file]\n...", is_context = true },
    }
    local out = BookToolRunner.decorateLanguageLine(msgs, LINE)
    TestRunner:assertEqual(#out, 3, "one message more")
    TestRunner:assertEqual(out[3].role, "user", "a user message")
    TestRunner:assertEqual(out[3].content, LINE, "the line")
    TestRunner:assertEqual(#msgs, 2, "the chat's own messages are untouched")
end)

TestRunner:test("decorateLanguageLine: never on a reply, never without a line or a question", function()
    local reply = {
        { role = "user", content = "[Context]\nExplain this.", is_context = true },
        { role = "assistant", content = "It means..." },
        { role = "user", content = "And in English?", is_context = false },
    }
    TestRunner:assertEqual(BookToolRunner.decorateLanguageLine(reply, LINE), reply, "a reply")
    local first = { { role = "user", content = "Explain this.", is_context = true } }
    TestRunner:assertEqual(BookToolRunner.decorateLanguageLine(first, nil), first, "no line")
    TestRunner:assertEqual(BookToolRunner.decorateLanguageLine(first, ""), first, "an empty line")
    local none = { { role = "system", content = "x" } }
    TestRunner:assertEqual(BookToolRunner.decorateLanguageLine(none, LINE), none, "no question")
end)

-- What queryWith hands the sender
local function sent(messages, cfg)
    local got
    BookToolRunner.queryWith(function(wire, _cfg, callback)
        got = wire
        callback(true, "answer")
    end, messages, cfg, function() end, {}, nil)
    return got
end

TestRunner:test("queryWith: the line is the request's last message, after the spoiler line", function()
    local msgs = { { role = "user", content = "[Context]\nExplain this.", is_context = true } }
    local out = sent(msgs, { provider = "perplexity", features = { _answer_language_line = LINE } })
    TestRunner:assertEqual(out[#out].content, LINE, "last")
    TestRunner:assertEqual(#msgs, 1, "the chat's messages are untouched")
    -- the order queryWith keeps: the spoiler line first, the language last
    local both = BookToolRunner.decorateLanguageLine(
        BookToolRunner.decorateSpoilerMessages(msgs, "SPOILER RULE"), LINE)
    TestRunner:assertEqual(both[2].content, "SPOILER RULE", "the spoiler line")
    TestRunner:assertEqual(both[3].content, LINE, "the language line after it")
end)

-- ── The hand-off: handlePredefinedPrompt's own lines, then the send ─────────

print("  [the hand-off]")

local function cut(src, from_text, to_text, from_pos)
    local a = assert(src:find(from_text, from_pos or 1, true), "not found: " .. from_text)
    local b = assert(src:find(to_text, a, true), "not found: " .. to_text)
    return src:sub(a, b + #to_text - 1)
end

-- The bake and the rule as the dispatch runs them, from its own source
local cut_ok, dispatchLines = pcall(function()
    local fh = assert(io.open(PLUGIN_DIR .. "/koassistant/ui/dialogs.lua", "r"))
    local src = fh:read("*a")
    fh:close()
    local hpp = assert(src:find("\nhandlePredefinedPrompt = function(", 1, true))
    local body = cut(src, "    local action = prompt._action or prompt",
        "temp_config.system.response_language, additional_input)\n", hpp)
    local load_fn = loadstring or load
    return assert(load_fn("local buildUnifiedRequestConfig = ...\n"
        .. "return function(temp_config, domain_context, prompt, plugin, additional_input)\n"
        .. body .. "end\n"))(Dialogs._buildUnifiedRequestConfig)
end)
if not cut_ok then
    local why = dispatchLines
    dispatchLines = function() error("handlePredefinedPrompt's lines not found: " .. tostring(why)) end
end

local CONTEXT = { role = "user", content = "[Context]\nA passage.\n\n[Request]\nExplain this.", is_context = true }

TestRunner:test("a tapped Quick Explain on an Arabic answer language: the line goes out last", function()
    local cfg = config(arabic())
    dispatchLines(cfg, nil, Actions.highlight.quick_explain, nil, nil)
    TestRunner:assertEqual(cfg.features._answer_language_line, LINE, "set for this request")
    local out = sent({ CONTEXT }, cfg)
    TestRunner:assertEqual(#out, 2, "the context message and the line")
    TestRunner:assertEqual(out[2].content, LINE, "the line is last")
end)

TestRunner:test("with spoiler protection on, its line comes first and ours last", function()
    local cfg = config(arabic(true))
    dispatchLines(cfg, nil, Actions.highlight.quick_explain, nil, nil)
    local out = sent({ CONTEXT }, cfg)
    TestRunner:assertEqual(#out, 3, "the context message, the spoiler line, the language line")
    TestRunner:assertTrue(out[2].content:find("Do not reveal", 1, true) ~= nil, "the spoiler line second")
    TestRunner:assertEqual(out[3].content, LINE, "the language line last")
end)

TestRunner:test("the same action with words typed: no line, the instruction's rule decides", function()
    local cfg = config(arabic())
    dispatchLines(cfg, nil, Actions.highlight.quick_explain, nil, "What does this mean, in English?")
    TestRunner:assertEqual(cfg.features._answer_language_line, nil, "nothing set")
    local out = sent({ CONTEXT }, cfg)
    TestRunner:assertEqual(#out, 1, "only the context message")
end)

TestRunner:test("a reply in the chat a tapped action started: no line, on the same config", function()
    local cfg = config(arabic())
    dispatchLines(cfg, nil, Actions.highlight.quick_explain, nil, nil)
    local chat = {
        CONTEXT,
        { role = "assistant", content = "شرح قصير." },
        { role = "user", content = "Can you say that in English?", is_context = false },
    }
    local out = sent(chat, cfg)
    TestRunner:assertEqual(out[#out].content, "Can you say that in English?", "the reply is last")
    for _idx, m in ipairs(out) do
        TestRunner:assertTrue(m.content ~= LINE, "no line anywhere")
    end
end)

TestRunner:test("Translate and the X-Ray: no line", function()
    local tr = config(arabic())
    dispatchLines(tr, nil, Actions.special.translate, nil, nil)
    TestRunner:assertEqual(tr.features._answer_language_line, nil, "Translate")
    local xr = config(arabic())
    dispatchLines(xr, nil, Actions.book.xray, nil, nil)
    TestRunner:assertEqual(xr.features._answer_language_line, nil, "X-Ray (its JSON rules name the language)")
end)

TestRunner:test("a line left from an action's chat does not ride a typed question's bake", function()
    local cfg = config(arabic())
    dispatchLines(cfg, nil, Actions.highlight.quick_explain, nil, nil)
    TestRunner:assertEqual(cfg.features._answer_language_line, LINE, "the action's request had it")
    Dialogs._buildUnifiedRequestConfig(cfg, nil, nil, nil)
    local out = sent({ { role = "user", content = "[User Question]\nWho is she?", is_context = true } }, cfg)
    TestRunner:assertEqual(#out, 1, "the typed question goes out alone")
end)

return TestRunner:summary()
