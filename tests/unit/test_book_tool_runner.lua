-- Unit tests for the book tool runner: a search as one conversation, and in two steps

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end

setupPaths()
require("mock_koreader")

local BookToolRunner = require("koassistant.tools.book_tool_runner")
local TestRunner = require("test_runner"):new()

local function makeUi()
    local pages = {
        "Alice saw the white rabbit. Daisy was mentioned in a letter.",
        "The garden path curved behind the old house.",
    }
    return {
        document = {
            info = {
                has_pages = true,
                number_of_pages = 2,
            },
            getPageText = function(_self, page)
                return pages[page] or ""
            end,
            configurable = {},
            getPageTextBoxes = function(_self, page)
                return require("mock_pdf").boxes(pages[page])
            end,
        },
        view = {
            state = {
                page = 2,
            },
        },
    }
end

-- A run with the book's text allowed. Where it is still on Ask the run asks for it:
-- test_search_conversation.lua.
local function runAllowed(params)
    params.config.features.enable_book_text_extraction = true
    return BookToolRunner.run(params)
end

print("")
print(string.rep("=", 50))
print("  Unit Tests: Book Tool Runner")
print(string.rep("=", 50))

-- A test of a search in two steps (its lookups first, then a request with what they found),
-- which is what BookToolRunner.ONE_CONVERSATION = false makes of every search
local function twoSteps(name, fn)
    TestRunner:test(name, function()
        BookToolRunner.ONE_CONVERSATION = false
        local ok, err = pcall(fn)
        BookToolRunner.ONE_CONVERSATION = true
        if not ok then error(err, 0) end
    end)
end

TestRunner:test("formats tool results as plain text and appends token usage", function()
    local calls = 0
    local final_answer = nil
    local scope_message = nil
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            scope_message = messages[#messages].content
            callback(true, {
                _tool_calls = true,
                calls = {
                    {
                        name = "search_text",
                        args = { query = "Daisy" },
                    },
                },
                raw_assistant_turn = {
                    role = "model",
                    parts = {
                        {
                            functionCall = {
                                name = "search_text",
                                args = { query = "Daisy" },
                            },
                        },
                    },
                },
            }, nil, nil, nil, {
                input_tokens = 10,
                output_tokens = 3,
                total_tokens = 13,
            })
        else
            callback(true, "Daisy is mentioned in a letter.", nil, nil, nil, {
                input_tokens = 20,
                output_tokens = 5,
                total_tokens = 25,
            })
        end
    end

    runAllowed({
        query_fn = query_fn,
        messages = {
            { role = "user", content = "Where is Daisy?" },
        },
        config = {
            provider = "gemini",
            features = {
                is_book_context = true,
                tool_whole_text = false,  -- (the test's text fits whole, and would go whole)
                -- diagnostics are gated behind their own opt-in; this test asserts they appear
                tool_workflow_diagnostics = true,
                -- spoiler-free keeps the current-page scope wording asserted below
                spoiler_free_chat = true,
            },
        },
        ui = makeUi(),
        on_complete = function(success, answer)
            TestRunner:assertTrue(success, "runner success")
            final_answer = answer
        end,
    })

    TestRunner:assertEqual(calls, 2, "query calls")
    TestRunner:assertTrue(scope_message:find("Current page: 2 of 2", 1, true) ~= nil, "current page scope")
    TestRunner:assertTrue(scope_message:find("Readable page range: 1-2", 1, true) ~= nil, "readable range scope")
    TestRunner:assertTrue(final_answer:find("Tool results sent to model", 1, true) ~= nil, "verbose output header")
    TestRunner:assertTrue(final_answer:find("search_text: 1 query, 1 total hit", 1, true) ~= nil, "search result summary")
    TestRunner:assertTrue(final_answer:find("Daisy was mentioned in a letter", 1, true) ~= nil, "tool result text")
    TestRunner:assertTrue(final_answer:find("38 total tokens", 1, true) ~= nil, "total token usage")
    TestRunner:assertTrue(final_answer:find("across 2 API calls", 1, true) ~= nil, "call count")
end)

TestRunner:test("spoiler protection off → tools get full-document reading scope", function()
    local scope_message
    local function query_fn(messages, _config, callback)
        scope_message = messages[#messages].content
        callback(true, "ok")
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        -- §4.3 flip: opting out now takes an explicit false
        config = { provider = "gemini", features = { is_book_context = true, spoiler_free_chat = false, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    TestRunner:assertTrue(scope_message:find("read the entire document", 1, true) ~= nil,
        "full-scope scope message")
end)

TestRunner:test("nothing set → tools clamp by default (the §4.3 flip)", function()
    local scope_message
    local function query_fn(messages, _config, callback)
        scope_message = messages[#messages].content
        callback(true, "ok")
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    TestRunner:assertTrue(scope_message:find("Do not request or infer content after page", 1, true) ~= nil,
        "default-protected scope message clamps")
end)

TestRunner:test("spoiler-free on → tools are clamped to the current page", function()
    local scope_message
    local function query_fn(messages, _config, callback)
        scope_message = messages[#messages].content
        callback(true, "ok")
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = { provider = "gemini", features = { is_book_context = true, spoiler_free_chat = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    TestRunner:assertTrue(scope_message:find("Do not request or infer content after page", 1, true) ~= nil,
        "current-scope scope message clamps")
end)

TestRunner:test("session spoiler checkbox overrides global for tool scope", function()
    local function scope_msg_for(features)
        local captured
        features.tool_whole_text = false
        runAllowed({
            query_fn = function(messages, _c, cb) captured = messages[#messages].content; cb(true, "ok") end,
            messages = { { role = "user", content = "hi" } },
            config = { provider = "gemini", features = features },
            ui = makeUi(),
            on_complete = function() end,
        })
        return captured
    end
    -- global spoiler-free ON, but the session box was explicitly unchecked → full document
    TestRunner:assertTrue(
        scope_msg_for({ spoiler_free_chat = true, _spoiler_free_active = false }):find("read the entire document", 1, true) ~= nil,
        "session off overrides global on")
    -- session box explicitly checked → clamp to current page
    TestRunner:assertTrue(
        scope_msg_for({ spoiler_free_chat = false, _spoiler_free_active = true }):find("Do not request or infer content after page", 1, true) ~= nil,
        "session on clamps")
end)

TestRunner:test("runner serializes tool turns with the provider's adapter (anthropic)", function()
    local captured_messages
    local calls = 0
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, {
                _tool_calls = true,
                calls = { { id = "tu1", name = "search_text", args = { query = "Daisy" } } },
                raw_assistant_turn = { role = "assistant", content = {
                    { type = "tool_use", id = "tu1", name = "search_text", input = { query = "Daisy" } },
                } },
            })
        else
            captured_messages = messages
            callback(true, "answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "where is daisy?" } },
        config = { provider = "anthropic", model = "claude-sonnet-4-6",
            features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    local found_tool_result = false
    for _, m in ipairs(captured_messages or {}) do
        if type(m.content) == "table" and m.content[1] and m.content[1].type == "tool_result" then
            found_tool_result = true
        end
    end
    TestRunner:assertTrue(found_tool_result, "anthropic tool_result turn appended via adapter")
end)

TestRunner:test("runner serializes tool turns with the provider's adapter (openai)", function()
    local captured_messages
    local calls = 0
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, {
                _tool_calls = true,
                calls = { { id = "c1", name = "search_text", args = { query = "Daisy" } } },
                raw_assistant_turn = { role = "assistant", content = nil, tool_calls = {
                    { id = "c1", type = "function",
                      ["function"] = { name = "search_text", arguments = "{\"query\":\"Daisy\"}" } },
                } },
            })
        else
            captured_messages = messages
            callback(true, "answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "where is daisy?" } },
        config = { provider = "openai", model = "gpt-5.5",
            features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    local found_echo, found_result = false, false
    for _, m in ipairs(captured_messages or {}) do
        if m.role == "assistant" and m.tool_calls then found_echo = true end
        if m.role == "tool" and m.tool_call_id == "c1" and type(m.content) == "string" then
            found_result = true
        end
    end
    TestRunner:assertTrue(found_echo, "assistant echo keeps tool_calls")
    TestRunner:assertTrue(found_result, "openai role=tool result turn appended via adapter")
end)

TestRunner:test("every tool call in a turn is answered (no mid-turn drop past the cap)", function()
    local captured_messages
    local calls_made = 0
    local function query_fn(messages, _config, callback)
        calls_made = calls_made + 1
        if calls_made == 1 then
            local many, parts = {}, {}
            for i = 1, 10 do
                many[i] = { name = "search_text", args = { query = "q" .. i } }
                parts[i] = { functionCall = { name = "search_text", args = { query = "q" .. i } } }
            end
            callback(true, { _tool_calls = true, calls = many,
                raw_assistant_turn = { role = "model", parts = parts } })
        else
            captured_messages = messages
            callback(true, "answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    local answered = 0
    for _, m in ipairs(captured_messages or {}) do
        if m.role == "tool" and m.parts then answered = #m.parts end
    end
    TestRunner:assertEqual(answered, 10, "all 10 tool_use calls answered despite MAX_TOOL_CALLS=8")
end)

TestRunner:test("shouldUse skips when _xray_chat_active is set", function()
    local cfg = {
        provider = "gemini",
        features = { is_book_context = true, _xray_chat_active = true,
            -- opt-in + consent satisfied so _xray_chat_active is the isolated cause
            tools_posture = "auto", enable_book_text_extraction = true },
    }
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()),
        "x-ray chat session must skip book tools")
end)

TestRunner:test("shouldUse follows the settings when no session choice exists", function()
    local cfg = {
        provider = "gemini",
        features = { is_book_context = true, enable_book_text_extraction = true },
    }
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, makeUi()),
        "untouched: as it ships, on (B1073; where that holds: test_text_search_default)")
    cfg.features.enable_book_tools = false
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()), "turned off for all books")
    cfg.features.enable_book_tools = true
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, makeUi()),
        "explicit global on activates tools when consent+capability hold")
    cfg.features.enable_book_tools = nil
    cfg.features.tools_posture = "manual"
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()),
        "manual posture does not auto-activate tools")
    cfg.features.tools_posture = "off"
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()),
        "off posture does not activate tools")
    cfg.features.tools_posture = "auto"
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, makeUi()),
        "auto posture activates tools when consent + capability are satisfied")
end)

TestRunner:test("shouldUse honours a per-book posture override via ui.doc_settings", function()
    local cfg = {
        provider = "gemini",
        features = { is_book_context = true, enable_book_text_extraction = true,
            tools_posture = "manual" },
    }
    local ui = makeUi()
    ui.doc_settings = {
        readSetting = function(_self, key)
            if key == "koassistant_book_tools" then return "auto" end
        end,
    }
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, ui),
        "per-book auto override wins over global manual")
    ui.doc_settings = {
        readSetting = function(_self, key)
            if key == "koassistant_book_tools" then return "off" end
        end,
    }
    cfg.features.tools_posture = "auto"
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, ui),
        "per-book off override wins over global auto")
end)

TestRunner:test("shouldUse respects the text-extraction consent gate", function()
    local cfg = {
        provider = "gemini",
        features = { is_book_context = true, tools_posture = "auto", enable_web_search = true },
    }
    -- (with the web search on, Gemini searches the text in two steps: the first request
    -- reads the text already)
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()),
        "no tools when book-text extraction is not allowed")
    TestRunner:assertTrue(BookToolRunner.asksFirst(cfg, makeUi()), "so it is asked for before the send")
    cfg.features.enable_book_text_extraction = true
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, makeUi()),
        "tools allowed once extraction consent is granted")
    -- part of the answer: nothing of the text goes out before the first lookup, which asks
    cfg.features.enable_book_text_extraction, cfg.features.enable_web_search = nil, nil
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, makeUi()), "one conversation starts while the text is on Ask")
    TestRunner:assertFalse(BookToolRunner.asksFirst(cfg, makeUi()), "and nothing is asked before the send")
    cfg.features.enable_book_text_extraction = "never"
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()), "Never is Never")
end)

TestRunner:test("shouldUse lets a trusted provider bypass the extraction gate", function()
    local cfg = {
        provider = "gemini",
        features = {
            is_book_context = true,
            tools_posture = "auto",
            -- extraction OFF, but the provider is trusted
            trusted_providers = { "gemini" },
        },
    }
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, makeUi()),
        "trusted provider bypasses the extraction-consent gate")
end)

TestRunner:test("shouldUse requires a tools-capable provider/model with an adapter", function()
    local base = { is_book_context = true, tools_posture = "auto", enable_book_text_extraction = true }
    -- gemini + a tools-capable model → eligible
    TestRunner:assertTrue(BookToolRunner.shouldUse(
        { provider = "gemini", model = "gemini-3.5-flash", features = base }, makeUi()),
        "gemini tools-capable model is eligible")
    -- anthropic (Phase 2) + a tools-capable model → eligible
    TestRunner:assertTrue(BookToolRunner.shouldUse(
        { provider = "anthropic", model = "claude-sonnet-4-6", features = base }, makeUi()),
        "anthropic tools-capable model is eligible")
    -- openai (Phase 3) + a tools-capable model → eligible
    TestRunner:assertTrue(BookToolRunner.shouldUse(
        { provider = "openai", model = "gpt-5.5", features = base }, makeUi()),
        "openai tools-capable model is eligible")
    -- tools wave 1 providers + capable models → eligible
    TestRunner:assertTrue(BookToolRunner.shouldUse(
        { provider = "deepseek", model = "deepseek-v4-pro", features = base }, makeUi()),
        "deepseek tools-capable model is eligible")
    TestRunner:assertTrue(BookToolRunner.shouldUse(
        { provider = "mistral", model = "mistral-large-latest", features = base }, makeUi()),
        "mistral tools-capable model is eligible")
    TestRunner:assertTrue(BookToolRunner.shouldUse(
        { provider = "groq", model = "llama-3.3-70b-versatile", features = base }, makeUi()),
        "groq tools-capable model is eligible")
    TestRunner:assertTrue(BookToolRunner.shouldUse(
        { provider = "xai", model = "grok-4.5", features = base }, makeUi()),
        "xai tools-capable model is eligible (chat wire)")
    -- groq compound rejects user-defined tools → gated off
    TestRunner:assertFalse(BookToolRunner.shouldUse(
        { provider = "groq", model = "groq/compound", features = base }, makeUi()),
        "groq compound (built-in tools only) is gated off")
    -- provider with no tools capability / adapter → gated off (falls through to normal path)
    TestRunner:assertFalse(BookToolRunner.shouldUse(
        { provider = "perplexity", model = "sonar-pro", features = base }, makeUi()),
        "provider without tools capability/adapter is gated off")
    -- gemini but a model lacking the tools capability → gated off
    TestRunner:assertFalse(BookToolRunner.shouldUse(
        { provider = "gemini", model = "gemini-1.0-ancient", features = base }, makeUi()),
        "gemini non-tools model is gated off")
end)

