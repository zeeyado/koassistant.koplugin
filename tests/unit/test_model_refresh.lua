--[[
Unit tests: ModelLists.resolveModelRefresh — should a persisted features.model be moved to
the provider's current default, reset as stale, or left alone?

Guards defaults_propagation_plan.md §3 (gaps G2/G3): `features.model` conflates a default
auto-baked on provider switch with a model the user deliberately picked, so the refresh
heuristic MUST never clobber an explicit choice, and must never reset a valid/custom model.

Run: lua tests/unit/test_model_refresh.lua  (auto-discovered by run_tests.lua --unit)
]]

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

local TestRunner = require("test_runner"):new()
local ModelLists = require("koassistant.request.model_lists")

local GEMINI_KNOWN = { "gemini-3.6-flash", "gemini-3.5-flash", "gemini-2.5-flash" }
local GEMINI_SHIPPED = { "gemini-3.6-flash", "gemini-3.5-flash", "gemini-2.5-flash" }

local function resolve(overrides)
    local opts = {
        model = "gemini-3.5-flash",
        current_default = "gemini-3.6-flash",
        explicit = nil,
        known_models = GEMINI_KNOWN,
        shipped_defaults = GEMINI_SHIPPED,
    }
    for k, v in pairs(overrides or {}) do
        if v == "\0nil" then opts[k] = nil else opts[k] = v end
    end
    return ModelLists.resolveModelRefresh(opts)
end

TestRunner:test("resolveModelRefresh — refresh an auto-baked old default", function()
    local action, to = resolve({})
    TestRunner:assertEqual(action, "refresh", "old shipped default is refreshed")
    TestRunner:assertEqual(to, "gemini-3.6-flash", "moves to the current default")
end)

TestRunner:test("resolveModelRefresh — never clobber an explicit pick", function()
    local action = resolve({ explicit = true })
    TestRunner:assertEqual(action, "keep", "explicit pick is pinned even if it is an old default")

    -- The exact regression the flag exists for: user deliberately chose the previous default.
    local action2 = resolve({ model = "gemini-2.5-flash", explicit = true })
    TestRunner:assertEqual(action2, "keep", "explicit older default is kept")
end)

TestRunner:test("resolveModelRefresh — keep a deliberate non-default model", function()
    -- Never shipped as a default, but valid: the user must have picked it.
    local action = resolve({ model = "gemini-2.5-pro", known_models = { "gemini-3.6-flash", "gemini-2.5-pro" } })
    TestRunner:assertEqual(action, "keep", "valid non-default model is left alone")
end)

TestRunner:test("resolveModelRefresh — stale id is reset (G3)", function()
    local action, to = resolve({ model = "gemini-1.0-obsolete" })
    TestRunner:assertEqual(action, "reset", "unknown id is reset")
    TestRunner:assertEqual(to, "gemini-3.6-flash", "reset lands on the current default")
end)

TestRunner:test("resolveModelRefresh — custom models are never stale", function()
    local action = resolve({
        model = "my-local-model",
        known_models = { "gemini-3.6-flash", "my-local-model" },
    })
    TestRunner:assertEqual(action, "keep", "user custom model is preserved")
end)

TestRunner:test("resolveModelRefresh — safe no-ops", function()
    TestRunner:assertEqual(resolve({ model = "\0nil" }), "keep", "nil model")
    TestRunner:assertEqual(resolve({ model = "" }), "keep", "empty model")
    TestRunner:assertEqual(resolve({ current_default = "\0nil" }), "keep", "no current default (custom provider)")
    TestRunner:assertEqual(resolve({ current_default = "" }), "keep", "empty current default")
    TestRunner:assertEqual(resolve({ model = "gemini-3.6-flash" }), "keep", "already on the default")
    TestRunner:assertEqual(ModelLists.resolveModelRefresh(nil), "keep", "nil opts")
    -- No known_models list => cannot judge staleness => must not reset.
    TestRunner:assertEqual(resolve({ model = "who-knows", known_models = "\0nil" }), "keep",
        "absent known list never triggers a reset")
    TestRunner:assertEqual(resolve({ model = "who-knows", known_models = {} }), "keep",
        "empty known list never triggers a reset")
end)

TestRunner:test("opencode: the baked deepseek-v4-flash default moves, an explicit pick stays (2026-10-20)", function()
    local args = { model = "deepseek-v4-flash", current_default = ModelLists.opencode[1],
        known_models = ModelLists.opencode, shipped_defaults = ModelLists._shipped_defaults.opencode,
        retired = ModelLists._retired.opencode }
    local action, to = ModelLists.resolveModelRefresh(args)
    TestRunner:assertEqual(action, "refresh", "the old Zen default was auto-baked: it moves")
    TestRunner:assertEqual(to, "deepseek-v4.1-flash", "to the current default")
    args.explicit = true
    TestRunner:assertEqual((ModelLists.resolveModelRefresh(args)), "keep",
        "a deliberate pick is kept (served where the workspace enables it)")
end)

