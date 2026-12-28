-- A request whose answer is saved as a result sends no prompt-cache mark for
-- its messages (B728).
--
-- The mark makes the provider write the whole prompt to its cache, billed above
-- the input price (Anthropic: 1.25 times). A chat reads that cache back on its
-- next turn; an X-Ray, a summary or any other saved result has no next turn, so
-- the write bought nothing: 18% of a whole-book X-Ray, measured 2026-11-18.
--
-- What is checked: the rule (Dialogs._markOneShot), the hand-off from the real
-- request bake to both handlers that send a mark, that a chat keeps its mark,
-- that the mark does not outlive its request, that the one send function of an
-- action calls the rule, and that every handler which sends a mark reads it.
-- And the marks of a text of the book that goes along with every question about
-- it (B1072): the next question, another chat as often as not, reads it back.
-- And the mark where a chat itself ends and lines of ours begin (B1154): each
-- message of a chat about a text reads the conversation before it back
-- (tests/lib/claude_cache.lua and openai_cache.lua have the providers' rules).
--
-- Run: lua tests/unit/test_one_shot_cache.lua  (or lua tests/run_tests.lua --unit)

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

local Dialogs = require("koassistant.ui.dialogs")
local AnthropicHandler = require("koassistant.api.anthropic")
local OpenAIHandler = require("koassistant.api.openai")
local OpenRouterHandler = require("koassistant.api.openrouter")
local ClaudeCache = require("claude_cache")
local OpenAICache = require("openai_cache")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: no cache mark on a one-shot request")
print(string.rep("=", 50))

local MESSAGES = { { role = "user", content = "the book's text, then the task" } }

-- The request config as the dispatch bakes it
local function bake(provider, model, features, action)
    local cfg = {
        provider = provider, model = model,
        provider_settings = {}, features = features or {}, api_key = "test",
    }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
    return cfg
end

local XRAY_LIKE = { id = "saved_result", use_response_caching = true, enable_web_search = false }

TestRunner:test("the rule: marked only when the answer is saved and web search is off", function()
    local cfg = { system = { text = "s" }, features = {} }
    TestRunner:assertEqual(Dialogs._markOneShot(cfg, "/books/a.epub"), true, "a saved result: marked")
    TestRunner:assertEqual(cfg.system.one_shot, true, "the mark is on the request's system table")

    cfg = { system = { text = "s" }, features = {} }
    TestRunner:assertEqual(Dialogs._markOneShot(cfg, nil), false, "nothing saved (a chat): not marked")
    TestRunner:assertEqual(cfg.system.one_shot, nil)
    TestRunner:assertEqual(Dialogs._markOneShot(cfg, false), false, "false: not marked")
    TestRunner:assertEqual(cfg.system.one_shot, nil)

    cfg = { system = { text = "s" }, features = {}, enable_web_search = true }
    TestRunner:assertEqual(Dialogs._markOneShot(cfg, true), false, "web search on for this request: not marked")
    TestRunner:assertEqual(cfg.system.one_shot, nil)

    cfg = { system = { text = "s" }, features = { enable_web_search = true } }
    TestRunner:assertEqual(Dialogs._markOneShot(cfg, true), false,
        "the request follows the global web setting, which is on: not marked")

    cfg = { system = { text = "s" }, features = { enable_web_search = true }, enable_web_search = false }
    TestRunner:assertEqual(Dialogs._markOneShot(cfg, true), true,
        "the action's own web off beats the global on: marked")

    TestRunner:assertEqual(Dialogs._markOneShot({ features = {} }, true), false, "no system table: nothing to mark")
    TestRunner:assertEqual(Dialogs._markOneShot(nil, true), false, "no config: no error")
end)

TestRunner:test("Anthropic: a one-shot request has no top-level mark and keeps the system block's own", function()
    local cfg = bake("anthropic", "claude-sonnet-5-5", {}, XRAY_LIKE)
    TestRunner:assertEqual(cfg.system.enable_caching, true, "the bake asks for caching on Anthropic")

    local chat = AnthropicHandler:buildRequestBody(MESSAGES, cfg)
    TestRunner:assertEqual(chat.body.cache_control and chat.body.cache_control.type, "ephemeral",
        "before the rule runs the request carries the top-level mark (what a chat sends)")

    TestRunner:assertEqual(Dialogs._markOneShot(cfg, "/books/a.epub"), true, "the dispatch marks it")
    local one = AnthropicHandler:buildRequestBody(MESSAGES, cfg)
    TestRunner:assertEqual(one.body.cache_control, nil, "one-shot: no top-level mark")
    local block = one.body.system and one.body.system[1]
    TestRunner:assertTrue(block ~= nil, "the system block is sent")
    TestRunner:assertEqual(block.cache_control and block.cache_control.type, "ephemeral",
        "the system block keeps its own mark (a chain of steps reads it back)")
    TestRunner:assertEqual(one.body.one_shot, nil, "the flag itself is never sent")
    TestRunner:assertEqual(block.one_shot, nil, "nor inside the system block")
    TestRunner:assertEqual(#one.body.messages, 1, "the messages are untouched")
end)

TestRunner:test("OpenRouter: a one-shot request has no mark, a chat keeps it", function()
    local cfg = bake("openrouter", "anthropic/claude-sonnet-5.5", {}, XRAY_LIKE)
    local chat = OpenRouterHandler:buildRequestBody(MESSAGES, cfg)
    TestRunner:assertEqual(chat.body.cache_control and chat.body.cache_control.type, "ephemeral",
        "a chat carries the auto-advancing mark")
    Dialogs._markOneShot(cfg, "/books/a.epub")
    local one = OpenRouterHandler:buildRequestBody(MESSAGES, cfg)
    TestRunner:assertEqual(one.body.cache_control, nil, "one-shot: no mark")
    TestRunner:assertEqual(one.body.one_shot, nil, "the flag itself is never sent")
end)

TestRunner:test("the mark ends with its request: the next bake starts clean", function()
    local cfg = bake("anthropic", "claude-sonnet-5-5", {}, XRAY_LIKE)
    Dialogs._markOneShot(cfg, true)
    TestRunner:assertEqual(cfg.system.one_shot, true)
    -- the same config baked for another request (a chat that follows)
    Dialogs._buildUnifiedRequestConfig(cfg, nil, nil, nil)
    TestRunner:assertEqual(cfg.system.one_shot, nil, "a new system table per request")
    local body = AnthropicHandler:buildRequestBody(MESSAGES, cfg).body
    TestRunner:assertEqual(body.cache_control and body.cache_control.type, "ephemeral",
        "the chat that follows carries the mark again")
end)

-- A text of the book first in the request, as MessageHistory.wireMessages puts it there
local function withText(text)
    return { { role = "user", content = text, is_context = true, stays = true }, { role = "user", content = "who is she" } }
end
-- Every cache mark of a request, the text's own blocks named by their size
local function marksOf(body)
    local out = {}
    for _idx, block in ipairs(type(body.system) == "table" and body.system or {}) do
        if block.cache_control then out[#out + 1] = "system" end
    end
    for _idx, message in ipairs(body.messages) do
        for _j, block in ipairs(type(message.content) == "table" and message.content or {}) do
            if block.cache_control then out[#out + 1] = tostring(#block.text) end
        end
    end
    if body.cache_control then out[#out + 1] = "end" end
    return table.concat(out, " ")
end

TestRunner:test("Anthropic: a text that goes along with every question has a mark of its own", function()
    local cfg = bake("anthropic", "claude-sonnet-5-5", {}, nil)
    local text = "This chapter:\nIt was raining, and the lamp was lit."
    local body = AnthropicHandler:buildRequestBody(withText(text), cfg).body
    TestRunner:assertEqual(marksOf(body), "system " .. #text .. " end")
    TestRunner:assertEqual(body.messages[1].content[1].text, text)
    TestRunner:assertEqual(body.messages[1].content[1].cache_control.type, "ephemeral")
    TestRunner:assertEqual(body.messages[1].role, "user")
    TestRunner:assertEqual(body.messages[1].stays, nil, "the word for it is ours alone")
    TestRunner:assertEqual(body.messages[2].content, "who is she", "the question is as it always was")
    -- no other message ever has one
    TestRunner:assertEqual(marksOf(AnthropicHandler:buildRequestBody(MESSAGES, cfg).body), "system end")
end)

TestRunner:test("Anthropic: a long text is cut in steps, so that what was sent before is found while it grows", function()
    local cfg = bake("anthropic", "claude-sonnet-5-5", {}, nil)
    local line = "A line of the book, some sixty characters long, as they are.\n"
    -- the text's blocks; where each ends, and where a mark stands, counted from the text's start
    local function blocks(text)
        local body = AnthropicHandler:buildRequestBody(withText(text), cfg).body
        local content = body.messages[1].content
        local texts, ends, marks, at = {}, {}, {}, 0
        for i, block in ipairs(content) do
            texts[i], at = block.text, at + #block.text
            ends[at] = i
            if block.cache_control then marks[#marks + 1] = at end
        end
        TestRunner:assertEqual(table.concat(texts), text, "nothing of it is lost")
        TestRunner:assertEqual(marks[#marks], #text, "the text's end has a mark: the same text again")
        TestRunner:assertEqual(#marks, math.min(2, #content))
        -- the most a request may have is four
        TestRunner:assertEqual(select(2, marksOf(body):gsub("%S+", "")), 2 + #marks)
        return content, ends, marks
    end
    TestRunner:assertEqual(#blocks(line:rep(100)), 1, "a short one stays one block")
    local at_first, _ends, first_marks = blocks(line:rep(200))
    TestRunner:assertEqual(#at_first, 2)
    TestRunner:assertEqual(at_first[1].text:sub(-1), "\n", "cut at a line's end, never inside a letter")
    local later, _later_ends, later_marks = blocks(line:rep(220))
    TestRunner:assertEqual(#later, 2)
    TestRunner:assertEqual(later_marks[1], first_marks[1], "a page further: a mark at the same place")
    -- over the next step: the mark has moved on, and finds the old one at the end of a block
    -- before it (Anthropic looks back over twenty)
    local over, over_ends, over_marks = blocks(line:rep(340))
    TestRunner:assertEqual(#over, 3)
    TestRunner:assertEqual(over_marks[1] > first_marks[1], true)
    TestRunner:assertEqual(over_ends[first_marks[1]], 1, "a block ends where the first request had its mark")
    TestRunner:assertEqual(over[1].text, at_first[1].text)
    -- what a reader who has read on pays for again, in a long text: less than one step, and all
    -- of what was sent before is found however far they have come in the five minutes it is kept
    local cache = ClaudeCache.new()
    -- (how much of the text is read back, of how much)
    local function asked(lines, question)
        local messages = withText(line:rep(lines))
        messages[2].content = question
        local body = AnthropicHandler:buildRequestBody(messages, cfg).body
        local got, back = cache:send(body), 0
        for i, block in ipairs(body.messages[1].content) do
            if i <= got.read - #body.system then back = back + #block.text end
        end
        return back, lines * #line
    end
    TestRunner:assertEqual(asked(5000, "who is she"), 0)
    local back, size = asked(5000, "where is this")
    TestRunner:assertEqual(back, size, "the same text: all of it")
    back, size = asked(5150, "what is that")
    TestRunner:assertTrue(back > 5000 * #line - 10000 and back < size, "five pages on: all but the last step of what was sent: " .. back)
    back = asked(5150 + 3000, "and now")
    TestRunner:assertTrue(back > size - 10000, "a hundred pages on: " .. back)
    -- one long line has nowhere to cut, and the line after it does; blanks are no block
    TestRunner:assertEqual(#blocks(("x"):rep(120000)), 1)
    TestRunner:assertEqual(#blocks(("x"):rep(120000) .. "\n" .. line:rep(200)), 2)
    TestRunner:assertEqual(#blocks(("\n"):rep(60000) .. "a word"), 1)
end)

-- What the send funnel (BookToolRunner.queryWith) hands the handler for the `n`th message of a
-- chat: its own messages, what was looked up for an answer in front of it, the last one said to
-- be the chat's end; then the lines of that send alone
local function chatAt(n, opts)
    opts = opts or {}
    local out = {}
    if opts.text then out[1] = { role = "user", content = opts.text, is_context = true, stays = true } end
    for i = 1, n do
        out[#out + 1] = { role = "user", content = "question " .. i }
        if i < n then
            out[#out + 1] = { role = "user", content = "what was looked up for " .. i, is_context = true }
            out[#out + 1] = { role = "assistant", content = "answer " .. i }
        end
    end
    out[#out].chat_end = not opts.unsaid or nil
    if not opts.alone then
        out[#out + 1] = { role = "user", content = "The reader is at " .. n .. "0%.", is_context = true }
        out[#out + 1] = { role = "user", content = "[What you can look up]", is_context = true }
    end
    return out
end

TestRunner:test("Anthropic: each message of a chat about a text reads the conversation before it back", function()
    local cfg = bake("anthropic", "claude-sonnet-5-5", {}, nil)
    -- how far message after message is read back, and how many marks each has
    local function chat(opts)
        local cache, upto, marks = ClaudeCache.new(), {}, {}
        for n = 1, 5 do
            local got = cache:send(AnthropicHandler:buildRequestBody(chatAt(n, opts), cfg).body)
            upto[n], marks[n] = #(got.upto or "") > 40 and "the text or the system" or got.upto or "nothing", got.marks
        end
        return table.concat(upto, " | "), table.concat(marks, " ")
    end
    local read, marks = chat()
    TestRunner:assertEqual(read, "nothing | question 1 | question 2 | question 3 | question 4")
    TestRunner:assertEqual(marks, "3 3 3 3 3")
    -- the control: without it every message pays for the whole conversation again
    TestRunner:assertEqual(chat({ unsaid = true }),
        "nothing | the text or the system | the text or the system | the text or the system | the text or the system")
    -- a chat no lines follow needs none: the mark at its end stands in the right place
    read, marks = chat({ alone = true })
    TestRunner:assertEqual(read, "nothing | question 1 | question 2 | question 3 | question 4")
    TestRunner:assertEqual(marks, "2 2 2 2 2")
    -- with a text that goes along: never a fifth mark, which is refused. A long one has two of
    -- its own, and the system block then goes without
    local line = "A line of the book, some sixty characters long, as they are.\n"
    for _idx, text in ipairs({ "This chapter:\n" .. line, line:rep(1700) }) do
        read, marks = chat({ text = text })
        TestRunner:assertEqual(read, "nothing | question 1 | question 2 | question 3 | question 4", #text)
        TestRunner:assertEqual(marks, "4 4 4 4 4", #text)
        local body = AnthropicHandler:buildRequestBody(chatAt(2, { text = text }), cfg).body
        TestRunner:assertEqual(body.system[1].cache_control ~= nil, #text < 10000, #text)
        TestRunner:assertEqual(cfg.system.enable_caching, true, "on the request alone")
    end
end)

TestRunner:test("Anthropic: the chat's end is marked on its last block, and the chat's own messages stay as they were", function()
    local cfg = bake("anthropic", "claude-sonnet-5-5", {}, nil)
    local sent = chatAt(2)
    local body = AnthropicHandler:buildRequestBody(sent, cfg).body
    TestRunner:assertEqual(marksOf(body), "system " .. #"question 2" .. " end")
    TestRunner:assertEqual(#body.messages, 6)
    TestRunner:assertEqual(body.messages[4].content[1].text, "question 2")
    TestRunner:assertEqual(#body.messages[4].content, 1)
    for _idx, at in ipairs({ 1, 2, 3, 5, 6 }) do
        TestRunner:assertEqual(type(body.messages[at].content), "string", "message " .. at .. " is as it always was")
    end
    TestRunner:assertEqual(sent[4].content, "question 2")
    -- where nothing of ours follows it, the request is what it always was
    TestRunner:assertEqual(marksOf(AnthropicHandler:buildRequestBody(chatAt(2, { alone = true }), cfg).body), "system end")
    -- a message with a picture: the mark is on what it ends with
    local Pictures = require("koassistant.request.pictures")
    local real = Pictures.content
    local parts = { { type = "image", source = {} }, { type = "text", text = "what is this" } }
    Pictures.content = function(msg, ...) return msg.pictures and parts or real(msg, ...) end
    sent[4].pictures = { {} }
    body = AnthropicHandler:buildRequestBody(sent, cfg).body
    Pictures.content = real
    TestRunner:assertEqual(#body.messages[4].content, 2)
    TestRunner:assertEqual(body.messages[4].content[1].cache_control, nil)
    TestRunner:assertEqual(body.messages[4].content[2].cache_control.type, "ephemeral")
    TestRunner:assertEqual(parts[2].cache_control, nil, "on a copy")
end)

-- How far each of five messages of a chat is read back, and how many marks each has
local function readBack(cache, build, opts)
    local upto, marks, blocks = {}, {}, {}
    for n = 1, 5 do
        local got = cache:send(build(chatAt(n, opts)))
        upto[n], marks[n], blocks[n] = #(got.upto or "") > 40 and "the text or the system" or got.upto or "nothing", got.marks, got.blocks
    end
    return table.concat(upto, " | "), table.concat(marks, " ")
end
local EACH_THE_ONE_BEFORE = "nothing | question 1 | question 2 | question 3 | question 4"
local LINE = "A line of the book, some sixty characters long, as they are.\n"

-- OpenAI's two APIs: the first is the one of a request with neither the web nor a search of the text
local OPENAI_APIS = { { name = "Chat Completions", web = false, list = "messages" }, { name = "Responses", web = true, list = "input" } }
local function openai(api, model, action)
    local cfg = bake("openai", model or "gpt-6-luna", {}, action)
    cfg.enable_web_search = api.web
    cfg.conversation_id = "chat_1"
    return cfg, function(messages) return OpenAIHandler:buildRequestBody(messages, cfg).body end
end

TestRunner:test("OpenAI: each message of a chat about a text reads the conversation before it back, on either of its APIs", function()
    for _idx, api in ipairs(OPENAI_APIS) do
        for _i, model in ipairs({ "gpt-6-luna", "gpt-6.2-sol", "gpt-5.6-terra" }) do
            local what = api.name .. ", " .. model
            local _cfg, build = openai(api, model)
            TestRunner:assertTrue(type(build(MESSAGES)[api.list]) == "table", what)
            local read, marks = readBack(OpenAICache.new(), build)
            TestRunner:assertEqual(read, EACH_THE_ONE_BEFORE, what)
            TestRunner:assertEqual(marks, "1 1 1 1 1", what)
            -- the control: without it every message pays for the whole conversation again
            TestRunner:assertEqual(readBack(OpenAICache.new(), build, { unsaid = true }),
                "nothing | the text or the system | the text or the system | the text or the system | the text or the system", what)
            -- a chat no lines follow needs none
            read, marks = readBack(OpenAICache.new(), build, { alone = true })
            TestRunner:assertEqual(read, EACH_THE_ONE_BEFORE, what)
            TestRunner:assertEqual(marks, "0 0 0 0 0", what)
            -- with a text that goes along, short or long
            TestRunner:assertEqual(readBack(OpenAICache.new(), build, { text = "This chapter:\n" .. LINE }), EACH_THE_ONE_BEFORE, what)
            TestRunner:assertEqual(readBack(OpenAICache.new(), build, { text = LINE:rep(4000) }), EACH_THE_ONE_BEFORE, what)
        end
    end
end)

TestRunner:test("OpenAI: a new chat reads the system text of the last one back, and a step of a chain does", function()
    for _idx, api in ipairs(OPENAI_APIS) do
        for _i, one_shot in ipairs({ false, true }) do
            local cache = OpenAICache.new()
            for n = 1, 3 do
                local cfg, build = openai(api)
                cfg.conversation_id, cfg.system.one_shot = "chat_" .. n, one_shot or nil
                local body = build({ { role = "user", content = "asked in " .. n, chat_end = true }, { role = "user", content = "The reader is at 10%." } })
                TestRunner:assertEqual(cache:send(body).upto, n > 1 and cfg.system.text or nil, api.name .. ", chat " .. n)
                TestRunner:assertEqual(body.prompt_cache_key, nil, "requests with different keys read nothing of each other's")
            end
        end
    end
end)

TestRunner:test("OpenAI: the mark is on the last block of the message the chat ends with, and nothing else is changed", function()
    for _idx, api in ipairs(OPENAI_APIS) do
        local cfg, build = openai(api)
        local sent = chatAt(2)
        local list = build(sent)[api.list]
        local plain = build(chatAt(2, { unsaid = true }))[api.list]
        TestRunner:assertEqual(#list, 7, api.name)   -- (the system text, and six messages)
        for at, message in ipairs(list) do
            if at == 5 then
                TestRunner:assertEqual(#message.content, 1)
                TestRunner:assertEqual(message.content[1].type, api.web and "input_text" or "text")
                TestRunner:assertEqual(message.content[1].text, "question 2")
                TestRunner:assertEqual(message.content[1].prompt_cache_breakpoint.mode, "explicit")
            else
                TestRunner:assertEqual(message.content, plain[at].content, api.name .. ", message " .. at)
                TestRunner:assertEqual(type(message.content), "string")
            end
        end
        TestRunner:assertEqual(sent[4].content, "question 2", "the chat's own is as it was")
        TestRunner:assertEqual(cfg.system.text, list[1].content, "the system text first")
        TestRunner:assertEqual(list[1].role, api.web and "developer" or "system")
        TestRunner:assertEqual(build(sent).instructions, nil)
        TestRunner:assertEqual(build(sent).prompt_cache_options, nil, "OpenAI's own mark stays: the lookups of one answer read by it")
    end
end)

TestRunner:test("OpenAI: a text that goes along is read back by the next question about it, in another chat too, while it grows", function()
    for _idx, api in ipairs(OPENAI_APIS) do
        local cache = OpenAICache.new()
        -- the question of a new chat about the text's first `lines` lines; how much of the text is read back
        local function asked(lines, chat)
            local cfg, build = openai(api)
            cfg.conversation_id = chat
            local text = LINE:rep(lines)
            local body = build({ { role = "user", content = text, is_context = true, stays = true },
                { role = "user", content = "asked in " .. chat, chat_end = true }, { role = "user", content = "[What you can look up]", is_context = true } })
            local parts, back = {}, 0
            local got = cache:send(body)
            for i, block in ipairs(body[api.list][2].content) do
                parts[i] = block.text
                TestRunner:assertEqual(block.prompt_cache_breakpoint ~= nil, true, "each step has a mark: OpenAI looks at the marks alone")
                -- (the tools and the system text come before the first)
                if i <= got.read - (got.blocks - 2 - #body[api.list][2].content) then back = back + #block.text end
            end
            TestRunner:assertEqual(table.concat(parts), text, "nothing of it is lost")
            return back, #parts
        end
        local function step(n) return n * 10000 - n * 10000 % #LINE end   -- (where the nth step ends)
        TestRunner:assertEqual(asked(200, "chat a"), 0, api.name)
        TestRunner:assertEqual(asked(200, "chat b"), 200 * #LINE, "the same text again")
        TestRunner:assertEqual(asked(220, "chat c"), step(1), "a page on: its first step")
        TestRunner:assertEqual(asked(660, "chat d"), step(1), "three steps on: that one still")
        local back, parts = asked(680, "chat e")
        TestRunner:assertEqual(back, step(4))
        TestRunner:assertEqual(parts, 5)
    end
end)

TestRunner:test("OpenAI: a very long text has no more marks than are looked at, and is read back as a short one is", function()
    local cfg, build = openai(OPENAI_APIS[1])
    cfg.conversation_id = nil
    local cache = OpenAICache.new()
    local function asked(lines, question)
        local body = build({ { role = "user", content = LINE:rep(lines), is_context = true, stays = true },
            { role = "user", content = question, chat_end = true }, { role = "user", content = "The reader is at 10%." } })
        return cache:send(body), #body.messages[2].content
    end
    local got, parts = asked(20050, "one")
    TestRunner:assertEqual(parts, 123, "over a million characters")
    TestRunner:assertEqual(got.marks, 51, "fifty, and the chat's end")
    TestRunner:assertEqual(asked(20050, "two").read, 1 + parts, "the same text again: all of it")
    got = asked(23050, "three")   -- (a hundred pages on)
    TestRunner:assertEqual(got.read, 1 + parts - 1, "all but what came after the last whole step")
end)

TestRunner:test("OpenAI: of the request of an answer that is saved the system text alone is kept, for the next step of a chain", function()
    for _idx, api in ipairs(OPENAI_APIS) do
        local cfg, build = openai(api, nil, XRAY_LIKE)
        cfg.enable_web_search = false
        TestRunner:assertEqual(build(MESSAGES).prompt_cache_options, nil, "a chat's is")
        TestRunner:assertTrue(OpenAICache.new():send(build(MESSAGES)).written > 0)
        TestRunner:assertEqual(Dialogs._markOneShot(cfg, "/books/a.epub"), true)
        cfg.tools = api.web and { specs = {}, mode = "AUTO" } or nil   -- (what sends it to the other API)
        local cache = OpenAICache.new()
        for step, messages in ipairs({ MESSAGES, withText("This chapter:\nrain"), chatAt(1) }) do
            local body = build(messages)
            TestRunner:assertEqual(body.prompt_cache_options and body.prompt_cache_options.mode, "explicit", api.name)
            local got = cache:send(body)
            TestRunner:assertEqual(got.marks .. " " .. got.written, step == 1 and "1 1" or "1 0", "one mark: nothing of the messages is written")
            TestRunner:assertEqual(got.upto, step > 1 and cfg.system.text or nil, "a step reads the one before it back")
            TestRunner:assertEqual(body.instructions, nil)
            for at, message in ipairs(body[api.list]) do
                TestRunner:assertEqual(type(message.content), at == 1 and "table" or "string", "message " .. at)
            end
            TestRunner:assertEqual(body[api.list][1].content[1].type, api.web and "input_text" or "text")
        end
        TestRunner:assertEqual(build(MESSAGES).one_shot, nil)
    end
end)

TestRunner:test("OpenAI: the models before GPT-5.6, a relay and the Subscription get no word of it", function()
    local json = require("json")
    local Codex = require("koassistant.api.openai_codex")
    local function plain(body, what)
        local wire = json.encode(body)
        TestRunner:assertTrue(not wire:find("prompt_cache_breakpoint", 1, true) and not wire:find("prompt_cache_options", 1, true), what)
        for _idx, message in ipairs(body.input or body.messages) do
            TestRunner:assertEqual(type(message.content), "string", what)
        end
        if body.input then TestRunner:assertTrue(#(body.instructions or "") > 0 and body.input[1].role == "user", what) end
    end
    for _idx, api in ipairs(OPENAI_APIS) do
        for _i, messages in ipairs({ chatAt(3), chatAt(2, { text = LINE:rep(1700) }) }) do
            for _j, one_shot in ipairs({ false, true }) do
                for _k, model in ipairs({ "gpt-5.5", "gpt-5.4-mini", "gpt-5", "gpt-4.1" }) do
                    local cfg, build = openai(api, model)
                    cfg.system.one_shot = one_shot or nil
                    plain(build(messages), model)
                end
                local cfg, build = openai(api)
                cfg.system.one_shot, cfg.base_url = one_shot or nil, "https://relay.example/v1/chat/completions"
                plain(build(messages), "an address of the reader's own")
                -- (one who wrote OpenAI's own address out, as our first sample file did, has them)
                cfg.base_url = require("koassistant.api.defaults").ProviderDefaults.openai.base_url
                TestRunner:assertTrue(json.encode(build(messages)):find("prompt_cache_breakpoint", 1, true) ~= nil, "OpenAI's own, written out")
                cfg = bake("openai_codex", "gpt-6.2-sol", {}, nil)
                cfg.system.one_shot, cfg.oauth = one_shot or nil, { chatgpt_account_id = "a" }
                plain(Codex:buildRequestBody(messages, cfg).body, "the Subscription")
            end
        end
    end
end)

TestRunner:test("OpenRouter: Claude and OpenAI's newer models have their maker's marks, the others none", function()
    local function openrouter(model)
        local cfg = bake("openrouter", model, {}, nil)
        return function(messages) return OpenRouterHandler:buildRequestBody(messages, cfg).body end, cfg
    end
    local build, cfg = openrouter("anthropic/claude-haiku-5.5")
    local read, marks = readBack(ClaudeCache.new(), build)
    TestRunner:assertEqual(read, EACH_THE_ONE_BEFORE)
    TestRunner:assertEqual(marks, "2 2 2 2 2")
    TestRunner:assertEqual(readBack(ClaudeCache.new(), build, { unsaid = true }), "nothing | nothing | nothing | nothing | nothing", "the control")
    read, marks = readBack(ClaudeCache.new(), build, { text = LINE:rep(4000) })
    TestRunner:assertEqual(read, EACH_THE_ONE_BEFORE)
    TestRunner:assertEqual(marks, "4 4 4 4 4", "one more is refused")
    TestRunner:assertEqual(build(chatAt(2)).messages[5].content[1].type, "text")
    Dialogs._markOneShot(cfg, true)
    TestRunner:assertEqual(ClaudeCache.new():send(build(chatAt(2, { text = LINE:rep(4000) }))).marks, 0, "an answer that is saved")

    build, cfg = openrouter("openai/gpt-6-luna")
    read, marks = readBack(OpenAICache.new(), build)
    TestRunner:assertEqual(read, EACH_THE_ONE_BEFORE)
    TestRunner:assertEqual(marks, "1 1 1 1 1")
    TestRunner:assertEqual(build(chatAt(2)).prompt_cache_options, nil, "a chat's end is kept too")
    -- a text that goes along: the next question about it, a chat of its own, reads it back
    local cache = OpenAICache.new()
    for chat, lines in ipairs({ 200, 220 }) do
        cfg.conversation_id = "chat_" .. chat
        TestRunner:assertEqual(cache:send(build(chatAt(1, { text = LINE:rep(lines) }))).read, chat == 1 and 0 or 2,
            "the system text and the text's first step")
    end
    -- an answer that is saved: its system text alone is written, and the next step of a chain reads it
    Dialogs._markOneShot(cfg, true)
    cache = OpenAICache.new()
    for step = 1, 2 do
        cfg.conversation_id = "step_" .. step
        local body = build(chatAt(step, { text = LINE:rep(400) }))
        local got = cache:send(body)
        TestRunner:assertEqual(got.marks .. " " .. got.written, step == 1 and "1 1" or "1 0")
        TestRunner:assertEqual(got.upto, step == 2 and cfg.system.text or nil)
        TestRunner:assertEqual(body.cache_control, nil, "the mark for the request as a whole would write all of it")
    end
    build, cfg = openrouter("openai/gpt-5.5")
    Dialogs._markOneShot(cfg, true)
    TestRunner:assertEqual(build(chatAt(1)).prompt_cache_options, nil, "a model that writes for nothing is told nothing")
    TestRunner:assertEqual(type(build(chatAt(1)).messages[1].content), "string")
    for _idx, model in ipairs({ "google/gemini-3.8-flash", "openai/gpt-oss-120b", "deepseek/deepseek-v4-pro" }) do
        for _i, message in ipairs(openrouter(model)(chatAt(3, { text = LINE:rep(1700) })).messages) do
            TestRunner:assertEqual(type(message.content), "string", model)
        end
    end
end)

TestRunner:test("every provider: the text is in its request, and no word of ours beside it", function()
    local json = require("json")
    local lists = require("koassistant.request.model_lists")
    local built = 0
    for provider in pairs(require("koassistant.api.defaults").ProviderDefaults) do
        local ok, handler = pcall(require, "koassistant.api." .. provider)
        if ok and type(handler) == "table" and handler.buildRequestBody then
            local list = lists[provider]
            local messages = withText("This chapter:\nIt was raining.")
            messages[2].chat_end = true
            local body = handler:buildRequestBody(messages, {
                provider = provider, model = type(list) == "table" and list[1] or "m", api_key = "k",
                system = { text = "sys" }, api_params = {}, features = { enable_streaming = false },
                conversation_id = "c1",
            }).body
            local wire = json.encode(body)
            TestRunner:assertTrue(wire:find("It was raining.", 1, true) ~= nil, provider .. " sends it")
            for _idx, word in ipairs({ "stays", "is_context", "chat_end" }) do
                TestRunner:assertTrue(not wire:find('"' .. word .. '"', 1, true), provider .. " refuses a field it does not know: " .. word)
            end
            built = built + 1
        end
    end
    TestRunner:assertTrue(built > 30, "the built-in providers: " .. built)
end)

TestRunner:test("Anthropic: no mark of its own where nothing would be read back", function()
    local cfg = bake("anthropic", "claude-sonnet-5-5", {}, XRAY_LIKE)
    Dialogs._markOneShot(cfg, "/books/a.epub")
    local body = AnthropicHandler:buildRequestBody(withText("This chapter:\nrain"), cfg).body
    TestRunner:assertEqual(marksOf(body), "system", "an answer that is saved")
    TestRunner:assertEqual(body.messages[1].content, "This chapter:\nrain")
    cfg = bake("anthropic", "claude-sonnet-5-5", {}, nil)
    cfg.system.enable_caching = false
    TestRunner:assertEqual(marksOf(AnthropicHandler:buildRequestBody(withText("This chapter:\nrain"), cfg).body), "",
        "caching turned off")
    TestRunner:assertEqual(marksOf(AnthropicHandler:buildRequestBody(chatAt(2), cfg).body), "", "a chat's end neither")
    cfg = bake("anthropic", "claude-sonnet-5-5", {}, XRAY_LIKE)
    Dialogs._markOneShot(cfg, "/books/a.epub")
    TestRunner:assertEqual(marksOf(AnthropicHandler:buildRequestBody(chatAt(1), cfg).body), "system")
end)

local function readFile(rel)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. rel, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

TestRunner:test("the one send function of an action applies the rule before it sends", function()
    local src = readFile("koassistant/ui/dialogs.lua")
    local from = src:find("local function sendQuery()", 1, true)
    TestRunner:assertTrue(from ~= nil, "sendQuery found")
    local body = src:sub(from, (src:find("\n    end\n", from, true) or from) + 8)
    local mark = body:find("markOneShot(temp_config, cache_enabled or ", 1, true)
    local send = body:find("BookToolRunner.queryWith(", 1, true)
    TestRunner:assertTrue(mark ~= nil, "sendQuery calls the rule with the request's config and whether it saves")
    TestRunner:assertTrue(send ~= nil, "sendQuery sends through the funnel")
    TestRunner:assertEqual(mark ~= nil and send ~= nil and mark < send, true, "the rule runs before the send")
    -- and every send of handlePredefinedPrompt goes through sendQuery: the
    -- function holds one queryWith call for the action's own request
    local count = 0
    for _ in body:gmatch("BookToolRunner%.queryWith%(") do count = count + 1 end
    TestRunner:assertEqual(count, 1, "one send in sendQuery")
end)

TestRunner:test("a run on a section saves its answer too: sendQuery's own lines say so", function()
    -- The section runner turns the action's own caching off on its copy and the
    -- answer is saved under the section's key, so "saves a result" is the
    -- action's cache OR a section scope with a key. The two lines are cut from
    -- the source and run.
    local src = readFile("koassistant/ui/dialogs.lua")
    local a = src:find("        local section_saved = config.features", 1, true)
    TestRunner:assertTrue(a ~= nil, "the section line found")
    local tail = "section_saved.cache_key ~= nil))\n"
    local b = src:find(tail, a, true)
    TestRunner:assertTrue(b ~= nil, "the call found")
    local load_fn = loadstring or load
    local run = assert(load_fn("return function(config, cache_enabled, temp_config, markOneShot)\n"
        .. src:sub(a, b + #tail - 1) .. "end"))()
    local function saves(cache_enabled, features)
        local got
        run({ features = features }, cache_enabled, {}, function(_cfg, saved) got = saved end)
        return got and true or false
    end
    TestRunner:assertEqual(saves("/books/a.epub", {}), true, "the action's own cache")
    TestRunner:assertEqual(saves(nil, { _section_scope = { label = "Part Two", cache_key = "_summary_section:Part Two" } }),
        true, "a section run that saves under the section's key")
    TestRunner:assertEqual(saves(false, { _section_xray = { label = "Part Two", cache_key = "_xray_section:Part Two" } }),
        true, "a section X-Ray")
    TestRunner:assertEqual(saves(nil, { _section_scope = { label = "Up to 40%" } }), false,
        "a scope without a key saves nothing: a chat that may go on keeps its mark")
    TestRunner:assertEqual(saves(nil, {}), false, "a plain chat")
    TestRunner:assertEqual(saves(nil, nil), false, "no features: no error")
end)

TestRunner:test("every handler that sends a mark for the messages reads the one-shot flag", function()
    local lfs = require("lfs")
    local dir = PLUGIN_DIR .. "/koassistant/api"
    local senders = {}
    for name in lfs.dir(dir) do
        if name:match("%.lua$") then
            local src = readFile("koassistant/api/" .. name)
            -- a mark on the request body itself (not the system block's own), or marks in its
            -- messages (cache_marks.lua; openai_compatible.lua asks the handler, and has none itself)
            if src:find("body%.cache_control%s*=") or src:find("CacheMarks.new(", 1, true) or src:find(":cacheMarks(", 1, true) then
                senders[#senders + 1] = name
                TestRunner:assertTrue(src:find("one_shot", 1, true) ~= nil or name == "openai_compatible.lua",
                    name .. " sends cache marks and must leave them off a one-shot request")
            end
        end
    end
    table.sort(senders)
    TestRunner:assertEqual(table.concat(senders, " "), "anthropic_request.lua openai.lua openai_compatible.lua openrouter.lua",
        "the handlers that send marks (a new one joins this list and reads the flag)")
end)

return TestRunner:summary()