TestRunner:test("diagnostics are suppressed unless tool_workflow_diagnostics is set", function()
    local calls = 0
    local function query_fn(_messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, {
                _tool_calls = true,
                calls = { { name = "search_text", args = { query = "Daisy" } } },
                raw_assistant_turn = { role = "model", parts = {
                    { functionCall = { name = "search_text", args = { query = "Daisy" } } } } },
            }, nil, nil, nil, { input_tokens = 10, output_tokens = 3, total_tokens = 13 })
        else
            callback(true, "Daisy is mentioned in a letter.", nil, nil, nil,
                { input_tokens = 20, output_tokens = 5, total_tokens = 25 })
        end
    end
    local final_answer
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "Where is Daisy?" } },
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } }, -- no show_debug_in_chat
        ui = makeUi(),
        on_complete = function(_success, answer) final_answer = answer end,
    })
    TestRunner:assertEqual(final_answer, "Daisy is mentioned in a letter.",
        "answer is clean (no diagnostic blocks) when debug-in-chat is off")
end)

TestRunner:test("queryWith delegates to query_fn when shouldUse is false", function()
    local captured = {}
    local function query_fn(messages, cfg, callback, settings)
        captured.messages = messages
        captured.cfg = cfg
        captured.settings = settings
        callback(true, "direct answer")
    end
    local cfg = {
        provider = "perplexity", -- no tools capability/adapter → shouldUse returns false (even with opt-in + consent)
        features = { is_book_context = true, tools_posture = "auto", enable_book_text_extraction = true },
    }
    local final
    BookToolRunner.queryWith(query_fn, { { role = "user", content = "hi" } }, cfg,
        function(success, answer) final = { success = success, answer = answer } end,
        { settings = "settings-handle" }, makeUi())
    TestRunner:assertEqual(captured.cfg, cfg, "query_fn received the original config")
    TestRunner:assertEqual(captured.settings, "settings-handle", "query_fn received plugin.settings")
    TestRunner:assertTrue(final.success, "direct path success propagated")
    TestRunner:assertEqual(final.answer, "direct answer", "direct path answer propagated")
end)

TestRunner:test("queryWith sends a chat's first question once (the shown copy stays out)", function()
    -- The stored chat after its first answer, as the input dialog's Send leaves it
    local stored = {
        { role = "user", content = "[User Question]\nhow are you today", is_context = true },
        { role = "user", content = "how are you today", is_context = false },
        { role = "assistant", content = "Well, thanks." },
        { role = "user", content = "and now?", is_context = false },
    }
    local sent
    BookToolRunner.queryWith(function(messages, _cfg, callback)
        sent = messages
        callback(true, "fine")
    end, stored, { provider = "perplexity", features = {} }, function() end, {}, nil)
    TestRunner:assertEqual(#sent, 3, "three messages go out")
    TestRunner:assertEqual(sent[1], stored[1], "the context message, which holds the question")
    TestRunner:assertEqual(sent[2].role, "assistant", "then the answer")
    TestRunner:assertEqual(sent[3].content, "and now?", "then the reply")
    TestRunner:assertEqual(#stored, 4, "the stored chat is untouched")
end)

TestRunner:test("queryWith says where the chat itself ends, on a copy, before what is written for that send alone (B1154)", function()
    local stored = {
        { role = "user", content = "[User Question]\nWho is Alice?", is_context = true },
        { role = "assistant", content = "A girl." },
        { role = "user", content = "And the rabbit?", is_context = false },
    }
    local sent
    BookToolRunner.queryWith(function(messages, _cfg, callback)
        sent = messages
        callback(true, "fine")
    end, stored, { provider = "perplexity", features = { _session_language = "French" } }, function() end, {}, nil)
    local ends = {}
    for i, message in ipairs(sent) do
        if message.chat_end then ends[#ends + 1] = i .. " " .. message.content end
    end
    TestRunner:assertEqual(table.concat(ends, ", "), "3 And the rabbit?")
    TestRunner:assertEqual(#sent, 4, "the language's line follows it")
    TestRunner:assertEqual(sent[1], stored[1], "the others go as they are")
    TestRunner:assertEqual(stored[3].chat_end, nil, "and the chat's own message is left alone")
    TestRunner:assertEqual(BookToolRunner._withChatEnd(nil), nil)
    TestRunner:assertEqual(#BookToolRunner._withChatEnd({}), 0)
end)

TestRunner:test("queryWith routes through tool runner when shouldUse is true", function()
    local query_calls = 0
    local function query_fn(_messages, _cfg, callback)
        query_calls = query_calls + 1
        -- First call: function call. Second call: final answer.
        if query_calls == 1 then
            callback(true, {
                _tool_calls = true,
                calls = { { name = "search_text", args = { query = "Alice" } } },
                raw_assistant_turn = {
                    role = "model",
                    parts = { { functionCall = { name = "search_text", args = { query = "Alice" } } } },
                },
            })
        else
            callback(true, "Alice answer")
        end
    end
    local cfg = {
        provider = "gemini",
        features = { is_book_context = true, tools_posture = "auto", enable_book_text_extraction = true,
            tool_whole_text = false },
    }
    local final
    BookToolRunner.queryWith(query_fn, { { role = "user", content = "Who is Alice?" } }, cfg,
        function(success, answer) final = { success = success, answer = answer } end,
        nil, makeUi())
    TestRunner:assertEqual(query_calls, 2, "tool runner issued initial + final calls")
    TestRunner:assertTrue(final.success, "tool runner success propagated")
    TestRunner:assertTrue(final.answer:find("Alice answer", 1, true) ~= nil,
        "tool runner final answer reaches callback")
end)

-- ============================================================
-- Gather mode (D2 — gather_then_generate_plan.md)
-- ============================================================

-- Shared helper: gather-mode config. enable_streaming=false keeps the status window
-- out of unit tests (the dialog path is UI-only); gather is also the schema default,
-- set explicitly here for clarity.
local function gatherConfig(extra)
    local features = {
        is_book_context = true,
        enable_streaming = false,
        -- The two-page test book always fits the whole-text budget; the round-based
        -- tests below opt out so the rounds they exercise still run.
        tool_whole_text = false,
    }
    for k, v in pairs(extra or {}) do features[k] = v end
    return { provider = "gemini", features = features }
end

local function searchCallAnswer(query)
    return {
        _tool_calls = true,
        calls = { { name = "search_text", args = { query = query } } },
        raw_assistant_turn = { role = "model", parts = {
            { functionCall = { name = "search_text", args = { query = query } } } } },
    }
end

local function doneAnswer()
    return {
        _tool_calls = true,
        calls = { { name = "done", args = {} } },
        raw_assistant_turn = { role = "model", parts = {
            { functionCall = { name = "done", args = {} } } } },
    }
end

twoSteps("gather: done triggers a fresh generate call with bundle, no tools", function()
    local calls = 0
    local gen_messages, gen_config
    local final
    local function query_fn(messages, config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, searchCallAnswer("Daisy"))
        elseif calls == 2 then
            callback(true, doneAnswer())
        else
            gen_messages, gen_config = messages, config
            callback(true, "The generated answer.")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "Where is Daisy?" } },
        config = gatherConfig(),
        ui = makeUi(),
        on_complete = function(success, answer, _err, _reasoning, provenance)
            final = { success = success, answer = answer, provenance = provenance }
        end,
    })
    TestRunner:assertEqual(calls, 3, "two gather rounds + one generate")
    TestRunner:assertTrue(gen_config.tools == nil, "generate request declares no tools")
    TestRunner:assertEqual(gen_config.features.enable_streaming, false,
        "generate keeps the user's streaming setting (not force-disabled)")
    -- Fresh history: no provider-native tool turns
    local has_tool_turn = false
    local bundle_idx, question_idx
    for i, m in ipairs(gen_messages) do
        if m.role == "tool" or (m.parts ~= nil) then has_tool_turn = true end
        if m.is_context and type(m.content) == "string"
            and m.content:find("Passages looked up in the text", 1, true) then
            bundle_idx = i
        end
        if m.role == "user" and not m.is_context then question_idx = i end
    end
    TestRunner:assertFalse(has_tool_turn, "generate history contains no tool turns")
    TestRunner:assertTrue(bundle_idx ~= nil, "bundle context message present")
    TestRunner:assertTrue(question_idx ~= nil and bundle_idx < question_idx,
        "bundle inserted before the user question")
    TestRunner:assertTrue(final.success, "gather flow completes successfully")
    TestRunner:assertEqual(final.answer, "The generated answer.",
        "answer text stays clean (no baked-in lookup note)")
    TestRunner:assertTrue(type(final.provenance) == "table"
        and type(final.provenance.book_tools) == "table"
        and final.provenance.book_tools.lookups == 1,
        "lookup count rides the provenance slot (5th arg)")
    TestRunner:assertTrue(type(final.provenance.book_tools.trace) == "table"
        and #final.provenance.book_tools.trace == 1,
        "per-lookup trace rides the provenance slot")
    TestRunner:assertTrue(final.provenance.web_search == nil,
        "tool-only provenance does not claim web search")
end)

twoSteps("gather: immediate done (zero lookups) → plain generate, no bundle/indicator", function()
    local calls = 0
    local gen_messages
    local final
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, doneAnswer())
        else
            gen_messages = messages
            callback(true, "Plain answer.")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "What do you think of the title?" } },
        config = gatherConfig(),
        ui = makeUi(),
        on_complete = function(_s, answer, _err, _reasoning, provenance)
            final = { answer = answer, provenance = provenance }
        end,
    })
    TestRunner:assertEqual(calls, 2, "one gather probe + one generate")
    for _i, m in ipairs(gen_messages) do
        TestRunner:assertFalse(type(m.content) == "string"
            and m.content:find("Passages looked up", 1, true) ~= nil,
            "no bundle message for a zero-lookup question")
    end
    TestRunner:assertEqual(final.answer, "Plain answer.", "answer text unchanged")
    TestRunner:assertTrue(final.provenance == nil,
        "no provenance when nothing was searched")
end)

twoSteps("gather: empty bundle note mentions web search when available", function()
    -- All lookups fail (unknown tool → ok=false → skipped by the bundle) so the
    -- honest "[Lookup note]" fires; with web search on it must not read as an
    -- instruction to skip searching.
    local function run(features_extra, provider)
        local calls = 0
        local gen_messages
        local function query_fn(messages, _config, callback)
            calls = calls + 1
            if calls == 1 then
                callback(true, {
                    _tool_calls = true,
                    calls = { { name = "bogus", args = {} } },
                    raw_assistant_turn = { role = "model", parts = {} },
                })
            elseif calls == 2 then
                callback(true, doneAnswer())
            else
                gen_messages = messages
                callback(true, "answer")
            end
        end
        local features = { is_book_context = true, tool_whole_text = false,
            enable_streaming = false }
        for k, v in pairs(features_extra or {}) do features[k] = v end
        runAllowed({
            query_fn = query_fn,
            messages = { { role = "user", content = "who were his parents?" } },
            config = { provider = provider or "anthropic", features = features },
            ui = makeUi(),
            on_complete = function() end,
        })
        for _i, m in ipairs(gen_messages or {}) do
            if m.is_context and type(m.content) == "string"
                and m.content:find("Lookup note", 1, true) then
                return m.content
            end
        end
        return nil
    end

    local with_web = run({ enable_web_search = true })
    TestRunner:assertTrue(with_web ~= nil, "note present with web on")
    TestRunner:assertTrue(with_web:find("Search the web", 1, true) ~= nil,
        "web-aware wording when web search is available")

    local without_web = run({ enable_web_search = false })
    TestRunner:assertTrue(without_web ~= nil, "note present with web off")
    TestRunner:assertTrue(without_web:find("Search the web", 1, true) == nil,
        "no web mention when web search is off")

    -- a provider whose web search is per model, on a config with no model set
    -- (the routine route): the note reads the model the request goes to, the
    -- provider's default (one model id per request; the sweep of 2026-11-06)
    local gemini_default = run({ enable_web_search = true }, "gemini")
    TestRunner:assertTrue(gemini_default ~= nil, "note present")
    TestRunner:assertTrue(gemini_default:find("Search the web", 1, true) ~= nil,
        "the default model's web search counts (a bare config.model read as none)")
end)

twoSteps("gather: done alongside lookups in one turn executes the lookups first", function()
    local calls = 0
    local gen_messages
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, {
                _tool_calls = true,
                calls = {
                    { name = "search_text", args = { query = "Daisy" } },
                    { name = "done", args = {} },
                },
                raw_assistant_turn = { role = "model", parts = {} },
            })
        else
            gen_messages = messages
            callback(true, "answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "Where is Daisy?" } },
        config = gatherConfig(),
        ui = makeUi(),
        on_complete = function() end,
    })
    TestRunner:assertEqual(calls, 2, "mixed done turn goes straight to generate")
    local has_bundle = false
    for _i, m in ipairs(gen_messages) do
        if type(m.content) == "string" and m.content:find("Passages looked up", 1, true) then
            has_bundle = true
        end
    end
    TestRunner:assertTrue(has_bundle, "the non-done lookups in the done turn reach the bundle")
end)

twoSteps("gather: budget exhaustion generates from what was gathered", function()
    local calls = 0
    local gen_messages
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls <= 6 then  -- the standard budget's rounds, never calls done
            callback(true, searchCallAnswer("q" .. calls))
        else
            gen_messages = messages
            callback(true, "capped answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "everything about everything" } },
        config = gatherConfig(),
        ui = makeUi(),
        on_complete = function() end,
    })
    TestRunner:assertEqual(calls, 7, "6 gather rounds (the standard budget) + generate")
    local has_bundle, has_tool_turn = false, false
    for _i, m in ipairs(gen_messages) do
        if type(m.content) == "string" and m.content:find("Passages looked up", 1, true) then
            has_bundle = true
        end
        if m.role == "tool" or m.parts ~= nil then has_tool_turn = true end
    end
    TestRunner:assertTrue(has_bundle, "bundle built from pre-cap lookups")
    TestRunner:assertFalse(has_tool_turn, "no tool-turn replay in generate history")
end)

twoSteps("gather: duplicate lookups deduplicate in the bundle", function()
    local calls = 0
    local gen_messages
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls <= 2 then
            -- Same query twice → identical formatted sections → one bundle section
            callback(true, searchCallAnswer("Daisy"))
        elseif calls == 3 then
            callback(true, doneAnswer())
        else
            gen_messages = messages
            callback(true, "answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "Where is Daisy?" } },
        config = gatherConfig(),
        ui = makeUi(),
        on_complete = function() end,
    })
    local bundle
    for _i, m in ipairs(gen_messages) do
        if type(m.content) == "string" and m.content:find("Passages looked up", 1, true) then
            bundle = m.content
        end
    end
    local _count_str, section_count = bundle:gsub("search_text: 1 query", "")
    TestRunner:assertEqual(section_count, 1, "identical sections appear once in the bundle")
end)