TestRunner:test("nvidia: the super-120b default stopped serving, saved picks move to the 3.5 Super VL (2026-10-20)", function()
    local action, to = ModelLists.resolveModelRefresh({ model = "nvidia/nemotron-3-super-120b-a12b", explicit = true,
        current_default = ModelLists.nvidia[1], known_models = ModelLists.nvidia,
        shipped_defaults = ModelLists._shipped_defaults.nvidia, retired = ModelLists._retired.nvidia })
    TestRunner:assertEqual(action, "retired", "not served any more: even a deliberate pick moves")
    TestRunner:assertEqual(to, "nvidia/nemotron-3.5-super-vl-120b-a12b", "to the model that answers")
    TestRunner:assertEqual(ModelLists._retired.nvidia["minimaxai/minimax-m3"], "nvidia/nemotron-3.5-super-vl-120b-a12b",
        "the older mapping no longer lands on the dead id")
end)

TestRunner:test("_shipped_defaults data integrity", function()
    local shipped = ModelLists._shipped_defaults
    TestRunner:assertTrue(type(shipped) == "table", "_shipped_defaults exists")
    -- The CURRENT default must be present for every built-in provider, otherwise the next
    -- bump could not tell that today's default was auto-baked: its readers would stay behind.
    for _idx, provider in ipairs(ModelLists.getAllProviders()) do
        local current = (ModelLists[provider] or {})[1]
        if current then
            local found = false
            for _idx2, id in ipairs(shipped[provider] or {}) do
                if id == current then found = true break end
            end
            TestRunner:assertTrue(found,
                string.format("%s: current default '%s' is listed in _shipped_defaults", provider, current))
        end
    end
end)

TestRunner:test("four defaults known from the providers' documentation (2026-12-28): baked ones move, picked ones stay", function()
    for provider, pair in pairs({
        deepinfra = { from = "meta-llama/Llama-3.3-70B-Instruct-Turbo", to = "deepseek-ai/DeepSeek-V4.1-Flash" },
        novita = { from = "deepseek/deepseek-v4-pro", to = "deepseek/deepseek-v4.1-flash" },
        vercel = { from = "openai/gpt-5.5", to = "openai/gpt-6-luna" },
        featherless = { from = "Qwen/Qwen3-32B", to = "Qwen/Qwen3.8-27B" },
    }) do
        local args = { model = pair.from, current_default = ModelLists[provider][1],
            known_models = ModelLists[provider], shipped_defaults = ModelLists._shipped_defaults[provider],
            retired = ModelLists._retired[provider] }
        local action, to = ModelLists.resolveModelRefresh(args)
        TestRunner:assertEqual(action, "refresh", provider .. ": the old default was auto-baked, it moves")
        TestRunner:assertEqual(to, pair.to, provider .. ": to the new one")
        args.explicit = true
        TestRunner:assertEqual((ModelLists.resolveModelRefresh(args)), "keep", provider .. ": a deliberate pick stays")
        local listed = false
        for _idx, id in ipairs(ModelLists[provider]) do if id == pair.from then listed = true end end
        TestRunner:assertTrue(listed, provider .. ": and can still be picked")
    end
end)

TestRunner:test("resolveModelRefresh — a retired id moves even when picked on purpose", function()
    local retired = ModelLists._retired.perplexity
    local action, to = resolve({ model = "sonar-reasoning-pro", explicit = true,
        current_default = "openai/gpt-6-luna",
        known_models = ModelLists.perplexity, shipped_defaults = ModelLists._shipped_defaults.perplexity,
        retired = retired })
    TestRunner:assertEqual(action, "retired", "the provider no longer serves it")
    TestRunner:assertEqual(to, "perplexity/sonar", "moves to its own replacement, not the default")
    local action2, to2 = resolve({ model = "sonar-pro", current_default = "perplexity/sonar",
        known_models = ModelLists.perplexity, shipped_defaults = ModelLists._shipped_defaults.perplexity,
        retired = retired })
    TestRunner:assertEqual(action2, "retired", "an auto-baked retired id says retired, not refresh")
    TestRunner:assertEqual(to2, "perplexity/sonar", "sonar-pro -> perplexity/sonar")
    local action3 = resolve({ model = "openai/gpt-6-luna", explicit = true, current_default = "perplexity/sonar",
        known_models = ModelLists.perplexity, retired = retired })
    TestRunner:assertEqual(action3, "keep", "a live id is untouched")
end)

