--[[
What a provider's own model list states about a model (B953).

A model the plugin does not list used to be read by its name alone: the row of
an older model its name starts with, a gateway's catch-all, or nothing. Three
providers' lists say, per model, most of what that guess got wrong (whether
reasoning can be turned off, the levels, tools, the longest answer). The servers
a person adds and the providers known from their documentation alone have the
general reader, whose tests are test_model_facts_general.lua. This file checks
the three steps between a list and a request:

- the readers (koassistant/request/model_facts.lua), on entries cut from the
  lists as Anthropic, OpenRouter and OpenCode Zen served them on 2026-12-22
  (tests/fixtures/model_lists/; the long free text dropped, nothing else)
- the record (ModelOverrides.recordStated / stated), written to its file and
  read back field by field
- the resolution (ModelConstraints.statedFacts): for a model the plugin does
  not list the statement comes before any guess from the name, after the
  reader's own custom_models.lua; a listed model keeps its rows
- the request: through the real bake and the real handlers, an action that
  turns reasoning off, the stances and a book search's forced round go out as
  the list says the model takes them

Run: lua tests/unit/test_model_facts.lua  (or lua tests/run_tests.lua --unit)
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
local AnthropicHandler = require("koassistant.api.anthropic")
local OpenRouterHandler = require("koassistant.api.openrouter")
local OpenCodeHandler = require("koassistant.api.opencode")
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
print("  What a provider's model list states (B953)")
print(string.rep("=", 50))

local function fixture(name)
    local handle = assert(io.open(tests_dir .. "/fixtures/model_lists/" .. name, "rb"))
    local text = handle:read("*a")
    handle:close()
    return (json.decode(text))
end

local LISTS = {
    anthropic = ModelFacts.fromList("anthropic", fixture("anthropic.json")),
    openrouter = ModelFacts.fromList("openrouter", fixture("openrouter.json")),
    opencode = ModelFacts.fromList("opencode", fixture("opencode.json")),
}

local function levels(facts)
    return facts and facts.efforts and table.concat(facts.efforts, ",") or nil
end

-- ── The readers ─────────────────────────────────────────────────────────────

print("  [the readers]")

TestRunner:test("Anthropic: which Claude can stop thinking, as each was probed", function()
    local list = LISTS.anthropic
    -- can_disable, the mode that stands for off where "disabled" is refused
    local expect = {
        ["claude-opus-5-6"] = { false }, ["claude-sonnet-5-6"] = { false },
        ["claude-opus-5-5"] = { false }, ["claude-fable-5-2"] = { false },
        ["claude-fable-5-1"] = { false }, ["claude-fable-5"] = { false },
        ["claude-sonnet-5-5"] = { true, "between_tools" },
        ["claude-haiku-5-5"] = { true }, ["claude-opus-5"] = { true }, ["claude-sonnet-5"] = { true },
        ["claude-opus-4-8"] = { true }, ["claude-opus-4-7"] = { true },
        ["claude-opus-4-6"] = { true }, ["claude-sonnet-4-6"] = { true },
    }
    for id, want in pairs(expect) do
        local facts = list[id]
        TestRunner:assertTrue(facts ~= nil, id .. " is read")
        TestRunner:assertEqual(facts.reasoning, true, id .. " reasons")
        TestRunner:assertEqual(facts.can_disable, want[1], id .. " can be turned off")
        TestRunner:assertEqual(facts.off, want[2], id .. " its off mode")
        TestRunner:assertEqual(facts.max_output, 128000, id .. " the longest answer")
        TestRunner:assertEqual(facts.context, 1000000, id .. " the input window")
    end
end)

TestRunner:test("Anthropic: the levels each model has, lowest first", function()
    local list = LISTS.anthropic
    TestRunner:assertEqual(levels(list["claude-opus-5-6"]), "low,medium,high,xhigh,max", "Opus 5.6")
    TestRunner:assertEqual(levels(list["claude-opus-4-6"]), "low,medium,high,max", "Opus 4.6 has no xhigh")
    TestRunner:assertEqual(levels(list["claude-sonnet-4-6"]), "low,medium,high,max", "Sonnet 4.6 has max")
end)

TestRunner:test("Anthropic: a model without adaptive thinking is read for its sizes alone", function()
    local haiku = LISTS.anthropic["claude-haiku-4-5-20251001"]
    TestRunner:assertEqual(haiku.reasoning, nil, "nothing said about its reasoning")
    TestRunner:assertEqual(haiku.can_disable, nil, "nor about off")
    TestRunner:assertEqual(haiku.efforts, nil, "nor levels")
    TestRunner:assertEqual(haiku.max_output, 64000, "the longest answer")
    TestRunner:assertEqual(haiku.context, 200000, "the input window")
    local opus = LISTS.anthropic["claude-opus-4-5-20251101"]
    TestRunner:assertEqual(opus.retires, "2027-01-22", "the day it retires")
    TestRunner:assertEqual(opus.reasoning, nil, "the budget mode is not read")
end)

TestRunner:test("Anthropic: the answer for one model is the same entry", function()
    local decoded = fixture("anthropic_one.json")
    local entry = ModelFacts.entryFor(decoded, "claude-opus-5-6")
    TestRunner:assertEqual(entry, decoded, "the answer is the entry")
    local facts = ModelFacts.read("anthropic", entry)
    TestRunner:assertEqual(facts.can_disable, false, "cannot be turned off")
    TestRunner:assertEqual(levels(facts), "low,medium,high,xhigh,max", "its levels")
    -- an alias answers with its dated id: the id is not compared
    TestRunner:assertEqual(ModelFacts.entryFor(decoded, "claude-opus-5-6-latest"), decoded, "an alias")
end)

TestRunner:test("OpenRouter: mandatory reasoning, the levels, the default level", function()
    local list = LISTS.openrouter
    local opus = list["anthropic/claude-opus-5.6"]
    TestRunner:assertEqual(opus.reasoning, true, "reasons")
    TestRunner:assertEqual(opus.can_disable, false, "mandatory: cannot be turned off")
    TestRunner:assertEqual(levels(opus), "low,medium,high,xhigh,max", "lowest first, as the plugin orders them")
    TestRunner:assertEqual(opus.default_effort, "medium", "the level when none is named")
    TestRunner:assertEqual(opus.default_on, nil, "nothing said about the default state")
    TestRunner:assertEqual(opus.tools, true, "tools")
    TestRunner:assertEqual(opus.temperature, false, "no temperature among its parameters")
    TestRunner:assertEqual(opus.max_output, 128000, "the longest answer")
    TestRunner:assertEqual(opus.context, 1000000, "the window")
    TestRunner:assertEqual(opus.forced_tool, nil, "tool_choice among the parameters says nothing of a forced call")
    local haiku = list["anthropic/claude-haiku-5.5"]
    TestRunner:assertEqual(haiku.can_disable, true, "Haiku 5.5 can be turned off")
    TestRunner:assertEqual(levels(haiku), "low,medium,high,xhigh,max", "\"none\" is no level")
    local old = list["anthropic/claude-opus-4.8"]
    TestRunner:assertEqual(old.default_on, false, "Opus 4.8 does not reason unasked")
    TestRunner:assertEqual(old.can_disable, true, "and can be turned off")
    local gemini = list["google/gemini-3.5-flash"]
    TestRunner:assertEqual(levels(gemini), "minimal,low,medium,high", "minimal is a level")
    TestRunner:assertEqual(gemini.default_on, true, "reasons by default")
    TestRunner:assertEqual(levels(list["moonshotai/kimi-k3"]), "low,high,max", "a ladder with gaps")
    TestRunner:assertEqual(list["google/gemini-3.7-flash"].retires, "2027-01-28", "the day it leaves")
end)

TestRunner:test("OpenRouter: no reasoning, a router, reasoning with no levels, no tools", function()
    local list = LISTS.openrouter
    local llama = list["meta-llama/llama-3.3-70b-instruct"]
    TestRunner:assertEqual(llama.reasoning, false, "no reasoning object and no parameter: it has none")
    TestRunner:assertEqual(llama.tools, true, "tools")
    TestRunner:assertEqual(llama.max_output, 32768, "the longest answer")
    local router = list["openrouter/auto"]
    TestRunner:assertEqual(router.reasoning, true, "a router names the parameter")
    TestRunner:assertEqual(router.can_disable, nil, "and says nothing more")
    TestRunner:assertEqual(router.efforts, nil, "no levels")
    local hy = list["tencent/hy4-flash"]
    TestRunner:assertEqual(hy.can_disable, true, "not mandatory")
    TestRunner:assertEqual(hy.efforts, nil, "null levels: no limit stated, none read")
    TestRunner:assertEqual(hy.default_on, true, "reasons by default")
    TestRunner:assertEqual(list["amazon/ergo-1.0"].can_disable, false, "mandatory with no levels")
    TestRunner:assertEqual(list["google/gemini-omni-1.2-flash"].tools, false, "no tools among its parameters")
    local bare = list["nvidia/switchyard"]
    TestRunner:assertEqual(bare.max_output, nil, "a null answer length is nothing said")
    TestRunner:assertEqual(bare.tools, false, "no tools")
end)

TestRunner:test("OpenRouter: the answer for one model holds the entry under data", function()
    local decoded = fixture("openrouter_one.json")
    local entry = ModelFacts.entryFor(decoded, "anthropic/claude-opus-5.6")
    TestRunner:assertEqual(entry, decoded.data, "the entry")
    local facts = ModelFacts.read("openrouter", entry)
    TestRunner:assertEqual(facts.can_disable, false, "mandatory")
    TestRunner:assertEqual(facts.default_effort, "medium", "the default level")
    TestRunner:assertEqual(facts.tools, true, "tools")
end)

TestRunner:test("OpenCode: toggle or \"none\" means it can be turned off, neither means it cannot", function()
    local list = LISTS.opencode
    local kimi = list["kimi-k3"]
    TestRunner:assertEqual(kimi.reasoning, true, "reasons")
    TestRunner:assertEqual(kimi.can_disable, true, "toggle")
    TestRunner:assertEqual(levels(kimi), "low,high,max", "its levels")
    TestRunner:assertEqual(kimi.tools, true, "tools")
    TestRunner:assertEqual(kimi.temperature, false, "no temperature")
    TestRunner:assertEqual(kimi.forced_tool, true, "the chat door lists required")
    local glm = list["glm-5.3"]
    TestRunner:assertEqual(glm.can_disable, false, "no toggle, no none")
    TestRunner:assertEqual(glm.forced_tool, false, "the chat door lists auto alone")
    TestRunner:assertEqual(glm.max_output, 131072, "the longest answer")
    local codex = list["gpt-5.3-codex"]
    TestRunner:assertEqual(codex.can_disable, true, "\"none\" among the levels")
    TestRunner:assertEqual(levels(codex), "low,medium,high,xhigh", "and it is no level")
    TestRunner:assertEqual(codex.context, 272000, "the input alone where it is stated")
    TestRunner:assertEqual(codex.forced_tool, nil, "no chat door: nothing said about a forced call")
    local minimax = list["minimax-m3"]
    TestRunner:assertEqual(minimax.can_disable, true, "toggle")
    TestRunner:assertEqual(minimax.efforts, nil, "no levels stated")
    local pickle = list["big-pickle"]
    TestRunner:assertEqual(pickle.reasoning, true, "reasons")
    TestRunner:assertEqual(pickle.can_disable, false, "nothing to turn")
    TestRunner:assertEqual(pickle.forced_tool, nil, "no choices stated")
    TestRunner:assertEqual(list["kimi-k3.1-pro"].default_effort, "max", "the default level")
    local claude = list["claude-opus-5-6"]
    TestRunner:assertEqual(claude.can_disable, false, "Opus 5.6 has no toggle")
    TestRunner:assertEqual(claude.forced_tool, nil, "served on another door: nothing read for ours")
end)

TestRunner:test("OpenCode: a model that is no chat model states no reasoning and no tools", function()
    local embedding = LISTS.opencode["text-embedding-3-small"]
    TestRunner:assertEqual(embedding.reasoning, false, "no reasoning")
    TestRunner:assertEqual(embedding.tools, false, "no tools")
    TestRunner:assertEqual(embedding.max_output, nil, "an answer length of 0 is never a ceiling")
end)

TestRunner:test("which models read a picture, as each list states it (B085)", function()
    for id, facts in pairs(LISTS.anthropic) do
        TestRunner:assertEqual(facts.pictures, true, "Anthropic: " .. id)
    end
    local list = LISTS.openrouter
    TestRunner:assertEqual(list["anthropic/claude-opus-5.6"].pictures, true, "\"image\" among its input kinds")
    TestRunner:assertEqual(list["meta-llama/llama-3.3-70b-instruct"].pictures, false, "text alone")
    list = LISTS.opencode
    TestRunner:assertEqual(list["kimi-k3"].pictures, true, "OpenCode: an image kind")
    TestRunner:assertEqual(list["glm-5.3"].pictures, false, "OpenCode: text alone")
    -- no list of kinds, an empty one, or one that KOReader's decoder gave as null: nothing said
    local null = function() end
    for _idx, architecture in ipairs({ {}, { input_modalities = {} }, { input_modalities = null } }) do
        TestRunner:assertEqual(ModelFacts.read("openrouter", { id = "x", context_length = 1000,
            architecture = architecture }).pictures, nil, "nothing said")
    end
    TestRunner:assertEqual(ModelFacts.read("openrouter", { id = "x", context_length = 1000,
        architecture = null }).pictures, nil, "a null in the place of the whole")
    TestRunner:assertEqual(ModelFacts.read("opencode", { id = "x", limit = { context = 1000 },
        modalities = { input = { "text", "image/png" } } }).pictures, true, "a kind written in full")
    TestRunner:assertEqual(ModelFacts.read("anthropic", { id = "x", max_tokens = 1000,
        capabilities = { image_input = null } }).pictures, nil, "Anthropic: a null")
end)

TestRunner:test("a null is nothing said, as KOReader's decoder hands it over", function()
    -- its JSON decoder gives null as a function, which is truthy
    local null = function() end
    local anthropic = ModelFacts.read("anthropic", { id = "x", max_tokens = null, max_input_tokens = null,
        retires_at = null, capabilities = { thinking = { supported = true, types = null }, effort = null } })
    TestRunner:assertEqual(anthropic, nil, "Anthropic: nothing stated")
    local openrouter = ModelFacts.read("openrouter", { id = "x", supported_parameters = null, reasoning = null,
        top_provider = { max_completion_tokens = null }, context_length = null, expiration_date = null })
    TestRunner:assertEqual(openrouter, nil, "OpenRouter: nothing stated")
    local partly = ModelFacts.read("openrouter", { id = "x", supported_parameters = { "tools", null },
        reasoning = { mandatory = null, supported_efforts = null, default_effort = null, default_enabled = null } })
    TestRunner:assertEqual(partly.tools, true, "what is stated is read")
    TestRunner:assertEqual(partly.reasoning, true, "a reasoning object")
    TestRunner:assertEqual(partly.can_disable, nil, "a null mandatory is nothing said")
    local opencode = ModelFacts.read("opencode", { id = "x", capabilities = { tools = null, temperature = null,
        reasoning = { supported = true, toggle = null, effort = null, default = null } },
        limit = { output = null, context = null }, api = { ["chat-completions"] = { capabilities = null } } })
    TestRunner:assertEqual(opencode.reasoning, true, "OpenCode: reasons")
    TestRunner:assertEqual(opencode.can_disable, false, "no toggle")
    TestRunner:assertEqual(opencode.tools, nil, "a null is no answer on tools")
    TestRunner:assertEqual(ModelFacts.read("opencode", { id = "x", capabilities = null, limit = null, api = null }),
        nil, "nothing stated")
end)

TestRunner:test("levels: the names the plugin knows, in its order, \"none\" apart", function()
    local sorted, has_none = ModelFacts.sortEfforts({ "max", "none", "ultra", "low", "low", 7, "minimal" })
    TestRunner:assertEqual(table.concat(sorted, ","), "minimal,low,max", "known names, lowest first, once each")
    TestRunner:assertEqual(has_none, true, "none was among them")
    local nothing, none_too = ModelFacts.sortEfforts({ "none" })
    TestRunner:assertEqual(nothing, nil, "no level")
    TestRunner:assertEqual(none_too, true, "but none")
    TestRunner:assertEqual((ModelFacts.sortEfforts(nil)), nil, "no list")
    TestRunner:assertEqual((ModelFacts.sortEfforts("high")), nil, "not a list")
end)

TestRunner:test("whose list is read: these, everybody nobody has tried, and no other provider", function()
    for _idx, provider in ipairs({ "anthropic", "openrouter", "opencode", "opencode_go", "custom_x" }) do
        TestRunner:assertTrue(ModelFacts.hasReader(provider), provider)
    end
    -- known from their documentation alone; Bedrock's API is another one
    for provider in pairs(ModelLists._community) do
        TestRunner:assertEqual(ModelFacts.hasReader(provider), provider ~= "bedrock", provider)
    end
    -- every other one was tried: its own rows come first
    local tried = 0
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        if not ModelLists.isUntried(provider) and not LISTS[provider] and provider ~= "opencode_go" then
            tried = tried + 1
            TestRunner:assertFalse(ModelFacts.hasReader(provider), provider)
            TestRunner:assertEqual(ModelFacts.read(provider, { id = "x", context_length = 5 }), nil,
                provider .. ": nothing read")
            TestRunner:assertEqual(ModelFacts.fromList(provider, { data = { { id = "x" } } }), nil,
                provider .. ": no list read")
        end
    end
    TestRunner:assertTrue(tried > 10, "the premise: there are such providers (" .. tried .. ")")
    TestRunner:assertFalse(ModelFacts.hasReader(""), "no name")
    TestRunner:assertFalse(ModelFacts.hasReader(nil), "no provider")
end)

TestRunner:test("a model's row in a list is found by its exact id", function()
    local list = fixture("opencode.json")
    local row = ModelFacts.entryFor(list, "kimi-k3")
    TestRunner:assertEqual(row and row.id, "kimi-k3", "the row")
    TestRunner:assertEqual(ModelFacts.entryFor(list, "kimi-k"), nil, "never by the name's start")
    TestRunner:assertEqual(ModelFacts.entryFor(list, "no-such-model"), nil, "a model the list lacks")
    TestRunner:assertEqual(ModelFacts.entryFor(nil, "kimi-k3"), nil, "no answer")
    local named = ModelFacts.entryFor({ models = { { name = "a" }, { name = "b" } } }, "b", "models", "name")
    TestRunner:assertEqual(named and named.name, "b", "a list under another field")
end)

TestRunner:test("the address of one model's entry", function()
    TestRunner:assertEqual(
        ModelFacts.oneModelUrl("anthropic", "https://api.anthropic.com/v1/models?limit=1000", "claude-opus-5-7"),
        "https://api.anthropic.com/v1/models/claude-opus-5-7", "Anthropic: under the list, without its query")
    TestRunner:assertEqual(
        ModelFacts.oneModelUrl("openrouter", "https://openrouter.ai/api/v1/models", "anthropic/claude-opus-5.7"),
        "https://openrouter.ai/api/v1/model/anthropic/claude-opus-5.7", "OpenRouter: the singular path")
    TestRunner:assertEqual(
        ModelFacts.oneModelUrl("openrouter", "http://127.0.0.1:8080/v1/models", "a/b:free"),
        "http://127.0.0.1:8080/v1/model/a/b:free", "a server of the reader's own: the same shape")
    TestRunner:assertEqual(
        ModelFacts.oneModelUrl("openrouter", "https://openrouter.ai/api/v1/models", "a/b c?d#e"),
        "https://openrouter.ai/api/v1/model/a/b%20c%3Fd%23e", "an id typed by hand cannot change the address")
    TestRunner:assertEqual(ModelFacts.oneModelUrl("opencode", "https://opencode.ai/zen/v1/models", "kimi-k3"),
        nil, "OpenCode has none: its list is read")
    TestRunner:assertEqual(ModelFacts.oneModelUrl("anthropic", "https://api.anthropic.com/v1/models", ""),
        nil, "no model")
end)

-- ── The record ──────────────────────────────────────────────────────────────

print("  [the record]")

TestRunner:test("what was read comes back from its file, every field", function()
    local saved = package.loaded["datastorage"]
    local dir = string.format("%s/koa_model_facts_%d_%d", os.getenv("TMPDIR") or "/tmp", os.time(), math.random(1, 1e9))
    os.execute('mkdir -p "' .. dir .. '"')
    package.loaded["datastorage"] = { getSettingsDir = function() return dir end }
    ModelOverrides._setDerivedForTests({ version = 1 })
    local ok, err = pcall(function()
        -- every field a reader can state, in one record
        local full = {
            reasoning = true, can_disable = true, off = "between_tools", default_on = false,
            efforts = { "low", "high", "max" }, default_effort = "high",
            tools = true, forced_tool = false, temperature = false, pictures = true, open_efforts = true,
            max_output = 128000, context = 1000000, retires = "2027-01-22",
        }
        TestRunner:assertTrue(ModelOverrides.recordDerivedMaxOutput("anthropic", "claude-opus-5-7", 64000),
            "a learned answer length, written first")
        TestRunner:assertTrue(ModelOverrides.recordStated("anthropic", {
            ["claude-opus-5-7"] = full,
            ["claude-quote\"d\\id"] = { reasoning = false },
        }), "recorded and written")
        TestRunner:assertTrue(ModelOverrides.recordDerived("anthropic", "claude-opus-5-7", { tools = true }),
            "a later record of parameters")
        ModelOverrides._setDerivedForTests(nil)  -- forget: the next read loads the file
        local back = ModelOverrides.stated("anthropic", "claude-opus-5-7")
        TestRunner:assertTrue(back ~= nil, "read back")
        for name, value in pairs(full) do
            if type(value) == "table" then
                TestRunner:assertEqual(table.concat(back[name] or {}, ","), table.concat(value, ","), name)
            else
                TestRunner:assertEqual(back[name], value, name)
            end
        end
        TestRunner:assertTrue(type(back.at) == "number" and back.at > 0, "when it was read")
        TestRunner:assertEqual(ModelOverrides.derivedMaxOutput("anthropic", "claude-opus-5-7"), 64000,
            "the learned answer length is kept beside it")
        TestRunner:assertEqual(ModelOverrides.derivedParam("anthropic", "claude-opus-5-7", "tools"), true,
            "and the parameters")
        local odd = ModelOverrides.stated("anthropic", "claude-quote\"d\\id")
        TestRunner:assertEqual(odd and odd.reasoning, false, "an id with a quote and a backslash, and a false")
        TestRunner:assertEqual(ModelOverrides.stated("anthropic", "claude-opus-5"), nil, "never by the name's start")
        TestRunner:assertEqual(ModelOverrides.stated("openrouter", "claude-opus-5-7"), nil, "nor for another provider")
    end)
    os.remove(dir .. "/koassistant_model_caps.lua")
    os.remove(dir)
    package.loaded["datastorage"] = saved
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)
-- What Test Model found out by trying (koassistant/api/provider_probe.lua) stands
-- beside what the list states, in a record of its own.
TestRunner:test("what a test found comes back from its file, every field, beside the list's word", function()
    local saved = package.loaded["datastorage"]
    local dir = string.format("%s/koa_model_tested_%d_%d", os.getenv("TMPDIR") or "/tmp", os.time(), math.random(1, 1e9))
    os.execute('mkdir -p "' .. dir .. '"')
    package.loaded["datastorage"] = { getSettingsDir = function() return dir end }
    ModelOverrides._setDerivedForTests({ version = 1 })
    local ok, err = pcall(function()
        local found = {
            reasoning = true, can_disable = true, default_on = false, wire = "chat_template",
            efforts = { "low", "high" }, open_efforts = true, tools = true, forced_tool = false,
            temperature = false, token_field = "max_completion_tokens", max_output = 8192, context = 32768,
            pictures = false, tools_end_thinking = true, tools_streamed = false, thinking_back = true,
        }
        ModelOverrides.recordStated("custom_lab", { m1 = { tools = false, context = 4096 } })
        TestRunner:assertTrue(ModelOverrides.recordTested("custom_lab", "m1", found), "kept and written")
        ModelOverrides.recordStated("custom_lab", { m1 = { tools = false, context = 4096 } })
        ModelOverrides.recordDerived("custom_lab", "m1", { tools = true })
        ModelOverrides._setDerivedForTests(nil)  -- forget: the next read loads the file
        local back = ModelOverrides.tested("custom_lab", "m1")
        TestRunner:assertTrue(back ~= nil, "read back, after its list was read again and its parameters fetched")
        for name, value in pairs(found) do
            if type(value) == "table" then
                TestRunner:assertEqual(table.concat(back[name] or {}, ","), table.concat(value, ","), name)
            else
                TestRunner:assertEqual(back[name], value, name)
            end
        end
        TestRunner:assertTrue(type(back.at) == "number" and back.at > 0, "when it was tested")
        TestRunner:assertEqual(ModelOverrides.stated("custom_lab", "m1").tools, false, "the list's own word stays")
        TestRunner:assertEqual(ModelOverrides.tested("custom_lab", "m"), nil, "never by the name's start")
        TestRunner:assertFalse(ModelOverrides.recordTested("custom_lab", "m1", {}), "nothing found, nothing written")
    end)
    os.remove(dir .. "/koassistant_model_caps.lua")
    os.remove(dir)
    package.loaded["datastorage"] = saved
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)

TestRunner:test("a test lies over the list, an earlier test and the lessons it tried again", function()
    local saved = package.loaded["datastorage"]
    package.loaded["datastorage"] = { getSettingsDir = function() return "/nonexistent-koa-unit-test" end }
    ModelOverrides._setDerivedForTests({ version = 1 })
    local ok, err = pcall(function()
        ModelOverrides.recordStated("custom_lab", { m1 = { reasoning = true, can_disable = false,
            efforts = { "low", "high" }, tools = false, context = 4096, max_output = 1000 } })
        ModelOverrides.recordLearned("custom_lab", "m1", { can_disable = false, efforts = { "low" }, tools = false,
            temperature = false, pictures = false })
        ModelOverrides.recordDerivedMaxOutput("custom_lab", "m1", 500)
        ModelOverrides.recordTested("custom_lab", "m1", { reasoning = true, can_disable = true, default_on = true,
            wire = "chat_template", tools = true, forced_tool = true, temperature = true, pictures = true, max_output = 8192 })
        local known = ModelConstraints.statedFacts("custom_lab", "m1")
        TestRunner:assertEqual(known.can_disable, true, "the test's word on reasoning")
        TestRunner:assertEqual(known.efforts, nil, "whole: no levels of the list beside another way to ask")
        TestRunner:assertEqual(known.context, 4096, "what the test did not try is the list's")
        local own, room = ModelConstraints.ownServerRoom("custom_lab", "m1",
            { custom_providers = { { id = "custom_lab", api_key_required = false } } })
        TestRunner:assertTrue(own and room == 4096, "a server of the reader's own: its room, from what is known")
        TestRunner:assertEqual(ModelOverrides.learned("custom_lab", "m1"), nil, "every lesson was tried again")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("custom_lab", "m1", "tools"), true)
        TestRunner:assertEqual(ModelConstraints.supportsCapability("custom_lab", "m1", "no_sampling_params"), false)
        TestRunner:assertEqual(ModelConstraints.readsPictures("custom_lab", "m1"), true)
        TestRunner:assertEqual(ModelConstraints.clampMaxTokens("custom_lab", "m1", 99999), 8192, "the limit it was told")
        local profile = ModelConstraints.getReasoningProfile("custom_lab", "m1")
        TestRunner:assertEqual(profile.axis, "binary")
        TestRunner:assertEqual(profile.wire, "chat_template")
        TestRunner:assertEqual(profile.off_option, nil, "a level that stands for off is the level's way alone")
        -- a refusal after the test teaches again, and comes first
        ModelOverrides.recordLearned("custom_lab", "m1", { can_disable = false })
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("custom_lab", "m1").can_disable, false)
        -- a later test that could not tell (a busy server) keeps what the earlier one found
        ModelOverrides.recordTested("custom_lab", "m1", { temperature = false })
        local later = ModelOverrides.tested("custom_lab", "m1")
        TestRunner:assertEqual(later.temperature, false)
        TestRunner:assertEqual(later.wire, "chat_template")
        TestRunner:assertEqual(later.tools, true)
        TestRunner:assertEqual(ModelOverrides.learned("custom_lab", "m1").can_disable, false, "a lesson it did not try stays")
        -- so does what it asked about reasoning and got no answer to, where both saw it reason alike
        local EARLIER = { reasoning = true, default_on = true, can_disable = true, wire = "chat_template", efforts = { "low", "high" } }
        local function twice(found)
            ModelOverrides.recordTested("custom_lab", "m3", EARLIER)
            ModelOverrides.tested("custom_lab", "m3").at = 1000
            ModelOverrides.recordTested("custom_lab", "m3", found)
            return ModelOverrides.tested("custom_lab", "m3")
        end
        local both = twice({ reasoning = true, default_on = true, wire = "effort", efforts = { "max" }, levels_untold = true })
        TestRunner:assertEqual(table.concat(both.efforts, ","), "low,high", "its levels, before the ones a list named meanwhile")
        TestRunner:assertEqual(both.can_disable, true, "that it can be stopped")
        TestRunner:assertEqual(both.wire, "chat_template", "and the way that stopped it")
        TestRunner:assertEqual(both.levels_untold, nil, "the mark itself is not kept")
        TestRunner:assertEqual(ModelOverrides.dayOf(both, "efforts"), 1000, "with the day it was found")
        TestRunner:assertEqual(ModelOverrides.dayOf(both, "can_disable"), 1000, "the stop too")
        TestRunner:assertTrue(ModelOverrides.dayOf(both, "reasoning") > 1000, "that it reasons is today's")
        both = twice({ reasoning = true, default_on = true, can_disable = false, wire = "effort", levels_untold = true })
        TestRunner:assertEqual(both.can_disable, false, "what the later one found counts")
        TestRunner:assertEqual(both.wire, "effort", "its way with it")
        TestRunner:assertEqual(table.concat(both.efforts, ","), "low,high", "beside the levels it could not ask for")
        both = twice({ reasoning = true, default_on = true, can_disable = true, wire = "effort" })
        TestRunner:assertEqual(both.efforts, nil, "a server that names no levels any more")
        both = twice({ reasoning = true, default_on = false, wire = "effort", levels_untold = true })
        TestRunner:assertEqual(both.efforts, nil, "a model that reasons otherwise now")
        TestRunner:assertEqual(both.can_disable, nil, "nothing of the earlier one")
        both = twice({ reasoning = false, levels_untold = true })
        TestRunner:assertEqual(both.can_disable, nil, "nor of one that has none now")
        -- each layer can be taken away for a look at what is under it, and is back afterwards
        local function under(layer, ask)
            return ModelOverrides.withoutFound("custom_lab", "m1", ask, layer)
        end
        local function window() return ModelConstraints.contextWindow("custom_lab", "m1") end
        local function canStop() return ModelConstraints.getReasoningProfile("custom_lab", "m1").can_disable end
        local function longest() return ModelConstraints.clampMaxTokens("custom_lab", "m1", 99999) end
        ModelOverrides.recordLearned("custom_lab", "m1", { context = 2048 })
        ModelOverrides.recordDerivedMaxOutput("custom_lab", "m1", 700)
        ModelOverrides._setUserForTests({ max_output_tokens = { custom_lab = { m1 = 99 } } })
        TestRunner:assertEqual(window(), 2048, "a refusal's window")
        TestRunner:assertEqual(under("learned", window), 4096, "under it the list's")
        TestRunner:assertEqual(under("stated", window), 2048, "without the list's: the refusal's still")
        TestRunner:assertEqual(under(nil, window), nil, "without all that was found out")
        TestRunner:assertEqual(canStop(), false, "a refusal's word on reasoning")
        TestRunner:assertEqual(under("learned", canStop), true, "under it the test's")
        TestRunner:assertEqual(longest(), 99, "the reader's own file")
        TestRunner:assertEqual(under("user", longest), 700, "under it the refusal's")
        TestRunner:assertEqual(under("learned", longest), 99, "without the refusal's: the file's still")
        ModelOverrides._setUserForTests(false)
        TestRunner:assertEqual(under("learned", longest), 8192, "without the file and the refusal the test's")
        TestRunner:assertEqual(under("tested", function() return ModelConstraints.supportsCapability("custom_lab", "m1", "tools") end),
            false, "without the test the list's")
        local ran = pcall(under, "learned", function() error("a fault") end)
        TestRunner:assertFalse(ran, "a fault is passed on")
        TestRunner:assertEqual(window(), 2048, "and everything is back")
        TestRunner:assertEqual(longest(), 700, "the learned length too")
        -- the reader's own word that a model is sent pictures is no lesson
        ModelOverrides.recordLearned("custom_lab", "m2", { pictures = true })
        ModelOverrides.recordTested("custom_lab", "m2", { pictures = false })
        TestRunner:assertEqual(ModelConstraints.readsPictures("custom_lab", "m2"), true, "their choice holds")
        -- a model the plugin has tried keeps its own rows
        ModelOverrides.recordTested("deepseek", "deepseek-v4-pro", { tools = false, reasoning = false })
        TestRunner:assertEqual(ModelConstraints.statedFacts("deepseek", "deepseek-v4-pro"), nil)
        TestRunner:assertEqual(ModelConstraints.supportsCapability("deepseek", "deepseek-v4-pro", "tools"), true)
    end)
    package.loaded["datastorage"] = saved
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)