twoSteps("gather: tool notes ride the phase-2 context block as lookup limits", function()
    local calls = 0
    local gen_messages
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, searchCallAnswer("Daisy"))
        elseif calls == 2 then
            callback(true, doneAnswer())
        else
            gen_messages = messages
            callback(true, "answer")
        end
    end
    local ui = makeUi()
    ui.view.state.page = 1  -- reader on page 1 of 2, spoiler protection on by default
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "Where is Daisy?" } },
        config = gatherConfig(),
        ui = ui,
        on_complete = function() end,
    })
    local bundle
    for _i, m in ipairs(gen_messages) do
        if type(m.content) == "string" and m.content:find("Passages looked up", 1, true) then
            bundle = m.content
        end
    end
    TestRunner:assertTrue(bundle ~= nil, "bundle present")
    TestRunner:assertTrue(bundle:find("[Lookup limits]", 1, true) ~= nil, "lookup limits trailer present")
    TestRunner:assertTrue(bundle:find("pages 1-1 of 2 only", 1, true) ~= nil, "the range note is listed")
    TestRunner:assertTrue(bundle:find("only where it could change the answer", 1, true) ~= nil, "instruction to relay it only where it matters")
    local notes = BookToolRunner._collectNotes({ { executed = { { call = { name = "toc" },
        result = { notes = { "a", "b" }, queries = { { notes = { "b", "c" }, error = "The lookup budget for this call was spent" } }, results = { { notes = { "d" } } } } } } } })
    TestRunner:assertEqual(#notes, 5, "distinct notes across result, block and target levels, plus a block error")
    -- Routine caps never reach the reader's answer: no trailer when every note is routine.
    local routine = BookToolRunner._collectNotes({ { executed = { { call = { name = "search_text" },
        result = { queries = { { notes = {
            "Showing 12 of 42 hits for \"x\" (highest scoring first, at most 2 per page); total_hits is the exact count.",
            "page_summary lists the first 40 of 90 pages with hits.",
            "3 of the shown hits contain only some of the query words (match_type partial; the missing words are listed). Full matches rank above them.",
        } } }, results = { { notes = { "The passage was cut to 8000 characters; ask for fewer pages or a narrower target for the rest." } } } } } } } })
    TestRunner:assertEqual(#routine, 0, "routine notes filtered")
    TestRunner:assertEqual(BookToolRunner._lookupLimitsBlock({ { executed = { { call = { name = "search_text" },
        result = { notes = { "Showing 12 of 42 hits for \"x\" (highest scoring first, at most 2 per page); total_hits is the exact count." } } } } } }), nil, "no trailer for routine notes")
end)

TestRunner:test("summarizeToolCall: every lookup in the reader's words (B1070)", function()
    local function line(name, result, args)
        result.ok = result.ok ~= false
        return BookToolRunner._summarizeToolCall({ name = name, args = args }, result)
    end
    local function block(query, total, ...)
        local pages = {}
        for _idx, page in ipairs({ ... }) do pages[#pages + 1] = { page = page, count = 1 } end
        return { query = query, total_hits = total, page_summary = pages }
    end
    local function searched(...) return line("search_text", { query_count = select("#", ...), queries = { ... } }) end
    TestRunner:assertEqual(searched(block("toll ledger", 62, 13, 14, 15, 21, 22, 30, 31, 32)),
        'Looked for "toll ledger" (62 places, p. 13, 14, 15, 21, 22, 30, …)', "the first six pages")
    TestRunner:assertEqual(searched(block("bridge", 2, 9)), 'Looked for "bridge" (2 places, p. 9)')
    TestRunner:assertEqual(searched(block("bridge", 1, 9), block("ferry", 0)),
        'Looked for "bridge" (1 place, p. 9), "ferry" (not found)', "one lookup for two things is one line")
    TestRunner:assertEqual(searched(block("a", 0), block("b", 0), block("c", 0), block("d", 0), block("e", 0)),
        'Looked for "a" (not found), "b" (not found), "c" (not found), "d" (not found), …')
    TestRunner:assertEqual(searched({ query = "the of", error = "Every word of this query is very common." }),
        'Looked for "the of" (could not be searched)', "never as a word the text does not have")
    TestRunner:assertEqual(searched(block("50% of it", 1, 2)), 'Looked for "50% of it" (1 place, p. 2)')
    local alone = block("the ferry ledger", 2, 4, 9)
    alone.only_word = "ledger"
    TestRunner:assertEqual(searched(alone), 'Looked for "the ferry ledger" (only "ledger": 2 places, p. 4, 9)',
        "one word of it is not the whole of it (B1073)")

    local function range(a, b) return { range = { start_page = a, end_page = b } } end
    TestRunner:assertEqual(line("read_around", range(37, 37)), "Read page 37", "one page is no range")
    TestRunner:assertEqual(line("read_around", range(36, 38)), "Read pages 36–38")
    TestRunner:assertEqual(line("read_around", { results = { range(36, 38), range(52, 52), range(36, 38) } }),
        "Read pages 36–38, 52", "two passages of the same pages are read once")

    TestRunner:assertEqual(line("toc", { entry_count = 3 }), "Looked at the table of contents")
    TestRunner:assertEqual(line("toc", { entry_count = 3 }, { title_contains = " ", max_depth = 2 }), "Looked at the table of contents")
    TestRunner:assertEqual(line("toc", { entry_count = 1 }, { title_contains = "four archetypes" }),
        'Looked in the table of contents for "four archetypes"')
    TestRunner:assertEqual(line("toc", { entry_count = 0 }, { title_contains = "four archetypes" }),
        'Looked in the table of contents for "four archetypes" (not found)')
    for _idx, name in ipairs({ "search_text", "read_around", "toc", "made_up" }) do
        TestRunner:assertEqual(line(name, { ok = false, error = "search failed: attempt to index a nil value" }), "A lookup failed", name)
    end
end)

TestRunner:test("the window of a search and Sources & Lookups show no code words (B1070)", function()
    -- a real search, reading and contents list through the tools, as the window gets them
    local BookTools = require("koassistant.tools.book_tools")
    local ui = makeUi()
    ui.toc = { toc = { { title = "The Letter", page = 1, depth = 1 }, { title = "The Path", page = 2, depth = 1 } } }
    local tools = BookTools:new(ui, { enable_book_text_extraction = true, reading_scope = "full" })
    local lines = {}
    for _idx, call in ipairs({
        { name = "search_text", args = { queries = { "Daisy", "lighthouse" } } },
        { name = "read_around", args = { pages = { 1, 2 }, before_pages = 0, after_pages = 0 } },
        { name = "read_around", args = {} },
        { name = "toc", args = { title_contains = "path" } },
    }) do
        lines[#lines + 1] = BookToolRunner._summarizeToolCall(call, tools:execute(call.name, call.args))
    end
    TestRunner:assertEqual(table.concat(lines, "\n"), table.concat({
        'Looked for "Daisy" (1 place, p. 1), "lighthouse" (not found)',
        "Read pages 1, 2",
        "A lookup failed",
        'Looked in the table of contents for "path"',
    }, "\n"))
end)

twoSteps("gather: prose response in gather phase is accepted as the answer", function()
    local calls = 0
    local final
    local function query_fn(_messages, _config, callback)
        calls = calls + 1
        callback(true, "I ignored the gather protocol and just answered.")
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = gatherConfig(),
        ui = makeUi(),
        on_complete = function(success, answer) final = { success = success, answer = answer } end,
    })
    TestRunner:assertEqual(calls, 1, "no extra generate round for a prose answer")
    TestRunner:assertTrue(final.success, "prose answer accepted")
    TestRunner:assertEqual(final.answer, "I ignored the gather protocol and just answered.",
        "answer passed through unchanged (no indicator — no lookups ran)")
end)

twoSteps("gather: gather rounds declare the done tool; instructions injected", function()
    local calls = 0
    local gather_config
    local function query_fn(_messages, config, callback)
        calls = calls + 1
        if calls == 1 then
            gather_config = config
            callback(true, doneAnswer())
        else
            callback(true, "answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = gatherConfig(),
        ui = makeUi(),
        on_complete = function() end,
    })
    local has_done = false
    for _i, spec in ipairs(gather_config.tools.specs) do
        if spec.name == "done" then has_done = true end
    end
    TestRunner:assertTrue(has_done, "gather declarations include the done tool")
    TestRunner:assertEqual(gather_config.tools.mode, "ANY",
        "gather rounds force a tool call (mode ANY) so prose can't bypass streamed phase 2")
    TestRunner:assertEqual(gather_config.features.enable_streaming, false,
        "gather rounds are non-streaming")
    TestRunner:assertTrue(gather_config.system.text:find("GATHER PHASE", 1, true) ~= nil,
        "gather instructions injected")
end)

TestRunner:test("scope message names the book language and outlines the contents", function()
    local first_messages
    local calls = 0
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            first_messages = messages
            callback(true, doneAnswer())
        else
            callback(true, "answer")
        end
    end
    local ui = makeUi()
    ui.doc_props = { language = "de" }
    ui.toc = { toc = {
        { title = "Erster Teil", page = 1, depth = 1 },
        { title = "Kapitel 1", page = 1, depth = 2 },
        { title = "Zweiter Teil", page = 2, depth = 1 },
    } }
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "what happens in the garden?" } },
        config = gatherConfig({ book_text_language = "metadata" }),
        ui = ui,
        on_complete = function() end,
    })
    local scope_msg
    for _i, msg in ipairs(first_messages or {}) do
        if type(msg.content) == "string" and msg.content:find("[What you can look up]", 1, true) then
            scope_msg = msg
        end
    end
    TestRunner:assertTrue(scope_msg ~= nil, "scope message sent on round one")
    TestRunner:assertEqual(scope_msg.is_context, true, "rides as context")
    TestRunner:assertTrue(scope_msg.content:find("Language of the text: de.", 1, true) ~= nil, "language named")
    TestRunner:assertTrue(scope_msg.content:find("Write search_text queries in that language", 1, true) ~= nil, "query-language rule")
    TestRunner:assertTrue(scope_msg.content:find("Contents outline (3 of 3 entries", 1, true) ~= nil, "outline header")
    TestRunner:assertTrue(scope_msg.content:find("- Erster Teil > Kapitel 1 (pp. 1-1)", 1, true) ~= nil, "entry with parent path")
    TestRunner:assertTrue(scope_msg.content:find("- Zweiter Teil (pp. 2-2)", 1, true) ~= nil, "last entry within reach")

    -- Unknown language: the rule still rides, phrased as unknown.
    local plain = makeUi()
    first_messages = nil
    calls = 0
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = gatherConfig(),
        ui = plain,
        on_complete = function() end,
    })
    local found = false
    for _i, msg in ipairs(first_messages or {}) do
        if type(msg.content) == "string" and msg.content:find("[What you can look up]", 1, true) then
            found = true
            TestRunner:assertEqual(msg.content:find("Book text language:", 1, true), nil, "no language line when unknown")
            TestRunner:assertTrue(msg.content:find("Write search_text queries in the language the text is in", 1, true) ~= nil, "rule still rides")
            TestRunner:assertTrue(msg.content:find("This text has no table of contents.", 1, true) ~= nil, "no-TOC line")
        end
    end
    TestRunner:assertTrue(found, "scope message present")
end)

TestRunner:test("book text language: off by default, per-book override wins over global", function()
    local function scopeContent(extra_features, doc_values)
        local first_messages
        local calls = 0
        local function query_fn(messages, _config, callback)
            calls = calls + 1
            if calls == 1 then
                first_messages = messages
                callback(true, doneAnswer())
            else
                callback(true, "answer")
            end
        end
        local ui = makeUi()
        ui.doc_props = { language = "de" }
        if doc_values then
            ui.doc_settings = { readSetting = function(_self, key) return doc_values[key] end }
        end
        runAllowed({
            query_fn = query_fn,
            messages = { { role = "user", content = "hi" } },
            config = gatherConfig(extra_features),
            ui = ui,
            on_complete = function() end,
        })
        for _i, msg in ipairs(first_messages or {}) do
            if type(msg.content) == "string" and msg.content:find("[What you can look up]", 1, true) then
                return msg.content
            end
        end
    end
    local default = scopeContent({})
    TestRunner:assertEqual(default:find("Language of the text", 1, true), nil, "global default off: no language line")
    TestRunner:assertTrue(default:find("Write search_text queries in the language the text is in", 1, true) ~= nil, "rule rides anyway")
    local metadata = scopeContent({ book_text_language = "metadata" })
    TestRunner:assertTrue(metadata:find("Language of the text: de.", 1, true) ~= nil, "global from-metadata sends the recorded language")
    local per_book_off = scopeContent({ book_text_language = "metadata" }, { koassistant_book_text_language = "off" })
    TestRunner:assertEqual(per_book_off:find("Language of the text", 1, true), nil, "per-book off beats global on")
    local per_book_pick = scopeContent({}, { koassistant_book_text_language = "French" })
    TestRunner:assertTrue(per_book_pick:find("Language of the text: French.", 1, true) ~= nil, "per-book pick beats global off, by its English name")
    local per_book_typed = scopeContent({}, { koassistant_book_text_language = "German and Latin" })
    TestRunner:assertTrue(per_book_typed:find("Language of the text: German and Latin.", 1, true) ~= nil, "typed text rides as is")
end)

twoSteps("gather: a readable text that fits is sent whole, no rounds", function()
    local calls = 0
    local seen_messages, seen_config, final
    local function query_fn(messages, config, callback)
        calls = calls + 1
        seen_messages, seen_config = messages, config
        callback(true, "Answer from the text.")
    end
    local ui = makeUi()
    ui.view.state.page = 1  -- protection on: page 1 of 2 readable
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "who is mentioned in a letter?" } },
        config = gatherConfig({ tool_whole_text = true }),
        ui = ui,
        on_complete = function(_s, answer, _err, _reasoning, provenance)
            final = { answer = answer, provenance = provenance }
        end,
    })
    TestRunner:assertEqual(calls, 1, "one request: no gather round at all")
    TestRunner:assertTrue(seen_config.tools == nil, "phase 2 declares no tools")
    local block
    for _i, m in ipairs(seen_messages) do
        if type(m.content) == "string" and m.content:find("[The readable text, in full]", 1, true) then
            block = m
        end
    end
    TestRunner:assertTrue(block ~= nil, "whole-text block injected")
    TestRunner:assertEqual(block.is_context, true, "as context")
    TestRunner:assertTrue(block.content:find("Pages 1-1 of 2, up to the reader's current position", 1, true) ~= nil, "range line under protection")
    TestRunner:assertTrue(block.content:find("Daisy was mentioned in a letter", 1, true) ~= nil, "page 1 text present")
    TestRunner:assertEqual(block.content:find("garden path", 1, true), nil, "page 2 stays out of reach")
    TestRunner:assertEqual(final.answer, "Answer from the text.", "answer unchanged")
    TestRunner:assertTrue(type(final.provenance) == "table" and type(final.provenance.book_tools) == "table", "book provenance present")
    TestRunner:assertEqual(final.provenance.book_tools.lookups, 0, "zero lookups")
    TestRunner:assertEqual(final.provenance.book_tools.whole_text, true, "flagged as whole text")
    TestRunner:assertEqual(final.provenance.book_tools.trace[1], "Read the whole text up to your page (p. 1)", "its line")

    -- Full reach: the range line says so and both pages ride.
    calls = 0
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = gatherConfig({ tool_whole_text = true, spoiler_free_chat = false }),
        ui = makeUi(),
        on_complete = function(_success, _answer, _err, _reasoning, provenance) final.provenance = provenance end,
    })
    TestRunner:assertEqual(final.provenance.book_tools.trace[1], "Read the whole text")
    for _i, m in ipairs(seen_messages) do
        if type(m.content) == "string" and m.content:find("[The readable text, in full]", 1, true) then
            TestRunner:assertTrue(m.content:find("Pages 1-2, the whole text.", 1, true) ~= nil, "whole-book range line")
            TestRunner:assertTrue(m.content:find("garden path", 1, true) ~= nil, "page 2 included")
        end
    end

    -- Over the size: the search rounds run as before (Medium, 64,000 characters, an oversized page).
    calls = 0
    local big = makeUi()
    local filler = string.rep("word ", 14000)  -- 70,000 chars on page 1
    big.document.getPageText = function(_self, page) return page == 1 and filler or "second page" end
    local function rounds_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then callback(true, doneAnswer()) else callback(true, "answer") end
    end
    runAllowed({
        query_fn = rounds_fn,
        messages = { { role = "user", content = "hi" } },
        config = gatherConfig({ tool_whole_text = true, tool_lookup_effort = "quick", spoiler_free_chat = false }),
        ui = big,
        on_complete = function() end,
    })
    TestRunner:assertEqual(calls, 2, "text over the budget: a gather round ran, then phase 2")
