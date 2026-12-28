-- Unit tests for the pure helpers in tests/model_audit.lua (agenda item 20):
-- diff/noise/snapshot classification, ceiling parsing, reasoning evidence,
-- and draft-stanza emission. No API calls (the probe engine itself is live-only).
--
-- Run: lua tests/run_tests.lua --unit

-- Setup paths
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

    return plugin_dir, tests_dir
end

setupPaths()

-- Load mocks BEFORE any plugin modules
require("mock_koreader")

-- Test framework
local TestRunner = {
    passed = 0,
    failed = 0,
    current_suite = "",
}

function TestRunner:suite(name)
    self.current_suite = name
    print("\n== " .. name .. " ==")
end

function TestRunner:check(name, condition, detail)
    if condition then
        self.passed = self.passed + 1
        print("  PASS: " .. name)
    else
        self.failed = self.failed + 1
        print("  FAIL: " .. name .. (detail and ("  [" .. tostring(detail) .. "]") or ""))
    end
end

local ModelAudit = require("model_audit")

--==========================================================================
TestRunner:suite("Noise filter")

TestRunner:check("openai whisper-1 is noise", ModelAudit.isNoise("openai", "whisper-1") ~= nil)
TestRunner:check("openai text-embedding-3-large is noise",
    ModelAudit.isNoise("openai", "text-embedding-3-large") ~= nil)
TestRunner:check("openai gpt-5.7 is NOT noise", ModelAudit.isNoise("openai", "gpt-5.7") == nil)
TestRunner:check("openai *-pro is noise (responses-only variants)",
    ModelAudit.isNoise("openai", "gpt-5.6-sol-pro") ~= nil)
TestRunner:check("gemini gemma is noise", ModelAudit.isNoise("gemini", "gemma-3-27b-it") ~= nil)
TestRunner:check("gemini video-understanding EAP variant is noise",
    ModelAudit.isNoise("gemini", "gemini-3.7-flash-video-understanding-eap") ~= nil)
TestRunner:check("gemini-2.5-pro is NOT noise (-pro list is openai-only)",
    ModelAudit.isNoise("gemini", "gemini-2.5-pro") == nil)
TestRunner:check("mistral mistral-large is NOT noise",
    ModelAudit.isNoise("mistral", "mistral-large-2512") == nil)

--==========================================================================
TestRunner:suite("Snapshot/alias detection")

local curated_set = { ["gpt-4o"] = true, ["gemini-2.5-flash"] = true, ["claude-sonnet-5"] = true }
TestRunner:check("dated snapshot maps to curated base",
    ModelAudit.isSnapshotOf("gpt-4o-2024-08-06", curated_set) == "gpt-4o")
TestRunner:check("-001 suffix maps to curated base",
    ModelAudit.isSnapshotOf("gemini-2.5-flash-001", curated_set) == "gemini-2.5-flash")
TestRunner:check("-latest alias maps to curated base",
    ModelAudit.isSnapshotOf("claude-sonnet-5-latest", curated_set) ~= nil)
TestRunner:check("genuinely new id is not a snapshot",
    ModelAudit.isSnapshotOf("gpt-5.7", curated_set) == nil)
TestRunner:check("dated id with uncurated base is not a snapshot",
    ModelAudit.isSnapshotOf("gpt-6-2027-01-01", curated_set) == nil)

local latest_set = { ["magistral-medium-latest"] = true, ["codestral-latest"] = true }
TestRunner:check("mistral YYMM snapshot maps to curated -latest alias",
    ModelAudit.isSnapshotOf("magistral-medium-2509", latest_set) == "magistral-medium-latest")
TestRunner:check("codestral-2508 maps to codestral-latest",
    ModelAudit.isSnapshotOf("codestral-2508", latest_set) == "codestral-latest")
TestRunner:check("YYMM id with uncurated alias is not a snapshot",
    ModelAudit.isSnapshotOf("devstral-2512", latest_set) == nil)

--==========================================================================
TestRunner:suite("diffLists")

local NOW = 1785000000  -- fixed fake "now" so the test is deterministic
local fetched = {
    ["m-a"] = {},                                          -- curated, present
    ["m-new"] = { created = NOW - 86400 },                 -- fresh
    ["m-old"] = { created = NOW - 300 * 86400 },           -- released long ago
    ["m-a-2025-01-01"] = {},                               -- snapshot of curated
    ["whisper-x"] = {},                                    -- noise (openai list)
    ["m-undated"] = {},                                    -- no timestamp -> treat recent
}
local diff = ModelAudit.diffLists("openai", { "m-a", "m-b" }, fetched, NOW)