TestRunner:test("a new record replaces the old one whole, and a field outside the list is not written", function()
    local saved = package.loaded["datastorage"]
    local dir = string.format("%s/koa_model_facts_%d_%d", os.getenv("TMPDIR") or "/tmp", os.time(), math.random(1, 1e9))
    os.execute('mkdir -p "' .. dir .. '"')
    package.loaded["datastorage"] = { getSettingsDir = function() return dir end }
    ModelOverrides._setDerivedForTests({ version = 1 })
    local ok, err = pcall(function()
        ModelOverrides.recordStated("openrouter", { ["a/b"] = { reasoning = true, can_disable = true, tools = true } })
        ModelOverrides.recordStated("openrouter", { ["a/b"] = { reasoning = true, can_disable = false,
            efforts = { "low", 7, "high" }, something_new = "x", max_output = "many" } })
        ModelOverrides._setDerivedForTests(nil)
        local back = ModelOverrides.stated("openrouter", "a/b")
        TestRunner:assertEqual(back.can_disable, false, "the newer value")
        TestRunner:assertEqual(back.tools, nil, "a fact the list no longer states is gone")
        TestRunner:assertEqual(table.concat(back.efforts, ","), "low,high", "only names among the levels")
        TestRunner:assertEqual(back.something_new, nil, "an unknown field is not written")
        TestRunner:assertEqual(back.max_output, nil, "nor a value of the wrong kind")
        TestRunner:assertFalse(ModelOverrides.recordStated("openrouter", {}), "nothing given, nothing written")
        TestRunner:assertFalse(ModelOverrides.recordStated("openrouter", { [""] = { tools = true }, x = "y" }),
            "no id, or no facts")
        TestRunner:assertFalse(ModelOverrides.recordStated(nil, { a = { tools = true } }), "no provider")
    end)
    os.remove(dir .. "/koassistant_model_caps.lua")
    os.remove(dir)
    package.loaded["datastorage"] = saved
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end)