end)

twoSteps("gather: the whole-text check stops extracting as soon as the budget is exceeded", function()
    -- A 300-page book of 1,000-character pages: the check must give up after ~65 pages,
    -- never walk the book (that froze the device on an 18k-page book).
    local extracted = 0
    local ui = makeUi()
    ui.document.info.number_of_pages = 300
    ui.document.getPageText = function(_self, _page)
        extracted = extracted + 1
        return string.rep("x", 1000)
    end
    ui.view.state.page = 300
    local calls = 0
    runAllowed({
        query_fn = function(_m, _c, cb)
            calls = calls + 1
            if calls == 1 then cb(true, doneAnswer()) else cb(true, "answer") end
        end,
        messages = { { role = "user", content = "hi" } },
        config = gatherConfig({ tool_whole_text = true, spoiler_free_chat = false }),
        ui = ui,
        on_complete = function() end,
    })
    TestRunner:assertEqual(calls, 2, "over budget: the rounds ran")
    -- (three more for how much a page holds, which the model is told)
    TestRunner:assertTrue(extracted <= 6, "three sampled pages decide it, pages extracted: " .. extracted)
    -- A huge range: the same three samples, never a walk.
    extracted = 0
    ui.document.info.number_of_pages = 5000
    ui.view.state.page = 5000
    calls = 0
    runAllowed({
        query_fn = function(_m, _c, cb)
            calls = calls + 1
            if calls == 1 then cb(true, doneAnswer()) else cb(true, "answer") end
        end,
        messages = { { role = "user", content = "hi" } },
        config = gatherConfig({ tool_whole_text = true, spoiler_free_chat = false }),
        ui = ui,
        on_complete = function() end,
    })
    TestRunner:assertTrue(extracted <= 6, "a 5,000-page range costs three samples, pages extracted: " .. extracted)
end)

TestRunner:test("gatherForAction: a readable text that fits is returned whole", function()
    local calls = 0
    local result, info_out
    BookToolRunner.gatherForAction({
        question = "Task: Explain",
        query_fn = function(_m, _c, callback) calls = calls + 1; callback(true, doneAnswer()) end,
        config = { provider = "gemini", features = { is_book_context = true, spoiler_free_chat = false } },
        ui = makeUi(),
        on_complete = function(bundle, info) result, info_out = bundle, info end,
    })
    TestRunner:assertEqual(calls, 0, "no gather request")
    TestRunner:assertTrue(type(result) == "string" and result:find("[The readable text, in full]", 1, true) ~= nil, "bundle is the text")
    TestRunner:assertTrue(result:find("garden path", 1, true) ~= nil, "both pages present")
    TestRunner:assertEqual(info_out.whole_text, true, "info flags whole text")
    TestRunner:assertEqual(info_out.tool_calls, 0, "no lookups")
end)

TestRunner:test("gatherForAction: a text returned whole is one piece, wherever its pages end (B1117)", function()
    local function wholeOf(document)
        local result
        BookToolRunner.gatherForAction({
            question = "Task: Explain",
            query_fn = function(_m, _c, callback) callback(true, doneAnswer()) end,
            config = { provider = "gemini", features = { is_book_context = true, spoiler_free_chat = false } },
            ui = { document = document, view = { state = { page = document.info.number_of_pages } } },
            on_complete = function(bundle) result = bundle end,
        })
        return result:match("in full%]\n\n(.-)\n\n%[End of the readable text%]")
    end
    local text = "The keeper held a lantern up. Then he left.\nNobody asked."
    TestRunner:assertEqual(wholeOf(require("paged_text_doc").new(text, { 0, 21, 35 })), text, "a book KOReader lays out")
    local pdf = require("mock_pdf").new({ { "The keeper held a lan-" }, { "tern up. Then he left." }, { "Nobody asked." } })
    TestRunner:assertEqual(wholeOf(pdf), text, "a PDF, a word of which stands on two pages")
end)

TestRunner:test("the whole-text size is the reader's setting, not the effort's (B402)", function()
    local L = BookToolRunner.wholeTextLimit
    TestRunner:assertEqual(L({}), 64000, "default: Medium")
    TestRunner:assertEqual(L({ tool_whole_text = true }), 64000, "the old switch's On reads as Medium")
    TestRunner:assertEqual(L({ tool_whole_text = false }), nil, "the old switch's Off stays Off")
    TestRunner:assertEqual(L({ tool_whole_text = "small" }), 16000, "Small")
    TestRunner:assertEqual(L({ tool_whole_text = "large" }), 128000, "Large")
    TestRunner:assertEqual(L({ tool_whole_text = true, tool_lookup_effort = "thorough" }), 64000, "effort no longer raises it")
    TestRunner:assertEqual(BookToolRunner.budgetFor({ tool_lookup_effort = "thorough" }).whole_chars, nil, "budgets carry no size")
    -- The settings row offers exactly the values the runner reads, Medium by default.
    local f = assert(io.open(package.searchpath("koassistant.ui.settings_schema", package.path), "r"))
    local schema = f:read("*a")
    f:close()
    local row = schema:match('id = "tool_whole_text",(.-)\n                        },')
    TestRunner:assertTrue(row ~= nil, "the settings row")
    local values = {}
    for v in row:gmatch("{ value = ([^,]+),") do values[#values + 1] = v end
    TestRunner:assertEqual(table.concat(values, " "), 'false "small" true "large"', "Off, Small, Medium, Large")
    TestRunner:assertTrue(row:find("default = true,", 1, true) ~= nil, "Medium by default")
end)

-- Two pages of 6,000 characters: inside every size from Medium up, over a small plan.
local function bigUi()
    local ui = makeUi()
    local page = string.rep("word ", 1200)
    ui.document.getPageText = function(_self, p) return p <= 2 and page or "" end
    return ui
end

local function wholeTextSent(config, ui)
    local calls, sent = 0, false
    runAllowed({
        query_fn = function(messages, _c, cb)
            calls = calls + 1
            for _i, m in ipairs(messages) do
                if type(m.content) == "string" and m.content:find("[The readable text, in full]", 1, true) then
                    sent = true
                end
            end
            if calls == 1 and not sent then cb(true, doneAnswer()) else cb(true, "answer") end
        end,
        messages = { { role = "user", content = "hi" } },
        config = config,
        ui = ui,
        on_complete = function() end,
    })
    return sent, calls
end

twoSteps("a text the model's known limits cannot take is searched instead (B402)", function()
    local ModelConstraints = require("koassistant.request.model_constraints")
    local RateLimits = require("koassistant.request.rate_limits")
    local cfg = gatherConfig({ tool_whole_text = true, spoiler_free_chat = false })
    local model = ModelConstraints.dispatchModel(cfg)
    TestRunner:assertTrue(model ~= nil, "the dispatch model")
    TestRunner:assertEqual((wholeTextSent(cfg, bigUi())), true, "no known limit: sent whole")

    -- A per-minute plan this session learned: 2,000 tokens leave no room for 12,000 characters.
    RateLimits.record("gemini", model, { limit_tokens = 2000 }, "header")
    local sent, calls = wholeTextSent(gatherConfig({ tool_whole_text = true, spoiler_free_chat = false }), bigUi())
    TestRunner:assertEqual(sent, false, "over the plan: not sent")
    TestRunner:assertEqual(calls, 2, "the search rounds ran instead")
    TestRunner:assertEqual((wholeTextSent(gatherConfig({ tool_whole_text = true, spoiler_free_chat = false }), makeUi())), true,
        "a text that fits the plan still goes whole")
    RateLimits.forget("gemini", model)

    -- A window that a refusal named, counted as a request is (three bytes a token): the
    -- text alone would pass for less than nine tenths of it, but leaves no room for an answer.
    local Overrides, saved_storage = require("koassistant.request.model_overrides"), package.loaded["datastorage"]
    package.loaded["datastorage"] = { getSettingsDir = function() return "/nonexistent/koa_runner_window" end }
    Overrides._setDerivedForTests({ version = 1 })
    ModelConstraints.learnWindow("gemini", model, 4500)
    TestRunner:assertTrue(not ModelConstraints.checkContextWindow("gemini", model, 12000), "the premise: no warning")
    sent = wholeTextSent(gatherConfig({ tool_whole_text = true, spoiler_free_chat = false }), bigUi())
    Overrides._setDerivedForTests(false)
    package.loaded["datastorage"] = saved_storage
    TestRunner:assertEqual(sent, false, "past the window a refusal named: not sent")

    -- The model's context window.
    local windows = ModelConstraints._context_windows.gemini
    local saved = windows[model]
    windows[model] = 2000
    TestRunner:assertEqual((wholeTextSent(gatherConfig({ tool_whole_text = true, spoiler_free_chat = false }), bigUi())), false,
        "over the context window: not sent")
    windows[model] = saved
    TestRunner:assertEqual((wholeTextSent(gatherConfig({ tool_whole_text = true, spoiler_free_chat = false }), bigUi())), true,
        "restored")
end)

twoSteps("the readable text sits right after the opening context, the same place every turn (B402)", function()
    local seen
    local function query_fn(messages, _c, cb) seen = messages; cb(true, "answer") end
    local opening = { role = "user", content = "[Context]\nBook: A\n\n[User Question]\nwho writes letters?", is_context = true }
    local spoiler = { role = "user", content = "The reader is currently at 50%.", is_context = true }
    local function run(messages)
        runAllowed({ query_fn = query_fn, messages = messages,
            config = gatherConfig({ tool_whole_text = true }), ui = makeUi(), on_complete = function() end })
        return seen
    end
    local function isText(m) return m and type(m.content) == "string" and m.content:find("[The readable text, in full]", 1, true) end
    -- Turn 1: the opening, the text, then the live spoiler line, last as it should be.
    local t1 = run({ opening, spoiler })
    TestRunner:assertEqual(t1[1].content, opening.content, "turn 1: the opening first")
    TestRunner:assertTrue(isText(t1[2]), "turn 1: the text second")
    TestRunner:assertEqual(t1[3].content, spoiler.content, "turn 1: the spoiler line last")
    -- Turn 2: the same prefix (opening, text), then the exchange, the new question, the line.
    local t2 = run({ opening, { role = "assistant", content = "a letter writer" },
        { role = "user", content = "and who reads them?" }, spoiler })
    TestRunner:assertEqual(t2[1].content, opening.content, "turn 2: the opening first")
    TestRunner:assertTrue(isText(t2[2]), "turn 2: the text in the same place")
    TestRunner:assertEqual(t2[2].content, t1[2].content, "turn 2: the same text, so the prefix repeats")
    TestRunner:assertEqual(t2[4].content, "and who reads them?", "turn 2: the new question after the exchange")
    TestRunner:assertEqual(t2[5].content, spoiler.content, "turn 2: the spoiler line last")
    -- No opening context message: the text goes before the newest question, as before.
    local plain = run({ { role = "user", content = "hi" } })
    TestRunner:assertTrue(isText(plain[1]), "no opening context: before the question")
    TestRunner:assertEqual(plain[2].content, "hi", "the question after it")
end)

twoSteps("a page turn changes only the end of the text, so its start stays cached (B402)", function()
    local seen
    local function query_fn(messages, _c, cb) seen = messages; cb(true, "answer") end
    local function blockAt(page)
        local ui = makeUi()
        ui.view.state.page = page  -- protection on: the text ends at the reader's page
        runAllowed({ query_fn = query_fn, messages = { { role = "user", content = "hi" } },
            config = gatherConfig({ tool_whole_text = true }), ui = ui, on_complete = function() end })
        for _i, m in ipairs(seen) do
            if type(m.content) == "string" and m.content:find("[The readable text, in full]", 1, true) then
                return m.content
            end
        end
    end
    local at1, at2 = blockAt(1), blockAt(2)
    TestRunner:assertTrue(at1 ~= nil and at2 ~= nil, "both turns read the text whole")
    TestRunner:assertTrue(at2:find("garden path", 1, true) ~= nil, "the later turn reaches the new page")
    -- Byte for byte the same up to the end of the text read before: a cached prefix
    local _s, page1_end = at1:find("Daisy was mentioned in a letter.", 1, true)
    TestRunner:assertEqual(at2:sub(1, page1_end), at1:sub(1, page1_end), "the shared start covers page 1's text")
    TestRunner:assertTrue(at1:find("Pages 1-1 of 2", page1_end, true) ~= nil, "the page range comes after the text")
end)

twoSteps("gather: zero lookups leave a note saying the book was not consulted", function()
    local calls = 0
    local gen_messages
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, doneAnswer())
        else
            gen_messages = messages
            callback(true, "From memory.")
        end
    end
    local ui = makeUi()
    ui.view.state.page = 1  -- reader on page 1 of 2, protection on: one page within reach
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "what does this book say about gardens?" } },
        config = gatherConfig(),
        ui = ui,
        on_complete = function() end,
    })
    local note
    for _i, m in ipairs(gen_messages or {}) do
        if type(m.content) == "string" and m.content:find("[Lookup note]", 1, true) then
            note = m
        end
    end
    TestRunner:assertTrue(note ~= nil, "note injected into phase 2")
    TestRunner:assertEqual(note.is_context, true, "as context")
    TestRunner:assertTrue(note.content:find("no lookups were made", 1, true) ~= nil, "says nothing was looked up")
    TestRunner:assertTrue(note.content:find("Only pages 1-1 of 2 were within reach", 1, true) ~= nil, "names the reach under protection")
    TestRunner:assertTrue(note.content:find("comes from general knowledge", 1, true) ~= nil, "asks for the disclosure")
    -- Full reach: the note still says the text was not consulted, without a range clause.
    calls, gen_messages = 0, nil
    local full = makeUi()
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "what does this book say about gardens?" } },
        config = gatherConfig({ spoiler_free_chat = false }),
        ui = full,
        on_complete = function() end,
    })
    for _i, m in ipairs(gen_messages or {}) do
        if type(m.content) == "string" and m.content:find("[Lookup note]", 1, true) then
            TestRunner:assertEqual(m.content:find("within reach", 1, true), nil, "no range clause at full reach")
        end
    end
end)

-- ============================================================
-- Per-chat activation (D1) — _tools_active override
-- ============================================================

