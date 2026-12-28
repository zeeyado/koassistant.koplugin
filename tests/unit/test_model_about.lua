--[[
What a model's page says is what requests go by (koassistant/request/model_about.lua).

- every model we list: each value against the resolver a request asks, and the answer's length
  and the temperature against the request its real handler builds
- one made-up model per layer a value can come from: whom the reader is told, the day, and what
  a higher layer hides
- a model on the reader's own server, a retired id, a window that only a refusal named

Run: lua tests/unit/test_model_about.lua  (or lua tests/run_tests.lua --unit)
]]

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

local ModelAbout = require("koassistant.request.model_about")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelLists = require("koassistant.request.model_lists")
local ModelOverrides = require("koassistant.request.model_overrides")
local ConfigHelper = require("koassistant.core.config_helper")
local ToolWire = require("koassistant.api.tool_wire")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  What is known about a model")
print(string.rep("=", 50))

local saved_user, saved_derived = ModelOverrides._user, ModelOverrides._derived

-- With this known (custom_models.lua's content, the machine's own record), run fn
local function knowing(user, derived, fn)
    ModelOverrides._setUserForTests(user or false)
    ModelOverrides._setDerivedForTests(derived or false)
    local ok, err = pcall(fn)
    ModelOverrides._setUserForTests(false)
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end
knowing(nil, nil, function() end)

local function part(body, name)
    return type(body[name]) == "table" and body[name] or {}
end

-- The request the provider's handler builds, on the config the router builds
local function build(provider, model, params)
    return require("koassistant.api." .. provider):buildRequestBody({ { role = "user", content = "hi" } },
        ConfigHelper:mergeWithDefaults({ provider = provider, model = model, api_key = "test-key",
            system = { text = "sys" }, api_params = params, features = { enable_streaming = false } })).body
end

local function lengthOf(body)
    return body.max_tokens or body.max_completion_tokens or body.max_output_tokens
        or part(body, "generationConfig").maxOutputTokens or part(body, "inferenceConfig").maxTokens
        or part(body, "options").num_predict
end

local function temperatureOf(body)
    return part(body, "generationConfig").temperature or part(body, "inferenceConfig").temperature
        or part(body, "options").temperature or body.temperature
end

local function everyModel(fn)
    local n = 0
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        for _i, model in ipairs(ModelLists[provider] or {}) do
            fn(provider, model, provider .. "/" .. model)
            n = n + 1
        end
    end
    TestRunner:assertTrue(n > 200, "models were there to ask about")
end

print("  [a number of tokens]")

TestRunner:test("tokens are said short, never more than there are, and to the last digit where asked", function()
    local short = { [512] = "512", [999] = "999", [1000] = "1K", [4096] = "4K", [8192] = "8K", [32768] = "32K",
        [65536] = "65K", [127072] = "127K", [128000] = "128K", [131072] = "131K", [200000] = "200K",
        [262144] = "262K", [922000] = "922K", [999999] = "999K", [1000000] = "1M", [1048576] = "1M",
        [1050000] = "1M", [1100000] = "1.1M", [1300000] = "1.3M", [1310720] = "1.3M", [1999999] = "1.9M",
        [2097152] = "2M", [10000000] = "10M" }
    for n, said in pairs(short) do TestRunner:assertEqual(ModelAbout.tokens(n), said, tostring(n)) end
    local exact = { [512] = "512", [4096] = "4,096", [131072] = "131,072", [1048576] = "1,048,576" }
    for n, said in pairs(exact) do TestRunner:assertEqual(ModelAbout.exactTokens(n), said, tostring(n)) end
end)

print("  [every model we list, against its requests]")

TestRunner:test("each size is the one requests are held against, and the length asked for the one they name", function()
    everyModel(function(provider, model, name)
        local about = ModelAbout.of(provider, model, {})
        TestRunner:assertEqual(about.context.value, ModelConstraints.contextWindow(provider, model), name .. " window")
        local huge = 10 ^ 9
        TestRunner:assertEqual(about.max_output.value or huge, ModelConstraints.clampMaxTokens(provider, model, huge),
            name .. " longest answer")
        TestRunner:assertEqual(about.max_output.asks, lengthOf(build(provider, model)), name .. " asks for")
    end)
end)