-- ── The resolution ──────────────────────────────────────────────────────────

-- Runs `fn` with these stated records in place (no file is touched):
-- { provider = { model = facts } }
local function withStated(records, fn)
    local derived = { version = 1 }
    for provider, models in pairs(records) do
        derived[provider] = {}
        for model, facts in pairs(models) do
            derived[provider][model] = { fetched = 0, params = {}, stated = facts }
        end
    end
    ModelOverrides._setDerivedForTests(derived)
    local ok, err = pcall(fn)
    ModelOverrides._setDerivedForTests(false)
    if not ok then error(err, 0) end
end

local function off(provider, model)
    return ModelConstraints.resolveReasoning(provider, model, { action_override = { force = "off" } })
end

print("  [the resolution]")

TestRunner:test("Anthropic: a new Claude takes what the list says of its off", function()
    local list = LISTS.anthropic
    withStated({ anthropic = {
        ["claude-haiku-5-6"] = list["claude-haiku-5-5"],     -- takes "disabled"
        ["claude-sonnet-5-7"] = list["claude-sonnet-5-5"],   -- takes "between_tools" alone
        ["claude-opus-5-7"] = list["claude-opus-5-6"],       -- takes neither
    } }, function()
        local haiku = ModelConstraints.getReasoningProfile("anthropic", "claude-haiku-5-6")
        TestRunner:assertEqual(haiku.stated, true, "built from the statement")
        TestRunner:assertEqual(haiku.unlisted, nil, "not the family's safe set")
        TestRunner:assertEqual(haiku.axis, "adaptive_effort", "the family's request shape")
        TestRunner:assertEqual(haiku.needs_no_sampling, true, "and its sampling rule")
        TestRunner:assertEqual(haiku.can_disable, true, "can be turned off")
        TestRunner:assertEqual(off("anthropic", "claude-haiku-5-6").mode, "off", "an action's off is off")
        TestRunner:assertEqual(off("anthropic", "claude-haiku-5-6").off_option, nil, "sent as disabled")
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("anthropic", "claude-haiku-5-6",
            { global_stance = "minimal" }).mode, "off", "Minimal is off too")
        TestRunner:assertEqual(off("anthropic", "claude-sonnet-5-7").off_option, "between_tools",
            "the mode the list names for off")
        local opus = off("anthropic", "claude-opus-5-7")
        TestRunner:assertEqual(opus.mode, "on", "a model that cannot stop stays on")
        TestRunner:assertEqual(opus.effort, "low", "at its lowest level")
        TestRunner:assertEqual(opus.off_option, nil, "and no off is sent")
    end)
