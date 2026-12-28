--[[
Unit Tests for koassistant/request/message_history.lua

Tests MessageHistory creation, message management, turn counting,
reasoning entries, clear, fromSavedMessages, getSuggestedTitle,
and createResultText.

Run: lua tests/run_tests.lua --unit
]]

-- Setup test environment
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/?/init.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

require("mock_koreader")

local MessageHistory = require("koassistant.request.message_history")

-- Test suite
local TestRunner = {
    passed = 0,
    failed = 0,
}

function TestRunner:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  \226\156\147 %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  \226\156\151 %s: %s", name, tostring(err)))
    end
end

function TestRunner:assertEqual(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s: expected '%s', got '%s'",
            message or "Values not equal",
            tostring(expected),
            tostring(actual)), 2)
    end
end

function TestRunner:assertContains(str, substring, message)
    if not str or not str:find(substring, 1, true) then
        error(string.format("%s: '%s' not found in output",
            message or "Substring not found",
            substring), 2)
    end
end

function TestRunner:assertNotContains(str, substring, message)
    if str and str:find(substring, 1, true) then
        error(string.format("%s: '%s' should not be in output",
            message or "Unexpected substring",
            substring), 2)
    end
end

function TestRunner:assertNotNil(value, message)
    if value == nil then
        error(string.format("%s: expected non-nil", message or "Assertion failed"), 2)
    end
end

function TestRunner:assertNil(value, message)
    if value ~= nil then
        error(string.format("%s: expected nil, got '%s'", message or "Assertion failed", tostring(value)), 2)
    end
end

function TestRunner:assertType(value, expected_type, message)
    if type(value) ~= expected_type then
        error(string.format("%s: expected type '%s', got '%s'",
            message or "Type mismatch", expected_type, type(value)), 2)
    end
end

-- =============================================================================
-- new() Tests
-- =============================================================================

local function runNewTests()
    print("\n--- MessageHistory:new() ---")

    TestRunner:test("new without system prompt has empty messages", function()
        local h = MessageHistory:new()
        TestRunner:assertEqual(#h.messages, 0)
    end)

    TestRunner:test("new with system prompt adds system message", function()
        local h = MessageHistory:new("You are helpful")
        TestRunner:assertEqual(#h.messages, 1)
        TestRunner:assertEqual(h.messages[1].role, "system")
        TestRunner:assertEqual(h.messages[1].content, "You are helpful")
    end)

    TestRunner:test("new stores prompt_action", function()
        local h = MessageHistory:new(nil, "Explain")
        TestRunner:assertEqual(h.prompt_action, "Explain")
    end)

    TestRunner:test("new initializes model as nil", function()
        local h = MessageHistory:new()
        TestRunner:assertNil(h.model)
    end)

    TestRunner:test("new initializes chat_id as nil", function()
        local h = MessageHistory:new()
        TestRunner:assertNil(h.chat_id)
    end)
end

-- =============================================================================
-- addUserMessage / addAssistantMessage Tests
-- =============================================================================

local function runAddMessageTests()
    print("\n--- addUserMessage / addAssistantMessage ---")

    TestRunner:test("addUserMessage stores role and content", function()
        local h = MessageHistory:new()
        h:addUserMessage("Hello")
        TestRunner:assertEqual(h.messages[1].role, "user")
        TestRunner:assertEqual(h.messages[1].content, "Hello")
    end)

    TestRunner:test("addUserMessage stores is_context flag", function()
        local h = MessageHistory:new()
        h:addUserMessage("Context data", true)
        TestRunner:assertEqual(h.messages[1].is_context, true)
    end)

    TestRunner:test("addUserMessage defaults is_context to false", function()
        local h = MessageHistory:new()
        h:addUserMessage("Question")
        TestRunner:assertEqual(h.messages[1].is_context, false)
    end)

    TestRunner:test("addUserMessage returns message index", function()
        local h = MessageHistory:new()
        local idx = h:addUserMessage("First")
        TestRunner:assertEqual(idx, 1)
        local idx2 = h:addUserMessage("Second")
        TestRunner:assertEqual(idx2, 2)
    end)

    TestRunner:test("addAssistantMessage stores content", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("Response text", "gpt-4")
        TestRunner:assertEqual(h.messages[1].role, "assistant")
        TestRunner:assertEqual(h.messages[1].content, "Response text")
    end)

    TestRunner:test("addAssistantMessage sets model", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", "claude-3")
        TestRunner:assertEqual(h.model, "claude-3")
    end)

    TestRunner:test("addAssistantMessage stores reasoning", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil, "thinking process")
        TestRunner:assertEqual(h.messages[1].reasoning, "thinking process")
    end)

    TestRunner:test("addAssistantMessage stores debug_info", function()
        local h = MessageHistory:new()
        local debug_info = { provider = "anthropic", model = "claude-3" }
        h:addAssistantMessage("text", nil, nil, debug_info)
        TestRunner:assertNotNil(h.messages[1]._debug_info)
        TestRunner:assertEqual(h.messages[1]._debug_info.provider, "anthropic")
    end)

    TestRunner:test("addAssistantMessage stores web_search_used", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil, nil, nil, true)
        TestRunner:assertEqual(h.messages[1].web_search_used, true)
    end)

    TestRunner:test("addAssistantMessage without reasoning has no reasoning field", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil)
        TestRunner:assertNil(h.messages[1].reasoning)
    end)
end

-- =============================================================================
-- Turn Counts Tests
-- =============================================================================

local function runTurnCountTests()
    print("\n--- Turn Counts ---")

    TestRunner:test("getUserTurnCount counts user messages", function()
        local h = MessageHistory:new("system")
        h:addUserMessage("Q1")
        h:addAssistantMessage("A1")
        h:addUserMessage("Q2")
        TestRunner:assertEqual(h:getUserTurnCount(), 2)
    end)

    TestRunner:test("getUserTurnCount excludes system messages", function()
        local h = MessageHistory:new("system prompt")
        TestRunner:assertEqual(h:getUserTurnCount(), 0)
    end)

    TestRunner:test("getAssistantTurnCount counts assistant messages", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q1")
        h:addAssistantMessage("A1")
        h:addUserMessage("Q2")
        h:addAssistantMessage("A2")
        TestRunner:assertEqual(h:getAssistantTurnCount(), 2)
    end)

    TestRunner:test("getAssistantTurnCount zero when no responses", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q1")
        TestRunner:assertEqual(h:getAssistantTurnCount(), 0)
    end)

    TestRunner:test("getLastMessage returns last message", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q1")
        h:addAssistantMessage("A1")
        local last = h:getLastMessage()
        TestRunner:assertEqual(last.content, "A1")
    end)

    TestRunner:test("getLastMessage returns nil when empty", function()
        local h = MessageHistory:new()
        TestRunner:assertNil(h:getLastMessage())
    end)
