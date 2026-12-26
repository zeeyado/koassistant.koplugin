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
local OpenRouterHandler = require("koassistant.api.openrouter")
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
    local at_first, _ends, first_marks = blocks(line:rep(1000))
    TestRunner:assertEqual(#at_first, 2)
    TestRunner:assertEqual(at_first[1].text:sub(-1), "\n", "cut at a line's end, never inside a letter")
    local later, _later_ends, later_marks = blocks(line:rep(1100))
    TestRunner:assertEqual(#later, 2)
    TestRunner:assertEqual(later_marks[1], first_marks[1], "ten pages further: a mark at the same place")
    -- over the next step: the mark has moved on, and finds the old one at the end of a block
    -- before it (Anthropic looks back over twenty)
    local over, over_ends, over_marks = blocks(line:rep(1700))
    TestRunner:assertEqual(#over, 3)
    TestRunner:assertEqual(over_marks[1] > first_marks[1], true)
    TestRunner:assertEqual(over_ends[first_marks[1]], 1, "a block ends where the first request had its mark")
    TestRunner:assertEqual(over[1].text, at_first[1].text)
    -- one long line has nowhere to cut, and the line after it does; blanks are no block
    TestRunner:assertEqual(#blocks(("x"):rep(120000)), 1)
    TestRunner:assertEqual(#blocks(("x"):rep(120000) .. "\n" .. line:rep(1000)), 2)
    TestRunner:assertEqual(#blocks(("\n"):rep(60000) .. "a word"), 1)
end)

TestRunner:test("every provider: the text is in its request, and no word of ours beside it", function()
    local json = require("json")
    local lists = require("koassistant.request.model_lists")
    local built = 0
    for provider in pairs(require("koassistant.api.defaults").ProviderDefaults) do
        local ok, handler = pcall(require, "koassistant.api." .. provider)
        if ok and type(handler) == "table" and handler.buildRequestBody then
            local list = lists[provider]
            local body = handler:buildRequestBody(withText("This chapter:\nIt was raining."), {
                provider = provider, model = type(list) == "table" and list[1] or "m", api_key = "k",
                system = { text = "sys" }, api_params = {}, features = { enable_streaming = false },
                conversation_id = "c1",
            }).body
            local wire = json.encode(body)
            TestRunner:assertTrue(wire:find("It was raining.", 1, true) ~= nil, provider .. " sends it")
            TestRunner:assertTrue(not wire:find('"stays"', 1, true) and not wire:find('"is_context"', 1, true),
                provider .. " refuses a field it does not know")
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
            -- a mark on the request body itself (not the system block's own)
            if src:find("body%.cache_control%s*=") then
                senders[#senders + 1] = name
                TestRunner:assertTrue(src:find("one_shot", 1, true) ~= nil,
                    name .. " sends a top-level cache mark and must leave it off a one-shot request")
            end
        end
    end
    table.sort(senders)
    TestRunner:assertEqual(table.concat(senders, " "), "anthropic_request.lua openrouter.lua",
        "the handlers that send a top-level mark (a new one joins this list and reads the flag)")
end)

return TestRunner:summary()