end)

TestRunner:test("Anthropic: the levels are the stated ones", function()
    withStated({ anthropic = { ["claude-opus-5-7"] = LISTS.anthropic["claude-opus-4-6"] } }, function()
        local profile = ModelConstraints.getReasoningProfile("anthropic", "claude-opus-5-7")
        TestRunner:assertEqual(table.concat(profile.options, ","), "low,medium,high,max", "four levels")
        TestRunner:assertEqual(profile.default_option, "high", "the family's default where it is one of them")
        local maximum = ModelConstraints.resolveReasoning("anthropic", "claude-opus-5-7", { global_stance = "maximum" })
        TestRunner:assertEqual(maximum.effort, "max", "Maximum is the highest stated")
        local wished = ModelConstraints.resolveReasoning("anthropic", "claude-opus-5-7",
            { action_override = { force = "on", effort = "xhigh" } })
        TestRunner:assertEqual(wished.effort, "high", "a level it lacks: the nearest one below")
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("anthropic", "claude-opus-5-7", {}).send_nothing,
            true, "the Default stance still sends nothing")
    end)
end)

TestRunner:test("Anthropic: what the list does not state stays the family's safe set", function()
    withStated({ anthropic = {
        ["claude-opus-5-7"] = LISTS.anthropic["claude-haiku-5-5"],
        ["claude-opus-6"] = { max_output = 64000, context = 200000 },
    } }, function()
        local function has(cap) return ModelConstraints.supportsCapability("anthropic", "claude-opus-5-7", cap) end
        TestRunner:assertEqual(has("no_forced_tool_choice"), true, "no forced tool call (no list states it)")
        TestRunner:assertEqual(has("no_sampling_params"), true, "no temperature")
        TestRunner:assertEqual(has("adaptive_thinking"), true, "adaptive thinking")
        TestRunner:assertEqual(has("tools"), true, "tools")
        -- sizes alone: the safe set's profile, the stated sizes
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("anthropic", "claude-opus-6"),
            ModelConstraints.unlisted.anthropic.profile, "nothing said about reasoning: the safe set")
        TestRunner:assertEqual(ModelConstraints.clampMaxTokens("anthropic", "claude-opus-6", 100000), 64000,
            "the stated answer length")
        TestRunner:assertEqual(ModelConstraints.resolveMaxTokens("anthropic", "claude-opus-6", 16384), 32768,
            "the default answer length of a model with a known ceiling")
    end)