TestRunner:test("shouldUse: session checkbox overrides the posture both ways", function()
    -- posture auto, session explicitly unchecked → off
    local cfg = { provider = "gemini", features = {
        is_book_context = true, enable_book_text_extraction = true,
        tools_posture = "auto", _tools_active = false } }
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()),
        "explicit session false wins over posture auto")
    -- posture manual (unchecked default), session explicitly checked → on
    cfg = { provider = "gemini", features = {
        is_book_context = true, enable_book_text_extraction = true,
        tools_posture = "manual", _tools_active = true } }
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, makeUi()),
        "explicit session true wins over posture manual")
    -- session true still can't bypass capability/consent gates
    cfg = { provider = "perplexity", model = "sonar-pro", features = {
        is_book_context = true, enable_book_text_extraction = true, _tools_active = true } }
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()),
        "session checkbox never bypasses capability gates")
end)

TestRunner:test("sessionEligible: capability+consent+document, independent of activation", function()
    -- eligible despite posture manual (that's the point — the checkbox needs to render)
    local cfg = { provider = "gemini", features = {
        tools_posture = "manual", enable_book_text_extraction = true } }
    TestRunner:assertTrue(BookToolRunner.sessionEligible(cfg, makeUi()),
        "eligible with consent + capable provider even when posture is manual")
    -- reason returns (drive the smart-retrieval row's grayed-out labels)
    local ok_r, why = BookToolRunner.sessionEligible(
        { provider = "perplexity", model = "sonar-pro",
          features = { enable_book_text_extraction = true } }, makeUi())
    TestRunner:assertFalse(ok_r, "incapable provider ineligible")
    TestRunner:assertEqual(why, "provider", "provider reason reported")
    ok_r, why = BookToolRunner.sessionEligible(
        { provider = "gemini", features = {} }, makeUi())
    TestRunner:assertEqual(why, "consent", "consent reason reported")
    ok_r, why = BookToolRunner.sessionEligible(
        { provider = "gemini", features = { enable_book_text_extraction = true } }, nil)
    TestRunner:assertEqual(why, "no_book", "no-book reason reported")
    -- not eligible without extraction consent
    cfg = { provider = "gemini", features = { tools_posture = "auto" } }
    TestRunner:assertFalse(BookToolRunner.sessionEligible(cfg, makeUi()),
        "not eligible without extraction consent")
    -- not eligible without an open document
    cfg = { provider = "gemini", features = { enable_book_text_extraction = true } }
    TestRunner:assertFalse(BookToolRunner.sessionEligible(cfg, nil),
        "not eligible without a ui/document")
end)

TestRunner:test("offered while book text is on Ask, also after a 'Continue without' (B964)", function()
    local offer = { offer = true }
    -- (a search in two steps: the web search is on)
    local cfg = { provider = "gemini", features = { is_book_context = true, _tools_active = true, enable_web_search = true } }
    TestRunner:assertFalse(BookToolRunner.sessionEligible(cfg, makeUi()), "on Ask a search does not run")
    TestRunner:assertTrue(BookToolRunner.sessionEligible(cfg, makeUi(), offer), "and is offered")
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi()), "the request itself: not without the answer")
    TestRunner:assertTrue(BookToolRunner.shouldUse(cfg, makeUi(), offer), "a reply that would search, once allowed")
    -- declined for one request: the button is there for the next
    local Gates = require("koassistant.request.privacy_gates")
    local ui = makeUi()
    cfg.features._data_once = { book = ui.document.file, kinds = { book_text = false } }
    local state, layer = Gates.resolve("book_text", Gates.context(cfg.features, "gemini", { path = ui.document.file, ui = ui }))
    TestRunner:assertEqual(tostring(state) .. " " .. tostring(layer), "never once", "what a decline is")
    TestRunner:assertFalse(BookToolRunner.sessionEligible(cfg, ui))
    TestRunner:assertTrue(BookToolRunner.sessionEligible(cfg, ui, offer))
    -- Never is Never
    cfg.features._data_once = nil
    cfg.features.enable_book_text_extraction = "never"
    local ok, why = BookToolRunner.sessionEligible(cfg, makeUi(), offer)
    TestRunner:assertFalse(ok)
    TestRunner:assertEqual(why, "consent")
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi(), offer))
    -- and the reader's own Off is Off
    cfg.features.enable_book_text_extraction = nil
    cfg.features._tools_active = false
    TestRunner:assertFalse(BookToolRunner.shouldUse(cfg, makeUi(), offer))
end)

TestRunner:test("words selected in a window are searched for in that window's book, or nowhere (B964)", function()
    local ui = makeUi()
    ui.document.file = ui.document.file or "/books/open.epub"
    local function eligible(features)
        features.enable_book_text_extraction = true
        local ok, why = BookToolRunner.sessionEligible({ provider = "gemini", features = features }, ui)
        return ok and "yes" or why
    end
    TestRunner:assertEqual(eligible({}), "yes", "words of the open book")
    TestRunner:assertEqual(eligible({ _xray_entry_book = ui.document.file }), "yes", "the open book, by name")
    TestRunner:assertEqual(eligible({ _xray_entry_book = "/books/other.epub" }), "no_book", "another book's window")
    TestRunner:assertEqual(eligible({ _xray_entry_book = false }), "no_book", "a window of no book")
    -- a request about a book goes by the book it names
    TestRunner:assertEqual(eligible({ is_book_context = true, _xray_entry_book = "/books/other.epub",
        book_metadata = { file = ui.document.file } }), "yes")
end)

TestRunner:test("isOn: the chat's own On or Off, else the open book's default", function()
    local function ds(value) return { doc_settings = { readSetting = function() return value end } } end
    local function on(features, ui)
        return BookToolRunner.isOn({ provider = "anthropic", model = "claude-sonnet-5-6", features = features }, ui)
    end
    TestRunner:assertTrue(on({ enable_book_tools = true }, nil))
    TestRunner:assertFalse(on({ enable_book_tools = false }, nil))
    TestRunner:assertFalse(on({ enable_book_tools = true }, ds(false)), "the book's own value")
    TestRunner:assertTrue(on({ _tools_active = true }, ds(false)), "the chat's")
    TestRunner:assertFalse(on({ enable_book_tools = true, _tools_active = false }, nil))
    TestRunner:assertEqual(BookToolRunner.isOn(nil, nil), require("koassistant.core.constants").TEXT_SEARCH_DEFAULT,
        "nothing known: what it ships as")
end)

TestRunner:test("isOn: an action whose request looks things up itself, whatever the switches say", function()
    TestRunner:assertTrue(BookToolRunner.isOn({ features = { _tool_task = { scope = "full" }, _tools_active = false,
        _no_search_yet = true } }, nil))
end)

TestRunner:test("oneConversation: where a search is one conversation, and where it takes two steps", function()
    local function one(provider, model, more, opts)
        local config = { provider = provider, model = model, features = {}, enable_web_search = false }
        for key, value in pairs(more or {}) do config[key] = value end
        return BookToolRunner.oneConversation(config, opts)
    end
    for _idx, case in ipairs({
        { "anthropic", "claude-haiku-5-5", true }, { "openai", "gpt-6-luna", true }, { "deepseek", "deepseek-flash", true },
        { "gemini", "gemini-3.8-flash", true }, { "ollama", "llama3", true }, { "custom_mine", "m", true },
        -- their requests lose their thinking when tools are declared
        { "kimi", "kimi-k3.1-pro", false }, { "qwen", "qwen3.7-plus", false },
    }) do
        TestRunner:assertEqual(one(case[1], case[2]), case[3], case[1])
    end
    -- with the web on: only where one request holds the provider's own search beside our tools
    for _idx, case in ipairs({
        { "anthropic", "claude-haiku-5-5", true }, { "openai", "gpt-6-luna", true },
        { "gemini", "gemini-3.8-flash", false }, { "deepseek", "deepseek-flash", false }, { "openrouter", "x/y", false },
    }) do
        TestRunner:assertEqual(one(case[1], case[2], { enable_web_search = true }), case[3], case[1] .. " and the web")
        TestRunner:assertEqual(one(case[1], case[2], nil, { web = true }), case[3], case[1] .. " and the web, said by the caller")
    end
    TestRunner:assertTrue(one("gemini", "gemini-3.8-flash", { enable_web_search = true }, { web = false }))
    -- an answer that is data
    TestRunner:assertFalse(one("anthropic", "claude-haiku-5-5", { features = { plain_streaming = true } }), "an X-Ray")
    TestRunner:assertFalse(one("anthropic", "claude-haiku-5-5", { features = { hidden_streaming = true } }), "a quiz")
    TestRunner:assertFalse(one("anthropic", "claude-haiku-5-5", nil, { data = true }), "said by the caller")
    TestRunner:assertTrue(one("anthropic", "claude-haiku-5-5", { features = { hidden_streaming = true } }, { data = false }))
    -- the one switch
    BookToolRunner.ONE_CONVERSATION = false
    local off = one("anthropic", "claude-haiku-5-5")
    BookToolRunner.ONE_CONVERSATION = true
    TestRunner:assertFalse(off, "the switch")
end)

TestRunner:test("one conversation: what its requests keep of the chat's own, and what they share", function()
    local offer = function() end
    local seen = {}
    local function query_fn(_messages, config, callback)
        seen[#seen + 1] = config
        if #seen == 1 then
            callback(true, { _tool_calls = true, calls = { { id = "t1", name = "toc", args = {} } },
                raw_assistant_turn = { role = "assistant", content = { { type = "tool_use", id = "t1", name = "toc", input = {} } } } })
        else
            callback(true, "Two parts.")
        end
    end
    local config = { provider = "anthropic", model = "claude-haiku-5-5", enable_web_search = true, _background = offer,
        system = { text = "Be brief.", one_shot = true },
        features = { is_book_context = true, tool_whole_text = false, enable_streaming = true, spoiler_free_chat = false } }
    runAllowed({ query_fn = query_fn, messages = { { role = "user", content = "How many parts?" } },
        config = config, ui = makeUi(), on_complete = function() end })
    TestRunner:assertEqual(#seen, 2)
    for i, sent in ipairs(seen) do
        TestRunner:assertEqual(sent.enable_web_search, true, "the web, request " .. i)
        TestRunner:assertEqual(sent.features.enable_streaming, true, "streamed, request " .. i)
        TestRunner:assertEqual(sent._background, offer, "may leave its window, request " .. i)
        TestRunner:assertEqual(sent.system.one_shot, nil, "another request follows: its start is kept in the cache")
        TestRunner:assertEqual(sent.tools.mode, "AUTO", "the model decides, request " .. i)
    end
    TestRunner:assertEqual(seen[1]._lookups(), seen[2]._lookups(), "one table for all of them")
    TestRunner:assertEqual(config.system.one_shot, true, "the chat's own settings are left alone")
    TestRunner:assertEqual(config.tools, nil)
end)

TestRunner:test("a book that was closed meanwhile: the lookup says so, and the model answers", function()
    local ui, results = makeUi(), nil
    local calls = 0
    runAllowed({
        query_fn = function(messages, _config, callback)
            calls = calls + 1
            if calls == 1 then
                ui.document = nil
                callback(true, { _tool_calls = true, calls = { { id = "t1", name = "search_text", args = { query = "Daisy" } } },
                    raw_assistant_turn = { role = "assistant", content = { { type = "tool_use", id = "t1", name = "search_text", input = {} } } } })
            else
                results = messages[#messages].content[1].content
                callback(true, "I could not look.")
            end
        end,
        messages = { { role = "user", content = "Where is Daisy?" } },
        config = { provider = "anthropic", features = { is_book_context = true, tool_whole_text = false } },
        ui = ui, on_complete = function() end,
    })
    TestRunner:assertEqual(calls, 2)
    TestRunner:assertTrue(tostring(results):find("the text is no longer open", 1, true) ~= nil, tostring(results))
end)

TestRunner:test("cancel method sets cancelled flag", function()
    BookToolRunner._cancelled = false
    BookToolRunner.cancel()
    TestRunner:assertTrue(BookToolRunner._cancelled, "cancel sets the flag")
    -- run() resets the flag
    local function query_fn(_messages, _config, callback)
        callback(true, "ok")
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "test" } },
        config = { provider = "gemini", features = { is_book_context = true } },
        ui = makeUi(),
        on_complete = function() end,
    })
    TestRunner:assertFalse(BookToolRunner._cancelled, "run resets cancelled flag")
end)

-- ============================================================
-- Lookup-effort budgets (tools_ux_plan.md §2)
-- ============================================================

TestRunner:test("budgetFor maps the effort dial; unknown/missing fall back to standard", function()
    local q = BookToolRunner.budgetFor({ tool_lookup_effort = "quick" })
    TestRunner:assertEqual(q.turns, 2, "quick turns")
    TestRunner:assertEqual(q.calls, 4, "quick calls")
    TestRunner:assertEqual(q.bundle_chars, 32000, "quick bundle")
    local st = BookToolRunner.budgetFor({})
    TestRunner:assertEqual(st.turns, 6, "standard turns (default)")
    TestRunner:assertEqual(st.calls, 8, "standard calls (default)")
    TestRunner:assertEqual(st.bundle_chars, 32000, "standard bundle")
    local th = BookToolRunner.budgetFor({ tool_lookup_effort = "thorough" })
    TestRunner:assertEqual(th.turns, 10, "thorough turns")
    TestRunner:assertEqual(th.calls, 16, "thorough calls")
    TestRunner:assertEqual(th.bundle_chars, 48000, "thorough bundle")
    local bogus = BookToolRunner.budgetFor({ tool_lookup_effort = "extreme" })
    TestRunner:assertEqual(bogus.calls, 8, "unknown effort value falls back to standard")
    TestRunner:assertEqual(BookToolRunner.budgetFor(nil).calls, 8, "nil features falls back to standard")
end)

