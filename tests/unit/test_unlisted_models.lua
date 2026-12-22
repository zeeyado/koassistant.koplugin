--[[
A model the plugin does not list (B953).

A reasoning profile row and a capability list entry are matched by prefix, so
that a dated snapshot follows its model. The same match handed a NEW release the
row of an older model whose name it starts with: "claude-opus-5-6", added by hand
the day it came out, read the row of "claude-opus-5" (two releases back) and went
out with thinking "disabled" for every action that turns reasoning off and for
the Minimal stance, and with a forced tool call in a book search's first round.
The model refuses both. A Claude of a new line had no row at all and was sent a
temperature it refuses.

What holds now, and what this file checks:

- the rule: an id is LISTED when it is a row's or a list entry's id or a dated
  form of one (ModelConstraints.isListed); a prefix match alone is not enough
- an unlisted id of the provider's family resolves to the family's safe set
  (ModelConstraints.unlisted), after the reader's own custom_models.lua
- the request: through the real bake (Dialogs._buildUnifiedRequestConfig) and
  the real handler, an action that turns reasoning off, the Minimal stance and a
  book search's forced round go out in a form the model accepts (fifteen
  built-in actions turn reasoning off and run on the reader's own model)
- every listed model and its dated snapshots go out exactly as before
- the picker's own Claude ids are all listed

Run: lua tests/unit/test_unlisted_models.lua  (or lua tests/run_tests.lua --unit)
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
package.loaded["ui/widget/buttondialog"] = package.loaded["ui/widget/buttondialog"] or {}

local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local ModelLists = require("koassistant.request.model_lists")
local Actions = require("koassistant.prompts.actions")
local AnthropicHandler = require("koassistant.api.anthropic")
local TestRunner = require("test_runner"):new()

local dialogs_ok, Dialogs = pcall(require, "koassistant.ui.dialogs")
if not dialogs_ok then
    local why = Dialogs
    Dialogs = { _buildUnifiedRequestConfig = function() error("dialogs did not load: " .. tostring(why)) end }
end

ModelOverrides._setUserForTests(false)     -- no custom_models.lua from disk
ModelOverrides._setDerivedForTests(false)  -- no fetched capabilities from disk

print("")
print(string.rep("=", 50))
print("  A model the plugin does not list (B953)")
print(string.rep("=", 50))

-- Shapes of ids to come: the next release of a line, a new line, a new
-- generation, a dated snapshot of a release the plugin does not list. (The two
-- ids that showed the fault, "claude-opus-5-6" and "claude-sonnet-5-6", have
-- rows of their own since their battery of 2026-12-22: an id here must be one
-- the plugin does not list, so a model that gets its row leaves this table for
-- LISTED below.)
local UNLISTED = {
    "claude-opus-5-7", "claude-sonnet-5-7",
    "claude-haiku-5-6", "claude-fable-5-3", "claude-mythos-5-2",
    "claude-opus-6", "claude-newline-1", "claude-opus-5-7-20270301",
}

-- ── The rule ────────────────────────────────────────────────────────────────

print("  [the rule]")

TestRunner:test("a row's id and its dated forms are listed", function()
    for _idx, id in ipairs({
        "claude-opus-5", "claude-opus-5-5", "claude-sonnet-5", "claude-sonnet-5-5",
        "claude-opus-5-6", "claude-sonnet-5-6", "claude-opus-5-6-20261221",
        "claude-haiku-5-5", "claude-fable-5", "claude-fable-5-1", "claude-opus-4-8",
        "claude-opus-5-20260724", "claude-opus-4-8-20260115", "claude-haiku-4-5-20251001",
        "claude-sonnet-4-6@20260217", "claude-sonnet-5-latest",
    }) do
        TestRunner:assertTrue(ModelConstraints.isListed("anthropic", id), id .. " is listed")
    end
end)

TestRunner:test("an id named by a capability list alone is listed", function()
    -- Fable 5.2 has no row of its own (the row of Fable 5 covers it by prefix,
    -- on purpose) and is named in the capability lists
    local own_row = false
    for _idx, row in ipairs(ModelConstraints.reasoning_profiles.anthropic) do
        if row.match == "claude-fable-5-2" then own_row = true end
    end
    TestRunner:assertFalse(own_row, "the premise: no row of its own")
    TestRunner:assertTrue(ModelConstraints.isListed("anthropic", "claude-fable-5-2"), "listed")
    TestRunner:assertEqual(ModelConstraints.getReasoningProfile("anthropic", "claude-fable-5-2").match,
        "claude-fable-5", "and still read through the row that covers it")
end)

TestRunner:test("a later release is not a form of the model its name starts with", function()
    for _idx, id in ipairs(UNLISTED) do
        TestRunner:assertFalse(ModelConstraints.isListed("anthropic", id), id .. " is not listed")
    end
    -- neither a suffix that is no date, nor a date of another length
    TestRunner:assertFalse(ModelConstraints.isListed("anthropic", "claude-opus-5-fast"), "a named variant")
    TestRunner:assertFalse(ModelConstraints.isListed("anthropic", "claude-opus-5-2026"), "four digits")
    TestRunner:assertFalse(ModelConstraints.isListed("anthropic", "claude-opus-5-202607240"), "nine digits")
end)

TestRunner:test("nothing is listed for a provider or a model that is not given", function()
    TestRunner:assertFalse(ModelConstraints.isListed(nil, "claude-opus-5"), "no provider")
    TestRunner:assertFalse(ModelConstraints.isListed("anthropic", nil), "no model")
    TestRunner:assertFalse(ModelConstraints.isListed("no_such_provider", "claude-opus-5"), "an unknown provider")
end)

-- ── What an unlisted model resolves to ──────────────────────────────────────

print("  [what an unlisted model resolves to]")

TestRunner:test("an unlisted Claude gets the family's profile, never an older model's row", function()
    for _idx, id in ipairs(UNLISTED) do
        local p = ModelConstraints.getReasoningProfile("anthropic", id)
        TestRunner:assertEqual(p, ModelConstraints.unlisted.anthropic.profile, id .. ": the unlisted profile")
        TestRunner:assertEqual(p.unlisted, true, id .. ": marked")
        TestRunner:assertEqual(p.unknown, nil, id .. ": not the nothing-known passthrough")
    end
end)

TestRunner:test("its capabilities are the family's, and tools still come from the list", function()
    for _idx, id in ipairs(UNLISTED) do
        local function has(cap) return ModelConstraints.supportsCapability("anthropic", id, cap) end
        TestRunner:assertEqual(has("adaptive_thinking"), true, id .. " adaptive thinking")
        TestRunner:assertEqual(has("no_sampling_params"), true, id .. " no sampling parameters")
        TestRunner:assertEqual(has("no_forced_tool_choice"), true, id .. " no forced tool call")
        TestRunner:assertEqual(has("extended_thinking"), false, id .. " no budget mode")
        TestRunner:assertEqual(has("late_thinking_summary"), true, id .. " sends its summary only when it has reasoned")
        TestRunner:assertEqual(has("tools"), true, id .. " tools (the family entry of the list)")
        TestRunner:assertEqual(has("no_such_capability"), false, id .. " an unknown capability")
        TestRunner:assertEqual(ModelConstraints.supportsWebSearch("anthropic", id), true, id .. " web search")
        TestRunner:assertEqual((ModelConstraints.temperatureSupport("anthropic", id)), "rejected",
            id .. " temperature is left out, and the settings say so")
    end
end)

TestRunner:test("off means the lowest effort, in every layer that can say off", function()
    for _idx, id in ipairs(UNLISTED) do
        for name, layers in pairs({
            ["an action's off"] = { action_override = { force = "off" } },
            ["the Minimal stance"] = { global_stance = "minimal" },
            ["the model's own Off"] = { model_pref = { state = "off" } },
            ["a chat's off"] = { session_override = { force = "off" } },
        }) do
            local d = ModelConstraints.resolveReasoning("anthropic", id, layers)
            TestRunner:assertEqual(d.mode, "on", id .. ", " .. name .. ": stays on")
            TestRunner:assertEqual(d.effort, "low", id .. ", " .. name .. ": the lowest effort")
            TestRunner:assertEqual(d.off_option, nil, id .. ", " .. name .. ": no off value to send")
        end
        local default = ModelConstraints.resolveReasoning("anthropic", id, {})
        TestRunner:assertEqual(default.send_nothing, true, id .. ", the Default stance: nothing asked")
        local maximum = ModelConstraints.resolveReasoning("anthropic", id, { global_stance = "maximum" })
        TestRunner:assertEqual(maximum.effort, "max", id .. ", the Maximum stance")
    end
end)

TestRunner:test("the entry is the safe set: nothing in it that a recent Claude refuses", function()
    -- Each value below is one a reader pays for with a refused request when it
    -- is wrong the other way (a model that could do more only thinks a little
    -- where it could have been off). Loosen one only with a refusal-free probe
    -- of every model Anthropic serves, and never for one model: that is a row.
    local entry = ModelConstraints.unlisted.anthropic
    TestRunner:assertEqual(entry.family, "claude", "the family")
    TestRunner:assertEqual(entry.profile.can_disable, false, "thinking is never switched off")
    TestRunner:assertEqual(entry.profile.off_option, nil, "and no off value is sent")
    TestRunner:assertEqual(entry.profile.axis, "adaptive_effort", "adaptive thinking with an effort")
    TestRunner:assertEqual(entry.profile.options[1], "low", "the lowest effort")
    TestRunner:assertEqual(entry.profile.stance_map.minimal.state, nil, "Minimal asks for no off")
    TestRunner:assertEqual(entry.capabilities.no_forced_tool_choice, true, "no forced tool call")
    TestRunner:assertEqual(entry.capabilities.no_sampling_params, true, "no temperature")
    TestRunner:assertEqual(entry.capabilities.extended_thinking, false, "no budget mode")
end)

TestRunner:test("the reader's custom_models.lua still comes first", function()
    ModelOverrides._setUserForTests({
        capabilities = { anthropic = {
            no_forced_tool_choice = { ["claude-opus-5-7"] = false },
        } },
        reasoning_profiles = { anthropic = {
            { match = "claude-haiku-5-6", axis = "adaptive_effort", default_state = "on",
              can_disable = true, can_enable = true, options = { "low", "high" }, default_option = "high",
              stance_map = { minimal = { state = "off" } } },
        } },
    })
    local ok, err = pcall(function()
        TestRunner:assertEqual(ModelConstraints.supportsCapability("anthropic", "claude-opus-5-7",
            "no_forced_tool_choice"), false, "a denied capability")
        TestRunner:assertEqual(ModelConstraints.supportsCapability("anthropic", "claude-opus-5-7",
            "no_sampling_params"), true, "a capability the reader said nothing about")
        local own = ModelConstraints.getReasoningProfile("anthropic", "claude-haiku-5-6")
        TestRunner:assertEqual(own.can_disable, true, "the reader's own profile")
        TestRunner:assertEqual(own.unlisted, nil, "not the unlisted one")
    end)
    ModelOverrides._setUserForTests(false)
    if not ok then error(err, 0) end
end)

TestRunner:test("only a provider with an entry is touched, and only its own family", function()
    local entries = 0
    for _provider in pairs(ModelConstraints.unlisted) do entries = entries + 1 end
    TestRunner:assertEqual(entries, 1, "one entry (a second one brings its own cases here)")
    -- another family's id under Anthropic: the nothing-known passthrough, as before
    local other = ModelConstraints.getReasoningProfile("anthropic", "some-other-model")
    TestRunner:assertEqual(other.unknown, true, "not a Claude: nothing known")
    TestRunner:assertEqual(other.unlisted, nil, "and no unlisted profile")
    -- a family row of another provider still covers a new minor, as it did
    local gpt = ModelConstraints.getReasoningProfile("openai", "gpt-5.6-some-new-name")
    TestRunner:assertEqual(gpt.unlisted, nil, "OpenAI: no unlisted entry")
    TestRunner:assertTrue(gpt.axis ~= "none", "OpenAI: its family row")
    -- a Claude behind another provider is that provider's matter
    local via = ModelConstraints.getReasoningProfile("openrouter", "anthropic/claude-opus-5.7")
    TestRunner:assertEqual(via.unlisted, nil, "OpenRouter: its own rows")
end)

-- ── The request ─────────────────────────────────────────────────────────────

print("  [the request]")

local SPECS = { {
    name = "search_book", description = "Search book text.",
    parameters = { type = "object", properties = { query = { type = "string" } }, required = { "query" } },
} }

-- The body a reader's run goes out with: the real bake, then the real handler.
-- The bake may send an action to another model (a tier hint): a case here is
-- about the model the reader picked, so the helper checks that it is the one sent.
local function sent(model, action, features, tools_mode)
    local cfg = { provider = "anthropic", model = model, provider_settings = {},
        features = features or {}, api_key = "test" }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, action, nil)
    if tools_mode then cfg.tools = { specs = SPECS, mode = tools_mode } end
    local built = AnthropicHandler:buildRequestBody({ { role = "user", content = "hi" } }, cfg)
    TestRunner:assertEqual(built.model, model, "the picked model is the one sent")
    return built.body
end

-- Built-in actions that turn reasoning off and run on the reader's own model
-- (Translate, Quick Define and Quick Explain turn it off too, and go to the
-- fast tier's model unless the reader switched that off)
local function offActions()
    return { Actions.highlight.eli5, Actions.special.dictionary, Actions.book.xray }
end

local function minimal() return { reasoning_prefs = { stance = "minimal" } } end

-- What Anthropic refuses from the models that cannot stop thinking
local function assertAccepted(body, what)
    local kind = body.thinking and body.thinking.type
    TestRunner:assertTrue(kind ~= "disabled", what .. ": thinking is not sent as disabled")
    TestRunner:assertTrue(kind ~= "between_tools", what .. ": nor as between_tools")
    TestRunner:assertTrue(kind ~= "enabled", what .. ": nor with a budget")
    TestRunner:assertEqual(body.temperature, nil, what .. ": no temperature")
    TestRunner:assertEqual(body.top_p, nil, what .. ": no top_p")
    TestRunner:assertEqual(body.top_k, nil, what .. ": no top_k")
    local choice = body.tool_choice and body.tool_choice.type
    TestRunner:assertTrue(choice == nil or choice == "auto", what .. ": no forced tool call")
end

TestRunner:test("the premise: these actions turn reasoning off and stay on the picked model", function()
    TestRunner:assertEqual(#offActions(), 3, "three actions")
    for _idx, action in ipairs(offActions()) do
        local parsed = ModelConstraints.parseActionReasoning(action, "anthropic")
        TestRunner:assertEqual(parsed and parsed.force, "off", tostring(action.id) .. " forces reasoning off")
        TestRunner:assertEqual(action.model_tier, nil, tostring(action.id) .. " has no tier hint")
    end
end)

TestRunner:test("an action that turns reasoning off goes out with the lowest effort", function()
    for _idx, id in ipairs(UNLISTED) do
        for _j, action in ipairs(offActions()) do
            local body = sent(id, action, { default_temperature = 0.7 })
            local what = id .. ", " .. tostring(action.id)
            assertAccepted(body, what)
            TestRunner:assertEqual(body.thinking and body.thinking.type, "adaptive", what .. ": adaptive thinking")
            TestRunner:assertEqual(body.output_config and body.output_config.effort, "low", what .. ": effort low")
        end
    end
end)

TestRunner:test("Translate too, for a reader who keeps it on the picked model", function()
    for _idx, id in ipairs(UNLISTED) do
        local body = sent(id, Actions.special.translate, { use_action_tiers = false })
        assertAccepted(body, id)
        TestRunner:assertEqual(body.output_config and body.output_config.effort, "low", id .. ": effort low")
    end
end)

TestRunner:test("the Minimal stance goes out with the lowest effort", function()
    for _idx, id in ipairs(UNLISTED) do
        local body = sent(id, nil, minimal())
        assertAccepted(body, id)
        TestRunner:assertEqual(body.thinking and body.thinking.type, "adaptive", id .. ": adaptive thinking")
        TestRunner:assertEqual(body.output_config and body.output_config.effort, "low", id .. ": effort low")
    end
end)

TestRunner:test("a typed question with the settings as shipped asks for no effort", function()
    for _idx, id in ipairs(UNLISTED) do
        local body = sent(id, nil, { default_temperature = 0.7 })
        assertAccepted(body, id)
        TestRunner:assertEqual(body.output_config, nil, id .. ": the model's own default effort")
    end
end)

TestRunner:test("a book search's first round asks for a tool call without forcing one", function()
    for _idx, id in ipairs(UNLISTED) do
        local body = sent(id, nil, {}, "ANY")
        assertAccepted(body, id)
        TestRunner:assertEqual(body.tool_choice and body.tool_choice.type, "auto", id .. ": tool_choice auto")
        TestRunner:assertTrue(body.tools ~= nil and body.tools[1].name == "search_book", id .. ": the tool is declared")
        -- with an action's off and the round together, as a book action's search sends them
        local both = sent(id, Actions.highlight.eli5, {}, "ANY")
        assertAccepted(both, id .. ", off and a search")
        TestRunner:assertEqual(both.tool_choice and both.tool_choice.type, "auto", id .. ", off and a search: auto")
    end
end)

TestRunner:test("a reader's action with a small answer cap and reasoning off loses the cap", function()
    -- A cap under the reasoning floor would be eaten by the thinking of a model
    -- that cannot stop: the bake drops it for a model that reasons (#98), and
    -- an unlisted Claude is one
    local capped = { id = "config_1", text = "Short answer", context = "highlight",
        prompt = "Say it in one line: {highlighted_text}", reasoning_config = "off",
        api_params = { max_tokens = 1024 } }
    local cfg = { provider = "anthropic", model = "claude-opus-5-7", provider_settings = {},
        features = {}, api_key = "test" }
    Dialogs._buildUnifiedRequestConfig(cfg, nil, capped, nil)
    TestRunner:assertEqual(cfg.api_params.max_tokens, nil, "the cap is dropped")
    -- a model that does switch thinking off keeps it
    local kept = { provider = "anthropic", model = "claude-haiku-5-5", provider_settings = {},
        features = {}, api_key = "test" }
    Dialogs._buildUnifiedRequestConfig(kept, nil, capped, nil)
    TestRunner:assertEqual(kept.api_params.max_tokens, 1024, "a model that stops thinking keeps the cap")
end)

-- ── Listed models are as they were ──────────────────────────────────────────

print("  [listed models are as they were]")

-- What each listed model's requests carried before this change (run on the
-- commit before it, 2026-12-22): { off = the thinking type an action's off
-- sends ("-" = no thinking field), effort = with it, forced = a search's first
-- round, temperature = whether a set temperature is sent }. The two 5.6 lines
-- came with their rows the same day: what Anthropic accepted from them in their
-- batteries, and what the unlisted entry had sent for them until then.
local LISTED = {
    ["claude-opus-5-6"]   = { off = "adaptive",      effort = "low", forced = "auto", temperature = false },
    ["claude-sonnet-5-6"] = { off = "adaptive",      effort = "low", forced = "auto", temperature = false },
    ["claude-opus-5-5"]   = { off = "adaptive",      effort = "low", forced = "auto", temperature = false },
    ["claude-sonnet-5-5"] = { off = "between_tools",                 forced = "auto", temperature = false },
    ["claude-fable-5-2"]  = { off = "adaptive",      effort = "low", forced = "auto", temperature = false },
    ["claude-fable-5-1"]  = { off = "-",                             forced = "auto", temperature = false },
    ["claude-fable-5"]    = { off = "adaptive",      effort = "low", forced = "any",  temperature = false },
    ["claude-haiku-5-5"]  = { off = "disabled",                      forced = "any",  temperature = false },
    ["claude-opus-5"]     = { off = "disabled",                      forced = "any",  temperature = false },
    ["claude-sonnet-5"]   = { off = "disabled",                      forced = "any",  temperature = false },
    ["claude-opus-4-8"]   = { off = "-",                             forced = "any",  temperature = false },
    ["claude-opus-4-7"]   = { off = "-",                             forced = "any",  temperature = false },
    ["claude-opus-4-6"]   = { off = "-",                             forced = "any",  temperature = true },
    ["claude-sonnet-4-6"] = { off = "-",                             forced = "any",  temperature = true },
    ["claude-haiku-4-5"]  = { off = "-",                             forced = "any",  temperature = true },
}

local function assertAsBefore(id, want)
    local off = sent(id, Actions.highlight.eli5, { default_temperature = 0.7 })
    TestRunner:assertEqual(off.thinking and off.thinking.type or "-", want.off, id .. ": an action's off")
    TestRunner:assertEqual(off.output_config and off.output_config.effort, want.effort, id .. ": its effort")
    TestRunner:assertEqual(off.temperature ~= nil, want.temperature, id .. ": temperature sent")
    local round = sent(id, nil, {}, "ANY")
    TestRunner:assertEqual(round.tool_choice and round.tool_choice.type, want.forced, id .. ": a search's first round")
end

TestRunner:test("every listed model goes out as before", function()
    for id, want in pairs(LISTED) do assertAsBefore(id, want) end
end)

TestRunner:test("and so does a dated snapshot of each", function()
    for id, want in pairs(LISTED) do
        if id == "claude-fable-5" then
            -- A date begins with a 2, so the capability lists read a dated
            -- Fable 5 through their entry "claude-fable-5-2" (a prefix match):
            -- no forced tool call, as before this change. Harmless, auto is
            -- accepted everywhere; kept here as it is, not as it should be.
            want = { off = want.off, effort = want.effort, forced = "auto", temperature = want.temperature }
        end
        assertAsBefore(id .. "-20260101", want)
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("anthropic", id .. "-20260101").unlisted, nil,
            id .. "-20260101 is no unlisted model")
    end
end)

-- ── Ids from before adaptive thinking ───────────────────────────────────────

print("  [ids older than what the entry assumes]")

-- Every Claude id from before adaptive thinking that has no row. Anthropic no
-- longer serves them; a server of the reader's own (the provider's address
-- overridden) may, and it refuses adaptive thinking for them.
local OLDER = {
    "claude-sonnet-4-5-20250929", "claude-sonnet-4-5", "claude-opus-4-1-20250805", "claude-opus-4-1",
    "claude-sonnet-4-20250514", "claude-opus-4-20250514", "claude-sonnet-4-0", "claude-opus-4-0",
    "claude-3-7-sonnet-20250219", "claude-3-7-sonnet-latest", "claude-3-5-sonnet-20241022",
    "claude-3-5-haiku-20241022", "claude-3-opus-20240229", "claude-3-haiku-20240307",
    "claude-2.1", "claude-instant-1.2",
    -- the one of them Anthropic still serves (until 2027-01-22, by its list of
    -- 2026-12-22); a pick of it goes out as its replacement (ModelLists._retired)
    "claude-opus-4-5-20251101", "claude-opus-4-5",
}

TestRunner:test("an id from before adaptive thinking is not read as the newest kind of Claude", function()
    for _idx, id in ipairs(OLDER) do
        local p = ModelConstraints.getReasoningProfile("anthropic", id)
        TestRunner:assertEqual(p.unlisted, nil, id .. ": not the unlisted profile")
        TestRunner:assertEqual(p.axis, "none", id .. ": no reasoning controls")
        TestRunner:assertEqual(p.unknown, true, id .. ": a model nothing is known about, as before")
        for _i, cap in ipairs({ "adaptive_thinking", "no_sampling_params", "no_forced_tool_choice" }) do
            TestRunner:assertEqual(ModelConstraints.supportsCapability("anthropic", id, cap), false, id .. ": " .. cap)
        end
        TestRunner:assertEqual(ModelConstraints.supportsCapability("anthropic", id, "tools"), true, id .. ": tools")
    end
end)

TestRunner:test("its requests carry nothing about thinking and keep the reader's temperature", function()
    -- (ids the router sends as themselves: the two on ModelLists._retired go
    -- out as their replacement and are no case of this)
    for _idx, id in ipairs({ "claude-opus-4-1-20250805", "claude-opus-4-1", "claude-sonnet-4-20250514",
        "claude-sonnet-4-0", "claude-3-7-sonnet-20250219", "claude-3-haiku-20240307" }) do
        TestRunner:assertEqual(ModelLists.retiredReplacement("anthropic", id), nil, id .. " goes out as itself")
        local cases = {
            ["a plain question"] = sent(id, nil, { default_temperature = 0.7 }),
            ["an action's off"] = sent(id, Actions.highlight.eli5, { default_temperature = 0.7 }),
            ["the Minimal stance"] = sent(id, nil, { default_temperature = 0.7, reasoning_prefs = { stance = "minimal" } }),
            ["the Maximum stance"] = sent(id, nil, { default_temperature = 0.7, reasoning_prefs = { stance = "maximum" } }),
        }
        for what, body in pairs(cases) do
            TestRunner:assertEqual(body.thinking, nil, id .. ", " .. what .. ": no thinking field")
            TestRunner:assertEqual(body.output_config, nil, id .. ", " .. what .. ": no effort")
            TestRunner:assertTrue(body.temperature ~= nil, id .. ", " .. what .. ": a temperature")
        end
    end
end)

TestRunner:test("an id that only starts like an old one is still unlisted", function()
    -- a later release of an old line, and a number that begins with an old one's
    for _idx, id in ipairs({ "claude-opus-4-9", "claude-sonnet-4-9", "claude-opus-4-10", "claude-sonnet-4-50",
        "claude-opus-4-1-fast", "claude-30-new" }) do
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("anthropic", id).unlisted, true, id)
    end
end)