end)

TestRunner:test("Anthropic: an id from before adaptive thinking is left as it was", function()
    withStated({ anthropic = {
        -- a statement that would turn it into a recent Claude, were it read
        ["claude-opus-4-1-20250805"] = LISTS.anthropic["claude-opus-5-6"],
        ["some-other-model"] = LISTS.anthropic["claude-opus-5-6"],
    } }, function()
        local old = ModelConstraints.getReasoningProfile("anthropic", "claude-opus-4-1-20250805")
        TestRunner:assertEqual(old.stated, nil, "no profile from the statement")
        TestRunner:assertEqual(old.unlisted, nil, "nor the safe set")
        local other = ModelConstraints.getReasoningProfile("anthropic", "some-other-model")
        TestRunner:assertEqual(other.unknown, true, "another family's id: nothing known, as before")
    end)
end)

TestRunner:test("a model the plugin lists keeps its own rows, whatever was recorded", function()
    withStated({
        anthropic = { ["claude-opus-5-6"] = { reasoning = true, can_disable = true, efforts = { "low" },
            max_output = 1000, context = 1000 } },
        openrouter = { ["google/gemini-3.6-flash"] = { reasoning = true, can_disable = false,
            efforts = { "max" }, tools = false, max_output = 1000 } },
    }, function()
        TestRunner:assertEqual(ModelConstraints.statedFacts("anthropic", "claude-opus-5-6"), nil, "no statement applies")
        local opus = ModelConstraints.getReasoningProfile("anthropic", "claude-opus-5-6")
        TestRunner:assertEqual(opus.match, "claude-opus-5-6", "its own row")
        TestRunner:assertEqual(opus.can_disable, false, "as probed")
        TestRunner:assertEqual(ModelConstraints.clampMaxTokens("anthropic", "claude-opus-5-6", 100000), 100000,
            "its own answer length")
        TestRunner:assertEqual(ModelConstraints.checkContextWindow("anthropic", "claude-opus-5-6", 40000), false,
            "its own window")
        -- a picker id that a family row covers (no row names it): probed all the same
        TestRunner:assertTrue(ModelConstraints.isListed("openrouter", "google/gemini-3.6-flash"), "the picker's id")
        local flash = ModelConstraints.getReasoningProfile("openrouter", "google/gemini-3.6-flash")
        TestRunner:assertEqual(flash.stated, nil, "the row that covers it")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("openrouter", "google/gemini-3.6-flash", "tools"),
            true, "its tools")
    end)