TestRunner:check("known counted", diff.known == 1, diff.known)
TestRunner:check("fresh id lands in new", #diff.new == 2 and diff.new[1] == "m-new" or diff.new[2] == "m-new")
TestRunner:check("undated id lands in new (loud beats silent)",
    (diff.new[1] == "m-undated" or diff.new[2] == "m-undated") and #diff.new == 2)
TestRunner:check("old id lands in stale", #diff.stale == 1 and diff.stale[1] == "m-old")
TestRunner:check("snapshot bucketed", #diff.snapshots == 1 and diff.snapshots[1] == "m-a-2025-01-01")
TestRunner:check("noise bucketed", #diff.ignored == 1 and diff.ignored[1] == "whisper-x")
TestRunner:check("curated-but-absent flagged removed", #diff.removed == 1 and diff.removed[1] == "m-b")

local diff_no_now = ModelAudit.diffLists("openai", { "m-a", "m-b" }, fetched, nil)
TestRunner:check("without `now` everything uncurated is new",
    #diff_no_now.new == 3 and #diff_no_now.stale == 0)

local skip_diff = ModelAudit.diffLists("anthropic", { "claude-opus-4-8" },
    { ["claude-opus-4-6"] = {}, ["claude-opus-4-8"] = {} }, NOW)
TestRunner:check("deliberate skip bucketed with its reason",
    #skip_diff.deliberate == 1 and skip_diff.deliberate[1].id == "claude-opus-4-6"
    and type(skip_diff.deliberate[1].reason) == "string")
TestRunner:check("deliberate skip stays out of new", #skip_diff.new == 0)

-- An id the plugin retired but the provider still lists (Google routes 3.7-flash to
-- 3.8-flash and keeps listing it) is `retired`, never new; the real table drives it.
local retired_diff = ModelAudit.diffLists("gemini", { "gemini-3.8-flash" },
    { ["gemini-3.8-flash"] = {}, ["gemini-3.7-flash"] = { created = NOW - 86400 } }, NOW,
    { retired = require("koassistant.request.model_lists")._retired.gemini })
TestRunner:check("retired id bucketed with its replacement",
    #retired_diff.retired == 1 and retired_diff.retired[1].id == "gemini-3.7-flash"
    and retired_diff.retired[1].to == "gemini-3.8-flash")
TestRunner:check("retired id stays out of new", #retired_diff.new == 0)
TestRunner:check("no retired table: the bucket stays empty", #diff.retired == 0)

--==========================================================================
TestRunner:suite("modelTimestamp")

TestRunner:check("epoch `created` passes through", ModelAudit.modelTimestamp({ created = 123 }) == 123)
local iso_ts = ModelAudit.modelTimestamp({ created_at = "2026-07-24T10:00:00Z" })
TestRunner:check("ISO created_at parses to a number", type(iso_ts) == "number")
TestRunner:check("no timestamp -> nil", ModelAudit.modelTimestamp({}) == nil)
TestRunner:check("non-table -> nil", ModelAudit.modelTimestamp(nil) == nil)

--==========================================================================
TestRunner:suite("parseCeiling")

TestRunner:check("anthropic-style ceiling parsed",
    ModelAudit.parseCeiling(
        "max_tokens: 10000000 > 128000, which is the maximum allowed number of output tokens for claude-opus-5",
        10000000) == 128000)
TestRunner:check("date-like model-id digits do not poison the parse",
    ModelAudit.parseCeiling(
        "max_tokens: 10000000 > 8192, which is the maximum for claude-haiku-4-5-20251001",
        10000000) == 8192)
TestRunner:check("no candidate number -> nil",
    ModelAudit.parseCeiling("invalid request: streaming is required", 10000000) == nil)
TestRunner:check("echo of the sent value alone -> nil",
    ModelAudit.parseCeiling("max_tokens 10000000 is invalid", 10000000) == nil)
-- T7 fix (2026-08-14): the vLLM-family CONTEXT error echoes the request total,
-- which the largest-number rule would misread as the ceiling.
TestRunner:check("vLLM context error returns the stated context length, not the request total",
    ModelAudit.parseCeiling(
        "This model's maximum context length is 12288 tokens. However, you requested 20480 tokens (8192 in the messages, 12288 in the completion).",
        10000000) == 12288)
TestRunner:check("context window phrasing also matched",
    ModelAudit.parseCeiling("input exceeds the context window of 131072 tokens (you sent 200000)",
        10000000) == 131072)
-- #106 (2026-09-07): a per-minute admission refusal states the PLAN's
-- allowance; drafting it as the model's ceiling would bake a plan constant.
TestRunner:check("per-minute admission refusal is not a ceiling",
    ModelAudit.parseCeiling(
        "Request too large for model `openai/gpt-oss-20b` in organization `org_x` service tier `on_demand` on tokens per minute (TPM): Limit 8000, Requested 10000211, please reduce your message size and try again.",
        10000000) == nil)

--==========================================================================
TestRunner:suite("real-shape helpers (T7 hardening)")

local nested = { a = {}, b = { c = {}, d = { 1, 2 } }, e = "x" }
local copy = ModelAudit.deepcopy(nested)
TestRunner:check("deepcopy: distinct tables, equal leaves",
    copy ~= nested and copy.b ~= nested.b and copy.b.d[2] == 2 and copy.e == "x")
ModelAudit.markEmptyObjects(copy)
TestRunner:check("markEmptyObjects: empty tables tagged __jsontype=object",
    getmetatable(copy.a) and getmetatable(copy.a).__jsontype == "object"
    and getmetatable(copy.b.c) and getmetatable(copy.b.c).__jsontype == "object")
TestRunner:check("markEmptyObjects: non-empty tables untouched",
    getmetatable(copy.b) == nil and getmetatable(copy.b.d) == nil)
TestRunner:check("markEmptyObjects: original specs never mutated (deepcopy first)",
    getmetatable(nested.a) == nil)

--==========================================================================
TestRunner:suite("errText / reasoningEvidence")

TestRunner:check("nested error.message extracted",
    ModelAudit.errText({ error = { message = "boom" } }) == "boom")
TestRunner:check("string error extracted", ModelAudit.errText({ error = "plain" }) == "plain")
TestRunner:check("falls back to raw text", ModelAudit.errText(nil, "raw body") == "raw body")

TestRunner:check("reasoning_tokens evidence",
    ModelAudit.reasoningEvidence({ usage = { completion_tokens_details = { reasoning_tokens = 42 } } })
        == "reasoning_tokens=42")
TestRunner:check("reasoning_content evidence",
    ModelAudit.reasoningEvidence({ choices = { { message = { reasoning_content = "hm" } } } }) ~= nil)
TestRunner:check("<think> tag evidence",
    ModelAudit.reasoningEvidence({ choices = { { message = { content = "<think>x</think>ok" } } } }) ~= nil)
TestRunner:check("plain completion -> no evidence",
    ModelAudit.reasoningEvidence({ choices = { { message = { content = "ok" } } },
                                   usage = { completion_tokens_details = { reasoning_tokens = 0 } } }) == nil)

--==========================================================================
TestRunner:suite("draftStanzas: anthropic adaptive (opus-5-shaped)")

local afacts = {
    family = "anthropic", provider = "anthropic", model = "claude-test-9",
    reachable = true, default_reasoning = true, temp_ok = false, disable_ok = true,
    adaptive_ok = true, budget_ok = false,
    ladder = { "low", "medium", "high", "xhigh", "max" },
    efforts = { low = true, medium = true, high = true, xhigh = true, max = true },
    ceiling = 128000, tools_ok = true, probes = {},
}
local acurrent = ModelAudit.currentResolution("anthropic", "claude-test-9")
local atext = table.concat(ModelAudit.draftStanzas(afacts, acurrent), "\n")

TestRunner:check("adaptive_thinking flagged for curation",
    atext:find('adaptive_thinking', 1, true) and atext:find("NEEDS CURATION", 1, true) ~= nil)
TestRunner:check("no_sampling_params capability drafted",
    atext:find('no_sampling_params', 1, true) ~= nil)
TestRunner:check("tools already covered (claude family entry)",
    atext:find("already covered", 1, true) ~= nil)
TestRunner:check("profile stanza: adaptive_effort + default on",
    atext:find('{ match = "claude-test-9", axis = "adaptive_effort", default_state = "on",', 1, true) ~= nil)
TestRunner:check("full effort ladder in options",
    atext:find('options = { "low", "medium", "high", "xhigh", "max" }', 1, true) ~= nil)
TestRunner:check("needs_no_sampling flag drafted",
    atext:find("needs_no_sampling = true", 1, true) ~= nil)
TestRunner:check("minimal stance = off (disable accepted)",
    atext:find('minimal = { state = "off" }', 1, true) ~= nil)
TestRunner:check("maximum stance = max",
    atext:find('maximum = { state = "on", option = "max" }', 1, true) ~= nil)
TestRunner:check("ceiling stanza drafted",
    atext:find('["claude-test-9"] = 128000', 1, true) ~= nil)

--==========================================================================
TestRunner:suite("draftStanzas: openai gated effort (gpt-5.6-shaped)")

local ofacts = {
    family = "openai", provider = "openai", model = "gpt-9-test",
    reachable = true, default_reasoning = false, temp_ok = false,
    needs_max_completion_tokens = true, disable_ok = true,
    ladder = { "none", "minimal", "low", "medium", "high", "xhigh", "max" },
    efforts = { none = true, minimal = true, low = true, medium = true,
                high = true, xhigh = true, max = false },
    ceiling = 128000, tools_ok = true, probes = {},
}
local ocurrent = ModelAudit.currentResolution("openai", "gpt-9-test")
local otext = table.concat(ModelAudit.draftStanzas(ofacts, ocurrent), "\n")

TestRunner:check("temperature constraint stanza drafted",
    otext:find('["gpt-9-test"] = { temperature = 1.0 },', 1, true) ~= nil)
TestRunner:check("profile: effort axis, default off",
    otext:find('axis = "effort", default_state = "off",', 1, true) ~= nil)
TestRunner:check('options exclude "none", keep minimal..xhigh, drop rejected max',
    otext:find('options = { "minimal", "low", "medium", "high", "xhigh" }', 1, true) ~= nil)
TestRunner:check('off_option = "none" drafted',
    otext:find('off_option = "none"', 1, true) ~= nil)
TestRunner:check("reasoning_gated drafted (efforts accepted, default OFF)",
    otext:find("reasoning_gated", 1, true) ~= nil)
TestRunner:check("max_completion_tokens note points at openai.lua",
    otext:find("openai.lua", 1, true) ~= nil)
TestRunner:check("model_lists reminder present",
    otext:find("koassistant/request/model_lists.lua", 1, true) ~= nil)

--==========================================================================
TestRunner:suite("draftStanzas: binary axis (deepseek-shaped)")

local bfacts = {
    family = "openai", provider = "deepseek", model = "deepseek-test-x",
    reachable = true, default_reasoning = true, temp_ok = true,
    binary = true, binary_on_ok = true, binary_off_ok = true, disable_ok = true,
    efforts = {}, tools_ok = true, probes = {},
}
local bcurrent = ModelAudit.currentResolution("deepseek", "deepseek-test-x")
local btext = table.concat(ModelAudit.draftStanzas(bfacts, bcurrent), "\n")

TestRunner:check("binary profile stanza drafted",
    btext:find('axis = "binary", default_state = "on",', 1, true) ~= nil)
TestRunner:check("binary can_disable/can_enable from probes",
    btext:find("can_disable = true, can_enable = true },", 1, true) ~= nil)
TestRunner:check("no temperature constraint drafted when temp accepted",
    btext:find("temperature = 1.0", 1, true) == nil)

--==========================================================================
TestRunner:suite("looksLikeSSE + tool_choice/stream wire notes")

TestRunner:check("SSE: leading data line", ModelAudit.looksLikeSSE('data: {"x":1}\n\n') == true)
TestRunner:check("SSE: event line after preamble",
    ModelAudit.looksLikeSSE(': ping\nevent: message_start\ndata: {}\n') == true)
TestRunner:check("SSE: plain JSON body is not SSE",
    ModelAudit.looksLikeSSE('{"choices":[{"message":{}}]}') == false)
TestRunner:check("SSE: nil-safe", ModelAudit.looksLikeSSE(nil) == false)

local zfacts = {
    family = "openai", provider = "zai", model = "glm-test-x",
    reachable = true, default_reasoning = true, temp_ok = true,
    binary = true, binary_on_ok = true, binary_off_ok = true, disable_ok = true,
    efforts = {}, tools_ok = true, probes = {},
    tool_choice_any_ok = false, tool_choice_any_thinking_off = true,
    tool_choice_none_ok = false, stream_ok = false,
}
local zcurrent = ModelAudit.currentResolution("zai", "glm-test-x")
local ztext = table.concat(ModelAudit.draftStanzas(zfacts, zcurrent), "\n")

TestRunner:check("gather-mode rejection note drafted (Z.AI class)",
    ztext:find("runner-incompatible as-is", 1, true) ~= nil)
TestRunner:check("thinking-disabled accommodation note drafted",
    ztext:find("thinking disabled - deepseek-style", 1, true) ~= nil)
TestRunner:check("final-pass (none) rejection note drafted",
    ztext:find("final pass needs an accommodation", 1, true) ~= nil)
TestRunner:check("stream-not-honored note drafted",
    ztext:find("stream=true not honored", 1, true) ~= nil)
TestRunner:check("no wire notes when tool_choice/stream fine",
    btext:find("runner-incompatible", 1, true) == nil
    and btext:find("stream=true not honored", 1, true) == nil)

--------------------------------------------------------------------------------
TestRunner:suite("Transient-error classification (retry gate)")

TestRunner:check("429 is transient", ModelAudit.isTransient(429, "") == true)
TestRunner:check("503 is transient", ModelAudit.isTransient(503, "whatever") == true)
TestRunner:check("529 (anthropic overloaded) is transient", ModelAudit.isTransient(529, "") == true)
TestRunner:check("nil code (network-layer failure) is transient",
    ModelAudit.isTransient(nil, "network: timeout") == true)
TestRunner:check("400 invalid-param is NOT transient",
    ModelAudit.isTransient(400, '{"error":{"message":"temperature is not supported"}}') == false)
TestRunner:check("non-429 with rate-limit body IS transient (mistral gated class)",
    ModelAudit.isTransient(400, "Rate limit exceeded") == true)
TestRunner:check("capacity message is transient (gemini high-demand class)",
    ModelAudit.isTransient(403, "This model is currently experiencing high demand.") == true)
TestRunner:check("permission denial is NOT transient (zai staged-rollout class)",
    ModelAudit.isTransient(403, "You do not have permission to access glm-5.3") == false)
TestRunner:check("string code with transient body still matches",
    ModelAudit.isTransient("closed", "connection reset, please retry") == true)

--------------------------------------------------------------------------------
TestRunner:suite("Watch-list classification")

local wcurated = { ["glm-5.2"] = true }
TestRunner:check("uncurated + unlisted -> watching",
    ModelAudit.watchStatus("glm-5.3", wcurated, {}) == "watching")
TestRunner:check("appears in fetched list -> listed",
    ModelAudit.watchStatus("glm-5.3", wcurated, { ["glm-5.3"] = {} }) == "listed")
TestRunner:check("curated wins over listed -> curated (delete reminder)",
    ModelAudit.watchStatus("glm-5.2", wcurated, { ["glm-5.2"] = {} }) == "curated")
TestRunner:check("nil fetched tolerated (no-adapter providers)",
    ModelAudit.watchStatus("x", wcurated, nil) == "watching")
TestRunner:check("every WATCH entry names an UNCURATED id (else the reminder is stale)",
    (function()
        local ModelLists = require("koassistant.request.model_lists")
        for provider, entries in pairs(ModelAudit.WATCH) do
            local cset = {}
            for _i, id in ipairs(ModelLists[provider] or {}) do cset[id] = true end
            for id in pairs(entries) do
                if cset[id] then return false end
            end
        end
        return true
    end)())

--------------------------------------------------------------------------------
TestRunner:suite("Recheck drift comparison")

local function rlevel(obs, current)
    local level = ModelAudit.recheckCompare(obs, current)
    return level
end

TestRunner:check("consistent default-on reasoning + temp passthrough -> ok",
    rlevel({ served = true, default_reasoning = true, temp_ok = true },
        { profile = { axis = "effort", default_state = "on" }, temp_after_apply = 0.7 }) == "ok")
TestRunner:check("not served -> drift with reason", (function()
    local level, reasons = ModelAudit.recheckCompare({ served = nil, err = "model_not_found" }, {})
    return level == "drift" and reasons[1]:find("not served", 1, true) ~= nil
end)())
TestRunner:check("reasons by default but profile axis none -> drift",
    rlevel({ served = true, default_reasoning = true, temp_ok = true },
        { profile = { axis = "none" }, temp_after_apply = 0.7 }) == "drift")
TestRunner:check("always-on documented via axis none + default on -> ok (magistral/grok-build class)",
    rlevel({ served = true, default_reasoning = true, temp_ok = true },
        { profile = { axis = "none", default_state = "on" }, temp_after_apply = 0.7 }) == "ok")
TestRunner:check("reasons by default but profile default off -> drift",
    rlevel({ served = true, default_reasoning = true, temp_ok = true },
        { profile = { axis = "effort", default_state = "off" }, temp_after_apply = 0.7 }) == "drift")
TestRunner:check("no evidence with profile-on -> warn only (some wires don't report)",
    rlevel({ served = true, default_reasoning = false, temp_ok = true },
        { profile = { axis = "binary", default_state = "on" }, temp_after_apply = 0.7 }) == "warn")
TestRunner:check("temp rejected but constraints pass it through -> drift (field 400s)",
    rlevel({ served = true, default_reasoning = false, temp_ok = false },
        { profile = { axis = "none" }, temp_after_apply = 0.7 }) == "drift")
TestRunner:check("temp rejected while constraints strip it -> consistent ok",
    rlevel({ served = true, default_reasoning = true, temp_ok = false },
        { profile = { axis = "adaptive_effort", default_state = "on" }, temp_after_apply = nil }) == "ok")
TestRunner:check("temp rejected while constraints force 1.0 -> consistent ok (gpt-5.6 class)",
    rlevel({ served = true, default_reasoning = false, temp_ok = false },
        { profile = { axis = "effort", default_state = "off" }, temp_after_apply = 1.0 }) == "ok")
TestRunner:check("temp accepted while constraints strip it -> warn (over-strict, not harmful)",
    rlevel({ served = true, default_reasoning = false, temp_ok = true },
        { profile = { axis = "none" }, temp_after_apply = nil }) == "warn")
TestRunner:check("temp accepted, stripped after a vendor deprecation -> ok (Gemini 3 class)",
    rlevel({ served = true, default_reasoning = true, temp_ok = true },
        { profile = { axis = "effort", default_state = "on" }, temp_after_apply = 0.7,
          caps = { no_sampling_params = true }, sampling_deprecated = "deprecated" }) == "ok")
TestRunner:check("the Gemini 3 strip is marked deliberate in the resolution",
    ModelAudit.currentResolution("gemini", "gemini-3.8-flash").sampling_deprecated ~= nil
    and ModelAudit.currentResolution("gemini", "gemini-2.5-flash").sampling_deprecated == nil)
TestRunner:check("a refused key is the key's limitation, never drift, and its echo is redacted",
    (function()
        local level, reasons = ModelAudit.recheckCompare(
            { served = nil, err = "Incorrect API key provided: ab12cd*****9z8y." }, {})
        return level == "warn" and not reasons[1]:find("ab12cd", 1, true)
    end)())
TestRunner:check("a busy or failing server is inconclusive, never 'not served'",
    (function()
        local busy = ModelAudit.recheckCompare({ served = nil, code = 429,
            err = "The service may be temporarily overloaded, please try again later" }, {})
        local down = ModelAudit.recheckCompare({ served = nil, code = 503,
            err = "Service temporarily overloaded" }, {})
        local gone = ModelAudit.recheckCompare({ served = nil, code = 404,
            err = "model_not_found" }, {})
        local silent = ModelAudit.recheckCompare({ served = nil, err = "network: timeout" }, {})
        return busy == "warn" and down == "warn" and gone == "drift" and silent == "warn"
    end)())
TestRunner:check("only a 4xx is a refusal: 429, 5xx and no answer are inconclusive",
    ModelAudit.verdict(200) == true and ModelAudit.verdict(400) == false
    and ModelAudit.verdict(404) == false and ModelAudit.verdict(429) == nil
    and ModelAudit.verdict(503) == nil and ModelAudit.verdict(nil) == nil)
TestRunner:check("temp inconclusive (quota) -> warn, never drift",
    rlevel({ served = true, default_reasoning = false, temp_ok = nil },
        { profile = { axis = "none" }, temp_after_apply = 0.7 }) == "warn")
TestRunner:check("nil profile tolerated (unknown model)",
    rlevel({ served = true, default_reasoning = false, temp_ok = true },
        { temp_after_apply = 0.7 }) == "ok")
TestRunner:check("temp rejected under no_sampling_params cap -> consistent ok (opus-5/fable class)",
    rlevel({ served = true, default_reasoning = true, temp_ok = false },
        { profile = { axis = "adaptive_effort", default_state = "on" },
          temp_after_apply = 0.7, caps = { no_sampling_params = true } }) == "ok")
TestRunner:check("quota-blocked model -> warn not drift (free-key paid-only class)",
    rlevel({ served = nil, err = "You exceeded your current quota, please check your plan and billing details." },
        {}) == "warn")
TestRunner:check("permission-blocked model -> warn not drift (staged rollout class)",
    rlevel({ served = nil, err = "You do not have permission to access glm-5.3" }, {}) == "warn")
TestRunner:check("model_not_found stays drift",
    rlevel({ served = nil, err = "The model `gone-1` does not exist" }, {}) == "drift")
TestRunner:check("weak evidence on default-off profile -> warn (terra class)",
    rlevel({ served = true, default_reasoning = false, weak_evidence = 12, temp_ok = false },
        { profile = { axis = "effort", default_state = "off" }, temp_after_apply = 1.0 }) == "warn")

--------------------------------------------------------------------------------
TestRunner:suite("Recheck ceiling comparison (--ceilings leg)")

local rc_base = { profile = { axis = "none" }, temp_after_apply = 0.7 }
local function withCeil(rd, clamped)
    local c = { profile = rc_base.profile, temp_after_apply = 0.7,
                resolved_default = rd, clamped = clamped }
    return c
end
TestRunner:check("stated ceiling below our default -> drift (first request 400s)",
    rlevel({ served = true, default_reasoning = false, temp_ok = true, ceiling = 8192 },
        withCeil(32768, 65536)) == "drift")
TestRunner:check("ceiling between default and clamp -> warn (pins in the gap 400)",
    rlevel({ served = true, default_reasoning = false, temp_ok = true, ceiling = 40000 },
        withCeil(32768, 65536)) == "warn")
TestRunner:check("deliberate low clamp stays silent (grok-4 known-good floor class)",
    rlevel({ served = true, default_reasoning = false, temp_ok = true, ceiling = 131072 },
        withCeil(32768, 32768)) == "ok")
TestRunner:check("no stated ceiling (silent-clamp provider) -> no ceiling verdict",
    rlevel({ served = true, default_reasoning = false, temp_ok = true },
        withCeil(32768, 8192)) == "ok")

--------------------------------------------------------------------------------
TestRunner:suite("OpenRouter marketplace cross-ref (pricing/context enrichment)")

local or_map = {
    ["x-ai/grok-4.6"] = { pricing = { prompt = "0.000002", completion = "0.000006" },
                          context_length = 500000 },
    ["anthropic/claude-opus-4.8"] = { context_length = 200000 },
    ["mistralai/ministral-3b-2512"] = { pricing = { prompt = "0.0000001", completion = "0.0000001" } },
}
local slug1 = ModelAudit.openrouterLookup(or_map, "xai", "grok-4.6")
TestRunner:check("xai id maps through the x-ai prefix", slug1 == "x-ai/grok-4.6")
local slug2 = ModelAudit.openrouterLookup(or_map, "anthropic", "claude-opus-4-8")
TestRunner:check("dash/period fold matches (claude-opus-4-8 vs .4.8)",
    slug2 == "anthropic/claude-opus-4.8")
TestRunner:check("unmapped provider -> nil",
    ModelAudit.openrouterLookup(or_map, "groq", "llama-3.3-70b-versatile") == nil)
TestRunner:check("no match -> nil",
    ModelAudit.openrouterLookup(or_map, "xai", "grok-9000") == nil)
local _slug3, meta3 = ModelAudit.openrouterLookup(or_map, "xai", "grok-4.6")
local ann = ModelAudit.openrouterAnnotation(meta3)
TestRunner:check("annotation scales per-token strings to per-million + context",
    ann == "$2.00 in / $6.00 out per M tokens - ctx 500K")
TestRunner:check("annotation with context only",
    ModelAudit.openrouterAnnotation({ context_length = 200000 }) == "ctx 200K")
TestRunner:check("annotation nil-safe on empty meta",
    ModelAudit.openrouterAnnotation({}) == nil and ModelAudit.openrouterAnnotation(nil) == nil)

--------------------------------------------------------------------------------
TestRunner:suite("Responses-wire facts in draft stanzas")

local rfacts = {
    family = "openai", provider = "xai", model = "grok-4.6",
    efforts = {}, probes = {}, reachable = true,
    tools_ok = true, tool_choice_any_ok = true, tool_choice_none_ok = true,
    stream_ok = true, responses_ok = true, responses_web_ok = true,
    responses_stream_ok = true,
}
local rcurrent = ModelAudit.currentResolution("xai", "grok-4.6")
local rtext = table.concat(ModelAudit.draftStanzas(rfacts, rcurrent), "\n")
TestRunner:check("responses_web_search cap drafted when Responses web probe passes",
    rtext:find("responses_web_search", 1, true) ~= nil)
TestRunner:check("grok-4.6 responses cap already covered (grok-4 prefix)",
    rtext:find("responses_web_search", 1, true) ~= nil
    and rtext:find("NOTE: Responses wire REJECTED", 1, true) == nil)

local rfacts_new = {}
for k, v in pairs(rfacts) do rfacts_new[k] = v end
rfacts_new.model = "newmodel-9"
local rtext_new = table.concat(ModelAudit.draftStanzas(rfacts_new,
    ModelAudit.currentResolution("xai", "newmodel-9")), "\n")
TestRunner:check("uncovered id gets NEEDS CURATION on the responses cap",
    rtext_new:find("responses_web_search", 1, true) ~= nil
    and rtext_new:find("NEEDS CURATION", 1, true) ~= nil)

local rfacts_rej = {}
for k, v in pairs(rfacts) do rfacts_rej[k] = v end
rfacts_rej.responses_ok = false
rfacts_rej.responses_web_ok = nil
rfacts_rej.responses_stream_ok = nil
local rtext_rej = table.concat(ModelAudit.draftStanzas(rfacts_rej, rcurrent), "\n")
TestRunner:check("Responses rejection drafts the cannot-route note",
    rtext_rej:find("Responses wire REJECTED", 1, true) ~= nil)

--------------------------------------------------------------------------------
TestRunner:suite("Undated lists, reviewed catalogs, never-listed ids (2026-09-28)")

TestRunner:check("one shared created value = undated (Perplexity 0, NVIDIA 1993)",
    ModelAudit.undatedList({ a = { created = 0 }, b = { created = 0 }, c = { created = 0 } }))
TestRunner:check("real release dates = dated",
    not ModelAudit.undatedList({ a = { created = 100 }, b = { created = 200 } }))
TestRunner:check("a single dated entry proves nothing",
    not ModelAudit.undatedList({ a = { created = 100 }, b = {} }))
TestRunner:check("no timestamps at all = not undated (the no-`now` rule already applies)",
    not ModelAudit.undatedList({ a = {}, b = {} }))

local saved_reviewed = ModelAudit.REVIEWED.probe_host
ModelAudit.REVIEWED.probe_host = { date = "2026-09-28", ids = { "old-model" } }
local rdiff = ModelAudit.diffLists("probe_host", { "cur" },
    { cur = {}, ["old-model"] = {}, ["brand-new"] = {} }, nil)
ModelAudit.REVIEWED.probe_host = saved_reviewed
TestRunner:check("reviewed id leaves the new bucket",
    #rdiff.reviewed == 1 and rdiff.reviewed[1] == "old-model")
TestRunner:check("unreviewed id still prints as new",
    #rdiff.new == 1 and rdiff.new[1] == "brand-new")

local udiff = ModelAudit.diffLists("perplexity", { "fast", "perplexity/sonar", "perplexity/gone" },
    { ["perplexity/sonar"] = {} }, nil,
    { unlisted = function(id) return not id:find("/", 1, true) end })
TestRunner:check("never-listed preset is not reported removed",
    #udiff.removed == 1 and udiff.removed[1] == "perplexity/gone")

local together = ModelAudit.parseTogetherList({
    { id = "org/chat-model", type = "chat" },
    { id = "org/embed-model", type = "embedding" },
    { id = "org/base-model", type = "language" },
})
TestRunner:check("Together: bare array parsed, chat entries only",
    together and together["org/chat-model"] ~= nil and together["org/embed-model"] == nil
    and together["org/base-model"] == nil)
TestRunner:check("Together: an object body is rejected",
    ModelAudit.parseTogetherList({ data = {} }) == nil)
local cohere = ModelAudit.parseCohereList({ models = { { name = "command-x" }, { id = "no-name" } } })
TestRunner:check("Cohere: models keyed by name",
    cohere and cohere["command-x"] ~= nil and cohere["no-name"] == nil)

TestRunner:check("qwen speech/realtime/vision-language ids are noise",
    ModelAudit.isNoise("qwen", "qwen3-tts-flash") ~= nil
    and ModelAudit.isNoise("qwen", "qwen3.5-omni-plus-realtime") ~= nil
    and ModelAudit.isNoise("qwen", "qwen3-vl-plus") ~= nil)
TestRunner:check("qwen chat and coder ids are not noise (coder is curated)",
    ModelAudit.isNoise("qwen", "qwen3.8-flash") == nil
    and ModelAudit.isNoise("qwen", "qwen3-coder-plus") == nil)
TestRunner:check("together LoRA and base weights are noise",
    ModelAudit.isNoise("together", "Qwen/Qwen3.5-2B-Lora") ~= nil
    and ModelAudit.isNoise("together", "Qwen/Qwen3-8B-Base") ~= nil
    and ModelAudit.isNoise("together", "zai-org/GLM-5.3") == nil)

TestRunner:check("request-id digits are never a ceiling; the stated range wins",
    ModelAudit.parseCeiling("Invalid max_tokens value, the valid range of max_tokens is [1, 393216] "
        .. "(request_id: fe922218-5da4-4ae2-a51b-1605698c5c50)", 10000000) == 393216)
TestRunner:check("a bare request id alone yields no ceiling",
    ModelAudit.parseCeiling("Bad request (request_id: 12345678-1605698)", 10000000) == nil)
TestRunner:check("a validation 400 inviting a retry is not transient",
    not ModelAudit.isTransient(400, "Thinking level MINIMAL is not supported. Please retry with other thinking levels"))
TestRunner:check("429 and 5xx stay transient",
    ModelAudit.isTransient(429, "") and ModelAudit.isTransient(503, "") and ModelAudit.isTransient(nil, ""))
TestRunner:check("openai voice model is noise", ModelAudit.isNoise("openai", "gpt-live-1") ~= nil)

--------------------------------------------------------------------------------
TestRunner:suite("recheck: key limitations and skipped temperature")

TestRunner:check("new-account lockout is a key limitation, not drift",
    rlevel({ served = nil, err = "This model models/gemini-2.5-flash is no longer available to new users." },
        {}) == "warn")
TestRunner:check("lapsed subscription is a key limitation",
    rlevel({ served = nil, err = "An active OpenCode Go subscription is required to use Go models." },
        {}) == "warn")
TestRunner:check("spent credits are a key limitation",
    rlevel({ served = nil, err = "Credit limit exceeded, please add credits" }, {}) == "warn")
TestRunner:check("a skipped temperature leg (preset) is not 'inconclusive'",
    rlevel({ served = true, temp_skipped = true }, { temp_after_apply = 0.7, caps = {} }) == "ok")

--------------------------------------------------------------------------------
TestRunner:suite("Perplexity Agent API facts")

local agent_ok = {
    output = {
        { type = "search_results", results = { { url = "https://example.org" } } },
        { type = "message", content = { { type = "output_text", text = "Argentina won [1]." } } },
    },
    usage = { output_tokens_details = { reasoning_tokens = 120 } },
}
local searched, cited = ModelAudit.agentSearchFacts(agent_ok)
TestRunner:check("search_results item + [n] marker detected", searched and cited)
local _s2, cited2 = ModelAudit.agentSearchFacts({ output = {
    { type = "message", content = { { type = "output_text", text = "Argentina [web:2]." } } } } })
TestRunner:check("[web:n] marker counts as a citation", cited2)
TestRunner:check("reasoning tokens are evidence",
    ModelAudit.agentReasoningEvidence(agent_ok) == "reasoning_tokens=120")
TestRunner:check("a reasoning output item is evidence",
    ModelAudit.agentReasoningEvidence({ output = { { type = "reasoning" } } }) ~= nil)
TestRunner:check("plain answer: no evidence",
    ModelAudit.agentReasoningEvidence({ output = {}, usage = {} }) == nil)

local pfacts = { family = "perplexity", provider = "perplexity", model = "newvendor/model-1",
    efforts = {}, probes = {}, reachable = true, searched = true, cited = true,
    isolated = { "reasoning_mandatory" }, temp_ok = false, ceiling = 65536 }
local ptext = table.concat(ModelAudit.draftStanzas(pfacts,
    ModelAudit.currentResolution("perplexity", "newvendor/model-1")), "\n")
TestRunner:check("draft names both exception lists the probe implies",
    ptext:find('reasoning_mandatory%s+%+= "newvendor/model%-1"') ~= nil
    and ptext:find('no_sampling_params%s+%+= "newvendor/model%-1"') ~= nil)
TestRunner:check("draft carries the probed ceiling", ptext:find("65536", 1, true) ~= nil)
local covered = table.concat(ModelAudit.draftStanzas(
    { family = "perplexity", provider = "perplexity", model = "openai/gpt-6-astra",
      efforts = {}, probes = {}, reachable = true, searched = true, cited = true,
      isolated = { "no_sampling_params", "reasoning_mandatory" } },
    ModelAudit.currentResolution("perplexity", "openai/gpt-6-astra")), "\n")
TestRunner:check("already-listed model reads as covered",
    covered:find("NEEDS CURATION", 1, true) == nil and covered:find("already covered", 1, true) ~= nil)
TestRunner:check("preset drafts nothing",
    table.concat(ModelAudit.draftStanzas({ family = "perplexity", provider = "perplexity",
        model = "fast", is_preset = true, efforts = {}, probes = {} },
        ModelAudit.currentResolution("perplexity", "fast")), "\n"):find("nothing to curate", 1, true) ~= nil)

--------------------------------------------------------------------------------
TestRunner:suite("Inherited off shapes and the named lowest setting (2026-09-29)")

local SONNET55_DISABLE_ERR = '"thinking.type.disabled" is not supported for this model. Use '
    .. '"thinking.type.between_tools" for the lowest thinking setting, or "thinking.type.adaptive" '
    .. 'and "output_config.effort" to control thinking behavior.'
TestRunner:check("lowest setting parsed from the refusal",
    ModelAudit.lowestThinkingType(SONNET55_DISABLE_ERR) == "between_tools")
TestRunner:check("a refusal naming no lowest setting -> nil",
    ModelAudit.lowestThinkingType('"thinking.type.disabled" is not supported for this model. Use '
        .. '"thinking.type.adaptive" and "output_config.effort" to control thinking behavior.') == nil
    and ModelAudit.lowestThinkingType(nil) == nil)

TestRunner:check("disabled refused -> Minimal flagged",
    ModelAudit.minimalRefused({ thinking = { type = "disabled" } }, { disable_ok = false }) ~= nil)
TestRunner:check("the named lowest setting accepted -> not flagged",
    ModelAudit.minimalRefused({ thinking = { type = "between_tools" } },
        { lowest_type = "between_tools", lowest_ok = true }) == nil)
TestRunner:check("OpenRouter enabled=false refused -> flagged",
    ModelAudit.minimalRefused({ openrouter_reasoning = { enabled = false } }, { disable_ok = false }) ~= nil)
TestRunner:check("a translated enabled=false (a2agent) is not judged",
    ModelAudit.minimalRefused({ a2agent_reasoning = { enabled = false } }, { disable_ok = false }) == nil)
TestRunner:check("effort none refused -> flagged",
    ModelAudit.minimalRefused({ xai_reasoning = { effort = "none" } }, { efforts = { none = false } }) ~= nil)
TestRunner:check("adaptive low accepted -> not flagged",
    ModelAudit.minimalRefused({ thinking = { type = "adaptive" }, output_config = { effort = "low" } },
        { efforts = { low = true } }) == nil)
TestRunner:check("not probed -> not flagged",
    ModelAudit.minimalRefused({ thinking = { type = "disabled" } }, {}) == nil)

-- A model read through a row that says disable is accepted, that refuses disabled
-- and names between_tools: the sonnet-5-5 case of 2026-09-29 (it had read the row
-- of claude-sonnet-5), read right. A new Claude id no longer reads an older row
-- (B953, below), so the row's own id stands for whatever resolves through it:
-- a dated snapshot, or a model whose provider changed what it takes.
local lfacts = {
    family = "anthropic", provider = "anthropic", model = "claude-sonnet-5",
    reachable = true, default_reasoning = true, temp_ok = false,
    disable_ok = false, disable_err = SONNET55_DISABLE_ERR,
    lowest_type = "between_tools", lowest_ok = true,
    adaptive_ok = true, budget_ok = false,
    ladder = { "low", "medium", "high", "xhigh", "max" },
    efforts = { low = true, medium = true, high = true, xhigh = true, max = true },
    tools_ok = true, probes = {},
}
local ltext = table.concat(ModelAudit.draftStanzas(lfacts,
    ModelAudit.currentResolution("anthropic", "claude-sonnet-5")), "\n")
TestRunner:check("inherited disable named in a NOTE",
    ltext:find('NOTE: Minimal sends thinking type "disabled"', 1, true) ~= nil)
TestRunner:check("profile flagged although axis and default state match the sibling",
    (ltext:match("[^\n]*reasoning_profiles%.anthropic[^\n]*") or ""):find("NEEDS CURATION", 1, true) ~= nil)
TestRunner:check("drafted off is the named lowest setting",
    ltext:find('off_option = "between_tools"', 1, true) ~= nil
    and ltext:find("can_disable = true", 1, true) ~= nil
    and ltext:find('minimal = { state = "off" }', 1, true) ~= nil)
TestRunner:check("a listed model's covered capability reads as covered",
    (ltext:match('[^\n]*adaptive_thinking%s+%+= "claude%-sonnet%-5"[^\n]*') or ""):find("already covered", 1, true) ~= nil
    and ltext:find("does not list this model", 1, true) == nil)

-- A Claude the plugin does not list (B953): today it runs on its family's
-- unlisted entry, the safe set, so nothing is refused and every capability
-- resolves as the probe found it. "Already covered" would read as "nothing to
-- add", and a row added alone would take the model off the entry and leave the
-- lists behind: the draft says so and marks every stanza.
local ufacts = {
    family = "anthropic", provider = "anthropic", model = "claude-sonnet-5-9",
    reachable = true, default_reasoning = true, temp_ok = false,
    disable_ok = false, disable_err = SONNET55_DISABLE_ERR,
    lowest_type = "between_tools", lowest_ok = true,
    adaptive_ok = true, budget_ok = false,
    ladder = { "low", "medium", "high", "xhigh", "max" },
    efforts = { low = true, medium = true, high = true, xhigh = true, max = true },
    tools_ok = true, auto_tool_calls = true, tool_replay_ok = true, probes = {},
}
local ucurrent = ModelAudit.currentResolution("anthropic", "claude-sonnet-5-9")
local utext = table.concat(ModelAudit.draftStanzas(ufacts, ucurrent), "\n")
TestRunner:check("an unlisted model's resolution says so", ucurrent.unlisted == true
    and ModelAudit.currentResolution("anthropic", "claude-sonnet-5").unlisted == false)
TestRunner:check("the draft says the model is not listed and that the stanzas go in together",
    utext:find("does not list this model", 1, true) ~= nil
    and utext:find("apply every stanza below together", 1, true) ~= nil)
TestRunner:check("Minimal is not refused today, so no refusal is named",
    utext:find("NOTE: Minimal sends", 1, true) == nil)
TestRunner:check("its profile stanza needs curation all the same",
    (utext:match("[^\n]*reasoning_profiles%.anthropic[^\n]*") or ""):find("NEEDS CURATION", 1, true) ~= nil)
local function ustanza(cap)
    return utext:match("[^\n]*" .. cap .. '%s+%+= "claude%-sonnet%-5%-9"[^\n]*') or ""
end
TestRunner:check("and so does every capability the entry gives it",
    ustanza("adaptive_thinking"):find("NEEDS CURATION", 1, true) ~= nil
    and ustanza("no_sampling_params"):find("NEEDS CURATION", 1, true) ~= nil
    and ustanza("no_forced_tool_choice"):find("NEEDS CURATION", 1, true) ~= nil)
TestRunner:check("tools come from the list's family entry and stay covered",
    ustanza("tools"):find("already covered", 1, true) ~= nil)
TestRunner:check("the drafted row is the model's own, not the safe set",
    utext:find('off_option = "between_tools"', 1, true) ~= nil
    and utext:find("can_disable = true", 1, true) ~= nil)

--------------------------------------------------------------------------------
TestRunner:suite("OpenRouter output caps and the recheck's Minimal request (2026-09-29)")

TestRunner:check("OpenRouter's oversized-max_tokens answer is a context refusal",
    ModelAudit.isContextRefusal("This endpoint's maximum context length is 1000000 tokens. However, "
        .. "you requested about 10000005 tokens (5 of text input, 10000000 in the output)."))
TestRunner:check("an output-cap refusal is not",
    not ModelAudit.isContextRefusal("max_tokens: 10000000 > 128000, which is the maximum allowed "
        .. "number of output tokens for claude-sonnet-5-5"))
TestRunner:check("largest published endpoint cap wins (OpenRouter answers above a small one)",
    ModelAudit.endpointsCeiling({ { max_completion_tokens = 4096 }, { max_completion_tokens = 131072 },
        { max_completion_tokens = false }, {} }) == 131072)
TestRunner:check("no published cap -> nil",
    ModelAudit.endpointsCeiling({ {}, { max_completion_tokens = 0 } }) == nil
    and ModelAudit.endpointsCeiling(nil) == nil)

local function minimalBody(provider, model)
    local built = ModelAudit.minimalBuilt(provider, model, "test-key")
    return built and built.body
end
TestRunner:check("Sonnet 5.5's Minimal request carries between_tools (real handler)",
    (minimalBody("anthropic", "claude-sonnet-5-5") or {}).thinking
    and minimalBody("anthropic", "claude-sonnet-5-5").thinking.type == "between_tools")
TestRunner:check("Sonnet 5 keeps disabled",
    ((minimalBody("anthropic", "claude-sonnet-5") or {}).thinking or {}).type == "disabled")
TestRunner:check("OpenRouter Sonnet 5.5: the lowest effort",
    ((minimalBody("openrouter", "anthropic/claude-sonnet-5.5") or {}).reasoning or {}).effort == "low")
TestRunner:check("GPT-6 Sol: effort none on the OpenAI wire",
    (minimalBody("openai", "gpt-6-sol") or {}).reasoning_effort == "none")
TestRunner:check("nothing to send -> no request (Fable 5.1 off, gpt-5.4 off by default; 5.6 reasons by default since 2026-11-06)",
    ModelAudit.minimalBuilt("anthropic", "claude-fable-5-1", "k") == nil
    and ModelAudit.minimalBuilt("openai", "gpt-5.4", "k") == nil
    and (minimalBody("openai", "gpt-5.6-terra") or {}).reasoning_effort == "none")

local mcur = { profile = { axis = "effort", default_state = "on" }, temp_after_apply = 0.7 }
TestRunner:check("a refused Minimal request is drift",
    ModelAudit.recheckCompare({ served = true, default_reasoning = true, temp_ok = true,
        minimal = { code = 400, err = "Reasoning is mandatory" } }, mcur) == "drift")
TestRunner:check("an accepted one changes nothing",
    ModelAudit.recheckCompare({ served = true, default_reasoning = true, temp_ok = true,
        minimal = { code = 200 } }, mcur) == "ok")
TestRunner:check("a rate-limited one only warns",
    ModelAudit.recheckCompare({ served = true, default_reasoning = true, temp_ok = true,
        minimal = { code = 429 } }, mcur) == "warn")

TestRunner:suite("action pins (B355): the largest pin, and a refusal must parse")
TestRunner:check("the largest pin is the X-Ray's",
    ModelAudit.largestActionPin() == 65536)
TestRunner:check("accepted", ModelAudit.pinVerdict(200) == "ok")
local cohere = "too many tokens: max tokens must be less than or equal to 64000, the maximum output length for this model - received 65536."
local v, parsed = ModelAudit.pinVerdict(400, cohere)
TestRunner:check("Cohere's wording now heals, and states its cap",
    v == "heals" and parsed.kind == "output_cap" and parsed.cap == 64000)
TestRunner:check("an output-length refusal the resend cannot read is drift",
    ModelAudit.pinVerdict(400, "too many tokens: the maximum output length for this model is lower") == "drift")
TestRunner:check("a gone model is stale",
    ModelAudit.pinVerdict(404, "The model `x` does not exist") == "stale"
        and ModelAudit.pinVerdict(400, "model has been decommissioned") == "stale")
TestRunner:check("the account's refusals are inconclusive",
    ModelAudit.pinVerdict(401, "invalid key") == "inconclusive"
        and ModelAudit.pinVerdict(402, "credits") == "inconclusive"
        and ModelAudit.pinVerdict(403, "error code: 1010") == "inconclusive"
        and ModelAudit.pinVerdict(429, "slow down") == "inconclusive"
        and ModelAudit.pinVerdict(nil, "network: timeout") == "inconclusive")
TestRunner:check("anything else is shown as is",
    ModelAudit.pinVerdict(500, "internal error") == "error")

TestRunner:suite("plan limits, the spend tally, --keys, ceiling drafts, mirrors (2026-09-30)")
TestRunner:check("a refused key or an empty account is never retried, whatever the wording",
    ModelAudit.isTransient(402, "Credit limit exceeded ... please wait up to 5 minutes and try again") == false
        and ModelAudit.isTransient(401, "unauthorized, please retry") == false)
TestRunner:check("a zero allowance is the key's plan",
    ModelAudit.planLimitHeader({ ["x-ratelimit-limit-req-minute"] = "0",
        ["x-ratelimit-remaining-req-minute"] = "0" }) == "x-ratelimit-limit-req-minute")
TestRunner:check("a real allowance, or no headers, is not",
    ModelAudit.planLimitHeader({ ["x-ratelimit-limit-req-minute"] = "60" }) == nil
        and ModelAudit.planLimitHeader(nil) == nil)
TestRunner:check("the recheck grades a plan limit as the key's, not drift",
    ModelAudit.recheckCompare({ served = false, err = "Rate limit exceeded",
        plan_limit = "x-ratelimit-limit-req-minute" }, mcur) == "warn"
    and ModelAudit.recheckCompare({ served = false, err = "Rate limit exceeded" }, mcur) == "drift")

local function usage(decoded, raw) return table.concat({ ModelAudit.usageOf(decoded, raw) }, ",") end
TestRunner:check("usage: chat completions",
    usage({ usage = { prompt_tokens = 10, completion_tokens = 5, total_tokens = 15 } }) == "10,5")
TestRunner:check("usage: reasoning counted outside completion_tokens (xAI) is output",
    usage({ usage = { prompt_tokens = 32, completion_tokens = 9, total_tokens = 135 } }) == "32,103")
TestRunner:check("usage: Anthropic cache reads and writes are input",
    usage({ usage = { input_tokens = 5, cache_creation_input_tokens = 100,
        cache_read_input_tokens = 50, output_tokens = 7 } }) == "155,7")
TestRunner:check("usage: Gemini thoughts are output",
    usage({ usageMetadata = { promptTokenCount = 8, candidatesTokenCount = 2, thoughtsTokenCount = 40 } }) == "8,42")
TestRunner:check("usage: Cohere bills billed_units",
    usage({ usage = { billed_units = { input_tokens = 4, output_tokens = 3 },
        tokens = { input_tokens = 90, output_tokens = 3 } } }) == "4,3")
TestRunner:check("usage: Amazon Bedrock's own spelling",
    usage({ usage = { inputTokens = 200, outputTokens = 12, totalTokens = 212 } }) == "200,12")
TestRunner:check("a refusal that ends in 'try again' is a verdict, never sent again",
    ModelAudit.isTransient(400, "This model doesn't support the image field. Remove image and try again.") == false)
TestRunner:check("usage: a stream keeps the largest value each field reaches",
    usage(nil, table.concat({
        "event: message_start",
        'data: {"type":"message_start","message":{"usage":{"input_tokens":12,"output_tokens":1}}}',
        'data: {"type":"content_block_delta","delta":{"text":"a { brace"}}',
        'data: {"type":"message_delta","usage":{"output_tokens":30}}',
    }, "\n")) == "12,30")
TestRunner:check("usage: a Responses stream's completed event",
    usage(nil, 'data: {"type":"response.completed","response":{"usage":{"input_tokens":20,"output_tokens":6}}}') == "20,6")
TestRunner:check("usage: none reported",
    usage({ error = { message = "x" } }, "{}") == "0,0")

local cat = {
    ["anthropic/claude-sonnet-5.5"] = { pricing = { prompt = "0.000003", completion = "0.000015" } },
    ["z-ai/glm-5.3"] = { pricing = { prompt = "0.000001", completion = "0.000004" } },
    ["openai/gpt-6.1-sol"] = { pricing = { prompt = "0.000002", completion = "0.00001" } },
    ["openai/gpt-6.1-sol:batch"] = { pricing = { prompt = "0.000001", completion = "0.000005" } },
    ["perplexity/sonar"] = { pricing = { prompt = "-1", completion = "-1" } },
}
TestRunner:check("price: the vendor spelling (5-5 = 5.5)",
    select(1, ModelAudit.priceFor(cat, "anthropic", "claude-sonnet-5-5")) == 0.000003)
TestRunner:check("price: the id itself on a gateway",
    select(2, ModelAudit.priceFor(cat, "perplexity", "openai/gpt-6.1-sol")) == 0.00001)
TestRunner:check("price: a host's own spelling by its last segment (Fireworks 5p3)",
    select(1, ModelAudit.priceFor(cat, "fireworks", "accounts/fireworks/models/glm-5p3")) == 0.000001)
TestRunner:check("price: a rolling name is its newest dated model, or the catalog's own rolling one", (function()
    local rolling = {
        ["mistralai/mistral-small-2501"] = { created = 100, pricing = { prompt = "0.000009", completion = "0.000009" } },
        ["mistralai/mistral-small-2603"] = { created = 200, pricing = { prompt = "0.0000001", completion = "0.0000003" } },
        ["mistralai/mistral-small-creative"] = { created = 300, pricing = { prompt = "0.000009", completion = "0.000009" } },
        ["mistralai/ministral-8b-2512"] = { created = 100, pricing = { prompt = "0.000009", completion = "0.000009" } },
        ["mistralai/ministral-8b-latest"] = { created = 50, pricing = { prompt = "0.0000002", completion = "0.0000002" } },
    }
    return select(1, ModelAudit.priceFor(rolling, "mistral", "mistral-small-latest")) == 0.0000001
        and select(1, ModelAudit.priceFor(rolling, "mistral", "ministral-8b-latest")) == 0.0000002
end)())
TestRunner:check("price: variable pricing, or no match, is unpriced",
    ModelAudit.priceFor(cat, "perplexity", "perplexity/sonar") == nil
        and ModelAudit.priceFor(cat, "kimi", "kimi-k3") == nil)

local tally = {}
ModelAudit.tallyAdd(tally, "openai", "gpt-6.1-sol", 1000, 500)
ModelAudit.tallyAdd(tally, "openai", "gpt-6.1-sol", 0, 0)
ModelAudit.tallyAdd(tally, "kimi", "kimi-k3", 100, 100)
local rows, total, unpriced = ModelAudit.spendRows(tally, cat)
TestRunner:check("spend: one row per provider, sorted, with requests and tokens",
    #rows == 2 and rows[1].provider == "kimi" and rows[2].requests == 2 and rows[2].input == 1000)
TestRunner:check("spend: the cost at list prices, unpriced models counted",
    math.abs(rows[2].cost - (1000 * 0.000002 + 500 * 0.00001)) < 1e-12 and rows[1].cost == nil
        and math.abs(total - rows[2].cost) < 1e-12 and unpriced == 1)

for _idx, case in ipairs({
    { 200, nil, nil, "ok" },
    { 401, "Incorrect API key provided", nil, "key" },
    { 400, "API key not valid. Please pass a valid API key.", nil, "key" },
    { 402, "Credit limit exceeded", nil, "credits" },
    { 429, "You exceeded your current quota, please check your plan and billing details", nil, "credits" },
    { 403, "An active OpenCode Go subscription is required to use Go models.", nil, "plan" },
    { 429, "Rate limit exceeded", "x-ratelimit-limit-req-minute", "plan" },
    { 429, "Rate limit exceeded", nil, "rate" },
    { 404, "The model `x` does not exist", nil, "model" },
    { 400, "model not found: foo", nil, "model" },
    { 500, "internal error", nil, "error" },
}) do
    TestRunner:check("key verdict " .. case[4] .. ": " .. tostring(case[2] or case[1]),
        ModelAudit.keyVerdict(case[1], case[2], case[3]) == case[4])
end
TestRunner:check("the default model is the first listed",
    ModelAudit.defaultModel("openai") == "gpt-6.1-terra"
        and ModelAudit.defaultModel("together") == "deepseek-ai/DeepSeek-V4.1-Flash-1017")
TestRunner:check("a masked key echoed in an error is redacted",
    not ModelAudit.redact("Incorrect API key provided: 1a2b****9f8e."):find("1a2b", 1, true))
TestRunner:check("an sk- key and a long id are redacted",
    ModelAudit.redact("key sk-ant-api03-abcDEF123 id 0123456789abcdef0123456789abcdef") == "key <key> id <id>")

TestRunner:check("ceiling draft: a stated ceiling",
    ModelAudit.ceilingDraft("m", { ceiling = 131072 }, false) == '["m"] = 131072,   -- stated in the refusal')
TestRunner:check("ceiling draft: OpenRouter's catalog cap",
    (ModelAudit.ceilingDraft("a/b", { catalog_ceiling = 128000 }, false) or ""):find("128000", 1, true) ~= nil)
TestRunner:check("ceiling draft: an accepted oversized ask notes the silent clamp",
    (ModelAudit.ceilingDraft("m", { ceiling_accepted = true }, false) or ""):find("clamps silently", 1, true) ~= nil)
TestRunner:check("ceiling draft: none when a ceiling is on record, or nothing was seen",
    ModelAudit.ceilingDraft("m", { ceiling = 1 }, true) == nil and ModelAudit.ceilingDraft("m", {}, false) == nil)

local gw = {
    openrouter = { ["openai/gpt-6.1-sol"] = {}, ["openai/gpt-6.1-sol:batch"] = {}, ["openai/gpt-6-sol"] = {} },
    perplexity = { ["openai/gpt-6.1-sol"] = {}, ["perplexity/glm-5.4"] = {} },
    requesty = { ["openai/gpt-6.1-sol"] = {}, ["deepinfra/gpt-6.1-sol"] = {}, ["zai/glm-5.4"] = {} },
    a2agent = { ["glm-5.4"] = {} },
}
TestRunner:check("mirrors: a vendor's NEW id under its own spelling, variants and host copies skipped",
    table.concat(ModelAudit.mirrorsOf("openai", "gpt-6.1-sol", gw, { openrouter = { "openai/gpt-6-sol" } }), "|")
        == "openrouter openai/gpt-6.1-sol|perplexity openai/gpt-6.1-sol|requesty openai/gpt-6.1-sol")
TestRunner:check("mirrors: a bare id, a gateway's own prefix and Requesty's vendor spelling count",
    table.concat(ModelAudit.mirrorsOf("zai", "glm-5.4", gw, {}), "|")
        == "a2agent glm-5.4|perplexity perplexity/glm-5.4|requesty zai/glm-5.4")
TestRunner:check("mirrors: one already curated is not listed",
    #ModelAudit.mirrorsOf("openai", "gpt-6.1-sol", gw, { openrouter = { "openai/gpt-6.1-sol" },
        perplexity = { "openai/gpt-6.1-sol" }, requesty = { "openai/gpt-6.1-sol" } }) == 0)
TestRunner:check("mirrors: only the vendors' own providers are checked",
    ModelAudit.VENDOR_SET.openai and ModelAudit.VENDOR_SET.qwen and not ModelAudit.VENDOR_SET.fireworks
        and not ModelAudit.VENDOR_SET.together)

local now = os.time({ year = 2026, month = 9, day = 30, hour = 12 })
local rel = ModelAudit.vendorReleases({
    ["openai/gpt-6.1-sol"] = { created = now - 86400 },
    ["openai/gpt-6.1-sol-pro"] = { created = now - 86400 },          -- noise for openai (-pro)
    ["openai/gpt-6.1-sol:batch"] = { created = now - 86400 },        -- a variant
    ["anthropic/claude-sonnet-5.5"] = { created = now - 2 * 86400 },  -- curated directly as 5-5
    ["google/gemini-3.9-flash"] = { created = now - 3 * 86400 },
    ["mistralai/mistral-old"] = { created = now - 90 * 86400 },       -- too old
    ["somevendor/new-model"] = { created = now - 86400 },             -- a vendor we do not curate
    ["qwen/qwen3.8-max-0902"] = { created = now - 86400 },           -- a dated snapshot of a curated id
}, { openai = { "gpt-6-sol" }, anthropic = { "claude-sonnet-5-5" }, qwen = { "qwen3.8-max" } }, now, 30)
TestRunner:check("vendor releases: recent, on no list, noise, variants and snapshots skipped, newest first",
    #rel == 2 and rel[1].id == "openai/gpt-6.1-sol" and rel[2].id == "google/gemini-3.9-flash")

TestRunner:suite("Image lists (--images, docs/image_round_plan.md S1)")

local oa = ModelAudit.imageIdsFrom("openai", { data = {
    { id = "gpt-image-2.5-flare" }, { id = "gpt-image-2-2026-04-21" }, { id = "chatgpt-image-latest" },
    { id = "dall-e-3" }, { id = "gpt-6-sol" } } })
TestRunner:check("image ids, OpenAI: the image families only",
    oa["gpt-image-2.5-flare"] and oa["chatgpt-image-latest"] and oa["dall-e-3"] and not oa["gpt-6-sol"])
local gm = ModelAudit.imageIdsFrom("gemini", { models = {
    { name = "models/gemini-nano-banana-2.1" }, { name = "models/gemini-3.1-flash-lite-image" },
    { name = "models/gemini-3.8-flash" } } })
TestRunner:check("image ids, Gemini: \"banana\" counts (gemini-nano-banana-2.1 has no \"image\")",
    gm["gemini-nano-banana-2.1"] and gm["gemini-3.1-flash-lite-image"] and not gm["gemini-3.8-flash"])
local xs, xa = ModelAudit.imageIdsFrom("xai", { models = {
    { id = "grok-imagine-image", aliases = { "grok-imagine-image-2026-03-02" } } } })
TestRunner:check("image ids, xAI: aliases map to their model",
    xs["grok-imagine-image"] and xa["grok-imagine-image-2026-03-02"] == "grok-imagine-image")

local d = ModelAudit.diffImageLists(
    { "gpt-image-2.5-flare", "gpt-image-gone" },
    { ["old-image"] = "gpt-image-2.5-flare" },
    { ["gpt-image-1"] = "left the picker" },
    { ["gpt-image-2.5-flare"] = true, ["gpt-image-2.5-flare-2026-09-08"] = true, ["gpt-image-1"] = true,
      ["old-image"] = true, ["gpt-image-3"] = true }, {})
TestRunner:check("image diff: a listed id the provider dropped",
    #d.missing == 1 and d.missing[1] == "gpt-image-gone")
TestRunner:check("image diff: new ids, a dated snapshot of a listed one is not new",
    #d.new == 1 and d.new[1] == "gpt-image-3")
TestRunner:check("image diff: retired and skipped ids still listed are reported apart",
    d.retired_listed[1] == "old-image" and d.skipped[1] == "gpt-image-1")

-- OpenRouter's catalog: the arrivals of the last 30 days are named (B497)
local inow = os.time({ year = 2026, month = 10, day = 16, hour = 12 })
local recent = ModelAudit.recentImageModels({ data = {
    { id = "black-forest-labs/flux-3-image-klein", created = inow - 86400 },
    { id = "black-forest-labs/flux-3-image", created = inow - 15 * 86400 },   -- listed
    { id = "somevendor/new-image", created = inow - 3 * 86400 },
    { id = "somevendor/old-image", created = inow - 90 * 86400 },              -- too old
    { id = "somevendor/undated" },
} }, { "black-forest-labs/flux-3-image" }, inow, 30)
TestRunner:check("recent image models: unlisted arrivals within 30 days, newest first",
    #recent == 2 and recent[1].id == "black-forest-labs/flux-3-image-klein"
        and recent[2].id == "somevendor/new-image")
TestRunner:check("recent image models: nothing from an answer that is not a catalog",
    #ModelAudit.recentImageModels(nil, {}, inow, 30) == 0)

-- Replicate: what the Content Filter setting sends a listed model, against
-- the model's own page (B879). The pages are cut down to the fields read.
local function replicatePage(properties, schemas)
    schemas = schemas or {}
    schemas.Input = { properties = properties }
    return { latest_version = { openapi_schema = { components = { schemas = schemas } } } }
end
local tolerance = replicatePage({
    prompt = { type = "string", description = "Text prompt" },
    safety_tolerance = { type = "integer", minimum = 1, maximum = 5, default = 2,
        description = "Safety tolerance, 1 is most strict and 5 is most permissive" } })
TestRunner:check("filter drift: a tolerance at the top of its range is in step",
    #ModelAudit.replicateFilterDrift({ loosest = { safety_tolerance = 5 } }, tolerance) == 0)
local low = ModelAudit.replicateFilterDrift({ loosest = { safety_tolerance = 4 } }, tolerance)
TestRunner:check("filter drift: a tolerance below the top is named with both values",
    #low == 1 and low[1] == "loosest.safety_tolerance: the plugin sends 4, the top of the range is 5")
local unset = ModelAudit.replicateFilterDrift({}, tolerance)
TestRunner:check("filter drift: a filter input the entry does not set is named",
    #unset == 1 and unset[1] == "safety_tolerance: a filter input the entry's loosest does not set")
local checker = replicatePage({
    disable_safety_checker = { type = "boolean", default = false,
        description = "Disable safety checker for generated images." } })
TestRunner:check("filter drift: a checker turned off is in step, by its name alone",
    #ModelAudit.replicateFilterDrift({ loosest = { disable_safety_checker = true } }, checker) == 0)
local gone = ModelAudit.replicateFilterDrift({ loosest = { disable_safety_checker = true } },
    replicatePage({ prompt = { type = "string" } }))
TestRunner:check("filter drift: an input the model no longer has",
    #gone == 1 and gone[1] == "loosest.disable_safety_checker: the model has no such input now")
-- Z-Image Turbo's page: the one switch that counts, and the names of other
-- models' switches kept for their clients, which the page calls unused
local compat = replicatePage({
    enable_safety_filter = { type = "boolean", default = false,
        description = "Check the prompt against the content policy." },
    disable_safety_checker = { type = "boolean", default = true,
        description = "Unused compatibility field; use enable_safety_filter." },
    safety_tolerance = { type = "integer", minimum = 1, maximum = 6,
        description = "Unused compatibility field for Flux-style clients; this model has no safety checker." },
})
TestRunner:check("filter drift: a switch sent as off is in step, and an input its page calls unused is none to set",
    #ModelAudit.replicateFilterDrift({ loosest = { enable_safety_filter = false } }, compat) == 0)
local unswitched = ModelAudit.replicateFilterDrift({}, compat)
TestRunner:check("filter drift: of such a page only the switch that counts is named",
    #unswitched == 1 and unswitched[1] == "enable_safety_filter: a filter input the entry's loosest does not set")
-- an enum behind a $ref, as Replicate's pages carry it
local moderated = replicatePage({
    moderation = { allOf = { { ["$ref"] = "#/components/schemas/moderation" } }, default = "auto",
        description = "Content moderation level" } },
    { moderation = { type = "string", enum = { "auto", "low" } } })
TestRunner:check("filter drift: a value the enum lists is in step",
    #ModelAudit.replicateFilterDrift({ loosest = { moderation = "low" } }, moderated) == 0)
local off_list = ModelAudit.replicateFilterDrift({ loosest = { moderation = "none" } }, moderated)
TestRunner:check("filter drift: a value the enum does not list",
    #off_list == 1 and off_list[1] == "loosest.moderation: \"none\" is not among auto low")
TestRunner:check("filter drift: a model without a filter input, and an entry without one, say nothing",
    #ModelAudit.replicateFilterDrift({}, replicatePage({ prompt = { type = "string" } })) == 0)
TestRunner:check("filter drift: an answer that is no model page says so",
    ModelAudit.replicateFilterDrift({ loosest = { moderation = "low" } }, nil)[1]
        == "the page carries no input schema")
-- how a listed model takes a picture to change, against its page (B1082)
local by_list = replicatePage({
    prompt = { type = "string" },
    images = { type = "array", items = { type = "string", format = "uri" } },
    aspect_ratio = { allOf = { { ["$ref"] = "#/components/schemas/aspect_ratio" } } } },
    { aspect_ratio = { type = "string", enum = { "match_first_image", "1:1" } } })
TestRunner:check("change drift: a list of pictures and the ratio that keeps the picture's own are in step",
    #ModelAudit.replicateChangeDrift({ change = { field = "images", list = true, ratio = "match_first_image" } }, by_list) == 0)
local by_one = replicatePage({ image = { type = "string", format = "uri" }, prompt = { type = "string" } })
TestRunner:check("change drift: one picture, no ratio of its own",
    #ModelAudit.replicateChangeDrift({ change = { field = "image" } }, by_one) == 0)
local lists_now = ModelAudit.replicateChangeDrift({ change = { field = "images" } }, by_list)
TestRunner:check("change drift: an input that takes a list now",
    #lists_now == 1 and lists_now[1] == "change.images: takes a list now", lists_now[1])
local moved = ModelAudit.replicateChangeDrift({ change = { field = "image_input", list = true, ratio = "auto" } }, by_list)
TestRunner:check("change drift: an input and a ratio that are gone", #moved == 2
    and moved[1] == "change.image_input: the model has no such input for a picture now"
    and moved[2] == "change.ratio: \"auto\" is not among the aspect ratios", table.concat(moved, " / "))
local learned = ModelAudit.replicateChangeDrift({}, by_one)
TestRunner:check("change drift: a model that takes a picture now, and the entry does not say so",
    #learned == 1 and learned[1] == "image: takes a picture, and the entry has no change", learned[1])
TestRunner:check("change drift: a model that only draws, and an answer that is no page, say nothing",
    #ModelAudit.replicateChangeDrift({}, tolerance) == 0 and #ModelAudit.replicateChangeDrift({}, nil) == 0)
-- OpenRouter's catalog says it by a parameter (the check reads the plugin's side from
-- the image generator, which needs luasocket's mime at its load: a stand-in for that,
-- and the copy loaded under it goes again)
local function drift(model, params)
    local names, saved, found = { "mime", "koassistant.images.image_generator" }, {}, nil
    for _i, n in ipairs(names) do saved[n] = package.loaded[n] end
    package.loaded["mime"] = { b64 = tostring, unb64 = tostring }
    package.loaded["koassistant.images.image_generator"] = nil
    local ok, lines = pcall(ModelAudit.openRouterDrift, model, { supported_parameters = params })
    for _i, n in ipairs(names) do package.loaded[n] = saved[n] end
    if not ok then error(lines, 0) end
    for _i, line in ipairs(lines) do
        if line:find("^references") then found = line end
    end
    return found
end
TestRunner:check("change drift: OpenRouter's catalog agrees that the model takes pictures",
    drift("openai/gpt-image-2.5-flare", { input_references = { type = "range", min = 0, max = 16 } }) == nil)
TestRunner:check("change drift: the catalog no longer says so", drift("openai/gpt-image-2.5-flare", {})
    == "references (a picture to change): plugin true, catalog false", drift("openai/gpt-image-2.5-flare", {}))
-- every listed model's entry is plain data the check can read
for _i, m in ipairs(require("koassistant.images.replicate_models")) do
    for name, value in pairs(m.loosest or {}) do
        TestRunner:check("filter drift: " .. m.id .. " loosest." .. name .. " is a boolean, a number or a string",
            type(value) == "boolean" or type(value) == "number" or type(value) == "string")
    end
end

-- The probe's pixel size (S2): PNG's IHDR, a JPEG's frame marker after an APP0
local png = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\4\128\0\0\6\0rest"
local pw, ph = ModelAudit.imageDimensions(png)
TestRunner:check("image size: PNG", pw == 1152 and ph == 1536)
local jpg = "\255\216" .. "\255\224\0\16JFIF\0\1\1\0\0\1\0\1\0\0" .. "\255\192\0\17\8\4\128\3\96\3"
local jw, jh = ModelAudit.imageDimensions(jpg)
TestRunner:check("image size: JPEG (width 864, height 1152)", jw == 864 and jh == 1152)
TestRunner:check("image size: anything else is unread", ModelAudit.imageDimensions("GIF89a") == nil)

--==========================================================================
TestRunner:suite("The prompt writer's bench (--image-writer): what its cases send, and the name marks")

do
    local PromptWriter = require("koassistant.images.prompt_writer")
    local by_id, listed, unknown = {}, true, nil
    for _i, case in ipairs(ModelAudit.WRITER_BENCH) do
        by_id[case.id] = case
        -- a value the writer does not list is read as the default without a word:
        -- the case would go on running and test nothing (the two storyboard cases
        -- and the map did, while they still named a style that had become a layout)
        if (case.style ~= nil and not PromptWriter.listedStyle(case.style))
            or (case.layout ~= nil and not PromptWriter.listedLayout(case.layout)) then
            listed, unknown = false, case.id
        end
    end
    TestRunner:check("every case's style is a listed style and its layout a listed layout", listed, unknown)

    local board = ModelAudit.writerBenchInput(by_id["storyboard"])
    TestRunner:check("the storyboard case sends the storyboard's own rule and its words as the style",
        board.system:find("- The style is a storyboard: divide what the passage tells", 1, true) ~= nil
        and board.material:find("<style>a wordless storyboard of three or four panels in reading order</style>", 1, true) ~= nil)
    TestRunner:check("and so does the one that tells a single moment",
        ModelAudit.writerBenchInput(by_id["storyboard-one"]).system:find("The style is a storyboard", 1, true) ~= nil)
    local map = ModelAudit.writerBenchInput(by_id["map"])
    TestRunner:check("the map case sends the map's words and no storyboard rule",
        map.material:find("<style>a map or diagram</style>", 1, true) ~= nil
        and map.system:find("The style is a storyboard", 1, true) == nil)
    TestRunner:check("a case with a look sends the look",
        ModelAudit.writerBenchInput(by_id["entry-idea"]).material:find("<style>a woodcut print</style>", 1, true) ~= nil)
    TestRunner:check("an entry's case is asked for as an entry",
        ModelAudit.writerBenchInput(by_id["entry-person"]).system:find("<entry_to_draw>", 1, true) ~= nil
        and ModelAudit.writerBenchInput(by_id["scene"]).system:find("<entry_to_draw>", 1, true) == nil)

    -- names for the known (B883): the three cases and what each is held to
    local named, unnamed, note = by_id["known-named"], by_id["known-unnamed"], by_id["note-name"]
    TestRunner:check("the bench has the case of a known person the material names",
        named ~= nil and named.must[1] == "Napoleon" and named.passage:find("Napoleon", 1, true) ~= nil)
    TestRunner:check("and the same man where the material leaves him unnamed: his name is nowhere in what is sent",
        unnamed ~= nil and unnamed.never[1] == "Napoleon"
        and ModelAudit.writerBenchInput(unnamed).material:find("Napoleon", 1, true) == nil
        and ModelAudit.writerBenchInput(unnamed).material:find("Bonaparte", 1, true) == nil)
    TestRunner:check("and a name only the reader's note gives",
        note ~= nil and note.must[1] == "Joan of Arc" and note.passage:find("Joan", 1, true) == nil
        and ModelAudit.writerBenchInput(note).material:find("<reader_note>the rider is Joan of Arc</reader_note>", 1, true) ~= nil)

    local function faults(case, prompt) return table.concat(ModelAudit.nameFaults(case, prompt), "; ") end
    TestRunner:check("name marks: a prompt that holds the must word and none of the never words has no fault",
        faults({ must = { "Napoleon" }, never = { "Kesh" } }, "Napoleon, a small man in a grey greatcoat.") == "")
    TestRunner:check("name marks: a must word that is missing",
        faults({ must = { "Napoleon" } }, "A small man in a grey greatcoat.") == "lacks Napoleon")
    TestRunner:check("name marks: a never word that was written, a possessive too",
        faults({ never = { "Mara" } }, "Mara's red scarf snaps in the wind.") == "wrote Mara")
    TestRunner:check("name marks: whole words only",
        faults({ never = { "Mara", "Ned" } }, "A girl runs a marathon; the jetty is lined with reeds.") == "")
    TestRunner:check("name marks: any case, a name of several words, a word with a hyphen after it",
        faults({ must = { "Joan of Arc" }, never = { "skarn" } }, "JOAN OF ARC rides beside two skarn-riders.") == "wrote skarn")
    TestRunner:check("name marks: both kinds at once, in the case's order",
        faults({ must = { "Comanche" }, never = { "Kesh" } }, "Kesh, a tall war chief.") == "lacks Comanche; wrote Kesh")
    TestRunner:check("name marks: a case with no such words, and no prompt",
        faults({}, "anything") == "" and faults({ must = { "X" } }, nil) == "lacks X")
    -- a phrase is found between two word edges: one that starts or ends with a
    -- mark (a full stop) can never be found, and its case would always fault
    local edged, ragged = true, nil
    for _i, case in ipairs(ModelAudit.WRITER_BENCH) do
        for _j, list in ipairs({ case.must or {}, case.never or {} }) do
            for _k, word in ipairs(list) do
                if not (word:find("^%a") and word:find("%a$")) then edged, ragged = false, case.id .. ": " .. word end
            end
        end
    end
    TestRunner:check("every must and never phrase starts and ends with a letter", edged, ragged)

    -- a kept look (B883): the cases, what each sends and what each is held to
    local lp, le = by_id["look-passage"], by_id["look-entry"]
    local lp_in = lp and ModelAudit.writerBenchInput(lp)
    TestRunner:check("the bench has a passage whose person has a kept look: the look's rule and its block are sent",
        lp ~= nil and lp_in.system:find(PromptWriter.LOOK_RULE, 1, true) ~= nil
        and lp_in.material:find('<look of="Mara">' .. lp.looks[1].text .. "</look>", 1, true) ~= nil
        and lp_in.material:sub(-7) == "</look>")
    TestRunner:check("it is held to the look word for word, and to none of the entry's own words for her hair",
        lp ~= nil and lp.must[1] .. "." == lp.looks[1].text and lp.entries[1].description:find("dark hair", 1, true) ~= nil
        and table.concat(lp.never, "|"):find("dark hair", 1, true) ~= nil)
    TestRunner:check("with a second person who has no look and is described from his entry",
        lp ~= nil and #lp.entries == 2 and #lp.looks == 1
        and lp_in.material:find('<xray_entry name="Tobin" type="person">', 1, true) ~= nil
        and lp_in.material:find('<look of="Tobin"', 1, true) == nil)
    local le_in = le and ModelAudit.writerBenchInput(le)
    TestRunner:check("and an entry to draw with a kept look: asked for as an entry, the rule and the block with it",
        le ~= nil and le_in.system:find("<entry_to_draw>", 1, true) ~= nil
        and le_in.system:find(PromptWriter.LOOK_RULE, 1, true) ~= nil
        and le_in.material:find('<look of="Agnes Hallam">' .. le.looks[1].text .. "</look>", 1, true) ~= nil
        and le.must[1] .. "." == le.looks[1].text)
    TestRunner:check("a case without a look sends no word of one",
        ModelAudit.writerBenchInput(by_id["scene"]).system:find("<look>", 1, true) == nil
        and ModelAudit.writerBenchInput(by_id["entry-person"]).system:find(PromptWriter.LOOK_RULE, 1, true) == nil
        and ModelAudit.writerBenchInput(by_id["entry-person"]).material:find("<look", 1, true) == nil)

    -- the look's own requests: what the plugin sends for them, case by case
    local dl, dt = by_id["draft-look"], by_id["draft-look-thin"]
    local dl_in = dl and ModelAudit.writerBenchInput(dl)
    TestRunner:check("a draft's case sends the draft's instructions, the person and the book",
        dl ~= nil and dl_in.look == true and dl_in.system == PromptWriter.lookDraftSystemText({})
        and dl_in.material == PromptWriter.lookDraftMaterial({ entry = dl.entry, book = dl.book })
        and dl_in.material:find('^<person name="Agnes Hallam" type="person"') ~= nil
        and dl_in.material:find('<book title="The Lighthouse Keeper" author="A. Writer"/>', 1, true) ~= nil)
    TestRunner:check("the draft from an entry that says nothing of looks is asked as for a reader who has not finished",
        dt ~= nil and ModelAudit.writerBenchInput(dt).system == PromptWriter.lookDraftSystemText({ spoiler = true })
        and dt.entry.description:find("hair", 1, true) == nil)
    local fp, fn = by_id["look-from-prompt"], by_id["look-from-prompt-none"]
    local fp_in = fp and ModelAudit.writerBenchInput(fp)
    TestRunner:check("a look read from a prompt: its instructions, the prompt and who is meant",
        fp ~= nil and fp_in.look == true and fp_in.system == PromptWriter.lookFromPromptSystemText()
        and fp_in.material:find("^<prompt>A watercolor painting of a harbour at dawn%.") ~= nil
        and fp_in.material:find('<person name="Mara" type="person">', 1, true) ~= nil)
    TestRunner:check("its must words are the person's features in the prompt, its never words the other person's and the scene's",
        fp ~= nil and fp.prompt:find(fp.must[1], 1, true) ~= nil and fp.prompt:find(fp.must[2], 1, true) ~= nil
        and fp.prompt:find("white beard", 1, true) ~= nil and table.concat(fp.never, "|"):find("white beard", 1, true) ~= nil)
    TestRunner:check("and the case of a prompt that shows nobody expects no look",
        fn ~= nil and fn.none == true and fn.must == nil and ModelAudit.writerBenchInput(fn).look == true)

    local function lookFaults(case, look, why) return table.concat(ModelAudit.lookFaults(case, look, why), "; ") end
    TestRunner:check("look marks: a look of the length asked for has no fault", lookFaults({}, "A lean man of fifty with a grey beard.") == "")
    TestRunner:check("look marks: more than 50 words",
        lookFaults({}, string.rep("word ", 51)) == "51 words (50 at most)" and lookFaults({}, string.rep("word ", 50)) == "")
    TestRunner:check("look marks: no look where one was expected, and why",
        lookFaults({}, nil, "none") == "answered NONE" and lookFaults({}, nil, "empty") == "no look")
    TestRunner:check("look marks: a prompt that shows nobody wants NONE",
        lookFaults({ none = true }, nil, "none") == "" and lookFaults({ none = true }, "A girl.") == "wrote a look for a prompt that shows nobody")

    -- the reader's own words (B965): what is sent, and what each is held to
    local few, wnames, wlook = by_id["words-few"], by_id["words-names"], by_id["words-look"]
    local few_in = few and ModelAudit.writerBenchInput(few)
    TestRunner:check("a request outside a book: its own instructions, which say nothing of one, and the request as the material",
        few ~= nil and few_in.keep_text == true and few_in.system == PromptWriter.wordsSystemText({})
        and few_in.system:find("<book>", 1, true) == nil and few_in.system:find("<xray_entry>", 1, true) == nil
        and few_in.material:find("^<reader_request>an owl</reader_request>\n<style>") ~= nil)
    TestRunner:check("in a book: the entries, the book and the kept look, each with its line in the instructions",
        ModelAudit.writerBenchInput(wnames).system == PromptWriter.wordsSystemText({ entries = true, book = true })
        and ModelAudit.writerBenchInput(wlook).system == PromptWriter.wordsSystemText({ entries = true, looks = true })
        and ModelAudit.writerBenchInput(by_id["words-book"]).system
            == PromptWriter.wordsSystemText({ book = true, background = true, spoiler = true }))
    TestRunner:check("a storyboard asked for in words gets the rule, worded for a request",
        ModelAudit.writerBenchInput(by_id["words-storyboard"]).system:find("divide what the request tells", 1, true) ~= nil)
    TestRunner:check("the request that says how it is made has another Style set beside it",
        ModelAudit.writerBenchInput(by_id["words-photo"]).material:find("<style>a watercolor painting</style>", 1, true) ~= nil)
    local function requestFaults(case, prompt) return table.concat(ModelAudit.requestFaults(case, prompt), "; ") end
    local ends = " " .. PromptWriter.NO_TEXT
    TestRunner:check("request marks: a prompt with no text asked for ends with the no-text line",
        requestFaults({ request = "an owl" }, "An owl." .. ends) == ""
        and requestFaults({ request = "an owl" }, "An owl.") == "does not end with the no-text line")
    TestRunner:check("request marks: the words asked for stand in quotation marks and nothing forbids them",
        requestFaults({ request = "x", text = "COME" }, 'A poster. At the bottom: "COME".') == ""
        and requestFaults({ request = "x", text = "COME" }, "It says \u{201C}COME.\u{201D}") == ""
        and requestFaults({ request = "x", text = "COME" }, "A poster that says COME." .. ends)
            == "no quoted COME; forbids the text that was asked for")
    TestRunner:check("request marks: a full prompt keeps each of its sentences",
        requestFaults({ request = "A bridge. An old man.", whole = true }, "A bridge. An old man. Ink." .. ends) == ""
        and requestFaults({ request = "A bridge. An old man.", whole = true }, "A stone bridge. An old man." .. ends) == "changed: A bridge")
    TestRunner:check("request marks: labels the writer chooses are only not forbidden",
        requestFaults({ request = "x", lettered = true }, "Each part labelled.") == ""
        and requestFaults({ request = "x", lettered = true }, "A lamp." .. ends) == "forbids the text that was asked for")
    TestRunner:check("request marks: another kind of case has none", requestFaults({ passage = "x" }, "x") == "")

    -- --cases: ids, or the start of several
    local function ids(list)
        local out = {}
        for _i, case in ipairs((ModelAudit.benchCases(list))) do out[#out + 1] = case.id end
        return table.concat(out, ",")
    end
    TestRunner:check("--cases: every case without it", #ModelAudit.benchCases(nil) == #ModelAudit.WRITER_BENCH)
    TestRunner:check("--cases: ids, and the start of several, in the bench's order and once each",
        ids("look-from,note") == "note,look-from-prompt,look-from-prompt-none"
        and ids("look-from-prompt") == "look-from-prompt" and ids("words-few,words-few") == "words-few")
    local _some, missing = ModelAudit.benchCases("words,nothing-like-it")
    TestRunner:check("--cases: a word no case starts with is said", missing == "nothing-like-it")
end

--==========================================================================
TestRunner:suite("The providers known from their documentation, and a second opinion on every list")

do
    local ModelLists = require("koassistant.request.model_lists")
    local Defaults = require("koassistant.api.defaults")
    local json = require("json")
    local tests_dir = debug.getinfo(1, "S").source:match("@?(.*)"):match("(.+)/unit/[^/]+$") or "tests"
    local function kept(provider)
        local handle = assert(io.open(tests_dir .. "/fixtures/model_lists/" .. provider .. ".json", "rb"))
        local text = handle:read("*a")
        handle:close()
        return json.decode(text)
    end
    local function says(news)
        local out = {}
        for _i, s in ipairs(news.says) do out[#out + 1] = s[1] .. " " .. s[2] end
        return table.concat(out, ", ")
    end

    -- What a list says next to ours (real entries of these lists, 2026-12-27)
    local novita = ModelAudit.listNews("novita", { "deepseek/deepseek-v4-pro", "meta-llama/llama-3.3-70b-instruct" },
        kept("novita"), ModelLists)
    TestRunner:check("an id the list no longer has is named, one it has is not",
        table.concat(novita.gone, ",") == "meta-llama/llama-3.3-70b-instruct" and novita.total == 2,
        table.concat(novita.gone, ","))
    TestRunner:check("how much of a list the app can read: all of it",
        says(novita) == "reasoning 2, tools 2, pictures 2, longest answer 2, window 2", says(novita))
    local deepinfra = ModelAudit.listNews("deepinfra", {}, kept("deepinfra"), ModelLists)
    TestRunner:check("a list that says nothing of tools shows it", says(deepinfra):find("tools 0", 1, true) ~= nil, says(deepinfra))
    local function tested(provider, ours, ids)
        local rows = {}
        for _i, id in ipairs(ids) do rows[#rows + 1] = { id = id } end
        return table.concat(ModelAudit.listNews(provider, ours, { data = rows }, ModelLists).tested, " ")
    end
    TestRunner:check("served there and tested elsewhere: the ones at the top of our lists first",
        tested("novita", { "zai-org/glm-5.4" }, { "zai-org/glm-5.4", "zai-org/glm-5.1", "deepseek/deepseek-v4.1-flash", "maker/new-1" })
            == "deepseek/deepseek-v4.1-flash zai-org/glm-5.1",
        tested("novita", { "zai-org/glm-5.4" }, { "zai-org/glm-5.4", "zai-org/glm-5.1", "deepseek/deepseek-v4.1-flash", "maker/new-1" }))
    TestRunner:check("a free variant and a copy at another host under a gateway are not among them",
        tested("vercel", {}, { "deepseek/deepseek-v4.1-flash:free", "azure/gpt-6-luna" }) == "")

    -- The chat address, asked without a key
    for _i, code in ipairs({ 200, 400, 401, 402, 403, 422, 429 }) do
        TestRunner:check("HTTP " .. code .. " without a key: the address is there", ModelAudit.addressAnswers(code))
    end
    for _i, code in ipairs({ 301, 404, 410, 500, 503 }) do
        TestRunner:check("HTTP " .. code .. " without a key: look at it", not ModelAudit.addressAnswers(code))
    end
    TestRunner:check("nobody there: look at it", not ModelAudit.addressAnswers("host not found") and not ModelAudit.addressAnswers(nil))

    -- Every one of them can be looked at, and its default is on its list
    local without = {}
    for provider in pairs(ModelLists._community) do
        local defaults = Defaults.ProviderDefaults[provider]
        if not (defaults and tostring(defaults.base_url):match("^https://"))
                or not (ModelLists._docs[provider] and ModelLists._docs[provider].docs)
                or defaults.model ~= ModelLists[provider][1] then
            without[#without + 1] = provider
        end
    end
    TestRunner:check("each has a chat address, a page to read, and the first of its list for a default", #without == 0,
        table.concat(without, ", "))
    local dead = {}
    for provider, map in pairs(ModelLists._retired) do
        for _i, id in ipairs(ModelLists[provider] or {}) do
            if map[id] then dead[#dead + 1] = provider .. "/" .. id end
        end
    end
    TestRunner:check("no list holds an id that is retired there", #dead == 0, table.concat(dead, ", "))

    -- models.dev next to our tables (its entries as it writes them)
    local unknown = {}
    for provider in pairs(ModelAudit.CATALOGUE) do
        if not ModelLists[provider] or not Defaults.ProviderDefaults[provider] then unknown[#unknown + 1] = provider end
    end
    TestRunner:check("the catalogue's names are of providers we have", #unknown == 0, table.concat(unknown, ", "))
    local flash = { id = "deepseek-flash", reasoning = true, tool_call = true, temperature = true,
        reasoning_options = { { type = "toggle" }, { type = "effort", values = { "low", "high", "max" } } },
        limit = { context = 1048576, output = 393216 }, modalities = { input = { "text", "image" }, output = { "text" } } }
    local function opinion(provider, ids, models)
        local o = ModelAudit.secondOpinion(provider, ids, models)
        local out = {}
        for _i, p in ipairs(o.parts) do out[#out + 1] = p.label .. ": " .. p.ours .. " / " .. p.theirs .. " (" .. table.concat(p.ids, " ") .. ")" end
        return table.concat(out, "; "), o
    end
    local same = opinion("deepseek", { "deepseek-flash" }, { ["deepseek-flash"] = flash })
    TestRunner:check("where it says what we say, nothing is shown", same == "", same)
    local other = {}
    for k, v in pairs(flash) do other[k] = v end
    other.tool_call, other.limit = false, { context = 1000000, output = 8192 }
    local parted, o = opinion("deepseek", { "deepseek-flash", "gone-1" }, { ["deepseek-flash"] = other, ["another"] = flash })
    TestRunner:check("where it says something else, both words stand there, with the models",
        parted == "Text Search: yes / no (deepseek-flash); longest answer: 393216 / 8192 (deepseek-flash)", parted)
    TestRunner:check("(a window of 1,000,000 for 1,048,576 is the same number, rounded)", not parted:find("window", 1, true))
    TestRunner:check("an id of ours it does not have is named, and its models are counted",
        table.concat(o.missing, ",") == "gone-1" and o.total == 2)
    TestRunner:check("a gateway's id is found without its maker",
        #ModelAudit.secondOpinion("requesty", { "openai/gpt-6-luna" }, { ["gpt-6-luna"] = flash }).missing == 0)
end

--==========================================================================
TestRunner:suite("One judge, the app's: what this tool finds out is what the app can find out")

do
    local json = require("json")
    local BaseHandler = require("koassistant.api.base")
    local ModelOverrides = require("koassistant.request.model_overrides")
    local withProvider = require("made_up_provider")

    -- An error body is read as the app reads it, whatever shape it has
    for name, body in pairs({
        ["Gemini's list of one"] = '[{"error":{"code":400,"message":"no such level","status":"INVALID_ARGUMENT"}}]',
        ["FastAPI's detail"] = '{"detail":[{"loc":["body","reasoning_effort"],"msg":"Input should be low"}]}',
        ["a field named beside the sentence"] = '{"error":{"message":"not supported","param":"temperature"}}',
        ["Bedrock's"] = '{"Message":"no such level"}',
    }) do
        local sentence = BaseHandler.errorSentence(json.decode(body))
        TestRunner:check("errText: " .. name, sentence and ModelAudit.errText(json.decode(body), body) == sentence
            and ModelAudit.errText(nil, body) == sentence, ModelAudit.errText(nil, body))
    end

    -- The longest answer: the app's reader decides, and a sentence it does not read is no quiet success
    for text, tokens in pairs({
        ["Validation: Max tokens must not exceed 1048576, got 10000000"] = 1048576,
        ["invalid params, model[M3] does not support max tokens > 524288 (2013)"] = 524288,
        ["max_tokens=10000000 cannot be greater than max_model_len=max_total_tokens=288768."] = 288768,
    }) do
        local ceiling, unread = ModelAudit.parseCeiling(text, 10000000)
        TestRunner:check("the app reads " .. tokens, ceiling == tokens and not unread, tostring(ceiling))
    end
    local STRANGE = "This model writes 16384 tokens at the very most."
    local ceiling, unread = ModelAudit.parseCeiling(STRANGE, 10000000)
    TestRunner:check("a number only this tool finds is marked", ceiling == 16384 and unread == true)
    local obs = { served = true, default_reasoning = false, temp_ok = true }
    ModelAudit.observeCeiling(obs, STRANGE, 10000000)
    local level, reasons = ModelAudit.recheckCompare(obs, { profile = { axis = "none" }, temp_after_apply = 0.7,
        resolved_default = 4096, clamped = 16384, caps = {} })
    TestRunner:check("a recheck names the sentence", level == "warn" and #reasons == 1 and reasons[1]:find(STRANGE, 1, true),
        table.concat(reasons, "; "))
    ModelAudit.observeCeiling(obs, "max_tokens: 10000000 > 16384, which is the maximum allowed number of output tokens", 10000000)
    TestRunner:check("and one the app reads is no news", obs.ceiling == 16384 and obs.ceiling_unread == nil)

    -- What a battery's facts say, in the words the comparison knows
    local known = ModelAudit.batteryKnows({ tools_ok = true, tool_choice_any_ok = false, temp_ok = false, ceiling = 8192,
        default_reasoning = true, disable_ok = false, ladder = { "none", "low", "high", "max" },
        efforts = { none = false, low = true, high = true, max = false } })
    TestRunner:check("a battery's facts in the comparison's words", known.tools == true and known.forced_tool == false
        and known.temperature == "none" and known.longest == 8192 and known.reasons == true and known.by_itself == true
        and known.off == false and table.concat(known.levels, " ") == "low high")
    known = ModelAudit.batteryKnows({ default_reasoning = false, ladder = { "none", "low", "high" },
        efforts = { none = true, low = true, high = true } })
    TestRunner:check("a server that takes any word shows no level, and a quiet model may still reason",
        known.levels == nil and known.reasons == nil and known.by_itself == false and known.temperature == nil)
    known = ModelAudit.batteryKnows({ default_reasoning = true, weak_reasoning_evidence = true, efforts = {} })
    TestRunner:check("a weak sign of reasoning says nothing", known.by_itself == nil and known.reasons == nil)

    -- A whole battery against a made-up server: it ends with the app's own test, and says where the two part
    local function server(is)
        return function(body)
            if not body then return 200, { data = { { id = "lab/new", object = "model" } } } end
            local function refuse(sentence) return 400, { error = { message = sentence, type = "invalid_request_error" } } end
            local level = body.reasoning_effort
            if level and not (level == "none" or level == "low" or level == "high") then
                return refuse("Invalid value: '" .. level .. "'. Supported values are: 'none', 'low', and 'high'.")
            end
            for _i, name in ipairs({ "thinking", "enable_thinking", "chat_template_kwargs", "reasoning" }) do
                if body[name] ~= nil then return refuse("property '" .. name .. "' is unsupported") end
            end
            if (body.max_tokens or 0) > 16384 then return refuse(is.limit) end
            if body.stream then return 200, 'data: {"choices":[{"delta":{"content":"ok"}}]}\n\ndata: [DONE]\n\n' end
            local last = body.messages[#body.messages]
            local message = { role = "assistant", content = type(last.content) == "table" and "MARET 4739"
                or last.role == "tool" and "It answered with SOLVANE" or "145" }
            if body.tools and last.role ~= "tool" and body.tool_choice ~= "none" then
                message.content = nil
                message.tool_calls = { { id = "c1", type = "function", ["function"] = {
                    name = body.tools[1]["function"].name, arguments = "{}" } } }
            end
            if level ~= "none" or is.off_is_not_off then message.reasoning_content = "40 percent of 300 is 120" end
            return 200, { choices = { { message = message, finish_reason = "stop" } },
                usage = { prompt_tokens = 20, completion_tokens = 60 } }
        end
    end
    local READ = "max_tokens: 10000000 > 16384, which is the maximum allowed number of output tokens"
    local function battery(is)
        local facts, printed, asked
        ModelOverrides._setDerivedForTests({ version = 1 })
        withProvider(server(is), function(sent, lines)
            facts = ModelAudit._probeModel("groq", "lab/new", "a-key-of-nobody")
            printed, asked = table.concat(lines, "\n"), #sent
        end)
        ModelOverrides._setDerivedForTests(false)
        return facts, printed, asked
    end
    local storage = package.loaded["datastorage"]
    package.loaded["datastorage"] = { getSettingsDir = function() return "/nonexistent-koa-unit-test" end }

    local facts, printed, asked = battery({ limit = READ })
    TestRunner:check("battery and app agree: nothing to mend", facts.reachable and #facts.app_differs == 0
        and not printed:find("PARTS WITH THIS BATTERY", 1, true) and not printed:find("READS NO LIMIT", 1, true),
        table.concat(facts.app_differs, "; "))
    TestRunner:check("(the app's test was run: its report stands there)",
        printed:find("Reasoning: can be turned off (low, high)", 1, true) and printed:find("Longest answer: 16,384 tokens", 1, true)
        and printed:find("the battery +the app's test") and asked > 30, asked)

    facts, printed = battery({ limit = READ, off_is_not_off = true })
    TestRunner:check("an off that is taken and does nothing: only the app's test sees it, and the draft says so",
        #facts.app_differs == 1 and facts.app_differs[1] == "can be turned off: the battery yes, the app no"
        and printed:find("THE APP'S OWN TEST PARTS WITH THIS BATTERY: can be turned off: the battery yes, the app no", 1, true)
        and printed:find("THE APP FINDS LESS", 1, true),
        table.concat(facts.app_differs, "; "))

    facts, printed = battery({ limit = STRANGE })
    TestRunner:check("a limit the app cannot read stands in the draft, whole", facts.ceiling == 16384
        and facts.ceiling_unread == STRANGE and printed:find("THE APP READS NO LIMIT IN THIS REFUSAL: " .. STRANGE, 1, true))

    TestRunner:check("a blind run: its report, what was sent, and with --verbose the requests that are not ours",
        (function()
            local row, shown
            ModelOverrides._setDerivedForTests({ version = 1 })
            withProvider(server({ limit = READ }), function(_sent, lines)
                row = ModelAudit._blindModel("groq", "openai/gpt-oss-120b", "a-key-of-nobody", true)
                shown = table.concat(lines, "\n")
            end)
            ModelOverrides._setDerivedForTests(false)
            return row.answered and #row.records > row.asked and #row.compared > 5
                and shown:find("(ours: ", 1, true) and not shown:find("(--verbose: the others)", 1, true)
        end)())
    package.loaded["datastorage"] = storage
end

-- Summary
print(string.format("\n%d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