TestRunner:test("a temperature arrives as the page says", function()
    everyModel(function(provider, model, name)
        local said = ModelAbout.of(provider, model, {}).temperature.value
        local want = said.mode == "free" and 0.3 or said.mode == "forced" and said.value or nil
        if provider == "openai_codex" then want = nil end  -- (its address takes none: the model's own holds)
        TestRunner:assertEqual(temperatureOf(build(provider, model, { temperature = 0.3 })), want, name)
        if said.mode == "free" and said.max then
            TestRunner:assertEqual(temperatureOf(build(provider, model, { temperature = 2 })), said.max, name .. " highest")
        end
    end)
end)

TestRunner:test("reasoning stops where the page says so, and each level it names is sent", function()
    everyModel(function(provider, model, name)
        local said = ModelAbout.of(provider, model, {}).reasoning.value
        local function decided(override)
            return ModelConstraints.resolveReasoning(provider, model, { action_override = override })
        end
        local off = decided({ force = "off" })
        if not said then return TestRunner:assertEqual(off.send_nothing, true, name .. ": nothing to set") end
        TestRunner:assertEqual(off.mode, said.how == "always" and "on" or "off", name .. " told to stop")
        local by_itself = decided(nil)
        TestRunner:assertEqual(by_itself.mode, (said.how == "always" or said.how == "can_stop") and "on" or "off",
            name .. " left alone")
        for _idx, level in ipairs(said.levels or {}) do
            TestRunner:assertEqual(decided({ force = "on", effort = level }).option, level, name .. " " .. level)
        end
    end)
end)

TestRunner:test("Text Search, images and the web are what the gates say", function()
    everyModel(function(provider, model, name)
        local about = ModelAbout.of(provider, model, {})
        local takes = ModelConstraints.supportsCapability(provider, model, "tools") and ToolWire.hasAdapter(provider)
        local search = about.search.value
        TestRunner:assertEqual(search == "works" or search == "before", takes, name .. " Text Search")
        if takes then
            TestRunner:assertEqual(search == "works",
                ModelConstraints.canLookUpWhileAnswering(provider, model, false), name .. " on its way")
        end
        TestRunner:assertEqual(about.pictures.value, ModelConstraints.readsPictures(provider, model), name .. " images")
        TestRunner:assertEqual(about.web.value or false, ModelConstraints.supportsWebSearch(provider, model), name .. " web")
    end)
end)

TestRunner:test("of a model we tried nothing is assumed, of one we did not nothing is claimed as tried", function()
    everyModel(function(provider, model, name)
        local about = ModelAbout.of(provider, model, {})
        TestRunner:assertEqual(about.tried, not ModelLists.isCommunity(provider), name)
        TestRunner:assertEqual(#about.rows, 7, name .. " rows")
        for _idx, row in ipairs(about.rows) do
            local label = name .. " " .. row.id .. " (" .. row.from .. ")"
            if about.tried then
                TestRunner:assertTrue(row.from ~= "assumed" and row.from ~= "docs", label)
            else
                TestRunner:assertTrue(row.from ~= "tried" and row.from ~= "unproven", label)
            end
            TestRunner:assertEqual(row.at, nil, label .. ": no day")
            TestRunner:assertEqual(row.hides, nil, label .. ": nothing hidden")
        end
    end)
end)

print("  [whom a value is from]")

local DAY = 86400
local function row(about, id)
    local r = about[id]
    return r.from, r.at, r
end

-- A model nobody tried, at a server the reader added
local function lab(entry) return { custom_lab = { m1 = entry } } end
local PAID = { custom_providers = { { id = "custom_lab", name = "Lab" } } }
local HOME = { custom_providers = { { id = "custom_lab", name = "Lab", api_key_required = false } } }

TestRunner:test("nobody said anything", function()
    local about = ModelAbout.of("custom_lab", "m1", PAID)
    TestRunner:assertEqual(about.tried, false, "nobody tried it")
    for _idx, id in ipairs({ "context", "max_output", "reasoning", "search", "pictures" }) do
        TestRunner:assertEqual(row(about, id), "nobody", id)
        TestRunner:assertEqual(about[id].value, nil, id)
    end
    TestRunner:assertEqual(about.max_output.asks, 16384, "what is asked for all the same")
    TestRunner:assertEqual(row(about, "temperature"), "assumed", "a temperature goes out")
    TestRunner:assertEqual(row(about, "web"), "nowhere", "no web search at a server of one's own")
end)

TestRunner:test("its provider's list", function()
    knowing(nil, lab({ stated = { at = 3 * DAY, context = 1048576, max_output = 131072, reasoning = true,
        can_disable = true, efforts = { "low", "high" }, tools = true, pictures = false, temperature = false } }), function()
        local about = ModelAbout.of("custom_lab", "m1", PAID)
        for _idx, id in ipairs({ "context", "max_output", "reasoning", "search", "pictures", "temperature" }) do
            local from, at = row(about, id)
            TestRunner:assertEqual(from, "list", id)
            TestRunner:assertEqual(at, 3 * DAY, id .. " its day")
        end
        TestRunner:assertEqual(about.context.value, 1048576, "the window")
        TestRunner:assertEqual(about.max_output.value, 131072, "the longest answer")
        TestRunner:assertEqual(about.max_output.asks, 32768, "and what is asked for")
        TestRunner:assertEqual(table.concat(about.reasoning.value.levels, " "), "low high", "the levels")
        TestRunner:assertEqual(about.reasoning.value.how, "can_stop", "it can be stopped")
        TestRunner:assertEqual(about.reasoning.value.assumed_levels, nil, "the list named them")
        TestRunner:assertEqual(about.reasoning.value.assumed_off, nil, "and said that it can be stopped")
        TestRunner:assertEqual(about.search.value, "works", "Text Search")
        TestRunner:assertEqual(about.pictures.value, false, "images")
        TestRunner:assertEqual(about.temperature.value.mode, "rejected", "temperature")
        TestRunner:assertEqual(about.tested_at, nil, "never tested")
    end)
end)

TestRunner:test("levels that nobody named are said to be assumed, and so is a stop that nobody spoke of", function()
    local function said(stated, learned)
        local value, from
        stated.at, stated.reasoning = DAY, true
        knowing(nil, lab({ stated = stated, learned = learned }), function()
            local reasoning = ModelAbout.of("custom_lab", "m1", PAID).reasoning
            value, from = reasoning.value, reasoning.from
            local profile = ModelConstraints.getReasoningProfile("custom_lab", "m1")
            TestRunner:assertFalse(profile.can_disable == false and profile.assumed_off == true, "a stop that was refused is no guess")
        end)
        return value, from
    end
    local open = said({ can_disable = true, open_efforts = true })
    TestRunner:assertEqual(open.assumed_levels, true, "levels")
    TestRunner:assertEqual(table.concat(open.levels, " "), "low medium high", "the usual ones")
    TestRunner:assertEqual(open.assumed_off, nil, "that it can be stopped is the list's word")
    local bare = said({})
    TestRunner:assertEqual(bare.how, "can_stop", "a list that says only that it reasons: a request tries")
    TestRunner:assertEqual(bare.assumed_off, true, "which nobody said")
    TestRunner:assertEqual(bare.levels, nil, "and no levels are made up")
    TestRunner:assertEqual(said({ efforts = { "low", "high" } }).assumed_off, true, "beside levels that are named too")
    TestRunner:assertEqual(said({ default_on = false }).assumed_off, nil, "one that is quiet unless asked needs no stop")
    -- a refusal settles both
    local refused, from = said({ open_efforts = true }, { at = 2 * DAY, can_disable = false, efforts = { "low", "high" } })
    TestRunner:assertEqual(from, "refusal", "its word")
    TestRunner:assertEqual(refused.how, "always", "it cannot be stopped")
    TestRunner:assertEqual(refused.assumed_off, nil, "nothing assumed about that")
    TestRunner:assertEqual(refused.assumed_levels, nil, "nor about its levels")
    refused, from = said({ can_disable = true, open_efforts = true }, { at = 2 * DAY, efforts = { "low", "medium", "high" } })
    TestRunner:assertEqual(from, "refusal", "one that names the very levels we had assumed")
    TestRunner:assertEqual(refused.assumed_levels, nil, "settles them")
end)

TestRunner:test("on reasoning a lower word is named only for what it says itself", function()
    local function beneath(stated, tested)
        local other
        stated.at, tested.at = DAY, 2 * DAY
        knowing(nil, lab({ stated = stated, tested = tested }), function()
            other = ModelAbout.of("custom_lab", "m1", PAID).reasoning.hides
        end)
        return other and other.value
    end
    local LEVELS = { "low", "medium", "high", "xhigh" }
    local function found(more)
        local record = { reasoning = true, default_on = true, can_disable = true, wire = "effort", efforts = LEVELS }
        for name, value in pairs(more or {}) do record[name] = value end
        return record
    end
    TestRunner:assertEqual(beneath({ reasoning = true, can_disable = true }, found()), nil, "it can be stopped, and no word of levels")
    TestRunner:assertEqual(beneath({ reasoning = true, can_disable = true, open_efforts = true }, found()), nil, "levels it does not name")
    TestRunner:assertEqual(beneath({ reasoning = true }, found()), nil, "a list that says only that it reasons")
    TestRunner:assertEqual(beneath({ reasoning = true }, found({ can_disable = false })), nil, "nor does that speak against a test")
    TestRunner:assertEqual(beneath({ reasoning = true, can_disable = true, efforts = LEVELS }, found()), nil, "the same in full")
    local other = beneath({ reasoning = true, can_disable = false }, found())
    TestRunner:assertEqual(other.how, "always", "a list that says it cannot be stopped")
    other = beneath({ reasoning = true, can_disable = true, open_efforts = true }, found({ can_disable = false }))
    TestRunner:assertEqual(other.how, "can_stop", "or that it can")
    TestRunner:assertEqual(other.levels, nil, "without levels that it does not name")
    other = beneath({ reasoning = true, efforts = { "low", "high" } }, found())
    TestRunner:assertEqual(table.concat(other.levels, " "), "low high", "other levels")
    TestRunner:assertEqual(other.how, nil, "without a word on the stop, of which it says nothing")
    TestRunner:assertEqual(beneath({ reasoning = true }, { reasoning = false }).how, "can_stop", "a test that found none is spoken against")
end)

TestRunner:test("a test, over the list, which is named where it says otherwise", function()
    knowing(nil, lab({
        stated = { at = 3 * DAY, context = 1048576, max_output = 131072, tools = true, pictures = false },
        tested = { at = 9 * DAY, days = { context = 5 * DAY }, context = 65536, max_output = 131072, tools = true,
            tools_streamed = false, pictures = true, reasoning = false },
    }), function()
        local about = ModelAbout.of("custom_lab", "m1", PAID)
        local from, at, window = row(about, "context")
        TestRunner:assertEqual(from, "test", "the window")
        TestRunner:assertEqual(at, 5 * DAY, "found by an earlier test than the newest")
        TestRunner:assertEqual(window.hides.value, 1048576, "the list says otherwise")
        TestRunner:assertEqual(window.hides.from, "list", "the list")
        TestRunner:assertEqual(window.hides.at, 3 * DAY, "the list's day")
        TestRunner:assertEqual(about.max_output.hides, nil, "the list says the same of the longest answer")
        TestRunner:assertEqual(about.search.value, "before", "lookups that no stream shows come before the answer")
        TestRunner:assertEqual(about.reasoning.value.how, "none", "it has no reasoning")
        TestRunner:assertEqual(about.reasoning.hides, nil, "of which the list said nothing")
        TestRunner:assertEqual(about.pictures.hides.value, false, "images: the list says it reads none")
        TestRunner:assertEqual(about.tested_at, 9 * DAY, "the newest test")
    end)
end)

TestRunner:test("a refused request, over a test and at a model we tried", function()
    knowing(nil, lab({
        tested = { at = 2 * DAY, max_output = 131072, tools = true, temperature = true, pictures = true },
        max_output = 8192, max_output_at = 4 * DAY,
        learned = { at = 6 * DAY, days = { tools = 5 * DAY }, tools = false, temperature = false },
    }), function()
        local about = ModelAbout.of("custom_lab", "m1", PAID)
        local from, at, longest = row(about, "max_output")
        TestRunner:assertEqual(from, "refusal", "the longest answer")
        TestRunner:assertEqual(at, 4 * DAY, "its day")
        TestRunner:assertEqual(longest.hides.value, 131072, "the test had found more")
        TestRunner:assertEqual(longest.hides.from, "test", "the test")
        TestRunner:assertEqual(about.search.value, "no", "Text Search refused")
        TestRunner:assertEqual(about.search.at, 5 * DAY, "on its own day")
        TestRunner:assertEqual(about.search.hides.value, "works", "it worked in the test")
        TestRunner:assertEqual(about.temperature.value.mode, "rejected", "temperature refused")
        TestRunner:assertEqual(about.temperature.at, 6 * DAY, "on the newest day")
        TestRunner:assertEqual(row(about, "pictures"), "test", "images as the test found")
    end)
    knowing(nil, { gemini = { ["gemini-3.8-flash"] = {
        learned = { at = 6 * DAY, days = { efforts = 5 * DAY }, efforts = { "low", "high" }, pictures = false } } } }, function()
        local about = ModelAbout.of("gemini", "gemini-3.8-flash", {})
        TestRunner:assertEqual(about.tried, true, "a model we tried")
        TestRunner:assertEqual(row(about, "reasoning"), "refusal", "its levels")
        TestRunner:assertEqual(about.reasoning.at, 5 * DAY, "their day")
        TestRunner:assertEqual(about.reasoning.hides.from, "tried", "our own test knew others")
        TestRunner:assertEqual(about.pictures.hides.from, "ours", "our table says that it reads images")
        TestRunner:assertEqual(row(about, "search"), "tried", "what was never refused")
    end)
    -- two lessons about reasoning on two days, and one that is not about it
    local function learned(record) return { openrouter = { ["lab/m1"] = { learned = record } } } end
    knowing(nil, learned({ at = 6 * DAY, days = { can_disable = 2 * DAY }, can_disable = false, efforts = { "low" } }), function()
        TestRunner:assertEqual(ModelAbout.of("openrouter", "lab/m1", {}).reasoning.at, 6 * DAY, "the newest lesson's day")
    end)
    local before = ModelAbout.of("gemini", "gemini-3.8-flash", {}).reasoning
    knowing(nil, { gemini = { ["gemini-3.8-flash"] = { learned = { at = 6 * DAY, temperature = false } } } }, function()
        local after = ModelAbout.of("gemini", "gemini-3.8-flash", {}).reasoning
        TestRunner:assertEqual(after.from, before.from, "a refused temperature says nothing about reasoning")
        TestRunner:assertEqual(after.at, nil, "nor has that a day")
    end)
end)

TestRunner:test("the reader's custom_models.lua, over all of it", function()
    knowing({
        capabilities = { custom_lab = { tools = { m1 = false }, pictures = { m1 = true } }, gemini = { tools = { [""] = false } } },
        reasoning_profiles = { custom_lab = { { match = "m1", axis = "binary", default_state = "on", can_disable = true,
            can_enable = true } } },
        constraints = { custom_lab = { m1 = { temperature = 0.6 } } },
        max_output_tokens = { custom_lab = { m1 = 4000 } },
    }, lab({
        tested = { at = 2 * DAY, max_output = 131072, tools = true, temperature = true },
        learned = { at = 6 * DAY, efforts = { "low" }, pictures = false },
    }), function()
        local about = ModelAbout.of("custom_lab", "m1", PAID)
        for _idx, id in ipairs({ "max_output", "reasoning", "search", "pictures", "temperature" }) do
            local from, at = row(about, id)
            TestRunner:assertEqual(from, "file", id)
            TestRunner:assertEqual(at, nil, id .. " has no day")
        end
        TestRunner:assertEqual(about.max_output.hides.from, "test", "beneath: the test")
        TestRunner:assertEqual(about.search.hides.value, "works", "beneath: the test")
        TestRunner:assertEqual(about.pictures.hides.from, "refusal", "beneath: a refused image")
        TestRunner:assertEqual(about.reasoning.value.levels, nil, "no levels there")
        TestRunner:assertEqual(about.temperature.value.value, 0.6, "the one that is always sent")
        TestRunner:assertEqual(ModelAbout.of("gemini", "gemini-3.8-flash", {}).search.hides.from, "tried",
            "beneath: our own test")
    end)
    -- (a new Claude is taken for one that accepts no temperature: nobody has tried it)
    TestRunner:assertEqual(row(ModelAbout.of("anthropic", "claude-tale-9", {}), "temperature"), "assumed", "the premise")
    knowing({ capabilities = { anthropic = { no_sampling_params = { ["claude-tale-9"] = false } } } }, nil, function()
        local about = ModelAbout.of("anthropic", "claude-tale-9", {})
        TestRunner:assertEqual(row(about, "temperature"), "file", "the reader says that it does")
        TestRunner:assertEqual(about.temperature.hides, nil, "what was only assumed is not named beside it")
    end)
end)

TestRunner:test("of two names of ours that a model's id begins with, the longer one's size counts", function()
    local tables = { ModelConstraints._max_output_tokens, ModelConstraints._context_windows }
    for _idx, rows in ipairs(tables) do
        rows.somewhere = { ["lab-5"] = 1500, ["lab"] = 1000, ["lab-5.4-mini"] = 2000 }
    end
    local ok, err = pcall(function()
        for _idx, from in ipairs({ ModelConstraints.maxOutputFrom, ModelConstraints.contextWindowFrom }) do
            TestRunner:assertEqual(from("somewhere", "lab-5.4-mini-2026"), 2000, "the longest")
            TestRunner:assertEqual(from("somewhere", "lab-5x4-mini"), 1500, "a full stop in a name is a full stop")
            TestRunner:assertEqual(from("somewhere", "lab-6"), 1000, "the only one")
            TestRunner:assertEqual(from("somewhere", "a-lab"), nil, "none")
        end
    end)
    for _idx, rows in ipairs(tables) do rows.somewhere = nil end
    if not ok then error(err, 0) end
end)

TestRunner:test("the length a request asks for is configuration.lua's where that names one", function()
    ConfigHelper.setFileProviderSettings({ custom_lab = { additional_parameters = { max_tokens = 5000 } } })
    local ok, err = pcall(function()
        TestRunner:assertEqual(ModelAbout.of("custom_lab", "m1", PAID).max_output.asks, 5000, "the reader's")
    end)
    ConfigHelper.setFileProviderSettings(nil)
    if not ok then error(err, 0) end
end)

TestRunner:test("a name alone: similar models, or the documentation of a provider we know from there", function()
    local new = ModelAbout.of("gemini", "gemini-3.9-flash", {})
    TestRunner:assertEqual(new.tried, false, "nobody tried it")
    for _idx, id in ipairs({ "context", "max_output", "reasoning", "search" }) do
        TestRunner:assertEqual(row(new, id), "assumed", id .. " as at the models it is named like")
        TestRunner:assertTrue(new[id].value ~= nil, id .. " has a value")
    end
    TestRunner:assertEqual(row(ModelAbout.of("anthropic", "claude-opus-6", {}), "reasoning"), "assumed", "a new Claude")
    TestRunner:assertEqual(row(ModelAbout.of("minimax", ModelLists.minimax[1], {}), "reasoning"), "docs", "MiniMax's own")
    TestRunner:assertEqual(row(ModelAbout.of("deepinfra", ModelLists.deepinfra[1], {}), "max_output"), "docs", "DeepInfra's")
    TestRunner:assertEqual(row(ModelAbout.of("custom_lab", "llava-1.6", PAID), "pictures"), "assumed",
        "images, by its name alone")
    TestRunner:assertEqual(row(ModelAbout.of("minimax", ModelLists.minimax[1], {}), "pictures"), "ours",
        "of one we list we say so ourselves")
end)

TestRunner:test("what we tried and have no proof of, and what we have nowhere", function()
    local nvidia = ModelAbout.of("nvidia", "nvidia/nemotron-3-ultra-550b-a55b", {})
    TestRunner:assertEqual(row(nvidia, "search"), "unproven", "Text Search with a model that failed at it")
    TestRunner:assertEqual(nvidia.search.value, nil, "it is not claimed to be broken")
    TestRunner:assertEqual(row(ModelAbout.of("cohere", ModelLists.cohere[1], {}), "search"), "nowhere", "at Cohere")
    TestRunner:assertEqual(row(ModelAbout.of("groq", ModelLists.groq[1], {}), "web"), "nowhere", "no web search at Groq")
    TestRunner:assertEqual(row(ModelAbout.of("deepseek", "deepseek-v4-pro", {}), "web"), "unproven",
        "DeepSeek's search is another model's")
    TestRunner:assertEqual(row(ModelAbout.of("anthropic", "claude-sonnet-5-6", {}), "web"), "tried", "Claude's")
end)

print("  [servers of one's own, retired ids]")

TestRunner:test("a model of Ollama's has the window the reader set, or the one it was seen to have", function()
    local Ollama = require("koassistant.api.ollama")
    local seen = Ollama.observed_context
    Ollama.observed_context = { ["qwen3:8b"] = 4096 }
    local set = ModelAbout.of("ollama", "qwen3:8b", { ollama_num_ctx = 32768 })
    local left = ModelAbout.of("ollama", "qwen3:8b", {})
    local never = ModelAbout.of("ollama", "gemma3", {})
    local cloud = ModelAbout.of("ollama", "gpt-oss:120b-cloud", { ollama_num_ctx = 32768 })
    Ollama.observed_context = seen
    TestRunner:assertEqual(set.context.value, 32768, "set")
    TestRunner:assertEqual(set.context.from, "setting", "by the reader")
    TestRunner:assertEqual(left.context.value, 4096, "seen")
    TestRunner:assertEqual(left.context.from, "seen", "at the server")
    TestRunner:assertEqual(never.context.value, nil, "never asked")
    TestRunner:assertEqual(never.context.from, "nobody", "never asked")
    TestRunner:assertEqual(never.max_output.asks, nil, "a request to Ollama names no length")
    TestRunner:assertEqual(cloud.context.value, nil, "Ollama's cloud gives its own window")
end)

TestRunner:test("what Ollama says of its model, and an old record of another provider's", function()
    knowing(nil, {
        ollama = { ["my:1b"] = { fetched = 7 * DAY, params = { completion = true, tools = true } } },
        openrouter = { ["lab/new"] = { fetched = 7 * DAY, params = {} } },
    }, function()
        local about = ModelAbout.of("ollama", "my:1b", {})
        for _idx, id in ipairs({ "search", "pictures" }) do
            local from, at = row(about, id)
            TestRunner:assertEqual(from, "server", id)
            TestRunner:assertEqual(at, 7 * DAY, id .. " its day")
        end
        TestRunner:assertEqual(about.pictures.value, false, "it names no vision")
        local old = ModelAbout.of("openrouter", "lab/new", {})
        TestRunner:assertEqual(row(old, "reasoning"), "list", "its list said that it does not reason")
        TestRunner:assertEqual(old.reasoning.value.how, "none", "none")
    end)
end)

TestRunner:test("a window that a refusal or a list names makes no longest answer", function()
    knowing(nil, lab({ learned = { at = DAY, context = 288768 } }), function()
        local about = ModelAbout.of("custom_lab", "m1", HOME)
        TestRunner:assertEqual(about.context.value, 288768, "the window")
        TestRunner:assertEqual(about.context.from, "refusal", "a refusal's")
        TestRunner:assertEqual(about.max_output.value, nil, "no longest answer")
    end)
    knowing(nil, lab({ stated = { at = DAY, context = 32768 } }), function()
        local about = ModelAbout.of("custom_lab", "m1", HOME)
        TestRunner:assertEqual(about.context.from, "list", "a server at home is asked for its list too")
        TestRunner:assertEqual(about.max_output.value, nil, "nor here")
        TestRunner:assertEqual(about.max_output.asks, 16384, "half of it at most")
    end)
end)

TestRunner:test("an id its provider retired is read as the one its requests go to", function()
    local n = 0
    for provider, ids in pairs(ModelLists._retired) do
        for retired, now in pairs(ids) do
            n = n + 1
            local about = ModelAbout.of(provider, retired, {})
            TestRunner:assertEqual(about.model, now, provider .. "/" .. retired .. " the model the rows are about")
            TestRunner:assertEqual(about.named, retired, provider .. "/" .. retired .. " the one that was asked for")
        end
    end
    TestRunner:assertTrue(n > 20, "retired ids were there")
    TestRunner:assertEqual(ModelAbout.of("openai", ModelLists.openai[1], {}).named, nil, "none otherwise")
end)

TestRunner:test("asking changes nothing of what is known", function()
    local derived = lab({ stated = { at = 1, context = 5000 }, tested = { at = 2, context = 6000, tools = true },
        learned = { at = 3, context = 7000, tools = false }, max_output = 900, max_output_at = 4 })
    local user = { capabilities = { custom_lab = { tools = { m1 = true } } } }
    local before = { stated = derived.custom_lab.m1.stated, tested = derived.custom_lab.m1.tested,
        learned = derived.custom_lab.m1.learned }
    knowing(user, derived, function()
        local about = ModelAbout.of("custom_lab", "m1", PAID)
        TestRunner:assertEqual(about.search.hides.value, "no", "it looked beneath the reader's own file")
        TestRunner:assertEqual(ModelOverrides._user, user, "the file's content")
        TestRunner:assertEqual(ModelOverrides._derived, derived, "the record")
        local entry = derived.custom_lab.m1
        for name, record in pairs(before) do TestRunner:assertEqual(entry[name], record, name) end
        TestRunner:assertEqual(entry.max_output, 900, "the learned length")
    end)
end)

ModelOverrides._user, ModelOverrides._derived = saved_user, saved_derived

return TestRunner:summary()