end)

TestRunner:test("every id of a picker list is listed", function()
    for _idx, provider in ipairs({ "anthropic", "openrouter", "opencode", "opencode_go" }) do
        TestRunner:assertTrue(#ModelLists[provider] > 0, provider .. " has a picker list")
        for _j, id in ipairs(ModelLists[provider]) do
            TestRunner:assertTrue(ModelConstraints.isListed(provider, id), provider .. " " .. id)
        end
    end
end)

TestRunner:test("the reader's custom_models.lua still comes first", function()
    ModelOverrides._setUserForTests({
        capabilities = { openrouter = { tools = { ["newlab/model-1"] = false } } },
        reasoning_profiles = { openrouter = {
            { match = "newlab/model-1", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
              options = { "low", "high" }, default_option = "high", stance_map = { minimal = { state = "off" } } },
        } },
        max_output_tokens = { openrouter = { ["newlab/model-1"] = 2000 } },
    })
    local ok, err = pcall(withStated, { openrouter = { ["newlab/model-1"] = {
        reasoning = true, can_disable = false, efforts = { "max" }, tools = true, max_output = 9000 } } },
        function()
            local profile = ModelConstraints.getReasoningProfile("openrouter", "newlab/model-1")
            TestRunner:assertEqual(profile.stated, nil, "the reader's own profile")
            TestRunner:assertEqual(profile.can_disable, true, "as they wrote it")
            TestRunner:assertEqual(ModelConstraints.supportsCapability("openrouter", "newlab/model-1", "tools"), false,
                "a capability they denied")
            TestRunner:assertEqual(ModelConstraints.clampMaxTokens("openrouter", "newlab/model-1", 5000), 2000,
                "their answer length")
        end)
    ModelOverrides._setUserForTests(false)
    if not ok then error(err, 0) end
end)

TestRunner:test("OpenRouter: mandatory reasoning makes Off the lowest level, where the catch-all sent off", function()
    -- the premise: with nothing read, the catch-all row answers for this id
    local before = ModelConstraints.getReasoningProfile("openrouter", "anthropic/claude-opus-5.7")
    TestRunner:assertEqual(before.generic, true, "nothing read: the catch-all")
    TestRunner:assertEqual(off("openrouter", "anthropic/claude-opus-5.7").mode, "off", "which turns it off")
    withStated({ openrouter = { ["anthropic/claude-opus-5.7"] = LISTS.openrouter["anthropic/claude-opus-5.6"] } },
        function()
            local profile = ModelConstraints.getReasoningProfile("openrouter", "anthropic/claude-opus-5.7")
            TestRunner:assertEqual(profile.stated, true, "built from the statement")
            TestRunner:assertEqual(profile.axis, "effort", "OpenRouter's request shape")
            TestRunner:assertEqual(profile.generic, nil, "no catch-all")
            TestRunner:assertEqual(table.concat(profile.options, ","), "low,medium,high,xhigh,max", "its five levels")
            TestRunner:assertEqual(profile.default_option, "medium", "the level OpenRouter uses when none is named")
            local decision = off("openrouter", "anthropic/claude-opus-5.7")
            TestRunner:assertEqual(decision.mode, "on", "stays on")
            TestRunner:assertEqual(decision.effort, "low", "at the lowest level")
            TestRunner:assertEqual(ModelConstraints.resolveReasoning("openrouter", "anthropic/claude-opus-5.7",
                { global_stance = "maximum" }).effort, "max", "Maximum reaches max, where the catch-all stopped at high")
        end)
end)

TestRunner:test("OpenRouter: tools follow the statement both ways", function()
    TestRunner:assertEqual(ModelConstraints.supportsCapability("openrouter", "nvidia/nemotron-3-ultra-550b-a55b", "tools"),
        false, "the premise: no tools for a family the plugin does not name")
    TestRunner:assertEqual(ModelConstraints.supportsCapability("openrouter", "anthropic/claude-opus-5.7", "tools"),
        true, "the premise: tools by the family's name")
    withStated({ openrouter = {
        ["nvidia/nemotron-3-ultra-550b-a55b"] = LISTS.openrouter["nvidia/nemotron-3-ultra-550b-a55b"],
        ["anthropic/claude-opus-5.7"] = { tools = false },
    } }, function()
        TestRunner:assertEqual(ModelConstraints.supportsCapability("openrouter", "nvidia/nemotron-3-ultra-550b-a55b",
            "tools"), true, "\"takes tools\" grants AI Book Tools")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("openrouter", "anthropic/claude-opus-5.7", "tools"),
            false, "a stated no beats the family's name")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("openrouter", "anthropic/claude-opus-5.7",
            "no_forced_tool_choice"), false, "nothing said about a forced call: as before")
    end)
end)

