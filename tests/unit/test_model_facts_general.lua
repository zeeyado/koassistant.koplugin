--[[
The general reader of a provider's model list, from the list to a request (B892).

A server a person adds, and a provider the plugin has from its documentation
alone, has no rows that anybody probed. What its own list says of a model is read
by the names of the fields (koassistant/request/model_facts.lua) and decides what
is sent: whether reasoning can be turned off, the levels, tools, a temperature,
pictures, the longest answer, the window. This file checks

- the reader, on entries cut from eight providers' public lists as they served
  them on 2026-12-27 (tests/fixtures/model_lists/; long free text and prices
  dropped, nothing else), on the shapes local servers document, and on what must
  read as "nothing said"
- the resolution: such a provider's own word comes before the plugin's guesses
  and after a row of ours that names the very model
- the request: the real bake and the real handlers, for an action that turns
  reasoning off and for the Maximum stance

The three providers with a reader of their own, the record and its file are
test_model_facts.lua's.

Run: lua tests/unit/test_model_facts_general.lua  (or lua tests/run_tests.lua --unit)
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
    return tests_dir
end
local tests_dir = setupPaths()
require("mock_koreader")
package.loaded["ui/widget/buttondialog"] = package.loaded["ui/widget/buttondialog"] or {}

local json = require("json")
local ModelFacts = require("koassistant.request.model_facts")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local ModelLists = require("koassistant.request.model_lists")
local Actions = require("koassistant.prompts.actions")
local TestRunner = require("test_runner"):new()

local dialogs_ok, Dialogs = pcall(require, "koassistant.ui.dialogs")
if not dialogs_ok then
    local why = Dialogs
    Dialogs = { _buildUnifiedRequestConfig = function() error("dialogs did not load: " .. tostring(why)) end }
end

ModelOverrides._setUserForTests(false)     -- no custom_models.lua from disk
ModelOverrides._setDerivedForTests(false)  -- no fetched facts from disk

print("")
print(string.rep("=", 50))
print("  Any provider's model list, read by its names (B892)")
print(string.rep("=", 50))

local PUBLIC = { "cerebras", "chutes", "deepinfra", "featherless", "novita", "requesty", "sambanova", "trustedrouter", "vercel" }
local LISTS = {}
for _idx, provider in ipairs(PUBLIC) do
    local handle = assert(io.open(tests_dir .. "/fixtures/model_lists/" .. provider .. ".json", "rb"))
    LISTS[provider] = ModelFacts.fromList(provider, (json.decode(handle:read("*a"))))
    handle:close()
end

-- One entry of a server the reader added, as its text comes over the wire
local function read(text)
    return ModelFacts.read("custom_lab", (json.decode(text)))
end

-- The facts in one line, each field in its place: a fact that is not in the
-- expected line fails as one that is missing does
local function said(facts)
    if not facts then return "nothing" end
    local out = {}
    local function add(value, yes, no)
        if value ~= nil then out[#out + 1] = value and yes or no end
    end
    add(facts.reasoning, "reasons", "no reasoning")
    add(facts.can_disable, "off", "no off")
    if facts.off then out[#out + 1] = "off is " .. facts.off end
    add(facts.default_on, "on unasked", "quiet unasked")
    if facts.efforts then out[#out + 1] = table.concat(facts.efforts, "/") end
    add(facts.open_efforts, "some level", "?")
    if facts.default_effort then out[#out + 1] = "default " .. facts.default_effort end
    add(facts.tools, "tools", "no tools")
    add(facts.forced_tool, "forced call", "no forced call")
    add(facts.temperature, "temperature", "no temperature")
    add(facts.pictures, "pictures", "no pictures")
    if facts.max_output then out[#out + 1] = "answer " .. facts.max_output end
    if facts.context then out[#out + 1] = "window " .. facts.context end
    if facts.retires then out[#out + 1] = "retires " .. facts.retires end
    return table.concat(out, ", ")
end

-- ── The reader ──────────────────────────────────────────────────────────────

print("  [the reader]")

TestRunner:test("nine public lists: what each says of its models, and nothing more", function()
    local EXPECT = {
        cerebras = {
            ["gpt-oss-120b"] = "reasons, tools, temperature, no pictures, answer 40960, window 131072",
            ["inkling-2-small"] = "reasons, tools, temperature, pictures, answer 40960, window 262144",
            ["qwen-3.8-27b"] = "reasons, tools, temperature, pictures, answer 32768, window 65536",
        },
        chutes = {
            ["Qwen/Qwen3-30B-A3B-Instruct-2507-TEE"] = "tools, no pictures, answer 65536, window 262144",
            ["Qwen/Qwen3.8-27B-TEE"] = "reasons, tools, pictures, answer 65536, window 262144",
            ["zai-org/GLM-5.1-TEE"] = "reasons, tools, no pictures, answer 65535, window 202752",
        },
        deepinfra = {
            -- its max_tokens is the window again: no word on the longest answer
            ["openai/gpt-oss-120b"] = "reasons, some level, window 131072",
            ["meta-llama/Llama-3.3-70B-Instruct-Turbo"] = "window 131072",
            ["deepseek-ai/DeepSeek-V4-Pro"] = "reasons, window 1048576",
        },
        featherless = {
            ["meta-models/Muse-Glimmer-1.5-30B"] = "pictures, window 131072",
            ["Qwen/Qwen4-35B-A3B"] = "pictures, answer 32768, window 1048576",
            ["deepseek-ai/DeepSeek-V4.1-Flash-1214"] = "answer 32768, window 1048576",
            ["meta-llama/Llama-3.1-8B-Instruct"] = "tools, window 32768",
        },
        novita = {
            ["deepseek/deepseek-v4-pro"] = "reasons, tools, no pictures, answer 393216, window 1048576",
            ["deepseek/deepseek-v4.1-flash"] = "reasons, tools, pictures, answer 393216, window 1048576",
        },
        requesty = {
            ["anthropic/claude-fable-5.1"] =
                "reasons, no off, low/medium/high/xhigh/max, tools, pictures, answer 128000, window 1000000",
            ["anthropic/claude-opus-5-6"] =
                "reasons, no off, low/medium/high/xhigh/max, tools, pictures, answer 128000, window 1000000",
            ["openai/gpt-5.5"] = "reasons, off, low/medium/high/xhigh, tools, pictures, answer 128000, window 1050000",
        },
        sambanova = {
            ["GLM-5.3"] = "answer 1048576, window 1048576",
            ["gpt-oss-120b"] = "answer 131072, window 131072",
        },
        trustedrouter = {
            ["deepseek/deepseek-v4-flash"] =
                "reasons, off, quiet unasked, high/xhigh, default high, tools, temperature, no pictures, answer 393216, window 1048576",
            ["anthropic/claude-sonnet-5.6"] =
                "reasons, no off, quiet unasked, low/medium/high/xhigh/max, default medium, tools, pictures, answer 128000, window 1000000",
            ["openai/gpt-oss-safeguard-120b"] = "reasons, tools, no pictures, answer 16000, window 131072",
            ["trustedrouter/zdr"] = "tools, pictures, window 1048576",
        },
        vercel = {
            ["moonshotai/kimi-k3"] =
                "reasons, no off, low/high/max, tools, no temperature, pictures, answer 131072, window 1000000",
            ["anthropic/claude-haiku-5.5"] =
                "reasons, off, low/medium/high/xhigh/max, tools, no temperature, pictures, answer 128000, window 1000000",
            ["openai/gpt-5"] =
                "reasons, no off, minimal/low/medium/high, tools, no temperature, pictures, answer 128000, window 400000",
            ["alibaba/qwen-3-14b"] = "reasons, off, tools, temperature, no pictures, answer 16384, window 40960",
            -- here max_tokens is the longest answer, also where it equals the window
            ["deepseek/deepseek-v4-pro"] =
                "reasons, off, low/high/max, tools, temperature, no pictures, answer 1048600, window 1048600",
            ["anthropic/claude-opus-5.6"] =
                "reasons, no off, low/medium/high/xhigh/max, tools, no temperature, pictures, answer 128000, window 1000000",
        },
    }
    for _idx, provider in ipairs(PUBLIC) do
        local count = 0
        for id, facts in pairs(LISTS[provider]) do
            count = count + 1
            TestRunner:assertEqual(said(facts), EXPECT[provider][id], provider .. ": " .. id)
        end
        for id in pairs(EXPECT[provider]) do
            TestRunner:assertTrue(LISTS[provider][id] ~= nil, provider .. " has " .. id)
            count = count - 1
        end
        TestRunner:assertEqual(count, 0, provider .. ": every model")
    end
end)

TestRunner:test("servers people run themselves, and Ark, in the words they document", function()
    for name, case in pairs({
        ["vLLM"] = { [=[{"id":"lab/m","object":"model","created":1,"owned_by":"vllm","root":"lab/m","parent":null,
            "max_model_len":32768,"permission":[{"id":"p","allow_sampling":true,"group":null}]}]=], "window 32768" },
        ["llama.cpp: the window it was started with, not the trained one"] = {
            [=[{"id":"m.gguf","object":"model","owned_by":"llamacpp",
            "meta":{"vocab_type":2,"n_ctx_train":131072,"n_ctx":8192,"n_embd":4096,"n_params":8030261312}}]=], "window 8192" },
        ["llama.cpp: the trained window alone says nothing"] = {
            [=[{"id":"m.gguf","object":"model","meta":{"n_ctx_train":131072}}]=], "nothing" },
        ["LM Studio: the window it loaded, a model that sees, tools"] = {
            [=[{"id":"m","object":"model","type":"vlm","state":"loaded","max_context_length":131072,
            "loaded_context_length":4096,"capabilities":["tool_use"]}]=], "tools, pictures, window 4096" },
        ["LM Studio: a model that is not loaded"] = {
            [=[{"id":"m","type":"llm","state":"not-loaded","max_context_length":131072}]=], "window 131072" },
        ["Ark"] = { [=[{"id":"doubao","modalities":{"input_modalities":["text","image"],"output_modalities":["text"]},
            "features":{"tools":{"function_calling":true}},
            "token_limits":{"context_window":262144,"max_output_token_length":65536}}]=],
            "tools, pictures, answer 65536, window 262144" },
        ["Mistral's and Groq's words"] = { [=[{"id":"m","max_context_length":131072,
            "capabilities":{"function_calling":true,"vision":false},"max_completion_tokens":32768}]=],
            "tools, no pictures, answer 32768, window 131072" },
        ["a gateway in OpenRouter's words"] = { [=[{"id":"lab/m","context_length":200000,
            "architecture":{"input_modalities":["text","image"]},"top_provider":{"max_completion_tokens":64000},
            "supported_parameters":["tools","tool_choice","reasoning","temperature"],
            "reasoning":{"mandatory":true,"default_enabled":true,"supported_efforts":["high","low","turbo"],
            "default_effort":"high"},"expiration_date":"2027-03-01T00:00:00Z"}]=],
            "reasons, no off, on unasked, low/high, default high, tools, temperature, pictures, answer 64000, "
            .. "window 200000, retires 2027-03-01" },
    }) do
        TestRunner:assertEqual(said(read(case[1])), case[2], name)
    end
end)

TestRunner:test("the levels and off: \"none\" or a toggle is an off, levels without them say nothing of it", function()
    for text, want in pairs({
        [ [=[{"reasoning":{"supported_efforts":["none","low","high"]}}]=] ] = "reasons, off, low/high",
        [ [=[{"reasoning":{"supported_efforts":["low","high"]}}]=] ] = "reasons, low/high",
        [ [=[{"supported_reasoning_efforts":["medium","low"],"default_reasoning_effort":"medium"}]=] ] =
            "reasons, low/medium, default medium",
        [ [=[{"reasoning":{"toggle":true}}]=] ] = "reasons, off",
        [ [=[{"capabilities":{"reasoning":{"supported":true,"toggle":true,"effort":["low","high"]}}}]=] ] =
            "reasons, off, low/high",
        [ [=[{"reasoning_options":[{"type":"budget_tokens"}]}]=] ] = "reasons",
        [ [=[{"reasoning":{"mandatory":false,"default_enabled":false}}]=] ] = "reasons, off, quiet unasked",
        [ [=[{"supported_reasoning_efforts":["none","low"],"default_reasoning_effort":"none"}]=] ] =
            "reasons, off, quiet unasked, low",
        [ [=[{"supported_parameters":["reasoning_effort","reasoning"]}]=] ] = "reasons, some level",
        [ [=[{"reasoning":true}]=] ] = "reasons",
        -- Two providers' own lists, 2026-12-27. DeepSeek's names three levels and no
        -- "none", and "none" stops this very model when it is sent.
        [ [=[{"id":"deepseek-flash","object":"model","name":"DeepSeek-V4.1-Flash","context_window":1048576,
            "max_output_tokens":393216,"input_modalities":["text","image"],"output_modalities":["text"],
            "effort":{"supported_levels":["low","high","max"],"default_level":"high"}}]=] ] =
            "reasons, low/high/max, default high, pictures, answer 393216, window 1048576",
        [ [=[{"id":"mistral-small-latest","capabilities":{"completion_chat":true,"function_calling":true,
            "reasoning":true,"vision":true,"ocr":false},"max_context_length":262144,"max_images":8,
            "reasoning_efforts":["none","high"],"deprecation":null,"default_model_temperature":0.3}]=] ] =
            "reasons, off, high, tools, pictures, window 262144",
    }) do
        TestRunner:assertEqual(said(read(text)), want, text)
    end
    -- The two lists that name every way there is: what they leave out is not taken
    for _idx, provider in ipairs({ "vercel", "requesty" }) do
        for text, want in pairs({
            [ [=[{"reasoning":{"supported_efforts":["low","high"]}}]=] ] = "reasons, no off, low/high",
            [ [=[{"reasoning_options":[{"type":"budget_tokens"}]}]=] ] = "reasons, no off",
            [ [=[{"reasoning":{"supported_efforts":["none","high"]}}]=] ] = "reasons, off, high",
            [ [=[{"supports_reasoning":true}]=] ] = "reasons",
        }) do
            TestRunner:assertEqual(said(ModelFacts.read(provider, (json.decode(text)))), want, provider .. ": " .. text)
        end
    end
end)

TestRunner:test("a silence is never a no, and a yes in one place counts over a no in another", function()
    TestRunner:assertEqual(said(read([=[{"id":"m","context_length":8000,"supported_parameters":["top_p","stop"]}]=])),
        "window 8000", "words without tools or a temperature: nothing about them")
    TestRunner:assertEqual(said(read([=[{"id":"m","supports_tools":false,"supports_vision":false,"supports_reasoning":false}]=])),
        "no reasoning, no tools, no pictures", "a no that is said")
    TestRunner:assertEqual(said(read([=[{"id":"m","capabilities":{"tools":false},"supported_parameters":["tools"]}]=])),
        "tools", "two places that disagree")
    TestRunner:assertEqual(said(read([=[{"id":"m","capabilities":{"tools":true,"tool_choice":false}}]=])),
        "tools, no forced call", "a choice of tool that is not taken")
    TestRunner:assertEqual(said(read([=[{"id":"m","tags":["Tool Use","image-input","THINKING"]}]=])),
        "reasons, tools, pictures", "however the words are written")
    TestRunner:assertEqual(said(read([=[{"id":"m","input_modalities":["text"],"tags":["vision"]}]=])),
        "no pictures", "a list of what goes in says more than a tag")
end)

TestRunner:test("null, an empty object and a value of another kind say nothing", function()
    TestRunner:assertEqual(said(read([=[{"id":"m","context_length":null,"max_output_tokens":null,"reasoning":null,
        "supported_features":null,"reasoning_options":null,"temperature":null,"architecture":null,"tags":null,
        "capabilities":null,"input_modalities":null,"expiration_date":null,"supports_tools":null}]=])), "nothing", "null")
    TestRunner:assertEqual(said(read([=[{"id":"m","reasoning":{},"capabilities":{},"tags":[],"input_modalities":[],
        "supported_parameters":[],"reasoning_options":[]}]=])), "nothing", "empty")
    TestRunner:assertEqual(said(read([=[{"id":"m","reasoning":{"supported":false}}]=])), "no reasoning",
        "an object that says no is a no")
    TestRunner:assertEqual(said(read([=[{"id":"m","context_length":"131072","max_output_tokens":"8192"}]=])),
        "answer 8192, window 131072", "a number written as text")
    TestRunner:assertEqual(said(read([=[{"id":"m","context_length":"128K","max_output_tokens":0,"max_tokens":-1,
        "tags":[7,true,{"a":1}],"expiration_date":"soon","reasoning":"yes","supported_reasoning_efforts":"all"}]=])),
        "nothing", "what is no number, no day and no word")
    TestRunner:assertEqual(ModelFacts.read("custom_lab", "text"), nil, "no entry at all")
end)

TestRunner:test("max_tokens is the longest answer where it is shorter than the window, and else nothing", function()
    TestRunner:assertEqual(said(read([=[{"id":"m","context_window":100000,"max_tokens":8000}]=])),
        "answer 8000, window 100000", "shorter")
    TestRunner:assertEqual(said(read([=[{"id":"m","context_window":100000,"max_tokens":100000}]=])),
        "window 100000", "the window again")
    TestRunner:assertEqual(said(read([=[{"id":"m","max_tokens":100000}]=])), "nothing", "alone: which of the two, nobody knows")
    TestRunner:assertEqual(said(read([=[{"id":"m","context_window":100000,"max_tokens":8000,"max_output_tokens":4000}]=])),
        "answer 4000, window 100000", "a field that says so comes first")
end)

TestRunner:test("the list's rows: under data, under models, or the answer itself", function()
    for shape, text in pairs({
        data = [=[{"object":"list","data":[{"id":"a","context_length":8000}]}]=],
        models = [=[{"models":[{"id":"a","context_length":8000}]}]=],
        ["the answer"] = [=[[{"id":"a","context_length":8000}]]=],
    }) do
        local list = ModelFacts.fromList("custom_lab", (json.decode(text)))
        TestRunner:assertEqual(said(list and list.a), "window 8000", shape)
    end
    TestRunner:assertEqual(next(ModelFacts.fromList("custom_lab", { "a", "b" })), nil, "a list of names alone")
end)

TestRunner:test("the address of one model: where there is one, and where nobody has asked", function()
    local url, unsure = ModelFacts.oneModelUrl("vercel", "https://host/v1/models", "lab/m 1")
    TestRunner:assertEqual(url, "https://host/v1/models/lab/m%201", "under the list")
    TestRunner:assertEqual(unsure, nil, "asked, and it answers")
    url, unsure = ModelFacts.oneModelUrl("custom_lab", "http://127.0.0.1:8000/v1/models", "m")
    TestRunner:assertEqual(url, "http://127.0.0.1:8000/v1/models/m", "a server the reader added: OpenAI's own place")
    TestRunner:assertEqual(unsure, true, "which may not be there: the list is read then")
    TestRunner:assertEqual(ModelFacts.oneModelUrl("featherless", "https://host/v1/models?per_page=1000", "a/b"),
        "https://host/v1/models/a/b", "without the list's own question")
    for _idx, provider in ipairs({ "chutes", "deepinfra", "requesty", "trustedrouter", "bedrock", "openai" }) do
        TestRunner:assertEqual(ModelFacts.oneModelUrl(provider, "https://host/v1/models", "m"), nil,
            provider .. ": the list, or nothing")
    end
    TestRunner:assertEqual(ModelFacts.oneModelUrl("custom_lab", "https://host/v1/models", "../keys"), nil,
        "a name that would climb out of the list's address")
end)

-- ── The resolution ──────────────────────────────────────────────────────────

print("  [the resolution]")

-- Runs `fn` with these stated records in place (no file is touched)
local function withStated(records, fn, learned)
    local derived = { version = 1 }
    for provider, models in pairs(records) do
        derived[provider] = {}
        for model, facts in pairs(models) do
            derived[provider][model] = { fetched = 0, params = {}, stated = facts,
                learned = learned and learned[provider] and learned[provider][model] or nil }
        end
    end
    ModelOverrides._setDerivedForTests(derived)
    local ok, err = pcall(fn)
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end

TestRunner:test("whom nobody has tried: the docs-based providers' own models too, and every custom one", function()
    TestRunner:assertTrue(ModelLists.isUntried("novita"), "known from its documentation")
    TestRunner:assertTrue(ModelLists.isUntried("custom_lab"), "a server the reader added")
    for _idx, provider in ipairs({ "anthropic", "openrouter", "ollama", "customer", "" }) do
        TestRunner:assertFalse(ModelLists.isUntried(provider), provider)
    end
    TestRunner:assertFalse(ModelLists.isUntried(nil), "nobody")
    local novita, claude = ModelLists.novita[1], ModelLists.anthropic[1]
    TestRunner:assertTrue(ModelConstraints.isListed("novita", novita), "the premise: " .. novita .. " is on our list")
    TestRunner:assertFalse(ModelConstraints.isProbed("novita", novita), "and was never sent a request")
    TestRunner:assertTrue(ModelConstraints.isProbed("anthropic", claude), claude .. " was")
    TestRunner:assertFalse(ModelConstraints.isProbed("anthropic", "claude-opus-9"), "an unlisted one was not")
    withStated({ novita = { [novita] = LISTS.novita["deepseek/deepseek-v4-pro"] } }, function()
        TestRunner:assertTrue(ModelConstraints.statedFacts("novita", novita) ~= nil, "so its provider's word counts")
        TestRunner:assertTrue(ModelConstraints.supportsCapability("novita", novita, "tools"), "tools, by its list")
        TestRunner:assertTrue(ModelConstraints.supportsCapability("novita", novita, "reasoning"), "reasoning too")
    end)
    TestRunner:assertFalse(ModelConstraints.supportsCapability("novita", novita, "tools"), "nothing read: nothing known")
end)

TestRunner:test("a row of ours that names the very model comes before its list, a guess from the name after it", function()
    local levels = { reasoning = true, can_disable = true, efforts = { "low", "high" } }
    withStated({
        requesty = { ["anthropic/claude-fable-5.1"] = LISTS.requesty["anthropic/claude-fable-5.1"],
            ["google/gemini-3.9-flash"] = levels, ["newlab/m1"] = levels },
        cerebras = { ["gpt-oss-120b"] = LISTS.cerebras["gpt-oss-120b"], ["gpt-oss-120b-preview"] = levels },
    }, function()
        local fable = ModelConstraints.getReasoningProfile("requesty", "anthropic/claude-fable-5.1")
        TestRunner:assertEqual(fable.stated, nil, "Fable 5.1: the row")
        TestRunner:assertEqual(fable.default_state, "off", "which knows that it is quiet unasked; no list says so")
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("cerebras", "gpt-oss-120b").can_disable, false,
            "gpt-oss: the row, from its provider's page on reasoning")
        for provider, model in pairs({ requesty = "google/gemini-3.9-flash", cerebras = "gpt-oss-120b-preview" }) do
            local profile = ModelConstraints.getReasoningProfile(provider, model)
            TestRunner:assertEqual(profile.stated, true, model .. ": a row its name only starts with gives way")
            TestRunner:assertEqual(table.concat(profile.options, ","), "low,high", model .. ": the stated levels")
        end
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("requesty", "newlab/m1").stated, true,
            "and so does the catch-all")
    end)
end)

TestRunner:test("the levels nobody names, and off where the list says nothing about it", function()
    withStated({
        deepinfra = LISTS.deepinfra,
        custom_lab = {
            quiet = { reasoning = true, can_disable = true, default_on = false },
            fixed = { reasoning = true, can_disable = false },
            none = { reasoning = false },
            silent = {},
        },
    }, function()
        local oss = ModelConstraints.getReasoningProfile("deepinfra", "openai/gpt-oss-120b")
        TestRunner:assertEqual(table.concat(oss.options, ","), "low,medium,high", "some level: the three every server knows")
        TestRunner:assertEqual(oss.can_disable, true, "off is asked for: a refusal then teaches")
        local deepseek = ModelConstraints.getReasoningProfile("deepinfra", "deepseek-ai/DeepSeek-V4-Pro")
        TestRunner:assertEqual(deepseek.axis, "binary", "no level named: on and off")
        local quiet = ModelConstraints.getReasoningProfile("custom_lab", "quiet")
        TestRunner:assertEqual(quiet.default_state, "off", "quiet unless asked")
        TestRunner:assertEqual(table.concat(quiet.options, ","), "low,medium,high", "a level is how it is asked")
        local fixed = ModelConstraints.getReasoningProfile("custom_lab", "fixed")
        TestRunner:assertEqual(fixed.axis, "none", "it always reasons and nothing sets it")
        TestRunner:assertEqual(fixed.default_state, "on")
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("custom_lab", "none").axis, "none", "no reasoning")
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("custom_lab", "silent").unknown, true,
            "a list that says nothing of the model: nothing known, as before")
    end)
end)

TestRunner:test("the sizes: the longest answer, half of a small window, and the fallback where nothing is said", function()
    withStated({ custom_lab = {
        big = { context = 1000000, max_output = 128000 },
        small = { context = 8192 },
        both = { context = 40960, max_output = 40000 },
        short = { context = 100000, max_output = 2000 },
        silent = {},
    } }, function()
        for model, want in pairs({ big = 32768, small = 4096, both = 20480, short = 2000, silent = 16384, unread = 16384 }) do
            TestRunner:assertEqual(ModelConstraints.resolveMaxTokens("custom_lab", model, 16384), want, model)
        end
        TestRunner:assertEqual(ModelConstraints.clampMaxTokens("custom_lab", "short", 9000), 2000, "a pin is cut to it")
        TestRunner:assertEqual((ModelConstraints.checkContextWindow("custom_lab", "small", 60000)), true,
            "a text longer than the window is known to be")
    end)
end)

TestRunner:test("the temperature: left out where the list says it is not taken", function()
    withStated({ vercel = LISTS.vercel }, function()
        local kimi = ModelConstraints.apply("vercel", "moonshotai/kimi-k3", { temperature = 0.7, top_p = 0.9 })
        TestRunner:assertEqual(kimi.temperature, nil, "not sent")
        TestRunner:assertEqual(kimi.top_p, 0.9, "nothing else is touched")
        TestRunner:assertEqual(ModelConstraints.temperatureSupport("vercel", "moonshotai/kimi-k3"), "rejected",
            "the settings say so")
        TestRunner:assertEqual(ModelConstraints.apply("vercel", "alibaba/qwen-3-14b", { temperature = 0.7 }).temperature,
            0.7, "sent where it is taken")
    end)
    withStated({ novita = LISTS.novita }, function()
        TestRunner:assertEqual(ModelConstraints.apply("novita", "deepseek/deepseek-v4-pro", { temperature = 0.7 }).temperature,
            0.7, "and where the list says nothing")
    end)
end)

TestRunner:test("a refusal corrects the list, and the reader's own file comes before both", function()
    local stated = { custom_lab = { m = { reasoning = true, can_disable = true, efforts = { "low", "high" }, tools = true } } }
    withStated(stated, function()
        local decision = ModelConstraints.resolveReasoning("custom_lab", "m", { action_override = { force = "off" } })
        TestRunner:assertEqual(decision.mode, "on", "refused once: off is the lowest level")
        TestRunner:assertEqual(decision.effort, "low")
        TestRunner:assertFalse(ModelConstraints.supportsCapability("custom_lab", "m", "tools"), "tools refused: none")
    end, { custom_lab = { m = { can_disable = false, tools = false } } })
    ModelOverrides._setUserForTests({
        capabilities = { custom_lab = { tools = { m = true } } },
        reasoning_profiles = { custom_lab = { { match = "m", axis = "binary", default_state = "on",
            can_disable = true, can_enable = true, wire = "thinking" } } },
    })
    local ok, err = pcall(withStated, stated, function()
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("custom_lab", "m").wire, "thinking", "their profile")
        TestRunner:assertTrue(ModelConstraints.supportsCapability("custom_lab", "m", "tools"), "their word on tools")
    end, { custom_lab = { m = { can_disable = false, tools = false } } })
    ModelOverrides._setUserForTests(false)
    if not ok then error(err, 0) end
end)

-- ── The request ─────────────────────────────────────────────────────────────

print("  [the request]")

-- The body a reader's run goes out with: the real bake, then the real handler
local function body(provider, model, action, stance)
    local handler = require("koassistant.api." .. (provider:match("^custom_") and "custom_openai" or provider))
    local cfg = { provider = provider, model = model, provider_settings = {}, api_key = "test",
        base_url = provider:match("^custom_") and "http://127.0.0.1:1/v1/chat/completions" or nil,
        features = stance and { reasoning_prefs = { stance = stance } } or {} }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
    local built = handler:buildRequestBody({ { role = "user", content = "hi" } }, cfg)
    TestRunner:assertEqual(built.body.model, model, "the picked model is the one sent")
    return built.body
end

-- What a body says about reasoning, in one line
local function way(b)
    local out = {}
    for _idx, name in ipairs({ "reasoning_effort", "enable_thinking", "chat_template_kwargs", "thinking", "reasoning" }) do
        local value = b[name]
        if type(value) == "table" then
            local parts = {}
            for key, v in pairs(value) do parts[#parts + 1] = key .. "=" .. tostring(v) end
            table.sort(parts)
            value = "{" .. table.concat(parts, " ") .. "}"
        end
        if value ~= nil then out[#out + 1] = name .. "=" .. tostring(value) end
    end
    return #out > 0 and table.concat(out, " ") or "nothing"
end

TestRunner:test("off, the default and Maximum, on every wire", function()
    local CASES = {
        -- { provider, model, off (an action that turns reasoning off), Maximum }
        { "vercel", "moonshotai/kimi-k3", "reasoning_effort=low", "reasoning_effort=max" },
        { "vercel", "anthropic/claude-haiku-5.5", "reasoning_effort=none", "reasoning_effort=max" },
        { "vercel", "openai/gpt-5", "reasoning_effort=minimal", "reasoning_effort=high" },
        { "vercel", "alibaba/qwen-3-14b", "reasoning_effort=none", "nothing" },
        { "deepinfra", "openai/gpt-oss-120b", "reasoning_effort=none", "reasoning_effort=high" },
        { "deepinfra", "deepseek-ai/DeepSeek-V4-Pro", "reasoning_effort=none", "nothing" },
        { "deepinfra", "meta-llama/Llama-3.3-70B-Instruct-Turbo", "nothing", "nothing" },
        { "novita", "deepseek/deepseek-v4-pro", "enable_thinking=false", "enable_thinking=true" },
        { "chutes", "Qwen/Qwen3.8-27B-TEE", "chat_template_kwargs={enable_thinking=false thinking=false}",
            "chat_template_kwargs={enable_thinking=true thinking=true}" },
        { "chutes", "Qwen/Qwen3-30B-A3B-Instruct-2507-TEE", "nothing", "nothing" },
        { "requesty", "anthropic/claude-fable-5.1", "nothing", "reasoning={effort=max}" },
        { "requesty", "anthropic/claude-opus-5-6", "reasoning={effort=low}", "reasoning={effort=max}" },
        { "cerebras", "gpt-oss-120b", "reasoning_effort=low", "reasoning_effort=high" },
        { "cerebras", "qwen-3.8-27b", "reasoning_effort=none", "reasoning_effort=high" },
        { "cerebras", "inkling-2-small", "reasoning_effort=none", "nothing" },
        -- its list states sizes alone: the rows from SambaNova's own pages
        { "sambanova", "GLM-5.3", "reasoning_effort=low", "reasoning_effort=max" },
        { "sambanova", "gpt-oss-120b", "reasoning_effort=low", "reasoning_effort=high" },
        { "sambanova", "gemma-4-31B-it", "nothing", "chat_template_kwargs={enable_thinking=true}" },
        { "sambanova", "MiniMax-M3.1-Flash", "nothing", "nothing" },
        -- the two rows from MiniMax's own page (no list of theirs is public)
        { "minimax", "MiniMax-M4", "reasoning_effort=low", "reasoning_effort=max" },
        { "minimax", "MiniMax-M3", "thinking={type=disabled}", "nothing" },
        { "minimax", "MiniMax-M3.1-Flash", "nothing", "nothing" },
        { "custom_lab", "levels", "reasoning_effort=none", "reasoning_effort=high" },
        { "custom_lab", "always", "reasoning_effort=low", "reasoning_effort=high" },
        { "custom_lab", "quiet", "nothing", "reasoning_effort=high" },
        { "custom_lab", "switch", "reasoning_effort=none", "nothing" },
        { "custom_lab", "silent", "nothing", "nothing" },
        { "custom_lab", "never read", "nothing", "nothing" },
    }
    local records = { custom_lab = {
        levels = { reasoning = true, can_disable = true, efforts = { "low", "high" } },
        always = { reasoning = true, can_disable = false, efforts = { "low", "high" } },
        quiet = { reasoning = true, can_disable = true, default_on = false, efforts = { "low", "high" } },
        switch = { reasoning = true },
        silent = {},
    } }
    for _idx, provider in ipairs(PUBLIC) do records[provider] = LISTS[provider] end
    withStated(records, function()
        for _idx, case in ipairs(CASES) do
            local provider, model = case[1], case[2]
            local name = provider .. " " .. model .. ", "
            TestRunner:assertEqual(way(body(provider, model, Actions.highlight.eli5)), case[3], name .. "an action's off")
            TestRunner:assertEqual(way(body(provider, model, nil, "minimal")), case[3], name .. "the Minimal stance")
            TestRunner:assertEqual(way(body(provider, model)), "nothing", name .. "the Default stance")
            TestRunner:assertEqual(way(body(provider, model, nil, "maximum")), case[4], name .. "Maximum")
        end
        -- the steps between (B547), for a model the plugin has not tried: the levels its provider
        -- states, and Low starts no thinking in one that is off by itself
        for _idx, case in ipairs({
            { "levels", "low", "reasoning_effort=low" }, { "levels", "medium", "reasoning_effort=low" },
            { "levels", "high", "reasoning_effort=high" }, { "always", "low", "reasoning_effort=low" },
            { "quiet", "low", "nothing" }, { "quiet", "medium", "reasoning_effort=low" },
            { "silent", "high", "nothing" }, { "never read", "medium", "nothing" },
        }) do
            TestRunner:assertEqual(way(body("custom_lab", case[1], nil, case[2])), case[3], case[1] .. " at " .. case[2])
        end
    end)
end)

TestRunner:test("nothing read yet: the docs-based providers' requests are what they were", function()
    for provider, model in pairs({ vercel = "moonshotai/kimi-k3", deepinfra = "openai/gpt-oss-120b",
            novita = "deepseek/deepseek-v4-pro", chutes = "Qwen/Qwen3.8-27B-TEE", nebius = "newlab/m1",
            hyperbolic = "newlab/m1", featherless = "newlab/m1", doubao = "newlab-m1", custom_lab = "m1" }) do
        TestRunner:assertEqual(way(body(provider, model, Actions.highlight.eli5)), "nothing", provider .. ": off")
        TestRunner:assertEqual(way(body(provider, model, nil, "maximum")), "nothing", provider .. ": Maximum")
    end
end)

TestRunner:test("the temperature and the answer's room as the list has them", function()
    withStated({ vercel = LISTS.vercel, custom_lab = { small = { context = 8192, temperature = true } } }, function()
        local kimi = body("vercel", "moonshotai/kimi-k3")
        TestRunner:assertEqual(kimi.temperature, nil, "Kimi K3 takes none")
        TestRunner:assertEqual(kimi.max_tokens, 32768, "a long answer: its list states 131,072")
        local qwen = body("vercel", "alibaba/qwen-3-14b")
        TestRunner:assertTrue(type(qwen.temperature) == "number", "Qwen3 14B takes one")
        TestRunner:assertEqual(qwen.max_tokens, 16384, "its longest answer")
        TestRunner:assertEqual(body("custom_lab", "small").max_tokens, 4096, "half of a small server's window")
    end)
end)

return TestRunner:summary()