twoSteps("gather instructions state the total lookup budget", function()
    local first_config
    local function query_fn(_messages, config, callback)
        if not first_config then
            first_config = config
            callback(true, {
                _tool_calls = true,
                calls = { { name = "done", args = {} } },
                raw_assistant_turn = { role = "model", parts = {} },
            })
        else
            callback(true, "answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    TestRunner:assertTrue(
        first_config.system.text:find("You may use at most 8 lookups in total, across at most 6 rounds.", 1, true) ~= nil,
        "standard budget stated in the gather instructions")

    first_config = nil
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = { provider = "gemini",
            features = { is_book_context = true, tool_lookup_effort = "quick", tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    TestRunner:assertTrue(
        first_config.system.text:find("You may use at most 4 lookups in total, across at most 2 rounds.", 1, true) ~= nil,
        "quick budget stated in the gather instructions")
end)

TestRunner:test("what is left of the budget: lookups and rounds, and that the next round is the last (B992)", function()
    local budget = BookToolRunner.budgetFor({})
    TestRunner:assertEqual(BookToolRunner._budgetLeft(budget, 2, 3), "5 of 8 lookups and 4 of 6 rounds remaining",
        "both are told")
    local last = BookToolRunner._budgetLeft(budget, 5, 6)
    TestRunner:assertTrue(last:find("2 of 8 lookups and 1 of 6 rounds remaining. The next round is the last one", 1, true) == 1,
        "the last round is announced: " .. last)
    TestRunner:assertEqual(BookToolRunner._budgetLeft(budget, 6, 9), "0 of 8 lookups and 0 of 6 rounds remaining",
        "never below nothing")
end)

twoSteps("the round's last tool result carries the remaining lookup budget", function()
    local calls = 0
    local second_round_messages
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            callback(true, {
                _tool_calls = true,
                calls = { { name = "search_text", args = { query = "Daisy" } } },
                raw_assistant_turn = { role = "model", parts = {
                    { functionCall = { name = "search_text", args = { query = "Daisy" } } } } },
            })
        elseif calls == 2 then
            second_round_messages = messages
            callback(true, {
                _tool_calls = true,
                calls = { { name = "done", args = {} } },
                raw_assistant_turn = { role = "model", parts = {} },
            })
        else
            callback(true, "answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "Where is Daisy?" } },
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function() end,
    })
    local budget_note
    for _idx, m in ipairs(second_round_messages or {}) do
        if m.role == "tool" and m.parts then
            for _jdx, part in ipairs(m.parts) do
                local resp = part.functionResponse and part.functionResponse.response
                if type(resp) == "table" and resp.lookup_budget then
                    budget_note = resp.lookup_budget
                end
            end
        end
    end
    TestRunner:assertEqual(budget_note, "7 of 8 lookups and 5 of 6 rounds remaining",
        "remaining budget rides the round's last tool result")
end)

twoSteps("quick effort caps the gather loop at 2 turns", function()
    local calls = 0
    local final_answer, final_provenance
    local function query_fn(_messages, _config, callback)
        calls = calls + 1
        if calls <= 2 then
            -- never call done: only the budget can end the gather phase
            callback(true, {
                _tool_calls = true,
                calls = { { name = "search_text", args = { query = "rabbit" } } },
                raw_assistant_turn = { role = "model", parts = {
                    { functionCall = { name = "search_text", args = { query = "rabbit" } } } } },
            })
        else
            callback(true, "capped answer")
        end
    end
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "hi" } },
        config = { provider = "gemini",
            features = { is_book_context = true, tool_lookup_effort = "quick", tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function(_success, answer, _err, _reasoning, provenance)
            final_answer = answer
            final_provenance = provenance
        end,
    })
    TestRunner:assertEqual(calls, 3, "2 gather rounds + 1 generate call under the quick budget")
    TestRunner:assertEqual(final_answer, "capped answer", "clean answer from phase 2 (no baked note)")
    TestRunner:assertTrue(type(final_provenance) == "table"
        and final_provenance.book_tools and final_provenance.book_tools.lookups == 2,
        "provenance lookups reflect the capped session")
end)

-- ============================================================
-- gatherForAction (D3 smart retrieval — tools_ux_plan.md §4)
-- ============================================================

TestRunner:test("gatherForAction: search then done returns the bundle and call count", function()
    local calls = 0
    local first_config
    local function query_fn(_messages, config, callback)
        calls = calls + 1
        if calls == 1 then
            first_config = config
            callback(true, {
                _tool_calls = true,
                calls = { { name = "search_text", args = { query = "Daisy" } } },
                raw_assistant_turn = { role = "model", parts = {
                    { functionCall = { name = "search_text", args = { query = "Daisy" } } } } },
            })
        else
            callback(true, {
                _tool_calls = true,
                calls = { { name = "done", args = {} } },
                raw_assistant_turn = { role = "model", parts = {} },
            })
        end
    end
    local got_bundle, got_info
    BookToolRunner.gatherForAction({
        question = "Task: Explain in Context\n\nSelected passage:\nDaisy",
        query_fn = query_fn,
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function(bundle, info) got_bundle, got_info = bundle, info end,
    })
    TestRunner:assertEqual(calls, 2, "two gather rounds, no generate phase")
    TestRunner:assertTrue(type(got_bundle) == "string" and #got_bundle > 0, "bundle returned")
    TestRunner:assertTrue(got_bundle:find("Daisy", 1, true) ~= nil, "bundle carries the hit")
    TestRunner:assertEqual(got_info.tool_calls, 1, "lookup count reported")
    TestRunner:assertTrue(first_config.system.text:find("GATHER PHASE", 1, true) ~= nil,
        "gather instructions used")
    TestRunner:assertEqual(first_config.tools.mode, "ANY", "gather rounds force a tool call")
end)

-- Six pages in three chapters, the reader on the last one
local function chaptersUi(page_text)
    local ui = makeUi()
    local pages = {
        "Alice hides the letter in the hall.",
        "The garden is dark. Daisy finds the letter.",
        "A lantern burns in the garden.",
        "The letter is read aloud in the cellar.",
        "Nobody speaks of the letter.",
        "The end.",
    }
    ui.document.info.number_of_pages = #pages
    ui.document.getPageText = page_text or function(_self, page) return pages[page] or "" end
    ui.view.state.page = 6
    ui.toc = { toc = {
        { title = "The Hall", page = 1, depth = 1 },
        { title = "The Garden", page = 2, depth = 1 },
        { title = "The Cellar", page = 4, depth = 1 },
    } }
    return ui
end

TestRunner:test("gatherForAction: a picked part is all its search can read (B148)", function()
    local first_messages, first_config, second_messages
    local calls = 0
    local config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false,
        spoiler_free_chat = true, _tool_reading_scope = { start_page = 2, end_page = 3 } } }
    local bundle, info
    BookToolRunner.gatherForAction({
        question = "Task: Explain",
        query_fn = function(messages, round_config, callback)
            calls = calls + 1
            if calls == 1 then
                first_messages, first_config = messages, round_config
                callback(true, searchCallAnswer("letter"))
            else
                second_messages = messages
                callback(true, doneAnswer())
            end
        end,
        config = config,
        ui = chaptersUi(),
        on_complete = function(b, i) bundle, info = b, i end,
    })
    TestRunner:assertEqual(calls, 2, "one round of lookups, then done")
    TestRunner:assertEqual(info.tool_calls, 1)
    TestRunner:assertEqual(config.features._tool_reading_scope, nil, "consumed: no later session reads by it")
    -- what the model is told it may read
    local system = first_config.system.text
    TestRunner:assertTrue(system:find("only read the part of the document the user chose for this task", 1, true) ~= nil, "in the instructions")
    TestRunner:assertEqual(system:find("current reading position", 1, true), nil, "nothing of the reader's place")
    TestRunner:assertEqual(system:find("the entire document", 1, true), nil, "nor of the whole document")
    local scope_message
    for _idx, message in ipairs(first_messages) do
        if type(message.content) == "string" and message.content:find("[What you can look up]", 1, true) then
            scope_message = message.content
        end
    end
    TestRunner:assertTrue(scope_message:find("Readable page range: 2-3, the part of the text the reader chose for this task.", 1, true) ~= nil, scope_message)
    TestRunner:assertTrue(scope_message:find("- The Garden (pp. 2-3)", 1, true) ~= nil, scope_message)
    TestRunner:assertEqual(scope_message:find("The Cellar", 1, true), nil, "the chapters beside it are counted")
    TestRunner:assertTrue(scope_message:find("2 entries stand outside the chosen part and are not listed.", 1, true) ~= nil, scope_message)
    -- what the search found
    TestRunner:assertTrue(second_messages ~= nil)
    TestRunner:assertTrue(bundle:find("Daisy finds the letter.", 1, true) ~= nil, bundle)
    for _idx, outside in ipairs({ "Alice hides", "read aloud", "Nobody speaks" }) do
        TestRunner:assertEqual(bundle:find(outside, 1, true), nil, "nothing beside the part: " .. outside)
    end
    TestRunner:assertTrue(bundle:find("pages 2-3 of 6 only, the part the reader chose", 1, true) ~= nil, "and the answer is told what was searched: " .. bundle)
end)

TestRunner:test("gatherForAction: a part that fits is returned whole, however long the text around it (B148, B402)", function()
    local read, calls = {}, 0
    local function pageText(_self, page)
        read[page] = (read[page] or 0) + 1
        if page == 2 then return "The garden is dark." end
        if page == 3 then return "A lantern burns." end
        return string.rep("x", 60000)
    end
    local function gather(scope)
        local bundle, info
        read, calls = {}, 0
        BookToolRunner.gatherForAction({
            question = "Task: Explain",
            query_fn = function(_m, _c, callback) calls = calls + 1; callback(true, doneAnswer()) end,
            config = { provider = "gemini", features = { is_book_context = true, _tool_reading_scope = scope } },
            ui = chaptersUi(pageText),
            on_complete = function(b, i) bundle, info = b, i end,
        })
        return bundle, info
    end
    local bundle, info = gather({ start_page = 2, end_page = 3 })
    TestRunner:assertEqual(calls, 0, "no gather request")
    TestRunner:assertEqual(info.whole_text, true)
    TestRunner:assertTrue(bundle:find("[The part of the text the reader chose, in full]\n\nThe garden is dark.\nA lantern burns.\n\n[End", 1, true) ~= nil, bundle)
    TestRunner:assertTrue(bundle:find("Pages 2-3 of 6, the part the reader chose for this task; the rest of the text is not given here.", 1, true) ~= nil, bundle)
    TestRunner:assertEqual(bundle:find("The book's readable text", 1, true), nil, "it is not called the book's text")
    TestRunner:assertEqual(info.trace[1], "Read all of the part you picked (p. 2–3)")
    -- (a page around it is asked at most once: how a page goes on, the next one tells)
    for page = 1, 6 do TestRunner:assertTrue((read[page] or 0) <= 1, "page " .. page .. " read again") end
    -- the whole of that text does not fit, and a part of it that does not fit either is searched
    gather("full")
    TestRunner:assertTrue(calls > 0, "the whole text: a gather request")
    gather({ start_page = 3, end_page = 6 })
    TestRunner:assertTrue(calls > 0, "a long part: a gather request")
end)

TestRunner:test("gatherForAction: up to the reader's place stays what it was beside a picked part (B148)", function()
    local function firstScope(scope, page)
        local found, config
        local ui = chaptersUi()
        ui.view.state.page = page
        BookToolRunner.gatherForAction({
            question = "Task: Explain",
            query_fn = function(messages, round_config, callback)
                for _idx, message in ipairs(messages) do
                    if type(message.content) == "string" and message.content:find("[What you can look up]", 1, true) then
                        found = found or message.content
                    end
                end
                config = config or round_config
                callback(true, doneAnswer())
            end,
            config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false,
                _tool_reading_scope = scope } },
            ui = ui,
            on_complete = function() end,
        })
        return found, config.system.text
    end
    local message, system = firstScope("current", 3)
    TestRunner:assertTrue(message:find("Readable page range: 1-3", 1, true) ~= nil, message)
    TestRunner:assertTrue(system:find("current reading position", 1, true) ~= nil)
    TestRunner:assertEqual(message:find("the reader chose", 1, true), nil)
    message, system = firstScope("full", 3)
    TestRunner:assertTrue(message:find("You may read the entire document (pages 1-6).", 1, true) ~= nil, message)
    TestRunner:assertTrue(system:find("the entire document", 1, true) ~= nil)
    -- a value nobody writes is no pick: the posture decides, as for a direct entry
    message = firstScope("somewhere", 3)
    TestRunner:assertTrue(message:find("Readable page range: 1-3", 1, true) ~= nil, message)
end)

TestRunner:test("actionTask: the action's own prompt, without what stands for material or names the work (B992)", function()
    TestRunner:assertEqual(BookToolRunner.actionTask({ text = "Explain in Context", prompt = [[Explain this passage in context.

From "{title}"{author_clause}.{doi_clause}

{highlighted_text}

{document_context_section}

Say what it answers to in "{title}" by {author}.   ]] }), [[Task: Explain in Context

Explain this passage in context.

the passage below

Say what it answers to in "the text" by its author.]], "the task")
    TestRunner:assertEqual(BookToolRunner.actionTask({ text = "Mine", prompt = "{highlighted_text_section}" }), "Task: Mine",
        "a prompt that is material alone")
    TestRunner:assertEqual(BookToolRunner.actionTask({ id = "x" }), "Task: x", "an action without a prompt")
end)

TestRunner:test("the lookup round of an action about a passage is told what to collect (B992)", function()
    local message = BookToolRunner._gatherMessage("Task: X", "He gave it back.", {
        heading = "The text that leads up to the passage", text = "Before it.",
    })
    local at = 0
    for _idx, part in ipairs({ "[Task]\nTask: X", "[The passage]\nHe gave it back.",
        "[The text that leads up to the passage]\nBefore it.", "[What to collect]", "do not read those pages again" }) do
        local found = message:find(part, at + 1, true)
        TestRunner:assertTrue(found ~= nil, "in this order: " .. part)
        at = found or at
    end
    local alone = BookToolRunner._gatherMessage("Task: X", "He gave it back.", nil)
    TestRunner:assertTrue(alone:find("leads up to", 1, true) == nil and alone:find("the text above", 1, true) == nil,
        "nothing is said of a text it was not given")
    TestRunner:assertEqual(BookToolRunner._gatherMessage("Task: X", nil, nil), "Task: X", "no passage: the task alone")
end)