TestRunner:test("OpenRouter: no reasoning, a router, reasoning with no levels of its own", function()
    local list = LISTS.openrouter
    withStated({ openrouter = {
        ["meta-llama/llama-4-70b"] = list["meta-llama/llama-3.3-70b-instruct"],
        ["newlab/router"] = list["openrouter/auto"],
        ["newlab/hy5-flash"] = list["tencent/hy4-flash"],
        ["newlab/ergo-2"] = list["amazon/ergo-1.0"],
    } }, function()
        local llama = ModelConstraints.getReasoningProfile("openrouter", "meta-llama/llama-4-70b")
        TestRunner:assertEqual(llama.axis, "none", "no reasoning: nothing to steer")
        TestRunner:assertEqual(llama.default_state, "off", "and none by default")
        TestRunner:assertEqual(ModelConstraints.resolveReasoning("openrouter", "meta-llama/llama-4-70b",
            { global_stance = "maximum" }).send_nothing, true, "nothing is sent, whatever the stance")
        local router = ModelConstraints.getReasoningProfile("openrouter", "newlab/router")
        TestRunner:assertEqual(router.generic, true, "a router: the catch-all, as before")
        local hy = ModelConstraints.getReasoningProfile("openrouter", "newlab/hy5-flash")
        TestRunner:assertEqual(table.concat(hy.options, ","), "low,medium,high", "no limit stated: the general ladder")
        TestRunner:assertEqual(hy.can_disable, true, "can be turned off")
        local ergo = off("openrouter", "newlab/ergo-2")
        TestRunner:assertEqual(ergo.mode, "on", "mandatory with no levels of its own: stays on")
        TestRunner:assertEqual(ergo.effort, "low", "at the general ladder's lowest")
    end)
end)

TestRunner:test("the stated sizes are the unlisted model's sizes", function()
    TestRunner:assertEqual(ModelConstraints.checkContextWindow("openrouter", "newlab/edge-1", 400000), nil,
        "the premise: nothing known of its window")
    withStated({ openrouter = { ["newlab/edge-1"] = LISTS.openrouter["rekaai/reka-edge"] } }, function()
        -- (its longest answer is 14,745 of a window of 16,384: asked for whole, 1,639
        -- tokens would be left for the question)
        TestRunner:assertEqual(ModelConstraints.resolveMaxTokens("openrouter", "newlab/edge-1", 16384), 8192,
            "the default answer length leaves half its window to the text")
        TestRunner:assertEqual(ModelConstraints.clampMaxTokens("openrouter", "newlab/edge-1", 32768), 14745,
            "a longer wish is cut to its longest answer")
        local exceeded, window = ModelConstraints.checkContextWindow("openrouter", "newlab/edge-1", 400000)
        TestRunner:assertEqual(exceeded, true, "a text larger than its window is known to be")
        TestRunner:assertEqual(window, 16384, "the stated window")
        TestRunner:assertEqual((ModelConstraints.checkContextWindow("openrouter", "newlab/edge-1", 4000)), false,
            "a small one fits")
    end)
end)

TestRunner:test("OpenCode: the levels, off as \"none\", and the chat door's tool choices", function()
    local list = LISTS.opencode
    -- the premise: nothing known of these ids (the glm- family row covers glm-6 by its name)
    TestRunner:assertEqual(ModelConstraints.getReasoningProfile("opencode", "kimi-k4").unknown, true, "kimi-k4")
    TestRunner:assertEqual(ModelConstraints.supportsCapability("opencode", "kimi-k4", "tools"), false, "no tools")
    TestRunner:assertEqual(ModelConstraints.getReasoningProfile("opencode", "glm-6").match, "glm-", "glm-6: by its name")
    withStated({ opencode = {
        ["kimi-k4"] = list["kimi-k3"],
        ["glm-6"] = list["glm-5.3"],
        ["newlab-m1"] = list["minimax-m3"],
        ["newlab-pickle"] = list["big-pickle"],
        ["newlab-embed"] = list["text-embedding-3-small"],
    } }, function()
        local kimi = ModelConstraints.getReasoningProfile("opencode", "kimi-k4")
        TestRunner:assertEqual(kimi.stated, true, "built from the statement")
        TestRunner:assertEqual(table.concat(kimi.options, ","), "low,high,max", "its levels")
        TestRunner:assertEqual(off("opencode", "kimi-k4").mode, "off", "can be turned off")
        TestRunner:assertEqual(off("opencode", "kimi-k4").off_option, "none", "as \"none\" on this wire")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("opencode", "kimi-k4", "tools"), true, "tools")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("opencode", "kimi-k4", "reasoning"), true,
            "the handler's gate for the level")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("opencode", "kimi-k4", "no_forced_tool_choice"),
            false, "a forced call is listed")
        local glm = off("opencode", "glm-6")
        TestRunner:assertEqual(glm.mode, "on", "no toggle: stays on")
        TestRunner:assertEqual(glm.effort, "low", "at its lowest stated level")
        TestRunner:assertEqual(table.concat(glm.profile.options, ","), "low,high,max",
            "the stated levels, not the family row's")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("opencode", "glm-6", "no_forced_tool_choice"),
            true, "only auto is listed: no forced call")
        local m1 = ModelConstraints.getReasoningProfile("opencode", "newlab-m1")
        TestRunner:assertEqual(m1.axis, "binary", "a toggle and no levels: on or off")
        TestRunner:assertEqual(off("opencode", "newlab-m1").off_option, "none", "off is \"none\"")
        local pickle = ModelConstraints.getReasoningProfile("opencode", "newlab-pickle")
        TestRunner:assertEqual(pickle.axis, "none", "reasons with nothing to steer")
        TestRunner:assertEqual(pickle.default_state, "on", "always on")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("opencode", "newlab-embed", "tools"), false,
            "no tools")
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("opencode", "newlab-embed").axis, "none",
            "no reasoning")
    end)
end)

TestRunner:test("a level the model lacks becomes the nearest one below, and the default level is one it has", function()
    withStated({ openrouter = {
        ["newlab/gaps"] = { reasoning = true, can_disable = true, efforts = { "low", "high", "max" } },
        ["newlab/two"] = { reasoning = true, can_disable = false, efforts = { "low", "max" } },
        ["newlab/mid"] = { reasoning = true, can_disable = false, efforts = { "minimal", "medium", "xhigh" } },
        ["newlab/top"] = { reasoning = true, can_disable = false, efforts = { "xhigh", "max" } },
        ["newlab/named"] = { reasoning = true, can_disable = false, efforts = { "low", "high" },
            default_effort = "low" },
        ["newlab/stale"] = { reasoning = true, can_disable = false, efforts = { "low", "high" },
            default_effort = "medium" },
    } }, function()
        local function wished(model, effort)
            return ModelConstraints.resolveReasoning("openrouter", model,
                { action_override = { force = "on", effort = effort } }).effort
        end
        TestRunner:assertEqual(wished("newlab/gaps", "medium"), "low", "medium on low/high/max: low")
        TestRunner:assertEqual(wished("newlab/gaps", "xhigh"), "high", "xhigh: high")
        TestRunner:assertEqual(wished("newlab/gaps", "minimal"), "low", "nothing below: its lowest")
        TestRunner:assertEqual(wished("newlab/gaps", "max"), "max", "a level it has stays")
        TestRunner:assertEqual(wished("newlab/top", "low"), "xhigh", "a low wish on a model that starts high: its lowest")
        local function default(model)
            return ModelConstraints.getReasoningProfile("openrouter", model).default_option
        end
        TestRunner:assertEqual(default("newlab/gaps"), "high", "high where the model has it")
        TestRunner:assertEqual(default("newlab/two"), "low", "no high: the nearest level below, never the top")
        TestRunner:assertEqual(default("newlab/mid"), "medium", "the nearest below high")
        TestRunner:assertEqual(default("newlab/top"), "xhigh", "nothing below high: its lowest")
        TestRunner:assertEqual(default("newlab/named"), "low", "the level the list names")
        TestRunner:assertEqual(default("newlab/stale"), "high", "a named level it lacks is not taken")
    end)
end)

