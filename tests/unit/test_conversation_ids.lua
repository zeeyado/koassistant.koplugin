-- Conversation ids (B285 / issue #107, 2026-09-05).
--
-- A chat carries ONE id from its first message: MessageHistory mints
-- `conversation_id` at creation, a resumed chat takes its saved id, and the
-- save sites adopt it as the chat id (so the id on disk equals the id the
-- wire saw). Providers that route by conversation get it: OpenCode's
-- x-opencode-session header (required by OpenCode), OpenRouter's session_id,
-- OpenAI's prompt_cache_key. Every other host gets nothing.
--
-- Run: lua tests/run_tests.lua --unit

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

local TestRunner = { passed = 0, failed = 0 }

function TestRunner.assert(condition, message)
    if condition then
        TestRunner.passed = TestRunner.passed + 1
    else
        TestRunner.failed = TestRunner.failed + 1
        print("  FAIL: " .. message)
    end
end

print("test_conversation_ids: one id per chat, from the first message to the wire")

local MessageHistory = require("koassistant.request.message_history")
local MESSAGES = { { role = "user", content = "hi" } }

local function cfg(provider, extra)
    local c = {
        provider = provider,
        model = "any-model",
        api_key = "test-key",
        system = { text = "sys" },
        api_params = {},
        features = { enable_streaming = false },
    }
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end

-- 1. Minted at birth, unique, chat-id shaped (time_random, like generateChatId)
do
    local a = MessageHistory:new(nil, nil)
    local b = MessageHistory:new(nil, nil)
    TestRunner.assert(type(a.conversation_id) == "string" and a.conversation_id:match("^%d+_%d+$"),
        "a fresh chat carries a conversation id of the chat-id shape")
    TestRunner.assert(a.conversation_id ~= b.conversation_id,
        "two fresh chats get different ids")
    TestRunner.assert(a.chat_id == nil,
        "chat_id stays nil until the chat is saved (presence still means 'on disk')")
end

-- 2. A resumed chat keeps its saved id
do
    local h = MessageHistory:fromSavedMessages(MESSAGES, "m", "1700000000_123456", nil, nil, nil)
    TestRunner.assert(h.conversation_id == "1700000000_123456",
        "fromSavedMessages adopts the saved chat id as the conversation id")
    TestRunner.assert(h.chat_id == "1700000000_123456", "and keeps chat_id as before")
    local legacy = MessageHistory:fromSavedMessages(MESSAGES, "m", nil, nil, nil, nil)
    TestRunner.assert(type(legacy.conversation_id) == "string",
        "a saved chat without an id still gets a conversation id")
end

-- 3. OpenCode: header present with an id, absent without one
do
    local H = require("opencode")
    local built = H:buildRequestBody(MESSAGES, cfg("opencode", { conversation_id = "17_1" }))
    TestRunner.assert(built.headers["x-opencode-session"] == "17_1",
        "opencode sends x-opencode-session = the conversation id")
    TestRunner.assert(built.headers["Authorization"] == "Bearer test-key", "opencode keeps Bearer auth")
    local bare = H:buildRequestBody(MESSAGES, cfg("opencode"))
    TestRunner.assert(bare.headers["x-opencode-session"] == nil,
        "no conversation (probe / fetch) = no session header")
    TestRunner.assert(built.url == "https://opencode.ai/zen/v1/chat/completions",
        "default base URL is the Zen endpoint, got " .. tostring(built.url))
end

-- 4. OpenCode Go is its own provider: own endpoint, same header, its OWN key entry
do
    local G = require("opencode_go")
    local built = G:buildRequestBody(MESSAGES, cfg("opencode_go", { conversation_id = "17_9" }))
    TestRunner.assert(built.headers["x-opencode-session"] == "17_9", "opencode_go sends the session header")
    local ConfigHelper = require("koassistant.core.config_helper")
    local merged = ConfigHelper:mergeWithDefaults({ provider = "opencode_go", features = {} })
    local go_url = G:buildRequestBody(MESSAGES, merged).url
    TestRunner.assert(go_url == "https://opencode.ai/zen/go/v1/chat/completions",
        "opencode_go merges to the Go endpoint, got " .. tostring(go_url))
    local zen = ConfigHelper:mergeWithDefaults({ provider = "opencode", features = {} })
    local zen_url = require("opencode"):buildRequestBody(MESSAGES, zen).url
    TestRunner.assert(zen_url == "https://opencode.ai/zen/v1/chat/completions",
        "opencode merges to the Zen endpoint, got " .. tostring(zen_url))

    local Base = require("koassistant.api.base")
    local saved = package.loaded["apikeys"]
    package.loaded["apikeys"] = { opencode = "zen-key" }
    TestRunner.assert(#Base.listApiKeys("opencode_go", nil) == 0,
        "no hidden key sharing: Go with only a Zen key stored has no key (maintainer 2026-09-05)")
    package.loaded["apikeys"] = { opencode = "zen-key", opencode_go = "go-key" }
    local keys = Base.listApiKeys("opencode_go", nil)
    TestRunner.assert(#keys == 1 and keys[1].key == "go-key", "Go reads its own entry only")
    package.loaded["apikeys"] = saved
end

-- 5. A custom provider pointed at opencode.ai gets the header too; other hosts never do
do
    local C = require("custom_openai")
    local oc = C:buildRequestBody(MESSAGES, cfg("custom_oc",
        { base_url = "https://opencode.ai/zen/go/v1/chat/completions", conversation_id = "17_2" }))
    TestRunner.assert(oc.headers["x-opencode-session"] == "17_2",
        "custom provider on opencode.ai sends the session header")
    local other = C:buildRequestBody(MESSAGES, cfg("custom_x",
        { base_url = "https://example.com/v1/chat/completions", conversation_id = "17_3" }))
    TestRunner.assert(other.headers["x-opencode-session"] == nil,
        "custom provider on another host sends no session header")
    local lookalike = C:buildRequestBody(MESSAGES, cfg("custom_y",
        { base_url = "https://opencode.ai.example.com/v1/chat/completions", conversation_id = "17_4" }))
    TestRunner.assert(lookalike.headers["x-opencode-session"] == nil,
        "a look-alike host is not opencode.ai")
end

-- 6. OpenRouter session_id + OpenAI prompt_cache_key ride the same id; absent without one
do
    local OR = require("openrouter")
    local b = OR:buildRequestBody(MESSAGES, cfg("openrouter", { conversation_id = "17_5" }))
    TestRunner.assert(b.body.session_id == "17_5", "openrouter sends session_id")
    TestRunner.assert(OR:buildRequestBody(MESSAGES, cfg("openrouter")).body.session_id == nil,
        "openrouter sends no session_id without a conversation")

    local OA = require("openai")
    local chat = OA:buildRequestBody(MESSAGES, cfg("openai", { model = "gpt-4o-mini", conversation_id = "17_6" }))
    TestRunner.assert(chat.body.prompt_cache_key == "17_6", "openai chat wire sends prompt_cache_key")
    local resp = OA:buildRequestBody(MESSAGES, cfg("openai",
        { model = "gpt-5.5", conversation_id = "17_7", enable_web_search = true }))
    TestRunner.assert(resp.body.prompt_cache_key == "17_7",
        "openai Responses wire sends prompt_cache_key too, url " .. tostring(resp.url))
    TestRunner.assert(OA:buildRequestBody(MESSAGES, cfg("openai", { model = "gpt-4o-mini" })).body.prompt_cache_key == nil,
        "openai sends no prompt_cache_key without a conversation")
    -- (from GPT-5.6 on it only keeps apart what two chats have in common: koassistant/request/cache_marks.lua)
    TestRunner.assert(OA:buildRequestBody(MESSAGES, cfg("openai", { model = "gpt-6-luna", conversation_id = "17_6" })).body.prompt_cache_key == nil,
        "openai sends no prompt_cache_key to the models that read back by marks")

    -- A text of the book that goes along with every question about it (B1072): the key is
    -- the text's, the same for the next question, which is a chat of its own
    local function asking(question)
        local h = MessageHistory:new()
        h:addUserMessage("[User Question]\n" .. question, true)
        h:addUnsavedText("[a line]", "This chapter:\nIt was raining, and the lamp was lit.")
        return MessageHistory.wireMessages(h:getMessages()), h.conversation_id
    end
    local one, one_id = asking("who is she")
    local two, two_id = asking("and him")
    for _idx, extra in ipairs({ { model = "gpt-4o-mini" }, { model = "gpt-5.5", enable_web_search = true } }) do
        local function key(messages, id)
            local c = cfg("openai", extra)
            c.conversation_id = id
            return OA:buildRequestBody(messages, c).body.prompt_cache_key
        end
        local first = key(one, one_id)
        TestRunner.assert(first == MessageHistory.textKey(one) and first ~= nil,
            extra.model .. ": the text's own key, got " .. tostring(first))
        TestRunner.assert(key(two, two_id) == first, extra.model .. ": the same for another chat about it")
        TestRunner.assert(key(one, nil) == nil, extra.model .. ": none without a conversation")
        TestRunner.assert(#first <= 64, "OpenAI takes 64 characters at most")
    end
    -- OpenRouter's session is what the provider's cache is found by: the text's too, whatever the model
    for _idx, model in ipairs({ "openai/gpt-6-luna", "anthropic/claude-haiku-5.5", "deepseek/deepseek-v4-pro" }) do
        local function session(messages, id, one_shot)
            local c = cfg("openrouter", { model = model, conversation_id = id })
            c.system.one_shot = one_shot
            return OR:buildRequestBody(messages, c).body.session_id
        end
        TestRunner.assert(session(one, one_id) == MessageHistory.textKey(one), model .. ": the text's own")
        TestRunner.assert(session(two, two_id) == MessageHistory.textKey(one), model .. ": the same for another chat about it")
        TestRunner.assert(session(one, nil) == nil, model .. ": none without a conversation")
        -- (the next step of a chain has another id, and nothing but the system text in common)
        TestRunner.assert(session(one, one_id, true) == nil and session(MESSAGES, one_id, true) == nil,
            model .. ": none on an answer that is saved")
    end
    -- nobody else is told of it
    for _idx, name in ipairs({ "openrouter", "deepseek", "groq" }) do
        local body = require(name):buildRequestBody(one, cfg(name, { conversation_id = one_id })).body
        TestRunner.assert(body.prompt_cache_key == nil and (name == "openrouter") == (body.session_id ~= nil),
            name .. ": as before")
        for _j, message in ipairs(body.messages) do
            TestRunner.assert(message.stays == nil and message.is_context == nil, name .. ": no mark of ours in a message")
        end
    end
end

-- 7. Hosts that documented no use for it get nothing (deliberate, maintainer 2026-09-04)
do
    for _idx, name in ipairs({ "deepseek", "groq", "cerebras" }) do
        local H = require(name)
        local b = H:buildRequestBody(MESSAGES, cfg(name, { conversation_id = "17_8" }))
        local leaked = b.headers["x-opencode-session"] or b.body.session_id or b.body.prompt_cache_key
        TestRunner.assert(leaked == nil, name .. " sends no conversation id in any form")
    end
end

-- 8. Every transport names the plugin
do
    local Base = require("koassistant.api.base")
    TestRunner.assert(type(Base.USER_AGENT) == "string" and Base.USER_AGENT:match("^KOAssistant/%S+$"),
        "USER_AGENT is KOAssistant/<version>, got " .. tostring(Base.USER_AGENT))
    local h = Base.withUserAgent({ ["Content-Type"] = "application/json" })
    TestRunner.assert(h["User-Agent"] == Base.USER_AGENT, "withUserAgent adds the header")
    local kept = Base.withUserAgent({ ["User-Agent"] = "Custom/1" })
    TestRunner.assert(kept["User-Agent"] == "Custom/1", "an explicit User-Agent (Codex) is kept")
    TestRunner.assert(Base.withUserAgent(nil)["User-Agent"] == Base.USER_AGENT, "nil headers become a table with the agent")
end

print(string.format("\n%d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