TestRunner:test("the entry's old names stay apart from the rows", function()
    -- A name in both would be dead weight in one of them: a row's id is listed
    -- and never reaches the entry's own lists
    local entry = ModelConstraints.unlisted.anthropic
    for _idx, name in ipairs(entry.older_ids) do
        TestRunner:assertEqual(ModelConstraints.isListed("anthropic", name), false, name .. " has no row")
    end
    for _idx, name in ipairs(entry.older) do
        TestRunner:assertEqual(ModelConstraints.isListed("anthropic", name), false, name .. " has no row")
    end
end)

-- ── The picker ──────────────────────────────────────────────────────────────

print("  [the picker]")

TestRunner:test("the table above covers every row, so a new row gets its case", function()
    for _idx, row in ipairs(ModelConstraints.reasoning_profiles.anthropic) do
        TestRunner:assertTrue(LISTED[row.match] ~= nil, row.match .. " has its line in LISTED")
    end
end)

TestRunner:test("a row and the capability lists say the same about its model", function()
    -- A row makes its model listed, and a listed model's capabilities come
    -- from the lists alone: a row added without its list entries would send
    -- the model out without adaptive thinking, or with a temperature
    for _idx, row in ipairs(ModelConstraints.reasoning_profiles.anthropic) do
        local function has(cap) return ModelConstraints.supportsCapability("anthropic", row.match, cap) end
        TestRunner:assertEqual(has("adaptive_thinking"), row.axis == "adaptive_effort",
            row.match .. ": adaptive thinking")
        TestRunner:assertEqual(has("extended_thinking") and row.axis ~= "adaptive_effort", row.axis == "budget",
            row.match .. ": budget mode")
        TestRunner:assertEqual(has("no_sampling_params"), row.needs_no_sampling == true,
            row.match .. ": no sampling parameters")
    end
end)

TestRunner:test("every Claude the picker offers is listed", function()
    -- A model the plugin offers must have its own facts: one that fell to the
    -- unlisted entry would work, with the safe set in place of what it can do
    TestRunner:assertTrue(#ModelLists.anthropic > 0, "the picker has Claude models")
    for _idx, id in ipairs(ModelLists.anthropic) do
        TestRunner:assertTrue(ModelConstraints.isListed("anthropic", id), id .. " is listed")
        TestRunner:assertEqual(ModelConstraints.getReasoningProfile("anthropic", id).unlisted, nil,
            id .. " has a row")
    end
end)

return TestRunner:summary()