end

-- =============================================================================
-- getReasoningEntries() Tests
-- =============================================================================

local function runReasoningTests()
    print("\n--- getReasoningEntries() ---")

    TestRunner:test("returns empty array when no reasoning", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text")
        local entries = h:getReasoningEntries()
        TestRunner:assertEqual(#entries, 0)
    end)

    TestRunner:test("captures string reasoning", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil, "thinking deeply")
        local entries = h:getReasoningEntries()
        TestRunner:assertEqual(#entries, 1)
        TestRunner:assertEqual(entries[1].has_content, true)
        TestRunner:assertEqual(entries[1].reasoning, "thinking deeply")
    end)

    TestRunner:test("captures boolean reasoning (streaming)", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil, true)
        local entries = h:getReasoningEntries()
        TestRunner:assertEqual(#entries, 1)
        TestRunner:assertEqual(entries[1].has_content, false)
    end)

    TestRunner:test("captures table reasoning with _requested (OpenAI)", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil, { _requested = true, effort = "medium" })
        local entries = h:getReasoningEntries()
        TestRunner:assertEqual(#entries, 1)
        TestRunner:assertEqual(entries[1].requested_only, true)
        TestRunner:assertEqual(entries[1].effort, "medium")
    end)

    TestRunner:test("mixed reasoning types across messages", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text1", nil, "thinking")
        h:addAssistantMessage("text2", nil)  -- no reasoning
        h:addAssistantMessage("text3", nil, true)
        local entries = h:getReasoningEntries()
        TestRunner:assertEqual(#entries, 2, "only 2 entries with reasoning")
    end)

    TestRunner:test("msg_num counts correctly (skips context)", function()
        local h = MessageHistory:new("system")
        h:addUserMessage("context", true)
        h:addAssistantMessage("text1", nil, "thinking")
        local entries = h:getReasoningEntries()
        TestRunner:assertEqual(entries[1].msg_num, 1, "first assistant message")
    end)
end

-- =============================================================================
-- clear() Tests
-- =============================================================================

local function runClearTests()
    print("\n--- clear() ---")

    TestRunner:test("clear preserves system message", function()
        local h = MessageHistory:new("system prompt")
        h:addUserMessage("Q1")
        h:addAssistantMessage("A1")
        h:clear()
        TestRunner:assertEqual(#h.messages, 1)
        TestRunner:assertEqual(h.messages[1].role, "system")
    end)

    TestRunner:test("clear removes all when no system message", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q1")
        h:addAssistantMessage("A1")
        h:clear()
        TestRunner:assertEqual(#h.messages, 0)
    end)

    TestRunner:test("clear returns self for chaining", function()
        local h = MessageHistory:new()
        local result = h:clear()
        TestRunner:assertEqual(result, h)
    end)
end

-- =============================================================================
-- fromSavedMessages() Tests
-- =============================================================================

local function runFromSavedMessagesTests()
    print("\n--- fromSavedMessages() ---")

    TestRunner:test("restores messages from saved data", function()
        local msgs = {
            { role = "system", content = "system" },
            { role = "user", content = "question" },
            { role = "assistant", content = "answer" },
        }
        local h = MessageHistory:fromSavedMessages(msgs, "gpt-4", "chat123", "Explain")
        TestRunner:assertEqual(#h.messages, 3)
        TestRunner:assertEqual(h.model, "gpt-4")
        TestRunner:assertEqual(h.chat_id, "chat123")
        TestRunner:assertEqual(h.prompt_action, "Explain")
    end)

    TestRunner:test("restores launch_context", function()
        local h = MessageHistory:fromSavedMessages({}, nil, nil, nil, { title = "Dune", author = "Herbert" })
        TestRunner:assertNotNil(h.launch_context)
        TestRunner:assertEqual(h.launch_context.title, "Dune")
    end)

    TestRunner:test("restores cache metadata", function()
        local metadata = {
            used_cache = true,
            cached_progress = "30%",
            cache_action_id = "xray",
        }
        local h = MessageHistory:fromSavedMessages({}, nil, nil, nil, nil, metadata)
        TestRunner:assertEqual(h.used_cache, true)
        TestRunner:assertEqual(h.cached_progress, "30%")
    end)

    TestRunner:test("restores truncation metadata", function()
        local metadata = {
            book_text_truncated = true,
            book_text_coverage_start = 20,
            book_text_coverage_end = 80,
        }
        local h = MessageHistory:fromSavedMessages({}, nil, nil, nil, nil, metadata)
        TestRunner:assertEqual(h.book_text_truncated, true)
        TestRunner:assertEqual(h.book_text_coverage_start, 20)
    end)

    TestRunner:test("restores unavailable_data metadata", function()
        local metadata = {
            unavailable_data = { "annotations", "notebook" },
        }
        local h = MessageHistory:fromSavedMessages({}, nil, nil, nil, nil, metadata)
        TestRunner:assertEqual(#h.unavailable_data, 2)
    end)

    TestRunner:test("keeps the id of the action that started the chat", function()
        local started = MessageHistory:new(nil, "Explain", "explain")
        TestRunner:assertEqual(started.action_id, "explain")
        TestRunner:assertEqual(started.prompt_action, "Explain")
        TestRunner:assertNil(MessageHistory:new(nil, nil).action_id, "a typed chat has none")
        local h = MessageHistory:fromSavedMessages({}, nil, "chat123", "Explain", nil, { action_id = "ui_1700000000_123456" })
        TestRunner:assertEqual(h.action_id, "ui_1700000000_123456")
        TestRunner:assertNil(MessageHistory:fromSavedMessages({}, nil, "chat123", "Explain").action_id,
            "a chat from before the id was kept has none")
    end)

    TestRunner:test("handles nil messages", function()
        local h = MessageHistory:fromSavedMessages(nil)
        TestRunner:assertEqual(#h.messages, 0)
    end)

    TestRunner:test("handles nil metadata", function()
        local h = MessageHistory:fromSavedMessages({}, nil, nil, nil, nil, nil)
        TestRunner:assertNil(h.used_cache)
    end)
end

-- =============================================================================
-- getSuggestedTitle() Tests
-- =============================================================================

local function runGetSuggestedTitleTests()
    print("\n--- getSuggestedTitle() ---")

    TestRunner:test("uses prompt_action as prefix", function()
        local h = MessageHistory:new(nil, "Explain")
        h:addUserMessage("[Request]\nWhat is quantum physics?")
        local title = h:getSuggestedTitle()
        TestRunner:assertContains(title, "Explain")
    end)

    TestRunner:test("extracts highlighted text from Selected text", function()
        local h = MessageHistory:new(nil, "Explain")
        h:addUserMessage('[Context]\nSelected text:\n"quantum entanglement"\n\n[Request]\nExplain this')
        local title = h:getSuggestedTitle()
        TestRunner:assertContains(title, "quantum entanglement")
    end)

    TestRunner:test("truncates long highlighted text to 40 chars", function()
        local long_text = string.rep("a", 60)
        local h = MessageHistory:new(nil, "Explain")
        h:addUserMessage('[Context]\nSelected text:\n"' .. long_text .. '"\n\n[Request]\nExplain')
        local title = h:getSuggestedTitle()
        TestRunner:assertContains(title, "...")
        -- Title should be reasonable length
        if #title > 60 then
            error("Title too long: " .. #title)
        end
    end)

    TestRunner:test("falls back to request text when no highlight", function()
        local h = MessageHistory:new(nil, "Chat")
        h:addUserMessage("[Request]\nWhat is the meaning of life?")
        local title = h:getSuggestedTitle()
        TestRunner:assertContains(title, "What is the meaning")
    end)

    TestRunner:test("ultimate fallback is 'Chat'", function()
        local h = MessageHistory:new()
        local title = h:getSuggestedTitle()
        TestRunner:assertContains(title, "Chat")
    end)

    TestRunner:test("skips context messages", function()
        local h = MessageHistory:new(nil, "Test")
        h:addUserMessage("This is context", true)  -- is_context = true
        h:addUserMessage("[Request]\nActual question")
        local title = h:getSuggestedTitle()
        TestRunner:assertContains(title, "Actual question")
    end)
end

-- =============================================================================
-- createResultText() Tests
-- =============================================================================

local function runCreateResultTextTests()
    print("\n--- createResultText() ---")

    local function emptyConfig()
        return { features = {} }
    end

    TestRunner:test("basic result with highlighted text", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("Response text")
        local result = h:createResultText("selected word", emptyConfig())
        TestRunner:assertContains(result, "selected word")
        TestRunner:assertContains(result, "Response text")
    end)

    -- KOReader hands a selection over with ONE line break between its
    -- paragraphs, which the Markdown view reads as a space: the quote at the
    -- top of a chat showed a highlight of several paragraphs as one block
    TestRunner:test("a highlight of several paragraphs is quoted with its paragraphs apart", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("Response text")
        local quoted = function(text) return h:createResultText(text, emptyConfig()) end
        TestRunner:assertContains(quoted("First paragraph.\nSecond paragraph.\nThird."),
            'Highlighted text: "First paragraph.\n\nSecond paragraph.\n\nThird."\n\n')
        TestRunner:assertContains(quoted("One.  \n \t Two."), 'Highlighted text: "One.\n\nTwo."', "the spaces around the break go with it")
        TestRunner:assertContains(quoted("One.\n\n\nTwo."), 'Highlighted text: "One.\n\nTwo."', "one blank line, however many there were")
        TestRunner:assertContains(quoted("a\nb\nc"), 'Highlighted text: "a\n\nb\n\nc"', "lines of one character too")
        TestRunner:assertContains(quoted("no line break here"), 'Highlighted text: "no line break here"\n\n', "a PDF selection, a single paragraph: as it was")
        TestRunner:assertContains(quoted("ends with a break\n"), 'Highlighted text: "ends with a break\n"', "the highlight's own end is left alone")
    end)

    -- The label tells an answer from what stands above it. On an answer that is
    -- the first thing in the window it stood alone at the top of the page the
    -- window opens on
    TestRunner:test("an answer that is the first thing in its window has no label", function()
        local LABEL = "◉ KOAssistant:"
        local function actionRun()
            local h = MessageHistory:new()
            h:addUserMessage("[Context]\nthe passage", true)
            h:addAssistantMessage("## The answer")
            return h
        end
        TestRunner:assertEqual(actionRun():createResultText(nil, emptyConfig()):sub(1, 13), "## The answer", "an action on a whole book")
        TestRunner:assertEqual(actionRun():createResultText("a passage", { features = { hide_highlighted_text = true } }):sub(1, 13),
            "## The answer", "an action on a passage that is not quoted")
        TestRunner:assertContains(actionRun():createResultText("a passage", emptyConfig()), LABEL .. "\n\n## The answer", "under the quote it has one")
        -- a line about how the answer was made stands above it
        local used = actionRun()
        used.used_cache = true
        used.cached_progress = "30%"
        TestRunner:assertContains(used:createResultText(nil, emptyConfig()), LABEL, "under a line of ours it has one")
        -- a chat goes on: the reply after a question has its label, the first answer still none
        local chat = actionRun()
        chat:addUserMessage("And then?")
        chat:addAssistantMessage("The second answer")
        local text = chat:createResultText(nil, emptyConfig())
        TestRunner:assertEqual(text:sub(1, 13), "## The answer")
        TestRunner:assertEqual(select(2, text:gsub(LABEL, "")), 1, "one label in all")
        TestRunner:assertContains(text, LABEL .. "\n\nThe second answer")
    end)

    TestRunner:test("dictionary excerpt stands in for the quote, hidden with it", function()
        local h = MessageHistory:new()
        h.source_excerpt = "She found the **derelict** ship"
        h:addUserMessage("Q")
        h:addAssistantMessage("Definition")
        local shown = h:createResultText("derelict", emptyConfig())
        TestRunner:assertContains(shown, "She found the **derelict** ship", "excerpt shown")
        TestRunner:assertNotContains(shown, "Highlighted text:", "replaces the quote line")
        local hidden = h:createResultText("derelict", { features = { hide_highlighted_text = true } })
        TestRunner:assertNotContains(hidden, "She found the", "Hide Highlighted Text hides the excerpt")
        TestRunner:assertContains(hidden, "Definition", "answer still shown")
    end)

    TestRunner:test("cache notice shown when used_cache", function()
        local h = MessageHistory:new()
        h.used_cache = true
        h.cached_progress = "30%"
        h:addAssistantMessage("text")
        local result = h:createResultText(nil, emptyConfig())
        TestRunner:assertContains(result, "Updated from 30% cache")
    end)

    TestRunner:test("truncation notice shown", function()
        local h = MessageHistory:new()
        h.book_text_truncated = true
        h.book_text_coverage_start = 20
        h.book_text_coverage_end = 80
        h:addAssistantMessage("text")
        local result = h:createResultText(nil, emptyConfig())
        TestRunner:assertContains(result, "The AI read part of this document: 20% to ")
        TestRunner:assertContains(result, "20%")
        TestRunner:assertContains(result, "80%")
    end)

    TestRunner:test("unavailable_data notice shown", function()
        local h = MessageHistory:new()
        h.unavailable_data = { "annotations", "notebook" }
        h:addAssistantMessage("text")
        local result = h:createResultText(nil, emptyConfig())
        TestRunner:assertContains(result, "without: annotations, notebook")
    end)

    TestRunner:test("launch_context header shown", function()
        local h = MessageHistory:new()
        h.launch_context = { title = "Dune", author = "Herbert" }
        h:addAssistantMessage("text")
        local result = h:createResultText(nil, emptyConfig())
        TestRunner:assertContains(result, "Launched from: Dune")
        TestRunner:assertContains(result, "Herbert")
    end)

    TestRunner:test("debug section shown when show_debug_in_chat=true", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("A")
        local config = {
            features = { show_debug_in_chat = true, debug_display_level = "names" },
            provider = "openai",
        }
        local result = h:createResultText(nil, config)
        TestRunner:assertContains(result, "Debug Info")
    end)

    -- The debug view's Config line named the reader's settings, whatever the
    -- request carried: the global domain under an action that leaves the
    -- domain out, the global behavior under an action's own (the maintainer,
    -- 2026-11-21: "if a user wants to make sure that e.g an x ray chat used
    -- the domain, what it sent"). It reads the request's own system text.
    TestRunner:test("the debug line names the domain, the behavior and the Background the request carried, not the settings", function()
        local ConfigHelper = require("koassistant.core.config_helper")
        local SystemPrompts = require("koassistant.prompts.system_prompts")
        local DomainLoader = require("koassistant.prompts.domain_loader")
        local saved_all = DomainLoader.getAllDomains
        DomainLoader.getAllDomains = function()
            return {
                synthesis = { id = "synthesis", context = "The synthesis text." },
                law = { id = "law", context = "The law text." },
                twin_b = { id = "twin_b", context = "One text, two domains." },
                twin_a = { id = "twin_a", context = "One text, two domains." },
            }
        end
        local function line(config)
            local h = MessageHistory:new()
            h:addUserMessage("Q")
            h:addAssistantMessage("A", "m", nil, ConfigHelper:buildDebugInfo(config))
            config.features.show_debug_in_chat = true
            config.features.debug_display_level = "names"
            return (h:createResultText(nil, config):match("● Config: [^\n]*") or "")
        end
        local function request(sys, features)
            sys.global_variant = sys.global_variant or "standard"
            return { provider = "anthropic", features = features or { selected_domain = "synthesis", selected_behavior = "standard" },
                system = SystemPrompts.buildUnifiedSystem(sys) }
        end
        local ok, err = pcall(function()
            -- the domain went along: named
            TestRunner:assertContains(line(request({ domain_context = "The synthesis text." })), "domain=synthesis", "sent, and it is the setting's")
            -- an action that leaves the domain out: none, though the setting names one
            local out = line(request({ domain_context = nil }))
            TestRunner:assertContains(out, "domain=none", "left out: " .. out)
            TestRunner:assertNotContains(out, "synthesis", "the setting's domain is not claimed")
            -- a book's or an action's own domain: that one, not the setting's
            TestRunner:assertContains(line(request({ domain_context = "The law text." })), "domain=law", "another domain than the setting's")
            -- a text no domain holds any more
            TestRunner:assertContains(line(request({ domain_context = "A text that was edited since." })), "domain=custom", "no domain has this text")
            -- two domains with one text: the setting's when it is one of them, else the first by id
            TestRunner:assertContains(line(request({ domain_context = "One text, two domains." },
                { selected_domain = "twin_b" })), "domain=twin_b", "the setting's own")
            TestRunner:assertContains(line(request({ domain_context = "One text, two domains." },
                { selected_domain = "synthesis" })), "domain=twin_a", "else the first by id")
            -- the Background note
            out = line(request({ domain_context = "The synthesis text.", book_background = "I read it for the trade routes." }))
            TestRunner:assertContains(out, "domain=synthesis, background=yes", "the Background went along: " .. out)
            TestRunner:assertNotContains(line(request({ domain_context = "The synthesis text." })), "background", "and is not named when it did not")
            -- the behavior: an action's own variant, its own text, none, the global one
            TestRunner:assertContains(line(request({ behavior_variant = "mini" })), "behavior=mini", "an action's own behavior")
            TestRunner:assertContains(line(request({ behavior_variant = "none" })), "behavior=none", "an action without a behavior")
            TestRunner:assertContains(line(request({ behavior_override = "Answer as a pirate." })), "behavior=own text", "an action's own text")
            TestRunner:assertContains(line(request({ global_variant = "full" })), "behavior=full", "the reader's behavior")
            -- a config with no system text (a chat from before, a caller that built none): the settings, as before
            out = line({ provider = "anthropic", features = { selected_domain = "synthesis", selected_behavior = "full" } })
            TestRunner:assertContains(out, "behavior=full, domain=synthesis", "no system text to read: " .. out)
            TestRunner:assertEqual(ConfigHelper.domainSent({ features = {} }), false, "nothing to read from")
            TestRunner:assertEqual(ConfigHelper.domainSent(request({})), nil, "a system text without a domain")
        end)
        DomainLoader.getAllDomains = saved_all
        if not ok then error(err, 0) end
    end)

    TestRunner:test("a chat without a stored debug record reads the config's own system text too", function()
        local SystemPrompts = require("koassistant.prompts.system_prompts")
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("A")
        local config = { provider = "anthropic",
            features = { show_debug_in_chat = true, debug_display_level = "names", selected_domain = "synthesis" },
            system = SystemPrompts.buildUnifiedSystem({ global_variant = "standard", behavior_variant = "none" }) }
        local out = h:createResultText(nil, config):match("● Config: [^\n]*") or ""
        TestRunner:assertContains(out, "behavior=none, domain=none", "what the system text holds, not the setting: " .. out)
    end)

    -- What an answer came with is named under it, each a link to its own
    -- (tests/unit/test_answer_links.lua has the line itself)
    TestRunner:test("the thinking is named under the answer by default", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("text", nil, "deep thinking")
        local result = h:createResultText(nil, emptyConfig())
        TestRunner:assertEqual(result, "text\n\n*[Reasoning](koashow://reasoning/2)*\n\n",
            "nothing stands above it: the window opens on the answer")
    end)

    TestRunner:test("the thinking is left out in dictionary windows, a web search is not", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("Definition", nil, "deep thinking")
        for _idx, view in ipairs({ "compact_view", "dictionary_view" }) do
            local result = h:createResultText("word", { features = { [view] = true } })
            TestRunner:assertNotContains(result, "Reasoning", view .. ": no line")
            TestRunner:assertContains(result, "Definition", view .. ": answer shown")
        end
        TestRunner:assertEqual(#h:getReasoningEntries(), 1, "the content stays for Show Reasoning")
        local web = MessageHistory:new()
        web:addUserMessage("Q")
        web:addAssistantMessage("Definition", nil, "deep thinking", nil, true)
        local wres = web:createResultText("word", { features = { compact_view = true } })
        TestRunner:assertContains(wres, "Definition\n\n*[Web search](koashow://web/2)*", "the search is named")
        TestRunner:assertNotContains(wres, "Reasoning", "the thinking still is not")
    end)

    TestRunner:test("each answer has its own line, before the line that ends it", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("one", nil, { _requested = true, effort = "high" })
        h:addUserMessage("Q2")
        h:addAssistantMessage("two", nil, nil, nil, true)
        h:addUserMessage("Q3")
        h:addAssistantMessage("three")
        local result = h:createResultText(nil, emptyConfig())
        TestRunner:assertContains(result, "one\n\n*[Reasoning (high)](koashow://reasoning/2)*\n\n---\n\n▶ User:\n\nQ2")
        TestRunner:assertContains(result, "two\n\n*[Web search](koashow://web/4)*\n\n---")
        TestRunner:assertEqual(result:sub(-7), "three\n\n", "nothing under an answer that came with nothing")
    end)

    TestRunner:test("compact_view hides prefixes", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("A")
        local config = { features = { compact_view = true } }
        local result = h:createResultText(nil, config)
        TestRunner:assertNotContains(result, "User:")
        TestRunner:assertNotContains(result, "KOAssistant:")
    end)

    TestRunner:test("book context label", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q")
        h:addAssistantMessage("text")
        local config = { features = { is_book_context = true } }
        -- Book context inserts the metadata string directly (no "Book: " prefix)
        local result = h:createResultText("Title: 1984\nAuthor: Orwell", config)
        TestRunner:assertContains(result, "Title: 1984")
    end)

    TestRunner:test("library context label", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text")
        local config = { features = { is_library_context = true } }
        local result = h:createResultText("Book A\nBook B", config)
        TestRunner:assertContains(result, "Selected books:")
    end)

    TestRunner:test("hide_highlighted_text hides text", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text")
        local config = { features = { hide_highlighted_text = true } }
        local result = h:createResultText("should be hidden", config)
        TestRunner:assertNotContains(result, "should be hidden")
    end)

    TestRunner:test("multi-turn conversation has separators", function()
        local h = MessageHistory:new()
        h:addUserMessage("Q1")
        h:addAssistantMessage("A1")
        h:addUserMessage("Q2")
        h:addAssistantMessage("A2")
        local result = h:createResultText(nil, emptyConfig())
        TestRunner:assertContains(result, "---")
    end)
end

-- =============================================================================
-- Provenance Tests (web-search sources + book-tool lookups)
-- =============================================================================

local function runProvenanceTests()
    print("\n--- Provenance (sources & lookups) ---")

    TestRunner:test("legacy boolean still sets web_search_used only", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil, nil, nil, true)
        TestRunner:assertEqual(h.messages[1].web_search_used, true)
        TestRunner:assertNil(h.messages[1].web_search_sources)
        TestRunner:assertNil(h.messages[1].book_tools_used)
    end)

    TestRunner:test("provenance table stores web sources and queries", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil, nil, nil, {
            web_search = true,
            sources = { { url = "https://a.example", title = "A" } },
            queries = { "q1" },
        })
        local msg = h.messages[1]
        TestRunner:assertEqual(msg.web_search_used, true)
        TestRunner:assertEqual(msg.web_search_sources[1].url, "https://a.example")
        TestRunner:assertEqual(msg.web_search_queries[1], "q1")
        TestRunner:assertNil(msg.book_tools_used)
    end)

    TestRunner:test("book_tools provenance stores lookups without web flag", function()
        local h = MessageHistory:new()
        h:addAssistantMessage("text", nil, nil, nil, {
            book_tools = { lookups = 3, trace = { "search_book: 1 query", "toc: 12 entries" } },
        })
        local msg = h.messages[1]
        TestRunner:assertNil(msg.web_search_used)
        TestRunner:assertEqual(msg.book_tools_used, true)
        TestRunner:assertEqual(msg.book_lookups, 3)
        TestRunner:assertEqual(#msg.book_tools_trace, 2)
    end)

    TestRunner:test("getProvenanceEntries returns messages with any provenance", function()
        local h = MessageHistory:new("system")
        h:addUserMessage("q1")
        h:addAssistantMessage("plain", nil)
        h:addUserMessage("q2")
        h:addAssistantMessage("searched", nil, nil, nil, {
            web_search = true,
            sources = { { url = "https://a.example" } },
            book_tools = { lookups = 2, trace = { "t1" } },
        })
        local entries = h:getProvenanceEntries()
        TestRunner:assertEqual(#entries, 1)
        TestRunner:assertEqual(entries[1].msg_num, 2)
        TestRunner:assertEqual(entries[1].sources[1].url, "https://a.example")
        TestRunner:assertEqual(entries[1].lookups, 2)
    end)

    TestRunner:test("each of the three has its own switch", function()
        local h = MessageHistory:new("system")
        h:addUserMessage("question")
        h:addAssistantMessage("answer", nil, "deep thinking", nil, {
            web_search = true,
            sources = { { url = "https://a.example" }, { url = "https://b.example" } },
            book_tools = { lookups = 4 },
        })
        local function line(features)
            local text = h:createResultText(nil, { features = features })
            return (text:match("answer\n\n%*(.-)%*\n\n$") or "none"):gsub("%]%(koashow://(%a+)/3%)", "=%1"):gsub("%[", "")
        end
        TestRunner:assertEqual((line({})), "Reasoning=reasoning · Sources (2)=web · Text search (4)=text")
        TestRunner:assertEqual((line({ show_reasoning_indicator = false })), "Sources (2)=web · Text search (4)=text")
        TestRunner:assertEqual((line({ show_web_search_indicator = false })), "Reasoning=reasoning · Text search (4)=text")
        TestRunner:assertEqual((line({ show_book_tools_indicator = false })), "Reasoning=reasoning · Sources (2)=web")
        TestRunner:assertEqual((line({ show_reasoning_indicator = false, show_web_search_indicator = false,
            show_book_tools_indicator = false })), "none")
    end)

    TestRunner:test("nothing of the line reaches the messages: a saved chat and a copy have none", function()
        local h = MessageHistory:new("system")
        h:addUserMessage("question")
        h:addAssistantMessage("answer", nil, "deep thinking")
        h:createResultText(nil, { features = {} })
        TestRunner:assertEqual(h:getMessages()[3].content, "answer")
    end)
end

-- =============================================================================
-- Run All Tests
-- =============================================================================

-- =============================================================================
-- wireMessages: what a request sends
-- =============================================================================

local function runWireMessagesTests()
    print("\n--- wireMessages (the shown copy of the first question stays out) ---")

    -- The history as the input dialog's Send leaves it once the answer is in
    local function freeformChat(question, attach)
        local h = MessageHistory:new()
        h:addUserMessage(table.concat({ "[Context]", "A general chat.", "", "[User Question]", question }, "\n"), true)
        if attach then h:addUserMessage("Attached notebook:\n" .. attach, true) end
        h:addUserMessage(question, false)
        h:addAssistantMessage("An answer.")
        return h
    end

    local function contents(messages)
        local out = {}
        for i, m in ipairs(messages) do out[i] = m.role .. ":" .. m.content end
        return table.concat(out, " | ")
    end

    TestRunner:test("a reply sends the first question once", function()
        local h = freeformChat("how are you today")
        h:addUserMessage("a reply", false)
        local wire = MessageHistory.wireMessages(h:getMessages())
        TestRunner:assertEqual(#wire, 3)
        TestRunner:assertEqual(wire[1], h.messages[1], "the context message itself, not a copy")
        TestRunner:assertEqual(wire[2].role, "assistant")
        TestRunner:assertEqual(wire[3].content, "a reply")
        local _text, count = contents(wire):gsub("how are you today", "")
        TestRunner:assertEqual(count, 1, "the question's text once in the whole request")
        TestRunner:assertEqual(#h.messages, 4, "the stored chat keeps the shown message")
    end)

    TestRunner:test("an action's typed text: the tail block and the shown copy", function()
        local h = MessageHistory:new()
        h:addUserMessage("Explain the passage.\n\n[Additional user input]\nin simple words", true)
        h:addUserMessage("in simple words", false)
        h:addAssistantMessage("Explained.")
        h:addUserMessage("thanks", false)
        TestRunner:assertEqual(contents(MessageHistory.wireMessages(h:getMessages())),
            "user:Explain the passage.\n\n[Additional user input]\nin simple words | assistant:Explained. | user:thanks")
    end)

    TestRunner:test("typed text inside the prompt ({user_input})", function()
        local h = MessageHistory:new()
        h:addUserMessage("Compare this book with: the other one. Be brief.", true)
        h:addUserMessage("the other one", false)
        h:addAssistantMessage("Compared.")
        TestRunner:assertEqual(#MessageHistory.wireMessages(h:getMessages()), 2)
    end)

    TestRunner:test("attachment messages between the context and the shown copy", function()
        local h = freeformChat("what does my notebook say", "a note")
        h:addUserMessage("and then?", false)
        local wire = MessageHistory.wireMessages(h:getMessages())
        TestRunner:assertEqual(#wire, 4)
        TestRunner:assertEqual(wire[2].is_context, true)
        TestRunner:assertEqual(wire[3].role, "assistant")
    end)

    TestRunner:test("a system message first", function()
        local h = MessageHistory:new("You are helpful")
        h:addUserMessage("[User Question]\nhello there", true)
        h:addUserMessage("hello there", false)
        h:addAssistantMessage("Hi.")
        local wire = MessageHistory.wireMessages(h:getMessages())
        TestRunner:assertEqual(#wire, 3)
        TestRunner:assertEqual(wire[1].role, "system")
    end)

    TestRunner:test("nothing to leave out returns the same table", function()
        local first = MessageHistory:new()
        first:addUserMessage("[User Question]\nhello", true)
        TestRunner:assertEqual(MessageHistory.wireMessages(first.messages), first.messages, "the first send")

        local no_input = MessageHistory:new()
        no_input:addUserMessage("Summarize the book.", true)
        no_input:addAssistantMessage("A summary.")
        no_input:addUserMessage("Summarize", false)
        TestRunner:assertEqual(MessageHistory.wireMessages(no_input.messages), no_input.messages,
            "a reply after the answer is never the shown copy, whatever its words")

        local unanswered = MessageHistory:new()
        unanswered:addUserMessage("[User Question]\nhello", true)
        unanswered:addUserMessage("hello", false)
        TestRunner:assertEqual(MessageHistory.wireMessages(unanswered.messages), unanswered.messages,
            "a question with no answer after it is being asked now")

        local other_text = MessageHistory:new()
        other_text:addUserMessage("[User Question]\nhello", true)
        other_text:addUserMessage("something else", false)
        other_text:addAssistantMessage("Hi.")
        TestRunner:assertEqual(MessageHistory.wireMessages(other_text.messages), other_text.messages,
            "a message the context does not hold is kept")

        TestRunner:assertNil(MessageHistory.wireMessages(nil))
    end)

    -- A question whose answer was looked up in the open text (B1073)
    local function searchedChat(...)
        local h = MessageHistory:new()
        for i, passages in ipairs({ ... }) do
            h:addUserMessage("question " .. i, false)
            h:addAssistantMessage("answer " .. i, "m", nil, nil,
                { book_tools = { lookups = 1, trace = { "Searched for it" }, passages = passages or nil } })
        end
        return h
    end
    local HEAD = require("koassistant.prompts.templates").PASSAGES_HEAD

    TestRunner:test("what was looked up for an answer goes back in front of it, in the chat's later requests", function()
        local h = searchedChat("p. 4: a letter")
        h:addUserMessage("say that again, shorter", false)
        local wire = MessageHistory.wireMessages(h:getMessages())
        TestRunner:assertEqual(contents(wire), "user:question 1 | user:" .. HEAD .. "\np. 4: a letter"
            .. " | assistant:answer 1 | user:say that again, shorter")
        TestRunner:assertEqual(wire[2].is_context, true)
        TestRunner:assertEqual(#h.messages, 3, "the chat itself has no such message")
        -- As the chat's file has it: every field of each message, and nothing else
        local saved = {}
        for i, message in ipairs(h.messages) do
            saved[i] = {}
            for key, value in pairs(message) do
                TestRunner:assertNil((tostring(value):find("a letter", 1, true)), "no field holds it: " .. key)
                saved[i][key] = value
            end
        end
        local again = MessageHistory:fromSavedMessages(saved, "m").messages
        TestRunner:assertEqual(MessageHistory.wireMessages(again), again, "a chat read back looks up again")
    end)

    TestRunner:test("a search that found nothing, and an answer without one, bring nothing back", function()
        local h = searchedChat("", false)
        h:addUserMessage("and now", false)
        TestRunner:assertEqual(MessageHistory.wireMessages(h.messages), h.messages)
    end)

    TestRunner:test("over the budget the oldest go in one go, and the same stay out until it is full again", function()
        local budget = MessageHistory.PASSAGES_BUDGET
        local h, kept, last = MessageHistory:new(), {}, nil
        for i = 1, 9 do
            h:addUserMessage("question " .. i, false)
            h:addAssistantMessage("answer " .. i, "m", nil, nil,
                { book_tools = { lookups = 1, passages = tostring(i):rep(budget * 7 / 32) } })
            local wire, at = MessageHistory.wireMessages(h.messages), {}
            for _i, m in ipairs(wire) do if m.content:find(HEAD, 1, true) then at[#at + 1] = m.content:sub(-1) end end
            local text = contents(wire)
            kept[i] = table.concat(at) .. (last and text:sub(1, #last) == last and "+" or "")
            last = text
        end
        TestRunner:assertEqual(table.concat(kept, " "), "1 12+ 123+ 1234+ 45 456+ 4567+ 78 789+",
            "(+ = the request begins with all of the one before)")
        h = searchedChat(("a"):rep(budget / 2 + 1), ("b"):rep(budget / 2 + 1))
        TestRunner:assertEqual(#MessageHistory.wireMessages(h.messages), #h.messages + 1, "the newest stays, whatever its size")
    end)

    TestRunner:test("a text given whole always goes back, and takes no room from what was looked up since", function()
        local budget = MessageHistory.PASSAGES_BUDGET
        for _i, size in ipairs({ budget / 2, budget + 5 }) do
            local h = MessageHistory:new()
            h:addUserMessage("question", false)
            h:addAssistantMessage("answer", "m", nil, nil,
                { book_tools = { lookups = 0, whole_text = true, passages = ("w"):rep(size) } })
            for _j, letter in ipairs({ "p", "q" }) do
                h:addUserMessage("question " .. letter, false)
                h:addAssistantMessage("answer " .. letter, "m", nil, nil,
                    { book_tools = { lookups = 1, passages = letter:rep(budget / 2) } })
            end
            h:addUserMessage("and now", false)
            local wire = MessageHistory.wireMessages(h.messages)
            TestRunner:assertEqual(#wire, #h.messages + 3)
            TestRunner:assertEqual(wire[2].content:sub(-2) .. wire[5].content:sub(-2) .. wire[8].content:sub(-2), "wwppqq")
        end
    end)

    TestRunner:test("only as much goes back as the request takes, asked with all that goes with it", function()
        local h = searchedChat(("a"):rep(100), ("b"):rep(300), ("c"):rep(200))
        h:addUserMessage("and now", false)
        local asked = {}
        local wire, at = MessageHistory.wireMessages(h.messages, function(chars)
            asked[#asked + 1] = chars
            return chars <= 320
        end), {}
        for _i, m in ipairs(wire) do if m.content:find(HEAD, 1, true) then at[#at + 1] = m.content:sub(-1) end end
        TestRunner:assertEqual(table.concat(at, " "), "a c", "one too long leaves room for an older, shorter one")
        TestRunner:assertEqual(table.concat(asked, " "), "200 500 300")
        TestRunner:assertEqual(MessageHistory.wireMessages(h.messages, function() return false end), h.messages)
    end)

    TestRunner:test("the first question's shown copy stays out beside them", function()
        local h = MessageHistory:new()
        h:addUserMessage("[Context]\n[User Question]\nwho wrote it", true)
        h:addUserMessage("who wrote it", false)
        h:addAssistantMessage("She did.", "m", nil, nil, { book_tools = { lookups = 1, passages = "p. 4: a letter" } })
        h:addUserMessage("when?", false)
        TestRunner:assertEqual(contents(MessageHistory.wireMessages(h.messages)),
            "user:[Context]\n[User Question]\nwho wrote it | user:" .. HEAD .. "\np. 4: a letter | assistant:She did. | user:when?")
    end)

    TestRunner:test("a chat that goes on without its stored context sends none of them", function()
        local h = searchedChat("p. 4: a letter")
        local sendable = require("koassistant.ui.data_access").sendableMessages
        local features = { _drop_stored_context = #h.messages }
        h:addUserMessage("say that again", false)
        TestRunner:assertEqual(contents(MessageHistory.wireMessages(sendable(h.messages, features))),
            "user:question 1 | assistant:answer 1 | user:say that again")
        -- what is looked up from then on was asked for: it goes along
        h:addAssistantMessage("answer 2", "m", nil, nil, { book_tools = { lookups = 1, passages = "p. 9: a lamp" } })
        h:addUserMessage("shorter", false)
        TestRunner:assertEqual(contents(MessageHistory.wireMessages(sendable(h.messages, features))),
            "user:question 1 | assistant:answer 1 | user:say that again | user:" .. HEAD
                .. "\np. 9: a lamp | assistant:answer 2 | user:shorter")
        TestRunner:assertEqual(#MessageHistory.wireMessages(sendable(h.messages, {})), 7, "and all of them where nothing is held back")
    end)

    -- A text of the book that goes along with a chat (B1072): in every request, in no saved chat
    local NOTE = "[Sent along, not kept with the saved chat: This chapter]"
    local TEXT = "This chapter:\nIt was raining, and the lamp was lit."
    local function alongChat(system)
        local h = MessageHistory:new(system)
        h:addUserMessage("[Context]\n[User Question]\nwho is she", true)
        h:addUnsavedText(NOTE, TEXT)
        h:addUserMessage("who is she", false)
        return h
    end

    TestRunner:test("a text that is not kept with the chat stands first in its requests", function()
        local h = alongChat()
        TestRunner:assertEqual(contents(MessageHistory.wireMessages(h:getMessages())),
            "user:" .. TEXT .. " | user:[Context]\n[User Question]\nwho is she | user:who is she", "the first send")
        h:addAssistantMessage("The keeper.")
        h:addUserMessage("since when", false)
        local wire = MessageHistory.wireMessages(h:getMessages())
        TestRunner:assertEqual(contents(wire), "user:" .. TEXT
            .. " | user:[Context]\n[User Question]\nwho is she | assistant:The keeper. | user:since when",
            "a reply: the question still stands once")
        TestRunner:assertEqual(wire[1].stays, true, "for a provider's own mark")
        TestRunner:assertEqual(wire[1].is_context, true)
        -- after the instructions, before all else, whatever came first in the chat
        local with_system = alongChat("You are helpful")
        TestRunner:assertEqual(contents(MessageHistory.wireMessages(with_system:getMessages())),
            "system:You are helpful | user:" .. TEXT .. " | user:[Context]\n[User Question]\nwho is she | user:who is she")
    end)

    TestRunner:test("a saved chat holds a line in its place, and one read back sends that line", function()
        local h = alongChat()
        h:addAssistantMessage("The keeper.")
        local saved = {}
        for i, message in ipairs(h.messages) do
            saved[i] = {}
            for key, value in pairs(message) do
                TestRunner:assertNil((tostring(value):find("raining", 1, true)), "no field holds it: " .. key)
                saved[i][key] = value
            end
        end
        TestRunner:assertEqual(saved[2].content, NOTE)
        TestRunner:assertEqual(saved[2].is_context, true)
        local again = MessageHistory:fromSavedMessages(saved, "m")
        TestRunner:assertEqual(contents(MessageHistory.wireMessages(again:getMessages())),
            "user:[Context]\n[User Question]\nwho is she | user:" .. NOTE .. " | assistant:The keeper.")
        TestRunner:assertNil(MessageHistory.textKey(MessageHistory.wireMessages(again:getMessages())))
    end)

    TestRunner:test("it counts in the size of a request, the line in its place does not", function()
        local long = ("word "):rep(4000)
        local h = MessageHistory:new()
        h:addUserMessage("hello", false)
        local bare = h:estimateTokens()
        h:addUnsavedText("[a line]", long)
        local with = h:estimateTokens()
        local plain = MessageHistory:new()
        plain:addUserMessage("hello", false)
        plain:addUserMessage(long, true)
        TestRunner:assertEqual(with, plain:estimateTokens(), "as a message that holds it")
        TestRunner:assertEqual(with > bare + 3000, true)
    end)

    TestRunner:test("what was looked up goes back only as far as there is room beside it", function()
        local h = alongChat()
        h:addAssistantMessage("The keeper.", "m", nil, nil, { book_tools = { lookups = 1, passages = ("p"):rep(50) } })
        h:addUserMessage("since when", false)
        local asked = {}
        local wire = MessageHistory.wireMessages(h:getMessages(), function(bytes)
            asked[#asked + 1] = bytes
            return bytes <= #TEXT + 50
        end)
        TestRunner:assertEqual(table.concat(asked, " "), tostring(#TEXT + 50), "the text and the passages")
        TestRunner:assertEqual(#wire, 5)
        wire = MessageHistory.wireMessages(h:getMessages(), function(bytes) return bytes < #TEXT + 50 end)
        TestRunner:assertEqual(#wire, 4, "no room: the text alone")
        TestRunner:assertEqual(wire[1].content, TEXT)
    end)

    TestRunner:test("two chats about one text have one key, whatever is asked", function()
        local one, two = alongChat(), MessageHistory:new("You are helpful")
        two:addUserMessage("[Context]\n[User Question]\nand him", true)
        two:addUnsavedText(NOTE, TEXT)
        two:addUserMessage("and him", false)
        local key = MessageHistory.textKey(MessageHistory.wireMessages(one:getMessages()))
        TestRunner:assertEqual(type(key) == "string" and key:match("^text_%d+$") ~= nil, true, tostring(key))
        TestRunner:assertEqual(MessageHistory.textKey(MessageHistory.wireMessages(two:getMessages())), key)
        local other = MessageHistory:new()
        other:addUnsavedText(NOTE, "This chapter:\nThe harbour was empty.")
        other:addUserMessage("why", false)
        TestRunner:assertEqual(MessageHistory.textKey(MessageHistory.wireMessages(other:getMessages())) ~= key, true)
        -- the start of a long text decides: one that grew by some pages has the same key
        local short, long = MessageHistory:new(), MessageHistory:new()
        short:addUnsavedText(NOTE, ("a page of it. "):rep(400))
        long:addUnsavedText(NOTE, ("a page of it. "):rep(500))
        TestRunner:assertEqual(MessageHistory.textKey(MessageHistory.wireMessages(short:getMessages())),
            MessageHistory.textKey(MessageHistory.wireMessages(long:getMessages())))
        TestRunner:assertNil(MessageHistory.textKey(freeformChat("how are you today").messages), "a chat without one")
        TestRunner:assertNil(MessageHistory.textKey(nil))
        TestRunner:assertNil(MessageHistory.textKey({}))
    end)

    TestRunner:test("a chat that goes on without its stored context sends no such text either", function()
        local h = alongChat()
        h:addAssistantMessage("The keeper.")
        local features = { _drop_stored_context = #h.messages }
        h:addUserMessage("since when", false)
        TestRunner:assertEqual(contents(MessageHistory.wireMessages(
            require("koassistant.ui.data_access").sendableMessages(h.messages, features))),
            "user:who is she | assistant:The keeper. | user:since when")
    end)

    TestRunner:test("how far a chat holds the text its messages brought: in memory, by the pages of now", function()
        local h = MessageHistory:new(nil, nil)
        local FILE = "/books/open.epub"
        local function upto(pages, file, messages)
            return MessageHistory.textUpTo(messages or h:getMessages(), file or FILE, pages or 100)
        end
        TestRunner:assertEqual(MessageHistory.textUpTo(nil, FILE, 100), nil)
        h:addUserMessage("a question", true)
        h:bringsText(nil)
        TestRunner:assertEqual(upto(), nil, "a message that brought none")
        h:addUserMessage("the text up to page 40", true)
        h:bringsText({ file = FILE, page = 40, pages = 100 })
        TestRunner:assertEqual(upto(), 40)
        TestRunner:assertEqual(upto(120), nil, "laid out anew since: page 40 is another one")
        TestRunner:assertEqual(upto(100, "/books/other.epub"), nil)
        TestRunner:assertEqual(upto(100, nil, { h:getMessages()[1] }), nil, "a request that leaves that message out")
        h:addAssistantMessage("an answer", "m")
        for _idx, page in ipairs({ 60, 20 }) do
            h:addUserMessage("the text again", true)
            h:bringsText({ file = FILE, page = page, pages = 100 })
        end
        TestRunner:assertEqual(upto(), 60, "the furthest of them")
        h:removeLastUserMessage()
        h:removeLastUserMessage()
        TestRunner:assertEqual(upto(), 40, "one that was taken out again counts no more")
        local saved = {}
        for i, message in ipairs(h:getMessages()) do
            saved[i] = {}
            for key, value in pairs(message) do
                TestRunner:assertEqual(key == "brought" or key == "reach", false, "nothing of it is in the message")
                saved[i][key] = value
            end
        end
        TestRunner:assertEqual(upto(100, nil, MessageHistory:fromSavedMessages(saved, "m"):getMessages()), nil,
            "a chat read back from the history")
    end)

    TestRunner:test("a chat sent without its stored context keeps its question", function()
        -- DataAccess.sendableMessages took the context messages out first
        local h = freeformChat("how are you today")
        local sendable = { h.messages[2], h.messages[3] }
        TestRunner:assertEqual(MessageHistory.wireMessages(sendable), sendable)
    end)
end

local function runAll()
    print("\n=== Testing MessageHistory ===")

    runNewTests()
    runAddMessageTests()
    runTurnCountTests()
    runReasoningTests()
    runClearTests()
    runFromSavedMessagesTests()
    runGetSuggestedTitleTests()
    runCreateResultTextTests()
    runProvenanceTests()
    runWireMessagesTests()

    print(string.format("\n=== Results: %d passed, %d failed ===\n", TestRunner.passed, TestRunner.failed))
    return TestRunner.failed == 0
end

-- Run tests if executed directly
if arg and arg[0] and arg[0]:match("test_message_history%.lua$") then
    local success = runAll()
    os.exit(success and 0 or 1)
end

return {
    runAll = runAll,
    TestRunner = TestRunner,
}