TestRunner:test("a provider without a reader is untouched by a record", function()
    withStated({ openai = { ["gpt-9"] = { reasoning = true, can_disable = false, efforts = { "low" }, tools = false } } },
        function()
            -- the capability and the answer length are the statement's all the same
            -- (they are no guess); only a profile needs the provider's request shape
            local profile = ModelConstraints.getReasoningProfile("openai", "gpt-9")
            TestRunner:assertEqual(profile.stated, nil, "no profile is built for a wire nobody shaped")
        end)
end)

-- ── The request ─────────────────────────────────────────────────────────────

print("  [the request]")

local SPECS = { {
    name = "search_text", description = "Search book text.",
    parameters = { type = "object", properties = { query = { type = "string" } }, required = { "query" } },
} }

-- The body a reader's run goes out with: the real bake, then the real handler
local function sent(provider, handler, model, action, features, tools_mode)
    local cfg = { provider = provider, model = model, provider_settings = {},
        features = features or {}, api_key = "test" }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
    if tools_mode then cfg.tools = { specs = SPECS, mode = tools_mode } end
    local built = handler:buildRequestBody({ { role = "user", content = "hi" } }, cfg)
    TestRunner:assertEqual(built.body.model, model, "the picked model is the one sent")
    return built.body
end

local function minimal() return { reasoning_prefs = { stance = "minimal" } } end
local function maximum() return { reasoning_prefs = { stance = "maximum" } } end

TestRunner:test("the premise: ELI5 turns reasoning off and stays on the picked model", function()
    local parsed = ModelConstraints.parseActionReasoning(Actions.highlight.eli5, "openrouter")
    TestRunner:assertEqual(parsed and parsed.force, "off", "it forces reasoning off")
    TestRunner:assertEqual(Actions.highlight.eli5.model_tier, nil, "and has no tier hint")
end)

TestRunner:test("Anthropic: off goes out as the mode the list names", function()
    local list = LISTS.anthropic
    withStated({ anthropic = {
        ["claude-haiku-5-6"] = list["claude-haiku-5-5"],
        ["claude-sonnet-5-7"] = list["claude-sonnet-5-5"],
        ["claude-opus-5-7"] = list["claude-opus-5-6"],
    } }, function()
        local haiku = sent("anthropic", AnthropicHandler, "claude-haiku-5-6", Actions.highlight.eli5)
        TestRunner:assertEqual(haiku.thinking and haiku.thinking.type, "disabled", "a model that takes disabled")
        TestRunner:assertEqual(haiku.output_config, nil, "and no effort with it")
        TestRunner:assertEqual(haiku.temperature, nil, "no temperature")
        local sonnet = sent("anthropic", AnthropicHandler, "claude-sonnet-5-7", nil, minimal())
        TestRunner:assertEqual(sonnet.thinking and sonnet.thinking.type, "between_tools", "the mode it names")
        local opus = sent("anthropic", AnthropicHandler, "claude-opus-5-7", Actions.highlight.eli5)
        TestRunner:assertEqual(opus.thinking and opus.thinking.type, "adaptive", "a model that cannot stop")
        TestRunner:assertEqual(opus.output_config and opus.output_config.effort, "low", "the lowest level")
        local forced = sent("anthropic", AnthropicHandler, "claude-haiku-5-6", nil, nil, "ANY")
        TestRunner:assertEqual(forced.tool_choice and forced.tool_choice.type, "auto",
            "no forced call: the list says nothing of it and the safe set holds")
    end)
end)

TestRunner:test("OpenRouter: a model that must reason is never sent off", function()
    local list = LISTS.openrouter
    -- the fault as it was (2026-12-22): "Reasoning is mandatory for this endpoint and cannot be disabled."
    local before = sent("openrouter", OpenRouterHandler, "anthropic/claude-opus-5.7", Actions.highlight.eli5)
    TestRunner:assertEqual(before.reasoning and before.reasoning.enabled, false, "the premise: off was sent")
    withStated({ openrouter = {
        ["anthropic/claude-opus-5.7"] = list["anthropic/claude-opus-5.6"],
        ["anthropic/claude-haiku-5.6"] = list["anthropic/claude-haiku-5.5"],
        ["anthropic/claude-opus-4.9"] = list["anthropic/claude-opus-4.8"],
        ["meta-llama/llama-4-70b"] = list["meta-llama/llama-3.3-70b-instruct"],
    } }, function()
        for name, body in pairs({
            ["an action's off"] = sent("openrouter", OpenRouterHandler, "anthropic/claude-opus-5.7", Actions.highlight.eli5),
            ["the Minimal stance"] = sent("openrouter", OpenRouterHandler, "anthropic/claude-opus-5.7", nil, minimal()),
        }) do
            TestRunner:assertEqual(body.reasoning and body.reasoning.enabled, nil, name .. ": no off")
            TestRunner:assertEqual(body.reasoning and body.reasoning.effort, "low", name .. ": the lowest level")
        end
        local top = sent("openrouter", OpenRouterHandler, "anthropic/claude-opus-5.7", nil, maximum())
        TestRunner:assertEqual(top.reasoning and top.reasoning.effort, "max", "Maximum: the highest stated level")
        local plain = sent("openrouter", OpenRouterHandler, "anthropic/claude-opus-5.7")
        TestRunner:assertEqual(plain.reasoning, nil, "the Default stance: nothing about reasoning")
        local haiku = sent("openrouter", OpenRouterHandler, "anthropic/claude-haiku-5.6", Actions.highlight.eli5)
        TestRunner:assertEqual(haiku.reasoning and haiku.reasoning.enabled, false, "a model that can stop is told to")
        local old = sent("openrouter", OpenRouterHandler, "anthropic/claude-opus-4.9", Actions.highlight.eli5)
        TestRunner:assertEqual(old.reasoning, nil, "a model that does not reason unasked: off sends nothing")
        local llama = sent("openrouter", OpenRouterHandler, "meta-llama/llama-4-70b", nil, maximum())
        TestRunner:assertEqual(llama.reasoning, nil, "a model without reasoning: nothing, whatever the stance")
    end)
end)

TestRunner:test("OpenCode: the level and \"none\" ride reasoning_effort, the forced round follows the list", function()
    local list = LISTS.opencode
    local before = sent("opencode", OpenCodeHandler, "kimi-k4", nil, maximum())
    TestRunner:assertEqual(before.reasoning_effort, nil, "the premise: nothing was sent for an unknown id")
    withStated({ opencode = {
        ["kimi-k4"] = list["kimi-k3"],
        ["glm-6"] = list["glm-5.3"],
        ["newlab-m1"] = list["minimax-m3"],
    } }, function()
        TestRunner:assertEqual(sent("opencode", OpenCodeHandler, "kimi-k4", Actions.highlight.eli5).reasoning_effort,
            "none", "an action's off, on a model with a toggle")
        TestRunner:assertEqual(sent("opencode", OpenCodeHandler, "kimi-k4", nil, maximum()).reasoning_effort,
            "max", "Maximum: its highest level")
        TestRunner:assertEqual(sent("opencode", OpenCodeHandler, "kimi-k4").reasoning_effort, nil,
            "the Default stance: nothing")
        TestRunner:assertEqual(sent("opencode", OpenCodeHandler, "glm-6", Actions.highlight.eli5).reasoning_effort,
            "low", "an action's off, on a model without one: its lowest level")
        TestRunner:assertEqual(sent("opencode", OpenCodeHandler, "newlab-m1", Actions.highlight.eli5).reasoning_effort,
            "none", "a toggle and no levels: off")
        TestRunner:assertEqual(sent("opencode", OpenCodeHandler, "newlab-m1", nil, maximum()).reasoning_effort,
            nil, "and on is the model's own default")
        TestRunner:assertEqual(sent("opencode", OpenCodeHandler, "kimi-k4", nil, nil, "ANY").tool_choice,
            "required", "a forced round where the list names it")
        TestRunner:assertEqual(sent("opencode", OpenCodeHandler, "glm-6", nil, nil, "ANY").tool_choice,
            "auto", "auto where it does not")
    end)
end)

return TestRunner:summary()
