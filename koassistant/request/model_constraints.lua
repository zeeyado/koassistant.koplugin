-- Model Constraints
-- Centralized definitions for model-specific parameter constraints
-- Add new constraints here as they are discovered via --models testing
--
-- Also defines model capabilities (reasoning/thinking support)
--
-- Capability RESOLUTION ORDER (agenda item 19, docs/model_capability_resolution_plan.md):
--   user override (custom_models.lua)
--   → for a model the plugin does not list, its family's unlisted entry
--     (ModelConstraints.unlisted; Anthropic's "claude" today)
--   → curated lists below (specific entries first)
--   → derived provider metadata (OpenRouter supported_parameters cache)
--   → family-prefix fallback entries (appended after the specifics).
-- The non-curated layers live in koassistant/request/model_overrides.lua.

local ModelOverrides = require("koassistant.request.model_overrides")
local ModelFacts = require("koassistant.request.model_facts")

local ModelConstraints = {
    openai = {
        -- Models requiring temperature=1.0 (reject other values)
        -- Discovered via: lua tests/run_tests.lua --models openai
        ["gpt-6"] = { temperature = 1.0 },     -- sol/luna/astra (prefix); rejects temp!=1 (probed 2026-09-28)
        ["gpt-5.6"] = { temperature = 1.0 },   -- luna/sol/terra (prefix); rejects temp!=1 (verified 2026-07-24)
        ["gpt-5.5"] = { temperature = 1.0 },
        ["gpt-5.4"] = { temperature = 1.0 },
        ["gpt-5.4-mini"] = { temperature = 1.0 },
        ["gpt-5.4-nano"] = { temperature = 1.0 },
    },
    anthropic = {
        -- Max temperature is 1.0 for all Anthropic models (vs 2.0 for others)
        _provider_max_temperature = 1.0,
        -- Extended thinking also requires temp=1.0, handled separately in handler
    },
    kimi = {
        -- kimi-k2.6 international (probed 2026-08-15): temperature is
        -- MODE-LOCKED — thinking on (the API default) accepts ONLY 1,
        -- thinking disabled accepts ONLY 0.6; omitting it works in both
        -- modes. Forced here for the thinking-on default (our 0.7 default
        -- 400s); kimi.lua drops it whenever it disables thinking (tool
        -- sessions, reasoning off).
        ["kimi-k2.6"] = { temperature = 1.0 },
        -- kimi-k3 (probed 2026-09-28): "only 1 is allowed" while thinking (the
        -- default); 0.6 accepted with thinking off, where kimi.lua drops it anyway.
        ["kimi-k3"] = { temperature = 1.0 },
        ["kimi-k3.1-pro"] = { temperature = 1.0 },   -- prefix: -highspeed too ("only 1 is allowed", battery 2026-11-06)
    },
    bedrock = {
        -- Claude from 5 on ("set temperature to 1.0 ... or leave [it] unset": Amazon's card of
        -- Sonnet 5.6, read 2026-12-27, no key; Anthropic refuses another one for the same
        -- models). Prefixes: Sonnet 5.5 and 5.6 too. Under another region's prefix the
        -- refusal teaches it.
        ["global.anthropic.claude-sonnet-5"] = { temperature = 1.0 },
        ["global.anthropic.claude-haiku-5-5"] = { temperature = 1.0 },
    },
    a2agent = {
        -- kimi-k3 (probed 2026-09-27): accepts ONLY temperature 0, 0.6 and 1.0,
        -- in both reasoning modes; the 0.7 default and most action pins 400.
        ["kimi-k3"] = { temperature = 1.0 },
    },
    nanogpt = {
        -- `_max_temperature` = the highest one THIS model takes, where the
        -- provider's other models take more. GLM 5.3 Flash (battery 2026-12-24):
        -- 0 to 1 answer, 2.0 is refused with "Invalid request parameters", which
        -- names nothing a resend could go by; GLM 5.4, Claude, GPT and DeepSeek
        -- take 2.0 on the same gateway.
        ["z-ai/glm-5.3-flash"] = { _max_temperature = 1.0 },
    },
    qwen = {
        -- DashScope refuses 2.0 on every id probed ("Temperature should be in
        -- [0.0, 2.0)", 2026-09-28: the 3.8 family and 3.7-plus); 1.9 answers. The
        -- settings allow up to 2.0.
        _provider_max_temperature = 1.9,
        -- Kimi K3.1 Pro as Model Studio serves it (battery 2026-11-18): "Parameter
        -- 'temperature'=0.7 is not supported for kimi-k3 model"; 1 answers.
        ["kimi-k3.1-pro"] = { temperature = 1.0 },
    },
    mistral = {
        _provider_max_temperature = 1.0,   -- Large 4 refuses 2.0 (battery 2026-11-06); the edge models accept it but lose nothing by the clamp
    },
    together = {
        -- Kimi K3.1 Pro as Together serves it (battery 2026-12-08): "temperature must be
        -- within [0, 1]"; the other listed models accept 2.0 and lose nothing by the clamp.
        _provider_max_temperature = 1.0,
    },
    -- Add more providers/models as discovered
}

-- Model capabilities (reasoning/thinking support)
-- Used to determine if a model supports specific features
-- NOTE: Use base model names (without dates) to enable prefix matching
-- e.g., "claude-sonnet-4-5" matches "claude-sonnet-4-5-20250929", "claude-sonnet-4-5-latest", etc.
ModelConstraints.capabilities = {
    anthropic = {
        -- Models that support adaptive thinking (4.6+)
        -- New mode: thinking = {type = "adaptive"}, output_config = {effort = "..."}
        adaptive_thinking = {
            "claude-sonnet-5-6",      -- Sonnet 5.6 (adaptive ON at API default, disable and "between_tools" REJECTED; battery 2026-12-22)
            "claude-opus-5-6",        -- Opus 5.6 (adaptive ON at API default, disable REJECTED; battery 2026-12-22)
            "claude-sonnet-5-5",      -- Sonnet 5.5 (adaptive ON at API default, off = "between_tools")
            "claude-opus-5-5",        -- Opus 5.5 (adaptive ON at API default, disable REJECTED)
            "claude-fable-5-2",       -- Fable 5.2 (adaptive ON at API default, disable REJECTED; battery 2026-11-18)
            "claude-fable-5-1",       -- Fable 5.1 (off at API default, disable REJECTED: off = send nothing)
            "claude-haiku-5-5",       -- Haiku 5.5 (adaptive ON at API default, disable accepted)
            "claude-opus-5",          -- Opus 5 (adaptive ON at API default, disable accepted)
            "claude-fable-5",         -- Fable 5 (frontier; adaptive ALWAYS-ON, no disable)
            "claude-sonnet-5",        -- 5 Sonnet
            "claude-opus-4-8",        -- 4.8 Opus
            "claude-opus-4-7",        -- 4.7 Opus (prefix-matched for safety)
            "claude-sonnet-4-6",      -- 4.6 Sonnet
            "claude-opus-4-6",        -- 4.6 Opus (prefix-matched for safety)
        },
        -- Models that REJECT sampling params (temperature/top_p/top_k → HTTP 400)
        -- Opus 4.7+, Sonnet 5, Opus 5, and Fable 5 removed sampling params entirely
        -- (Opus 5: "temperature is deprecated for this model", verified 2026-07-25);
        -- the builder strips them.
        no_sampling_params = {
            "claude-sonnet-5-6",      -- "temperature is deprecated for this model" (battery 2026-12-22)
            "claude-opus-5-6",        -- the same sentence (battery 2026-12-22)
            "claude-sonnet-5-5",
            "claude-opus-5-5",
            "claude-fable-5-2",       -- "temperature is deprecated for this model" (battery 2026-11-18)
            "claude-fable-5-1",
            "claude-haiku-5-5",
            "claude-opus-5",
            "claude-fable-5",
            "claude-sonnet-5",
            "claude-opus-4-8",
            "claude-opus-4-7",
        },
        -- Models that refuse a FORCED tool call ("tool_choice: type tool and any are
        -- not supported for this model", probed 2026-09-28, on a body with no
        -- thinking param: a refusal of the model itself). The book-tool gather rounds
        -- send tool_choice auto instead (anthropic_request.lua); a round that answers
        -- in prose is accepted by the runner. Under auto both called the tool and the
        -- two-round replay held. Sonnet 5.5 the same (probed 2026-09-29), and Fable 5.2
        -- (battery 2026-11-18), and Sonnet 5.6 and Opus 5.6 (batteries 2026-12-22).
        no_forced_tool_choice = {
            "claude-sonnet-5-6",
            "claude-opus-5-6",
            "claude-sonnet-5-5",
            "claude-opus-5-5",
            "claude-fable-5-2",
            "claude-fable-5-1",
        },
        -- Models whose summary of the reasoning arrives only when that reasoning is
        -- over, in one piece ("No request setting makes it stream while Claude thinks",
        -- Anthropic's docs). Measured 2026-12-22 on one question: nothing to show until
        -- 6.9 s (Sonnet 5.6) and 6.3 s (Opus 5.6), then the summary and the answer's
        -- first word at once, where Sonnet 5.5's summary flows from 2.3 s on.
        -- ModelConstraints.thinkingDisplay decides what a request asks for instead.
        late_thinking_summary = {
            "claude-sonnet-5-6",
            "claude-opus-5-6",
        },
        -- Models that support extended thinking (manual budget_tokens mode)
        -- Deprecated in favor of adaptive; NOTE: NOT supported on Opus 4.7/4.8 or Sonnet 5 (would 400).
        extended_thinking = {
            "claude-sonnet-4-6",      -- 4.6 Sonnet (also adaptive; budget mode still works)
            "claude-haiku-4-5",       -- 4.5 Haiku
        },
        -- Function calling for the book-tool workflows. Tool use is universal on Claude,
        -- so "claude" is a safe FAMILY FALLBACK (unlike the reasoning-adjacent lists above,
        -- where old ids collide across param boundaries — no family entries there). Added
        -- 2026-07-25 after claude-opus-5 launched with tools dead on the native provider.
        tools = {
            "claude",
        },
    },
    openai = {
        -- Models that support reasoning.effort parameter
        -- ("gpt-5" = family fallback, item 19a: new 5.x minors inherit)
        reasoning = {
            "gpt-6",                                -- sol/luna/astra (prefix; probed 2026-09-28)
            "gpt-5.6",                              -- luna/sol/terra (prefix)
            "gpt-5.5",
            "gpt-5.4", "gpt-5.4-mini", "gpt-5.4-nano",
            "gpt-5",
        },
        -- Models where reasoning is opt-in (default=none from OpenAI)
        -- GPT-5.4 + GPT-5.6 default reasoning_effort=none (off; verified 2026-07-24 — 0 reasoning
        -- tokens with nothing sent); gated by master toggle + openai_reasoning sub-toggle.
        -- GPT-5.5 reasons at medium by default (NOT gated — always reasons at factory default).
        reasoning_gated = {
            "gpt-5.6",
            "gpt-5.4", "gpt-5.4-mini", "gpt-5.4-nano",
        },
        -- Function calling for the book-tool workflows (prefix match covers -mini/-nano/-sol/etc.;
        -- "gpt-5" = family fallback).
        tools = {
            "gpt-6",   -- chat wire refuses function tools with reasoning; Responses + required OK (2026-09-28)
            "gpt-5.6", "gpt-5.5", "gpt-5.4",
            "gpt-5",
        },
        -- Responses API (/v1/responses) eligibility — the openai handler routes
        -- web-search-on requests (R1: Chat Completions has NO native search) AND
        -- book-tool sessions (R3: reasoning persists across tool rounds) there
        -- (responses_api_plan.md). Also the web-search UI gate via
        -- _web_search_providers below. Prefix match covers -mini/-nano;
        -- "gpt-5" = family fallback.
        responses_web_search = {
            "gpt-6",   -- bare, web_search tool and SSE all green on /v1/responses (2026-09-28)
            "gpt-5.6", "gpt-5.5", "gpt-5.4",
            "gpt-5",
        },
        -- What is kept of a request is read back by marks alone (prompt_cache_breakpoint, cache_marks.lua)
        cache_breakpoints = { "gpt-6", "gpt-5.6" },
    },
    deepseek = {
        -- V4: both models support thinking toggle (type: enabled/disabled), ON by default
        -- ("deepseek" = family fallback — the toggle is universal since V3.2)
        thinking = { "deepseek-v4-pro", "deepseek-flash", "deepseek-v4-flash", "deepseek" },
        -- Reasoning-class models: both V4 models think by default (in sync with
        -- reasoning_profiles; read by the debug view)
        reasoning = { "deepseek-v4-pro", "deepseek-flash", "deepseek-v4-flash" },
        -- Function calling for the book-tool workflows (tools wave 1; both V4 models
        -- per api-docs.deepseek.com — works in thinking AND non-thinking mode since V3.2).
        -- Wire gotchas (deepseek.lua): (1) replayed tool-call turns MUST carry
        -- reasoning_content (400 if dropped); (2) thinking mode rejects tool_choice
        -- "required" (our gather rounds) — "Thinking mode does not support this
        -- tool_choice" — and V4 thinks by DEFAULT, so deepseek.lua forces
        -- thinking={type=disabled} wherever a lookup is forced.
        -- ("deepseek" = family fallback — function calling universal since V3.2)
        tools = { "deepseek-v4", "deepseek" },
        -- DeepSeek's own web search, the deepseek_web_search tool on the chat wire
        -- (their API of 2026-11-13; PR #128). Probed 2026-11-30: deepseek-flash and
        -- the old name deepseek-v4-flash (served as deepseek-flash) take it;
        -- deepseek-v4-pro REFUSES any request that declares it (400 "unavailable for
        -- model deepseek-v4-pro"), so no family fallback here. deepseek.lua declares
        -- the tool on these ids only; also the web-search UI gate via
        -- _web_search_providers below.
        deepseek_web_search = { "deepseek-flash", "deepseek-v4-flash" },
    },
    gemini = {
        -- Gemini 3 models use thinkingLevel (minimal/low/medium/high).
        -- "gemini-3" = FAMILY FALLBACK (item 19a): new 3.x minors inherit without a
        -- plugin update; the specific entries stay for documentation value.
        -- "gemini-4" = the same family fallback for the Gemini 4 line (Argon, 2026-10-13).
        thinking = { "gemini-4-argon", "gemini-3.8-flash", "gemini-3.7-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-3.5-flash", "gemini-3.1-pro-preview", "gemini-3.1-flash-lite", "gemini-3", "gemini-4" },
        -- Gemini 2.5 models use thinkingBudget (0=off, -1=dynamic, 128-24576).
        -- gemini-3.1-pro-preview ALSO accepts thinkingBudget (probed 2026-08-15,
        -- budget 0 rejected "only works in thinking mode") but its curated axis is
        -- thinkingLevel like all 3.x — deliberately NOT listed here.
        thinking_budget = { "gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite" },
        -- Sampling params deprecated for every Gemini 3 model (changelog 2026-07-21:
        -- "remove these parameters from all requests"); gemini.lua strips them. Every
        -- curated 3.x id still accepted a temperature on 2026-10-08. Gemini 4 Argon's
        -- guide: "If provided, sampling parameters are ignored" (0.7 accepted 2026-10-14).
        no_sampling_params = { "gemini-3", "gemini-4" },
        -- Google Search grounding ("gemini-3" / "gemini-4" = family fallbacks)
        google_search = {
            "gemini-4-argon", "gemini-3.8-flash", "gemini-3.7-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-3.5-flash", "gemini-3.1-pro-preview", "gemini-3.1-flash-lite",
            "gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite",
            "gemini-3", "gemini-4",
        },
        -- Function calling for the book-tool workflows (same models as google_search).
        -- The runner's shouldUse gates on this + a tool_wire.lua adapter being registered.
        tools = {
            "gemini-4-argon", "gemini-3.8-flash", "gemini-3.7-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-3.5-flash", "gemini-3.1-pro-preview", "gemini-3.1-flash-lite",
            "gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite",
            "gemini-3", "gemini-4",
        },
    },
    bedrock = {
        -- Forced Converse tool-call probes against bedrock-runtime by the
        -- contributor (PR #113, 2026-09-19). Exact ids, plus the Nova family
        -- prefixes: tool support and inference-profile requirements vary even
        -- within one Bedrock vendor family.
        tools = {
            "deepseek.v3.2",
            "openai.gpt-oss-20b-1:0",
            "amazon.nova", "us.amazon.nova", "eu.amazon.nova", "global.amazon.nova",
            "global.anthropic.claude-sonnet-4-6",
            "mistral.mistral-large-3-675b-instruct",
            "google.gemma-3-4b-it",
            "minimax.minimax-m2.1",
            "nvidia.nemotron-nano-3-30b",
        },
    },
    -- Note: Z.AI web search only works via a separate endpoint (/api/paas/v4/tools),
    -- NOT via the chat completions tools parameter (silently ignored).
    -- Book tools: GLM function calling on chat completions IS supported (verified
    -- 2026-07-20, docs.z.ai/guides/capabilities/function-calling — OpenAI wire,
    -- JSON-string arguments), but tool_choice only supports "auto": the runner's
    -- gather mode (tool_choice=required) and final pass (tool_choice=none) both
    -- depend on non-auto values, so Z.AI stays OUT of tools wave 1 until it gets
    -- a downgrade accommodation + live test (web_search_tool_plan.md).
    zai = {
        -- GLM-4.5+ models support toggleable thinking (type: enabled/disabled)
        -- Returns reasoning_content field in responses (like DeepSeek)
        -- IMPORTANT: Z.AI requires temperature=1.0 when thinking is enabled
        -- (enforced in zai.lua handler, not here — thinking is togglable)
        -- (No bare "glm" family fallback — it would wrongly cover pre-4.5
        -- non-thinking ids like glm-4-plus; "glm-5" already covers 5.x minors.)
        thinking = {
            "glm-5.4", "glm-5.3", "glm-5.2", "glm-5.1", "glm-5-turbo", "glm-5",
            "glm-4.7", "glm-4.7-flash",
        },
    },
    openrouter = {
        cache_breakpoints = { "openai/gpt-6", "openai/gpt-5.6" },  -- as on OpenAI's own API
        -- Unified reasoning object works for all backend models
        -- OpenRouter auto-translates effort to each provider's native format
        -- No model list needed — controlled by whether reasoning param is sent
        -- Function calling for the book-tool workflows. OpenRouter normalizes the OpenAI
        -- tools format across backends; seeded with frontier families whose function
        -- calling is universal — expand only after live verification per family.
        -- 2026-07-25: expanded to every curated-array family whose endpoints report
        -- `tools` in supported_parameters (verified live via tests/model_audit.lua
        -- marketplace cross-check). Prefixes kept generation-scoped where older
        -- siblings might differ (deepseek-v4, grok-4, kimi-k2, minimax-m2).
        -- Refuse a forced tool call through OpenRouter as on their own API (probed
        -- 2026-09-28: "Provider returned error"; auto calls the tool, replay holds):
        -- openai_compatible.lua sends auto on gather rounds.
        no_forced_tool_choice = {
            "anthropic/claude-sonnet-5.5", "anthropic/claude-opus-5.5", "anthropic/claude-fable-5.1",
            "anthropic/claude-fable-5.2",   -- battery 2026-11-18: "Provider returned error" on a forced call, auto calls the tool
            "anthropic/claude-sonnet-5.6", "anthropic/claude-opus-5.6",   -- batteries 2026-12-22: "This model does not
                                                                          -- support forced tool use. Use automatic tool choice."
            "qwen/qwen3.8-",   -- Qwen backends refuse "required" (probed on 3.8-flash here and all four
                               -- 3.8 ids direct); "qwen/qwen3" grants their tools
        },
        tools = {
            "anthropic/claude", "openai/gpt-6", "openai/gpt-5", "google/gemini-4", "google/gemini-3", "google/gemini-2.5",
            "z-ai/glm-5.3", "moonshotai/kimi-k3", "minimax/minimax-m3",   -- batteries 2026-09-28
            "z-ai/glm-5.4",   -- battery 2026-12-08 (tools + forced + replay green)
            "deepseek/deepseek-v4", "x-ai/grok-4", "meta-llama/llama-3.3-70b-instruct",
            "mistralai/mistral-large", "mistralai/mistral-medium", "qwen/qwen3",
            "qwen/qwen4",   -- qwen4-max: tools + a forced call + the replay green (battery 2026-11-18)
            "moonshotai/kimi-k2", "minimax/minimax-m2",
            "openai/gpt-oss",   -- open-weight; groq probe grants the same family
        },
    },
    requesty = {
        -- Unified reasoning object works across routed backend models
        -- Requesty forwards effort to each provider's native format
        -- No model list needed — controlled by whether reasoning param is sent
    },
    groq = {
        -- Models with reasoning_effort support
        -- Probed live 2026-09-07 (free key, #106): both gpt-oss ids reason by
        -- default and accept low/medium/high ONLY (none/minimal/xhigh/max 400);
        -- the compound pair rejects reasoning_effort outright ("is not
        -- supported with this model") and stays out of this list.
        reasoning = {
            "openai/gpt-oss-120b", "openai/gpt-oss-20b",
            "qwen/qwen3.8-27b",   -- probed 2026-09-28: off by default, none/low/medium/high
            "qwen/qwen3-32b",
        },
        -- Function calling for the book-tool workflows (tools wave 1; per
        -- console.groq.com/docs/tool-use). groq/compound* excluded: built-in
        -- agentic tools only — user-defined tools are explicitly unsupported.
        -- (qwen3-32b + llama-4-scout deprecated by Groq 2026-07-17, not listed.)
        -- Probed live 2026-09-07: both gpt-oss ids accept the runner's real
        -- specs, a forced call on a lookup prompt and the two-round replay.
        -- Caveat: when a model answers PROSE under tool_choice "required",
        -- Groq returns 400 ("Tool choice is required, but model did not call
        -- a tool") where other hosts return the prose, so a gather round that
        -- drifts into prose fails the request instead of falling back. The
        -- compound pair: "tool calling is not supported with this model".
        tools = {
            "llama-3.3-70b-versatile", "llama-3.1-8b-instant",
            "openai/gpt-oss-120b", "openai/gpt-oss-20b",
            "qwen/qwen3.8-27b",   -- forced call + replay green 2026-09-28 (battery capped at 900 tokens: free OTPM 1000)
        },
    },
    together = {
        -- Models with reasoning_effort support. The listed ids: batteries 2026-12-08 on
        -- a funded key (each reasons by default, effort "none" turns it off, tools +
        -- forced + replay green). Prefixes: the V4.1 Flash row covers its -1017 build.
        reasoning = {
            "deepseek-ai/DeepSeek-V4.1-Flash",
            "zai-org/GLM-5.2",
            "moonshotai/Kimi-K3.1-Pro",
            "deepseek-ai/DeepSeek-V4-Pro",   -- retired here 2026-12-08 (a saved pick moves via _retired)
            "Qwen/Qwen3.5-397B-A17B",
            "Qwen/Qwen3-235B-A22B",
        },
        tools = {
            "deepseek-ai/DeepSeek-V4.1-Flash",
            "zai-org/GLM-5.2",
            "moonshotai/Kimi-K3.1-Pro",
        },
    },
    fireworks = {
        -- Live-probed 2026-08-15 (keyed account, model_audit battery on every
        -- serving id in the curated list): reasoning_content comes back by
        -- DEFAULT on all of them; tools + forced tool_choice + two-round
        -- replay green (wave 2 — ToolWire alias added the same day).
        -- 2026-09-28 refresh: the five ids below qwen3p8-max probed green on the
        -- same battery; deepseek-v4-pro, deepseek-v4-flash-0731, kimi-k2p6 and
        -- gpt-oss-20b stopped serving ("not found ... not deployed") and left;
        -- glm-5p2 the same on 2026-09-29.
        reasoning = {
            "accounts/fireworks/models/qwen3p8-max",
            "accounts/fireworks/models/gpt-oss-120b",
            "accounts/fireworks/models/deepseek-v4p1-flash",
            "accounts/fireworks/models/glm-5p3",
            "accounts/fireworks/models/kimi-k3",
            "accounts/fireworks/models/kimi-k3p1-pro",     -- battery 2026-11-06 (forced + replay green)
            "accounts/fireworks/models/minimax-m3p1-flash", -- battery 2026-11-06 (forced + replay green)
            "accounts/fireworks/models/minimax-m3",
        },
        tools = {
            "accounts/fireworks/models/qwen3p8-max",
            "accounts/fireworks/models/gpt-oss-120b",
            "accounts/fireworks/models/deepseek-v4p1-flash",
            "accounts/fireworks/models/glm-5p3",     -- prefix: glm-5p3-flash too (probed)
            "accounts/fireworks/models/kimi-k3",
            "accounts/fireworks/models/kimi-k3p1-pro",     -- battery 2026-11-06 (forced + replay green)
            "accounts/fireworks/models/minimax-m3p1-flash", -- battery 2026-11-06 (forced + replay green)
            "accounts/fireworks/models/minimax-m3",
        },
    },
    opencode = {
        -- Probed live 2026-09-05 (Zen key, model_audit battery on the Zen
        -- endpoint, two sweeps = every open-weight id the chat door serves):
        -- every model reasons by DEFAULT (reasoning_content / reasoning
        -- present bare); tools + forced tool_choice + two-round replay + SSE
        -- green on all of them. See the model list for what was left out.
        -- Third sweep 2026-09-28: deepseek-v4.1-flash and qwen3.8-max green on the
        -- same battery; kimi-k2.6/k2.5, deepseek-v4-flash-vision-exp and
        -- nemotron-3.5-lightning-free stopped serving on this door and left.
        -- ("glm-5" stays: deprecated as a model, it is the glm-5.x family prefix.)
        -- B368 (battery 2026-10-14): qwen3.8-flash refuses a forced tool call while
        -- it thinks; auto calls the tool and the replay holds, so gather rounds send
        -- it auto (the OpenRouter precedent) and its reasoning stays as set.
        -- qwen3.8-max took the forced call, thinking, the same day.
        no_forced_tool_choice = { "qwen3.8-flash" },
        reasoning = {
            "glm-5.3-flash",
            "glm-5.3",
            "deepseek-v4-flash",
            "deepseek-v4.1-flash",
            "deepseek-v4-pro",
            "kimi-k3",
            "minimax-m3",
            "minimax-m2.7",
            "mistral-large-4",   -- battery 2026-11-06
            "glm-5.2",
            "glm-5.1",
            "glm-5",
            "minimax-m2.5",
            "qwen3.8-max",
            "qwen3.8-flash",
            "qwen3.6-plus",
            "qwen3.5-plus",
        },
        tools = {
            "glm-5.3-flash",
            "glm-5.3",
            "deepseek-v4-flash",
            "deepseek-v4.1-flash",
            "deepseek-v4-pro",
            "kimi-k3",
            "minimax-m3",
            "minimax-m2.7",
            "mistral-large-4",   -- battery 2026-11-06
            "glm-5.2",
            "glm-5.1",
            "glm-5",
            "minimax-m2.5",
            "qwen3.8-max",   -- forced tool_choice accepted on this door (rechecked 2026-10-14)
            "qwen3.8-flash",   -- auto on gather rounds (no_forced_tool_choice above)
            "qwen3.6-plus",
            "qwen3.5-plus",
        },
    },
    opencode_go = {
        -- Probed live 2026-09-05 on the GO endpoint (Zen key, model_audit
        -- battery on all 35 catalog ids). Every served model reasons by
        -- DEFAULT. tools = forced tool_choice + two-round replay green;
        -- kimi-k2.6, qwen3.8-max, qwen3.8-flash and qwen3.7-plus answer tools
        -- but REJECT tool_choice="required" on this endpoint (Zen's kimi-k2.6
        -- accepts it — different backends), so they got no tools grant.
        -- B368 (2026-10-14): the three Qwen ids get tools with auto on gather
        -- rounds, UNVERIFIED by request on this endpoint (no Go subscription: 403).
        -- The same models pass auto + replay while thinking elsewhere the same day
        -- (Zen qwen3.8-flash, A2Agent's 3.8 pair, qwen3.7-plus on the Qwen API),
        -- and auto works whether or not a forced call would.
        -- Not served on this wire (excluded from the seed list): gpt-5.6-luna
        -- (500), grok-4.6 ("not supported for format oa-compat"), grok-4.5,
        -- hy3-preview, mimo-v2-pro/omni, kimi-k2.5, minimax-m2.7,
        -- kimi-k2.7-code (rejects temperature + forced tools), omen-alpha
        -- (alpha: rejects forced tools and one effort level). Opt-in ids
        -- (deepseek-v4-flash/pro: China-hosted opt-in; muse-spark-*: data
        -- collection opt-in) are listed but unprobed = no grants, no profile.
        no_forced_tool_choice = { "qwen3.8-max", "qwen3.8-flash", "qwen3.7-plus" },
        reasoning = {
            "kimi-k3",
            "hy4-preview",
            "longcat-2.0",
            "minimax-m3",
            "glm-5.3-flash",
            "glm-5.3",
            "glm-5.2",
            "glm-5.1",
            "glm-5",
            "deepseek-v4-flash-vision-exp",
            "minimax-m2.5",
            "qwen3.7-max",
            "qwen3.6-plus",
            "qwen3.5-plus",
            "mimo-v2.5-pro",
            "mimo-v2.5",
            "hy3",
            "kimi-k2.6",
            "qwen3.8-max",
            "qwen3.8-flash",
            "qwen3.7-plus",
        },
        tools = {
            "kimi-k3",
            "hy4-preview",
            "longcat-2.0",
            "minimax-m3",
            "glm-5.3-flash",
            "glm-5.3",
            "glm-5.2",
            "glm-5.1",
            "glm-5",
            "deepseek-v4-flash-vision-exp",
            "minimax-m2.5",
            "qwen3.7-max",
            "qwen3.6-plus",
            "qwen3.5-plus",
            "mimo-v2.5-pro",
            "mimo-v2.5",
            "hy3",
            "qwen3.8-max",     -- auto on gather rounds, unverified here (above)
            "qwen3.8-flash",
            "qwen3.7-plus",
        },
    },
    a2agent = {
        -- Probed live 2026-09-27 (#108, donated key, model_audit battery on
        -- every seed id). Every model reasons (MiniMax-M3 in <think> tags).
        -- tools = forced tool_choice + two-round replay green, with reasoning
        -- on and no reasoning_content echo. The Qwen ids refuse
        -- tool_choice="required" while thinking; auto calls the tool and the
        -- replay holds, thinking on or disabled (B368, batteries 2026-10-14), so
        -- gather rounds send them auto (the OpenRouter precedent).
        no_forced_tool_choice = { "qwen3.8-max", "qwen3.8-flash" },
        reasoning = {
            "deepseek-v4-flash",
            "deepseek-v4-pro",
            "deepseek-v4.1-flash",
            "deepseek-v4.1-flash-1017",   -- battery 2026-11-06 (forced + replay green); the gateway lists it in lower case since 2026-12-16
            "MiniMax-M3.1-Flash",         -- battery 2026-11-06 (forced + replay green)
            "MiniMax-M4",                 -- battery 2026-12-08 (forced + replay green; always thinks)
            "glm-5.3-flash",
            "glm-5.3",
            "kimi-k3",
            "qwen4-max",                  -- battery 2026-11-18 (forced + replay green while reasoning)
            "qwen3.8-max",
            "qwen3.8-flash",
            "MiniMax-M3",
        },
        tools = {
            "deepseek-v4-flash",
            "deepseek-v4-pro",
            "deepseek-v4.1-flash",
            "deepseek-v4.1-flash-1017",   -- battery 2026-11-06 (forced + replay green); the gateway lists it in lower case since 2026-12-16
            "MiniMax-M3.1-Flash",         -- battery 2026-11-06 (forced + replay green)
            "MiniMax-M4",                 -- battery 2026-12-08 (forced + replay green; always thinks)
            "glm-5.3-flash",
            "glm-5.3",
            "kimi-k3",
            "qwen4-max",                  -- battery 2026-11-18 (forced + replay green while reasoning)
            "qwen3.8-max",
            "qwen3.8-flash",
            "MiniMax-M3",
        },
    },
    nanogpt = {
        -- Batteries 2026-12-24 (B888) on the four listed ids and the two that were
        -- listed first: every one reasons, takes tools and holds the two-round
        -- replay with no reasoning echo. A forced call is refused by Sonnet 5.6
        -- alone, as on its own API; auto calls the tool there.
        no_forced_tool_choice = { "anthropic/claude-sonnet-5.6" },
        reasoning = {
            "z-ai/glm-5.3-flash", "z-ai/glm-5.4",
            "anthropic/claude-haiku-5.5", "anthropic/claude-sonnet-5.6",
            "deepseek/deepseek-v4.1-flash-1214", "openai/gpt-6.1-terra",
        },
        tools = {
            "z-ai/glm-5.3-flash", "z-ai/glm-5.4",
            "anthropic/claude-haiku-5.5", "anthropic/claude-sonnet-5.6",
            "deepseek/deepseek-v4.1-flash-1214", "openai/gpt-6.1-terra",
        },
    },
    qwen = {
        -- B368 (batteries 2026-10-14, DashScope international): the 3.8, 3.7 and 3.5
        -- models reason by default and turn off with enable_thinking=false, which
        -- qwen.lua sends for an off decision and on EVERY tool session (the Kimi and
        -- DeepSeek shape): 3.8-flash refuses a forced tool call while thinking ("not
        -- supported ... in thinking mode"), the other three accept it either way, and
        -- with thinking off all four pass forced tool_choice, "none" and the two-round
        -- replay. (qwen3-max, the tools model before, was retired 2026-10-10.)
        -- enable_search web search is wired in qwen.lua (server-side injection; no
        -- sources on this wire).
        -- qwen4-max and kimi-k3.1-pro (batteries 2026-11-18): reason by default,
        -- enable_thinking on and off accepted, tools + a forced call + the replay green.
        thinking = { "qwen4-", "qwen3.8-", "qwen3.7-", "qwen3.5-", "deepseek-v4.1-flash-1017", "kimi-k3.1-pro" },   -- the DeepSeek id: enable_thinking on and off (battery 2026-11-06)
        -- Reasoning-class models (in sync with reasoning_profiles; read by the debug view)
        reasoning = { "qwen4-", "qwen3.8-", "qwen3.7-", "qwen3.5-", "deepseek-v4.1-flash-1017", "kimi-k3.1-pro" },
        tools = { "qwen4-max", "qwen3.8-max", "qwen3.8-flash", "qwen3.5-plus", "qwen3.5-flash", "deepseek-v4.1-flash-1017", "kimi-k3.1-pro" },
    },
    kimi = {
        -- kimi-k2.6 probed live 2026-08-15 (international platform): thinks by
        -- default, disable via thinking={type="disabled"} (anthropic shape);
        -- tools green ONLY with thinking disabled (tool_choice=required is
        -- "incompatible with thinking enabled") — kimi.lua forces the disable
        -- on tool sessions (deepseek precedent) and drops temperature
        -- (mode-locked, see forced params).
        -- kimi-k3 (probed 2026-09-28): same disable shape; tools + forced
        -- tool_choice + replay green with thinking on AND with it off.
        thinking = { "kimi-k3", "kimi-k2.6" },   -- kimi-k3.1-pro: its switch was not exercised on this wire (2026-11-06), so no grant
        tools = { "kimi-k3", "kimi-k2.6" },      -- "kimi-k3" is a prefix: kimi-k3.1-pro and -highspeed too (forced + replay green 2026-11-06)
    },
    xai = {
        -- grok-4.7/4.6/4.5 support reasoning_effort minimal..xhigh ("none" rejected — probes
        -- 2026-08-14, 2026-09-28; grok-4.5 since the 2026-09-29 recheck); grok-4.3 takes
        -- none/low/medium/high. Neither grok-4.20 slug takes reasoningEffort at all (the
        -- reasoning one always reasons, recheck 2026-09-29), so neither is listed.
        reasoning = { "grok-4.7", "grok-4.6", "grok-4.5", "grok-4.3" },
        -- Grok-4-family models take the native web_search agent tool on xAI's
        -- Responses endpoint (/v1/responses, OpenAI-compatible wire — the old
        -- chat-completions live search returns 410 Gone since 2026-01-12).
        -- Routing in xai.lua; also the web-search UI gate via _web_search_providers.
        -- Prefix match: "grok-4.20" covers both -0309 slugs. "grok-4" = family fallback.
        responses_web_search = {
            "grok-4.5", "grok-4.3", "grok-4.20",
            "grok-4",
        },
        -- Function calling for the book-tool workflows (tools wave 1) — on the CHAT
        -- wire: xai.lua's Responses routing bails when config.tools is set. Per-model
        -- "Function calling: Yes" on docs.x.ai (grok-4.5 + grok-build confirm chat
        -- completions explicitly; 4.3/4.20 pages are less explicit — live test).
        -- "grok-4" = family fallback. (NOT added to `reasoning` — the non-reasoning
        -- grok-4.20-0309 slug would collide.)
        tools = {
            "grok-4.5", "grok-4.3", "grok-4.20", "grok-build",
            "grok-4",
        },
    },
    -- NVIDIA (build.nvidia.com). Every entry below was probed live 2026-08-20.
    -- NO web-search capability by design: the chat wire 400s on any non-`function`
    -- tool type, and the Responses endpoint silently DISCARDS {type="web_search"}
    -- (200, but empty annotations and the model says it has no internet access).
    nvidia = {
        -- reasoning_effort verified HONOURED on the nemotron-3 family: low ~140
        -- chars of reasoning_content vs high ~540 on one prompt, 3 samples each,
        -- and "none" returns 0.
        reasoning = {
            "nvidia/nemotron-3",
            "stepfun-ai/step-5-preview",   -- reasoning_content by default (battery 2026-11-06)
            "mistralai/mistral-large-4",   -- reasons by default, effort low/medium/high (battery 2026-11-18)
        },
        -- Function calling. EXACT ids, never a family prefix: within the very same
        -- nemotron-3 family some models emit structured tool_calls under
        -- tool_choice="required" while others answer with the call as PROSE JSON
        -- in `content` (tool_calls null, finish_reason "stop"), which the
        -- book-tools gather phase cannot consume.
        --
        -- Granted only where BOTH auto and forced returned real tool_calls across
        -- repeated samples (device round 2026-08-20). An HTTP 200 proves nothing
        -- here: the prose answers are all 200s, so the probe must inspect
        -- message.tool_calls itself. The first pass got this backwards by
        -- status-code alone.
        --
        -- Withheld, with the reason, so nobody widens this again:
        --   nvidia/nemotron-3-super-120b-a12b  forced -> prose, every sample
        --   nvidia/nemotron-3-ultra-550b-a55b  forced -> prose intermittently
        --   openai/gpt-oss-20b                 auto   -> prose intermittently
        --   minimaxai/minimax-m3               rate-limited, inconclusive
        -- nano-9b-v2, llama-3.3-nemotron-super-49b, llama-3.1-70b and
        -- step-3.7-flash were retired by NVIDIA 2026-08-26 (HTTP 410).
        -- The one grant, nvidia/nemotron-3-nano-30b-a3b, was retired 2026-09-01
        -- (410); nemotron-3.5-lightning passes forced calls but stays excluded
        -- (see the model list note), so no curated NVIDIA model has tools now.
        -- 2026-10-20: nvidia/nemotron-3.5-super-vl-120b-a12b (the new default) and
        -- openai/gpt-oss-20b each returned real tool_calls under auto, forced and
        -- the replay in ONE battery; a grant waits for the repeated samples this
        -- note asks for (gpt-oss-20b answered prose under auto before).
        -- 2026-11-18: gpt-oss-20b reached its end of life (410). mistralai/
        -- mistral-large-4-1t-a52b returned real tool_calls under auto, forced and the
        -- replay in one battery; the same wait applies.
        tools = {},
    },
    perplexity = {
        -- Retired Sonar ids (B078): the handler maps them to perplexity/sonar at the
        -- wire (ModelLists._retired), which does not reason, so this effort now
        -- reaches nothing; kept pending the plan's open question on a reasoning
        -- dial for Perplexity's models (docs/perplexity_agent_plan.md).
        reasoning = { "sonar-reasoning-pro", "sonar-deep-research" },
        -- Direct models that refuse any temperature: "invalid request" with one,
        -- 200 without, alone or with the search preset (probed 2026-09-28 across
        -- the /v1/models catalog). The Claude ids mirror anthropic's list.
        no_sampling_params = {
            "anthropic/claude-opus-5",    -- prefix: opus-5-5 too
            "anthropic/claude-fable-5",   -- prefix: fable-5-1 too
            "anthropic/claude-sonnet-5",  -- prefix: sonnet-5-5 too (probed 2026-09-29)
            "anthropic/claude-opus-4-8",
            "anthropic/claude-opus-4-7",
            "openai/gpt-6-astra",
            -- Refuse a temperature ALONE (web off), where they reason by default;
            -- the search preset turns reasoning off and accepts one (probed
            -- 2026-09-28, model refresh; --recheck perplexity flagged both).
            "openai/gpt-6-sol",
            "openai/gpt-6-luna",
            "openai/gpt-6.1-sol",   -- web on and off (battery 2026-09-30)
        },
        -- Direct models that cannot run with reasoning off: the search preset
        -- sets effort "none" and they refuse it ("invalid request"); with effort
        -- "low" on top they answer (probed 2026-09-28).
        reasoning_mandatory = {
            "google/gemini-3.1-pro",
            "openai/gpt-6-astra",
        },
        -- Direct models that refuse the search preset whatever effort rides on
        -- it (none, low, high; null does not clear the preset's), and effort
        -- "none" alone: they go alone with the web_search tool (probed 2026-09-28).
        no_search_preset = {
            "xai/grok-4.20-reasoning",
            "xai/grok-4.20-multi-agent",
        },
    },
    mistral = {
        -- Magistral models always think (no toggle, extraction only)
        -- Returns structured content blocks with type: "thinking"
        -- ("magistral" = family fallback, item 19a)
        -- Large 4 thinks by default (battery 2026-11-06); mistral-large-latest is Large 4
        -- since (recheck 2026-12-08). The Magistral names left the list that day:
        -- Mistral answers them as Medium and Small, which do not think.
        thinking = { "magistral-medium", "magistral-small", "magistral", "mistral-large-4", "mistral-large-latest" },
        -- Large 4 takes reasoning_effort low..high on Mistral's own API (B894, 2026-12-16;
        -- the profile below); Magistral has no control.
        reasoning = { "mistral-large-4", "mistral-large-latest" },
        -- Function calling for the book-tool workflows (tools wave 1; all current
        -- families per docs.mistral.ai/capabilities/function_calling). Magistral
        -- included: tool_calls coexists with structured thinking content, though a
        -- reported client bug says it may ignore tool_choice=required (gather mode
        -- falls back to prose acceptance) — live test.
        tools = {
            "mistral-large", "mistral-medium", "mistral-small",
            "codestral", "magistral",
            "ministral",    -- edge family (tools probe OK 2026-07-28, covers 3b/8b/14b)
        },
    },
}

-- Maximum output token limits per model
-- Used by handlers to clamp max_tokens before sending requests
-- Models with known output token ceilings (prevents API 400 errors)
-- Max-output ceilings (item 27, raise-where-known). DUAL ROLE: clampMaxTokens
-- caps explicit values down to these; resolveMaxTokens raises the default
-- request UP to min(MAX_TOKENS_TARGET, ceiling) for known models. Precision
-- above MAX_TOKENS_TARGET (32768) is irrelevant to the resolver — entries
-- BELOW it are the load-bearing ones (they prevent 400s AND cap the raise).
-- Prefix-matched (specific ids before shorter family prefixes not needed —
-- pairs() order is undefined, so never add a prefix that shadows a different-
-- valued specific entry). Sources: provider docs, OpenRouter public catalog
-- (top_provider.max_completion_tokens, fetched 2026-08-06), API error text.
ModelConstraints._max_output_tokens = {
    anthropic = {
        ["claude-opus-5"] = 128000,      -- 128K max output (API error text, verified 2026-07-25)
        ["claude-sonnet-5"] = 128000,    -- 128K max output
        ["claude-fable-5"] = 128000,     -- 128K (OpenRouter catalog 2026-08-06; matches 5-family)
        ["claude-opus-4-8"] = 128000,    -- 128K max output
        ["claude-haiku-5-5"] = 128000,   -- oversized-request error text (battery 2026-10-08); docs agree
        -- "max_tokens: 10000000 > 128000, which is the maximum allowed number of output
        -- tokens for <model>" from each of the three (hand requests 2026-12-22; Sonnet 4.6
        -- stood at 64000 here, the two Opus ids had no entry).
        ["claude-opus-4-7"] = 128000,
        ["claude-opus-4-6"] = 128000,
        ["claude-sonnet-4-6"] = 128000,
        ["claude-haiku-4-5"] = 64000,
    },
    openai = {
        ["gpt-6"] = 128000,              -- sol/luna/astra (oversized-request error text, 2026-09-28)
        ["gpt-5"] = 128000,              -- whole 5.x family incl. 5.4-mini/nano (docs + OpenRouter catalog)
        ["gpt-4.1"] = 32768,             -- documented output cap
        ["gpt-4o"] = 16384,              -- documented output cap (guard for fetched models)
    },
    deepseek = {
        ["deepseek-v4-pro"] = 384000,    -- documented (1M ctx / 384K out)
        ["deepseek-flash"] = 393216,     -- API error text: "valid range of max_tokens is [1, 393216]" (2026-09-28)
        ["deepseek-v4-flash"] = 131072,  -- OpenRouter catalog 2026-08-06
    },
    gemini = {
        ["gemini-3"] = 65536,            -- 3.x family (docs; OpenRouter catalog agrees)
        ["gemini-4"] = 32768,            -- Argon: models-endpoint outputTokenLimit and the guide's
                                         -- per-request cap without streaming (65536 streaming; a larger
                                         -- ask is accepted, 2026-10-14); Carbon's outputTokenLimit too
        ["gemini-4-hydrogen"] = 65536,   -- models-endpoint outputTokenLimit (battery 2026-11-18)
        ["gemini-4-neon"] = 65536,       -- models-endpoint outputTokenLimit (battery 2026-12-08)
        ["gemini-2.5"] = 65536,          -- 2.5 family (docs)
    },
    xai = {
        -- Known-good floor: the handler shipped 32768 requests on grok-4
        -- reasoning models in the field; grok-4.3 documents 131K but the
        -- family-wide max is unprobed — raise per-model when probed.
        ["grok-4"] = 32768,
    },
    zai = {
        ["glm-5.4"] = 131072,            -- stated in the refusal (battery 2026-12-08)
        ["glm-5"] = 128000,              -- GLM-5.x documented 128K max output
        ["glm-4.7"] = 96000,             -- family ≥96K since GLM-4.5; exact value unprobed
    },
    qwen = {
        ["qwen3-max"] = 65536,           -- ceiling from oversized-max_tokens error (probed 2026-08-15)
        -- Oversized-max_tokens error text, --recheck --ceilings / battery 2026-09-28:
        ["qwen3.8-"] = 131072,           -- max, flash, 27b, 2.4t-a95b ("-": "." is a wildcard here)
        ["kimi-k3.1-pro"] = 1048576,     -- stated in the refusal (battery 2026-11-18)
        ["qwen4-max"] = 131072,          -- OpenRouter's largest endpoint cap for the model (2026-11-18); the
                                         -- direct API took an oversized ask without a word, so this raises
                                         -- the default answer length to the 3.8 pair's and cannot 400
        ["qwen3.7-"] = 131072,           -- plus (battery); max/flash unprobed, same family
        ["qwen3.5-plus"] = 65536,
        ["qwen3.5-flash"] = 65536,
        ["qwen3-coder-plus"] = 65536,
        ["qwen-turbo"] = 16384,
    },
    nvidia = {
        ["mistralai/mistral-large-4-1t-a52b"] = 1048576,       -- stated in the refusal (battery 2026-11-18)
        ["nvidia/nemotron-3.5-super-vl-120b-a12b"] = 1048576,  -- stated by the oversized-request refusal (battery 2026-10-20)
        ["nvidia/nemotron-3-ultra-550b-a55b"] = 1048576,       -- stated in the refusal (recheck 2026-11-06)
        ["nvidia/nemotron-3-nano-omni-30b-a3b-reasoning"] = 1048576,   -- same
        ["stepfun-ai/step-5-preview"] = 1048576,               -- battery 2026-11-06
        ["nvidia/nemotron-3.5-bolt-e4b"] = 1048576,            -- battery 2026-11-06
    },
    openrouter = {
        -- All values = top_provider.max_completion_tokens from the public
        -- catalog (2026-08-06). x-ai/* and mistralai/* report none — left out.
        ["anthropic/claude-sonnet-5"] = 128000,
        ["anthropic/claude-opus-5"] = 128000,
        ["anthropic/claude-fable-5"] = 128000,
        ["anthropic/claude-sonnet-4.6"] = 128000,
        ["anthropic/claude-opus-4.8"] = 128000,
        ["anthropic/claude-haiku-5.5"] = 128000,   -- largest endpoint cap (battery 2026-10-08)
        ["anthropic/claude-haiku-4.5"] = 64000,
        ["openai/gpt-6"] = 128000,       -- prefix: sol/luna/astra, 6.1-sol (catalog 2026-09-30)
        ["openai/gpt-5"] = 128000,       -- prefix: 5.6-sol/terra/luna, 5.5, 5.4, 5.4-mini
        ["openai/gpt-oss"] = 131072,
        ["google/gemini-3"] = 65536,
        ["google/gemini-4"] = 65536,     -- Google's streaming per-request cap (the endpoints state 943718,
                                         -- long decode, which this plugin does not use)
        ["qwen/qwen3.8-max"] = 131072,   -- largest endpoint cap (battery 2026-10-14)
        ["qwen/qwen4-max"] = 131072,     -- largest endpoint cap (battery 2026-11-18)
        ["deepseek/deepseek-v4-pro"] = 384000,
        ["deepseek/deepseek-v4-flash"] = 131072,
        ["meta-llama/llama-3.3-70b-instruct"] = 16384,
        ["qwen/qwen3-max"] = 65536,
        ["qwen/qwen3-235b-a22b"] = 8192,
        ["perplexity/sonar-pro"] = 8000,
        ["moonshotai/kimi-k2-thinking"] = 100352,
        ["minimax/minimax-m2.1"] = 131072,
        ["mistralai/mistral-large-4-0"] = 262144,   -- largest endpoint cap (battery 2026-11-06)
    },
    -- Community hosts (item 27 round 3, 2026-08-09). Adding entries here can only
    -- ever HELP: resolveMaxTokens asks min(32768, ceiling) and clampMaxTokens caps
    -- explicit values down, so a correct ceiling can never produce a 400 — unlike
    -- raising a provider's flat fallback, which can. Values read from each
    -- provider's own public /models catalog on 2026-08-09 unless noted.
    fireworks = {
        -- stated by the oversized-request refusals (recheck 2026-11-06)
        ["accounts/fireworks/models/glm-5p3"] = 1048576,         -- prefix: glm-5p3-flash too
        ["accounts/fireworks/models/kimi-k3"] = 1048576,
        ["accounts/fireworks/models/deepseek-v4p1-flash"] = 1048576,
    },
    mistral = {
        ["mistral-large-4"] = 262144,   -- stated in the refusal (battery 2026-11-06)
        ["mistral-large-latest"] = 262144,   -- Large 4 since (stated in the refusal, recheck 2026-12-08)
    },
    together = {
        -- stated by the oversized-request refusals (batteries 2026-12-08); Kimi K3.1 Pro
        -- accepted an oversized ask silently (fallback + self-heal)
        ["deepseek-ai/DeepSeek-V4.1-Flash"] = 1048576,   -- prefix: the -1017 build too
        ["zai-org/GLM-5.2"] = 1048575,
    },
    cerebras = {
        -- Verified identical across every model Cerebras currently serves
        -- (gpt-oss-120b, zai-glm-4.7, gemma-4-31b): limits.max_completion_tokens
        -- = 40960. Provider-wide "" entry so FETCHED models inherit it too; any
        -- specific id added later wins on longest-prefix.
        [""] = 40960,
    },
    opencode = {
        -- Stated by the Zen endpoint's own oversized-max_tokens refusal
        -- (model_audit battery 2026-09-05); the others accepted silently.
        ["qwen3.6-plus"] = 65536,
        ["qwen3.5-plus"] = 65536,
        ["qwen3.8-flash"] = 131072,   -- battery 2026-10-14
        ["deepseek-v4-pro"] = 1048576,   -- battery 2026-10-20 (stated; accepted silently in 2026-09)
        ["glm-5.3"] = 1048576,           -- stated in the refusal (recheck 2026-11-06); glm-5.3-flash accepted silently
        ["mistral-large-4"] = 262144,    -- battery 2026-11-06
        ["deepseek-v4.1-flash"] = 1048576,   -- stated in the refusal (recheck 2026-12-08)
        ["nemotron-3.5-lightning-free"] = 1000000,
    },
    opencode_go = {
        -- Stated by the Go endpoint's own oversized-max_tokens refusal
        -- (model_audit battery 2026-09-05). Models absent here refused
        -- without a number or accepted silently (fallback + self-heal).
        ["glm-5.3-flash"] = 131072,
        ["kimi-k2.6"] = 262144,
        ["minimax-m3"] = 524288,
        ["minimax-m2.5"] = 204800,
        ["qwen3.8-max"] = 131072,
        ["qwen3.8-flash"] = 131072,
        ["qwen3.7-max"] = 131072,
        ["qwen3.7-plus"] = 131072,
        ["qwen3.6-plus"] = 65536,
        ["qwen3.5-plus"] = 65536,
        ["hy4-preview"] = 1048576,
        ["hy3"] = 262144,
        ["longcat-2.0"] = 131072,
    },
    a2agent = {
        -- Stated by the gateway's own oversized-max_tokens refusal (model_audit
        -- battery 2026-09-27). The DeepSeek ids accepted an oversized ask
        -- silently (fallback + self-heal).
        ["glm-5.3-flash"] = 131072,
        ["glm-5.3"] = 131072,
        ["kimi-k3"] = 1048576,
        ["qwen3.8-max"] = 131072,
        ["qwen3.8-flash"] = 131072,
        ["MiniMax-M3"] = 524288,
        ["MiniMax-M3.1-Flash"] = 524288,          -- battery 2026-11-06
        ["MiniMax-M4"] = 262144,                  -- battery 2026-12-08
        ["deepseek-v4.1-flash-1017"] = 393216,    -- battery 2026-11-06
        ["deepseek-v4-flash"] = 393216,           -- stated in the refusal (recheck 2026-11-18)
        ["deepseek-v4-pro"] = 393216,             -- stated in the refusal (recheck 2026-11-06)
        ["deepseek-v4.1-flash"] = 393216,         -- same
    },
    deepinfra = {
        -- Docs state output caps at 16384 regardless of model. The catalog's
        -- metadata.max_tokens mirrors context_length (identical for all 182
        -- entries), so it is a context field and cannot serve as an output cap.
        -- Documented value, not catalog-verified.
        [""] = 16384,
    },
    novita = {
        -- Per-model and genuinely varied: 31 of 145 chat models cap below 16384,
        -- floor gryphe/mythomax-l2-13b at 3200. Only the two ids we ship are
        -- entered; anything else keeps the conservative provider fallback.
        ["deepseek/deepseek-v4"] = 393216,          -- covers -pro and -flash
        -- Output cap EQUALS the entire context window here, so any larger ask is
        -- an immediate 400 -- the clearest evidence that a flat raise is unsafe.
        ["meta-llama/llama-3.3-70b-instruct"] = 12288,
    },
    nanogpt = {
        -- Stated by its own model list (max_output_tokens, 2026-12-24); a larger ask
        -- is trimmed, not refused (batteries that day). Only the ids measured;
        -- anything else keeps the provider fallback (defaults.lua).
        ["z-ai/glm-5.3-flash"] = 131072,
        ["z-ai/glm-5.4"] = 131072,
        ["anthropic/claude-haiku-5.5"] = 128000,
        ["anthropic/claude-sonnet-5.6"] = 128000,
        ["deepseek/deepseek-v4.1-flash-1214"] = 393216,
        ["openai/gpt-6.1-terra"] = 128000,
    },
    groq = {
        -- Probed live 2026-09-07 (oversized max_tokens error + the list's
        -- max_completion_tokens): 8192 for the compound pair, 65536 for gpt-oss.
        ["groq/compound"] = 8192,
        ["groq/compound-mini"] = 8192,
        ["meta-llama/llama-4-scout"] = 8192,
        ["qwen/qwen3.8-27b"] = 16384,        -- oversized-request error text 2026-09-28
        -- Production models: cap to each model's documented max completion tokens
        -- so actions requesting a high max_tokens (e.g. X-Ray's 65536) don't get a
        -- bare HTTP 400 from Groq. (issue #89)
        ["llama-3.3-70b-versatile"] = 32768,   -- default Groq model
        ["qwen/qwen3-32b"] = 40960,
        ["openai/gpt-oss-120b"] = 65536,
        ["openai/gpt-oss-20b"] = 65536,
        -- llama-3.1-8b-instant allows 131072 output (no cap needed)
    },
    cohere = {
        -- Probed live 2026-09-29: each model's own refusal ("max tokens must be
        -- less than or equal to N, the maximum output length for this model"),
        -- then accepted at exactly N. Unlisted, the X-Ray's 65536 pin failed on
        -- every Cohere model and the 16384 default on the two smaller ones.
        ["command-a-plus"] = 64000,
        ["command-a-reasoning"] = 32768,
        ["command-a-03-2025"] = 8192,
        ["command-r7b"] = 4096,
    },
}

--- MAX INPUT tokens per model, for the model-aware extraction pre-check.
--- Full cited table (research campaign T2, 2026-08-14 — evidence per line:
--- [probe] = live first-party API call, [docs] = provider's own docs page,
--- [OR] = OpenRouter catalog, [inferred] = arithmetic on two documented
--- numbers). Values are the documented MAXIMUM INPUT where the provider
--- states one (OpenAI does — input alone above it is an immediate 400);
--- elsewhere the single documented context number, with the caller's 0.9
--- headroom covering the output reservation. Absent entry = fail-open (no
--- pre-check claim; the provider error + item-27 self-heal remain the
--- backstop) — ollama (user-set num_ctx) and the community providers are
--- deliberately absent. Longest-prefix matched, same tie-break discipline
--- as _max_output_tokens above.
ModelConstraints._context_windows = {
    anthropic = {
        -- 1M is the no-beta-header DEFAULT on every 1M Claude model at
        -- standard pricing (context-windows docs page, 2026-08-14); only
        -- Haiku 4.5 stays 200K. The old ["claude"]=200000-for-everything
        -- rationale ("1M needs a beta header we do not send") is obsolete.
        ["claude-sonnet-5"]   = 1000000, -- [docs] 1M list; [OR] agrees
        ["claude-opus-5"]     = 1000000, -- [docs]
        ["claude-fable-5"]    = 1000000, -- [docs]
        ["claude-sonnet-4-6"] = 1000000, -- [docs]; [OR] agrees
        ["claude-opus-4-8"]   = 1000000, -- [docs]; [OR] agrees
        ["claude-haiku-5-5"]  = 1000000, -- [docs] Haiku 5.5 overview (2026-10-07); [OR] agrees
        ["claude-haiku-4-5"]  = 200000,  -- [docs] models overview; [OR] agrees
        -- Conservative family floor for uncurated claude-* ids: a future 1M
        -- model loses a little scope headroom; a 200K model wrongly called 1M
        -- would 400 in the field.
        ["claude"]            = 200000,  -- [docs] "Other Claude models"
    },
    openai = {
        -- OpenAI documents max INPUT separately from the 1,050,000 window;
        -- input is the load-bearing number. 922,000 stated verbatim on the
        -- 5.6 pages; 5.5/5.4 [inferred] window-minus-output reproduces the
        -- stated max input on every page that carries one.
        ["gpt-6"]        = 922000,  -- [inferred] 1,050,000 window (OpenRouter) minus 128K output, as on 5.6
        ["gpt-5.6"]      = 922000,  -- [docs] "Maximum input tokens: 922,000"
        ["gpt-5.5"]      = 922000,  -- [inferred]
        ["gpt-5.4"]      = 922000,  -- [inferred]
        ["gpt-5.4-mini"] = 272000,  -- [docs] 400K window / 272K max input
        ["gpt-5.4-nano"] = 272000,  -- [docs]
        -- Guards for ids "All Models at…" can surface (not curated):
        ["gpt-4.1"]      = 1000000, -- [docs] 1M context family
        ["gpt-4o"]       = 128000,  -- [docs]
    },
    -- openai_codex aliased below (same hosted models, same slugs)
    deepseek = {
        ["deepseek-v4"] = 1000000,  -- [docs] pricing table: 1M for v4-pro AND v4-flash; [OR] 1048576
        ["deepseek-flash"] = 1000000,  -- the renamed v4-flash line ([OR] v4.1-flash 1048576)
    },
    gemini = {
        ["gemini-3"]   = 1048576,   -- [probe] models-endpoint inputTokenLimit, all curated 3.x ids
        ["gemini-4"]   = 1048576,   -- [probe] Argon's inputTokenLimit; [docs] shared by input, thinking and output
        ["gemini-2.5"] = 1048576,   -- [probe] 2.5-flash / -pro / -flash-lite
    },
    mistral = {
        -- [probe] GET /v1/models field max_context_length, 2026-08-14.
        ["mistral-large"]   = 262144,
        ["mistral-medium"]  = 262144, -- ([OR]'s 131072 is the older pinned -3.1 snapshot, not -latest)
        ["mistral-small"]   = 262144,
        ["magistral-small"] = 262144,
        ["ministral-14b"]   = 262144,
        ["ministral-8b"]    = 262144,
        ["ministral-3b"]    = 131072, -- [probe] genuinely half its siblings (-latest and -2512 both)
        ["codestral"]       = 256000,
        -- magistral-medium-latest: NO entry on purpose — absent from the live
        -- /v1/models listing (delisted-but-served, verified 2026-08-14);
        -- fail-open until the curated id's fate is decided.
    },
    xai = {
        -- [probe] GET /v1/models field context_length, 2026-08-14. Also
        -- adjudicates grok-4.20: xAI's own API says 1M ([OR]'s 2M rejected).
        ["grok-4.7"]   = 500000,  -- [OR] 2026-09-28 (xAI list field not re-read)
        ["grok-4.6"]   = 500000,
        ["grok-4.5"]   = 500000,
        ["grok-4.3"]   = 1000000,
        ["grok-4.20"]  = 1000000,
        ["grok-build"] = 256000,
    },
    zai = {
        -- [docs] per-model pages (the /models listing carries no metadata).
        ["glm-5.4"] = 1000000,      -- [docs] 1M (Z.AI's model page, 2026-12-08)
        ["glm-5.3"] = 1000000,      -- [OR] 1310720 (flashx 1048576); 1M floor for the family
        ["glm-5.2"] = 1000000,      -- 1M context (5x jump from 5.1)
        ["glm-5"]   = 200000,       -- glm-5 / 5.1 / 5-turbo
        ["glm-4.7"] = 200000,       -- covers glm-4.7-flash
    },
    perplexity = {
        -- Agent API (B078): presets publish no window (their model moves with
        -- Perplexity's tuning), so they get no pre-check. Sonar keeps its value;
        -- the other listed models have none published here yet (fail-open).
        ["perplexity/sonar"]    = 127072, -- [OR] exact value for sonar (docs round to "128K"; smaller = safer)
    },
    openrouter = {
        -- [OR] live catalog 2026-08-14 (all 31 curated mirror ids resolved).
        -- OpenAI mirrors use OpenAI's documented max INPUT, not [OR]'s window,
        -- so both routes to the same model agree.
        ["anthropic/claude-sonnet-5"]   = 1000000,
        ["anthropic/claude-opus-5"]     = 1000000,
        ["anthropic/claude-fable-5"]    = 1000000,
        ["anthropic/claude-sonnet-4.6"] = 1000000,
        ["anthropic/claude-opus-4.8"]   = 1000000,
        ["anthropic/claude-haiku-5.5"]  = 1000000,
        ["anthropic/claude-haiku-4.5"]  = 200000,
        ["openai/gpt-5.6"]              = 922000,
        ["openai/gpt-5.5"]              = 922000,
        ["openai/gpt-5.4"]              = 922000,
        ["openai/gpt-5.4-mini"]         = 272000,
        ["openai/gpt-oss"]              = 131072,
        ["google/gemini-3"]             = 1048576,
        ["google/gemini-4"]             = 1048576, -- [OR] catalog 2026-10-14
        ["qwen/qwen3.8-max"]            = 1000000, -- [OR] catalog 2026-10-14
        ["qwen/qwen4-max"]              = 1000000, -- Alibaba's model page 2026-11-18 (1M; max input 991,808)
        ["deepseek/deepseek-v4"]        = 1000000,
        ["x-ai/grok-4.3"]               = 1000000,
        ["x-ai/grok-4.20"]              = 1000000, -- [probe] xAI's own API; [OR]'s 2M rejected
        ["meta-llama/llama-3.3-70b-instruct"] = 131072,
        ["mistralai/mistral-large-2512"]      = 262144,
        ["mistralai/mistral-medium-3.1"]      = 131072, -- this pinned snapshot IS 131072, unlike -latest
        ["qwen/qwen3-max"]              = 262144,
        ["qwen/qwen3-235b-a22b"]        = 131072,
        ["perplexity/sonar-pro"]        = 200000,
        ["perplexity/sonar-reasoning-pro"] = 128000,
        ["perplexity/sonar"]            = 127072,
        ["moonshotai/kimi-k2-thinking"] = 262144,
        ["minimax/minimax-m2.1"]        = 204800,
    },
    groq = {
        -- [probe] GET /openai/v1/models field context_window, 2026-09-07 (the
        -- same list states max_completion_tokens = the output caps above).
        ["openai/gpt-oss"] = 131072, -- 120b, 20b (and the safeguard-20b id)
        ["groq/compound"]  = 131072, -- compound, compound-mini
        -- Guards for the two ids "All Models at…" surfaces (not curated):
        ["qwen/qwen3.6-27b"] = 131072,
        ["qwen/qwen3.8-27b"] = 131072,
    },
}

--- Conservative context-window pre-check (fail-open). Returns nil when the
--- model's input window is unknown (or chars is empty) — callers must treat
--- nil as "no claim", never as "fits". Otherwise returns exceeded (boolean),
--- window_tokens, est_tokens. The estimate is the LOW bound (chars/4 —
--- English-dense; non-Latin scripts run far denser, measured down to ~1.1
--- chars/token for vocalized Arabic on the new Claude tokenizer — T2 ratio
--- table in docs/research/2026-08-14/ if a family-aware estimator is ever
--- wanted) so a warning is only raised for
--- requests that exceed the window under the most favorable tokenization:
--- fewer false alarms, and true overflows still self-report via the provider
--- error. The 0.9 factor leaves headroom for prompt scaffolding + output.
function ModelConstraints.checkContextWindow(provider, model, chars)
    if not model or not chars or chars <= 0 then return nil end
    local window = ModelConstraints.contextWindow(provider, model)
    if not window then return nil end
    local est_tokens = math.floor(chars / 4)
    return est_tokens >= math.floor(window * 0.9), window, est_tokens
end

-- Default values for reasoning/thinking settings
-- Use these instead of hardcoding values throughout the codebase
ModelConstraints.reasoning_defaults = {
    -- Anthropic adaptive thinking (4.6+)
    anthropic_adaptive = {
        effort = "high",     -- Default effort level
        effort_options = { "low", "medium", "high" },  -- Common options (Sonnet)
        effort_options_opus = { "low", "medium", "high", "xhigh", "max" },  -- Opus (4.7+ adds xhigh)
    },
    -- Anthropic extended thinking (manual budget mode)
    anthropic = {
        budget = 32000,      -- Default budget_tokens (max cap, model uses what it needs)
        budget_min = 1024,   -- Minimum allowed
        budget_max = 32000,  -- Maximum allowed
        budget_step = 1024,  -- SpinWidget step
    },
    -- OpenAI reasoning effort (for gated models: 5.1+)
    openai = {
        effort = "medium",   -- Default effort level
        effort_options = { "low", "medium", "high", "xhigh" },
    },
    -- Gemini thinking level (Gemini 3)
    gemini = {
        level = "high",      -- Default thinking level
        level_options = { "low", "medium", "high" },  -- Common options
        level_options_flash = { "minimal", "low", "medium", "high" },  -- Flash-specific
        -- Gemini 2.5 thinking budget (named levels -> numeric values)
        budget = "dynamic",  -- Default budget setting
        budget_map = {
            dynamic = -1,    -- Model decides how much to think
            low = 1024,
            medium = 8192,
            high = 16384,
            max = 24576,
        },
    },
    -- Effort-based providers
    openrouter = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    requesty = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    groq = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    together = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    fireworks = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    opencode = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    opencode_go = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    a2agent = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    nanogpt = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    xai = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
    perplexity = {
        effort = "high",
        effort_options = { "low", "medium", "high" },
    },
}

-- Per-model reasoning PROFILES — the single source of truth for the reasoning
-- RESOLVER (resolveReasoning): each model's reasoning nature and how it responds
-- to the global stance / per-provider+model preferences / per-action overrides.
--
-- NOTE: model membership here must stay in sync with ModelConstraints.capabilities
-- above, which backs supportsCapability() gating used by the provider request
-- builders. When adding/removing a model, update BOTH.
--
-- Fields:
--   match          prefix-matched model id (same matching as supportsCapability)
--   axis           "none"|"binary"|"effort"|"budget"|"adaptive_effort"
--   default_state  "on"|"off" — natural behavior when NO reasoning param is sent
--   can_disable    can reasoning be turned fully off?
--   can_enable     can reasoning be turned on when off by default?
--   options        ordered levels: effort labels (effort/adaptive) or budget keys (budget)
--   default_option level used for "on" without an explicit choice
--   off_option     explicit "off" value to send where omission keeps reasoning on
--                  (effort axes: e.g. xAI "none"; Anthropic adaptive: the thinking
--                  type, Sonnet 5.5 "between_tools")
--   stance_map     { minimal = {state=,option=}, maximum = {state=,option=} } (data-driven)
--   needs_temp_1   builder must force temperature=1.0 when reasoning on (informational)
--   needs_no_sampling builder strips all sampling params (Opus 4.7/4.8)
--   budget_map     budget axis only: option key -> numeric budget
ModelConstraints.reasoning_profiles = {
    anthropic = {
        -- Fable 5.1 (2026-09-01, $10/$50, probed 2026-09-28). Unlike Fable 5 it does NOT
        -- think at the API default (no thinking block with nothing sent, on the math probe
        -- and a harder prompt), yet thinking.type:disabled is rejected. Off = send nothing
        -- (the wire emits no `thinking` for off on a default-off profile), so off stays
        -- reachable. Full effort ladder incl. xhigh/max, 128K out, rejects sampling.
        -- Listed BEFORE claude-fable-5, which would prefix-match it.
        { match = "claude-fable-5-1", axis = "adaptive_effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Opus 5.6 (2026-12-21, $4/$20; battery 2026-12-22): the Opus 5.5 shape.
        -- thinking.type:disabled is REJECTED ("Use thinking.type.adaptive and to minimize
        -- thinking, set output_config.effort to low"), so off is the lowest effort. Effort
        -- low..max accepted, budget mode rejected, 128K out, rejects sampling, refuses a
        -- forced tool call. No thinking block on the battery's two bare prompts (adaptive
        -- skips easy ones), one at effort high.
        -- Listed BEFORE claude-opus-5 (disable accepted), which would prefix-match it.
        { match = "claude-opus-5-6", axis = "adaptive_effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Opus 5.5 (2026-09-22, $4/$20, probed 2026-09-28): adaptive thinking ON at the API
        -- default like Opus 5, but thinking.type:disabled is REJECTED ("Use
        -- thinking.type.adaptive"), so minimal drops to the lowest effort. Full effort
        -- ladder incl. xhigh/max, 128K out, rejects sampling, budget mode rejected.
        -- Listed BEFORE claude-opus-5 (disable accepted), which would prefix-match it.
        { match = "claude-opus-5-5", axis = "adaptive_effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Fable 5: frontier model. Adaptive thinking is ALWAYS ON (thinking.type:disabled is
        -- rejected — verified 2026-07-24), rejects sampling params, full effort ladder incl.
        -- xhigh/max (max accepted). can_disable=false → minimal stance drops to lowest effort,
        -- not off. default_state="on" also triggers the display=summarized carve-out.
        -- Fable 5.2 (2026-11-09, $8/$40; battery 2026-11-18) is this shape and is matched
        -- by this prefix: a thinking block on a bare request, disabled and budget mode
        -- refused, low..max accepted, 128K out, sampling refused.
        { match = "claude-fable-5", axis = "adaptive_effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Opus 5: deep-reasoning flagship (2026-07-24, $5/$25). Same shape as Sonnet 5
        -- (probed 2026-07-25): adaptive thinking ON at the API default (thinking block
        -- returned with nothing sent), disable accepted, rejects sampling ("temperature
        -- is deprecated for this model"), full effort ladder incl. xhigh/max (both
        -- verified), budget mode rejected. default_state="on" also triggers the
        -- display=summarized carve-out in anthropic_request.lua.
        { match = "claude-opus-5", axis = "adaptive_effort", default_state = "on",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Opus 4.8 / 4.7: adaptive-only, reject sampling params, default off (we only
        -- think when `thinking` is sent), full Opus effort ladder incl. xhigh/max.
        { match = "claude-opus-4-8", axis = "adaptive_effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        { match = "claude-opus-4-7", axis = "adaptive_effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Opus 4.6: adaptive, low/medium/high/max, requires temp=1.0 when on. No xhigh
        -- (it came with Opus 4.7): "This model does not support effort level 'xhigh'.
        -- Supported levels: high, low, max, medium." (a hand request 2026-12-22; the row
        -- had offered it, and Anthropic's own model list states the four).
        { match = "claude-opus-4-6", axis = "adaptive_effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_temp_1 = true },
        -- Sonnet 5.6 (2026-12-21, $2/$10; battery 2026-12-22): unlike Sonnet 5.5 it has NO
        -- off. thinking.type:disabled and "between_tools" are both REJECTED (the same
        -- sentence: "Use thinking.type.adaptive and to minimize thinking, set
        -- output_config.effort to low"), so off is the lowest effort. A thinking block on
        -- the bare request, effort low..max accepted, budget mode rejected, 128K out,
        -- rejects sampling, refuses a forced tool call. An action's off, sent as low,
        -- costs what Sonnet 5.5's real off costs (six short tasks each, 2026-12-22: 1.9 s
        -- and 166 output tokens against 2.2 s and 167).
        -- Listed BEFORE claude-sonnet-5 (disable accepted), which would prefix-match it.
        { match = "claude-sonnet-5-6", axis = "adaptive_effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Sonnet 5.5 (2026-09-28, $2/$10, probed 2026-09-29): adaptive thinking ON at the
        -- API default like Sonnet 5, but it thinks on fewer prompts (none on the math and
        -- page-count probes, a silent thinking block on a number-theory one).
        -- thinking.type:disabled is REJECTED; the API names "between_tools" as the lowest
        -- setting (no thinking block on chat turns or a tool exchange; only this model
        -- takes it), sent for off. Full effort ladder incl. xhigh/max, 128K out, rejects
        -- sampling, budget mode rejected, refuses forced tool calls.
        -- Listed BEFORE claude-sonnet-5 (disable accepted), which would prefix-match it.
        { match = "claude-sonnet-5-5", axis = "adaptive_effort", default_state = "on",
          can_disable = true, can_enable = true, off_option = "between_tools",
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Sonnet 5: adaptive-only, rejects sampling params, full effort ladder incl.
        -- xhigh/max. Unlike the Opus family, adaptive thinking is ON at the API default
        -- (omitting `thinking` runs adaptive) → default_state = "on"; disable is accepted.
        { match = "claude-sonnet-5", axis = "adaptive_effort", default_state = "on",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Sonnet 4.6: adaptive (preferred over legacy budget mode), low/medium/high/max.
        -- max is accepted and xhigh refused with Opus 4.6's sentence (hand requests
        -- 2026-12-22; the row had stopped at high, Anthropic's own model list states max).
        { match = "claude-sonnet-4-6", axis = "adaptive_effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_temp_1 = true },
        -- Haiku 5.5 (2026-10-07, battery 2026-10-08): the Sonnet 5 / Opus 5 shape. Adaptive
        -- thinking ON at the API default (thinking block with nothing sent; default effort
        -- medium per the docs), disable accepted, effort low..max, budget mode rejected,
        -- rejects sampling, 128K out, forced tool calls accepted (no thinking block then).
        { match = "claude-haiku-5-5", axis = "adaptive_effort", default_state = "on",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_no_sampling = true },
        -- Haiku 4.5: extended thinking (manual budget) only, requires temp=1.0 when on.
        { match = "claude-haiku-4-5", axis = "budget", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "max" }, default_option = "high",
          budget_map = { low = 8000, medium = 16000, high = 24000, max = 32000 },
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } },
          needs_temp_1 = true },
    },
    openai = {
        -- GPT-6 (probed 2026-09-28): REASONS BY DEFAULT, unlike 5.6 (unset effort spends
        -- about what medium does; "none" spends 0). Effort none/low/medium/high/xhigh
        -- (minimal and max rejected). Astra refuses "none", so it cannot turn off and is
        -- listed BEFORE the family entry; sol and luna turn off by SENDING "none"
        -- (off_option), since omission keeps them reasoning.
        { match = "gpt-6-astra", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "xhigh" } } },
        -- GPT-6.1 Sol (battery 2026-09-30): the astra shape, "none", "minimal" and "max"
        -- refused, so it cannot turn off; the family entry below would send "none" on
        -- Minimal and 400. The prefix covers later 6.1 ids on the safe side (marked
        -- unable to turn off, a model that could only stays on).
        -- GPT-6.1 Terra (battery 2026-11-06): reasons by default, "none" accepted,
        -- low..xhigh (minimal and max refused); before the 6.1- row, which cannot turn off.
        { match = "gpt-6.1-terra", axis = "effort", default_state = "on",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } },
          off_option = "none" },
        { match = "gpt-6.1-", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "xhigh" } } },
        -- GPT-6.2 Sol and Astra (2026-11-17; batteries 2026-11-18): the 6.1-sol shape.
        -- Reason by default, "none", "minimal" and "max" refused, low..xhigh accepted;
        -- the family entry below would send "none" on Minimal and 400. The prefix
        -- covers later 6.2 ids on the safe side, as the 6.1 row does.
        { match = "gpt-6.2-", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "xhigh" } } },
        -- GPT-6.3 Astra (2026-12-11; battery 2026-12-16): the 6.2 shape, "none",
        -- "minimal" and "max" refused; the prefix covers later 6.3 ids on the safe side.
        { match = "gpt-6.3-", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "xhigh" } } },
        { match = "gpt-6", axis = "effort", default_state = "on",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } },
          off_option = "none" },
        -- GPT-5.6 (luna/sol/terra): gated — reasoning OFF by default (verified 0 reasoning
        -- tokens with nothing sent, 2026-07-24). Opt-in effort none..xhigh (NO max — rejected).
        -- GPT-5.6 (2026-11-06): OpenAI's model page lists medium as the default
        -- effort and "none" as the off value; the rechecks of 2026-10-14 and
        -- 2026-11-06 saw reasoning tokens on a bare request. Was "off" here.
        { match = "gpt-5.6", axis = "effort", default_state = "on",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } },
          off_option = "none" },
        -- GPT-5.5: reasons by default (medium), cannot be fully disabled.
        { match = "gpt-5.5", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- GPT-5.4 family: gated (off by default), opt-in effort incl. xhigh.
        { match = "gpt-5.4", axis = "effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } } },
        -- FAMILY FALLBACK (item 19a): a brand-new gpt-5.x minor inherits a
        -- conservative gated profile (off by default, no xhigh/max guesses) until
        -- probed/curated; custom_models.lua corrects if it differs.
        { match = "gpt-5", axis = "effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "medium",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
    },
    deepseek = {
        { match = "deepseek-v4-pro", axis = "binary", default_state = "on",
          can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "deepseek-v4-flash", axis = "binary", default_state = "on",
          can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        -- FAMILY FALLBACK (item 19a): the binary thinking toggle is universal since V3.2.
        { match = "deepseek", axis = "binary", default_state = "on",
          can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
    },
    gemini = {
        -- gemini-4-argon (battery 2026-10-14, paid key): the 3.8-flash shape. Thinks by
        -- default (medium per the guide), low/medium/high OK, MINIMAL rejected. A
        -- thinkingBudget is accepted but only maps to the nearest level ("returns a
        -- warning"): budget 0 thought 174 tokens on the harder prompt, so no disable.
        { match = "gemini-4-argon", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- gemini-4-neon (battery 2026-12-08) and gemini-4-hydrogen: the Argon shape plus
        -- xhigh, which Google's thinking page gives these two (their default is high) and
        -- both took on 2026-12-08 (one request each). Neon: MINIMAL rejected, a budget of
        -- 0 accepted and ignored (1082 thought tokens), tools + ANY/NONE + replay + SSE green.
        { match = "gemini-4-neon", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "xhigh" } } },
        { match = "gemini-4-hydrogen", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "xhigh" } } },
        -- gemini-4-carbon and gemini-4-hydrogen (batteries 2026-11-18, paid key): the
        -- Argon shape. Think by default, low/medium/high OK, MINIMAL rejected, a budget
        -- of 0 accepted and ignored (435 and 1151 thought tokens), temperature accepted,
        -- tools + ANY/NONE + replay + SSE green. A family row: a later Gemini 4 id
        -- inherits the shape that cannot 400 (no MINIMAL, no off). Carbon stops at high.
        { match = "gemini-4", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- Gemini 3 (thinkingLevel). Pro has no "minimal" floor; flash variants do.
        { match = "gemini-3.1-pro-preview", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- gemini-3.8-flash (battery 2026-09-28, paid key): the 3.7 shape. MINIMAL
        -- rejected, low/medium/high OK, thinks by default (934 thought tokens bare),
        -- temp free, tools + ANY/NONE + replay + SSE green, grounding green.
        { match = "gemini-3.8-flash", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- gemini-3.7-flash (full free-key battery 2026-08-15): pro-shaped, NOT a 3.6
        -- mirror — thinkingLevel MINIMAL is REJECTED ("not supported for this model");
        -- low/medium/high probed OK, default thinking ON (362 thought tokens bare),
        -- temp free, tools + gather/final modes + replay + SSE all green.
        { match = "gemini-3.7-flash", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- gemini-3.6-flash mirrors the 3.5-flash effort profile.
        -- flash-lite MUST precede gemini-3.5-flash (prefix match: "gemini-3.5-flash" would
        -- otherwise swallow "gemini-3.5-flash-lite").
        -- flash-lite variants do NOT think by default (probed 2026-07-25 via model_audit:
        -- bare math prompt → thoughtsTokenCount=0 on 3.5-flash-lite AND 3.1-flash-lite,
        -- vs 729 on 3.5-flash — the earlier "mirrors flash exactly" note was wrong about
        -- the default). Effort levels still work; gated shape like gpt-5.6.
        { match = "gemini-3.6-flash", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "minimal" }, maximum = { option = "high" } } },
        { match = "gemini-3.5-flash-lite", axis = "effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        { match = "gemini-3.5-flash", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "minimal" }, maximum = { option = "high" } } },
        { match = "gemini-3.1-flash-lite", axis = "effort", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        -- Gemini 2.5 (thinkingBudget): flash/pro think by default (dynamic), can
        -- disable via 0. flash-lite is OFF by default (Google docs + live recheck
        -- 2026-08-14: 0 thought tokens on the math prompt — same class as the
        -- 3.5/3.1 lite correction of 2026-07-25); thinking opt-in via budget.
        -- flash-lite listed before flash so the more-specific id matches first.
        { match = "gemini-2.5-flash-lite", axis = "budget", default_state = "off",
          can_disable = true, can_enable = true,
          options = { "dynamic", "low", "medium", "high", "max" }, default_option = "dynamic",
          budget_map = { dynamic = -1, low = 1024, medium = 8192, high = 16384, max = 24576 },
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "gemini-2.5-pro", axis = "budget", default_state = "on",
          can_disable = true, can_enable = true,
          options = { "dynamic", "low", "medium", "high", "max" }, default_option = "dynamic",
          budget_map = { dynamic = -1, low = 1024, medium = 8192, high = 16384, max = 24576 },
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "gemini-2.5-flash", axis = "budget", default_state = "on",
          can_disable = true, can_enable = true,
          options = { "dynamic", "low", "medium", "high", "max" }, default_option = "dynamic",
          budget_map = { dynamic = -1, low = 1024, medium = 8192, high = 16384, max = 24576 },
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- FAMILY FALLBACK (item 19a): a new gemini-3.x id inherits the effort
        -- profile with the option subset both pro and flash accept (no "minimal" —
        -- pro rejects it). "gemini-4" the same for the Gemini 4 line.
        { match = "gemini-3", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "gemini-4", axis = "effort", default_state = "on",
          can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
    },
    zai = {
        -- glm-5.3 / -flash / -flashx (probed 2026-09-28): thinking ALWAYS on —
        -- thinking.type "disabled" is rejected ("please use low, high, or max"), so
        -- the glm-5 entry below (disable accepted) must not catch them. The effort
        -- values ride top-level reasoning_effort (low/high/max; medium rejected),
        -- which zai.lua does not send yet: binary with no off. Any temperature is
        -- accepted while it thinks (0.0 to 2.0 probed), so no needs_temp_1, and the
        -- stances send nothing (sending thinking=enabled makes zai.lua force 1.0).
        { match = "glm-5.3", axis = "binary", default_state = "on", can_disable = false, can_enable = true,
          stance_map = {} },
        -- glm-5.4 (battery 2026-12-08): the glm-5.3 shape ("This model always engages in
        -- thinking and cannot be disabled; please use low, high, or max"), any temperature.
        { match = "glm-5.4", axis = "binary", default_state = "on", can_disable = false, can_enable = true,
          stance_map = {} },
        -- GLM-4.5+: thinking on by default, disableable; temp must be 1.0 when on.
        -- glm-5.2 first so it wins over the generic "glm-5" prefix below.
        { match = "glm-5.2", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          needs_temp_1 = true, stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "glm-5.1", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          needs_temp_1 = true, stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "glm-5-turbo", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          needs_temp_1 = true, stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "glm-5", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          needs_temp_1 = true, stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "glm-4.7", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          needs_temp_1 = true, stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "glm-4.7-flash", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          needs_temp_1 = true, stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        -- (No bare "glm" family fallback — pre-4.5 ids like glm-4-plus don't think;
        -- "glm-5" above already covers 5.x minors.)
    },
    kimi = {
        -- kimi-k2.6 international (probed 2026-08-15): thinks by DEFAULT
        -- (311 reasoning tokens bare), disable works via thinking
        -- {type="disabled"} (reasoning tokens → 1). The resolver emits the
        -- neutral kimi_thinking param only on an explicit OFF (on = the API
        -- default, nothing sent); kimi.lua translates + drops temperature.
        -- The China-only -thinking/-turbo ids deliberately get no profile
        -- (unknown/unprobeable) — they resolve to passthrough.
        { match = "kimi-k2.6", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        -- K3.1 Pro thinks by default; its switch was not exercised (battery 2026-11-06)
        { match = "kimi-k3.1-pro", axis = "none", default_state = "on", can_disable = false, can_enable = false },
        -- kimi-k3 (probed 2026-09-28): the same shape (229 reasoning tokens bare on a
        -- harder prompt, thinking {type="disabled"} honoured).
        { match = "kimi-k3", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
    },
    qwen = {
        -- Probed 2026-09-28 and 2026-10-14 (DashScope international): the 3.8 and 3.5
        -- families and qwen3.7-plus reason by DEFAULT; enable_thinking=false turns it
        -- off (the battery's off leg: no reasoning on the math prompt). The resolver
        -- emits api_params.qwen_thinking only for off (on = the API default); qwen.lua
        -- translates it (B368). (qwen3-max, retired 2026-10-10, did not reason by
        -- default: no profile.)
        -- (Trailing "-": prefixMatch leaves "." unescaped, so a bare "qwen3.8" would
        -- also catch qwen3-8b.)
        { match = "deepseek-v4.1-flash-1017", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },   -- battery 2026-11-06
        { match = "kimi-k3.1-pro", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },   -- battery 2026-11-18
        -- qwen4-max (2026-11-16; battery 2026-11-18): a few reasoning tokens on the bare
        -- request, enable_thinking on and off accepted
        { match = "qwen4-", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "qwen3.8-", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "qwen3.7-", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "qwen3.5-", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
    },
    openrouter = {
        -- OpenRouter is a meta-provider: reasoning-disable support varies by backend, so
        -- families are matched before the catch-all (first match wins). Reasoning-MANDATORY
        -- backends reject reasoning.enabled=false (verified 2026-07-24: google/gemini-3* →
        -- "Reasoning is mandatory for this endpoint and cannot be disabled"; effort dial
        -- still works — low=284 vs high=816 reasoning tokens). These carry can_disable=false
        -- so the minimal stance resolves to lowest EFFORT, never an (illegal) hard off.
        { match = "google/gemini-3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- google/gemini-4-argon (battery 2026-10-14): mandatory as well; the gemini-3 shape.
        { match = "google/gemini-4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "openai/gpt-5.5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- Probed 2026-09-28 (every effort value accepted; OpenRouter normalizes them).
        -- Reasoning-MANDATORY: Opus 5.5, Fable 5.1 and GPT-6 Astra refuse none and
        -- enabled=false. Fable 5.1 still reasons only when asked (its direct API
        -- default), so its off is "send nothing" (can_disable + the openrouter wire's
        -- default-off rule). GPT-6 sol/luna reason by default and accept off.
        { match = "anthropic/claude-opus-5.5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        -- Opus 5.6 and Sonnet 5.6 (batteries 2026-12-22): "Reasoning is mandatory for
        -- this endpoint and cannot be disabled" for none and enabled=false; minimal..max
        -- accepted, 128K out. The catch-all below sent enabled=false on Minimal and for
        -- an action's off.
        { match = "anthropic/claude-opus-5.6", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        { match = "anthropic/claude-sonnet-5.6", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        { match = "anthropic/claude-fable-5.1", axis = "effort", default_state = "off", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- Sonnet 5.5 (probed 2026-09-29): mandatory here (none and enabled=false
        -- refused). Thinks unasked on a hard prompt (309 reasoning tokens with nothing
        -- sent); low thought for 0 on the same prompt. The catch-all below would send
        -- enabled=false on Minimal.
        { match = "anthropic/claude-sonnet-5.5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        -- Fable 5 (always thinks on its own API): enabled=false 400s "Reasoning is
        -- mandatory" here (probed 2026-09-28); the catch-all sent it on Minimal.
        -- After fable-5.1, which this prefix would otherwise catch.
        { match = "anthropic/claude-fable-5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        -- Haiku 5.5 (battery 2026-10-08): reasons by default as on its own API, and
        -- unlike Sonnet 5.5 here it turns off (none and enabled=false accepted); every
        -- effort accepted. The catch-all would read it as off by default and cap at high.
        { match = "anthropic/claude-haiku-5.5", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "openai/gpt-6-astra", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { option = "xhigh" } } },
        -- GPT-6.1 Sol here too (battery 2026-09-30): "Reasoning is mandatory" for
        -- effort none and enabled=false; the direct shape, as on astra.
        { match = "openai/gpt-6.1-terra", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } } },   -- battery 2026-11-06: off = none
        { match = "openai/gpt-6.1-", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { option = "xhigh" } } },
        -- GPT-6.2 Sol and Astra (batteries 2026-11-18): "Reasoning is mandatory" for
        -- effort none and enabled=false, as on their own API.
        { match = "openai/gpt-6.2-", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { option = "xhigh" } } },
        -- GPT-6.3 Astra (battery 2026-12-16): "Reasoning is mandatory" here too.
        { match = "openai/gpt-6.3-", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { option = "xhigh" } } },
        { match = "openai/gpt-6", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "medium",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } } },
        -- gpt-oss 120b/20b (recheck 2026-09-29): "Reasoning is mandatory" for
        -- enabled=false and none, so the catch-all's Minimal 400ed; minimal/low accepted.
        { match = "openai/gpt-oss", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- Mirrors that reason by default (batteries 2026-09-28): GLM-5.3 is mandatory
        -- here too; the others accept off. Before these rows the catch-all below
        -- reported them off by default (the recheck's drift on deepseek-v4-pro).
        { match = "z-ai/glm-5.3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- GLM-5.4 (battery 2026-12-08): mandatory here as on Z.AI's own API; every effort
        -- value accepted (OpenRouter normalizes them), the 5.3 row's set offered.
        { match = "z-ai/glm-5.4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- Grok 4.7 and 4.6: "Reasoning is mandatory" for enabled=false and effort none
        -- (probed 2026-09-28; the catch-all sent enabled=false on Minimal). 4.3 and
        -- 4.20 accept off, so this is not a grok-4 family row.
        { match = "x-ai/grok-4.7", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "x-ai/grok-4.6", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- Grok 4.3 reasons by default here since (recheck 2026-12-08: drift from the
        -- catch-all's off); it still turns off, so the catch-all's off is kept.
        { match = "x-ai/grok-4.3", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        { match = "moonshotai/kimi-k3", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        -- Mistral Large 4 (battery 2026-11-06): reasons by default; "none" refused, low..max accepted here;
        -- the model's own axis is low/medium/high (the OpenCode door), so that is what we offer
        { match = "mistralai/mistral-large-4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- deepseek/deepseek-v4-flash showed no default reasoning here until the recheck of
        -- 2026-12-08, which found it reasoning unasked: its own row, off still accepted.
        { match = "deepseek/deepseek-v4-flash", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        { match = "deepseek/deepseek-v4-pro", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        { match = "deepseek/deepseek-v4.1-", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        { match = "minimax/minimax-m3", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        -- qwen/qwen4-max (battery 2026-11-18): reasons by default; effort none and
        -- enabled=false accepted, every effort value accepted (OpenRouter normalizes them).
        { match = "qwen/qwen4-", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        -- qwen/qwen3.8-max-0902 (battery 2026-10-14): "Reasoning is mandatory" for effort
        -- none and enabled=false, unlike 3.8-flash below.
        { match = "qwen/qwen3.8-max", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "qwen/qwen3.8-", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        -- Perplexity: ONLY sonar-reasoning* models reason; the plain sonar/sonar-pro
        -- rows below stop them falling through to the effort catch-all (their
        -- endpoints report no `reasoning` — a whole-vendor "perplexity/" prefix
        -- wrongly gave sonar-pro a reasoning dial; caught by model_audit 2026-07-25).
        { match = "perplexity/sonar-reasoning", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "perplexity/", axis = "none" },
        -- Catch-all: disable-CAPABLE backends (deepseek, gpt-5.4/5.6, claude, glm, …).
        -- off emits reasoning.enabled=false (verified: deepseek/deepseek-v4-flash → 0 tokens).
        -- generic=true: derived metadata saying the backend model has NO reasoning
        -- (supported_parameters without "reasoning") downgrades this to passthrough.
        { match = "", generic = true, axis = "effort", default_state = "off", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
    },
    requesty = {
        -- Same meta-provider caveat as openrouter (mirrors it; forwards to the same backends).
        { match = "google/gemini-3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "openai/gpt-5.5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "medium",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- Claude 5.x ids that refuse a thinking disable on their own API and refuse
        -- enabled=false through OpenRouter (probed 2026-09-28/29); requesty.lua sends
        -- that same shape, so they mirror the OpenRouter rows (no key: unprobed here).
        -- Fable 5.1 thinks only when asked: its off sends nothing (the requesty wire's
        -- default-off rule). Ids as Requesty's catalog spells them (2026-09-29).
        { match = "anthropic/claude-sonnet-5-5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        { match = "anthropic/claude-opus-5-5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        -- Sonnet 5.6 and Opus 5.6 mirror their OpenRouter rows (batteries there
        -- 2026-12-22: enabled=false refused; unprobed here). Ids as Requesty's catalog
        -- spells them (2026-12-22).
        { match = "anthropic/claude-sonnet-5-6", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        { match = "anthropic/claude-opus-5-6", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        { match = "anthropic/claude-fable-5.1", axis = "effort", default_state = "off", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- After fable-5.1: this prefix would otherwise catch it.
        { match = "anthropic/claude-fable-5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "max" } } },
        -- Haiku 5.5 mirrors the OpenRouter row (enabled=false accepted there; unprobed here).
        { match = "anthropic/claude-haiku-5-5", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- Same sonar split as openrouter (requesty uses "perplexity/" ids too).
        { match = "perplexity/sonar-reasoning", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "perplexity/", axis = "none" },
        { match = "", generic = true, axis = "effort", default_state = "off", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
    },
    nvidia = {
        -- battery 2026-11-06: Bolt showed no reasoning on either prompt (the gateway
        -- accepts every effort value silently); Step 5 returns reasoning_content
        { match = "nvidia/nemotron-3.5-bolt", axis = "none", default_state = "off", can_disable = false, can_enable = false },
        { match = "stepfun-ai/step-5", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- Probed 2026-08-20: on by default (reasoning_content present with no
        -- param), effort honoured, and reasoning_effort="none" fully disables.
        { match = "nvidia/nemotron-3", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- mistralai/mistral-large-4-1t-a52b (battery 2026-11-18): reasons by default;
        -- effort low/medium/high accepted, "none", "minimal", "xhigh" and "max" refused
        -- ("Invalid request"), so no off. (openai/gpt-oss-20b, the same shape, reached
        -- its end of life 2026-11-18: its row left with it.)
        { match = "mistralai/mistral-large-4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
    },
    groq = {
        -- Both gpt-oss entries probed live 2026-09-07: default ON, effort
        -- low/medium/high, no off (matches the stanzas below).
        { match = "openai/gpt-oss-120b", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "openai/gpt-oss-20b", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "qwen/qwen3-32b", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- qwen/qwen3.8-27b (probed 2026-09-28): no reasoning with nothing sent, so
        -- off = send nothing; low/medium/high accepted (minimal/xhigh/max rejected).
        { match = "qwen/qwen3.8-27b", axis = "effort", default_state = "off", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
    },
    together = {
        -- Batteries 2026-12-08 (funded key): all four reason by default and turn off with
        -- effort "none" (applyReasoningParams sends the off_option). V4.1 Flash refuses
        -- minimal and medium ("reasoning_effort must be low, high, xhigh, max"); its 1017
        -- build, GLM-5.2 and Kimi K3.1 Pro take minimal..max. The -1017 row first: the
        -- bare id's prefix would catch it.
        { match = "deepseek-ai/DeepSeek-V4.1-Flash-1017", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "deepseek-ai/DeepSeek-V4.1-Flash", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "zai-org/GLM-5.2", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "moonshotai/Kimi-K3.1-Pro", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- Retired here 2026-12-08 (V4-Pro-0813 leaves Together's serverless catalog 2026-12-09;
        -- a saved pick moves via _retired). The prefix covered the dated -0813 id.
        { match = "deepseek-ai/DeepSeek-V4-Pro", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "Qwen/Qwen3.5-397B-A17B", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "Qwen/Qwen3-235B-A22B", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
    },
    fireworks = {
        -- Probed live 2026-08-15 (all six serving ids): every model reasons by
        -- DEFAULT (reasoning_content present bare). The gpt-oss pair accepts
        -- effort low/medium/high ONLY ("none"/"xhigh"/"max" rejected at the
        -- model layer — cannot disable, same shape as groq's gpt-oss entries);
        -- every other model accepts none..max, so the generic catch-all below
        -- is disableable with the full ladder. Catch-all matches future
        -- fireworks ids too; generic=true yields to derived no-reasoning
        -- metadata should one turn up without reasoning.
        { match = "accounts/fireworks/models/gpt-oss", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- GLM-5.3 (probed 2026-09-28, model + flash + the fast router): thinking-only,
        -- "none" rejected ("disabling thinking is not supported"), so the catch-all's
        -- off would 400 on the Minimal stance.
        { match = "accounts/fireworks/models/glm-5p3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "max" } } },
        { match = "accounts/fireworks/routers/glm-5p3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "max" } } },
        { match = "accounts/fireworks/", axis = "effort", default_state = "on", can_disable = true, can_enable = true, generic = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
    },
    opencode = {
        -- Probed live 2026-09-05 (Zen key, chat door, reasoning_effort wire):
        -- every seed model reasons by DEFAULT. GLM rejects "none" AND "minimal"
        -- (cannot disable; low..max only — the glm- family entry covers the
        -- older 5.x ids "All Models at…" brings in). deepseek-v4-flash + kimi-k3
        -- accept minimal..max and "none"; deepseek-v4-pro, kimi-k2.6 and both
        -- minimax accept low..max and "none". NO provider-wide catch-all on
        -- purpose: an unprobed id (GPT/Claude/Gemini ids from the Zen list, a
        -- future model) resolves to axis "none" = nothing on the wire, which is
        -- always safe; a catch-all's "none" would 400 on a GLM-like backend.
        -- Battery 2026-10-20 (the new Zen key, the eight listed ids): kimi-k3 now
        -- refuses minimal, medium and xhigh (low/high/max and "none" stay);
        -- Mistral Large 4 (battery 2026-11-06): low/medium/high only; none, minimal, xhigh and max refused
        { match = "mistral-large-4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "medium",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "high" } } },
        -- deepseek-v4.1-flash and deepseek-v4-pro take minimal; glm-5.3 and
        -- glm-5.3-flash take minimal too (still never "none"), hence the glm-5.3
        -- entry before the family one.
        { match = "glm-5.3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "max" } } },
        { match = "glm-", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        { match = "deepseek-v4-flash", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "kimi-k3", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "high", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "deepseek-v4-pro", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "kimi-k2.", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "minimax-m", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- Second sweep 2026-09-05 (Zen endpoint): deepseek-v4-flash-vision-exp
        -- shares the deepseek-v4-flash entry above (same facts, prefix match);
        -- glm-5.2/5.1/5 ride the glm- family; minimax-m2.5 the minimax-m one.
        { match = "qwen3.6-plus", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } } },
        { match = "qwen3.5-plus", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } } },
        { match = "nemotron-3.5-lightning-free", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- Third sweep 2026-09-28: both reason by default and take none + low..max
        -- ("minimal" rejected then; v4.1-flash took it on 2026-10-20).
        -- ("deepseek-v4-flash" above does not prefix-match the dotted v4.1 id.)
        { match = "deepseek-v4.1-flash", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "qwen3.8-max", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- B368 (battery 2026-10-14): reasons by default, takes minimal..max, and
        -- "none" turns the thinking off (checked against the reply, on 3.8-max too).
        { match = "qwen3.8-flash", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
    },
    opencode_go = {
        -- Probed live 2026-09-05 on the GO endpoint (reasoning_effort wire).
        -- Facts differ from Zen for the SAME ids (different backends), hence
        -- a separate table. Specific entries before family entries (prefix
        -- match, first wins). No provider-wide catch-all: an unprobed id
        -- (the opt-in ones, a future model) sends nothing = always safe.
        -- Temperature: qwen*, mimo*, longcat reject 2.0 (no per-model max
        -- shape exists; the plugin default is 0.7 — recorded, not clamped).
        { match = "glm-5.3-flash", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "high", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        { match = "glm-5.3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "max" } } },
        { match = "glm-", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        { match = "minimax-m2.5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "max" } } },
        { match = "mimo-v2.5", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        { match = "qwen3.6-plus", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } } },
        { match = "qwen3.7-", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } } },
        { match = "qwen3.5-plus", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "xhigh" } } },
        -- Full ladder + "none": kimi-k3, kimi-k2.6, minimax-m3, qwen3.8-*, hy4-preview, hy3,
        -- longcat-2.0, deepseek-v4-flash-vision-exp
        { match = "kimi-k", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "minimax-m3", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "qwen3.8-", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "hy", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "longcat-2.0", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "deepseek-v4-flash-vision-exp", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
    },
    a2agent = {
        -- Probed live 2026-09-27 (#108). The gateway answers 200 to values
        -- some backends ignore, so every control was checked against the
        -- reply (reasoning present or absent), not the status code. Off is
        -- thinking={type="disabled"} on every model that can turn off
        -- (a2agent.lua); effort "none" leaves deepseek-v4-flash and MiniMax-M3
        -- thinking. Longer ids before their prefixes (first match wins). No
        -- provider-wide catch-all: an unprobed id sends nothing, always safe.
        -- Temperature: the qwen ids reject 2.0 (recorded, not clamped, the
        -- opencode_go precedent); kimi-k3 is forced to 1.0 in the table above.
        { match = "deepseek-v4.1-flash-1017", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },   -- battery 2026-11-06
        { match = "deepseek-v4.1-flash", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- Any reasoning_effort (even "none" or an invalid value) turns thinking
        -- on at one depth: a switch. With nothing sent, the gateway reasons on
        -- some requests and not others (4 of 5 probes off, the 2026-09-27
        -- device run on), so the default is recorded "off" and Maximum sends
        -- an explicit enable instead of trusting it.
        -- reasons by default (recheck 2026-11-06 DRIFT; was "off" since the 2026-09-27 battery)
        { match = "deepseek-v4-flash", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        -- Reasons by default; no clear effect of the level on the reply, so a
        -- switch like the direct DeepSeek API.
        { match = "deepseek-v4-pro", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        -- GLM always thinks and refuses every disable (effort "none", thinking
        -- disabled, enable_thinking false); only low/high/max pass. Covers
        -- glm-5.3-flash (same facts).
        { match = "glm-5.3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "high", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        { match = "kimi-k3", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "qwen3.8-", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- qwen4-max (battery 2026-11-18): reasons by default, every effort value answers
        -- 200. Its off (thinking disabled, this gateway's switch) was not checked
        -- against the reply, so the row never sends one: Minimal = the lowest effort.
        { match = "qwen4-", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "max" } } },
        -- Reasoning arrives as <think> tags; reasoning_effort is ignored and
        -- thinking={type="enabled"} is refused (allowed: adaptive, disabled),
        -- so on = the default (nothing sent), off = thinking disabled.
        -- M4 (battery 2026-12-08) the same: "requires adaptive thinking; reasoning effort none
        -- is not supported", minimal..max accepted (MiniMax's own API cannot turn it off either)
        { match = "MiniMax-M4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "max" } } },
        -- M3.1 Flash requires adaptive thinking: "none" refused, minimal..max accepted (battery 2026-11-06)
        { match = "MiniMax-M3.1-Flash", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "max" } } },
        { match = "MiniMax-M3", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
    },
    nanogpt = {
        -- Measured 2026-12-24 (B888), every setting twice by the thinking tokens it
        -- cost: the gateway answers 200 to an off some models ignore (they go on
        -- thinking and only the text of it is left out). A row says off only where
        -- nothing was thought. No provider-wide catch-all: an unmeasured id sends
        -- nothing, always safe. nanogpt.lua writes the wire.
        -- GLM always thinks: the Flash refuses every off, 5.4 ignores it.
        { match = "z-ai/glm-5.3-flash", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "high", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        { match = "z-ai/glm-5.4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "high", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        -- Haiku 5.5 thinks when the question asks for it; its off is the bare switch
        -- (no off_option), "none" is refused.
        { match = "anthropic/claude-haiku-5.5", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        -- Sonnet 5.6: "none" refused, the switch ignored (as mandatory as on its own API).
        { match = "anthropic/claude-sonnet-5.6", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        -- Thinks only when asked, at any level.
        { match = "deepseek/deepseek-v4.1-flash-1214", axis = "effort", default_state = "off", can_disable = true, can_enable = true,
          options = { "low", "high", "max" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
        { match = "openai/gpt-6.1-terra", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "medium", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "max" } } },
    },
    -- The next two are written from the providers' own pages (read 2026-12-27,
    -- docs/model_onboarding_plan.md 12.1): nobody has tried them. `wire` is how the
    -- request says it (koassistant/api/openai_compatible.lua). A refusal corrects
    -- a row for its model (ModelOverrides.learned), and the list Cerebras publishes
    -- names no levels, so its rows come before it (baseReasoningProfile).
    cerebras = {
        { match = "gpt-oss-120b", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "medium", wire = "effort",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "high" } } },
        { match = "qwen-3.8-27b", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high", off_option = "none", wire = "effort",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
    },
    sambanova = {
        -- From its pages on models, on function calling and on text generation (read
        -- 2026-12-27): GLM-5.3 takes low, high and max, max by default; Gemma is quiet
        -- until its switch is on (`stated`: so off is said by sending nothing).
        -- MiniMax-M3.1-Flash as at MiniMax.
        { match = "gpt-oss-120b", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "medium", wire = "effort",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "high" } } },
        { match = "GLM-5.3", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "high", "max" }, default_option = "max", wire = "effort",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        { match = "gemma-4-31B-it", axis = "binary", default_state = "off", can_disable = true, can_enable = true,
          wire = "enable_thinking", stated = true,
          stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
        { match = "MiniMax-M3.1-Flash", axis = "none", default_state = "on", can_disable = false, can_enable = false },
    },
    minimax = {
        { match = "MiniMax-M4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high", "xhigh", "max" }, default_option = "max", wire = "effort",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "max" } } },
        -- Always reasons (its own refusal through A2Agent, 2026-11-06); whether it takes
        -- a level here, no page says. Before M3, whose name it starts with.
        { match = "MiniMax-M3.1-Flash", axis = "none", default_state = "on", can_disable = false, can_enable = false },
        { match = "MiniMax-M3", axis = "binary", default_state = "on", can_disable = true, can_enable = true,
          wire = "thinking", stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } },
    },
    xai = {
        -- grok-4.7 (probed 2026-09-28): the grok-4.6 shape — reasons by default,
        -- effort "none" and "max" REJECTED, minimal..xhigh accepted.
        { match = "grok-4.7", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "xhigh" } } },
        -- grok-4.6 (probed 2026-08-14): reasons by default, effort "none" REJECTED
        -- (cannot disable — unlike 4.5/4.3, so the family fallback's off_option would
        -- 400 on the Minimal stance); ladder gains minimal + xhigh, "max" rejected.
        { match = "grok-4.6", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "xhigh" } } },
        -- grok-4.5 (recheck 2026-09-29): effort "none" now REJECTED ("does not support
        -- reasoning_effort value none", so the Minimal stance 400ed), minimal..xhigh
        -- accepted, max rejected: the grok-4.6 shape.
        { match = "grok-4.5", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "minimal", "low", "medium", "high", "xhigh" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "minimal" }, maximum = { state = "on", option = "xhigh" } } },
        -- grok-4.3: reasons by default, disableable via effort "none".
        { match = "grok-4.3", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
        -- grok-4.20-0309-reasoning (recheck 2026-09-29): refuses reasoningEffort outright
        -- ("does not support parameter reasoningEffort", so Minimal 400ed) and reasons
        -- by default: always-on with no knob, like grok-build.
        { match = "grok-4.20-0309-reasoning", axis = "none", default_state = "on",
          can_disable = false, can_enable = false },
        -- Shim: the bare grok-4.20-0309 slug is NON-reasoning — must sit before the
        -- family fallback below or it would inherit an effort profile it rejects.
        { match = "grok-4.20-0309", axis = "none", default_state = "off",
          can_disable = false, can_enable = false },
        -- grok-build: thinks by default but rejects EVERY reasoningEffort value
        -- (probe 2026-08-14) — always-on with no knob, magistral-style shape.
        { match = "grok-build", axis = "none", default_state = "on",
          can_disable = false, can_enable = false },
        -- FAMILY FALLBACK (item 19a): new grok-4.x ids inherit the effort profile.
        { match = "grok-4", axis = "effort", default_state = "on", can_disable = true, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high", off_option = "none",
          stance_map = { minimal = { state = "off" }, maximum = { state = "on", option = "high" } } },
    },
    perplexity = {
        -- Always-on (web-grounded); effort only, cannot fully disable. Retired
        -- Sonar ids (B078): see the capabilities entry for why they stay.
        { match = "sonar-reasoning-pro", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        { match = "sonar-deep-research", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
        -- FAMILY FALLBACK (item 19a): covers bare sonar-reasoning + future variants.
        { match = "sonar-reasoning", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { option = "low" }, maximum = { option = "high" } } },
    },
    mistral = {
        -- Magistral: always thinks, no control (extraction only).
        -- ("magistral" = family fallback, item 19a)
        -- Large 4 (B894, eight requests on Mistral's own API 2026-12-16): reasoning_effort
        -- low, medium and high accepted, "none" refused (the refusal names the three);
        -- output tokens for one short question: not sent 220 to 253, high 283, medium 134,
        -- low 90 to 92, so nothing sent behaves as high. It cannot stop thinking: Minimal
        -- is low. The battery of 2026-11-06 had recorded no controls. mistral-large-latest
        -- is Large 4 (recheck 2026-12-08) and took the same values that day.
        { match = "mistral-large-4", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "high" } } },
        { match = "mistral-large-latest", axis = "effort", default_state = "on", can_disable = false, can_enable = true,
          options = { "low", "medium", "high" }, default_option = "high",
          stance_map = { minimal = { state = "on", option = "low" }, maximum = { state = "on", option = "high" } } },
        { match = "magistral-medium", axis = "none", default_state = "on", can_disable = false, can_enable = false },
        { match = "magistral-small", axis = "none", default_state = "on", can_disable = false, can_enable = false },
        { match = "magistral", axis = "none", default_state = "on", can_disable = false, can_enable = false },
    },
}

-- What a model the plugin does not list is taken to be (B953). A row above and a
-- capability list entry are prefix-matched so that a dated snapshot follows its
-- model, but the same match hands a NEW release the row of an older model whose
-- name it starts with: "claude-opus-5-6" read the row of "claude-opus-5", two
-- releases back, and went out with thinking "disabled" and a forced tool call,
-- both of which it refuses (2026-12-22). For a provider named here, an id of its
-- family that is neither a listed id nor a dated snapshot of one
-- (ModelConstraints.isListed) resolves to this entry instead, in getReasoningProfile
-- and supportsCapability alike, after the reader's own custom_models.lua.
--
-- The entry is the SAFE SET, never a guess at the model's real limits: what it
-- sends without the reader picking it (the thinking mode, the effort that stands
-- for "off", the tool choice, no sampling parameters) is accepted by every model
-- of the family released in the last year, and the efforts it offers as picks
-- are those of the family's newer models. A model that could do more loses a
-- little (it thinks at the lowest effort where it could have been off); a model
-- read through an old row is refused outright.
--   family        prefix every id of the family starts with
--   capabilities  capability name -> true/false; a capability not named here keeps
--                 coming from the lists above (tools)
--   profile       the reasoning profile (`unlisted = true` tells it from a row)
ModelConstraints.unlisted = {
    -- Claude, on Anthropic's own API (its model list of 2026-12-22, and the
    -- batteries behind the rows above): every model since Opus 4.6 takes
    -- thinking "adaptive" with effort "low", every model since Opus 4.7 the five
    -- efforts, and omitting temperature and sending tool_choice "auto" are
    -- accepted everywhere. Of the six releases since Opus 5.5 (2026-09) five
    -- refuse thinking "disabled" (all but Haiku 5.5), four of those "between_tools"
    -- as well (all but Sonnet 5.5), and the same five refuse a forced tool call;
    -- since Opus 4.7 all refuse temperature. So: thinking stays on and "off"
    -- becomes the lowest effort, no forced tool call, no sampling parameters, no
    -- budget mode. The two newest send their reasoning's summary only when it is
    -- over, so a streamed answer asks for a running count of it as well.
    anthropic = {
        family = "claude",
        -- The family's ids from before adaptive thinking (Claude 4.5 and earlier;
        -- Haiku 4.5 has a row above). They refuse what the entry sends, so they
        -- are never given it and resolve as they always did: nothing sent about
        -- thinking, the reader's temperature. Of these Anthropic still serves Opus
        -- 4.5 alone, until 2027-01-22 (its list of 2026-12-22), and a pick of that
        -- one goes out as its replacement (ModelLists._retired); a server of the
        -- reader's own may serve any of them.
        -- `older` = a generation, every id that goes on from the name with "-" or
        -- "."; `older_ids` = one model, its id and its dated forms.
        older = { "claude-1", "claude-2", "claude-3", "claude-instant" },
        older_ids = { "claude-opus-4", "claude-sonnet-4", "claude-opus-4-0", "claude-sonnet-4-0",
            "claude-opus-4-1", "claude-sonnet-4-5", "claude-opus-4-5" },
        capabilities = {
            adaptive_thinking = true,
            no_sampling_params = true,
            no_forced_tool_choice = true,
            extended_thinking = false,
            late_thinking_summary = true,
        },
        profile = { match = "claude", unlisted = true,
            axis = "adaptive_effort", default_state = "on",
            can_disable = false, can_enable = true,
            options = { "low", "medium", "high", "xhigh", "max" }, default_option = "high",
            stance_map = { minimal = { option = "low" }, maximum = { state = "on", option = "max" } },
            needs_no_sampling = true },
    },
}

--------------------------------------------------------------------------------
-- Which models read pictures (B085)
--------------------------------------------------------------------------------
-- A question of the model, hardly ever of the provider: the same names are
-- served everywhere. So the table names models, without the provider, and
-- ModelConstraints.readsPictures looks a name up in it. Nearly every current
-- model reads pictures; the rows of the second list are the ones that take
-- text alone.
--
-- Sources, all read 2026-12-22: OpenRouter's public list (489 models) and the
-- providers' own lists that state it (Anthropic, DeepSeek, Fireworks, Groq, Kimi,
-- Mistral, OpenCode Zen and Go, Cohere). tests/model_audit.lua --vision sends a
-- picture and compares.
--
-- A model that is in neither list is UNKNOWN, never text-only: it is sent the
-- picture, and a provider that refuses it teaches the plugin (ModelOverrides.learned).
--   reads      matches every id that starts with the name
--   text_only  matches the name itself or the name followed by "-", "_" or "@",
--              so that "glm-5.3" says nothing about a "glm-5.3v" or a "glm-5.35"
-- The longest name that matches decides ("glm-5.3-flash" over "glm-5.3").
ModelConstraints.picture_models = {
    reads = {
        "claude", "gemini",
        "gpt-4o", "gpt-4.1", "gpt-4-turbo", "chatgpt-4o", "gpt-5", "gpt-6", "gpt-chat", "o1", "o3", "o4",
        "grok-4", "grok-build",
        "deepseek-v4.1", "deepseek-v4-1", "deepseek-flash",
        "glm-5.4", "glm-5.3-flash", "glm-4.5v", "glm-4.6v", "glm-5v",
        "kimi-k2.5", "kimi-k2.6", "kimi-k2.7", "kimi-k3", "kimi-latest",
        "minimax-m3", "minimax-m4",
        "qwen3.5", "qwen3.6", "qwen3.7-plus", "qwen3.7-flash", "qwen3.8", "qwen-3.8", "qwen4",
        "mistral-large", "mistral-medium", "mistral-small", "mistral-5", "ministral", "magistral", "pixtral",
        "gemma-3", "gemma3", "gemma-4", "gemma4",
        "llama-4", "llama4", "llama-guard-4", "llama-3.2-11b", "llama-3.2-90b",
        "command-a-plus", "command-a-vision",
        "sonar",
        "nova-pro", "nova-lite", "nova-premier", "nova-2-lite",
        "seed-2.0-lite", "seed-2.0-mini", "seed-2-1", "doubao-seed-2-",
        "hy4", "step-5", "step-3.7", "mimo-v2.6", "longcat-2.5", "inkling", "muse-", "ember-1",
        "nemotron-3.5-super-vl",
    },
    text_only = {
        "gpt-oss", "gpt-3.5", "o1-mini", "o3-mini", "gpt-5.3-codex-spark", "gpt-6.2-cyber",
        "deepseek-v4", "deepseek-v3", "deepseek-v3.1", "deepseek-v3.2", "deepseek-chat",
        "deepseek-reasoner", "deepseek-r1", "deepseek-coder",
        "glm-5.3", "glm-5.2", "glm-5.1", "glm-5", "glm-4.7", "glm-4.6", "glm-4.5",
        "kimi-k2",
        "minimax-m2", "minimax-m2.1", "minimax-m2.5", "minimax-m2.7",
        "qwen3", "qwen3-coder", "qwen3.7-max", "qwen3.8-2.4t", "qwen2.5", "qwen-2.5", "qwq",
        "qwen-plus", "qwen-flash",
        "mistral-nemo", "mistral-7b", "mistral-large-2407", "mistral-large-2411",
        "mistral-small-24b", "codestral", "voxtral", "mixtral",
        "llama3", "llama3.1", "llama3.2", "llama3.3", "llama-3.1", "llama-3.2", "llama-3.3",
        "gemma-2", "gemma2", "phi-4", "phi4", "tinyllama",
        "command-a", "command-r", "command-r7b",
        "sonar-deep-research",
        "nova-micro",
        "nemotron-3-ultra", "nemotron-3-super", "nemotron-3-nano", "nemotron-nano-3",
        "nemotron-3.5-lightning", "nemotron-lightning-3.5",
    },
    -- A name that says it itself, wherever it comes in the id ("qwen3-vl-8b",
    -- "llama3.2-vision", "nemotron-3-nano-omni-30b", "qwen2.5vl")
    says_so = { "vision", "-vl", "vl-", "vl$", "omni", "llava", "minicpm-v", "moondream", "multimodal" },
    -- Where a provider serves a model otherwise than its name says: provider ->
    -- bare name -> whether it reads pictures there. Only what a picture has shown,
    -- never a provider's list alone (OpenCode Zen's says DeepSeek V4 Pro takes text
    -- alone; it read two invented words letter for letter, 2026-12-23).
    at = {
        opencode = { ["deepseek-v4-pro"] = true },
        -- its list says so and it refused one ("does not support image inputs", 2026-12-24)
        nanogpt = { ["claude-sonnet-5.6"] = false },
    },
}

-- SINGLE SOURCE OF TRUTH for web search support + UI gating.
-- To add a provider when web search is expanded, add ONE entry here — both
-- supportsWebSearch() and every "supported providers" label/help string update.
--   mode = "all"                  -> every model of this provider can search
--   mode = "capability:<name>"    -> only models with that capability (e.g. Gemini's google_search)
-- Mechanisms today: anthropic (web_search_20250305 tool), openrouter (:online / Exa),
-- perplexity (Agent API: a model answers inside the fast preset, which searches;
-- a few ride alone with the web_search tool), gemini (googleSearch grounding, capable models),
-- OpenAI, OpenAI Subscription, and xAI use the web_search tool on their Responses
-- APIs (the handlers route web-on requests to their Responses endpoints; see
-- responses_api_plan.md), zai uses a web_search tool on the chat
-- wire — server-side search, results array echoed back; verified live 2026-07-25 on
-- glm-5.2 + glm-4.7-flash), deepseek its own deepseek_web_search tool on the chat
-- wire (server-side; the capable ids only, probed 2026-11-30). Everything else has
-- NO web search via the Chat Completions API the plugin uses (mistral's
-- WebSearchTool connector is agents-API-only).
ModelConstraints._web_search_providers = {
    { id = "anthropic",  label = "Anthropic",  mode = "all" },
    { id = "gemini",     label = "Gemini",     mode = "capability:google_search" },
    { id = "openai",     label = "OpenAI",     mode = "capability:responses_web_search" },
    { id = "openai_codex", label = "OpenAI Subscription", mode = "capability:responses_web_search" },
    { id = "xai",        label = "xAI",        mode = "capability:responses_web_search" },
    { id = "perplexity", label = "Perplexity", mode = "all" },
    { id = "openrouter", label = "OpenRouter", mode = "all" },
    { id = "zai",        label = "Z.AI",       mode = "all" },
    -- DashScope enable_search: server-side search injection, probed 2026-08-15
    -- (no sources returned on the compatible-mode wire — grounded answers, no
    -- provenance). Wiring in qwen.lua.
    { id = "qwen",       label = "Qwen",       mode = "all" },
    -- deepseek_web_search on the chat wire (PR #128): the capable ids only.
    -- Wiring in deepseek.lua.
    { id = "deepseek",   label = "DeepSeek",   mode = "capability:deepseek_web_search" },
}

--- Check if a provider/model can actually perform web search in this plugin.
--- Single source of truth for UI gating (input dialog, chat viewer, quick settings).
--- @param provider string: Provider name
--- @param model string: Model name (only relevant for capability-gated providers, e.g. Gemini)
--- @return boolean: true if web search requests are honored
function ModelConstraints.supportsWebSearch(provider, model)
    return (ModelConstraints.webSearchFrom(provider, model))
end

--- The same, and who says so (the layers: capabilityFrom).
--- @return boolean, string|nil layer  (nil: a provider with no way of ours to search)
function ModelConstraints.webSearchFrom(provider, model)
    if not provider then return false end
    for _, p in ipairs(ModelConstraints._web_search_providers) do
        if p.id == provider then
            if p.mode == "all" then return true, "row" end
            local cap = p.mode:match("^capability:(.+)$")
            if cap then
                return ModelConstraints.capabilityFrom(provider, model, cap)
            end
            return false
        end
    end
    return false
end

--- Whether the request a config describes can search the web at all: its
--- provider's own search, with the model it will be sent with (dispatchModel;
--- an id the provider no longer serves is read as its replacement, as the wire
--- maps it). The prompt's own words about searching ask this (B798): with web
--- search on for a model that cannot search, the message said "search the web to
--- verify" and the system text spoke of "running a web search" with no tool
--- declared, and a model then answered with its own tool-call markup.
--- @param config table|nil { provider | default_provider, model, features }
--- @return boolean
function ModelConstraints.requestCanSearch(config)
    if type(config) ~= "table" then return false end
    local provider = config.provider or config.default_provider
    if type(provider) ~= "string" or provider == "" then return false end
    local model = ModelConstraints.dispatchModel(config)
    local replacement = require("koassistant.request.model_lists").retiredReplacement(provider, model)
    return ModelConstraints.supportsWebSearch(provider, replacement or model)
end

-- Their builders turn the thinking off in every request that declares tools (kimi.lua,
-- qwen.lua: some of their models refuse a forced call while thinking)
local TOOLS_END_THINKING = { kimi = true, qwen = true }

--- Whether a model can look things up in the open text while it works on its answer, as
--- its request is built (B1073). Not where declaring our tools would cost the answer its
--- thinking (so Test Model may have found it too: tools_end_thinking), nor where it found
--- that a lookup cannot be read in the server's stream (tools_streamed), nor, with the
--- web search on, where a request cannot hold the provider's own search beside them:
--- Claude's can, and OpenAI's and xAI's through their Responses address.
--- @param provider string|nil
--- @param model string|nil the id the request is sent with (dispatchModel)
--- @param web boolean whether the request searches the web
--- @return boolean
function ModelConstraints.canLookUpWhileAnswering(provider, model, web)
    if TOOLS_END_THINKING[provider] then return false end
    local known = ModelConstraints.statedFacts(provider, model)
    if known and (known.tools_end_thinking or known.tools_streamed == false) then return false end
    return not web or provider == "anthropic"
        or ModelConstraints.supportsCapability(provider, model, "responses_web_search")
end

--- What a model must take at once for the search of the text to be on by itself, in tokens:
--- some 2,000 are the search's own words, then come the chat, what a few lookups find, and
--- the answer.
ModelConstraints.LOOKUP_ROOM = 16384

--- Whether a model runs on a server the reader runs: Ollama (its cloud models do not), or
--- one of theirs that takes no key (LM Studio, llama.cpp).
--- @param provider string|nil
--- @param model string|nil the id the request is sent with (dispatchModel)
--- @param features table|nil
--- @return boolean
function ModelConstraints.isOwnServer(provider, model, features)
    if provider == "ollama" then
        return not (type(model) == "string" and model:find("[:%-]cloud$"))
    end
    for _idx, server in ipairs(features and features.custom_providers or {}) do
        if server.id == provider then return server.api_key_required == false end
    end
    return false
end

--- The room a model has on a server the reader runs (isOwnServer). Such a server gives a
--- model the window it is set to, left alone often 4,096 tokens, and cuts or refuses what
--- is longer. A hosted model's window is its provider's, and large (_context_windows).
--- @param provider string|nil
--- @param model string|nil the id the request is sent with (dispatchModel)
--- @param features table|nil
--- @return boolean own  whether the model runs on such a server
--- @return number|nil tokens  its window, where that is known
--- @return string|nil layer  who says so (contextWindowFrom's, or OllamaHandler.knownWindow's)
function ModelConstraints.ownServerRoom(provider, model, features)
    if not ModelConstraints.isOwnServer(provider, model, features) then return false end
    if provider == "ollama" then
        return true, require("koassistant.api.ollama").knownWindow(model, features)
    end
    return true, ModelConstraints.contextWindowFrom(provider, model)
end

--- Web search effort dial (report 3(a), 2026-07-12): one 3-level setting mapped to
--- provider-specific wire params by each request builder — Anthropic max_uses
--- (2/5/10), Perplexity + OpenAI Responses search_context_size (low/–/high;
--- standard sends nothing = API default), OpenRouter web-plugin max_results
--- (3/–/10; standard keeps the plain :online suffix). Gemini has no count
--- control (dial ignored).
--- @param features table|nil plugin features
--- @return string "light" | "standard" | "thorough" (nil/unknown → "standard")
function ModelConstraints.webSearchEffort(features)
    local effort = features and features.web_search_effort
    if effort == "light" or effort == "thorough" then
        return effort
    end
    return "standard"
end

--- Friendly, comma-joined list of providers that support web search.
--- Derived from _web_search_providers so UI strings stay in sync on expansion.
--- @return string e.g. "Anthropic, Gemini, OpenAI, Perplexity, OpenRouter"
function ModelConstraints.getWebSearchProvidersLabel()
    local labels = {}
    for _, p in ipairs(ModelConstraints._web_search_providers) do
        labels[#labels + 1] = p.label
    end
    return table.concat(labels, ", ")
end

--- Match a model id against a base pattern: exact, or prefix (for versioned/dated ids).
--- e.g. prefixMatch("claude-opus-4-8-20260115", "claude-opus-4-8") == true
--- @param model string|nil
--- @param pattern string|nil
--- @return boolean
local function prefixMatch(model, pattern)
    if not model or not pattern then return false end
    return model == pattern or model:match("^" .. pattern:gsub("%-", "%%-")) ~= nil
end

-- Whether `model` is `name` itself or one of its dated forms: "<name>-20251001",
-- "<name>@20251001", "<name>-latest". A later release is not ("claude-opus-5-6"
-- is no form of "claude-opus-5").
local function isSnapshotOf(model, name)
    if model == name then return true end
    if type(name) ~= "string" or model:sub(1, #name) ~= name then return false end
    local rest = model:sub(#name + 1)
    return rest:match("^[-@]%d%d%d%d%d%d%d%d$") ~= nil or rest == "-latest"
end

--- Whether the plugin lists this model: its id, or a dated snapshot of it, is
--- named by one of the provider's reasoning profile rows or capability lists,
--- or is in the provider's picker list (on a gateway one family row covers
--- several models that were each probed: the picker names them).
--- A prefix match alone does not count, which is what tells a new release from
--- the older model its name starts with (ModelConstraints.unlisted).
--- @param provider string|nil
--- @param model string|nil
--- @return boolean
function ModelConstraints.isListed(provider, model)
    if type(provider) ~= "string" or type(model) ~= "string" then return false end
    for _idx, row in ipairs(ModelConstraints.reasoning_profiles[provider] or {}) do
        if isSnapshotOf(model, row.match) then return true end
    end
    for _cap, names in pairs(ModelConstraints.capabilities[provider] or {}) do
        for _idx, name in ipairs(names) do
            if isSnapshotOf(model, name) then return true end
        end
    end
    local picker = require("koassistant.request.model_lists")[provider]
    if type(picker) == "table" then
        for _idx, name in ipairs(picker) do
            if isSnapshotOf(model, name) then return true end
        end
    end
    return false
end

--- Whether the plugin's own word about this model comes before its provider's:
--- a model it lists (isListed), of a provider it has tried. What it lists for a
--- provider known from its documentation alone (ModelLists.isCommunity) was
--- never sent a request, and the provider's own list is the newer word.
--- @param provider string|nil
--- @param model string|nil
--- @return boolean
function ModelConstraints.isProbed(provider, model)
    return ModelConstraints.isListed(provider, model)
        and not require("koassistant.request.model_lists").isCommunity(provider)
end

--- What is known about a model the plugin has not tried (B953, B892; ModelFacts'
--- shape): what the provider's own model list states (read when the model was
--- added, picked or first used), and over it what Test Model found out by
--- trying (ModelOverrides.recordTested; `tried` = the reasoning fields are a
--- test's). nil for a model the plugin has tried (isProbed), whose own rows come
--- first, and for a model nothing is known of.
--- Where a model's facts come from, first answer wins: the reader's
--- custom_models.lua, the plugin's own rows for a model it has tried, this,
--- the family's unlisted entry, a row matched by the name's start, nothing.
--- @param provider string|nil
--- @param model string|nil
--- @return table|nil
function ModelConstraints.statedFacts(provider, model)
    if type(provider) ~= "string" or type(model) ~= "string" then return nil end
    local stated, tested = ModelOverrides.stated(provider, model), ModelOverrides.tested(provider, model)
    if not (stated or tested) or ModelConstraints.isProbed(provider, model) then return nil end
    if not tested then return stated end
    local known = ModelOverrides.layOver(stated, tested)
    known.tried = tested.reasoning ~= nil or nil
    return known
end

-- Which of its two sources a fact of statedFacts' is from
local function saidBy(provider, model, name)
    local tested = ModelOverrides.tested(provider, model)
    return tested and tested[name] ~= nil and "tested" or "stated"
end

-- The provider's entry of ModelConstraints.unlisted when it stands for this
-- model: an id of the provider's family that the plugin does not list. nil for
-- a listed model, for another family's id, for an id the entry names as older
-- than what it assumes, and for a provider with no entry.
local function unlistedDefault(provider, model)
    local entry = type(provider) == "string" and ModelConstraints.unlisted[provider]
    if not entry or type(model) ~= "string" then return nil end
    if not prefixMatch(model, entry.family) then return nil end
    if ModelConstraints.isListed(provider, model) then return nil end
    for _idx, name in ipairs(entry.older or {}) do
        local next_char = model:sub(#name + 1, #name + 1)
        if model:sub(1, #name) == name and (next_char == "" or next_char == "-" or next_char == ".") then
            return nil
        end
    end
    for _idx, name in ipairs(entry.older_ids or {}) do
        if isSnapshotOf(model, name) then return nil end
    end
    return entry
end

-- Capabilities that can be granted by derived provider metadata after a curated
-- miss, mapped to the wire-parameter name the metadata reports (Ollama's
-- capabilities; what Test Model recorded before v0.27). Derived data never overrides a
-- curated grant.
local DERIVED_PARAM_FOR_CAP = {
    tools = "tools",
}

-- What a provider's statement answers about a capability: true, false, or nil
-- where it says nothing of it. "takes tools" grants Text Search (the callers
-- still ask ToolWire.hasAdapter), and a stated "no" counts as well. The second
-- value is the name of the fact it goes by.
local function statedCapability(stated, capability)
    if capability == "tools" then
        if stated.tools ~= nil then return stated.tools == true, "tools" end
    elseif capability == "reasoning" then
        if stated.reasoning ~= nil then return stated.reasoning == true, "reasoning" end
    elseif capability == "no_forced_tool_choice" then
        if stated.forced_tool ~= nil then return stated.forced_tool == false, "forced_tool" end
    elseif capability == "no_sampling_params" then
        if stated.temperature ~= nil then return stated.temperature == false, "temperature" end
    elseif capability == "thinking_back" then
        return stated.thinking_back, "thinking_back"
    end
    return nil
end

--- The curated per-model constraint table for a provider (prefix-matched), e.g.
--- ModelConstraints.openai["gpt-5.6"] = { temperature = 1.0 }. Shared by apply()
--- and temperatureSupport() so the UI can never disagree with the wire.
--- @return table|nil
local function curatedConstraints(provider, model)
    if not provider or not model then return nil end
    for constraint_model, constraints in pairs(ModelConstraints[provider] or {}) do
        -- Skip special keys starting with _
        if type(constraint_model) == "string" and not constraint_model:match("^_")
            and prefixMatch(model, constraint_model) then
            return constraints
        end
    end
    return nil
end

-- The highest temperature a request may carry: the model's own row's, else its
-- provider's, else none. The second value names which, for the debug output.
local function maxTemperature(provider, curated)
    if curated and curated._max_temperature then return curated._max_temperature, "model max" end
    local provider_constraints = provider and ModelConstraints[provider]
    return provider_constraints and provider_constraints._provider_max_temperature or nil, "provider max"
end

--- Check if a model supports a specific capability
--- Resolution: user override (grant/deny) → for a model the plugin does not list,
--- what its provider's own list states (ModelConstraints.statedFacts), then what
--- its family's unlisted entry says (ModelConstraints.unlisted) → curated lists →
--- derived metadata.
--- @param provider string: Provider name (e.g., "anthropic", "openai")
--- @param model string: Model name (e.g., "claude-sonnet-4-5-20250929")
--- @param capability string: Capability name (e.g., "extended_thinking", "reasoning")
--- @return boolean: true if model supports the capability
function ModelConstraints.supportsCapability(provider, model, capability)
    return (ModelConstraints.capabilityFrom(provider, model, capability))
end

--- The same, and who says so. Every resolver a request asks has such a twin
--- (picturesFrom, temperatureFrom, maxOutputFrom, contextWindowFrom, reasoningFrom,
--- webSearchFrom), and the resolver hands on its first value alone: what a model's page
--- shows (model_about.lua) is by that what a request goes by. The layers:
---   "user"     the reader's custom_models.lua
---   "learned"  what a refusal taught about this exact id (ModelOverrides.learned)
---   "tested"   what Test Model found out, for a model the plugin has not tried
---   "stated"   what its provider's own list states, for such a model
---   "family"   what every new model of its family is taken for (ModelConstraints.unlisted)
---   "row"      a row of ours, for the model itself or for a name it begins with
---   "server"   what an Ollama server says of its model
---   nil        nobody says anything about it
--- @return boolean, string|nil layer
function ModelConstraints.capabilityFrom(provider, model, capability)
    local override = ModelOverrides.capabilityOverride(provider, model, capability)
    if override ~= nil then
        return override, "user"
    end

    -- What the provider's own refusal taught about this exact id (B953): it
    -- counts for a listed model too, above its row
    local learned = type(model) == "string" and ModelOverrides.learned(provider, model) or nil
    if learned then
        if capability == "no_forced_tool_choice" and learned.forced_tool == false then return true, "learned" end
        if capability == "no_sampling_params" and learned.temperature == false then return true, "learned" end
        if capability == "tools" and learned.tools == false then return false, "learned" end
        if capability == "thinking_back" and learned.thinking_back then return true, "learned" end
    end

    local stated = ModelConstraints.statedFacts(provider, model)
    if stated then
        local answer, name = statedCapability(stated, capability)
        if answer ~= nil then return answer, saidBy(provider, model, name) end
    end

    local unlisted = unlistedDefault(provider, model)
    if unlisted and unlisted.capabilities[capability] ~= nil then
        return unlisted.capabilities[capability], "family"
    end

    local caps = ModelConstraints.capabilities[provider]
    if caps and caps[capability] then
        for _, supported in ipairs(caps[capability]) do
            if prefixMatch(model, supported) then
                return true, "row"
            end
        end
    end

    local wire_param = DERIVED_PARAM_FOR_CAP[capability]
    if wire_param then
        local derived = ModelOverrides.derivedParam(provider, model, wire_param)
        if derived ~= nil then
            return derived, "server"
        end
    end

    return false
end

-- A model id as ModelConstraints.picture_models names it: lower case, without
-- the maker before it ("moonshotai/", "accounts/fireworks/models/", Bedrock's
-- "global.anthropic."), without a tag after it (":free", ":70b", "-v1:0") and
-- with the version written with a dot (Fireworks' "5p3").
local function barePictureName(provider, model)
    local name = model:lower():gsub("^.*/", ""):gsub(":.*$", ""):gsub("(%d)p(%d)", "%1.%2")
    if provider == "bedrock" then
        local rest = name:gsub("^[a-z]+%.([a-z]+%.[^.]*[a-z])", "%1")   -- a region before the maker
        local maker, id = rest:match("^([a-z]+)%.(.+)$")
        if maker then
            -- "deepseek.v3.2" keeps its maker, whose name is the model's
            name = id:match("^v%d") and (maker .. "-" .. id) or id
        end
        name = name:gsub("%-v%d+$", ""):gsub("^(llama%d)%-(%d)", "%1.%2")
    end
    return name
end

-- What the table says of a bare name: true, false or nil.
local function tablePictures(name)
    local rows = ModelConstraints.picture_models
    local longest, answer = 0, nil
    for _idx, row in ipairs(rows.reads) do
        if #row > longest and name:sub(1, #row) == row then longest, answer = #row, true end
    end
    for _idx, row in ipairs(rows.text_only) do
        if #row > longest and name:sub(1, #row) == row and name:sub(#row + 1, #row + 1):match("^[-_@]?$") then
            longest, answer = #row, false
        end
    end
    if answer ~= true then
        for _idx, word in ipairs(rows.says_so) do
            if name:find((word:gsub("%-", "%%-"))) then return true end
        end
    end
    return answer
end

--- Whether a model reads a picture in a message. Three answers: true, false,
--- and nil for a model nobody has said anything about, which is sent the
--- picture (its provider's refusal then teaches, learnPictureRefusal).
--- First answer wins: the reader's custom_models.lua (`pictures` under its
--- capabilities), what a refusal or the reader taught about this exact id, what
--- the provider's own list states for a model the plugin does not list, a
--- provider that serves the model otherwise than its name says, what an Ollama
--- server says of its own model, the table of names.
--- @param provider string|nil
--- @param model string|nil
--- @return boolean|nil
function ModelConstraints.readsPictures(provider, model)
    return (ModelConstraints.picturesFrom(provider, model))
end

--- The same, and who says so (the layers: capabilityFrom; "row" is the table of names).
--- @return boolean|nil, string|nil layer
function ModelConstraints.picturesFrom(provider, model)
    if type(model) ~= "string" or model == "" then return nil end
    if type(provider) == "string" then
        local override = ModelOverrides.capabilityOverride(provider, model, "pictures")
        if override ~= nil then return override, "user" end
        local learned = ModelOverrides.learned(provider, model)
        if learned and type(learned.pictures) == "boolean" then return learned.pictures, "learned" end
        local stated = ModelConstraints.statedFacts(provider, model)
        if stated and type(stated.pictures) == "boolean" then
            return stated.pictures, saidBy(provider, model, "pictures")
        end
    end
    local name = barePictureName(provider, model)
    local there = ModelConstraints.picture_models.at[provider]
    if there and there[name] ~= nil then return there[name], "row" end
    -- Ollama's /api/show names every capability of the model it was asked about,
    -- "completion" among them for a chat model: a record with that one is whole,
    -- and no "vision" in it is a no
    if provider == "ollama" and ModelOverrides.derivedParam(provider, model, "completion") then
        return ModelOverrides.derivedParam(provider, model, "vision") == true, "server"
    end
    local reads = tablePictures(name)
    return reads, reads ~= nil and "row" or nil
end

-- The name Anthropic gave the beta that counts a model's thinking on the stream
-- (`estimated_tokens` on its thinking events, about one a second). Anthropic
-- refuses a request that names a beta it does not know (any more), so whatever
-- sends it needs a way back: a refusal is answered once without it and kept for
-- the model (parseSettingRefusal's "thinking_count").
ModelConstraints.THINKING_COUNT_BETA = "thinking-token-count-2026-05-13"

--- What a request to a Claude model on Anthropic's API asks to see of the
--- reasoning (`thinking.display`), and the beta its header names for that.
---   "summarized"  a summary; on most models it flows in while the model reasons.
---                 A model whose summary comes only when the reasoning is over
---                 (late_thinking_summary) has nothing to show until then: its
---                 streamed answer asks for a running count too (the beta).
---                 Anthropic's other way to fill that wait, display "titles"
---                 (short lines), takes the summary's place, and a long thought
---                 may give one line in minutes
---   "omitted"     nothing, for such a model where off was asked for: it reasons at
---                 its lowest level all the same, and the answer would wait for a
---                 summary of it (Sonnet 5.6 on a short task, seven runs each,
---                 2026-12-22: first word after 4.4 s with it, 3.0 s without)
--- @param model string
--- @param streamed boolean  the answer is asked for as a stream
--- @param wants_off boolean  reasoning off was asked for (resolveReasoning's)
--- @return string display
--- @return string|nil beta
function ModelConstraints.thinkingDisplay(model, streamed, wants_off)
    if not ModelConstraints.supportsCapability("anthropic", model, "late_thinking_summary") then
        return "summarized"
    end
    if wants_off then return "omitted" end
    local learned = ModelOverrides.learned("anthropic", model)
    if streamed and not (learned and learned.thinking_count == false) then
        return "summarized", ModelConstraints.THINKING_COUNT_BETA
    end
    return "summarized"
end

--- Get all capabilities for a provider
--- @param provider string: Provider name
--- @return table: Map of capability name -> list of supported models
function ModelConstraints.getProviderCapabilities(provider)
    return ModelConstraints.capabilities[provider] or {}
end

--- How does this provider/model treat a user-set temperature? (item 19c)
--- Built entirely on data that ALREADY drives the wire — the `no_sampling_params`
--- capability (which anthropic_request.lua consults before deleting temperature) and
--- the curated/user constraint tables apply() enforces — so the UI cannot drift from
--- what actually gets sent. Deliberately NOT a `supportsCapability` capability:
--- that returns false on a miss, and "honors temperature" must default to true.
---
--- STATIC per (provider, model). The reasoning-conditional temp=1.0 rule is reported
--- separately as info.temp_1_when_reasoning and must not be treated as a rejection:
--- those models honor temperature whenever reasoning is off.
---
--- Every body builder runs apply() on its body (tests/unit/test_handler_constraints.lua
--- sweeps the built-ins), so a constraint reported "forced" here is the one the
--- request gets, custom_models.lua's for any provider included.
--- @param provider string|nil
--- @param model string|nil
--- @return string mode  "rejected" (stripped) | "forced" (pinned) | "free"
--- @return table info   { value = number|nil, max = number|nil, temp_1_when_reasoning = boolean }
function ModelConstraints.temperatureSupport(provider, model)
    local mode, info = ModelConstraints.temperatureFrom(provider, model)
    return mode, info
end

--- The same, and who says so (the layers: capabilityFrom).
--- @return string mode, table info, string|nil layer
function ModelConstraints.temperatureFrom(provider, model)
    local info = { temp_1_when_reasoning = false }
    if not provider or not model then return "free", info end

    local rejected, layer = ModelConstraints.capabilityFrom(provider, model, "no_sampling_params")
    if rejected then
        return "rejected", info, layer
    end

    -- User constraints win over curated ones (apply() writes them last)
    local user = ModelOverrides.constraintsFor(provider, model)
    local curated = curatedConstraints(provider, model)
    local pinned = (user and user.temperature) or (curated and curated.temperature)
    if pinned ~= nil then
        info.value = pinned
        return "forced", info, user and user.temperature and "user" or "row"
    end

    info.max = maxTemperature(provider, curated)
    local profile = ModelConstraints.getReasoningProfile(provider, model)
    info.temp_1_when_reasoning = (profile and profile.needs_temp_1) == true
    return "free", info, layer
end

--- Apply model constraints to request parameters
--- @param provider string: Provider name (e.g., "openai", "anthropic")
--- @param model string: Model name (e.g., "gpt-5-mini")
--- @param params table: Request parameters (temperature, max_tokens, etc.)
--- @return table: Modified params
--- @return table: Adjustments made { param = { from = old, to = new, reason = optional } }
function ModelConstraints.apply(provider, model, params)
    local adjustments = {}

    -- Model-specific constraints (prefix match for versioned models)
    -- e.g., "o3-mini" matches "o3-mini", "o3-mini-high", "o3-mini-2025-01-31"
    local model_constraints = curatedConstraints(provider, model)

    if model_constraints then
        for param, required_value in pairs(model_constraints) do
            if params[param] ~= nil and params[param] ~= required_value then
                adjustments[param] = { from = params[param], to = required_value }
                params[param] = required_value
            end
        end
    end

    -- User-declared constraints (custom_models.lua) — applied on top, so they also
    -- work for providers with no builtin table (custom providers) and can correct
    -- a builtin value.
    local user_constraints = ModelOverrides.constraintsFor(provider, model)

    -- A temperature this model's provider refused (B953; the lesson of a
    -- refusal, ModelOverrides.learned) or that a model the plugin has not tried
    -- does not take (its provider's list, or what Test Model found out): left
    -- out, on every wire, unless the reader's own file sets one
    if params.temperature ~= nil and type(model) == "string"
            and not (user_constraints and user_constraints.temperature ~= nil) then
        local learned = ModelOverrides.learned(provider, model)
        local stated = ModelConstraints.statedFacts(provider, model)
        local reason = learned and learned.temperature == false and "refused by the provider"
            or stated and stated.temperature == false and "not taken, by the provider's list or by a test" or nil
        if reason then
            adjustments.temperature = { from = params.temperature, reason = reason }
            params.temperature = nil
        end
    end

    if user_constraints then
        for param, required_value in pairs(user_constraints) do
            if params[param] ~= nil and params[param] ~= required_value then
                adjustments[param] = { from = params[param], to = required_value,
                    reason = "custom_models.lua" }
                params[param] = required_value
            end
        end
    end

    -- The highest temperature the model or its provider takes (e.g., Anthropic 1.0)
    local max_temp, whose = maxTemperature(provider, model_constraints)
    if max_temp and params.temperature and params.temperature > max_temp then
        adjustments.temperature = {
            from = params.temperature,
            to = max_temp,
            reason = whose
        }
        params.temperature = max_temp
    end

    return params, adjustments
end

--- Print debug output for applied constraints
--- @param provider string: Provider name for log prefix
--- @param adjustments table: Adjustments from apply()
function ModelConstraints.logAdjustments(provider, adjustments)
    if not adjustments or not next(adjustments) then
        return
    end

    print(string.format("%s: Model constraints applied:", provider))
    for param, adj in pairs(adjustments) do
        if type(adj) == "table" then
            local reason_str = adj.reason and (" (" .. adj.reason .. ")") or ""
            print(string.format("  %s: %s -> %s%s",
                param,
                tostring(adj.from),
                tostring(adj.to),
                reason_str))
        else
            -- Scalar marker entries: a debug logger must never crash the request
            print(string.format("  %s: %s", param, tostring(adj)))
        end
    end
end

-- The value of the row whose name a model's id is or begins with, or nil.
-- LONGEST prefix wins. pairs() order is undefined, so a first-match return
-- would pick nondeterministically whenever two keys both match one id
-- (e.g. "gpt-5" and a future "gpt-5.4-mini" row) — and these tables set
-- DEFAULTS as well as clamps, so a wrong pick is a wrong request, not a
-- harmless no-op. Mirrors the user-override layer's own tie-break.
local function longestMatch(rows, model)
    if not rows or not model then return nil end
    local best, best_len
    for name, value in pairs(rows) do
        -- Escape every Lua pattern magic char, not just "-": an unescaped "."
        -- in a key like "gpt-4.1" or "gemini-2.5" matches ANY character there.
        if model == name or model:match("^" .. name:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%1")) then
            if not best_len or #name > best_len then
                best, best_len = value, #name
            end
        end
    end
    return best
end

--- Known max-output ceiling for a model, or nil. Four layers:
---   user (custom_models.lua)  — explicit intent, corrects staleness either way
---   learned (derived cache)   — parsed from the provider's OWN max_tokens 400
---                               by the self-heal; empirical, so it beats a
---                               curated guess (a wrong curated value is exactly
---                               what produced the 400 it was learned from)
---   stated (derived cache)    — the provider's own model list, for a model the
---                               plugin does not list (ModelConstraints.statedFacts)
---   curated (_max_output_tokens below)
--- @return number|nil, string|nil layer  (the layers: capabilityFrom)
function ModelConstraints.maxOutputFrom(provider, model)
    local user_cap = ModelOverrides.maxOutputTokens(provider, model)
    if user_cap then return user_cap, "user" end

    local learned = ModelOverrides.derivedMaxOutput(provider, model)
    if learned then return learned, "learned" end

    -- a model the plugin does not list: what its provider's own list states,
    -- before a ceiling matched by the name's start
    local stated = ModelConstraints.statedFacts(provider, model)
    if stated and type(stated.max_output) == "number" then
        return stated.max_output, saidBy(provider, model, "max_output")
    end

    local best = longestMatch(ModelConstraints._max_output_tokens[provider], model)
    return best, best and "row" or nil
end

local function lookupMaxOutput(provider, model)
    return (ModelConstraints.maxOutputFrom(provider, model))
end

--- How much a model takes in at once, in tokens, and who says so (the layers:
--- capabilityFrom). First answer wins: the window a refusal named, what a test or the
--- provider's own list says of a model the plugin has not tried, _context_windows.
--- What a server of Ollama's gives a model is ownServerRoom's to say.
--- @return number|nil, string|nil layer
function ModelConstraints.contextWindowFrom(provider, model)
    if type(model) ~= "string" then return nil end
    local learned = ModelOverrides.learned(provider, model)
    if learned and type(learned.context) == "number" then return learned.context, "learned" end
    local stated = ModelConstraints.statedFacts(provider, model)
    if stated and type(stated.context) == "number" then
        return stated.context, saidBy(provider, model, "context")
    end
    local best = longestMatch(ModelConstraints._context_windows[provider], model)
    return best, best and "row" or nil
end

function ModelConstraints.contextWindow(provider, model)
    return (ModelConstraints.contextWindowFrom(provider, model))
end

--- The window a refusal named: its text and its answer together have to fit in it, so
--- each later request is sized by it (RateLimits.budgetCap).
--- @return number|nil
function ModelConstraints.learnedWindow(provider, model)
    local learned = type(model) == "string" and ModelOverrides.learned(provider, model) or nil
    return learned and type(learned.context) == "number" and learned.context or nil
end

--- Keep the window a refusal named as this exact model's. At a server the reader runs it
--- is a setting of theirs and may be another one tomorrow: there it holds until KOReader
--- closes. Everywhere it goes when an answer proves it too small
--- (ModelOverrides.outgrewWindow) or a test finds another.
--- @param features table|nil  { custom_providers } as isOwnServer reads them
--- @return boolean recorded
function ModelConstraints.learnWindow(provider, model, tokens, features)
    if not require("koassistant.request.rate_limits").saneTokenCount(tokens) then return false end
    return ModelOverrides.recordLearned(provider, model, { context = tokens,
        context_now = ModelConstraints.isOwnServer(provider, model, features) })
end

--- Clamp max_tokens to model-specific ceiling (if any)
--- Acts as a ceiling: values below the cap pass through unchanged.
--- @param provider string: Provider name (e.g., "deepseek", "groq")
--- @param model string: Model name (e.g., "deepseek-chat")
--- @param value number|nil: The max_tokens value to clamp
--- @return number|nil: Clamped value, or original if no cap applies
function ModelConstraints.clampMaxTokens(provider, model, value)
    if not value then return value end
    local ceiling = lookupMaxOutput(provider, model)
    if ceiling then return math.min(value, ceiling) end
    return value
end

--- OpenAI's newer model families (GPT-5.x, o-series, GPT-4.1) take
--- max_completion_tokens and reject max_tokens outright. ONE rule for every
--- body that names the output budget: the OpenAI handler and custom providers
--- (a user-defined endpoint serving these ids, or serving them under names of
--- its own: Test Model then finds it out).
--- @param model string|nil
--- @param provider string|nil  a custom provider's id
--- @return boolean
function ModelConstraints.usesMaxCompletionTokens(model, provider)
    if type(model) ~= "string" then return false end
    local known = provider and ModelConstraints.statedFacts(provider, model)
    if known and known.token_field then return known.token_field == "max_completion_tokens" end
    -- gpt-5 onward (gpt-6 refuses max_tokens too, probed 2026-09-28)
    return model:match("^gpt%-[5-9]") ~= nil or model:match("^o%d") ~= nil
        or model:match("^gpt%-4%.1") ~= nil
end

-- Target request size when the model's output ceiling is known (item 27,
-- raise-where-known): generous enough that reasoning/thinking — which bills
-- against the same budget on every provider — can never starve the answer,
-- low enough to stay a runaway-cost backstop.
ModelConstraints.MAX_TOKENS_TARGET = 32768

--- Parse a provider 400 for a max_tokens/context-length rejection (item 27
--- self-heal). PURE — no IO, no state. Deliberately acts ONLY on errors where
--- the provider STATES its numbers: every real rejection format does (OpenAI
--- "supports at most N completion tokens", Anthropic "max_tokens: X > N",
--- Groq "must be less than or equal to N", vLLM's context sentence), and a
--- stated number beats blind halving — the retry lands exactly right, and a
--- misparse can never cache a wrong ceiling. An error that merely MENTIONS
--- max_tokens without numbers returns nil: no retry, no cache, no guessing.
--- @param err_text string|nil the error message as surfaced to the user
--- @return table|nil  { kind = "output_cap", cap = N }  — model's stated output
---                    limit; safe to CACHE and retry at
---                    { kind = "context", retry_at = N, limit =, prompt = } — context
---                    overflow with computable completion room; retry ONCE, never
---                    cache (the number depends on this request's prompt length)
---                    { kind = "window", limit =, prompt = } — the text and the answer
---                    asked for are longer than the window, and how long the text is the
---                    server does not say (prompt = "at least", or nil): the caller
---                    goes by its own estimate
function ModelConstraints.parseMaxTokensError(err_text)
    if type(err_text) ~= "string" or err_text == "" then return nil end
    -- One definition of "a token count that could be real", shared with the
    -- per-minute memo's sanity check (it rejects the same misparses there).
    local sane = require("koassistant.request.rate_limits").saneTokenCount

    -- What is left for the answer in a window the text is counted in
    local function room(limit, prompt)
        local left = limit and prompt and limit - prompt - 256  -- margin for chat template overhead
        if left and left >= 1024 then
            return { kind = "context", retry_at = left, limit = limit, prompt = prompt }
        end
    end

    -- vLLM-family context overflow (Novita, Featherless, local servers, ...):
    -- "This model's maximum context length is 12288 tokens. However, you
    --  requested 20480 tokens (8192 in the messages, 12288 in the completion)."
    -- Checked FIRST: it also contains completion-token numbers that the
    -- output-cap patterns below must never mistake for a model ceiling.
    -- OpenRouter (2026-09-03, #106 follow-up): "This endpoint's maximum context
    -- length is 32768 tokens. However, you requested about 33002 tokens (234 of
    -- text input, 32768 in the output)." Same arithmetic, different prompt wording;
    -- every free model with a context at or below the 32,768 default budget failed
    -- every request until this was recognized.
    local ctx = err_text:match("[Mm]aximum context length[^%d]*(%d+)")
        or err_text:match("context length of only (%d+)")
    if ctx then
        local limit = tonumber(ctx)
        -- vLLM stops counting where a text no longer fits: "you requested 16384 output tokens
        -- and your prompt contains at least 1 input tokens", or "contains 210 characters (more
        -- than 0 characters, which is the upper bound for 0 input tokens)". With no answer named
        -- the text is too long by itself.
        local least = tonumber(err_text:match("at least (%d+) input tokens"))
        if least or err_text:find("upper bound for %d+ input tokens") then
            if not err_text:find("you requested %d+ output tokens") or not room(limit, least or 0) then return nil end
            return { kind = "window", limit = limit, prompt = least }
        end
        local prompt = tonumber(err_text:match("(%d+)%s+in the messages")
            or err_text:match("(%d+)%s+tokens? in the messages")
            or err_text:match("(%d+)%s+of text input")
            or err_text:match("(%d+)%s+in %a+ prompt")  -- "in the prompt", "in your prompt"
            or err_text:match("(%d+)%s+input tokens")
            -- Together: "requires 10000035 tokens (35 input + 10000000 for the completion)"
            or err_text:match("(%d+)%s+input%s*%+")
            -- SGLang: "You requested a total of 8692 tokens: 500 tokens from the input messages
            -- and 8192 tokens for the completion"
            or err_text:match("(%d+) tokens from the input messages"))
        return room(limit, prompt)  -- nil = no computable room: retrying can't help
    end
    -- TGI: "`inputs` tokens + `max_new_tokens` must be <= 4096. Given: 500 `inputs` tokens and ..."
    local total, given = err_text:match("%+ `max_new_tokens` must be <= (%d+)%. Given: (%d+)")
    if total then return room(tonumber(total), tonumber(given)) end
    -- Anthropic: "input length and max_tokens exceed context limit: 154690 + 64000 > 200000"
    given, total = err_text:match("exceed context limit: (%d+) %+ %d+ > (%d+)")
    if total then return room(tonumber(total), tonumber(given)) end

    -- The answer asked for fills the window by itself, before the text is counted: vLLM
    -- "max_tokens=16384 cannot be greater than max_model_len=8192" (Cohere's gives the number two
    -- names, "max_model_len=max_total_tokens=288768"), Featherless "max_tokens=32768 leaves no room
    -- for the prompt in the model's context size of 32768 tokens", and SGLang, whose sentence is
    -- OpenAI's but for a space: "max_completion_tokens is too large: 16384.This model supports at
    -- most 8192 completion tokens."
    local window = tonumber(err_text:match("max_[%a_]*tokens=%d+ cannot be greater than max_[%a_=]+=(%d+)")
        or err_text:match("no room for the prompt in the model's context size of (%d+)")
        or err_text:match("is too large: %d+%.This model supports at most (%d+) completion tokens"))
    if window then return sane(window) and room(window, 0) and { kind = "window", limit = window } or nil end

    -- Output-cap statements, most specific first. Each pattern anchors on
    -- wording that only appears in a max-output rejection.
    local cap = err_text:match("supports at most (%d+) completion tokens")            -- OpenAI
        or err_text:match("supports at most (%d+) output tokens")
        or err_text:match("max_tokens: %d+ > (%d+)")                                   -- Anthropic
        -- Groq et al ("must be"), FastAPI hosts ("should be"); Cohere writes "max tokens"
        -- (probed 2026-09-29)
        or err_text:match("max[_ ]tokens[^%d]-less than or equal to[^%d]*(%d+)")
        or err_text:match("max_completion_tokens[^%d]-less than or equal to[^%d]*(%d+)")
        -- Amazon Bedrock, whose second address (and the gateways behind it) says it the other way
        or err_text:match("maximum tokens you requested exceeds the model limit of (%d+)")
        or err_text:match("max_[%a_]*tokens' %(%d+%) exceeds model maximum %((%d+)%)")
        or err_text:match("max_tokens[^%d]-cannot exceed[^%d]*(%d+)")
        or err_text:match("maximum allowed number of output tokens[^%d]*(%d+)")
        or err_text:match("[Mm]ax output tokens[^%d]-is[^%d]*(%d+)")
        or err_text:match("max_new_tokens[^%d]-must be[^%d]-at most[^%d]*(%d+)")       -- TGI-family
        or err_text:match("max_new_tokens` must be <= (%d+)")
        or err_text:match("max_[%a_]*tokens is limited to (%d+)")                      -- Scaleway
        or err_text:match("max_[%a_]*tokens exceeds the limit of (%d+)")               -- Agnes AI
        -- Fireworks. Its capital begins the sentence: where a lower-case one stands, what must
        -- not exceed the number may be the text and the answer together
        or err_text:match("Max tokens must not exceed (%d+)")
        or err_text:match("does not support max[_ ]tokens > (%d+)")                    -- MiniMax
        -- A range that ends at the limit: DeepSeek "the valid range of max_tokens is
        -- [1, 393216]", Qwen's hosts "Range of max_tokens should be [1, 8192]", Z.AI "The
        -- max_tokens parameter is illegal." and Chinese words before "[1,131072]"
        or err_text:match("max_tokens[^%d%[]*%[%s*%d+%s*,%s*(%d+)%s*%]")
    local n = tonumber(cap)
    -- Gemini: "a maxOutputTokens value of 828858 but the supported range is from 1 (inclusive) to
    -- 65537 (exclusive)"
    local past = not n and tonumber(err_text:match("maxOutputTokens value of %d+ but .- to (%d+) %(exclusive%)"))
    if past then n = past - 1 end
    if sane(n) then
        return { kind = "output_cap", cap = n }
    end
    return nil
end

--- Persist a ceiling LEARNED from a provider's own rejection into the derived
--- caps cache, so every later request resolves right the first time. The
--- derived layer sits between the user layer and the curated table in
--- lookupMaxOutput — empirical beats curated guess, explicit user intent beats
--- both. Exact model id only (derived data is never prefix-matched).
function ModelConstraints.learnMaxOutput(provider, model, cap)
    if not (provider and model and type(cap) == "number") then return false end
    return ModelOverrides.recordDerivedMaxOutput(provider, model, cap)
end

--------------------------------------------------------------------------------
-- A refusal of a setting the plugin chose (B953)
--------------------------------------------------------------------------------
-- A provider that refuses a request for one of its optional settings says so
-- in a sentence that names the setting. The router answers such a refusal once
-- (koassistant/request/gpt_query.lua): the lesson is kept for this exact model
-- (ModelOverrides.learned) and the request goes out again as the lesson says.
-- Only five settings, all the plugin's own choice: reasoning off, a reasoning
-- level, a forced tool call, a temperature, and the running count of the
-- thinking. Never the messages, the model, the key or the tools an action needs.

local function listedIn(options, name)
    for _idx, option in ipairs(options) do
        if option == name then return true end
    end
    return false
end

-- Words by which a provider refuses a field. A wide net on purpose: what a
-- sentence is read as is decided below, by the setting it names and by what
-- the request carried.
local REFUSAL_WORDS = {
    "not supported", "does not support", "doesn't support", "do not support", "unsupported",
    "deprecated", "cannot be disabled", "can't be disabled", "can not be disabled", "mandatory",
    "not allowed", "not permitted", "may not", "unknown", "unrecognized", "unexpected",
    "must be", "should be", "only ", "invalid", "not valid", "not a valid", "always engages",
    "cannot find field", "not enabled", "not available", "not one of",
}
-- A temperature refused for its VALUE (out of range) or under a condition is
-- the reader's setting to change, never a fact about the model.
local TEMPERATURE_RANGE_WORDS = {
    "should be in", "between", "range", "less than", "greater than", "at most", "at least",
    "<=", ">=", "maximum", "minimum", "exceed", " when ", " while ", " if ",
}
-- Off itself is refused: the model reasons whatever is asked.
local OFF_REFUSAL_WORDS = {
    "cannot be disabled", "can't be disabled", "can not be disabled", "always engages",
    "reasoning is mandatory", "thinking is mandatory", "mandatory reasoning", "mandatory thinking",
    "disabling", "thinking.type.disabled", "thinking.type.between_tools",
}
-- The values that stand for off on the wires the plugin speaks.
local OFF_VALUES = { "none", "disabled", "false", "off" }
-- The reasoning parameter itself is refused (never one value of it). The
-- first list is followed by the parameter's name, the second comes after it.
local PARAM_NAMED_AFTER = {
    "unsupported parameter", "unknown parameter", "unrecognized request argument supplied",
    "unrecognized request argument", "unrecognized parameter", "unexpected parameter",
    "unexpected keyword argument", "does not support the parameter", "does not support parameter",
    "unknown name", "unknown field", "unrecognized field", "unexpected field", "unsupported field",
}
local PARAM_NAMED_BEFORE = { "extra inputs are not permitted", "extra fields not permitted" }
-- ...and these right after it: "reasoning_effort is not enabled for this model"
-- (Mistral), "property 'reasoning_effort' is unsupported" (Groq). The last word of
-- a path counts: "`thinking.type.enabled` is not supported" refuses a value.
local PARAM_REFUSED = { "is not enabled", "is not available", "is not supported", "is unsupported" }
-- The model takes no reasoning setting at all.
local NO_REASONING_WORDS = {
    "does not support reasoning", "does not support thinking",
    "doesn't support reasoning", "doesn't support thinking",
    "reasoning is not supported", "thinking is not supported",
    "reasoning not supported", "thinking not supported",
}
-- What goes before a list of the levels a model takes.
local LEVEL_LIST_WORDS = {
    "supported levels", "supported values", "supported efforts", "valid values", "allowed values",
    "expected one of", "must be one of", "should be one of", "one of", "must be", "should be",
    "please use",
    "(allowed:",  -- MiniMax; with its bracket, so that "not allowed: high" is no list
}
-- Words a list of levels may hold between its names ("are: 'low', 'medium', and 'high'").
local LIST_FILLER = { ["are"] = true, ["is"] = true, ["or"] = true, ["and"] = true, ["either"] = true }

local function findAny(text, words)
    for _idx, word in ipairs(words) do
        if text:find(word, 1, true) then return true end
    end
    return false
end

-- Whether the sentence names `value` as a value: in quotes, or right after the
-- word for what it is a value of ("level minimal", "effort: high", "thinking=false").
-- A bare "high" or "none" in running text is no such thing.
local function namesValue(l, value)
    local v = value:gsub("%p", "%%%0")
    if l:find("['\"`]" .. v .. "\\?['\"`]") then return true end
    for _idx, before in ipairs({ "level", "effort", "value", "type", "thinking", "reasoning" }) do
        if l:find(before .. "['\"`]?%s*[:=]?%s*" .. v .. "%f[^%w_]") then return true end
    end
    return false
end

-- The levels a refusal lists as the ones the model takes ("Supported levels:
-- high, low, max, medium."), lowest first, or nil; and whether "none" is one.
-- Only a list that starts right after its marker counts: "must be at least
-- 1024" lists nothing, and "max_tokens" is no level. A name in quotes is part of
-- the list also where the plugin does not know it (DeepSeek's `ultra`, Groq's
-- 'default'): it is passed over, and the list goes on. After its first name
-- nothing but commas, quotes and the like stands between two of its names: vLLM
-- repeats the refused value behind the list ("..., 'high'", 'input': 'none'").
local function levelsNamed(l)
    -- (Mistral writes its server's own: <ReasoningEffort.high: 'high'>)
    l = l:gsub("<[%w_]+%.[%w_]+:%s*(['\"][%w_]+['\"])>", "%1")
    for _idx, marker in ipairs(LEVEL_LIST_WORDS) do
        local from, to = l:find(marker, 1, true)
        if from then
            local names, at = {}, to + 1
            while true do
                local first, last, quote, word = l:find("(['\"`]?)([%w_%-]+)", at)
                if not first or (names[1] and l:sub(at, first - 1):find("[^%s,/|'\"`\\%(%[]")) then break end
                if word == "none" or listedIn(ModelFacts.EFFORT_ORDER, word) then
                    names[#names + 1] = word
                elseif quote == "" and not LIST_FILLER[word] then
                    break
                end
                at = last + 1
            end
            local levels, has_none = ModelFacts.sortEfforts(names)
            if levels or has_none then return levels, has_none end
        end
    end
    return nil, false
end

-- The status an error states in its first line ("HTTP 400: ...", "Error 400"),
-- as text; nil where it states none.
local function refusalStatus(err_text)
    local head = err_text:match("^[^\n]*") or ""
    return head:match("HTTP%s+(%d%d%d)%s*:") or head:match("^%s*Error:?%s+(%d%d%d)")
end

-- The provider's own sentence of an error, in lower case: without the hints
-- added after a blank line, and without the ids the request went out under (a
-- name like "x-reasoning" or "x-vision" must not read as a word of it).
local function refusalSentence(err_text, provider, model)
    local l = err_text:lower()
    l = l:match("^(.-)\n\n") or l
    for _idx, id in ipairs({ model or false, provider or false }) do
        if type(id) == "string" and id ~= "" then
            local from = 1
            id = id:lower()
            while true do
                local a, b = l:find(id, from, true)
                if not a then break end
                l = l:sub(1, a - 1) .. " " .. l:sub(b + 1)
                from = a + 1
            end
        end
    end
    return l
end

-- Whether a refusal of a parameter names a reasoning parameter as the one it
-- refuses ("Unsupported parameter: 'reasoning_effort'", never "'tools' is not
-- supported with reasoning models").
local function refusesReasoningParam(l)
    local function reasoningName(name)
        -- (chat_template_kwargs: the switch is all the plugin puts in it)
        return name ~= nil and (name:find("reason", 1, true) or name:find("think", 1, true)
            or name:find("effort", 1, true) or name:find("chat_template", 1, true)) ~= nil
    end
    for _idx, phrase in ipairs(PARAM_NAMED_AFTER) do
        local from, to = l:find(phrase, 1, true)
        if from and reasoningName(l:sub(to + 1):match("^[%s:'\"`%(\\]*([%w_%.]+)")) then return true end
    end
    for _idx, phrase in ipairs(PARAM_NAMED_BEFORE) do
        local from = l:find(phrase, 1, true)
        if from and reasoningName(l:sub(1, from - 1):match("([%w_%.]+)[%s:'\"`%)\\]*$")) then return true end
    end
    for _idx, phrase in ipairs(PARAM_REFUSED) do
        local from = l:find(phrase, 1, true)
        if from and reasoningName(l:sub(1, from - 1):match("([%w_]+)['\"`\\]*%s*$")) then return true end
    end
    return false
end

--- The reasoning levels a refusal lists as the ones it takes, lowest first, or
--- nil. For a request whose level alone was wrong on purpose (Test Model):
--- not every server says which setting it means ("Invalid value: 'x'. Supported
--- values are: 'none', 'low', ...").
--- @param err_text string|nil
--- @return table|nil
function ModelConstraints.levelsIn(err_text)
    if type(err_text) ~= "string" then return nil end
    return (levelsNamed(err_text:lower()))
end

--- Read a provider's refusal of a setting this request carried.
--- @param err_text string  the error as the router holds it (the status where
---        the transport gave one: "HTTP 400: ...", with or without the
---        "provider/model: " before it and the hints after a blank line)
--- @param carried table  what the request carried of the plugin's own choice:
---        { reasoning = "off"|"on"|nil, effort = string|nil, forced_tool = boolean,
---          temperature = false where none was sent,
---          thinking_count = true where it asked for a running count of the thinking,
---          thinking_left_out = true where it gave back a turn that asked for a lookup
---          and not the thinking that came with it,
---          provider, model = the ids it went out under (a name like
---          "x-reasoning" must not read as a word of the sentence) }
--- @return table|nil  { kind = "reasoning"|"forced_tool"|"temperature"|"thinking_count"|"thinking_back",
---        setting = "reasoning_off"|"reasoning_param"|"effort"|"forced_tool"|"temperature"
---        |"thinking_count"|"thinking_back",
---        level = the refused level, supported = the levels named as taken }
function ModelConstraints.parseSettingRefusal(err_text, carried)
    if type(err_text) ~= "string" or err_text == "" then return nil end
    carried = type(carried) == "table" and carried or {}
    -- Where the text states the status, only a 400 or a 422 refuses a field
    local status = refusalStatus(err_text)
    if status and status ~= "400" and status ~= "422" then return nil end
    -- A size refusal is the other repair's
    if ModelConstraints.parseMaxTokensError(err_text) then return nil end
    local l = refusalSentence(err_text, carried.provider, carried.model)
    -- The running count (thinkingDisplay): the beta header that asks for it.
    -- Before everything below, whose words the sentence shares
    if carried.thinking_count
            and (l:find("anthropic-beta", 1, true) or l:find("thinking-token-count", 1, true)) then
        return { kind = "thinking_count", setting = "thinking_count" }
    end
    -- The thinking of a turn that asked for a lookup (B1124): "thinking is enabled but
    -- reasoning_content is missing in assistant tool call message at index 2". A request
    -- that left it out is told of this field for no other reason
    if carried.thinking_left_out and l:find("reasoning_content", 1, true) then
        return { kind = "thinking_back", setting = "thinking_back" }
    end
    if not findAny(l, REFUSAL_WORDS) then return nil end

    -- A forced tool call (named first: "not supported in thinking mode" is
    -- still the forced call's refusal, and auto is its answer)
    if l:find("tool_choice", 1, true) or l:find("tool choice", 1, true) or l:find("forced tool", 1, true) then
        if carried.forced_tool then return { kind = "forced_tool", setting = "forced_tool" } end
        return nil
    end
    -- A temperature
    if l:find("temperature", 1, true) then
        if carried.temperature == false or findAny(l, TEMPERATURE_RANGE_WORDS) then return nil end
        return { kind = "temperature", setting = "temperature" }
    end
    -- Reasoning: only where this request said something about it
    if carried.reasoning ~= "off" and carried.reasoning ~= "on" then return nil end
    local names_effort = l:find("effort", 1, true) or l:find("thinking_level", 1, true)
        or l:find("thinkinglevel", 1, true) or l:find("thinking level", 1, true)
        or l:find("reasoning level", 1, true)
    if not (names_effort or l:find("thinking", 1, true) or l:find("reasoning", 1, true)
            or l:find("chat_template", 1, true)) then
        return nil
    end
    local supported, takes_none = levelsNamed(l)
    -- Off: the sentence says so in its own words, names the off value that was
    -- sent, or lists the levels the field takes with no "none" among them
    local says_off = findAny(l, OFF_REFUSAL_WORDS)
    if carried.reasoning == "off" and not takes_none then
        local off_named = false
        for _idx, value in ipairs(OFF_VALUES) do
            if namesValue(l, value) then off_named = true end
        end
        if says_off or off_named or (supported and names_effort) then
            return { kind = "reasoning", setting = "reasoning_off", supported = supported }
        end
    end
    -- An off that this request's record did not ask for (a handler's own) is
    -- nothing a lesson about a level or the parameter could mend
    if says_off then return nil end
    -- A level: the sentence lists the levels the model takes and the one sent
    -- is not among them, or it names the level that was sent
    if carried.reasoning == "on" and type(carried.effort) == "string" and names_effort then
        local effort = carried.effort:lower()
        if (supported and not listedIn(supported, effort)) or (not supported and namesValue(l, effort)) then
            return { kind = "reasoning", setting = "effort", level = effort, supported = supported }
        end
    end
    -- The parameter itself, or reasoning as such
    if refusesReasoningParam(l) or findAny(l, NO_REASONING_WORDS) then
        return { kind = "reasoning", setting = "reasoning_param" }
    end
    return nil
end

--- Keep what a refusal taught about a model (ModelOverrides.learned), so that
--- every later request for it is right the first time.
--- @param provider string
--- @param model string  the exact id the request went out under
--- @param refusal table  parseSettingRefusal's
--- @return table|nil lesson  what was kept, nil when there was nothing to keep
function ModelConstraints.learnFromRefusal(provider, model, refusal)
    if type(provider) ~= "string" or type(model) ~= "string" or model == ""
            or type(refusal) ~= "table" then
        return nil
    end
    local lesson
    if refusal.setting == "reasoning_off" then
        lesson = { can_disable = false, efforts = refusal.supported }
    elseif refusal.setting == "reasoning_param" then
        lesson = { reasoning_param = false }
    elseif refusal.setting == "effort" then
        if refusal.supported then
            lesson = { efforts = refusal.supported }
        elseif type(refusal.level) == "string" then
            lesson = { no_efforts = { refusal.level } }
        end
    elseif refusal.setting == "forced_tool" then
        lesson = { forced_tool = false }
    elseif refusal.setting == "temperature" then
        lesson = { temperature = false }
    elseif refusal.setting == "thinking_count" then
        lesson = { thinking_count = false }
    elseif refusal.setting == "thinking_back" then
        lesson = { thinking_back = true }
    end
    if not lesson or not ModelOverrides.recordLearned(provider, model, lesson) then return nil end
    return lesson
end

--- A refused request's parameters without its reasoning setting, where how to
--- say that setting was a guess (B892): a provider known from its documentation
--- alone, a server the reader added. nil where the plugin knows how (a provider
--- it has tried, the reader's own custom_models.lua), where nothing was said
--- about reasoning, and where the error is no refusal of a field (another
--- status, a size).
--- @param err_text string  the error as the router holds it
--- @param provider string
--- @param model string|nil  the exact id the request went out under
--- @param api_params table|nil  the parameters it went out with (never changed)
--- @return table|nil
function ModelConstraints.withoutGuessedReasoning(err_text, provider, model, api_params)
    if type(err_text) ~= "string" or type(provider) ~= "string" or type(model) ~= "string"
            or type(api_params) ~= "table" then
        return nil
    end
    local decision = api_params._reasoning
    if type(decision) ~= "table" or decision.send_nothing or decision.axis == "none" then return nil end
    if not require("koassistant.request.model_lists").isUntried(provider)
            or ModelOverrides.findProfile(provider, model) then
        return nil
    end
    local status = refusalStatus(err_text)
    if (status ~= "400" and status ~= "422") or ModelConstraints.parseMaxTokensError(err_text) then return nil end
    local plain = {}
    for key, value in pairs(api_params) do plain[key] = value end
    for _idx, key in ipairs(ModelConstraints.REASONING_WIRE_KEYS) do plain[key] = nil end
    -- (it may reason now, on an answer's budget meant for one that does not)
    if type(plain.max_tokens) == "number" and plain.max_tokens < ModelConstraints.REASONING_HEADROOM_FLOOR then
        plain.max_tokens = nil
    end
    return plain
end

-- How a refusal of a picture reads. A provider says it about the picture
-- ("No endpoints found that support image input"), about the kind of content
-- ("Content type 'image_url' is not supported by model"), or only as a complaint
-- about the message's shape, which a model that takes text alone wants as one
-- string ("messages.0.content: value must be a string").
local PICTURE_WORDS = { "image", "vision", "multimodal", "multi-modal", "picture" }
local PICTURE_REFUSAL_WORDS = {
    "not support", "n't support", "unsupported", "only supported", "not enabled", "not available",
    "no endpoints found", "unknown variant", "missing data required", "not a multimodal",
    "not a multi-modal", "not a vision", "at most 0", "not accept", "n't accept", "cannot accept",
    "not allowed", "not permitted", "text only", "text-only", "mmproj", "remove image", "not capable",
}
local TEXT_WANTED_WORDS = {
    "must be a string", "should be a string", "should be a valid string", "expected string", "expected a string",
    "expected `text`", "expected 'text'", "invalid type: sequence, expected a string",
    "allowed values: ['text']",
}
-- A server on the reader's own machine (llama.cpp, Ollama) answers a picture its
-- model cannot read with the status of a fault of its own: of a 500 only these
-- words count, since "the image service is not available" is one too.
local PICTURE_REFUSED_BY_SERVER = {
    "image input is not supported", "not support image", "n't support image", "not support vision",
    "not support multimodal", "missing data required for image", "mmproj",
}
-- What Fireworks answers for a model that takes text alone (GLM 5.3, to a picture
-- its other models read, 2026-12-23): worded like a fault of the picture.
local PICTURE_REFUSED_AS_INVALID = "invalid image or video input"
-- A fault of this picture, not of the model: its size, its format, its data.
local PICTURE_FAULT_WORDS = {
    "too large", "too small", "too big", "exceed", "pixels", "dimension", "resolution", "megabyte",
    " mb", "could not process", "unable to process", "decode", "corrupt", "base64", "media type",
    "media_type", "mime", "image format", "file format", "unsupported format", "invalid image",
}

--- Whether a provider's error says that the model takes no picture. Asked only
--- of a request that carried one. Pure.
--- @param err_text string|nil
--- @param provider string|nil, model string|nil  the ids it went out under
--- @return boolean
function ModelConstraints.refusesPicture(err_text, provider, model)
    if type(err_text) ~= "string" or err_text == "" then return false end
    local head = err_text:match("^[^\n]*") or ""
    local status = head:match("HTTP%s+(%d%d%d)%s*:") or head:match("Error:?%s+(%d%d%d)")
    local by_server = status == "500" or status == "501"
    -- 404 is OpenRouter's ("No endpoints found ..."), 415 a server's own word for it
    if status and not by_server and not ({ ["400"] = true, ["404"] = true, ["415"] = true, ["422"] = true })[status] then
        return false
    end
    local l = refusalSentence(err_text, provider, model)
    if not by_server and l:find(PICTURE_REFUSED_AS_INVALID, 1, true) then return true end
    if findAny(l, PICTURE_FAULT_WORDS) then return false end
    if by_server then return findAny(l, PICTURE_REFUSED_BY_SERVER) end
    if findAny(l, PICTURE_WORDS) and findAny(l, PICTURE_REFUSAL_WORDS) then return true end
    return l:find("content", 1, true) ~= nil and findAny(l, TEXT_WANTED_WORDS)
end

--- The error of a request that carried a picture: where it refuses the picture,
--- that is kept for this exact model (the next picture asks before it goes out)
--- and the reader is told what to do. Any other error comes back as it is.
--- @param err_text string|nil, provider string|nil, model string|nil
--- @return string|nil err_text
--- @return boolean refused
function ModelConstraints.pictureRefusal(err_text, provider, model)
    if not ModelConstraints.refusesPicture(err_text, provider, model) then return err_text, false end
    if type(provider) == "string" and type(model) == "string" and model ~= "" then
        ModelOverrides.recordLearned(provider, model, { pictures = false })
    end
    if err_text:find(ModelConstraints.HINT_HEADS.picture, 1, true) then return err_text, true end
    return err_text .. "\n\n" .. ModelConstraints.HINT_HEADS.picture
        .. ". Pick another one and try again: most current models read them.", true
end

-- How a refusal of tools reads: "No endpoints found that support tool use", "Function calling
-- is not enabled for this model", "… does not support tools".
local TOOL_WORDS = {
    "tool use", "tool call", "tool-call", "tools", "function call", "function-call", "functions",
}
local TOOL_REFUSAL_WORDS = {
    "not support", "n't support", "unsupported", "not enabled", "not available", "no endpoints found", "not capable",
}
-- A server started without what tools need names its own switch (vLLM, llama.cpp).
local TOOL_SWITCHES = { "--enable-auto-tool-choice", "--tool-call-parser", "--jinja" }
-- Tools refused beside something else the request carried, or for how one is written: nothing
-- about the model.
local NOT_THE_TOOLS_WORDS = {
    "stream", "reason", "think", "effort", "web", "built-in", "builtin", "server-side", "combin",
    "tool_choice", "tool choice", "schema", "propert", "json", "parameters",
}

--- Whether a provider's error says that the model takes no tools; kept then for this exact
--- model, which is not offered Text Search from there on. Asked only of a request that carried
--- tools and nothing they had been used for yet.
--- @param err_text string|nil, provider string|nil, model string|nil
--- @return boolean refused
function ModelConstraints.toolsRefusal(err_text, provider, model)
    if type(err_text) ~= "string" or err_text == "" then return false end
    local head = err_text:match("^[^\n]*") or ""
    local status = head:match("HTTP%s+(%d%d%d)%s*:") or head:match("Error:?%s+(%d%d%d)")
    local by_server = status == "500" or status == "501"
    if status and not by_server and status ~= "400" and status ~= "404" and status ~= "422" then return false end
    local l = refusalSentence(err_text, provider, model)
    local refused = findAny(l, TOOL_SWITCHES)
        or (not by_server or l:find("not support tools", 1, true) ~= nil)
            and findAny(l, TOOL_WORDS) and findAny(l, TOOL_REFUSAL_WORDS) and not findAny(l, NOT_THE_TOOLS_WORDS)
    if refused and type(provider) == "string" and type(model) == "string" and model ~= "" then
        ModelOverrides.recordLearned(provider, model, { tools = false })
    end
    return refused
end

-- The refusals that can have the tools for their reason without a word of it: a server that
-- cannot read them, a key that takes none (Google's free ones, at times: a 429 that names no
-- limit), a plan they make the request too large for.
local MAY_BE_TOOLS_STATUS = {
    ["400"] = true, ["404"] = true, ["413"] = true, ["422"] = true, ["429"] = true, ["500"] = true, ["501"] = true,
}
-- A call that the server would not pass on: Groq refuses one that cannot be read, and one that
-- comes although the request said "none". It says so inside the stream, so with no status.
local CALL_REFUSED_WORDS = { "tool call", "called a tool", "call a function" }

--- Whether a message may have been refused for the tools it carried although its error does not
--- say so (toolsRefusal): it is then worth asking once more without them. Not where the error
--- says what it is about: the key, the account, a server that is busy, a limit and when it ends.
--- Teaches nothing. Asked of a message's first request, and of one that goes back with what a
--- lookup found (the book search then has it answered from that, by a request with no tools).
--- @param err_text string|nil, provider string|nil, model string|nil
--- @return boolean
function ModelConstraints.mayBeTheTools(err_text, provider, model)
    if type(err_text) ~= "string" or err_text == "" then return false end
    local head = err_text:match("^[^\n]*") or ""
    local status = head:match("HTTP%s+(%d%d%d)%s*:") or head:match("Error:?%s+(%d%d%d)")
    local may_be = MAY_BE_TOOLS_STATUS[status or ""] == true
        or not status and findAny(refusalSentence(err_text, provider, model), CALL_REFUSED_WORDS)
    return may_be
        and not ModelConstraints.isBillingWall(err_text)
        and not ModelConstraints.isOverloadError(err_text)
        and require("koassistant.request.rate_limits").retryAfter(err_text, provider, model) == nil
end

--- Default max_tokens for a request that carries no explicit value (no action
--- pin, no user api_param). Raise-where-known: models with a KNOWN output
--- ceiling (custom_models.lua override or the curated table) get
--- min(MAX_TOKENS_TARGET, ceiling); unknown models get the provider's
--- fallback. One that takes less than that refuses the first request, which
--- goes out again at the length the refusal states, and is known from then on
--- (parseMaxTokensError, learnMaxOutput).
--- Where the provider's own list or a test names the model's window, the
--- answer gets half of it at most: a server refuses a request whose text and
--- answer together are longer than the window, and small ones have 8,192 tokens.
--- (Beside a window a refusal named, the text is counted: RateLimits.budgetCap.)
--- @param provider string
--- @param model string|nil
--- @param fallback number: provider default (defaults.lua) for unknown models
--- @return number
function ModelConstraints.resolveMaxTokens(provider, model, fallback)
    local ceiling = lookupMaxOutput(provider, model)
    local value = ceiling and math.min(ModelConstraints.MAX_TOKENS_TARGET, ceiling) or fallback
    local window, layer = ModelConstraints.contextWindowFrom(provider, model)
    if value and (layer == "stated" or layer == "tested") then
        value = math.min(value, math.max(math.floor(window / 2), 1))
    end
    return value
end

--- The room a streamed answer gets at Claude's two highest reasoning levels: the
--- model's own longest answer. The thinking counts in the answer's budget, and at
--- these levels a hard question thinks through tens of thousands of tokens: Opus
--- 5.6 at max used 31,862 of the usual 32,768 on one (2026-12-22), and the answer
--- was cut after its first lines. Anthropic advises at least 64,000 there. A budget
--- is no target: a model that needs less uses less.
--- An answer that is not streamed keeps the usual budget (nothing holds its
--- connection open for that long), and so does one with a budget of its own (an
--- action's or the reader's pin: the callers ask only without one).
--- @param provider string|nil
--- @param model string|nil
--- @param effort string|nil  the level the request goes out with
--- @param streamed boolean
--- @return number|nil
function ModelConstraints.deepAnswerBudget(provider, model, effort, streamed)
    if provider ~= "anthropic" or not streamed or (effort ~= "xhigh" and effort ~= "max") then return nil end
    for _idx, option in ipairs(ModelConstraints.getReasoningProfile(provider, model).options or {}) do
        if option == effort then return lookupMaxOutput(provider, model) end
    end
    return nil
end

-- Leading text of the Gemini-3 grounding tip. Shared so the generic rate-limit tip can
-- detect it and stay quiet — one error should never carry two tips saying the same thing.
local GROUNDING_TIP_HEAD = "Tip: This is a Google quota limit"

--- Append an actionable tip when a Gemini request carrying web search (grounding)
--- or book tools (function calling) fails with a 429/quota error on a model whose
--- free tier refuses that extra while it answers plain requests. The gating quota
--- is separate from the per-model daily request quota, and told from it by its words:
--- a used-up allowance names its limit ("limit: 20, model: ..."), the gate names none
--- (both seen 2026-12-26 on a free key).
---   Gemini 3.x: googleSearch is refused every time, functionDeclarations at times
---     (probed on a free-tier key: refused 2026-08-14, taken 2026-08-15 and
---     2026-12-26; provider_landscape doc 7b).
---   Gemini 4 Hydrogen, the shipped default and the one Gemini 4 model a free key
---     reaches: the search alone is refused, a forced tool call answers (measured
---     2026-12-09, model_refresh_2026-12). Carbon and Neon are paid only: a 429
---     there is a real limit and keeps the general tip.
--- Paid credits lift the gate (VERIFIED 2026-08-15, doc 7d: grounding + tools both
--- work on 3.6/3.7 with prepaid credits). The tip no longer names a 2.5 model as a
--- way out: Google is retiring 2.5 Flash and Pro, and a pick of either is sent as
--- a 3.x model (ModelLists._retired).
--- Plain text (emoji don't render in MuPDF). Returns err_msg unchanged unless every
--- condition holds.
--- @param err_msg string: user-facing error message already built
--- @param provider string|nil: provider id
--- @param model string|nil: model id
--- @param config table|nil: unified request config (for web-search/tools gating)
--- @return string
function ModelConstraints.maybeAppendGemini3GroundingHint(err_msg, provider, model, config)
    if type(err_msg) ~= "string" or err_msg == "" then return err_msg end
    if err_msg:find(GROUNDING_TIP_HEAD, 1, true) then return err_msg end  -- already said (re-decoration)
    if provider ~= "gemini" then return err_msg end
    local gen3 = type(model) == "string" and model:match("^gemini%-3") ~= nil
    local hydrogen = type(model) == "string" and model:match("^gemini%-4%-hydrogen") ~= nil
    if not (gen3 or hydrogen) then return err_msg end
    -- web search enabled? per-action override > global (mirrors gemini.lua)
    local ws = false
    if config then
        if config.enable_web_search ~= nil then
            ws = config.enable_web_search
        elseif config.features and config.features.enable_web_search then
            ws = true
        end
    end
    -- book tools on this request? (the gather/tool-turn config carries the specs)
    local tools = config and type(config.tools) == "table"
        and type(config.tools.specs) == "table" and #config.tools.specs > 0
    -- Hydrogen answers a tool call on a free key: only its search is refused
    if hydrogen then tools = false end
    if not (ws or tools) then return err_msg end
    local lowered = err_msg:lower()
    if not (lowered:find("429", 1, true)
            or lowered:find("resource_exhausted", 1, true)
            or lowered:find("quota", 1, true)) then
        return err_msg
    end
    if lowered:find("limit: %d") then return err_msg end  -- a used-up allowance, whatever it carried
    if hydrogen then
        return err_msg .. "\n\n" ..
            GROUNDING_TIP_HEAD .. ", not a plugin error. On free-tier keys, Google rejects " ..
            "requests that include web search, even though plain requests work. Options: " ..
            "turn off web search for this chat, switch to another provider, or add paid " ..
            "credits to your Gemini key in Google AI Studio (confirmed to lift this limit)."
    end
    return err_msg .. "\n\n" ..
        GROUNDING_TIP_HEAD .. ", not a plugin error. On free-tier keys, Google rejects " ..
        "requests that include web search, and at times those that include text search, even " ..
        "though plain requests work. Options: turn off web search and text search for this " ..
        "chat, switch to another provider, or add paid credits to your Gemini key in Google " ..
        "AI Studio (confirmed to lift this limit)."
end

--- THE rule for which model id a request is keyed under: the per-minute plan
--- memo (koassistant/request/rate_limits.lua), the context-window pre-check, the
--- effective answer budget and the handler on the wire must all use this one
--- string, or all be nil together (audit B3/F3 — four hand-written copies of
--- this rule keyed the memo under "provider/<default>" while the sizing read
--- passed a bare nil `config.model`, so the cap was written and read under
--- different keys and never applied).
---
--- Resolution: (1) `config.model` when it is a non-empty string, else (2) the
--- provider's own default via `Defaults.getProviderDefaults`, which covers
--- built-ins AND custom providers in one call (never `Defaults.ProviderDefaults[id]`,
--- nil for every custom id; never a handler's `getProviderKey()`, the shared
--- string "custom", on which all custom providers would collide), else (3) nil.
--- Deliberately NOT `provider_settings[provider].model`: no handler reads that
--- slot (they all read `config.model or defaults.model`; the merge copies the
--- top-level model INTO it, never out of it), so a stale per-provider entry
--- there would key the memo under a model the wire never carries.
---
--- Returns nil DELIBERATELY where the handler's last resort would be the
--- placeholder "default" (`config.model or defaults.model or "default"` in
--- openai_compatible.lua, and the same literal synthesized by
--- buildCustomProviderDefaults for a custom provider with no default_model):
--- keying a plan allowance under a string nobody named would be an invented
--- fact (audit F41; the placeholder reaching the wire is a separate fix).
--- The non-empty test is load-bearing, not tidiness: a custom provider whose
--- default_model was saved as "" must resolve to nil, not to "" ("" is truthy
--- in Lua, so it wins every `or` chain and reaches the memo as "custom_x/").
--- Pure: no new table, no new number.
--- @param config table|nil merged request config
--- @return string|nil model id, or nil when nobody named one
function ModelConstraints.dispatchModel(config)
    if type(config) ~= "table" then return nil end
    if type(config.model) == "string" and config.model ~= "" then
        return config.model
    end
    local provider = config.provider or config.default_provider
    if type(provider) ~= "string" or provider == "" then return nil end
    -- Inline require: this file has no file-level dependency on the api layer
    -- (defaults.lua pulls in koassistant_model_lists), and only this one
    -- function needs it.
    local Defaults = require("koassistant.api.defaults")
    local pd = Defaults.getProviderDefaults(provider,
        config.features and config.features.custom_providers)
    local m = pd and pd.model
    if type(m) == "string" and m ~= "" and m ~= "default" then
        return m
    end
    return nil
end

--- The answer budget a handler will put on the wire for this config, derived the
--- way the handlers derive it (per-minute admission limits need the exact number
--- to turn a refusal's "Requested M" into the prompt size): the action/user pin
--- (api_params, or a top-level additional_parameters pin), else the resolver over
--- the provider's own fallback (provider_settings[provider].additional_parameters
--- from defaults.lua / the custom-provider defaults, else the handlers' literal
--- 16384), clamped to the model ceiling, or the room Claude's highest levels get
--- (deepAnswerBudget). Pure; nil only for an unknown provider with no fallback at all.
--- @param provider string|nil
--- @param model string|nil
--- @param config table|nil merged request config
--- @return number|nil
function ModelConstraints.effectiveMaxTokens(provider, model, config)
    local pin = config and ((config.api_params and tonumber(config.api_params.max_tokens))
        or (config.additional_parameters and tonumber(config.additional_parameters.max_tokens)))
    if pin then return ModelConstraints.clampMaxTokens(provider, model, pin) end
    local output_config = config and config.api_params and config.api_params.output_config
    local room = type(output_config) == "table" and ModelConstraints.deepAnswerBudget(provider, model,
        output_config.effort, config.features and config.features.enable_streaming ~= false)
    if room then return room end
    local ps = config and config.provider_settings and provider and config.provider_settings[provider]
    local fallback = (ps and ps.additional_parameters and tonumber(ps.additional_parameters.max_tokens)) or 16384
    local v = ModelConstraints.resolveMaxTokens(provider, model, fallback)
    return ModelConstraints.clampMaxTokens(provider, model, v)
end

--- Does this error text carry a size/limit signature? THE list, exported so the
--- reader-facing hint below and the unattended ladder classifier
--- (koassistant/xray/xray_auto.lua) reach the same verdict about the same provider
--- sentence instead of matching their own sentences (audit B2/B2b, F36).
--- Deliberately NOT a bare "400"/"413" (too generic; the reason phrases are the
--- real cases). "tokens per min" covers OpenAI's spelling AND Groq's longer
--- "tokens per minute" — listing only the long one left OpenAI's canonical
--- per-minute 429 with no tip at all (F12).
--- @param err_msg string|nil
--- @return boolean
function ModelConstraints.isSizeError(err_msg)
    if type(err_msg) ~= "string" or err_msg == "" then return false end
    local lowered = err_msg:lower()
    return (lowered:find("payload too large", 1, true)
        or lowered:find("request entity too large", 1, true)
        or lowered:find("request too large", 1, true)
        or lowered:find("too large for model", 1, true)
        or lowered:find("context_length_exceeded", 1, true)
        or lowered:find("context length", 1, true)
        or lowered:find("available context size", 1, true)  -- llama.cpp's server
        or lowered:find("the model's context size", 1, true)  -- Featherless
        or lowered:find("max_model_len", 1, true)  -- vLLM
        or lowered:find("reduce your message size", 1, true)
        or lowered:find("reduce the length of the messages", 1, true)
        -- every per-minute TOKEN spelling, one definition (koassistant_rate_limits)
        or require("koassistant.request.rate_limits").hasPerMinuteSignature(lowered)) and true or false
end

--- Name the lever the FAILING SURFACE actually has (audit B14, F35). The old
--- advice named a scope popup and a source choice, which a library action, a
--- general chat and an artifact chat do not have — an artifact chat IS the
--- artifact. The request config already stamps which surface it came from
--- (koassistant/ui/dialogs.lua sets is_library_context / is_general_context on the
--- launching dialogs, _spoiler_live = false for artifact chat and
--- _xray_chat_active for X-Ray chat), so name only what the reader can reach.
--- A nil config (some callers pass none) falls back to the book wording.
--- @param config table|nil: unified request config
--- @param larger string|nil what else takes more (default: a larger per-minute limit)
--- @return string one plain-language sentence
local function sizeLeverSentence(config, larger)
    larger = larger or "a plan or provider with a larger per-minute limit"
    local f = type(config) == "table" and type(config.features) == "table" and config.features or nil
    if f then
        -- Library action: no scope popup and no source choice, the folder list
        -- is the only dial it has.
        if f.is_library_context then
            return "Options: pick fewer folders or books for the library scan " ..
                "(Settings, Library scanning), or switch to " .. larger .. "."
        end
        -- General chat: no book, so the size is the conversation plus attachments.
        if f.is_general_context then
            return "Options: start a new chat, attach less (the Attach button), or switch to " .. larger .. "."
        end
        -- Artifact chat (launchArtifactChat marks it with an explicit false):
        -- the artifact is the prompt, so there is nothing to narrow.
        if f._spoiler_live == false then
            return "This chat carries the whole artifact, so only a shorter artifact (a section " ..
                "X-Ray instead of one for the whole book), or " .. larger .. ", can run it."
        end
        if f._xray_chat_active then
            return "Options: start a new X-Ray chat, or switch to " .. larger .. "."
        end
    end
    return "Options: use a smaller scope (a section, \"Up to current position\", or " ..
        "\"AI knowledge only\" where the action offers a source choice), start a new chat if " ..
        "this one has grown long, or switch to " .. larger .. "."
end

--- Append an actionable tip when a request fails because the prompt (usually
--- extracted book text) is too large for the model/tier. Covers HTTP 413
--- ("request too large" / "payload too large") and HTTP 400 context_length_exceeded.
--- Free tiers — notably Groq — measure a single request against a tokens-per-minute
--- budget that is far smaller than the model's nominal context window, so this can
--- fire long before the context window is full. Plain text (emoji don't render in
--- MuPDF). Returns err_msg unchanged unless a size-limit signature matches. (issue #89)
--- EXACTLY ONE tip per refusal (audit B2): a burst is told to wait (that tip has
--- already fired), an admission refusal is told what was too big.
--- @param err_msg string: user-facing error message already built
--- @param provider string|nil: provider id
--- @param model string|nil: model id
--- @param config table|nil: unified request config
--- @return string
function ModelConstraints.maybeAppendContextLimitHint(err_msg, provider, model, config)
    if type(err_msg) ~= "string" or err_msg == "" then return err_msg end
    if not ModelConstraints.isSizeError(err_msg) then return err_msg end
    -- Decorating an already-decorated message (a retry surface re-reporting
    -- the same failure) must not stack a second tip, or read our own advice as
    -- a new refusal. prefixProviderModel guards its prefix the same way.
    local heads = ModelConstraints.HINT_HEADS
    for _idx, name in ipairs({ "admission", "context", "book_text", "grounding" }) do
        if err_msg:find(heads[name], 1, true) then return err_msg end
    end

    -- Per-minute admission refusal (docs/tpm_admission_plan.md): the plan's
    -- tokens-per-minute allowance could not admit prompt + requested answer
    -- budget. The old book-text tip was WRONG for this case (a 211-token
    -- dictionary lookup was told to lower "Max Text Characters"); say what
    -- actually happened, with the provider's own numbers.
    local RateLimits = require("koassistant.request.rate_limits")
    -- The window does not hold the text and an answer. Seen where the router found no
    -- length that fits beside the text (kind "window"), or where its resend was refused
    -- too: say how much the model takes, with the provider's own number.
    local overflow = ModelConstraints.parseMaxTokensError(err_msg)
    if overflow and overflow.limit then
        local larger = "a model with a larger context window"
        return err_msg .. "\n\n" ..
            "What happened: this model's context window is " .. tostring(overflow.limit) ..
            " tokens, for the text it is sent and its answer together, and this request needs more. " ..
            (overflow.kind == "window" and sizeLeverSentence(config, larger)
                or "If you keep seeing this, pick " .. larger .. ".")
    end

    local kind = RateLimits.refusalKind(err_msg)
    -- A burst means the allowance is already spent: it refills with time, not
    -- with a smaller request. maybeAppendRateLimitHint has already said "wait
    -- and try again", which is the right advice, so say nothing more here —
    -- explaining a burst as an admission refusal was a second, wrong tip (F1).
    if kind == "burst" then return err_msg end
    if kind == "admission" then
        local who = (type(provider) == "string" and provider ~= "") and provider or "This provider"
        -- refusalKind answers "admission" only after reading a limit and a larger
        -- requested size, so the numbers are there by construction. A per-minute
        -- wording that states no numbers (Cerebras, Anthropic, the plugin's own
        -- Gemini quota line) is a burst above: it keeps the wait-and-retry tip.
        local refusal = RateLimits.parseRefusal(err_msg)
        if not refusal then return err_msg end
        local text = "What happened: " .. who .. " counts the answer budget a request asks for " ..
            "(max_tokens) against your plan's per-minute token allowance before running it. " ..
            "This request asked for " .. tostring(refusal.requested) .. " tokens in total against an " ..
            "allowance of " .. tostring(refusal.limit) .. ".\n"
        -- Which half was too big? The refusal names prompt + budget; the budget we
        -- sent is the pin or the resolver's default (same derivation as the router).
        local sent = ModelConstraints.effectiveMaxTokens(provider, model, config)
        local prompt_tokens = RateLimits.promptTokensFromRefusal(refusal, sent)
        local budget_was_the_problem = prompt_tokens
            and (prompt_tokens + RateLimits.MARGIN + RateLimits.FLOOR) <= refusal.limit
        if budget_was_the_problem then
            text = text .. "KOAssistant resends such a request once with a smaller answer budget " ..
                "and remembers the allowance for this session. If you keep seeing this, wait a " ..
                "minute (the allowance refills) or pick a model or plan with a larger per-minute limit."
        else
            text = text .. "The request itself is larger than the allowance, so a smaller answer " ..
                "budget cannot help. " .. sizeLeverSentence(config)
        end
        return err_msg .. "\n\n" .. text
    end

    local tip = "Tip: This request was too large for the selected model.\n" ..
        "Actions like X-Ray and Recap send the book's text, which can exceed a model's input limit. Options:\n" ..
        "- Choose \"AI knowledge only\" or a single section when the action offers a source choice.\n" ..
        "- Lower \"Max Text Characters\" (Settings → Privacy & Data → Text Extraction).\n" ..
        "- Switch to a model/provider with a larger context window."
    if provider == "groq" then
        tip = tip .. "\n\nNote: Groq's free tier limits tokens a minute (about 6K-12K) far below the " ..
            "model's context window, so large book text is rejected even on 128K-window models. " ..
            "A paid Groq tier or a larger-context provider avoids this."
    end
    return err_msg .. "\n\n" .. tip
end

--- Turn one google.rpc.QuotaFailure violation into a plain-language line.
--- quotaId is a CamelCase token ("GenerateRequestsPerDayPerProjectPerModel-FreeTier",
--- "GenerateContentInputTokensPerModelPerMinute-FreeTier"); decode the parts we can and
--- otherwise print it verbatim — a raw id the user can search for still beats no id.
--- @param v table: one entry of details[].violations
--- @return string|nil
local function describeQuotaViolation(v)
    local id = type(v.quotaId) == "string" and v.quotaId ~= "" and v.quotaId or nil
    local value = (type(v.quotaValue) == "string" or type(v.quotaValue) == "number")
        and tostring(v.quotaValue) or nil
    if not id and not value then return nil end

    local unit = id and ((id:find("InputToken") and "input tokens")
        or (id:find("Request") and "requests")) or nil
    local period = id and ((id:find("PerDay") and "per day")
        or (id:find("PerMinute") and "per minute")) or nil
    local tier = (id and id:find("FreeTier")) and " (free tier)" or ""

    local line
    if value and unit and period then
        line = "Limit reached: " .. value .. " " .. unit .. " " .. period .. tier
    elseif value and id then
        line = "Limit reached: " .. id .. " = " .. value
    else
        line = "Limit reached: " .. (id or value)
    end

    local dims = type(v.quotaDimensions) == "table" and v.quotaDimensions or nil
    local dim_model = dims and type(dims.model) == "string" and dims.model ~= "" and dims.model or nil
    if dim_model then
        line = line .. ", model " .. dim_model
    end
    return line .. "."
end

--- Extract the machine-readable quota facts from a Google-style error body.
--- A 429 body carries a details[] array — google.rpc.QuotaFailure violations (quotaId,
--- quotaValue, quotaDimensions.model) and google.rpc.RetryInfo (retryDelay) — naming the
--- EXACT bucket that was hit: per-day vs per-minute, requests vs input tokens, free tier
--- vs paid. error.message only ever says "You exceeded your current quota, please check
--- your plan and billing details", so on its own it can't distinguish a 30-second speed
--- bump from a 24-hour wall — or either from a plugin bug. We used to drop the array.
--- Shape-gated, not provider-gated: any backend answering in google.rpc form gets it.
--- Every field is type-checked — luajson decodes JSON null to a truthy sentinel.
--- @param decoded table|nil: decoded error response body
--- @return string|nil: lines to append to the user-facing message, nil if none
function ModelConstraints.formatQuotaDetails(decoded)
    if type(decoded) ~= "table" then return nil end
    local err = type(decoded.error) == "table" and decoded.error or nil
    local details = err and type(err.details) == "table" and err.details or nil
    if not details then return nil end

    local lines = {}
    for _idx, d in ipairs(details) do
        if type(d) == "table" then
            if type(d.violations) == "table" then
                for _vidx, v in ipairs(d.violations) do
                    if type(v) == "table" then
                        local line = describeQuotaViolation(v)
                        if line then table.insert(lines, line) end
                    end
                end
            end
            if type(d.retryDelay) == "string" and d.retryDelay ~= "" then
                table.insert(lines, "You can retry in " .. d.retryDelay .. ".")
            end
        end
    end
    if #lines == 0 then return nil end
    return table.concat(lines, "\n")
end

--- True when an error message looks like a provider rate/quota refusal (HTTP 429 in its
--- various wordings). Used for the tip below and to decide whether offering a retry at
--- the display sites makes sense — rate limits are the one failure class where "try
--- again" is the correct response.
--- @param err_msg string|nil
--- @return boolean
function ModelConstraints.isRateLimitError(err_msg)
    if type(err_msg) ~= "string" then return false end
    local l = err_msg:lower()
    return (l:find("429", 1, true)
        or l:find("resource_exhausted", 1, true)
        or l:find("quota", 1, true)
        or l:find("rate limit", 1, true)
        or l:find("rate_limit", 1, true)
        or l:find("too many requests", 1, true)
        -- Per-minute token refusals (Groq sends them as HTTP 413): the
        -- allowance refills within a minute, so the persistent dialog with
        -- "Try again" is the right surface, not a 3-second toast. One
        -- signature definition (koassistant_rate_limits).
        or require("koassistant.request.rate_limits").hasPerMinuteSignature(l)) and true or false
end

--- True when an error message looks like a provider overload/capacity refusal (HTTP 503
--- in its various wordings). Same "try again is the correct response" class as rate
--- limits — a 2026-08-15 device round got a high-demand 503 as a vanishing toast with
--- no retry button. Wordings mirror XrayAuto.classifyStopReason's overloaded class.
--- @param err_msg string|nil
--- @return boolean
function ModelConstraints.isOverloadError(err_msg)
    if type(err_msg) ~= "string" then return false end
    local l = err_msg:lower()
    return (l:find("503", 1, true)
        or l:find("overload", 1, true)
        or l:find("high demand", 1, true)
        or l:find("capacity", 1, true)
        or l:find("try again later", 1, true)) and true or false
end

--- True when the provider refused because the ACCOUNT cannot pay or has hit a
--- spending cap: credits, balance, a quota exhausted for the billing period.
--- Waiting does not help and a smaller request does not either, so the tip
--- names the account and the unattended ladder stops instead of retrying
--- (borrowed from assistant.koplugin, which stops its retry loop on
--- insufficient_quota and billing walls). Needles are the providers' own machine
--- codes and sentences, each sourced in tests/unit/test_error_wordings.lua:
--- OpenAI's insufficient_quota, credit_balance_exhausted and the spend/usage
--- limit codes; Anthropic's "credit balance is too low", its "reached your ...
--- API usage limits" (the tier spend cap and a self-set spend limit) and the 402
--- billing_error type; DeepSeek's "Insufficient Balance"; OpenRouter's
--- "insufficient credits" / "requires more credits". Gemini's ordinary 429 says
--- "please check your plan and billing details" and is NOT one: that sentence
--- is deliberately not a needle (it is also OpenAI's insufficient_quota
--- sentence, which is why the consumers append the machine code).
--- @param err_msg string|nil
--- @return boolean
function ModelConstraints.isBillingWall(err_msg)
    if type(err_msg) ~= "string" or err_msg == "" then return false end
    local l = err_msg:lower()
    if l:find("insufficient_quota", 1, true)
            or l:find("credit_balance_exhausted", 1, true)
            or l:find("spend_limit_exceeded", 1, true)          -- organization_ / project_
            or l:find("organization_usage_limit_exceeded", 1, true)
            or l:find("credit balance is too low", 1, true)
            or l:find("billing_error", 1, true)
            or l:find("insufficient balance", 1, true)
            or l:find("insufficient credits", 1, true)
            or l:find("requires more credits", 1, true) then
        return true
    end
    return (l:find("reached your", 1, true) and l:find("api usage limits", 1, true)) and true or false
end

--- "wait" as a number the reader can act on.
local function waitSentence(seconds)
    local s = math.ceil(seconds)
    if s < 1 then s = 1 end
    if s >= 120 then
        return "The provider asks for a wait of about " .. math.ceil(s / 60) .. " minutes."
    end
    return "The provider asks for a wait of about " .. s .. (s == 1 and " second." or " seconds.")
end

--- The account-wall tip (HINT_HEADS.billing is its first words).
local function billingTip(err_msg, provider)
    local RateLimits = require("koassistant.request.rate_limits")
    local who = (type(provider) == "string" and provider ~= "") and provider or "the provider"
    local text = "Tip: this is an account limit at " .. who .. ", not a problem with the request. " ..
        "The message says the account's credits, balance or spending limit are used up, so waiting " ..
        "or sending a smaller request does not help. Add credits or raise the limit in your " .. who ..
        " account, then try again."
    -- OpenRouter's 402 names what the remaining credits cover; the router resends
    -- once at that budget when it is worth an answer (koassistant/request/gpt_query.lua).
    local afford = RateLimits.parseAffordable(err_msg)
    if afford then
        if afford >= RateLimits.FLOOR then
            text = text .. " The remaining credits cover an answer of at most " .. tostring(afford) ..
                " tokens; KOAssistant sends such a request again once with that answer budget."
        else
            text = text .. " The remaining credits cover an answer of at most " .. tostring(afford) ..
                " tokens, too few to answer with."
        end
    end
    return text
end

--- Append a provider-neutral explanation of what a 429 actually means. Free-tier
--- allowances are counted PER MODEL, and per minute as well as per day — the part users
--- can't infer from "quota exceeded for your plan": the same key answers one action and
--- refuses the next, and picking a different model looks like it fixed the plugin.
--- Skipped when the more specific grounding tip already fired. An account wall
--- (isBillingWall) gets its own tip instead, and a burst names the provider's
--- own wait when one was stated (the wording, or the retry-after header).
--- @param err_msg string: user-facing error message already built
--- @param provider string|nil: provider id
--- @param model string|nil: model id (the header wait is remembered per provider+model)
--- @param config table|nil: unified request config (whether the request carried book tools)
--- @return string
function ModelConstraints.maybeAppendRateLimitHint(err_msg, provider, model, config)
    if type(err_msg) ~= "string" or err_msg == "" then return err_msg end
    -- The account wall first: OpenAI's insufficient_quota also says "quota", so
    -- it would pass the rate-limit test below and be told to wait, which is
    -- exactly the advice that does not help (the account is empty, not the
    -- minute). Its own head guards re-decoration.
    if err_msg:find(ModelConstraints.HINT_HEADS.billing, 1, true) then return err_msg end
    if ModelConstraints.isBillingWall(err_msg) then
        return err_msg .. "\n\n" .. billingTip(err_msg, provider)
    end
    if not ModelConstraints.isRateLimitError(err_msg) then return err_msg end
    if err_msg:find(GROUNDING_TIP_HEAD, 1, true) then return err_msg end
    if err_msg:find(ModelConstraints.HINT_HEADS.burst, 1, true) then return err_msg end  -- already said
    -- Stand aside ONLY for an admission refusal, which gets its own explanation
    -- in maybeAppendContextLimitHint (with the provider's numbers when it states
    -- any, without them when it does not). A burst falls through to the wait tip
    -- below: the bucket refills with time, so waiting IS the right advice, and
    -- the old parseRefusal test suppressed the tip for exactly the case that
    -- needed it (audit B2, F12).
    if require("koassistant.request.rate_limits").refusalKind(err_msg) == "admission" then
        return err_msg
    end
    local who = (type(provider) == "string" and provider ~= "") and provider or "the provider"
    local tip = "Tip: this is " .. who .. "'s own rate limit, not a plugin error. These allowances are " ..
        "counted per model, and per minute as well as per day, so one API key can answer a " ..
        "request and refuse the next, and switching model can look like a fix. " ..
        "Options: wait and try again, pick a different model, or switch provider."
    -- The provider's own wait, when it named one (its wording, or the retry-after
    -- header the fetch child forwarded with the refusal). Advice here; the
    -- unattended checkpoint ladder waits it out (XrayAuto.retryDelayFor).
    local wait = require("koassistant.request.rate_limits").retryAfter(err_msg, provider, model)
    if wait then tip = tip .. " " .. waitSentence(wait) end
    -- (a day's requests, and this one could look things up: each question then takes a few)
    local specs = type(config) == "table" and type(config.tools) == "table" and config.tools.specs
    if type(specs) == "table" and #specs > 0 and err_msg:lower():find("requests per day", 1, true) then
        tip = tip .. " A question that is looked up in the text takes several requests: with Text Search off, a day's requests last longer."
    end
    return err_msg .. "\n\n" .. tip
end

--- Prefix an API failure with the provider/model it came from. Failures used to arrive
--- context-free ("You exceeded your current quota"), so a user on a per-model limit
--- couldn't see WHICH model refused — the most common source of "is it me or the
--- plugin?" reports. No-ops when the prefix is already present (retries) or when there
--- is no provider to name.
--- @param err_msg string
--- @param provider string|nil
--- @param model string|nil
--- @return string
function ModelConstraints.prefixProviderModel(err_msg, provider, model)
    if type(err_msg) ~= "string" or err_msg == "" then return err_msg end
    if type(provider) ~= "string" or provider == "" then return err_msg end
    local label = (type(model) == "string" and model ~= "") and (provider .. "/" .. model) or provider
    if err_msg:sub(1, #label + 1) == label .. ":" then return err_msg end
    return label .. ": " .. err_msg
end

--- The OpenAI Subscription's refusal of a model the ChatGPT plan does not include
--- (HINT_HEADS.plan is its first words). The Codex backend's wording blames "a
--- ChatGPT account", which reads as a broken login; it is the plan. Names the
--- Luna models, which every plan serves (sweeps of 2026-08-15 and 2026-10-11 on a
--- free account; the default is one since 2026-12-08); 6.1 Terra, the Sol and the
--- Astra models need a paid plan (OpenAI's Codex models page, read 2026-12-08). The
--- flagship tier points at such a model.
local CODEX_PLAN_NEEDLE = "not supported when using Codex with a ChatGPT account"
function ModelConstraints.maybeAppendSubscriptionPlanHint(err_msg, provider, model, config)
    if type(err_msg) ~= "string" or err_msg == "" then return err_msg end
    if provider ~= "openai_codex" then return err_msg end
    if err_msg:find(ModelConstraints.HINT_HEADS.plan, 1, true) then return err_msg end  -- already said
    if not err_msg:find(CODEX_PLAN_NEEDLE, 1, true) then return err_msg end
    local lists = require("koassistant.request.model_lists")
    local default_id = type(lists.openai_codex) == "table" and lists.openai_codex[1] or "gpt-6-luna"
    local tip = "Tip: your ChatGPT plan's Codex access does not include this model, so the request " ..
        "never ran. Every plan serves the Luna models (" .. default_id .. " is the default), free " ..
        "accounts included; the Terra, Sol and Astra models need a paid plan (Plus and up). Pick " ..
        "one your plan includes."
    return err_msg .. "\n\n" .. tip
end

--- The phrase that identifies each hint in a decorated error, one per branch and
--- pairwise exclusive, so a test can assert WHICH tip fired and that no second
--- one did (audit B2's invariant: exactly one tip per refusal). Not a UI string:
--- these are the needles, the wordings live in the functions above.
ModelConstraints.HINT_HEADS = {
    -- per-minute admission refusal, provider stated its numbers
    admission = "against an allowance of",
    -- generic wait-and-retry tip (bursts, daily buckets, requests-per-minute,
    -- and every per-minute wording that states no numbers)
    burst = "own rate limit, not a plugin error",
    -- a refused key at a provider with a server for each region (regionTip)
    region = "Tip: the request went to the region",
    -- context window overflow with a computable resend
    context = "this model's context window is",
    -- the book-text tip: a size error that is not a per-minute refusal
    book_text = "Tip: This request was too large for the selected model",
    grounding = GROUNDING_TIP_HEAD,
    -- an account wall: credits, balance or a spending cap (isBillingWall)
    billing = "Tip: this is an account limit",
    -- the OpenAI Subscription refusing a model the ChatGPT plan does not include
    plan = "Tip: your ChatGPT plan",
    -- a model that takes no picture (pictureRefusal, from the router, which
    -- alone knows that the request carried one)
    picture = "Tip: this model does not read images",
}

-- Whether a refusal is about the key the request carried: an authentication
-- status (401), a 403 that names the key, or a sentence saying the key is not
-- valid whatever the status (Google answers a key it cannot read with 400). Read
-- on the provider's words before a tip adds any: a message that already carries
-- one is never.
local function isKeyRefusal(err_msg)
    for _name, head in pairs(ModelConstraints.HINT_HEADS) do
        if err_msg:find(head, 1, true) then return false end
    end
    local status = err_msg:match("HTTP%s+(%d%d%d)") or err_msg:match("Error%s+(%d%d%d)")
    local l = err_msg:lower()
    local names_key = l:find("api[ _%-]?key") ~= nil
    local says_invalid = l:find("not valid", 1, true) or l:find("invalid", 1, true)
        or l:find("incorrect", 1, true)
    return status == "401" or (names_key and (status == "403" or says_invalid)) or false
end

--- The line that names the region a request went to, for the providers with a
--- server for each region (B614): a key made for another region is refused there
--- in the provider's ordinary words for a wrong key, so nothing in the refusal
--- points at the setting. Named in the words of its row in Settings
--- (SettingsSchema.regionOf). nil for a provider with one server, and with
--- an address of the reader's own (config.base_url), where the setting decides
--- nothing. Whoever shows a refused key asks this: the request's own error
--- (maybeAppendRegionHint), All Models at…, Test Model.
--- @param provider string|nil
--- @param config table|nil: `base_url` and `features` are read
--- @return string|nil
function ModelConstraints.regionTip(provider, config)
    config = type(config) == "table" and config or {}
    if config.base_url then return nil end
    local SettingsSchema = require("koassistant.ui.settings_schema")
    local region = SettingsSchema.regionOf(provider, config.features)
    if not region then return nil end
    local _ = require("koassistant.core.gettext")
    return require("ffi/util").template(_("Tip: the request went to the region %1, as set in %2. If your key was made for another region, pick that one there."),
        region, SettingsSchema.pathOf(provider .. "_region"))
end

--- Append regionTip to a refused key's message, once.
function ModelConstraints.maybeAppendRegionHint(err_msg, provider, _model, config)
    if type(err_msg) ~= "string" or not isKeyRefusal(err_msg) then return err_msg end
    local tip = ModelConstraints.regionTip(provider, config)
    -- (translated, so HINT_HEADS cannot tell that it stands there already)
    if not tip or err_msg:find(tip, 1, true) then return err_msg end
    return err_msg .. "\n\n" .. tip
end

--- The key a refused request carried, when the refusal is about the key (#125,
--- isKeyRefusal). Its name and source, its first 3 characters and its length, so a key cut
--- short on its way in (copied in KOReader without its start) or not the key the
--- reader meant shows at the moment it fails. Never the key's end: a decorated
--- error reaches crash.log (a background update's failure, an AI merge's) and the
--- image index (the prompt writer's failure), and a key's start is mostly its
--- public prefix ("AQ.", "sk-") while its end is not. Only a key among the
--- reader's own (the app's or apikeys.lua's): an OAuth token is nothing to compare.
--- A message already decorated gets none. A fact under the refusal, not a tip (no
--- HINT_HEADS entry).
--- @param err_msg string: the refusal, prefixed with the provider and model
--- @param provider string|nil
--- @param config table|nil: the request's config (api_key, features.api_keys)
--- @return string|nil
local KEY_SENT_HEAD = "The key sent ("
function ModelConstraints.keySentLine(err_msg, provider, config)
    if type(err_msg) ~= "string" or err_msg == "" or type(config) ~= "table" then return nil end
    local key = config.api_key
    if type(key) ~= "string" or key == "" then return nil end
    if err_msg:find(KEY_SENT_HEAD, 1, true) or not isKeyRefusal(err_msg) then return nil end
    local Base = require("koassistant.api.base")
    local features = type(config.features) == "table" and config.features or {}
    local entry
    for _idx, e in ipairs(Base.listApiKeys(provider, { readSetting = function() return features end })) do
        if e.key == key then
            entry = e
            break
        end
    end
    if not entry then return nil end
    local start = #key > 8 and ('begins with "' .. key:sub(1, 3) .. '" and ') or ""
    return KEY_SENT_HEAD .. (entry.alias and ('"' .. entry.alias .. '", ') or "")
        .. (entry.source == "gui" and "added in the app" or "from apikeys.lua") .. ") "
        .. start .. "is " .. #key .. " characters long. Compare it with your key: a key copied "
        .. "in KOReader can be missing its first few characters."
end

--- Single decoration point for API request failures: name the model, then append
--- whichever hints apply. The query sites call this instead of nesting maybeAppend*
--- calls, so a new hint is wired in one place.
--- @param err_msg string
--- @param provider string|nil
--- @param model string|nil
--- @param config table|nil: unified request config
--- @return string
function ModelConstraints.decorateRequestError(err_msg, provider, model, config)
    local out = ModelConstraints.prefixProviderModel(err_msg, provider, model)
    -- (both read the provider's own words, so before any tip is added)
    local key_line = ModelConstraints.keySentLine(out, provider, config)
    out = ModelConstraints.maybeAppendRegionHint(out, provider, model, config)
    out = ModelConstraints.maybeAppendGemini3GroundingHint(out, provider, model, config)
    out = ModelConstraints.maybeAppendRateLimitHint(out, provider, model, config)
    out = ModelConstraints.maybeAppendContextLimitHint(out, provider, model, config)
    out = ModelConstraints.maybeAppendSubscriptionPlanHint(out, provider, model, config)
    if key_line then out = out .. "\n\n" .. key_line end
    return out
end

--------------------------------------------------------------------------------
-- Reasoning resolution
--------------------------------------------------------------------------------

-- How a reasoning profile built from a provider's statement is shaped on that
-- provider's wire (applyReasoningParams sends by provider, so the profile has
-- to be the kind its branch expects).
--   family       true: the statement is laid over the family's unlisted entry
--                (ModelConstraints.unlisted), and says nothing where that entry
--                does not stand for the model
--   axis         the reasoning axis of the provider's requests
--   off_option   what stands for off on this wire (nil: the wire's own off)
--   open_ladder  the levels where the list states reasoning with no levels
--                of its own (OpenRouter: null "imposes no limit")
--   wire         how the request says it, for a provider with no branch of its
--                own in applyReasoningParams (api/openai_compatible.lua has the
--                wires)
--   try_off      true: where the list says that the model reasons and nothing
--                about off, off is asked for; a refusal then teaches
local STATED_SHAPE = {
    anthropic = { family = true },
    openrouter = { axis = "effort", open_ladder = { "low", "medium", "high" } },
    opencode = { axis = "effort", off_option = "none" },
    opencode_go = { axis = "effort", off_option = "none" },
    requesty = { axis = "effort", open_ladder = { "low", "medium", "high" }, try_off = true },
}

-- How a provider known from its documentation alone is told to reason or not,
-- as that documentation says (read 2026-12-27; docs/model_onboarding_plan.md
-- 12.1): nobody has tried them. One that is not named here, and every server a
-- person adds, gets the most common way, reasoning_effort with "none" for off.
local DOCUMENTED_WIRE = {
    chutes = "chat_template",
    featherless = "chat_template",
    novita = "enable_thinking_top",
    minimax = "thinking",
    doubao = "thinking",
}

--- The ways a request may tell this provider's models to reason or not (the
--- wires of api/openai_compatible.lua), the likeliest first: Test Model tries
--- them one after the other. nil for a provider with a way of its own, whose
--- branch of applyReasoningParams is the only one it has.
--- @param provider string
--- @return table|nil
function ModelConstraints.reasoningWays(provider)
    local params = {}
    ModelConstraints.applyReasoningParams(provider, params,
        { mode = "on", axis = "effort", effort = "high", profile = { wire = "effort" } })
    if not params.custom_reasoning then return nil end
    local documented = DOCUMENTED_WIRE[provider] or "effort"
    local ways = { documented }
    -- ("enable_thinking" alone is part of "chat_template")
    for _idx, way in ipairs({ "effort", "chat_template", "enable_thinking_top", "thinking", "reasoning" }) do
        if way ~= documented then ways[#ways + 1] = way end
    end
    return ways
end

local function statedShape(provider)
    if STATED_SHAPE[provider] then return STATED_SHAPE[provider] end
    if not ModelFacts.hasReader(provider) then return nil end
    local wire = DOCUMENTED_WIRE[provider] or "effort"
    return { axis = "effort", wire = wire, off_option = wire == "effort" and "none" or nil, try_off = true }
end

-- The levels of a model whose list says that it takes one and not which
local OPEN_LEVELS = { "low", "medium", "high" }

-- The level a profile takes in place of one it does not have: the nearest lower
-- level it has, its lowest when it has none below (a low wish never becomes a
-- high bill). A name outside the plugin's ladder, or a profile whose levels are,
-- resolves to the profile's default level.
local function nearestLevel(profile, wanted)
    local rank = {}
    for index, name in ipairs(ModelFacts.EFFORT_ORDER) do rank[name] = index end
    local wanted_rank = rank[wanted]
    local below, below_rank, lowest, lowest_rank
    for _idx, option in ipairs(profile.options) do
        local option_rank = rank[option]
        if option_rank then
            if wanted_rank and option_rank < wanted_rank and (not below_rank or option_rank > below_rank) then
                below, below_rank = option, option_rank
            end
            if not lowest_rank or option_rank < lowest_rank then
                lowest, lowest_rank = option, option_rank
            end
        end
    end
    if not wanted_rank then return profile.default_option or profile.options[1] end
    return below or lowest or profile.default_option or profile.options[1]
end

-- The reasoning profile a provider's statement, or a test (`tried`), gives a
-- model the plugin does not list, or nil where neither settles one (the next
-- step of getReasoningProfile then decides, as before). "Cannot be turned off"
-- makes Off the lowest level; the levels are the stated ones, and the way to say
-- it is the one a test found to work, else the provider's documented one.
local function statedProfile(provider, model, stated)
    local shape = statedShape(provider)
    if not shape or stated.reasoning == nil then return nil end
    local wire, off_option = shape.wire, shape.off_option
    if stated.wire then
        wire = stated.wire
        off_option = wire == "effort" and "none" or nil
    end
    local base
    if shape.family then
        local entry = unlistedDefault(provider, model)
        if not entry then return nil end
        base = entry.profile
    end
    if stated.reasoning == false then
        return { match = model, stated = true, axis = "none", default_state = "off",
            can_disable = false, can_enable = false }
    end
    local can_disable, assumed_off = stated.can_disable, nil
    if can_disable == nil then
        can_disable, assumed_off = base and base.can_disable, true
        if can_disable == nil and shape.try_off then can_disable = true end
    end
    if can_disable == nil then return nil end
    local default_state = base and base.default_state or "on"
    if stated.default_on == false and can_disable then default_state = "off" end
    local named = type(stated.efforts) == "table" and #stated.efforts > 0
    local options = named and stated.efforts or (base and base.options) or shape.open_ladder
        -- (a model that is quiet unless asked needs a level to be asked with,
        -- where a level is the only way to ask)
        or (stated.open_efforts or (wire == "effort" and default_state == "off")) and OPEN_LEVELS or nil
    local axis = base and base.axis or shape.axis
    if not options then
        -- it reasons and the list names no level: off and on where it can be
        -- turned off (on sends nothing: the model's own default), else nothing
        -- to steer
        if not can_disable then
            return { match = model, stated = true, axis = "none", default_state = "on",
                can_disable = false, can_enable = false }
        end
        return { match = model, stated = true, axis = "binary", default_state = default_state,
            can_disable = true, can_enable = true, assumed_off = assumed_off, off_option = off_option, wire = wire,
            stance_map = { minimal = { state = "off" }, maximum = { state = "on" } } }
    end
    -- The level when reasoning is asked for with none named: the one the list
    -- states, else the family's, else "high" or the nearest level below it.
    -- (Three reads, never an ipairs over them: a missing first one would end it.)
    local default_option = stated.default_effort
    if not (default_option and listedIn(options, default_option)) then
        default_option = base and base.default_option
    end
    if not (default_option and listedIn(options, default_option)) then
        default_option = listedIn(options, "high") and "high" or nearestLevel({ options = options }, "high")
    end
    return { match = model, stated = true, axis = axis, default_state = default_state,
        can_disable = can_disable, can_enable = true, assumed_off = assumed_off,
        options = options, assumed_options = not named or nil, default_option = default_option, wire = wire,
        off_option = can_disable and (stated.off or off_option) or nil,
        stance_map = {
            minimal = can_disable and { state = "off" } or { state = "on", option = options[1] },
            maximum = { state = "on", option = options[#options] },
        },
        needs_no_sampling = base and base.needs_no_sampling or nil }
end

-- A profile as a refusal's lesson corrects it (ModelOverrides.learned), or the
-- profile itself where the lesson changes nothing. "Off is refused" makes off
-- the lowest level and the model one that reasons; "the parameter is refused"
-- leaves nothing to send; the levels are the ones the refusal named, or the
-- profile's without the refused ones (an effort axis only: a budget profile's
-- names stand for numbers). The copy carries `learned = true`.
local function learnedProfile(profile, learned)
    if profile.axis == "none" then return profile end
    if learned.reasoning_param == false then
        return { match = profile.match, learned = true, axis = "none",
            default_state = profile.default_state, can_disable = false, can_enable = false }
    end
    local out, changed = {}, false
    for key, value in pairs(profile) do out[key] = value end
    if (profile.axis == "effort" or profile.axis == "adaptive_effort")
            and type(profile.options) == "table" and #profile.options > 0 then
        local options
        if type(learned.efforts) == "table" and #learned.efforts > 0 then
            options = {}
            for _idx, level in ipairs(learned.efforts) do options[#options + 1] = level end
            -- (named now, be they the very ones that were assumed)
            changed, out.assumed_options = profile.assumed_options ~= nil, nil
        elseif type(learned.no_efforts) == "table" and #learned.no_efforts > 0 then
            options = {}
            for _idx, level in ipairs(profile.options) do
                if not listedIn(learned.no_efforts, level) then options[#options + 1] = level end
            end
        end
        if options and #options > 0 and table.concat(options, ",") ~= table.concat(profile.options, ",") then
            out.options = options
            changed = true
        end
    end
    if learned.can_disable == false and profile.can_disable ~= false then
        out.can_disable = false
        out.assumed_off, out.off_option = nil, nil
        out.default_state = "on"
        changed = true
    end
    if not changed then return profile end
    out.learned = true
    local options = out.options
    local function fits(level)
        return type(level) == "string" and type(options) == "table" and listedIn(options, level)
    end
    if type(options) == "table" and #options > 0 and type(out.default_option) == "string"
            and not fits(out.default_option) then
        out.default_option = nearestLevel({ options = options }, out.default_option)
    end
    -- the stances follow what the model takes now: one that stood at an end of
    -- the levels stands at that end of the new ones, one that names a level
    -- the model lacks moves to the end it was nearer
    local map = profile.stance_map or {}
    local was = type(profile.options) == "table" and profile.options or {}
    local lowest = type(options) == "table" and options[1] or nil
    local highest = type(options) == "table" and options[#options] or nil
    local minimal, maximum = map.minimal, map.maximum
    if type(minimal) == "table" then
        if minimal.state == "off" and out.can_disable == false then
            minimal = { state = "on", option = type(lowest) == "string" and lowest or nil }
        elseif type(minimal.option) == "string" and type(lowest) == "string"
                and (minimal.option == was[1] or not fits(minimal.option)) then
            minimal = { state = minimal.state, option = lowest }
        end
    end
    if type(maximum) == "table" and type(maximum.option) == "string" and type(highest) == "string"
            and (maximum.option == was[#was] or not fits(maximum.option)) then
        maximum = { state = maximum.state, option = highest }
    end
    out.stance_map = { minimal = minimal, maximum = maximum }
    return out
end

-- The profile before any lesson, and who says so: the reader's own ("user") is
-- corrected by nothing.
local baseReasoningProfile

--- Look up the reasoning profile for a provider/model.
--- What the provider's own refusal taught about this exact id (B953,
--- ModelOverrides.learned) corrects whatever the steps below give, the
--- reader's own profile excepted.
--- Resolution: user profile (custom_models.lua, first match) → for a model the
--- plugin has not tried, the profile a test or its provider's own list gives it
--- (ModelConstraints.statedFacts; for a provider known from its documentation a
--- row that names this very model comes after a test and before the list), then
--- its family's unlisted profile (ModelConstraints.unlisted),
--- never the row of an older model its name starts with → builtin list (first
--- prefix match; a `generic = true` catch-all yields to derived metadata that says
--- the model has NO controllable reasoning) → synthetic passthrough for
--- unknown/custom models (axis="none" => resolver emits nothing => request untouched).
--- @param provider string|nil
--- @param model string|nil
--- @return table profile
function ModelConstraints.getReasoningProfile(provider, model)
    return (ModelConstraints.reasoningFrom(provider, model))
end

--- The same, and who says so (the layers: capabilityFrom; nil with `unknown = true`:
--- nobody). Levels nobody named, only the usual ones, carry `assumed_options`; whether it
--- can be turned off, where nobody says it, `assumed_off`.
--- @return table profile, string|nil layer
function ModelConstraints.reasoningFrom(provider, model)
    local profile, layer = baseReasoningProfile(provider, model)
    if layer == "user" or type(model) ~= "string" then return profile, layer end
    local learned = ModelOverrides.learned(provider, model)
    if learned then
        local corrected = learnedProfile(profile, learned)
        if corrected ~= profile then return corrected, "learned" end
    end
    return profile, layer
end

baseReasoningProfile = function(provider, model)
    local user_profile = ModelOverrides.findProfile(provider, model)
    if user_profile then
        return user_profile, "user"
    end
    local list = provider and ModelConstraints.reasoning_profiles[provider]
    local stated = ModelConstraints.statedFacts(provider, model)
    if stated then
        -- A row of ours that names this very model, of a provider known from
        -- its documentation (statedFacts answers for no other listed model):
        -- it copies what the same model did where it was tried, or a page that
        -- says more than the list does
        for _idx, row in ipairs(not stated.tried and list or {}) do
            if row.match ~= "" and isSnapshotOf(model, row.match) then return row, "row" end
        end
        local profile = statedProfile(provider, model, stated)
        if profile then return profile, saidBy(provider, model, "reasoning") end
    end
    local unlisted = unlistedDefault(provider, model)
    if unlisted then
        return unlisted.profile, "family"
    end
    local layer
    if list then
        for _, p in ipairs(list) do
            if prefixMatch(model, p.match) then
                if p.generic
                        and ModelOverrides.derivedParam(provider, model, "reasoning") == false then
                    layer = "server"  -- meta-provider catch-all, but the backend model can't reason
                    break
                end
                return p, "row"
            end
        end
    end
    -- Passthrough for a model we do not recognize. `unknown` distinguishes it
    -- from a CURATED axis="none" entry (a model we know does not reason): the
    -- two look identical otherwise, but callers that must fail safe around
    -- reasoning need to tell "known not to reason" from "no idea".
    return {
        axis = "none",
        default_state = "off",
        can_disable = false,
        can_enable = false,
        unknown = true,
    }, layer
end

-- Extract a {state, option} intent from a stored preference table, or nil if the
-- pref carries no reasoning fields (so resolution falls through to the next layer).
-- state="default" is the explicit "Model API default" sentinel: unlike nil (which
-- falls through to the stance layer), it pins this model to send_nothing.
local function prefDesired(pref)
    if not pref then return nil end
    if pref.state == "default" then
        return { api_default = true }
    end
    if pref.state ~= nil or pref.effort ~= nil or pref.budget ~= nil then
        return { state = pref.state, option = pref.effort or pref.budget }
    end
    return nil
end

-- The steps for all models that name a level. The two at the ends, "minimal"
-- (off where possible) and "maximum", are each profile's own: its stance_map.
local LEVEL_STEPS = { low = true, medium = true, high = true }

--- What a step of the reasoning for all models (ReasoningPrefs.STEPS) asks of one
--- model, read from its profile alone. Low keeps the thinking short and starts
--- none: a model that thinks only when it is asked to stays as it is. Medium and
--- High ask for it. A level the model lacks becomes the nearest one below it
--- (resolveReasoning); a model that only knows on and off is turned on, unless it
--- is on by itself.
--- @param profile table getReasoningProfile's
--- @param step string "default" | "minimal" | "low" | "medium" | "high" | "maximum"
--- @return table|nil { state, option }; nil = nothing is sent
function ModelConstraints.stepAsks(profile, step)
    local ends = profile.stance_map or {}
    if step == "minimal" or step == "maximum" then return ends[step] end
    if not LEVEL_STEPS[step] then return nil end
    local when_asked = profile.default_state == "off"
    if step == "low" and when_asked then return nil end
    if profile.axis == "binary" then return when_asked and ends.maximum or nil end
    return { state = "on", option = step }
end

--- Resolve the effective reasoning decision for a request.
--- Precedence (highest first):
---   action_override > session_override > model_pref > global_stance >
---   model natural default.
--- session_override is the one-shot per-chat layer (Quick controls chip —
--- controls_parity_plan.md §10): same shape as action_override, deliberately
--- BELOW it so actions with an explicit reasoning_config (quiz JSON contract
--- etc.) stay protected.
--- @param provider string
--- @param model string
--- @param layers table { global_stance = a step for all models (stepAsks),
---                       model_pref={state=,effort=,budget=}|nil,
---                       action_override={force="on"|"off", effort=, budget=}|nil,
---                       session_override={force="on"|"off", effort=, budget=}|nil }
--- @return table decision { mode="on"|"off", axis, effort, budget, send_nothing,
---                          needs_temp_1, needs_no_sampling, off_option, profile,
---                          step = the step for all models that decided (nil:
---                          another layer did, or the step is "default"); with
---                          send_nothing, that step changes nothing on this model }
function ModelConstraints.resolveReasoning(provider, model, layers)
    layers = layers or {}
    local profile = ModelConstraints.getReasoningProfile(provider, model)
    local decision = {
        axis = profile.axis,
        profile = profile,
        needs_no_sampling = profile.needs_no_sampling or false,
        off_option = profile.off_option,
    }

    -- axis "none": no controllable reasoning. Report natural state, emit nothing.
    if profile.axis == "none" then
        decision.mode = (profile.default_state == "on") and "on" or "off"
        decision.send_nothing = true
        decision.needs_temp_1 = false
        return decision
    end

    -- 1. Resolve desired {state, option} by precedence (highest non-nil wins).
    local desired
    local ao = layers.action_override
    local so = layers.session_override
    if ao and ao.force == "off" then
        desired = { state = "off" }
    elseif ao and ao.force == "on" then
        desired = { state = "on", option = ao.effort or ao.budget }
    elseif so and so.force == "off" then
        desired = { state = "off" }
    elseif so and so.force == "on" then
        desired = { state = "on", option = so.effort or so.budget }
    else
        desired = prefDesired(layers.model_pref)
        if desired and desired.api_default then
            -- Explicit per-model "Model API default": resolve exactly like the
            -- "default" stance (emit nothing), SUPPRESSING the stance layer.
            desired = nil
        elseif not desired then
            local step = layers.global_stance or "default"
            desired = ModelConstraints.stepAsks(profile, step)
            if step ~= "default" then decision.step = step end
            -- as little as the model has, whatever that is on this one
            if step == "minimal" then decision.wants_off = desired ~= nil end
            -- "default" => desired stays nil => send_nothing (model behaves naturally)
        end
    end

    decision.send_nothing = (desired == nil)
    -- Off was asked for, whatever the model makes of it below: one that cannot
    -- stop reasoning runs at its lowest level, and thinkingDisplay leaves out
    -- the words nobody asked for
    if desired and desired.state == "off" then decision.wants_off = true end

    -- 2. Resolve concrete state, clamped to capability.
    local state = (desired and desired.state) or profile.default_state
    local clamped_from_off = false
    if state == "off" and not profile.can_disable then
        state = "on"
        clamped_from_off = true  -- can't truly disable (e.g. Perplexity, Mistral)
    end
    if state == "on" and not profile.can_enable and profile.default_state == "off" then
        state = "off"
    end
    decision.mode = state

    -- 3. Resolve option (effort level / budget). When we had to clamp "off" up to
    -- "on" (can't disable), prefer the lowest level rather than the default.
    local option = desired and desired.option
    if not option then
        if clamped_from_off and profile.options and profile.options[1] then
            option = profile.options[1]
        else
            option = profile.default_option
        end
    end
    -- A level the profile does not list (a pref stored for another model, an
    -- action's effort from another provider's ladder) resolves to the nearest
    -- lower level the profile has, never to a literal the provider refuses
    -- (the sweep of 2026-11-06); budget numbers are untouched
    if type(option) == "string" and type(profile.options) == "table" and #profile.options > 0
            and not listedIn(profile.options, option) then
        option = nearestLevel(profile, option)
    end

    decision.option = (type(option) == "string") and option or nil  -- resolved level name (for display)
    if profile.axis == "effort" or profile.axis == "adaptive_effort" then
        decision.effort = option
    elseif profile.axis == "budget" then
        if type(option) == "number" then
            decision.budget = option
        elseif type(option) == "string" and profile.budget_map and profile.budget_map[option] then
            decision.budget = profile.budget_map[option]
        elseif profile.budget_map and profile.default_option then
            decision.budget = profile.budget_map[profile.default_option]
        end
    end

    decision.needs_temp_1 = (profile.needs_temp_1 and state == "on") or false

    return decision
end

--- Parse a per-action reasoning override into a per-provider intent for the resolver.
--- Supports the new schema (string "off", { default=... } for every provider, a
--- value per provider; a value is "off", "on" or { effort = } / { level = } /
--- { budget = }) and the legacy fields (action.reasoning /
--- action.extended_thinking + effort/budget).
--- @param action table|nil
--- @param provider string
--- @return table|nil  nil (inherit) | {force="off"} | {force="on", effort=, budget=}
function ModelConstraints.parseActionReasoning(action, provider)
    if not action then return nil end

    local rc = action.reasoning_config
    if rc ~= nil then
        if rc == "off" then return { force = "off" } end
        if type(rc) == "table" then
            local entry = rc[provider]
            -- No entry for this provider: the table's own default, which is
            -- also how one level for every provider is stored. A level the
            -- model does not have becomes the nearest one below it
            -- (resolveReasoning)
            if entry == nil then entry = rc.default end
            if entry == "off" or entry == false then return { force = "off" } end
            if entry == "on" or entry == true then return { force = "on" } end
            if type(entry) == "table" then
                return {
                    force = "on",
                    effort = entry.effort or entry.level,  -- level = Gemini 3 thinkingLevel
                    budget = entry.budget,
                }
            end
            return nil
        end
        return nil
    end

    -- Legacy fields
    if action.reasoning == "off" or action.extended_thinking == "off" then
        return { force = "off" }
    end
    if action.reasoning == "on" or action.extended_thinking == "on" then
        return {
            force = "on",
            effort = action.reasoning_effort or action.reasoning_depth,
            budget = action.thinking_budget,
        }
    end

    return nil
end

-- An answer budget below this is left to the handler's own default when the
-- model reasons or may reason: reasoning spends the same budget, and a small
-- one came back as an empty answer (koassistant/ui/dialogs.lua's headroom rule
-- at the bake; healedApiParams below when a lesson turns reasoning on).
ModelConstraints.REASONING_HEADROOM_FLOOR = 16384

--- A request's baked parameters as a lesson about its model corrects them
--- (B953): a config baked before the lesson (the request that was refused, a
--- chat's later reply) asked for an off or a level the model refuses. Returns
--- a corrected COPY, or nil where nothing changes (no lesson about reasoning,
--- a request that says nothing about reasoning, a decision the lesson leaves
--- as it is). The tool choice and the temperature need no such step: the body
--- builders ask supportsCapability and apply() at each request.
--- A request with tools for a model that takes them only while it does not
--- reason (Test Model found it) goes out with its reasoning off.
--- @param provider string
--- @param model string  the exact id the request goes out under
--- @param api_params table|nil  the baked parameters (never changed); nil for a
---   search that goes out before its action's request is baked
--- @param with_tools boolean|nil  whether the request declares tools
--- @return table|nil
function ModelConstraints.healedApiParams(provider, model, api_params, with_tools)
    if type(model) ~= "string" then return nil end
    api_params = type(api_params) == "table" and api_params or {}
    local old = type(api_params._reasoning) == "table" and api_params._reasoning or nil
    local known = with_tools and ModelConstraints.statedFacts(provider, model)
    local intent
    if known and known.tools_end_thinking then
        intent = { force = "off" }
    else
        local learned = ModelOverrides.learned(provider, model)
        if not learned or (learned.can_disable == nil and learned.reasoning_param == nil
                and learned.efforts == nil and learned.no_efforts == nil) then
            return nil
        end
        if not old or old.send_nothing or old.axis == "none" then return nil end
        -- what the baked decision asked for, resolved again on the corrected profile
        intent = old.mode == "off" and { force = "off" }
            or { force = "on", effort = old.effort, budget = old.budget }
    end
    local decision = ModelConstraints.resolveReasoning(provider, model, { action_override = intent })
    if old then
        decision.wants_off = decision.wants_off or old.wants_off  -- (what was asked for stays asked for)
        if decision.mode == old.mode and decision.effort == old.effort
                and decision.budget == old.budget and decision.axis == old.axis then
            return nil
        end
    end
    local healed = {}
    for key, value in pairs(api_params) do healed[key] = value end
    for _idx, key in ipairs(ModelConstraints.REASONING_WIRE_KEYS) do healed[key] = nil end
    healed._reasoning = decision
    ModelConstraints.applyReasoningParams(provider, healed, decision)
    if decision.mode == "on" and type(healed.max_tokens) == "number"
            and healed.max_tokens < ModelConstraints.REASONING_HEADROOM_FLOOR then
        healed.max_tokens = nil
    end
    return healed
end

--- Translate a resolved reasoning decision into provider-specific api_params keys
--- (mutated in place). Wire format matches the existing per-provider builders.
--- Emits nothing when decision.send_nothing is true (model behaves at API default).
--- @param provider string
--- @param api_params table  (mutated in place)
--- @param decision table    (from resolveReasoning)
-- Reasoning wire keys applyReasoningParams may write. Single source of truth:
-- koassistant/ui/dialogs.lua clears these when rebasing a config, and the loading
-- dialog inspects them for display.
ModelConstraints.REASONING_WIRE_KEYS = {
    "thinking", "output_config", "reasoning", "thinking_budget", "thinking_level",
    "deepseek_thinking", "zai_thinking", "kimi_thinking", "qwen_thinking",
    "openrouter_reasoning", "requesty_reasoning", "groq_reasoning", "nvidia_reasoning", "mistral_reasoning",
    "together_reasoning", "fireworks_reasoning", "xai_reasoning", "opencode_reasoning",
    "a2agent_reasoning", "nanogpt_reasoning",
    "perplexity_reasoning", "custom_reasoning", "_reasoning",
}

--- Display-only: does this request's computed api_params actually ENABLE
-- reasoning? The loading dialog used a bare truthiness check, so an explicit
-- disable (thinking={type="disabled"} or Sonnet 5.5's "between_tools",
-- {enabled=false}, {on=false}, effort "none", budget 0) displayed as
-- "Reasoning enabled" (maintainer device
-- report 2026-08-02, translate action). Mirrors applyReasoningParams' off
-- shapes; anything non-nil that is not an explicit disable counts as on.
function ModelConstraints.reasoningDisplayEnabled(api_params)
    if type(api_params) ~= "table" then return false end
    for _idx, key in ipairs(ModelConstraints.REASONING_WIRE_KEYS) do
        -- the decision record is no wire key (the list keeps it for the
        -- rebase clear): a request that sends nothing showed the reasoning
        -- line through it (the sweep of 2026-11-06)
        local v = key ~= "_reasoning" and api_params[key] or nil
        if v ~= nil and v ~= false and v ~= 0 and v ~= "none" then
            if type(v) ~= "table" then return true end
            if v.type ~= "disabled" and v.type ~= "between_tools" and v.enabled ~= false
                    and v.on ~= false and v.effort ~= "none" then
                return true
            end
        end
    end
    return false
end

function ModelConstraints.applyReasoningParams(provider, api_params, decision)
    if not api_params or not decision then return end
    if decision.send_nothing or decision.axis == "none" then return end
    local on = (decision.mode == "on")

    if provider == "anthropic" then
        if on then
            if decision.axis == "adaptive_effort" then
                api_params.thinking = { type = "adaptive" }
                api_params.output_config = { effort = decision.effort }
            elseif decision.axis == "budget" then
                api_params.thinking = {
                    type = "enabled",
                    budget_tokens = math.max(decision.budget or 32000, 1024),
                }
            end
        elseif decision.profile and decision.profile.default_state == "on" then
            -- Model thinks by DEFAULT (e.g. Sonnet 5: omitting `thinking` runs adaptive).
            -- Omission would still think, so emit an explicit disable to honor the off
            -- decision; a model that refuses "disabled" names its lowest setting
            -- (off_option: Sonnet 5.5 "between_tools").
            api_params.thinking = { type = decision.off_option or "disabled" }
        end
        -- else (off + default-off, e.g. Opus/Sonnet 4.6): emit nothing (Anthropic reasons
        -- only when `thinking` is present).
    elseif provider == "openai" or provider == "openai_codex" then
        if on then api_params.reasoning = { effort = decision.effort }
        -- A model that reasons by default turns off only when told (gpt-6 sol/luna:
        -- effort "none"); a default-off model (gpt-5.6) has no off_option and stays silent.
        elseif decision.off_option then api_params.reasoning = { effort = decision.off_option } end
    elseif provider == "gemini" then
        if decision.axis == "budget" then
            api_params.thinking_budget = on and (decision.budget or -1) or 0
        elseif decision.axis == "effort" then  -- Gemini 3 thinkingLevel
            if on then api_params.thinking_level = decision.effort end
        end
    elseif provider == "deepseek" then
        api_params.deepseek_thinking = { type = on and "enabled" or "disabled" }
    elseif provider == "kimi" then
        -- kimi-k2.6 thinks by DEFAULT; only an explicit OFF needs a wire param
        -- (thinking = {type="disabled"}, probed 2026-08-15 — reasoning tokens
        -- 311 → 1). {type="enabled"} never probed, and on == the API default,
        -- so emit nothing for on. kimi.lua translates and drops temperature
        -- (temp is mode-locked; see the forced-params note).
        if not on then api_params.kimi_thinking = { type = "disabled" } end
    elseif provider == "qwen" then
        -- The curated Qwen rows think by DEFAULT; only an explicit OFF needs a wire
        -- param (enable_thinking=false, battery 2026-10-14). qwen.lua translates.
        if not on then api_params.qwen_thinking = { enabled = false } end
    elseif provider == "zai" then
        api_params.zai_thinking = { type = on and "enabled" or "disabled" }
    elseif provider == "openrouter" then
        -- off reaches here only for disable-CAPABLE backends (mandatory families carry
        -- can_disable=false so their minimal stance resolves to lowest effort, never off).
        -- A curated row that is off by default is off by sending nothing (Fable 5.1
        -- refuses enabled=false yet does not think unasked, as on its own API); the
        -- generic catch-all keeps the explicit off.
        local p = decision.profile
        if on then api_params.openrouter_reasoning = { effort = decision.effort }
        elseif not (p and p.default_state == "off" and not p.generic) then
            api_params.openrouter_reasoning = { enabled = false }
        end
    elseif provider == "requesty" then
        -- Same rule as openrouter: a curated row that is off by default is off by
        -- sending nothing (Fable 5.1); the generic catch-all keeps the explicit off.
        local p = decision.profile
        if on then api_params.requesty_reasoning = { effort = decision.effort }
        elseif not (p and p.default_state == "off" and not p.generic) then
            api_params.requesty_reasoning = { enabled = false }
        end
    elseif provider == "nvidia" then
        -- "none" fully disables (probed); nvidia.lua puts either onto reasoning_effort.
        if on then api_params.nvidia_reasoning = { effort = decision.effort }
        elseif decision.off_option then api_params.nvidia_reasoning = { effort = decision.off_option } end
    elseif provider == "groq" then
        if on then api_params.groq_reasoning = { effort = decision.effort } end
    elseif provider == "mistral" then
        -- Large 4 cannot stop thinking (can_disable=false), so only on is sent: the
        -- level, which mistral.lua puts on reasoning_effort (B894).
        if on then api_params.mistral_reasoning = { effort = decision.effort } end
    elseif provider == "together" then
        -- The curated rows reason by default (batteries 2026-12-08), so off has to be
        -- SENT: their off_option "none", which all four accept.
        if on then api_params.together_reasoning = { effort = decision.effort }
        elseif decision.off_option then api_params.together_reasoning = { effort = decision.off_option } end
    elseif provider == "fireworks" then
        -- Every model reasons by default here, so off has to be SENT: the catch-all's
        -- off_option "none" (accepted by every curated id that can turn off; glm-5p3
        -- and gpt-oss carry can_disable=false and never resolve to off).
        if on then api_params.fireworks_reasoning = { effort = decision.effort }
        elseif decision.off_option then api_params.fireworks_reasoning = { effort = decision.off_option } end
    elseif provider == "opencode" or provider == "opencode_go" then
        -- "none" disables where the profile says it can (probed 2026-09-05 on
        -- each endpoint); opencode.lua puts either onto reasoning_effort (one
        -- api_params key for both providers, one handler family).
        if on then api_params.opencode_reasoning = { effort = decision.effort }
        elseif decision.off_option then api_params.opencode_reasoning = { effort = decision.off_option } end
    elseif provider == "a2agent" then
        -- On = the level (effort axis), or on a binary model a bare enable
        -- only where reasoning is not already the default (MiniMax-M3 rejects
        -- thinking={type="enabled"}). Off is thinking={type="disabled"},
        -- never effort "none": deepseek-v4-flash and MiniMax-M3 keep thinking
        -- on "none" (probed 2026-09-27). a2agent.lua translates.
        if on then
            if decision.effort then
                api_params.a2agent_reasoning = { effort = decision.effort }
            elseif not (decision.profile and decision.profile.default_state == "on") then
                api_params.a2agent_reasoning = { enabled = true }
            end
        else
            api_params.a2agent_reasoning = { enabled = false }
        end
    elseif provider == "nanogpt" then
        -- Off is the row's off_option where it has one ("none"), else the bare
        -- switch: each model takes one of the two (batteries 2026-12-24).
        -- nanogpt.lua translates.
        if on then
            api_params.nanogpt_reasoning = { effort = decision.effort }
        elseif decision.off_option then
            api_params.nanogpt_reasoning = { effort = decision.off_option }
        else
            api_params.nanogpt_reasoning = { enabled = false }
        end
    elseif provider == "xai" then
        if on then
            api_params.xai_reasoning = { effort = decision.effort }
        elseif decision.off_option then
            api_params.xai_reasoning = { effort = decision.off_option }  -- e.g. "none"
        end
    elseif provider == "perplexity" then
        if on then api_params.perplexity_reasoning = { effort = decision.effort } end
    else
        -- Every provider with no branch of its own (custom ones, most of the
        -- docs-based ones): the profile names an OpenAI-compatible wire, whether
        -- it is the reader's (custom_models.lua), a row of ours or made from what
        -- the provider's list states. Emit a neutral record; the shared base
        -- (openai_compatible.lua) puts it onto the request body. Key must stay
        -- listed in REASONING_WIRE_KEYS (koassistant/ui/dialogs.lua).
        -- A model its list calls quiet unless asked is off by sending nothing.
        local profile = decision.profile
        local quiet = profile and profile.default_state == "off"
        if profile and profile.wire and not (quiet and profile.stated and not on) then
            api_params.custom_reasoning = {
                wire = profile.wire,
                on = on,
                effort = decision.effort,
                off_option = decision.off_option,
                needs_temp_1 = decision.needs_temp_1,
                default_off = quiet or nil,
            }
        end
    end
end

-- OpenAI Subscription uses the same model contracts as the direct OpenAI
-- provider; only its authentication and endpoint differ.
ModelConstraints.openai_codex = ModelConstraints.openai
ModelConstraints.capabilities.openai_codex = ModelConstraints.capabilities.openai
ModelConstraints.reasoning_profiles.openai_codex = ModelConstraints.reasoning_profiles.openai
ModelConstraints._context_windows.openai_codex = ModelConstraints._context_windows.openai

return ModelConstraints