TestRunner:test("_retired data integrity", function()
    for provider, map in pairs(ModelLists._retired) do
        for old_id, new_id in pairs(map) do
            local listed = false
            for _idx, id in ipairs(ModelLists[provider] or {}) do
                if id == new_id then listed = true end
                TestRunner:assertTrue(id ~= old_id,
                    string.format("%s: retired '%s' is no longer offered", provider, old_id))
            end
            TestRunner:assertTrue(listed,
                string.format("%s: '%s' replaces '%s' and is offered", provider, new_id, old_id))
            TestRunner:assertEqual(ModelLists.retiredReplacement(provider, old_id), new_id, old_id)
        end
    end
    TestRunner:assertEqual(ModelLists.retiredReplacement("perplexity", "fast"), nil, "live id: no replacement")
    TestRunner:assertEqual(ModelLists.retiredReplacement("anthropic", "sonar-pro"), nil, "other provider")
    TestRunner:assertEqual(ModelLists.retiredReplacement(nil, nil), nil, "nil-safe")
end)

TestRunner:test("the model check of 2026-12-16: ids that left their lists move, even when picked on purpose", function()
    local function moves(provider, from, to, why)
        local action, dest = ModelLists.resolveModelRefresh({ model = from, explicit = true,
            current_default = ModelLists[provider][1], known_models = ModelLists[provider],
            shipped_defaults = ModelLists._shipped_defaults[provider], retired = ModelLists._retired[provider] })
        TestRunner:assertEqual(action, "retired", why)
        TestRunner:assertEqual(dest, to, why)
    end
    moves("nvidia", "mistralai/mistral-large-4-1t-a52b", "nvidia/nemotron-3.5-super-vl-120b-a12b",
        "NVIDIA's Mistral Large 4 answers 410 since 2026-12-15: to the default")
    moves("a2agent", "DeepSeek-V4.1-Flash-1017", "deepseek-v4.1-flash-1017", "A2Agent's list spells it in lower case")
    moves("chutes", "deepseek-ai/DeepSeek-V4-Flash-0731-TEE", "deepseek-ai/DeepSeek-V4.1-Flash-1214-TEE",
        "gone from Chutes' catalog: the newest DeepSeek Flash in TEE form")
    moves("opencode_go", "muse-spark-1.3-contributor", "kimi-k3", "gone from Go's catalog: to the default")
    moves("qwen", "qwen3.5-plus", "qwen3.8-flash", "Qwen retires it 2027-01-19 and names qwen3.8-flash")
    TestRunner:assertEqual(ModelLists.a2agent[1], "deepseek-v4.1-flash-1017", "A2Agent's default as the gateway lists it")
    TestRunner:assertEqual(ModelLists.chutes[1], "deepseek-ai/DeepSeek-V4.1-Flash-1214-TEE", "Chutes' default")
    -- the old A2Agent spelling, baked as a default, moves too
    local action, dest = ModelLists.resolveModelRefresh({ model = "DeepSeek-V4.1-Flash-1017",
        current_default = ModelLists.a2agent[1], known_models = ModelLists.a2agent,
        shipped_defaults = ModelLists._shipped_defaults.a2agent, retired = ModelLists._retired.a2agent })
    TestRunner:assertTrue(action == "retired" or action == "refresh", "a baked old spelling moves (" .. tostring(action) .. ")")
    TestRunner:assertEqual(dest, "deepseek-v4.1-flash-1017", "to the listed spelling")
    -- Requesty: OpenAI shuts gpt-4o-mini down 2027-01-14 and names gpt-6-luna
    moves("requesty", "openai/gpt-4o-mini", "openai/gpt-6-luna", "OpenAI's named replacement")
    TestRunner:assertEqual(ModelLists.requesty[1], "openai/gpt-6-luna", "Requesty's default")
    -- Qwen 3.5 Flash closes to new accounts 2026-12-30: the cheap tiers take 3.8 Flash; an
    -- account that already uses it keeps a saved pick until it goes offline (2027-03-01)
    TestRunner:assertEqual(ModelLists.getModelForTier("qwen", "fast", false), "qwen3.8-flash", "Qwen's fast pick")
    TestRunner:assertEqual(ModelLists.getModelForTier("qwen", "ultrafast", false), "qwen3.8-flash", "Qwen's ultrafast pick")
    local kept = ModelLists.resolveModelRefresh({ model = "qwen3.5-flash", explicit = true,
        current_default = ModelLists.qwen[1], known_models = ModelLists.qwen,
        shipped_defaults = ModelLists._shipped_defaults.qwen, retired = ModelLists._retired.qwen })
    TestRunner:assertEqual(kept, "keep", "a saved pick of qwen3.5-flash stays")
end)

local ok = TestRunner:summary()
return ok