TestRunner:test("gatherForAction: what leads up to the passage goes ahead of the lookups and ends the bundle (B992)", function()
    local ui = makeUi()
    ui.document.getPageText = function(_self, page)
        return page == 1 and "Alice saw the white rabbit. Daisy was mentioned in a letter. The garden"
            or "path curved behind the old house. She read the letter again."
    end
    local first_message
    local calls = 0
    local function query_fn(messages, _config, callback)
        calls = calls + 1
        if calls == 1 then
            first_message = messages[1].content
            callback(true, {
                _tool_calls = true,
                calls = { { name = "search_text", args = { query = "Daisy" } } },
                raw_assistant_turn = { role = "model", parts = {
                    { functionCall = { name = "search_text", args = { query = "Daisy" } } } } },
            })
        else
            callback(true, {
                _tool_calls = true,
                calls = { { name = "done", args = {} } },
                raw_assistant_turn = { role = "model", parts = {} },
            })
        end
    end
    local bundle, info
    BookToolRunner.gatherForAction({
        question = "Task: Explain in Context",
        passage = "She read the letter again.",
        query_fn = query_fn,
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = ui,
        on_complete = function(b, i) bundle, info = b, i end,
    })
    local text = "Alice saw the white rabbit. Daisy was mentioned in a letter. The garden path curved behind the old house. "
        .. "She read the letter again."
    TestRunner:assertTrue(first_message:find(text, 1, true) ~= nil, "the first request holds the text before the passage")
    TestRunner:assertTrue(bundle:sub(-#text) == text, "the bundle ends with it: " .. bundle)
    local hit = bundle:find("Daisy was mentioned in a letter.", 1, true)
    TestRunner:assertTrue(hit ~= nil and hit < #bundle - #text, "after what the lookups found")
    TestRunner:assertEqual(info.tool_calls, 1, "it is no lookup")
    TestRunner:assertEqual(info.trace[1], "Read what comes before the passage (p. 1–2)", "and has its line")
end)

TestRunner:test("gatherForAction: a picture is the passage: it goes with every round, its page's text leads up to it (B085)", function()
    local ui = makeUi()
    ui.document.getPageText = function(_self, page)
        return page == 1 and "Alice drew a map of the garden." or "The map is shown here."
    end
    local record = { id = "p1", mime = "image/png", kind = "area", page = 2 }
    local rounds, first_message = {}, nil
    BookToolRunner.gatherForAction({
        question = "Task: Explain in Context",
        passage = "The reader picked a part of a page.", passage_page = 2, pictures = { record },
        query_fn = function(messages, _config, callback)
            rounds[#rounds + 1] = messages[1].pictures
            first_message = first_message or messages[1].content
            callback(true, {
                _tool_calls = true,
                calls = { #rounds == 1 and { name = "search_text", args = { query = "map" } } or { name = "done", args = {} } },
                raw_assistant_turn = { role = "model", parts = {} },
            })
        end,
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = ui,
        on_complete = function() end,
    })
    TestRunner:assertEqual(#rounds, 2, "two rounds")
    TestRunner:assertTrue(rounds[1][1] == record and rounds[2][1] == record, "with the picture in both")
    TestRunner:assertTrue(first_message:find("[The passage]\nThe reader picked a part of a page.", 1, true) ~= nil, first_message)
    TestRunner:assertTrue(first_message:find("Alice drew a map of the garden. The map is shown here.", 1, true) ~= nil, first_message)
end)

TestRunner:test("gatherForAction: immediate done returns an empty bundle (zero-gather)", function()
    local function query_fn(_messages, _config, callback)
        callback(true, {
            _tool_calls = true,
            calls = { { name = "done", args = {} } },
            raw_assistant_turn = { role = "model", parts = {} },
        })
    end
    local got_bundle, got_info
    BookToolRunner.gatherForAction({
        question = "q",
        query_fn = query_fn,
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function(bundle, info) got_bundle, got_info = bundle, info end,
    })
    TestRunner:assertEqual(got_bundle, "", "zero-gather yields empty string, not nil")
    TestRunner:assertEqual(got_info.tool_calls, 0, "no lookups")
end)

TestRunner:test("gatherForAction: request failure reports error, nil bundle", function()
    local function query_fn(_messages, _config, callback)
        callback(false, nil, "boom")
    end
    local got_bundle, got_info
    BookToolRunner.gatherForAction({
        question = "q",
        query_fn = query_fn,
        config = { provider = "gemini", features = { is_book_context = true, tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function(bundle, info) got_bundle, got_info = bundle, info end,
    })
    TestRunner:assertEqual(got_bundle, nil, "nil bundle on failure")
    TestRunner:assertEqual(got_info.error, "boom", "error message surfaced")
end)

-- The search's window has Stop and Answer now. Either one stops the request
-- that is on its way, and that request's own "cancelled" comes back at once,
-- inside the press (gpt_query's _register_cancel).
TestRunner:test("gatherForAction: Answer now during a round goes on with what was found, Stop with nothing", function()
    local StreamHandler = "koassistant.request.stream_handler"
    local saved = package.loaded[StreamHandler]
    local function press(button)
        local window, calls, got = nil, 0, {}
        package.loaded[StreamHandler] = { showToolStatusDialog = function(opts)
            window = opts
            return { setText = function() end, close = function() end }
        end }
        local ok, err = pcall(BookToolRunner.gatherForAction, {
            question = "q",
            query_fn = function(_messages, config, callback)
                calls = calls + 1
                if calls == 1 then
                    callback(true, {
                        _tool_calls = true,
                        calls = { { name = "search_text", args = { query = "Daisy" } } },
                        raw_assistant_turn = { role = "model", parts = {
                            { functionCall = { name = "search_text", args = { query = "Daisy" } } } } },
                    })
                else
                    config._register_cancel(function() callback(false, nil, "Request cancelled by user.") end)
                end
            end,
            config = { provider = "gemini",
                features = { is_book_context = true, tool_whole_text = false, enable_streaming = true } },
            ui = makeUi(),
            answer_now = { text = "Draw now", hint = "Draw from what was found" },
            on_complete = function(bundle, info) got[#got + 1] = { bundle = bundle, info = info } end,
        })
        package.loaded[StreamHandler] = saved
        assert(ok, err)
        TestRunner:assertEqual(calls, 2, "the second round is on its way")
        TestRunner:assertEqual(#got, 0, "and nothing is handed over yet")
        window[button]()
        TestRunner:assertEqual(#got, 1, button .. ": the search ends once")
        TestRunner:assertEqual(window.answer_now and window.answer_now.text, "Draw now", "the caller's own words for it")
        return got[1]
    end
    local now = press("on_answer_now")
    TestRunner:assertTrue(type(now.bundle) == "string" and now.bundle:find("Daisy", 1, true) ~= nil,
        "Answer now: what the first round found")
    TestRunner:assertEqual(now.info.tool_calls, 1, "Answer now: one lookup")
    TestRunner:assertEqual(now.info.error, nil, "Answer now: no failure")
    TestRunner:assertEqual(now.info.answer_now, true, "Answer now: said, so that the answer comes at once too")
    local stopped = press("on_stop")
    TestRunner:assertEqual(stopped.bundle, nil, "Stop: nothing")
    TestRunner:assertEqual(stopped.info.cancelled, true, "Stop: said as the reader's own cancel")
end)

-- A typed question whose book is searched: the same button, and then the answer itself
-- comes at once: no thinking first, no search of the web (B547).
-- @param tap_at number  the round that is on its way at the tap
-- @param find string  what the rounds before it look for
local function answeredNow(tap_at, find)
    local StreamHandler = "koassistant.request.stream_handler"
    local saved = package.loaded[StreamHandler]
    local window, sent, answers = nil, {}, {}
    package.loaded[StreamHandler] = { showToolStatusDialog = function(opts)
        window = opts
        return { setText = function() end, close = function() window.closed = true end }
    end }
    local cfg = { provider = "anthropic", model = "claude-haiku-5-5", enable_web_search = true, api_params = {},
        system = { text = "Be brief.\n\n" .. require("koassistant.prompts.templates").WEB_SEARCH_PROSE_NUDGE },
        _can_answer_now = true,
        features = { is_book_context = true, tool_whole_text = false, enable_streaming = true } }
    local asked = { { role = "user", content = "Where is she?" } }
    local ok, err = pcall(BookToolRunner.run, {
        messages = asked, config = cfg, ui = makeUi(),
        query_fn = function(messages, config, callback)
            sent[#sent + 1] = { messages = messages, config = config }
            if #sent > tap_at then
                callback(true, "In a letter.")
            elseif #sent == tap_at then
                config._register_cancel(function() callback(false, nil, "Request cancelled by user.") end)
            else
                callback(true, searchCallAnswer(find))
            end
        end,
        on_complete = function(success, answer, why) answers[#answers + 1] = { success = success, answer = answer, err = why } end,
    })
    package.loaded[StreamHandler] = saved
    assert(ok, err)
    TestRunner:assertEqual(#answers, 0, "the round is on its way")
    window.on_answer_now()
    window.on_answer_now()   -- (a second tap finds nothing to do)
    TestRunner:assertEqual(#sent, tap_at + 1, "one more request, the answer's")
    TestRunner:assertEqual(#answers, 1, "one answer")
    TestRunner:assertEqual(answers[1].answer, "In a letter.")
    TestRunner:assertTrue(window.closed, "the search's window is gone")
    TestRunner:assertEqual(cfg.enable_web_search, true, "the chat's own settings are left alone")
    TestRunner:assertEqual(#asked, 1, "and its messages")
    return sent[#sent], cfg
end

twoSteps("run: Answer now answers from what was found, at once", function()
    local last, cfg = answeredNow(2, "Daisy")
    TestRunner:assertTrue(last.messages[1].content:find("Daisy was mentioned in a letter", 1, true) ~= nil,
        "the passage goes along: " .. last.messages[1].content)
    TestRunner:assertEqual(last.messages[#last.messages].content, "Where is she?")
    TestRunner:assertEqual(last.config.tools, nil, "no more lookups")
    TestRunner:assertEqual(last.config.enable_web_search, false, "no web")
    TestRunner:assertEqual(last.config.system.text, "Be brief.", "nor the words about it")
    TestRunner:assertEqual(last.config.api_params.thinking and last.config.api_params.thinking.type, "disabled", "no thinking")
    TestRunner:assertEqual(tostring(last.config._answering_now) .. " " .. tostring(last.config._can_answer_now), "true nil",
        "the window that waits says so, with no second button")
    TestRunner:assertEqual(next(cfg.api_params), nil)
end)

twoSteps("run: Answer now before anything was found says so to the model", function()
    -- before the first lookup
    local last = answeredNow(1)
    TestRunner:assertTrue(last.messages[1].content:find("the passages looked up", 1, true) == nil, last.messages[1].content)
    TestRunner:assertTrue(last.messages[1].is_context == true and #last.messages == 2, "one line of context, then the question")
    -- after lookups that came to nothing (here one with no word to look for):
    -- no word about a web search it cannot make
    last = answeredNow(2, "")
    local note = last.messages[1].content
    TestRunner:assertTrue(note:find("The lookups found no relevant passages for this question. "
        .. "Answer from the conversation and general knowledge, and say so when the text itself would have been needed.", 1, true) ~= nil, note)
end)

-- A chat's system text is written at its start, with a sentence about "running a web search"
-- where the web is on then, and an action's question can tell the model to search. A reply
-- after the web was turned off in that chat, or one that goes to a model that cannot search,
-- carried them still (B1095): a model that is told to search and has nothing to search with
-- writes the search out as its answer (B798).
TestRunner:test("queryWith: a request that does not search says nothing of searching", function()
    local Templates = require("koassistant.prompts.templates")
    local SYSTEM = "Be brief.\n\n" .. Templates.WEB_SEARCH_PROSE_NUDGE
    local ASKED = "Who is she? " .. Templates.HALLUCINATION_NUDGE_WEB
    local function send(provider, model, web, features)
        features = features or {}
        features.enable_book_tools = false   -- (the web alone: a request that searches the text has words of its own)
        local cfg = { provider = provider, model = model, enable_web_search = web, api_params = {},
            system = { text = SYSTEM, one = 1 }, features = features }
        local messages = { { role = "user", content = ASKED }, { role = "assistant", content = "A letter writer." },
            { role = "user", content = "And he?" } }
        local sent
        BookToolRunner.queryWith(function(m, c, callback)
            sent = { messages = m, config = c }
            callback(true, "Nobody.")
        end, messages, cfg, function() end, nil, makeUi())
        TestRunner:assertEqual(cfg.system.text, SYSTEM, "the chat keeps its own text")
        TestRunner:assertEqual(messages[1].content, ASKED, "and what was asked in it")
        return sent.config, sent.messages
    end
    local plain = "Who is she? " .. Templates.HALLUCINATION_NUDGE
    -- turned off in the Reply box
    local cfg, messages = send("anthropic", "claude-haiku-5-5", false)
    TestRunner:assertEqual(cfg.system.text, "Be brief.", "Web off: the system text")
    TestRunner:assertEqual(cfg.system.one, 1, "the rest of the system block goes along")
    TestRunner:assertEqual(messages[1].content, plain, "Web off: the question")
    -- on, with a model that cannot search
    cfg, messages = send("groq", "openai/gpt-oss-120b", true)
    TestRunner:assertEqual(cfg.system.text, "Be brief.", "a model that cannot search: the system text")
    TestRunner:assertEqual(messages[1].content, plain, "a model that cannot search: the question")
    -- as the reader's own setting says, where the chat has no value of its own
    cfg = send("anthropic", "claude-haiku-5-5", nil, { enable_web_search = false })
    TestRunner:assertEqual(cfg.system.text, "Be brief.", "off for all books")
    -- a request that searches keeps every word
    for _idx, own in ipairs({ true, false }) do
        local kept, asked
        if own then
            kept, asked = send("anthropic", "claude-haiku-5-5", true)
        else
            kept, asked = send("anthropic", "claude-haiku-5-5", nil, { enable_web_search = true })
        end
        TestRunner:assertEqual(kept.system.text, SYSTEM, "a request that searches: the system text")
        TestRunner:assertEqual(asked[1].content, ASKED, "a request that searches: the question")
    end
end)

-- Without streaming there is no such window: each round has a waiting message of its own, and a
-- tap on it stops the round (gpt_query). That was reported as a failed search.
TestRunner:test("gatherForAction: a tap on a round's waiting message is the reader's cancel, no failure", function()
    local function gather(err)
        local got
        BookToolRunner.gatherForAction({
            question = "q",
            query_fn = function(_messages, _config, callback) callback(false, nil, err) end,
            config = { provider = "gemini",
                features = { is_book_context = true, tool_whole_text = false, enable_streaming = false } },
            ui = makeUi(),
            on_complete = function(bundle, info) got = { bundle = bundle, info = info } end,
        })
        return got
    end
    local stopped = gather("Request cancelled by user.")
    TestRunner:assertEqual(stopped.bundle, nil)
    TestRunner:assertEqual(stopped.info.cancelled, true, "the caller says nothing, as for Stop")
    TestRunner:assertEqual(stopped.info.error, nil)
    local failed = gather("HTTP 500: the server had an error")
    TestRunner:assertEqual(failed.info.cancelled, nil, "a failure stays one")
    TestRunner:assertEqual(failed.info.error, "HTTP 500: the server had an error")
end)

TestRunner:test("gatherForAction: budget caps the loop and delivers what was gathered", function()
    local calls = 0
    local function query_fn(_messages, _config, callback)
        calls = calls + 1
        -- never call done: only the budget can end the loop
        callback(true, {
            _tool_calls = true,
            calls = { { name = "search_text", args = { query = "rabbit" } } },
            raw_assistant_turn = { role = "model", parts = {
                { functionCall = { name = "search_text", args = { query = "rabbit" } } } } },
        })
    end
    local got_bundle, got_info
    BookToolRunner.gatherForAction({
        question = "q",
        query_fn = query_fn,
        config = { provider = "gemini",
            features = { is_book_context = true, tool_lookup_effort = "quick", tool_whole_text = false } },
        ui = makeUi(),
        on_complete = function(bundle, info) got_bundle, got_info = bundle, info end,
    })
    TestRunner:assertEqual(calls, 2, "quick budget stops after 2 rounds — no extra request")
    TestRunner:assertTrue(type(got_bundle) == "string" and #got_bundle > 0, "partial bundle delivered")
    TestRunner:assertEqual(got_info.tool_calls, 2, "both lookups counted")
end)

TestRunner:test("smartRetrievalAllowed: eligibility only (posture master switch retired)", function()
    local base = { provider = "gemini",
        features = { enable_book_text_extraction = true } }
    local ok, why = BookToolRunner.smartRetrievalAllowed(base, makeUi())
    TestRunner:assertTrue(ok, "eligible session allowed")
    -- Binary collapse 2026-08-12: tools OFF is a chip default, not a hard
    -- kill — smart retrieval stays offered on an eligible session
    base.features.enable_book_tools = false
    TestRunner:assertTrue(BookToolRunner.smartRetrievalAllowed(base, makeUi()),
        "global tools off no longer gates smart retrieval")
    base.features.enable_book_tools = nil
    base.features.tools_posture = "off"
    TestRunner:assertTrue(BookToolRunner.smartRetrievalAllowed(base, makeUi()),
        "legacy posture off no longer gates smart retrieval")
    base.features.tools_posture = nil
    local ui = makeUi()
    ui.doc_settings = {
        readSetting = function(_self, key)
            if key == "koassistant_book_tools" then return "off" end
        end,
    }
    TestRunner:assertTrue(BookToolRunner.smartRetrievalAllowed(base, ui),
        "per-book off no longer gates smart retrieval")
    -- ineligibility reasons pass through unchanged
    ok, why = BookToolRunner.smartRetrievalAllowed(
        { provider = "gemini", features = {} }, makeUi())
    TestRunner:assertEqual(why, "consent", "sessionEligible reasons pass through")
end)

-- decorateSpoilerMessages — live turn-level spoiler line (spoiler_posture_plan.md
-- C4 REVISED 2026-08-11): the pure decoration half. The impure half (posture +
-- live position) is the resolver pinned in test_book_settings.lua.

local LINE = "The reader is currently at 42% of this book. Do not reveal beyond."

TestRunner:test("nil line or no user message is a no-op (same table back)", function()
    local msgs = { { role = "user", content = "q", is_context = false } }
    TestRunner:assertEqual(BookToolRunner.decorateSpoilerMessages(msgs, nil), msgs,
        "nil line returns the original array")
    local no_user = { { role = "assistant", content = "a" } }
    TestRunner:assertEqual(BookToolRunner.decorateSpoilerMessages(no_user, LINE), no_user,
        "no user message returns the original array")
end)

TestRunner:test("line rides as its OWN final user message; history untouched", function()
    local q1 = { role = "user", content = "context+question", is_context = true }
    local a1 = { role = "assistant", content = "answer" }
    local q2 = { role = "user", content = "follow-up", is_context = false }
    local msgs = { q1, a1, q2 }
    local out = BookToolRunner.decorateSpoilerMessages(msgs, LINE)
    TestRunner:assertEqual(#out, 4, "one message appended")
    TestRunner:assertEqual(out[4].content, LINE, "the line is the final message")
    TestRunner:assertEqual(out[4].role, "user", "line rides the user role")
    TestRunner:assertTrue(out[4].is_context == true, "line is scaffolding, not the user's words")
    -- Prefix-cache invariant: every stored message is the SAME table, byte-identical
    -- across requests — only the line itself is ever uncached.
    TestRunner:assertEqual(out[1], q1, "history messages shared, not copied")
    TestRunner:assertEqual(out[3], q2, "the outgoing turn is not rewritten either")
    TestRunner:assertEqual(q2.content, "follow-up", "originals never mutate")
    TestRunner:assertEqual(#msgs, 3, "original array untouched")
end)

TestRunner:test("first request (all-context messages, attachments last) decorates at the end", function()
    -- Every chat's first request is [consolidated is_context (+ attachments is_context)]
    local consolidated = { role = "user", content = "[Context]...[User Question] q", is_context = true }
    local attach = { role = "user", content = "attachment block", is_context = true }
    local out = BookToolRunner.decorateSpoilerMessages({ consolidated, attach }, LINE)
    TestRunner:assertEqual(#out, 3, "line appended after the attachments")
    TestRunner:assertEqual(out[3].content, LINE, "line is the final message")
    TestRunner:assertEqual(out[1], consolidated, "consolidated message shared")
    TestRunner:assertEqual(out[2], attach, "attachment message shared")
end)

TestRunner:test("in_prompt skips the first request only (never both), replies decorate", function()
    local first = { { role = "user", content = "prompt with resolved nudge", is_context = true } }
    TestRunner:assertEqual(BookToolRunner.decorateSpoilerMessages(first, LINE, true), first,
        "first request of a placeholder prompt is left alone")
    local reply = {
        { role = "user", content = "prompt with resolved nudge", is_context = true },
        { role = "assistant", content = "answer" },
        { role = "user", content = "follow-up" },
    }
    local out = BookToolRunner.decorateSpoilerMessages(reply, LINE, true)
    TestRunner:assertEqual(#out, 4, "reply of the same chat decorates")
    TestRunner:assertEqual(out[4].content, LINE, "line is the final message")
end)

-- liveSpoilerLine: the per-send decision of whether the nudge rides and
-- whether the reader's position is disclosed (release-blocking six-pack [3])

TestRunner:test("liveSpoilerLine: nil unless _spoiler_live is exactly true", function()
    TestRunner:assertEqual(BookToolRunner._liveSpoilerLine({ features = {} }, nil), nil,
        "no eligibility flag -> no line")
    TestRunner:assertEqual(
        BookToolRunner._liveSpoilerLine({ features = { _spoiler_live = false } }, nil), nil,
        "explicit false -> no line")
    TestRunner:assertEqual(
        BookToolRunner._liveSpoilerLine({ features = { _spoiler_live = true, is_general_context = true } }, nil),
        nil, "general context never gets the line, whatever the flag claims")
end)

TestRunner:test("liveSpoilerLine: scope consent stands the nudge down ONCE", function()
    local features = { _spoiler_live = true, _spoiler_scope_consent = true }
    local line = BookToolRunner._liveSpoilerLine({ features = features }, nil)
    TestRunner:assertEqual(line, nil, "consented request carries no nudge")
    TestRunner:assertEqual(features._spoiler_scope_consent, nil, "one-shot flag consumed")
end)

TestRunner:test("liveSpoilerLine: stats off + untrusted -> no-progress variant, no position leak", function()
    local Templates = require("koassistant.prompts.templates")
    local features = { _spoiler_live = true, enable_basic_stats = false }
    local line = BookToolRunner._liveSpoilerLine({ features = features, provider = "openai" }, nil)
    TestRunner:assertEqual(line, Templates.SPOILER_FREE_NUDGE_NO_PROGRESS,
        "protected default posture with stats sharing off uses the no-progress nudge")
    TestRunner:assertEqual(line:find("%d+%%"), nil, "no percentage anywhere in the line")
end)

TestRunner:test("liveSpoilerLine: substitutes the live position when stats allowed", function()
    local saved = package.loaded["koassistant.request.context_extractor"]
    package.loaded["koassistant.request.context_extractor"] = {
        new = function(_self, _ui)
            return { getReadingProgress = function() return { formatted = "42%" } end }
        end,
    }
    local fake_ds = { readSetting = function() return nil end }
    local ui = { document = { file = "/tmp/x.epub" }, doc_settings = fake_ds }
    local features = { _spoiler_live = true, book_metadata = { file = "/tmp/x.epub" } }
    local line = BookToolRunner._liveSpoilerLine({ features = features, provider = "anthropic" }, ui)
    package.loaded["koassistant.request.context_extractor"] = saved
    TestRunner:assertEqual(type(line), "string", "protected book chat gets the line")
    TestRunner:assertEqual(line:find("42%%") ~= nil, true, "position substituted")
    TestRunner:assertEqual(line:find("{reading_progress}", 1, true), nil, "placeholder resolved")
end)

-- hidesThinking (B903): whether the streaming window keeps a model's thinking off
-- the screen. The rule is the one that stops a request's notes at the reader's
-- place; a chat about a saved result and a request of no book show it.
TestRunner:test("hidesThinking: a request that keeps to the reader's place in a book, and no other", function()
    local BookSettings = require("koassistant.books.book_settings")
    local function book(values)
        return { readSetting = function(_self, key) return values and values[key] end }
    end
    local function reading(values) return { document = { file = "/tmp/x.epub" }, doc_settings = book(values) } end
    local cases = {
        { "a book chat, nothing set", { is_book_context = true }, reading(), true },
        { "a highlight's action", {}, reading(), true },
        { "protection off for this chat", { is_book_context = true, _spoiler_free_active = false }, reading(), false },
        { "on for this chat, off for all books", { _spoiler_free_active = true, spoiler_free_chat = false }, reading(), true },
        { "off for all books", { spoiler_free_chat = false }, reading(), false },
        { "off for this book", {}, reading({ [BookSettings.KEY_SPOILER_FREE] = false }), false },
        { "a finished book", {}, reading({ summary = { status = "complete" } }), false },
        { "a general chat with a book open", { is_general_context = true }, reading(), false },
        { "a library run about its first book",
            { is_library_context = true, book_metadata = { file = "/tmp/x.epub" } }, reading(), false },
        { "a chat about a saved result", { is_book_context = true, _spoiler_live = false }, reading(), false },
        { "words selected in a general chat's window", { _xray_entry_book = false }, reading(), false },
        { "no book at all", {}, nil, false },
        { "an analysis of the whole book", { _complete_analysis = true }, reading(), false },
    }
    for _i, case in ipairs(cases) do
        TestRunner:assertEqual(BookToolRunner.hidesThinking({ features = case[2] }, case[3]), case[4], case[1])
    end
    TestRunner:assertEqual(BookToolRunner.hidesThinking(nil, nil), false, "no settings at all")
    -- a scope the reader agreed to past their place: asked, never used up here
    local features = { _spoiler_live = true, _spoiler_scope_consent = true }
    TestRunner:assertEqual(BookToolRunner.hidesThinking({ features = features }, reading()), false, "a scope past the place")
    TestRunner:assertEqual(features._spoiler_scope_consent, true, "the consent is the spoiler line's to take")
end)

TestRunner:test("hidesThinking: a request about another book follows that book, not the open one", function()
    local saved = package.loaded["koassistant.storage.doc_settings"]
    local asked
    package.loaded["koassistant.storage.doc_settings"] = setmetatable({ resolve = function(file)
        asked = file
        return { readSetting = function(_self, key) return key == "summary" and { status = "complete" } or nil end }
    end }, { __index = saved })
    local ui = { document = { file = "/tmp/x.epub" }, doc_settings = { readSetting = function() return nil end } }
    local ok, open, other = pcall(function()
        return BookToolRunner.hidesThinking({ features = {} }, ui),
            BookToolRunner.hidesThinking({ features = { _xray_entry_book = "/tmp/y.epub" } }, ui)
    end)
    package.loaded["koassistant.storage.doc_settings"] = saved
    TestRunner:assertTrue(ok, tostring(open))
    TestRunner:assertEqual(open, true, "the open book is protected")
    TestRunner:assertEqual(asked, "/tmp/y.epub", "the other book's own settings are read")
    TestRunner:assertEqual(other, false, "and it is finished")
end)

TestRunner:test("queryWith tells the streaming window on the copy that is sent, in every round of a search too", function()
    local ui = makeUi()
    ui.document.file = "/tmp/x.epub"
    ui.doc_settings = { readSetting = function() return nil end }
    local sent
    local function direct(_messages, cfg, callback) sent = cfg; callback(true, "fine") end
    local ask = { { role = "user", content = "Who is Alice?" } }
    local cfg = { provider = "perplexity", model = "m", features = { is_book_context = true } }
    BookToolRunner.queryWith(direct, ask, cfg, function() end, nil, ui)
    TestRunner:assertEqual(sent._hide_thinking, true, "a protected book")
    TestRunner:assertEqual(cfg._hide_thinking, nil, "the chat's own settings are left alone: its next reply asks anew")
    TestRunner:assertEqual(sent.features, cfg.features, "and shared but for that")
    TestRunner:assertEqual(sent.model, "m")
    cfg.features._spoiler_free_active = false
    BookToolRunner.queryWith(direct, ask, cfg, function() end, nil, ui)
    TestRunner:assertEqual(sent, cfg, "protection off: nothing to tell, no copy")

    -- the text search: its rounds and the answer's own request
    local rounds = {}
    local function searching(_messages, round_cfg, callback)
        rounds[#rounds + 1] = round_cfg._hide_thinking or false
        if #rounds == 1 then callback(true, searchCallAnswer("Alice")) else callback(true, "Alice saw a rabbit.") end
    end
    local gather = gatherConfig({ _tools_active = true, enable_book_text_extraction = true, _spoiler_free_active = true })
    BookToolRunner.queryWith(searching, ask, gather, function() end, nil, ui)
    TestRunner:assertTrue(#rounds >= 2, "a search and the answer: " .. #rounds)
    for i, hides in ipairs(rounds) do TestRunner:assertEqual(hides, true, "round " .. i) end
end)

-- B416: on the Claude 5.5 family a replayed thinking block is valid only while the system
-- prompt, the tools and every earlier message are unchanged (a 400 on accounts created from
-- 2026-08-31). The interactive final pass used to swap the system instructions.
TestRunner:test("one conversation: the final pass only appends (system text and history unchanged)", function()
    -- Deterministic dump of a message, so an edit in place is caught, not just a swap
    local function dump(v)
        if type(v) ~= "table" then return tostring(v) end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        local parts = {}
        for _i, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. dump(v[k]) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    local seen = {}
    local calls = 0
    local function query_fn(messages, config, callback)
        calls = calls + 1
        local snapshot = {}
        for i, m in ipairs(messages) do snapshot[i] = dump(m) end
        seen[calls] = { messages = messages, snapshot = snapshot, config = config }
        if calls <= 2 then  -- quick effort = 2 rounds, then the final pass
            local id = "toolu_" .. calls
            callback(true, {
                _tool_calls = true,
                calls = { { id = id, name = "search_text", args = { query = "Daisy" } } },
                raw_assistant_turn = { role = "assistant", content = {
                    { type = "thinking", thinking = "", signature = "sig" .. calls },
                    { type = "tool_use", id = id, name = "search_text", input = { query = "Daisy" } } } },
            })
        else
            callback(true, "Daisy is mentioned in a letter.")
        end
    end
    local ok
    runAllowed({
        query_fn = query_fn,
        messages = { { role = "user", content = "Where is Daisy?" } },
        config = { provider = "anthropic", features = { is_book_context = true, tool_whole_text = false,
            tool_lookup_effort = "quick", spoiler_free_chat = true } },
        ui = makeUi(),
        on_complete = function(success) ok = success end,
    })
    TestRunner:assertEqual(calls, 3, "two tool rounds, then the final pass")
    TestRunner:assertTrue(ok, "answered")
    local round, final = seen[2], seen[3]
    TestRunner:assertEqual(final.config.system.text, round.config.system.text, "same system text")
    TestRunner:assertEqual(final.config.system.text, seen[1].config.system.text, "same as round one")
    TestRunner:assertEqual(final.config.tools.mode, "NONE", "no more calls")
    TestRunner:assertEqual(#final.config.tools.specs, #round.config.tools.specs, "same tools declared")
    for i, before in ipairs(round.snapshot) do
        TestRunner:assertEqual(dump(final.messages[i]), before, "message " .. i .. " unchanged")
    end
    local thinking = 0
    for _i, m in ipairs(final.messages) do
        if m.role == "assistant" and type(m.content) == "table" and m.content[1].type == "thinking" then
            thinking = thinking + 1
        end
    end
    TestRunner:assertEqual(thinking, 2, "both thinking blocks replayed")
    local last = final.messages[#final.messages]
    TestRunner:assertEqual(last.role, "user", "the final wording is the last message")
    TestRunner:assertTrue(last.content:find("do not call more tools", 1, true) ~= nil, "no more calls, in words")
    TestRunner:assertTrue(last.content:find("Do not describe the lookups", 1, true) ~= nil, "final instructions")
    TestRunner:assertTrue(last.content:find("beyond the user's current reading position", 1, true) ~= nil,
        "spoiler rule under the current-position scope")
end)

return TestRunner:summary()
