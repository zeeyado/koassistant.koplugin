-- Model lists for each provider
-- SINGLE SOURCE OF TRUTH for all model data
-- Last updated: 2026-07-28
--
-- Structure:
--   ModelLists[provider] = array of model IDs (for backward compat & dropdowns)
--   ModelLists._tiers = tier -> provider -> model_id mappings
--   ModelLists._docs = provider documentation URLs for update checking, and where a key is made

local ModelLists = {
    ---------------------------------------------------------------------------
    -- MODEL LISTS (flat arrays for backward compatibility)
    -- Order matters: first model is the default for each provider
    ---------------------------------------------------------------------------

    anthropic = {
        -- Order (maintainer 2026-10-11): the default first, then the other tier
        -- picks (flagship, frontier, fast), then one previous version per line.
        "claude-sonnet-5-6",            -- default + standard (2026-12-21, $2/$10, balanced; battery 2026-12-22); adaptive thinking on, NO disable (off = effort low), no forced tool calls
        "claude-opus-5-6",              -- flagship: deep reasoning (2026-12-21, $4/$20; battery 2026-12-22); thinking on, NO disable, no forced tool calls
        "claude-fable-5-2",             -- frontier: most capable (2026-11-09, $8/$40; battery 2026-11-18); thinks by default, NO disable, effort low..max, no forced tool calls
        "claude-haiku-5-5",             -- fast + ultrafast (2026-10-07, $0.10/$0.50 up to 100K prompt tokens, 5x above); adaptive thinking on, disable ok
                                        -- (replaces claude-haiku-4-5-20251001, still served: saved picks keep working)
        -- Previous generation, one per line. Still served, so an explicit pick of an id
        -- that left the picker is kept (resolveModelRefresh); a default baked long ago
        -- moves to today's default. Left 2026-10-11: claude-sonnet-4-6, claude-opus-4-8.
        -- Left 2026-11-18: claude-fable-5 (Fable 5.1 is the one previous frontier now).
        -- Left 2026-12-22, when the 5.6 pair took the 5.5 pair's places (same prices):
        -- claude-sonnet-5, claude-opus-5.
        "claude-sonnet-5-5",            -- previous default (2026-09-28, $2/$10); adaptive thinking on, off = "between_tools", no forced tool calls
        "claude-opus-5-5",              -- previous flagship (2026-09-22, $4/$20); thinking on, NO disable, no forced tool calls
        "claude-fable-5-1",             -- previous frontier (2026-09-01, $10/$50); thinks only when asked, no forced tool calls
    },

    openai = {
        -- Order (maintainer 2026-10-11): the default first, then the other tier
        -- picks (flagship, frontier, fast + ultrafast), then one previous version
        -- per line. GPT-5.6 (sol > terra > luna): reasoning opt-in (OFF by default;
        -- none..xhigh, NO max), 128K output, ~1M context, temperature=1.0 only, tools
        -- + web search (Responses API). GPT-6 (astra > sol > luna, 2026-09; 6.1 Sol
        -- 2026-09-29): REASON BY DEFAULT (medium; sol and luna turn off with "none",
        -- astra and 6.1 cannot), otherwise the same shape (probed 2026-09-28 and
        -- 2026-09-30). GPT-6.1 Terra (2026-10-26, $1/$5; battery 2026-11-06):
        -- reasons by default (medium), off = "none", low..xhigh (no minimal, no
        -- max), 128K out, temperature 1.0 only, tools + web search on Responses;
        -- it takes the default and standard slots, 5.6 terra stays as the
        -- previous terra. GPT-5.6's own page now names medium as its default
        -- effort (web check 2026-11-06; the recheck saw a few reasoning tokens).
        -- Prices per M tokens from OpenRouter's catalog, 2026-10-11 and 2026-11-06.
        -- GPT-6.2 Sol and Astra (2026-11-17; batteries 2026-11-18): the 6.1-sol
        -- shape, reason by default and cannot turn it off ("none" and "minimal"
        -- refused), low..xhigh (no max), 128K out, temperature 1.0 only, tools +
        -- web search on Responses; they take the flagship and frontier slots.
        -- GPT-6.3 Astra (2026-12-11; battery 2026-12-16): the 6.2 shape at 6.2's
        -- price, a forced function call green on Responses; it takes the frontier
        -- slot and 6.2 Astra is the previous astra.
        "gpt-6.1-terra",                -- default + standard: the balanced pick ($1/$5)
        "gpt-6.2-sol",                  -- flagship ($2/$10, like 6.1-sol); cannot turn reasoning off
        "gpt-6.3-astra",                -- frontier ($8/$40, as 6.2-astra); cannot turn reasoning off
        "gpt-6-luna",                   -- fast + ultrafast: the cheapest OpenAI model ($0.10/$0.50; half of 5.6-luna, below 5.4-nano); off = "none"
        -- Previous generation, one per line. Still served on the API, so an explicit
        -- pick of an id that left the picker is kept (resolveModelRefresh). Left
        -- 2026-10-11: gpt-5.6-sol, gpt-5.5, gpt-5.4, gpt-5.4-mini, gpt-5.4-nano.
        -- Left 2026-11-18: gpt-6-sol (6.1-sol is the one previous sol now).
        -- Left 2026-12-16: gpt-6-astra (6.2-astra is the one previous astra now).
        "gpt-5.6-terra",                -- previous terra ($2/$12); the default until 2026-11-06
        "gpt-6.1-sol",                  -- previous sol ($2/$10); cannot turn reasoning off
        "gpt-6.2-astra",                -- previous astra ($8/$40); cannot turn reasoning off
        "gpt-5.6-luna",                 -- previous luna ($0.20/$1.20); reasoning opt-in
        -- NOTE: *-pro variants are v1/responses only (not chat-completions): excluded.
    },

    openai_codex = {
        -- OpenAI ChatGPT subscription (Codex OAuth) reuses the same curated
        -- subscription model slugs as direct OpenAI, but authenticates with
        -- device-code OAuth against ChatGPT's Codex backend. Same order as the
        -- direct list: the default, the tier picks, one previous version per line.
        -- Probed live on a FREE ChatGPT account on 2026-08-15 and 2026-10-11
        -- (the handler's exact wire): terra, 6-luna, 5.6-luna and 5.5 answer;
        -- every sol, astra and the 5.4 ids are refused ("not supported when
        -- using Codex with a ChatGPT account") with a clear error, which the
        -- plugin follows with the plan tip (ModelConstraints.HINT_HEADS.plan).
        -- Refused slugs stay listed (paid plans serve more: OpenAI's Codex
        -- models page gives 6-sol and 6.1-sol to Plus and up). The default and
        -- the standard, fast and ultrafast picks use free-served slugs only
        -- (maintainer ruling 2026-08-15); flagship and frontier may need a paid
        -- plan (maintainer 2026-10-11: free users should not expect flagship,
        -- and the refusal names the plan). Gone from the Codex backend on every
        -- plan and moved to _retired: the 5.4 ids (2026-08-31) and 5.5
        -- (OpenAI's date 2026-10-14; retired three days early, B417). 5.6-sol
        -- left the picker 2026-10-11 (one previous sol is enough).
        -- 2026-12-08: OpenAI takes 5.6 Terra out of Codex on 2026-12-23 and names 6.1 Terra
        -- its successor, on Plus and up (a free account gets "not supported when using
        -- Codex with a ChatGPT account" for it); Free and Go get the Luna models. By the
        -- ruling above the default and the standard pick move to gpt-6-luna, and a saved
        -- 5.6 Terra moves with them (_retired).
        "gpt-6-luna",                   -- default + standard, fast + ultrafast; served on free accounts (OpenAI's pick for Free and Go)
        "gpt-6.1-sol",                  -- flagship; refused on free accounts (Plus and up, per OpenAI's Codex models page)
        "gpt-6-astra",                  -- frontier; refused on free accounts
        "gpt-6.1-terra",                -- 5.6 Terra's successor, Plus and up; refused on free accounts
        "gpt-6-sol",                    -- previous sol; refused on free accounts (Plus and up)
        "gpt-5.6-luna",                 -- previous luna; served on free accounts
    },

    deepseek = {
        -- DeepSeek V4 (current generation, 1M context, thinking on by default)
        "deepseek-flash",               -- standard/fast (default). DeepSeek's list renamed
                                        -- deepseek-v4-flash to this 2026-09 (the old id still
                                        -- answers, served as deepseek-flash); probed 2026-09-28
        "deepseek-v4-pro",              -- flagship + reasoning
    },

    gemini = {
        -- Gemini 4 (batteries 2026-10-14, 2026-11-18 and 2026-12-08, paid key): all think by
        -- default, take low/medium/high (Neon and Hydrogen xhigh too), reject MINIMAL, and a
        -- budget of 0 does not turn thinking off; tools, replay and streaming green (grounding
        -- was probed on Argon alone; the others take it from the family grant).
        "gemini-4-hydrogen",            -- default since 2026-12-09: Google's general-purpose Gemini 4
                                        -- model, its named upgrade from 3.8 Flash (GA 2026-11-12,
                                        -- $1.50/$7.50); answers on a free key (the maintainer,
                                        -- 2026-12-09). Timed that day beside 3.8 Flash, one short
                                        -- request each on the paid key: 4.9 s against 9.4 s, but the
                                        -- same text counted 149 input tokens against 111
        "gemini-4-carbon",              -- frontier: Google's "strongest reasoning model" (GA 2026-11-10,
                                        -- paid only: $2/$10 to 2026-11-30, then $4/$20)
        "gemini-4-neon",                -- between Hydrogen and Carbon (GA 2026-11-18, paid only, $3/$15,
                                        -- 1M context, 64K out); no tier slot: paid only, like Carbon
        "gemini-3.5-flash-lite",        -- fast/ultrafast (newest lite: there is no Gemini 4 Lite, and
                                        -- no Gemini 4 model can stop thinking)
        -- Since 2026-10-08 Google answers gemini-3.7-flash with 3.8-flash and gemini-3.5-flash
        -- with 3.6-flash (the response's modelVersion says so): both left the picker and
        -- saved picks move via _retired.
        -- gemini-4-argon left 2026-12-08: deprecated 2026-12-01, Google answers it with
        -- Carbon from 2026-12-15 (changelog); a saved pick moves via _retired.
        "gemini-3.8-flash",             -- previous flash, the default 2026-09-28 to 2026-12-09 (battery
                                        -- 2026-09-28: default thinking ON, effort low/medium/high,
                                        -- MINIMAL rejected, tools + replay + streaming green,
                                        -- grounding on the paid key, answers on a free key); Google
                                        -- doubles its price to Hydrogen's on 2027-01-01
        "gemini-3.1-flash-lite",        -- previous lite (Google shuts it down 2027-05-07)
        -- gemini-3.6-flash left the picker 2026-12-09 (one previous version per line: 3.8
        -- Flash); Google still serves it, so an explicit pick is kept and a baked default moves.
        -- gemini-3.1-pro-preview left the picker 2026-11-18 (one previous frontier: Argon).
        -- The 2.5 models left the picker 2026-10-14 (maintainer: one previous version per
        -- line). Google serves them only to accounts that used them before (2026-09-18);
        -- an explicit pick is kept (resolveModelRefresh) and All Models at… adds them back.
    },

    ollama = {
        -- Llama (Meta) - most popular open models
        "llama4",                       -- latest Llama (default)
        "llama3.3",
        "llama3.3:70b",
        "llama3.2",
        "llama3.2:3b",                  -- fast
        -- Qwen (Alibaba) - excellent multilingual
        "qwen3.5",
        "qwen3",
        "qwen3:8b",
        "qwen3:32b",
        -- DeepSeek
        "deepseek-v4",
        "deepseek-r1",                  -- reasoning
        "deepseek-r1:8b",
        -- Gemma (Google)
        "gemma4",
        "gemma3",
        "gemma3:4b",
        "gemma3:27b",
        -- Mistral
        "mistral",
        "mistral-nemo",                 -- Apache 2.0, 12B
        -- Phi (Microsoft) - small but capable
        "phi4",
        "gpt-oss",                      -- OpenAI open-weight (:20b default, :120b tag)
        -- Tiny models
        "tinyllama",                    -- ~637MB, good for testing
    },

    groq = {
        -- Production models (FREE tier with rate limits)
        "openai/gpt-oss-120b",                          -- flagship (default)
        "openai/gpt-oss-20b",                           -- fast
        "qwen/qwen3.8-27b",                             -- replaced qwen3.6-27b 2026-09-14; reasoning off by default, free OTPM 1000
        -- (llama-3.3-70b-versatile + llama-3.1-8b-instant — the former default
        -- and fast picks — deprecated by Groq effective 2026-08-16, vendor-
        -- recommended replacements = the two gpt-oss models above (T9 refresh
        -- 2026-08-14). qwen/qwen3-32b + meta-llama/llama-4-scout deprecated
        -- 2026-07-17. Removed from the picker; constraint entries kept for
        -- users with the model still persisted in settings.)
        -- (groq/compound + compound-mini decommissioned by Groq 2026-09-21, no
        -- vendor replacement; saved picks move to the gpt-oss pair via _retired.)
    },

    mistral = {
        -- Mistral Large 4 (2026-10-06 public preview, GA card: 1M context,
        -- $0.70/$2.10 per M; battery 2026-11-06 on the free plan): thinks by
        -- default (no controls on this wire), temperature 0 to 1 (2.0 refused;
        -- greedy needs top_p 1), 262K out, tools + forced calls + replay green.
        -- Mistral's Free mode has had no API allowance since 2026-11 (API use is
        -- prepaid pay-as-you-go); the explicit id stays the default.
        "mistral-large-4",              -- default + flagship + standard
        "mistral-large-latest",         -- the rolling Large alias, an alias of Large 4 (Mistral's /v1/models, 2026-12-08)
        -- Medium (Mistral Medium 3.5; deprecated 2026-10-31, retires 2027-04-30, Mistral names Large 4)
        "mistral-medium-latest",        -- standard
        -- Small (Mistral Small 4 - unified reasoning/multimodal/coding, open-weight)
        "mistral-small-latest",         -- fast (open-weight)
        -- Ministral edge models (2512 generation; 14b/8b probed 2026-07-28,
        -- 3b probed 2026-08-14: no reasoning axis, temperature free, tools OK)
        "ministral-14b-latest",         -- fast
        "ministral-8b-latest",
        "ministral-3b-latest",          -- ultrafast ($0.10/M in+out, vision+tools)
        -- Left 2026-12-08 (saved picks move via _retired): magistral-medium-latest and
        -- magistral-small-latest (Magistral retired 2026-07-31; Mistral's list makes the two
        -- names aliases of Medium 3.5 and Small 4, which answer without thinking) and
        -- codestral-latest (deprecated 2026-11-30, retires 2026-12-31, no replacement named).
    },

    xai = {
        -- Grok 4.7 (2026-09-21; 500K context, $1.60/$4.80 — cheaper than 4.6.
        -- Probed 2026-09-28: the 4.6 shape — effort minimal..xhigh, "none" and "max"
        -- REJECTED, thinks by default, temp free, tools + forced + replay + web green)
        "grok-4.7",                     -- flagship (default) + reasoning
        -- Grok 4.6 (flagship 2026-08-12 to 2026-09-28; 500K context, $2/$6.
        -- Probed 2026-08-14: effort minimal..xhigh, effort "none"
        -- REJECTED (cannot disable reasoning — unlike 4.5/4.3), temp free, tools OK)
        "grok-4.6",                     -- previous flagship + reasoning
        -- Grok 4.5 (500K context; the documented agent-tools
        -- model — native web search rides its Responses endpoint)
        "grok-4.5",                     -- reasoning
        -- Grok 4.3 (1M context)
        "grok-4.3",                     -- reasoning
        -- Grok 4.20 (1M context; reasoning toggle baked into the slug)
        "grok-4.20-0309-non-reasoning", -- standard/fast
        "grok-4.20-0309-reasoning",     -- reasoning
        -- grok-build-0.1 left 2026-12-08: gone from xAI's list and answers "does not
        -- exist" (recheck); saved picks move via _retired.
    },

    openrouter = {
        -- OpenRouter model naming differs from direct provider APIs
        -- Format: provider/model-name (no "-latest" suffixes, periods not dashes)

        -- Anthropic and OpenAI follow their direct lists' order (maintainer 2026-10-11,
        -- applied here 2026-10-14): the current models first, then one previous version
        -- per line. Left the picker 2026-10-14, still served (a saved pick is kept):
        -- claude-sonnet-4.6, claude-opus-4.8, gpt-5.6-sol, gpt-5.5, gpt-5.4, gpt-5.4-mini.
        -- Left 2026-11-18 the same way: claude-fable-5, gpt-6-sol. Left 2026-12-22:
        -- claude-sonnet-5, claude-opus-5.

        -- Anthropic
        "anthropic/claude-sonnet-5.6",  -- default (2026-12-21; battery 2026-12-22: reasoning mandatory, forced tool calls refused); Minimal = low
        "anthropic/claude-opus-5.6",    -- deep reasoning flagship (the same)
        "anthropic/claude-fable-5.2",   -- most capable / frontier (2026-11-09; battery 2026-11-18: reasoning mandatory, forced tool calls refused)
        "anthropic/claude-haiku-5.5",   -- fast (2026-10-07; battery 2026-10-08: reasons by default, turns off here)
        "anthropic/claude-sonnet-5.5",  -- previous default (2026-09-28; battery 2026-09-29); reasoning cannot be turned off here, Minimal = low
        "anthropic/claude-opus-5.5",    -- previous flagship (2026-09-22; battery 2026-09-28)
        "anthropic/claude-fable-5.1",   -- previous frontier (2026-09-01; battery 2026-09-28)

        -- OpenAI (gpt-6: astra > sol > luna, reason by default; battery 2026-09-28;
        -- gpt-5.6: sol > terra > luna)
        "openai/gpt-6.1-terra",         -- 2026-10-26; battery 2026-11-06 (reasons by default, off = none)
        "openai/gpt-6.2-sol",           -- 2026-11-17; battery 2026-11-18 (reasoning mandatory here)
        "openai/gpt-6.3-astra",         -- 2026-12-11; battery 2026-12-16 (reasoning mandatory here; tools, a forced call and the replay green)
        "openai/gpt-6-luna",
        "openai/gpt-5.6-terra",         -- previous terra
        "openai/gpt-6.1-sol",           -- previous sol; cannot turn reasoning off (battery 2026-09-30)
        "openai/gpt-6.2-astra",         -- previous astra (battery 2026-11-18); openai/gpt-6-astra left 2026-12-16
        "openai/gpt-5.6-luna",          -- previous luna
        -- OpenAI open-weight (Apache 2.0; ids live-verified on the catalog
        -- 2026-08-04, a 20b ":free" variant also exists)
        "openai/gpt-oss-120b",
        "openai/gpt-oss-20b",

        -- Google
        "google/gemini-3.8-flash",      -- battery 2026-09-28 (reasoning mandatory here)
        "google/gemini-4-carbon",       -- 2026-11-10; battery 2026-11-18 (reasoning mandatory here; $2/$10 to 2026-11-30, then $4/$20)
        "google/gemini-4-hydrogen",     -- 2026-11-12; battery 2026-11-18 (reasoning mandatory here; $1.50/$7.50)
        "google/gemini-4-neon",         -- 2026-11-18; battery 2026-12-08 (reasoning mandatory here; $3/$15)
        -- google/gemini-4-argon left 2026-12-08 (Google answers it with Carbon from 2026-12-15)
        "google/gemini-3.6-flash",
        "google/gemini-3.5-flash-lite",
        -- google/gemini-3.7-flash and 3.5-flash left the picker 2026-10-14: Google's own API
        -- answers them with 3.8 and 3.6. They still answer here (AI Studio and Vertex
        -- endpoints), so a saved pick is kept rather than moved.

        -- DeepSeek
        "deepseek/deepseek-v4-pro",
        "deepseek/deepseek-v4.1-flash",                 -- 2026-09-10; battery 2026-09-28
        "deepseek/deepseek-v4.1-flash-1017",            -- 2026-10-17; battery 2026-11-06
        "deepseek/deepseek-v4-flash",

        -- Z.AI
        "z-ai/glm-5.4",                                 -- 2026-12-02; battery 2026-12-08 (reasoning mandatory here; minimal..max accepted)
        "z-ai/glm-5.3",                                 -- battery 2026-09-28 (reasoning mandatory here)

        -- xAI Grok
        "x-ai/grok-4.7",                                -- probed 2026-09-28 (reasoning mandatory here, forced tools OK)
        "x-ai/grok-4.3",
        "x-ai/grok-4.20",

        -- Meta Llama
        "meta-llama/llama-3.3-70b-instruct",

        -- Mistral
        "mistralai/mistral-large-4-0",                  -- 2026-10-06; battery 2026-11-06 (reasons by default; effort low..max here, "none" refused)
        "mistralai/mistral-large-2512",
        -- mistralai/mistral-medium-3.1 left 2026-12-08: "no provider serves this model
        -- anymore" (recheck; Mistral retired Medium 3.1 2026-08-31); saved picks move via _retired.

        -- Qwen (qwen3-max and qwen3-235b-a22b answer 404 "deprecated on Oct 9, 2026";
        -- saved picks move via _retired)
        "qwen/qwen4-max",                               -- 2026-11-16; battery 2026-11-18 (reasons by default, turns off here; tools + forced + replay green)
        "qwen/qwen3.8-max-0902",                        -- battery 2026-10-14 (reasoning mandatory here, forced tools OK)
        "qwen/qwen3.8-flash",                           -- battery 2026-09-28 (forced tool calls refused: auto)

        -- Perplexity (built-in web search)
        "perplexity/sonar-pro",
        "perplexity/sonar-reasoning-pro",
        "perplexity/sonar",

        -- Other notable (batteries 2026-09-28; they replace kimi-k2-thinking and
        -- minimax-m2.1, which reasoned by default under an off-by-default row)
        "moonshotai/kimi-k3",
        "moonshotai/kimi-k3.1-pro",                     -- 2026-10-23; battery 2026-11-06
        "minimax/minimax-m3",
    },

    bedrock = {
        -- Amazon Bedrock (PR #113, community): the Converse API; ids as Bedrock
        -- spells them (a vendor prefix, a version suffix on the older ones; the
        -- global./us./eu. prefixes are cross-region inference profiles). The key
        -- selects what the account and the region serve: "All Models at…" lists
        -- them. A short seed, one or two per vendor, from the contributor's
        -- ~90-id list probed 2026-09-19; "tools probed" is their probe.
        -- Every id read on its card in Amazon's user guide, 2026-12-27 (no key): each
        -- is Active there, answers through Converse and is served in the default region
        -- under the id as written. Left out that day: the bare ids no region serves
        -- (amazon.nova-2-lite-v1:0, meta.llama4-maverick, moonshotai.kimi-k3: a profile
        -- alone), those the default region does not (meta.llama3-3-70b, qwen3-235b,
        -- xai.grok-4.6), and the ones in Amazon's Legacy state, which a new customer
        -- cannot start with (Llama 3.3 and 4, minimax-m2.1 and gemma-3-27b end 2027-03-30,
        -- Kimi K3 2027-01-30, GLM-5 2027-04-25). No saved pick is moved from a bare id
        -- to a profile: a profile sends the text to other regions, which is the reader's
        -- to choose.
        "deepseek.v3.2",                          -- default; forced tool calls probed
        "openai.gpt-oss-120b-1:0",
        "openai.gpt-oss-20b-1:0",                 -- tools probed
        "amazon.nova-pro-v1:0",                   -- tools probed (the Nova family)
        "global.amazon.nova-2-lite-v1:0",
        "amazon.nova-micro-v1:0",
        "global.anthropic.claude-sonnet-5-6",
        "global.anthropic.claude-sonnet-5",
        "global.anthropic.claude-sonnet-4-6",     -- tools probed
        "global.anthropic.claude-haiku-5-5",
        "us.anthropic.claude-haiku-4-5-20251001-v1:0",
        "mistral.mistral-large-3-675b-instruct",  -- tools probed
        "nvidia.nemotron-nano-3-30b",             -- tools probed
        "global.zai.glm-5.4",
        "global.xai.grok-4.7",
    },

    requesty = {
        -- Requesty is an OpenAI-compatible model router (https://requesty.ai).
        -- Model naming: provider/model-name, but NOT the same convention as OpenRouter —
        -- Requesty hyphenates Anthropic versions (claude-sonnet-4-6, not 4.6) and uses
        -- "xai/" (not "x-ai/"). All ids below verified against the live catalog
        -- (https://router.requesty.ai/v1/models, public, 2026-07-05).

        -- OpenAI
        "openai/gpt-6-luna",            -- default since 2026-12-16 ($0.10/$0.50 in the catalog; unverified by request, no key):
                                        -- OpenAI's named replacement for gpt-4o-mini, which it shuts down 2027-01-14
        "openai/gpt-5.5",
        "openai/gpt-5.4",

        -- Anthropic (the 5.x successors verified in the catalog 2026-09-29; it spells
        -- Fable 5.1 with a dot, unlike Sonnet/Opus 5.5)
        -- One previous version per line, as on Anthropic and OpenRouter: Sonnet 5, Opus 5,
        -- Fable 5 and Sonnet 4.6 left 2026-12-22 (still in the catalog; a pick is kept).
        "anthropic/claude-sonnet-5-6",  -- 2026-12-21 (in the catalog 2026-12-22, hyphenated; mirrors the OpenRouter rows)
        "anthropic/claude-opus-5-6",    -- deep-reasoning flagship (the same)
        "anthropic/claude-fable-5.2",   -- frontier (in the catalog 2026-11-18, dotted like 5.1)
        "anthropic/claude-haiku-5-5",   -- in the catalog 2026-10-08 (hyphenated, like Sonnet/Opus 5.5)
        "anthropic/claude-sonnet-5-5",  -- previous Sonnet
        "anthropic/claude-opus-5-5",    -- previous flagship
        "anthropic/claude-fable-5.1",   -- previous frontier

        -- Google
        "google/gemini-2.5-flash",

        -- DeepSeek (the bare v4-pro left the catalog by 2026-12-08; only the dated id is listed)
        "deepseek/deepseek-v4-pro-0813",

        -- xAI Grok
        "xai/grok-4.3",
    },

    qwen = {
        -- Qwen3.8 (2026-08/09, 1M context). Probed 2026-09-28: reason by default
        -- (enable_thinking=false turns it off on the wire, api_params.qwen_thinking, B368), temp
        -- [0, 2), 128K out; forced tool calls refused while thinking, so no tools.
        -- Qwen4-Max (2026-11-16, $1.50/$4.50, 1M context; battery 2026-11-18): reasons by
        -- default, enable_thinking on and off, temp [0, 2), tools + a forced call + the
        -- replay green while thinking (the 3.8 pair refuses the forced call then).
        "qwen4-max",                    -- default + flagship (since 2026-11-18)
        "qwen3.8-flash",                -- standard (since 2026-11-18: Qwen's own replacement for 3.5-plus), fast + ultrafast (since 2026-12-16)
        -- qwen3.5-flash left the picker 2026-12-16: Qwen stops selling it to new accounts
        -- on 2026-12-30 ("new customers can no longer activate pay-as-you-go") and takes
        -- it offline 2027-03-01, naming qwen3.8-flash (its notice 2345). An account that
        -- already uses it keeps it until then, so a saved pick stays (not in _retired).
        "qwen3.8-max",                  -- previous flagship; the default from 2026-10-14 to 2026-11-18
        -- qwen3.5-plus: Qwen retires it 2027-01-19 (its notice of 2026-11-18 names 3.5-plus,
        -- its two dated snapshots and 3.5-397b-a17b; the replacement it names is
        -- qwen3.8-flash). Moved with the v0.26.0 model check (2026-12-16), the release
        -- before that date: saved picks go to qwen3.8-flash via _retired.
        "deepseek-v4.1-flash-1017",     -- DeepSeek V4.1 Flash (2026-10-17) as Model Studio serves it; battery 2026-11-06: thinks by default, enable_thinking off works, temperature 0 to 2, tools + forced + replay green
        "kimi-k3.1-pro",                -- Kimi K3.1 Pro as Model Studio serves it; battery 2026-11-18: thinks by default, enable_thinking on and off, temperature 1 only, 1M out, tools + forced + replay green
        -- Gone 2026-10-14 (saved picks move via _retired): qwen3-max and qwen3-coder-plus
        -- answer 404 "Model not exist" (Alibaba's retirement of 2026-10-10); qwen-turbo
        -- left the list and answers only 429 "exceeded your current request limit".
    },

    kimi = {
        -- Kimi K2.6 (current, multimodal). Probed on the INTERNATIONAL
        -- platform 2026-08-15: it serves ONLY kimi-k2.6 (+ a k2.7-code slug),
        -- thinks by default, and temperature is mode-locked (see
        -- model_constraints kimi note). The -thinking and -turbo ids 404
        -- there ("Not found ... or Permission denied"); they stayed listed for
        -- CN-platform users until 2026-11-06, when Moonshot's page dropped them.
        -- Kimi K3 (2026-07, 1M context; international platform, probed 2026-09-28):
        -- thinks by default, disable works, temperature 1 only while thinking,
        -- tools + forced tool_choice + replay green. The default since
        -- 2026-11-06: Moonshot closed kimi-k2.6 to accounts made from
        -- 2026-11-01 and retires it in late December (platform.kimi.ai/docs/models).
        "kimi-k3",                      -- default + standard + fast + ultrafast
        -- Kimi K3.1 Pro (2026-10-23; battery 2026-11-06): thinks by default,
        -- temperature 1 only, tools + forced calls + replay green; the thinking
        -- switch was not exercised on this wire (profile: on, no controls).
        "kimi-k3.1-pro",                -- flagship
        "kimi-k3.1-pro-highspeed",      -- the same model served faster (Moonshot prices it higher)
        -- kimi-k2.6 left 2026-11-07 ahead of its late-December retirement (closed to
        -- accounts made from 2026-11-01; the maintainer took the dated retirements at
        -- v0.25.0); kimi-k2.6-thinking and kimi-k2-turbo-preview left 2026-11-06
        -- (Moonshot's page: turbo deprecated, -thinking no longer listed; both 404 on
        -- the international platform since 2026-08-15); saved picks move via _retired.
    },

    together = {
        -- CURATED since 2026-12-08 (a funded key: the recheck and a battery on every id
        -- below). Prices per M tokens from Together's /v1/models, 2026-12-08.
        "deepseek-ai/DeepSeek-V4.1-Flash-1017",              -- default + standard/fast/ultrafast ($0.30/$1.20; Together's named replacement for V4-Pro-0813): thinks by default, none..max, off = none, temperature 0 to 2, tools + forced + replay green
        "zai-org/GLM-5.2",                                   -- flagship ($1.40/$4.40): thinks by default, none..max, off = none, tools + forced + replay green
        "moonshotai/Kimi-K3.1-Pro",                          -- $2/$10: thinks by default, none..max, off = none, temperature 0 to 1 only, tools + forced + replay green
        "deepseek-ai/DeepSeek-V4.1-Flash",                   -- the earlier 4.1 Flash, same price: effort none, low, high, xhigh, max (minimal and medium refused)
        -- Left 2026-12-08 (recheck; saved picks move via _retired): DeepSeek-V4-Pro-0813
        -- (off Together's serverless catalog 2026-12-09), Llama-3.3-70B-Instruct-Turbo ("Unable
        -- to access non-serverless model"), Kimi-K2.6 ("all configured deployments are
        -- stopped"). Not listed: Together's Qwen ids, which answer only when streamed.
        -- (Removed per Together's own changelog, T9 refresh 2026-08-14:
        -- Qwen/Qwen3.5-397B-A17B deprecated from serverless 2026-06-29;
        -- Qwen/Qwen3-235B-A22B-Instruct-2507-tput moved dedicated-only
        -- 2026-07-10; MiniMaxAI/MiniMax-M2.7 deprecated 2026-07-28.)
    },

    fireworks = {
        -- Live-verified against the keyed /v1/models catalog 2026-08-15
        -- (24 serving ids; Fireworks encodes dots as "p": k2p6 = k2.6).
        -- Default = the cheap workhorse, not the flagship (maintainer,
        -- same-day device round): deepseek-v4-pro stays the flagship tier.
        -- 2026-11-07: Fireworks takes gpt-oss-120b (the default since 2026-08) off
        -- its serverless endpoints (changelog of 2026-10-19: dedicated deployments
        -- only), so the cheap workhorse slot moves to deepseek-v4p1-flash and
        -- saved picks follow via _retired.
        "accounts/fireworks/models/deepseek-v4p1-flash",             -- default + standard/fast/ultrafast (reasoning can turn off)
        "accounts/fireworks/models/glm-5p3",                         -- flagship (thinking-only)
        "accounts/fireworks/models/glm-5p3-flash",
        "accounts/fireworks/models/kimi-k3p1-pro",                   -- Kimi K3.1 Pro (battery 2026-11-06: none..max, temperature up to 1.0, tools + forced + replay green)
        "accounts/fireworks/models/kimi-k3",
        "accounts/fireworks/models/minimax-m3p1-flash",              -- MiniMax M3.1 Flash (battery 2026-11-06: none..max, temperature free, tools green)
        "accounts/fireworks/models/minimax-m3",
        "accounts/fireworks/models/qwen3p8-max",
        -- (2026-09-28: deepseek-v4-pro, deepseek-v4-flash-0731, kimi-k2p6 and
        -- gpt-oss-20b stopped serving — still LISTED but "not found ... not
        -- deployed" on request; deepseek-v4-pro-0813 too. Listed != served here.
        -- The five ids above qwen3p8-max probed green on the full battery.
        -- 2026-09-29: glm-5p2 the same, found by the recheck; glm-5p3 answers.)
        -- (Dead ids dropped 2026-08-15, absent from the live catalog:
        -- deepseek-r1, qwen3-235b-a22b, kimi-k2-thinking. Earlier removals
        -- per Fireworks' changelog, T9 refresh 2026-08-14: llama-v3p3-70b
        -- deprecated 2026-05-14 -> gpt-oss-120b; glm-5 -> glm-5p2, itself retired 2026-09-29.)
    },

    sambanova = {
        -- gpt-oss (Production tier)
        "gpt-oss-120b",                                      -- flagship (default)
        -- (the DeepSeek V3 pair left the catalog by 2026-11-06; catalog evidence, the key is refused)
        -- (Meta-Llama-3.3-70B-Instruct, the standard and fast pick, left the live model list
        -- and the pricing page by 2026-11-18; the docs page still names it. Catalog
        -- evidence: the key is refused. Saved picks move via _retired.)
        -- Other
        "GLM-5.3",                                           -- in the catalog since 2026-11-11 ("Z.ai's flagship";
                                                             -- reasoning_effort low/high/max per SambaNova; not probed)
        "MiniMax-M3.1-Flash",                                -- replaced MiniMax-M3 in the catalog by 2026-11-06
                                                             -- (catalog only: the key is refused)
        "gemma-4-31B-it",
        -- (Llama-4-Maverick-17B-128E-Instruct — the former default/flagship —
        -- deprecated by SambaNova 2026-06-09 and absent from their live model
        -- page (T9 refresh 2026-08-14); their suggested gemma-4-31B-it is
        -- Preview-tier, so the Production-tier gpt-oss-120b is the new default.)
    },

    cohere = {
        -- Command A+ (latest, strongest - first MoE)
        "command-a-plus-05-2026",       -- flagship (default)
        -- Reasoning
        "command-a-reasoning-08-2025",  -- reasoning
        -- Smaller/fast
        "command-r7b-12-2024",          -- fast
    },

    doubao = {
        -- Ids as Volcengine's own model list spells them (docs 82379/1330310, read
        -- 2026-12-27, no key): hyphens, and the version's day at the end. The four that
        -- stood here (doubao-seed-2.0-pro-32k and its like) are on no page of theirs and
        -- not in models.dev: _retired. All three: 1M context, 256K out, read pictures,
        -- think unless told not to, call tools.
        "doubao-seed-2-1-pro-260915",   -- flagship (default); $0.90/$4.50
        "doubao-seed-2-2-turbo-261215", -- the newest; $0.45/$2.24
        "doubao-seed-2-1-lite-260915",  -- fast; $0.12/$0.40
    },

    -- Perplexity (Agent API, B078): a gateway to its own Sonar and other
    -- companies' models (/v1/models, 49 ids on 2026-09-28; "All Models at…"
    -- brings the rest). With web search on each model answers inside the fast
    -- preset, which searches and cites (koassistant/api/perplexity.lua); every
    -- id below searched and cited that way (probed 2026-09-28). Presets are not
    -- models, so none is listed (a typed one still works). Meta router: NO tier
    -- placements (maintainer ruling 2026-09-28, after preset tiers read as
    -- "low: flagship").
    perplexity = {
        "perplexity/sonar",             -- default: Perplexity's own model (every retired Sonar id lands here)
        "openai/gpt-6-luna",            -- the model Perplexity's own fast/low/medium presets run
        "openai/gpt-6.2-sol",           -- searched and cited 2026-11-18 (web on and off, a temperature and effort none..high accepted)
        "openai/gpt-6.1-sol",           -- previous sol; searched and cited 2026-09-30; takes no temperature
                                        -- (openai/gpt-6-sol left the picker 2026-11-18: one previous sol)
        "openai/gpt-6.1-terra",         -- searched and cited 2026-11-06; takes temperature and effort none..high
        "anthropic/claude-sonnet-5-6",  -- 2026-12-21 (searched and cited 2026-12-22, web on and off, effort none..high accepted)
        "anthropic/claude-sonnet-5-5",  -- previous Sonnet (same price; searched and cited 2026-09-29)
        "anthropic/claude-haiku-5-5",   -- searched and cited 2026-11-06
        "google/gemini-3.8-flash",
        "google/gemini-4-neon",         -- searched and cited 2026-12-08 (web on and off, effort none..high accepted);
                                        -- in place of google/gemini-4-argon, which Google answers with Carbon from 2026-12-15
        "xai/grok-4.7",
    },

    zai = {
        -- GLM-5.2 (1M context; Z.AI's guide moves callers to 5.4, 5.2 is not deprecated)
        "glm-5.2",                      -- default (released 2026-06-16; thinking can be turned off)
        -- GLM-5.4 (2026-12-02 on the API; $1.40/$4.40 like 5.3, 1M context, 128K out).
        -- Battery 2026-12-08: thinking ALWAYS on ("cannot be disabled; please use low,
        -- high, or max"), temperature 0 to 2, 131,072 out, tools + forced + replay green.
        -- Z.AI keeps earlier reasoning between turns by default from 5.4 on.
        "glm-5.4",                      -- flagship
        -- GLM-5.3 (2026-08; 1M+ context). Probed 2026-09-28: thinking ALWAYS on (effort
        -- low/high/max rides top-level reasoning_effort, not wired yet), temp free,
        -- 128K out, tools + forced tool_choice + replay green.
        "glm-5.3",                      -- previous flagship
        "glm-5.3-flash",                -- cheap ($0.15/$0.50)
        "glm-5.3-flashx",
        "glm-5.1",                      -- previous flagship (kept available), coding leader
        "glm-5",
        "glm-5-turbo",                  -- fast
        -- GLM-4.7 (200K context)
        "glm-4.7",                      -- reasoning
        "glm-4.7-flash",                -- free tier
    },

    ---------------------------------------------------------------------------
    -- COMMUNITY SET (M1, model_management_strategy.md "End-state REVISION 2"):
    -- docs-based providers, no maintainer key yet. SEED lists only — 1-2
    -- documented ids so the provider is usable out of the box; the real path is
    -- "All Models at…" (per-user live list). No tier placements
    -- (tier features no-op). Promotion to curated = keys pipeline (item 25e M4).
    ---------------------------------------------------------------------------
    -- Seed ids below marked "live 2026-08-09" were checked against the provider's
    -- own public /models catalog. The others remain docs-based guesses.
    -- Four ids were WRONG and 404'd on the user's first request (two of them the
    -- provider's DEFAULT model, i.e. the provider was unusable out of the box).
    cerebras = {
        "gpt-oss-120b",                             -- live 2026-08-09
        "qwen-3.8-27b",                             -- catalog 2026-12-08 (gemma-4-31b answers 404 "not found or not publicly available"; the public list holds these two)
    },
    minimax = {
        "MiniMax-M3",                               -- seed (unverified: catalog needs a key); "legacy" on MiniMax's page 2026-12-08
        "MiniMax-M4",                               -- docs 2026-12-08: released 2026-12-03, $0.80/$3.10, 1M context, thinking cannot be turned off, temperature fixed at 1 (unverified here; green through A2Agent)
        "MiniMax-M3.1-Flash",                       -- docs 2026-12-08: $0.15/$0.60 (M2.7 is no longer on MiniMax's list)
    },
    deepinfra = {
        "deepseek-ai/DeepSeek-V4.1-Flash",          -- default since 2026-12-28; catalog 2026-12-27: $0.14/$0.42
        "deepseek-ai/DeepSeek-V4-Pro",              -- live 2026-08-09 (bare "DeepSeek-V4" does not exist)
        "zai-org/GLM-5.4",                          -- catalog 2026-12-27: $1.19/$3.74
        "meta-llama/Llama-3.3-70B-Instruct-Turbo",  -- the default until 2026-12-28 ($0.10/$0.32); live 2026-08-09 (non-Turbo id does not exist)
    },
    novita = {
        "deepseek/deepseek-v4.1-flash",             -- default since 2026-12-28; catalog 2026-12-27: $0.30/$1.20 (meta-llama/llama-3.3-70b-instruct answers 404 MODEL_NOT_FOUND)
        "deepseek/deepseek-v4-pro",                 -- the default until 2026-12-28 ($1.60/$3.20); live 2026-08-09 (bare "deepseek-v4" does not exist)
        "zai-org/glm-5.4",                          -- catalog 2026-12-27: $1.40/$4.40
    },
    hyperbolic = {
        -- The new inference API (api.hyperbolic.ai/inference/v1; the .xyz address answers 404
        -- "decommissioned", B885). Its docs list ten models and no Llama, 2026-12-08.
        "deepseek-v4.1-flash",                      -- docs 2026-12-08: $0.30/$1.20, 1M context
        "glm-5.3-flash",                            -- docs 2026-12-08: $0.15/$0.50, 1M context
    },
    -- NVIDIA (build.nvidia.com / NIM). CURATED FROM A LIVE PROBE 2026-08-20:
    -- of 77 chat ids in their public /v1/models, only 21 answered — 47 returned
    -- 404 and 9 accepted the connection and never sent a byte (a silent hang
    -- with no error to render, e.g. deepseek-ai/deepseek-v4-flash-0731 and
    -- meta/llama-3.3-70b-instruct). ONLY add ids here after they answer live;
    -- their catalog is aspirational and "All Models at…" will re-import the dead.
    nvidia = {
        "nvidia/nemotron-3.5-super-vl-120b-a12b",   -- default since 2026-10-20: the full battery green that day (reasoning on by default, every effort level, forced tool calls + the replay once, SSE, 1M out)
        "nvidia/nemotron-3-ultra-550b-a55b",
        -- nvidia/nemotron-3-super-120b-a12b, the default from 2026-08-20, answered
        -- 404 "Function not found for account" on 2026-10-20 (three requests, fine
        -- the day before, the other three ids answering): listed, not served, the
        -- same way nemotron-nano-3-30b-a3b went. Saved picks move via _retired.
        "nvidia/nemotron-3.5-bolt-e4b",             -- fast + ultrafast since 2026-11-18 (0.2 s that day); a compact model (8B, 65,536-token context per NVIDIA's page); battery 2026-11-06: no reasoning by default (every effort accepted, as this gateway does)
        "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning", -- ~1.2s 2026-08-29 (effort low/none ok, SSE ok, 65536 ok; forced tools 503 ~1 in 3, so no tools grant); answered 2026-09-28 15:47 then HUNG (3 x 90 s) at 16:40 while the rest answered in 0-2 s, so it lost the fast/ultrafast picks
        "stepfun-ai/step-5-preview",                -- battery 2026-11-06: reasons by default (reasoning_content), none..max accepted, 1M out
        -- mistralai/mistral-large-4-1t-a52b, listed since 2026-11-18: HTTP 410 "has
        -- reached its end of life on 2026-12-15T09:00:00Z" (2026-12-16). Saved picks
        -- move via _retired.
        -- openai/gpt-oss-20b, the fast and ultrafast pick since 2026-09-28: HTTP 410
        -- "has reached its end of life on 2026-11-18T08:00:00Z". Saved picks move via
        -- _retired; the tiers went to nemotron-3.5-bolt-e4b.
        -- minimaxai/minimax-m3.1-flash and moonshotai/kimi-k3.1-pro never answered the first
        -- request (read timeouts, 2026-11-06 and 2026-11-18): not listed.
        -- RETIRED BY NVIDIA 2026-09-01 (HTTP 410 Gone, recheck 2026-09-28):
        --   nvidia/nemotron-3-nano-30b-a3b (was the ultrafast pick and the only
        --   tools grant), openai/gpt-oss-120b, minimaxai/minimax-m3. Listed but NOT
        --   served (404 "Function not found"): nvidia/nemotron-nano-3-30b-a3b.
        -- RETIRED BY NVIDIA (HTTP 410 Gone, end of life 2026-08-26/28, re-probed
        -- 2026-08-29; the reader-visible "HTTP 400/404" report on 0.21.2):
        --   nvidia/nvidia-nemotron-nano-9b-v2, nvidia/llama-3.3-nemotron-super-49b-v1.5,
        --   meta/llama-3.1-70b-instruct, meta/llama-3.1-8b-instruct,
        --   stepfun-ai/step-3.7-flash, nvidia/nemotron-mini-4b-instruct
        -- PROBED 2026-08-29 AND WITHHELD (model_audit has no nvidia adapter yet;
        -- legs run by hand):
        --   moonshotai/kimi-k3 -- answers, but 429 on every follow-up call even
        --     paced 20s apart (roughly one request per minute on our tier).
        --   mistralai/mistral-nemotron -- HTTP 500 on 5 of 8 calls.
        --   deepseek-ai/deepseek-v4-flash-0731 -- 15-45s for a one-word answer,
        --     one 529; deepseek-v4-pro-0813 still hangs.
        --   2026-09-28: moonshotai/kimi-k3, z-ai/glm-5.3, z-ai/glm-5.3-flash and
        --     deepseek-ai/deepseek-v4.1-flash never answered the first request
        --     (read timeout after 60 s, three tries each).
        -- EXCLUDED, do not re-add without re-probing (device round 2026-08-20):
        --   nvidia/nemotron-3.5-lightning-30b-a3b -- reasoning never terminates on
        --     constraint-shaped prompts ("translate this", "answer in N words"):
        --     content comes back byte-identical to reasoning_content with no answer
        --     after it, on every sample. Only reasoning_effort="none" works, and our
        --     default stance sends nothing, so reasoning is ON by default.
        --     Re-probed 2026-09-28: the full battery is green (forced tool calls
        --     3/3), but both constraint prompts still hang past 60 s. Still out.
    },
    nebius = {
        -- Its list wants a key. Its own notices of models that leave (docs, read
        -- 2026-12-27) say that Llama 3.3 70B, the default here, went on 2026-08-31; no
        -- "DeepSeek-V4" stands anywhere. The three below are what the notices of November
        -- and December name as replacements, and models.dev has them: _retired.
        "deepseek-ai/DeepSeek-V4.1-Flash-1017",     -- $0.30/$1.20, 1M context
        "zai-org/GLM-5.4",                          -- $1.40/$4.40, 1M context
        "zai-org/GLM-5.3-Flash",                    -- $0.15/$0.50, 1M context
    },
    chutes = {
        -- Chutes' own live catalog (chutes.ai/app, fetched 2026-08-14) lists
        -- every current id with a -TEE suffix; the old bare "deepseek-ai/
        -- DeepSeek-V4" appears nowhere in it. The 0731 TEE pick left the
        -- catalog by 2026-12-16 (its public /v1/models): the newest DeepSeek
        -- Flash in the same TEE form takes its place; saved picks move via _retired.
        "deepseek-ai/DeepSeek-V4.1-Flash-1214-TEE", -- catalog 2026-12-16 (1M context; $0.65/$3.35 on 2026-12-27; unverified by request, no key)
        "Qwen/Qwen3.8-27B-TEE",                     -- catalog 2026-12-27: $0.075/$1.56, 262K context
        "zai-org/GLM-5.4",                          -- catalog 2026-12-27: $1.31/$4.11, 1M context
    },
    featherless = {
        "Qwen/Qwen3.8-27B",                         -- default since 2026-12-28; catalog 2026-12-27: 262K context, tools, pictures
        "deepseek-ai/DeepSeek-V4.1-Flash-1214",     -- catalog 2026-12-27: 1M context, tools
        "Qwen/Qwen3-32B",                           -- the default until 2026-12-28; catalog 2026-12-27: 32K context alone
    },
    vercel = {
        "openai/gpt-6-luna",                        -- default since 2026-12-28; catalog 2026-12-27: $0.10/$0.50
        "anthropic/claude-sonnet-5.6",              -- catalog 2026-12-27: $2/$10
        "anthropic/claude-haiku-5.5",               -- catalog 2026-12-27: $0.10/$0.50
        "deepseek/deepseek-v4.1-flash",             -- catalog 2026-12-27: $0.30/$1.20
        "openai/gpt-5.5",                           -- the default until 2026-12-28; catalog 2026-12-27: $5/$30
        "anthropic/claude-sonnet-5",                -- previous sonnet, the same price as 5.6
    },
    trustedrouter = {
        -- vendor/model ids, as its public catalog spells them (no key needed; 1,075 on
        -- 2026-12-28, 91 of them routes and presets of its own under trustedrouter/:
        -- none of those is a model). Neither was asked here: no key.
        "deepseek/deepseek-v4.1-flash",             -- default since the day it was added
        "anthropic/claude-sonnet-5.6",
    },
    aiapi_network = {
        -- ids without a maker's name in front, as its price list spells them
        -- (aiapi.network/pricing.md, 2027-01-02).
        "glm-5.3-flash",                            -- default since the day it was added
        "glm-5.4",
    },
    nanogpt = {
        -- CURATED since 2026-12-24 (B888): each id GREEN on the full model_audit
        -- battery that day, its reasoning settings measured, and its answers steady
        -- (25 streamed answers each on the first three, none lost). Prices from the
        -- gateway's own catalog of 590 models. Meta router: NO tier placements. The
        -- first two are in NanoGPT's monthly plan, the Claude pair is paid from the
        -- credit. The default serves either reader and is quick of its own accord: the
        -- first word of an explained passage in 2 to 5 seconds, where the Flash, in the
        -- plan and the cheapest, takes 6 seconds to 13 minutes, and 1 or 2 on "low".
        -- deepseek-v4.1-flash-1214 (listed first, in the plan, $0.1425/$0.57) lost 2 of
        -- 25 to the gateway's own 503; its rules and gpt-6.1-terra's stay in
        -- koassistant/request/model_constraints.lua for whoever adds them.
        "z-ai/glm-5.4",                             -- $1.40/$4.40, in the plan at double tokens; 1M context, 131K out; always thinks, a little
        "z-ai/glm-5.3-flash",                       -- $0.10/$0.30, in the plan; 1M context, 131K out; always thinks, at length
        "anthropic/claude-haiku-5.5",               -- $0.10/$0.50 (more above 100K tokens), credit alone; 1M context, 128K out
        "anthropic/claude-sonnet-5.6",              -- $2/$10, credit alone; 1M context, 128K out
    },
    -- OpenCode (#107, added 2026-09-05; CURATED: keyed, /models on both plans
    -- read the same day, every id below GREEN on the full model_audit battery
    -- — reasoning ladder, tools + forced + none, two-round replay, SSE).
    -- Only ids that answer on the OpenAI CHAT door and exist on BOTH the Zen
    -- and the Go list. GPT ids (Responses door), Claude/Gemini ids (Messages
    -- door) and grok-4.6 answer 500 on this wire and are left out on purpose;
    -- "All Models at…" will import them and they fail politely. Meta router:
    -- NO tier placements (the 2026-08-17 openrouter/requesty ruling).
    opencode = {
        -- 2026-10-20 (the maintainer's new Zen key): the console's Models tab
        -- decides which models a workspace may use, and a new workspace has the
        -- older versions OFF. Its keyed /v1/models then lists 44 of the public
        -- catalog's 85 ids, and a request for any other id answers "Upstream
        -- request failed: Model access is disabled". The list below = the
        -- open-weight ids a new workspace serves, every one green on the full
        -- battery that day (eight batteries, about half a cent). deepseek-v4-flash
        -- (the default since 2026-09-05), glm-5.2, glm-5.1, minimax-m2.7,
        -- minimax-m2.5, qwen3.5-plus and qwen3.8-max left the picker: off on a
        -- new workspace, still served where a workspace enables them, so an
        -- explicit pick is kept and the baked default moves via _shipped_defaults
        -- ("All Models at…" lists what a workspace serves).
        "deepseek-v4.1-flash",                      -- default: the v4-flash line's current model; ladder none..max, tools, SSE
        "deepseek-v4-pro",
        "glm-5.3-flash",
        "glm-5.3",
        "kimi-k3",                                  -- effort low/high/max on this door (minimal, medium, xhigh refused 2026-10-20)
        "qwen3.8-flash",                            -- B368 2026-10-14: book tools without a forced call
        "minimax-m3",
        "qwen3.6-plus",                             -- effort low..xhigh, off = none; rejects temperature 2.0
        "mistral-large-4",                          -- battery 2026-11-06: thinks by default, effort low/medium/high (none, minimal, xhigh, max refused), temperature up to 1.0, 262K out, tools + forced + replay green
        -- Earlier sweeps (2026-09-05, 2026-09-28) left out: the Muse and Grok ids
        -- (server errors on this wire), kimi-k2.7-code (not found), the free ids
        -- (answer only inside OpenCode's own client), ling-3.0-flash-fin-free
        -- (finance model), jev-1.13 ("does not support this protocol" on the
        -- chat door). Stopped serving on this door (saved picks move via
        -- _retired): glm-5 ("deprecated, use glm-5.3"), kimi-k2.6 + kimi-k2.5
        -- ("Endpoint is unavailable"), deepseek-v4-flash-vision-exp (no chat
        -- route), nemotron-3.5-lightning-free.
    },
    -- OpenCode Go (the subscription catalog; CURATED 2026-09-05: all 35
    -- /zen/go/v1/models ids ran the model_audit battery on the Go endpoint
    -- with the maintainer's Zen key — the endpoint answers it without a Go
    -- subscription). Order = default first, then the fully green models,
    -- then reasoning-only (no forced tool calls on this endpoint), then the
    -- OPT-IN ids (maintainer 2026-09-05: listed, never default — they fail
    -- until the reader opts in at the OpenCode console). Left out: ids this
    -- wire does not serve (gpt-5.6-luna, grok-4.6/4.5, omen-alpha,
    -- kimi-k2.7-code, kimi-k2.5, minimax-m2.7, mimo-v2-pro/omni, hy3-preview).
    -- deepseek-v4-flash and deepseek-v4-flash-vision-exp left Go's catalog by
    -- 2026-10-20 (retired here, to deepseek-v4.1-flash, which the catalog
    -- lists in their place).
    -- Meta router: NO tier placements. Facts per id: koassistant/request/model_constraints.lua.
    opencode_go = {
        "kimi-k3",                                  -- default: every battery leg green, full reasoning ladder incl. off
        "hy4",                                      -- in place of hy4-preview (Tencent names hy4 its successor; left Go's list by 2026-12-08); unprobed here (no Go subscription)
        "longcat-2.5",                              -- in place of longcat-2.0 (same; Meituan, hosted in China); unprobed here
        "minimax-m3",                               -- green; reasoning arrives as <think> tags (parser strips)
        "glm-5.3-flash",                            -- green; effort low/high/max only on this endpoint
        "glm-5.3",                                  -- (glm-5.2 left: OpenCode retired it 2026-11-19)
        "mimo-v2.6-pro",                            -- the v2.5 pair left Go's catalog by 2026-11-06 (catalog evidence); unprobed here (no Go subscription)
        "mimo-v2.6-flash",                          -- same
        "hy4-flash",                                -- the cheap Hy4, in place of hy3 (left Go's list by 2026-12-08, no successor named); unprobed here
        -- (2026-09-28, answered even without a Go subscription: glm-5.1, minimax-m2.5,
        -- qwen3.7-max, qwen3.6-plus and kimi-k2.6 "deprecated, use ...", glm-5 and
        -- qwen3.5-plus "unavailable"; saved picks move via _retired.)
        "qwen3.8-max",                              -- book tools without a forced call (B368; unverified here)
        "qwen3.8-flash",                            -- same
        "qwen3.7-plus",                             -- same
        "deepseek-v4.1-flash",                      -- the v4-flash line's successor, in Go's catalog 2026-10-20; unprobed here (no Go subscription): no grants, no profile
        "deepseek-v4-pro",                          -- OPT-IN (China-hosted; enable in the OpenCode console)
        -- muse-spark-1.3-contributor and -1.2-contributor (OPT-IN, data-collection
        -- consent) left Go's public catalog by 2026-12-16; saved picks move via _retired.
    },
    -- A2Agent (#108, added 2026-09-27; CURATED: donated key, /models read the
    -- same day, every id below ran the full model_audit battery and a live
    -- request through this handler). A gateway to DeepSeek, GLM, Kimi, Qwen
    -- and MiniMax. Seed = the newest model per family; "All Models at…" brings
    -- the rest (22 ids). Meta router: NO tier placements. Facts per id:
    -- koassistant/request/model_constraints.lua.
    a2agent = {
        "deepseek-v4.1-flash-1017",                 -- default since 2026-11-06: the newest DeepSeek the gateway serves (2026-10-17; battery: none..max, temperature free, 393K out, tools + forced + replay green); spelled as the gateway's list spells it since 2026-12-16 (it listed "DeepSeek-V4.1-Flash-1017" before, which still answers, unlisted)
        "deepseek-v4-flash",                        -- previous default: the cheapest id with tools + a reasoning switch
        "deepseek-v4-pro",
        "deepseek-v4.1-flash",
        "glm-5.3",
        "glm-5.3-flash",
        "kimi-k3",
        "qwen4-max",                                -- 2026-11-16; battery 2026-11-18: reasons by default, none..max accepted, temperature 0 to under 2, tools + forced + replay green
        "qwen3.8-max",                              -- book tools without a forced call (refused while thinking; B368)
        "qwen3.8-flash",                            -- same
        "MiniMax-M4",                               -- 2026-12-03; battery 2026-12-08: always thinks (effort "none" refused, "requires adaptive thinking"), minimal..max, temperature 0 to 2 accepted, 262K out, tools + forced + replay green
        "MiniMax-M3",                               -- reasoning arrives as <think> tags (parser strips)
        "MiniMax-M3.1-Flash",                       -- battery 2026-11-06: adaptive thinking (effort "none" refused), minimal..max, 524K out, tools green
    },

    ---------------------------------------------------------------------------
    -- CURATED vs COMMUNITY membership (REVISION 2). Community = docs-based, no
    -- maintainer key / local-pipeline coverage yet. This INCLUDES the long-
    -- shipped providers the maintainer has never been able to test (honest
    -- relabeling, item 25e M4) — remove a provider here when its key arrives
    -- and the model_audit pipeline has run (that's the promotion).
    ---------------------------------------------------------------------------
    _community = {
        -- pre-2026-08 built-ins, never maintainer-tested
        -- (fireworks + cohere PROMOTED OUT 2026-08-15: keyed, catalog-validated,
        -- probed — fireworks full batteries incl. tools wave 2, cohere live
        -- validation + the reasoning-parse fix. together/sambanova stay: keys
        -- exist but generation is credit/card-gated, so still unverified.)
        -- (qwen + kimi promoted 2026-08-15 evening: keyed, validated, batteries
        -- on the defaults, both native web-search wires probed working.)
        -- (groq PROMOTED 2026-09-07: keyed with a reader's free key (#106),
        -- discovery + the full battery green on all 4 seed ids; tier rows kept.)
        -- (together PROMOTED 2026-12-08: a funded key, the recheck on the old list,
        -- the full battery green on all 4 ids of the new one; tier rows kept.)
        sambanova = true,
        requesty = true, doubao = true,
        -- Amazon Bedrock (PR #113, 2026-11-05): the contributor's probes only,
        -- no key on the maintainer's side; its own wire, so a handler of its
        -- own, not openai_compatible.
        bedrock = true,
        -- M1 additions (ex hosted presets)
        cerebras = true, minimax = true, deepinfra = true, novita = true,
        hyperbolic = true, nebius = true, chutes = true, featherless = true,
        vercel = true,
        trustedrouter = true,
        aiapi_network = true,
        -- opencode: CURATED from day one (2026-09-05, #107): keyed + battery
        -- green on every seed id; a meta router, so no tier placements.
        -- a2agent: CURATED from day one (2026-09-27, #108), same terms.
        -- (nanogpt PROMOTED 2026-12-24, the day it was added (B888): a funded key,
        -- the full battery on six ids; a meta router, so no tier placements.)
    },

    ---------------------------------------------------------------------------
    -- WHAT KIND OF PROVIDER (B289): "maker" = models of its own, "router" = the
    -- models of many makers through one key, "host" = open models of others, run
    -- on its machines (Ollama: on the reader's). Every provider has one
    -- (test_model_tiers asks each). The groups of Add Provider…
    -- (ui/provider_pages.lua); a router has no tier placements of ours: a ladder
    -- would hop from maker to maker.
    ---------------------------------------------------------------------------
    _kinds = {
        anthropic = "maker", openai = "maker", openai_codex = "maker", gemini = "maker",
        deepseek = "maker", mistral = "maker", xai = "maker", cohere = "maker", qwen = "maker",
        kimi = "maker", zai = "maker", minimax = "maker", doubao = "maker",
        openrouter = "router", requesty = "router", vercel = "router", opencode = "router",
        opencode_go = "router", a2agent = "router", nanogpt = "router", perplexity = "router",
        bedrock = "router", trustedrouter = "router", aiapi_network = "router",
        groq = "host", cerebras = "host", fireworks = "host", together = "host", deepinfra = "host",
        novita = "host", nebius = "host", hyperbolic = "host", chutes = "host", featherless = "host",
        sambanova = "host", nvidia = "host", ollama = "host",
        replicate = "host",  -- (its key draws pictures: _image_only)
    },

    ---------------------------------------------------------------------------
    -- NAMES that are not the id with a capital first letter, as the brands write
    -- them (the pages and the README use these; B524). providerName reads them.
    ---------------------------------------------------------------------------
    _names = {
        openai = "OpenAI",
        deepseek = "DeepSeek",
        xai = "xAI",
        zai = "Z.AI",
        openrouter = "OpenRouter",
        bedrock = "Amazon Bedrock",
        sambanova = "SambaNova",
        nvidia = "NVIDIA",
        minimax = "MiniMax",
        deepinfra = "DeepInfra",
        novita = "Novita AI",
        nebius = "Nebius Token Factory",
        vercel = "Vercel AI Gateway",
        trustedrouter = "TrustedRouter",
        aiapi_network = "AI API (aiapi.network)",
        nanogpt = "NanoGPT",
        opencode = "OpenCode Zen",
        opencode_go = "OpenCode Go",
        a2agent = "A2Agent",
        -- no AI provider: KOReader's translator, where one stands as who
        -- answered or who is sent to (B785)
        google_translate = "Google Translate",
    },

    ---------------------------------------------------------------------------
    -- TIER MAPPINGS
    -- Maps tier -> provider -> recommended model_id
    -- Tiers: frontier > flagship > standard > fast > ultrafast
    --
    -- The old "reasoning" tier was RETIRED 2026-07-28 (item 19d): reasoning is a
    -- per-model AXIS now (koassistant/request/model_constraints.lua profiles), not a price rung —
    -- every current flagship thinks. Persisted "reasoning" picks read through to
    -- flagship via normalizeTier(); never to frontier (no silent up-pricing).
    -- Users can add/override tier entries (incl. for custom providers) via the
    -- tiers section of custom_models.lua — resolved in getModelForTier().
    ---------------------------------------------------------------------------

    -- Every id we have EVER shipped as a provider's array default (mined from git history
    -- 2026-07-25; newest first). Purpose: `features.model` CONFLATES a default auto-baked on
    -- provider switch with a model the user deliberately picked, so it cannot be refreshed
    -- safely on its own. If the persisted id appears here, it was almost certainly baked by
    -- us rather than chosen — which makes it safe to move to the current default when we
    -- bump one (defaults_propagation_plan.md §3). APPEND the outgoing id whenever a default
    -- changes; never remove entries (that would strand the users we are trying to migrate).
    -- Explicit picks are recorded in features.model_explicit from 2026-07-25 onward, so this
    -- heuristic only has to cover users who predate that.
    _shipped_defaults = {
        anthropic  = { "claude-sonnet-5-6", "claude-sonnet-5-5", "claude-sonnet-5", "claude-sonnet-4-6", "claude-sonnet-4-5-20250929" },
        openai     = { "gpt-6.1-terra", "gpt-5.6-terra", "gpt-5.5", "gpt-5.4", "gpt-5.2" },
        openai_codex = { "gpt-6-luna", "gpt-5.6-terra", "gpt-5.5", "gpt-5.4" },
        bedrock    = { "deepseek.v3.2" },
        gemini     = { "gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.7-flash", "gemini-3.6-flash", "gemini-3.5-flash", "gemini-2.5-flash", "gemini-3-flash-preview" },
        deepseek   = { "deepseek-flash", "deepseek-v4-flash", "deepseek-v4-pro", "deepseek-chat" },
        ollama     = { "llama4", "llama3.3" },
        groq       = { "openai/gpt-oss-120b", "llama-3.3-70b-versatile" },
        mistral    = { "mistral-large-4", "mistral-large-latest" },
        xai        = { "grok-4.7", "grok-4.6", "grok-4.5", "grok-4.3", "grok-4.20-beta-0309-non-reasoning", "grok-4-1-fast-non-reasoning" },
        openrouter = { "anthropic/claude-sonnet-5.6", "anthropic/claude-sonnet-5.5", "anthropic/claude-sonnet-5", "anthropic/claude-sonnet-4.6", "anthropic/claude-sonnet-4.5" },
        requesty   = { "openai/gpt-6-luna", "openai/gpt-4o-mini" },
        qwen       = { "qwen4-max", "qwen3.8-max", "qwen3-max" },
        kimi       = { "kimi-k3", "kimi-k2.6", "kimi-k2.5", "kimi-k2-0905-preview" },
        together   = { "deepseek-ai/DeepSeek-V4.1-Flash-1017", "deepseek-ai/DeepSeek-V4-Pro-0813", "deepseek-ai/DeepSeek-V4-Pro", "meta-llama/Llama-4-Maverick-17B-128E-Instruct-FP8" },
        fireworks  = { "accounts/fireworks/models/deepseek-v4p1-flash", "accounts/fireworks/models/gpt-oss-120b", "accounts/fireworks/models/deepseek-v4-pro", "accounts/fireworks/models/llama4-maverick-instruct-basic" },
        sambanova  = { "gpt-oss-120b", "Llama-4-Maverick-17B-128E-Instruct", "Meta-Llama-4-Maverick-17B-128E-Instruct" },
        cohere     = { "command-a-plus-05-2026", "command-a-03-2025" },
        doubao     = { "doubao-seed-2-1-pro-260915", "doubao-seed-2.0-pro-32k", "doubao-1.8-pro-32k" },
        perplexity = { "perplexity/sonar", "fast", "sonar-pro", "sonar" },
        zai        = { "glm-5.2", "glm-5.1", "glm-5-turbo", "glm-5" },
        opencode   = { "deepseek-v4.1-flash", "deepseek-v4-flash" },
        a2agent    = { "deepseek-v4.1-flash-1017", "DeepSeek-V4.1-Flash-1017", "deepseek-v4-flash" },
        chutes     = { "deepseek-ai/DeepSeek-V4.1-Flash-1214-TEE", "deepseek-ai/DeepSeek-V4-Flash-0731-TEE" },
        deepinfra  = { "deepseek-ai/DeepSeek-V4.1-Flash", "meta-llama/Llama-3.3-70B-Instruct-Turbo", "meta-llama/Llama-3.3-70B-Instruct" },
        novita     = { "deepseek/deepseek-v4.1-flash", "deepseek/deepseek-v4-pro", "deepseek/deepseek-v4" },
        featherless = { "Qwen/Qwen3.8-27B", "Qwen/Qwen3-32B" },
        vercel     = { "openai/gpt-6-luna", "openai/gpt-5.5" },
        -- One default since the day each came (Hyperbolic's first one is in _retired).
        cerebras   = { "gpt-oss-120b" },
        hyperbolic = { "deepseek-v4.1-flash" },
        minimax    = { "MiniMax-M3" },
        nanogpt    = { "z-ai/glm-5.4" },
        opencode_go = { "kimi-k3" },
        trustedrouter = { "deepseek/deepseek-v4.1-flash" },
        aiapi_network = { "glm-5.3-flash" },
        nebius     = { "deepseek-ai/DeepSeek-V4.1-Flash-1017", "meta-llama/Llama-3.3-70B-Instruct" },
        nvidia     = { "nvidia/nemotron-3.5-super-vl-120b-a12b", "nvidia/nemotron-3-super-120b-a12b" },
    },

    -- Ids a provider no longer serves, mapped to their replacement. The startup
    -- refresh moves a stored pick even when it was deliberate (the old id would
    -- fail), with a one-time notice; the request router (gpt_query) maps any other
    -- stored copy (a favorite, an action's or a tier's pin, a provider's preferred
    -- default) at the wire. Perplexity: the
    -- Sonar chat wire retired 2026-09-27; sonar lives on as perplexity/sonar on
    -- the Agent API, the other Sonar models are gone and land on it too (the
    -- default).
    _retired = {
        perplexity = {
            ["sonar"] = "perplexity/sonar",
            ["sonar-pro"] = "perplexity/sonar",
            ["sonar-reasoning-pro"] = "perplexity/sonar",
            ["sonar-deep-research"] = "perplexity/sonar",
            -- Google answers Argon with Carbon from 2026-12-15; Carbon is not listed here
            -- (no frontier id is), so a saved pick goes to the listed Neon (mapped 2026-12-08)
            ["google/gemini-4-argon"] = "google/gemini-4-neon",
        },
        -- Gone from Codex with ChatGPT sign-in on every plan: the 5.4 ids on 2026-08-31
        -- (OpenAI's Codex models page names 5.4 and 5.4-mini; nano was refused on the free
        -- account in both sweeps and is read as gone with its family) and 5.5 on 2026-10-14
        -- (retired here three days early, B417). Saved picks move to the slugs the free
        -- account serves (sweep 2026-10-11).
        -- 5.6 Terra leaves Codex 2026-12-23 (OpenAI's Codex models page; mapped 2026-12-08,
        -- with the ids that pointed at it).
        openai_codex = {
            ["gpt-5.4"] = "gpt-6-luna",
            ["gpt-5.4-mini"] = "gpt-6-luna",
            ["gpt-5.4-nano"] = "gpt-6-luna",
            ["gpt-5.5"] = "gpt-6-luna",
            ["gpt-5.6-terra"] = "gpt-6-luna",
        },
        -- Stopped serving 2026-09 (recheck 2026-09-28): NVIDIA's are HTTP 410 end of
        -- life; Fireworks' still list but answer "not found ... not deployed"; Groq
        -- decommissioned the compound pair 2026-09-21 (deprecations page).
        groq = {
            ["groq/compound"] = "openai/gpt-oss-120b",
            ["groq/compound-mini"] = "openai/gpt-oss-20b",
        },
        nvidia = {
            -- 2026-11-18: openai/gpt-oss-20b reached its own end of life (410); it and the
            -- two ids that pointed at it go to the new fast pick
            ["nvidia/nemotron-3-nano-30b-a3b"] = "nvidia/nemotron-3.5-bolt-e4b",
            ["openai/gpt-oss-120b"] = "nvidia/nemotron-3.5-bolt-e4b",
            ["openai/gpt-oss-20b"] = "nvidia/nemotron-3.5-bolt-e4b",
            -- 2026-10-20: the super-120b default stopped serving (404 "Function not
            -- found"); it and the earlier mapping onto it go to the 3.5 Super VL
            ["nvidia/nemotron-3-super-120b-a12b"] = "nvidia/nemotron-3.5-super-vl-120b-a12b",
            ["minimaxai/minimax-m3"] = "nvidia/nemotron-3.5-super-vl-120b-a12b",
            -- 2026-12-16: Mistral Large 4 reached its end of life on 2026-12-15 (410);
            -- to the default, as minimax-m3 went
            ["mistralai/mistral-large-4-1t-a52b"] = "nvidia/nemotron-3.5-super-vl-120b-a12b",
        },
        opencode_go = {   -- the server's own "use ..." where we list it (kimi-k2.7-code is not curated here)
            ["glm-5.1"] = "glm-5.3",
            ["glm-5"] = "glm-5.3",
            ["minimax-m2.5"] = "minimax-m3",
            ["qwen3.7-max"] = "qwen3.8-max",
            ["qwen3.6-plus"] = "qwen3.7-plus",
            ["qwen3.5-plus"] = "qwen3.7-plus",
            ["kimi-k2.6"] = "kimi-k3",
            -- left Go's catalog by 2026-10-20; deepseek-v4.1-flash is listed in their place
            ["deepseek-v4-flash"] = "deepseek-v4.1-flash",
            ["deepseek-v4-flash-vision-exp"] = "deepseek-v4.1-flash",
            -- left Go's catalog by 2026-11-06; the v2.6 pair is listed in their place
            ["mimo-v2.5-pro"] = "mimo-v2.6-pro",
            ["mimo-v2.5"] = "mimo-v2.6-flash",
            -- left Go's list by 2026-12-08 (catalog evidence); the successors the labs and
            -- OpenCode name, hy3 to the cheap Hy4 (no successor named)
            ["hy4-preview"] = "hy4",
            ["longcat-2.0"] = "longcat-2.5",
            ["glm-5.2"] = "glm-5.3",
            ["hy3"] = "hy4-flash",
            -- left Go's catalog by 2026-12-16 (catalog evidence), no successor named: to
            -- the default, which a Go plan runs without the contributor consent
            ["muse-spark-1.3-contributor"] = "kimi-k3",
            ["muse-spark-1.2-contributor"] = "kimi-k3",
        },
        -- Mistral's /v1/models 2026-12-08: the two Magistral names are aliases of Medium 3.5
        -- and Small 4 (Magistral retired 2026-07-31), so a pick goes where Mistral sends it;
        -- Codestral retires 2026-12-31 with no replacement named: Medium, the model Mistral's
        -- own coding tool runs on (its alias mistral-vibe-cli-latest).
        mistral = {
            ["magistral-medium-latest"] = "mistral-medium-latest",
            ["magistral-small-latest"] = "mistral-small-latest",
            ["codestral-latest"] = "mistral-medium-latest",
        },
        -- Recheck 2026-12-08: "does not exist"; gone from xAI's list.
        xai = {
            ["grok-build-0.1"] = "grok-4.7",
        },
        -- Gone from the public catalogs by 2026-12-08 (catalog evidence, no key; Novita's
        -- and Cerebras' ids also answer 404 to a keyless request for the model).
        requesty = {
            ["deepseek/deepseek-v4-pro"] = "deepseek/deepseek-v4-pro-0813",
            -- OpenAI shuts gpt-4o-mini down 2027-01-14 and names gpt-6-luna (its
            -- deprecations page, read 2026-12-16); moved in the release before that date
            ["openai/gpt-4o-mini"] = "openai/gpt-6-luna",
        },
        novita = {
            ["meta-llama/llama-3.3-70b-instruct"] = "deepseek/deepseek-v4.1-flash",
        },
        cerebras = {
            ["gemma-4-31b"] = "qwen-3.8-27b",
        },
        -- 2026-12-27, from the providers' own pages (no key): the lists above say what
        -- they show. Doubao's old ids were never in Volcengine's list, Nebius's default
        -- left on 2026-08-31.
        doubao = {
            ["doubao-seed-2.0-pro-32k"] = "doubao-seed-2-1-pro-260915",
            ["doubao-seed-2.0-pro-256k"] = "doubao-seed-2-1-pro-260915",
            ["doubao-seed-2.0-code"] = "doubao-seed-2-1-pro-260915",
            ["doubao-seed-2.0-lite"] = "doubao-seed-2-1-lite-260915",
        },
        nebius = {
            ["meta-llama/Llama-3.3-70B-Instruct"] = "deepseek-ai/DeepSeek-V4.1-Flash-1017",
            ["deepseek-ai/DeepSeek-V4"] = "deepseek-ai/DeepSeek-V4.1-Flash-1017",
        },
        -- The new inference API lists no Llama (B885).
        hyperbolic = {
            ["meta-llama/Llama-3.3-70B-Instruct"] = "deepseek-v4.1-flash",
        },
        -- MiniMax's list 2026-12-08: M4, M3.1-Flash and M3 (legacy); M2.7 is gone.
        minimax = {
            ["MiniMax-M2.7"] = "MiniMax-M3.1-Flash",
        },
        -- Moonshot's models page (2026-11-06): kimi-k2-turbo-preview deprecated,
        -- kimi-k2.6-thinking no longer listed (both 404 on the international
        -- platform since 2026-08-15); kimi-k2.6 retires in late December 2026,
        -- mapped 2026-11-07 (the dated retirements ride v0.25.0).
        kimi = {
            ["kimi-k2.6-thinking"] = "kimi-k3",
            ["kimi-k2-turbo-preview"] = "kimi-k3",
            ["kimi-k2.6"] = "kimi-k3",
        },
        -- Anthropic's deprecations page: claude-sonnet-4-5-20250929 retires 2026-11-30
        -- (the id left the picker long ago; only a saved pick moves; mapped 2026-11-07).
        -- Opus 4.5 (deprecated 2026-11-23) retires 2027-01-22, replacement Opus 5.5 (mapped
        -- 2026-12-08; neither id is in the picker).
        anthropic = {
            ["claude-sonnet-4-5-20250929"] = "claude-sonnet-5-5",
            ["claude-opus-4-5-20251101"] = "claude-opus-5-5",
            ["claude-opus-4-5"] = "claude-opus-5-5",
        },
        opencode = {
            ["glm-5"] = "glm-5.3",
            ["kimi-k2.6"] = "kimi-k3",
            ["kimi-k2.5"] = "kimi-k3",
            -- their earlier replacement deepseek-v4-flash is off on a new workspace (2026-10-20)
            ["deepseek-v4-flash-vision-exp"] = "deepseek-v4.1-flash",
            ["nemotron-3.5-lightning-free"] = "deepseek-v4.1-flash",
        },
        fireworks = {
            ["accounts/fireworks/models/deepseek-v4-pro"] = "accounts/fireworks/models/glm-5p3",
            ["accounts/fireworks/models/deepseek-v4-flash-0731"] = "accounts/fireworks/models/deepseek-v4p1-flash",
            ["accounts/fireworks/models/kimi-k2p6"] = "accounts/fireworks/models/kimi-k3",
            -- 2026-11-07: both gpt-oss ids leave Fireworks' serverless endpoints
            -- (changelog 2026-10-19; 120b was the default until 2026-11-06)
            ["accounts/fireworks/models/gpt-oss-20b"] = "accounts/fireworks/models/deepseek-v4p1-flash",
            ["accounts/fireworks/models/gpt-oss-120b"] = "accounts/fireworks/models/deepseek-v4p1-flash",
            ["accounts/fireworks/models/glm-5p2"] = "accounts/fireworks/models/glm-5p3",   -- recheck 2026-09-29
        },
        -- Together, first rechecked with a funded key 2026-12-08: V4-Pro-0813 leaves the
        -- serverless catalog 2026-12-09 (Together names V4.1-Flash-1017), Llama 3.3 is
        -- dedicated-only, Kimi K2.6 has no running deployment. The bare -Pro (gone
        -- 2026-09-28) goes straight to the new default.
        together = {
            ["deepseek-ai/DeepSeek-V4-Pro"] = "deepseek-ai/DeepSeek-V4.1-Flash-1017",
            ["deepseek-ai/DeepSeek-V4-Pro-0813"] = "deepseek-ai/DeepSeek-V4.1-Flash-1017",
            ["meta-llama/Llama-3.3-70B-Instruct-Turbo"] = "deepseek-ai/DeepSeek-V4.1-Flash-1017",
            ["moonshotai/Kimi-K2.6"] = "moonshotai/Kimi-K3.1-Pro",
            -- gone by 2026-11-06 (catalog evidence); the bare 4.1 Flash is listed
            ["deepseek-ai/DeepSeek-V4-Flash-0731"] = "deepseek-ai/DeepSeek-V4.1-Flash",
        },
        -- Google answers these with another model since 2026-10-08 (changelog; the
        -- response's modelVersion names the replacement, checked 2026-10-14). Moving the
        -- pick keeps the name honest; the old id would still answer.
        gemini = {
            ["gemini-3.7-flash"] = "gemini-3.8-flash",
            -- Google answers it with 3.6 Flash, which left the menu 2026-12-09: the
            -- pick moves to the menu's flash, as 3.7 Flash's does
            ["gemini-3.5-flash"] = "gemini-3.8-flash",
            -- AI Studio changelog 2026-11-02: the 2.5 pair is rerouted on 2026-12-01
            -- (mapped 2026-11-07; the old ids would answer with the new models anyway)
            ["gemini-2.5-pro"] = "gemini-3.8-flash",
            ["gemini-2.5-flash"] = "gemini-3.5-flash-lite",
            -- Deprecated 2026-12-01, answered by Carbon from 2026-12-15 (changelog; mapped 2026-12-08)
            ["gemini-4-argon"] = "gemini-4-carbon",
        },
        -- Model Studio 2026-10-14: qwen3-max and qwen3-coder-plus answer 404 "Model not
        -- exist"; qwen-turbo left the list and answers only a 429 request limit.
        qwen = {
            ["qwen3-max"] = "qwen3.8-max",
            ["qwen3-coder-plus"] = "qwen3.8-max",
            ["qwen-turbo"] = "qwen3.8-flash",   -- 3.5-flash until 2026-12-16 (it left the picker)
            -- Qwen retires these 2027-01-19 (its notice of 2026-11-18) and names qwen3.8-flash
            -- as the replacement; mapped 2026-12-16, in the release before that date
            ["qwen3.5-plus"] = "qwen3.8-flash",
            ["qwen3.5-plus-2026-02-15"] = "qwen3.8-flash",
            ["qwen3.5-plus-2026-04-20"] = "qwen3.8-flash",
            ["qwen3.5-397b-a17b"] = "qwen3.8-flash",
        },
        -- OpenRouter 2026-10-14: both 404 "deprecated on Oct 9, 2026" (its own advice:
        -- Qwen3.8 Max (0902) and Qwen3.7 Plus; the curated flash stands in for the latter).
        openrouter = {
            ["qwen/qwen3-max"] = "qwen/qwen3.8-max-0902",
            ["qwen/qwen3-235b-a22b"] = "qwen/qwen3.8-flash",
            -- 2026-12-08: "no provider serves this model anymore" (Mistral retired it 2026-08-31)
            ["mistralai/mistral-medium-3.1"] = "mistralai/mistral-large-4-0",
            -- Google answers Argon with Carbon from 2026-12-15 (mapped 2026-12-08)
            ["google/gemini-4-argon"] = "google/gemini-4-carbon",
        },
        -- Gone from SambaNova's catalog by 2026-10-14 (catalog evidence; the key is refused).
        sambanova = {
            ["MiniMax-M2.7"] = "MiniMax-M3.1-Flash",
            -- Gone by 2026-11-06 (catalog evidence): MiniMax-M3 to its successor, the
            -- DeepSeek V3 pair to the default (no DeepSeek left in the catalog).
            ["MiniMax-M3"] = "MiniMax-M3.1-Flash",
            ["DeepSeek-V3.1"] = "gpt-oss-120b",
            ["DeepSeek-V3.2"] = "gpt-oss-120b",
            -- Gone from the live model list and the pricing page by 2026-11-18.
            ["Meta-Llama-3.3-70B-Instruct"] = "gpt-oss-120b",
        },
        -- 2026-12-16: the gateway's list now spells its DeepSeek snapshot in lower case;
        -- the old spelling still answers, unlisted
        a2agent = {
            ["DeepSeek-V4.1-Flash-1017"] = "deepseek-v4.1-flash-1017",
        },
        -- Gone from Chutes' public catalog by 2026-12-16 (catalog evidence; no key)
        chutes = {
            ["deepseek-ai/DeepSeek-V4-Flash-0731-TEE"] = "deepseek-ai/DeepSeek-V4.1-Flash-1214-TEE",
        },
    },

    _tiers = {
        -- META ROUTERS (openrouter, requesty) have NO curated placements
        -- (maintainer ruling 2026-08-17): a router's tier ladder would hop
        -- SUB-VENDORS (anthropic pick silently running an openai slug on a
        -- "fast" hint) — surprising and wrong. Tier hints on a router keep
        -- the current model (resolveTierModel nil-miss). Users who want
        -- router tiers set them via the Model tiers GUI / custom_models.lua
        -- (override layer resolves before curated). The mechanical
        -- family-sticky sub-ladder idea is queued v0.22 (Gate B).
        -- Most capable, premium-priced models. STRICTLY OPT-IN: nothing
        -- auto-selects this tier — the Quick preset "fastest" walk stops at
        -- flagship, and getModelForTier() fallback only descends (a frontier
        -- REQUEST falls to flagship; a flagship request never climbs here).
        -- Sparse by design: most providers have no frontier-class model.
        frontier = {
            anthropic = "claude-fable-5-2",          -- $8/$40 (2026-11-09); thinks by default, cannot turn it off
            openai = "gpt-6.3-astra",                -- $8/$40 (2026-12-11; battery 2026-12-16); cannot turn reasoning off
            openai_codex = "gpt-6-astra",            -- opt-in like every frontier pick; needs a paid plan (refused on free accounts with the plan tip, 2026-10-11)
            gemini = "gemini-4-carbon",              -- paid only (no free tier); Google's strongest, replaces Argon here 2026-11-18
        },

        -- Provider's most capable general-purpose model
        flagship = {
            anthropic = "claude-opus-5-6",           -- deep-reasoning flagship; sonnet-5-6 is the standard tier
            openai = "gpt-6.2-sol",                  -- same price as 6.1-sol ($2/$10); reasons by default and cannot turn it off
            openai_codex = "gpt-6.1-sol",   -- needs a paid plan: refused on free accounts with the plan tip (maintainer 2026-10-11, amending the 2026-08-15 ruling for flagship alone)
            deepseek = "deepseek-v4-pro",
            gemini = "gemini-4-hydrogen",            -- Neon and Carbon are paid only; keep the tier free-key usable (Hydrogen answers on one, 2026-12-09)
            groq = "openai/gpt-oss-120b",            -- llama picks deprecated by Groq 2026-08-16
            mistral = "mistral-large-4",             -- the -latest alias is plan-gated on the free tier (403, 2026-11-06)
            xai = "grok-4.7",
            cohere = "command-a-plus-05-2026",
            ollama = "llama4",
            together = "zai-org/GLM-5.2",            -- $1.40/$4.40 (2026-12-08): V4-Pro-0813 leaves serverless 2026-12-09
            fireworks = "accounts/fireworks/models/glm-5p3",       -- deepseek-v4-pro stopped serving 2026-09
            sambanova = "gpt-oss-120b",              -- Maverick deprecated 2026-06-09
            qwen = "qwen4-max",                      -- 2026-11-16; 3.8-max before it (qwen3-max retired 2026-10-10)
            kimi = "kimi-k3.1-pro",                  -- K3.1 Pro (battery 2026-11-06); k2.6 is closed to new accounts (the old note: kimi-k3 probed on the international platform only; China-region keys exist (the pre-v0.21 migration), tier hints must never 400
            doubao = "doubao-seed-2-1-pro-260915",
            zai = "glm-5.4",                         -- 2026-12-08: the new flagship at 5.3's price; always thinks (the 5.2 default can turn it off)
            nvidia = "nvidia/nemotron-3-ultra-550b-a55b",
        },

        -- Balanced performance and cost
        standard = {
            anthropic = "claude-sonnet-5-6",
            openai = "gpt-6.1-terra",  -- standard/default since 2026-11-06 ($1/$5)
            openai_codex = "gpt-6-luna",   -- since 2026-12-08: 5.6 Terra leaves Codex 2026-12-23 and its successor 6.1 Terra needs a paid plan
            deepseek = "deepseek-flash",
            gemini = "gemini-4-hydrogen",
            groq = "openai/gpt-oss-120b",
            mistral = "mistral-large-4",             -- the free plan allows no requests on medium (0 per minute, 2026-11-06); Large 4 is cheap
            xai = "grok-4.20-0309-non-reasoning",
            cohere = "command-a-plus-05-2026",
            ollama = "llama3.3",
            together = "deepseek-ai/DeepSeek-V4.1-Flash-1017",   -- Llama 3.3 is dedicated-only (2026-12-08); off = none for the fast-tier actions
            fireworks = "accounts/fireworks/models/deepseek-v4p1-flash", -- gpt-oss-120b leaves serverless 2026-11-07
            sambanova = "gpt-oss-120b",              -- Llama 3.3 left the catalog by 2026-11-18; this is its cheapest model
            qwen = "qwen3.8-flash",                  -- 3.5-plus retires 2027-01-19; this is the replacement Qwen names
            kimi = "kimi-k3",                        -- k2.6 closed to new accounts (2026-11-06)
            doubao = "doubao-seed-2-1-pro-260915",
            zai = "glm-5",
            nvidia = "nvidia/nemotron-3.5-super-vl-120b-a12b",   -- super-120b stopped serving 2026-10-20
        },

        -- Optimized for speed and lower cost
        fast = {
            anthropic = "claude-haiku-5-5",          -- thinks by default; the fast-tier actions and Quick send off (disable accepted)
            openai = "gpt-6-luna",   -- cheapest ($0.10/$0.50, half of 5.6-luna) and newer; the fast-tier actions and Quick send reasoning off ("none"); probe 2026-10-11
            openai_codex = "gpt-6-luna",   -- served on free accounts; the fast-tier actions send reasoning off ("none", accepted on the Codex wire), then as quick as 5.6-luna (probe 2026-10-11)
            deepseek = "deepseek-flash",
            gemini = "gemini-3.5-flash-lite",   -- lite = the no-default-thinking class; 3.6-flash here duplicated standard and can't turn thinking off (floor = minimal)
            groq = "openai/gpt-oss-20b",        -- 8b-instant deprecated 2026-08-16; gpt-oss-20b is Groq's own replacement (reasons at medium by default — no non-reasoning production model remains)
            mistral = "ministral-14b-latest",
            xai = "grok-4.20-0309-non-reasoning",
            cohere = "command-r7b-12-2024",
            ollama = "llama3.2:3b",
            together = "deepseek-ai/DeepSeek-V4.1-Flash-1017",   -- Llama 3.3 is dedicated-only (2026-12-08); off = none for the fast-tier actions
            fireworks = "accounts/fireworks/models/deepseek-v4p1-flash", -- gpt-oss-120b leaves serverless 2026-11-07
            sambanova = "gpt-oss-120b",              -- Llama 3.3 left the catalog by 2026-11-18; this is its cheapest model
            qwen = "qwen3.8-flash",                  -- 3.5-flash closes to new accounts 2026-12-30 (offline 2027-03-01); reasoning off for the fast-tier actions
            kimi = "kimi-k3",   -- reasoning off for the fast-tier actions; k2.6 closed to new accounts (2026-11-06)
            doubao = "doubao-seed-2-1-lite-260915",
            zai = "glm-5-turbo",
            nvidia = "nvidia/nemotron-3.5-bolt-e4b",  -- 0.2 s (2026-11-18); gpt-oss-20b reached end of life that day (410)
        },

        -- Smallest/cheapest models for basic tasks
        ultrafast = {
            anthropic = "claude-haiku-5-5",
            openai = "gpt-6-luna",   -- cheaper than 5.4-nano ($0.20/$1.25) and newer; no smaller GPT-6 exists (maintainer 2026-10-11)
            openai_codex = "gpt-6-luna",   -- no mini or nano on the Codex backend (the 5.4 ids left it 2026-08-31): luna fills fast and ultrafast, as on other providers
            deepseek = "deepseek-flash",
            gemini = "gemini-3.5-flash-lite",
            groq = "openai/gpt-oss-20b",            -- see fast-tier note: Groq retired every non-reasoning production model 2026-08-16
            mistral = "ministral-3b-latest",
            xai = "grok-4.20-0309-non-reasoning",
            cohere = "command-r7b-12-2024",
            ollama = "tinyllama",
            together = "deepseek-ai/DeepSeek-V4.1-Flash-1017",   -- Llama 3.3 is dedicated-only (2026-12-08); off = none for the fast-tier actions
            fireworks = "accounts/fireworks/models/deepseek-v4p1-flash", -- gpt-oss-20b stopped serving 2026-09; reasoning can turn off
            sambanova = "gpt-oss-120b",              -- Llama 3.3 left the catalog by 2026-11-18; this is its cheapest model
            qwen = "qwen3.8-flash",                  -- the fast pick fills both (3.5-flash until 2026-12-16)
            kimi = "kimi-k3",   -- see the fast tier
            doubao = "doubao-seed-2-1-lite-260915",
            zai = "glm-4.7-flash",
            nvidia = "nvidia/nemotron-3.5-bolt-e4b",  -- gpt-oss-20b retired 2026-11-18 (410), nano-30b 2026-09-01; nano-omni and lightning hang
        },
    },

    ---------------------------------------------------------------------------
    -- DOCUMENTATION SOURCES
    -- For update checking - where to find current model lists
    --
    -- NOTE: Each provider has unique model ID formats. No universal source.
    -- Always verify model strings against the provider's own API/docs.
    ---------------------------------------------------------------------------

    -- keys = where a reader makes the API key (ModelLists.keyAddress: the key box
    -- names it); keys_china = the same for the China setting of its Region
    _docs = {
        anthropic = {
            keys = "https://console.anthropic.com/",
            api_list = "https://api.anthropic.com/v1/models",
            docs = "https://docs.anthropic.com/en/docs/about-claude/models",
            curl = "curl https://api.anthropic.com/v1/models -H 'anthropic-version: 2023-06-01' -H 'x-api-key: $ANTHROPIC_API_KEY'",
        },
        openai = {
            keys = "https://platform.openai.com/",
            api_list = "https://api.openai.com/v1/models",
            docs = "https://platform.openai.com/docs/models",
            curl = "curl https://api.openai.com/v1/models -H 'Authorization: Bearer ***'",
        },
        openai_codex = {
            docs = "https://auth.openai.com/codex/device",
        },
        deepseek = {
            keys = "https://platform.deepseek.com/",
            api_list = "https://api.deepseek.com/v1/models",
            docs = "https://api-docs.deepseek.com/quick_start/pricing",
        },
        gemini = {
            keys = "https://aistudio.google.com/",
            api_list = "https://generativelanguage.googleapis.com/v1beta/models",
            docs = "https://ai.google.dev/gemini-api/docs/models/gemini",
            curl = "curl 'https://generativelanguage.googleapis.com/v1beta/models?key=$GEMINI_API_KEY'",
        },
        groq = {
            keys = "https://console.groq.com/",
            api_list = "https://api.groq.com/openai/v1/models",
            docs = "https://console.groq.com/docs/models",
        },
        mistral = {
            keys = "https://console.mistral.ai/",
            api_list = "https://api.mistral.ai/v1/models",
            docs = "https://docs.mistral.ai/getting-started/models/models_overview/",
        },
        xai = {
            keys = "https://console.x.ai/",
            api_list = "https://api.x.ai/v1/models",
            docs = "https://docs.x.ai/docs/models",
        },
        openrouter = {
            keys = "https://openrouter.ai/",
            api_list = "https://openrouter.ai/api/v1/models",
            docs = "https://openrouter.ai/models",
        },
        bedrock = {
            keys = "https://console.aws.amazon.com/bedrock/",
            -- The default region's control plane; main.lua's modelListRequest builds
            -- the URL for the region setting through the handler (needs the key)
            api_list = "https://bedrock.us-east-1.amazonaws.com/foundation-models?byOutputModality=TEXT&byInferenceType=ON_DEMAND",
            docs = "https://docs.aws.amazon.com/bedrock/latest/APIReference/API_runtime_Converse.html",
        },
        requesty = {
            keys = "https://app.requesty.ai/",
            api_list = "https://router.requesty.ai/v1/models",
            docs = "https://requesty.ai/",
        },
        qwen = {
            keys = "https://modelstudio.console.alibabacloud.com/",
            keys_china = "https://dashscope.console.aliyun.com/",
            api_list = "https://dashscope-intl.aliyuncs.com/compatible-mode/v1/models",  -- international
            docs = "https://help.aliyun.com/zh/model-studio/getting-started/models",
        },
        kimi = {
            keys = "https://platform.kimi.ai/",
            keys_china = "https://platform.moonshot.cn/",
            api_list = "https://api.moonshot.ai/v1/models",  -- international
            docs = "https://platform.moonshot.cn/docs/intro",
            -- International platform: platform.kimi.ai (separate accounts,
            -- region-locked keys — see features.kimi_region)
        },
        together = {
            keys = "https://api.together.xyz/",
            api_list = "https://api.together.xyz/v1/models",
            docs = "https://docs.together.ai/docs/inference-models",
        },
        fireworks = {
            keys = "https://fireworks.ai/",
            api_list = "https://api.fireworks.ai/inference/v1/models",
            docs = "https://docs.fireworks.ai/getting-started/quickstart",
        },
        sambanova = {
            keys = "https://cloud.sambanova.ai/",
            api_list = "https://api.sambanova.ai/v1/models",
            docs = "https://community.sambanova.ai/t/supported-models/193",
        },
        cohere = {
            keys = "https://dashboard.cohere.com/",
            api_list = "https://api.cohere.com/v1/models",
            docs = "https://docs.cohere.com/docs/models",
        },
        doubao = {
            keys = "https://console.volcengine.com/",
            docs = "https://www.volcengine.com/docs/82379/1330310",   -- the model list
        },
        perplexity = {
            keys = "https://www.perplexity.ai/settings/api",
            api_list = "https://api.perplexity.ai/v1/models",  -- direct models only, no presets
            docs = "https://docs.perplexity.ai/docs/agent-api/models",
        },
        zai = {
            keys = "https://z.ai/manage-apikey/apikey-list",
            api_list = "https://api.z.ai/api/paas/v4/models",
            docs = "https://docs.z.ai/api-reference/llm/chat-completion",
        },
        ollama = {
            api_list = "http://localhost:11434/api/tags",
            docs = "https://github.com/ollama/ollama/blob/main/docs/api.md",
            library = "https://ollama.com/library",
        },
        -- Community set (M1): list endpoints derived from the chat URL, unprobed
        cerebras = {
            keys = "https://cloud.cerebras.ai/",
            api_list = "https://api.cerebras.ai/v1/models",
            docs = "https://inference-docs.cerebras.ai/",
        },
        minimax = {
            keys = "https://platform.minimax.io/",
            api_list = "https://api.minimax.io/v1/models",
            docs = "https://platform.minimax.io/docs/",
        },
        deepinfra = {
            keys = "https://deepinfra.com/dash/api_keys",
            api_list = "https://api.deepinfra.com/v1/openai/models",
            docs = "https://deepinfra.com/docs/",
        },
        novita = {
            keys = "https://novita.ai/",
            api_list = "https://api.novita.ai/openai/models",
            docs = "https://novita.ai/docs/",
        },
        hyperbolic = {
            keys = "https://app.hyperbolic.ai/",
            api_list = "https://api.hyperbolic.ai/inference/v1/models",
            docs = "https://hyperbolic.ai/docs/inference/overview",
        },
        nvidia = {
            keys = "https://build.nvidia.com/",
            api_list = "https://integrate.api.nvidia.com/v1/models",
            docs = "https://build.nvidia.com/",
        },
        nebius = {
            keys = "https://tokenfactory.nebius.com/",
            api_list = "https://api.tokenfactory.nebius.com/v1/models",
            docs = "https://docs.tokenfactory.nebius.com/",
        },
        chutes = {
            keys = "https://chutes.ai/",
            api_list = "https://llm.chutes.ai/v1/models",
            docs = "https://chutes.ai/",
        },
        featherless = {
            keys = "https://featherless.ai/",
            api_list = "https://api.featherless.ai/v1/models",
            docs = "https://featherless.ai/docs/",
        },
        vercel = {
            keys = "https://vercel.com/",
            api_list = "https://ai-gateway.vercel.sh/v1/models",
            docs = "https://vercel.com/docs/ai-gateway",
        },
        trustedrouter = {
            keys = "https://trustedrouter.com/console/api-keys",
            api_list = "https://api.trustedrouter.com/v1/models",   -- public
            docs = "https://trustedrouter.com/docs",
        },
        aiapi_network = {
            keys = "https://aiapi.network/keys",
            api_list = "https://api.aiapi.network/v1/models",   -- needs a key
            docs = "https://docs.aiapi.network/quickstart",
        },
        nanogpt = {
            keys = "https://nano-gpt.com/api",
            api_list = "https://api.nano-gpt.com/api/v1/models",   -- public
            docs = "https://docs.nano-gpt.com/",
        },
        opencode = {
            keys = "https://opencode.ai/auth",
            api_list = "https://opencode.ai/zen/v1/models",   -- public
            docs = "https://opencode.ai/docs/zen/",
        },
        opencode_go = {
            keys = "https://opencode.ai/auth",
            api_list = "https://opencode.ai/zen/go/v1/models",   -- public
            docs = "https://opencode.ai/docs/go/",
        },
        a2agent = {
            keys = "https://a2agent.me/",
            api_list = "https://api.a2agent.me/v1/models",   -- public
            docs = "https://docs.a2agent.me",
        },
        -- Images only, no chat provider (isImageOnly)
        replicate = {
            keys = "https://replicate.com/",
        },
    },

    ---------------------------------------------------------------------------
    -- TIER DEFINITIONS
    -- Human-readable descriptions for each tier
    ---------------------------------------------------------------------------

    _tier_info = {
        frontier = {
            description = "Most capable premium models — expensive, explicit opt-in only",
            typical_use = "Hardest analysis where cost is no concern; never auto-selected",
        },
        flagship = {
            description = "Provider's most capable general-purpose model",
            typical_use = "Quality-critical tasks, comprehensive assistance",
        },
        standard = {
            description = "Balanced performance and cost",
            typical_use = "Daily reading assistance, general queries",
        },
        fast = {
            description = "Optimized for speed and lower cost",
            typical_use = "Quick lookups, simple explanations, definitions",
        },
        ultrafast = {
            description = "Smallest/cheapest models for basic tasks",
            typical_use = "Vocabulary, definitions, very basic tasks",
        },
    },
}

-------------------------------------------------------------------------------
-- IMAGE GENERATION MODELS (PR #96 polish)
-- Order matters: first model is the default for each provider. Wire/endpoint
-- facts (URLs, auth headers, request shapes) live in koassistant/images/image_generator.lua.
-- _-prefixed so provider iteration (getAllProviders) skips it.
-------------------------------------------------------------------------------

-- Refreshed 2026-10-14 (docs/image_round_plan.md, rulings R1 + R2): the chat
-- lists' rule, current models then one previous version per line. Left the
-- picker, still served (a saved pick keeps working): gpt-image-1.5,
-- chatgpt-image-latest, gemini-3.1-flash-image (deprecated by Google for
-- gemini-nano-banana-2.1); gpt-image-1 and gpt-image-1-mini go out as their
-- replacement (_image_retired).
ModelLists._image_models = {
    openai = {
        "gpt-image-2.6-flare",     -- default: the 2.6 generation (2026-11-05); 10 s at low quality through the plugin's own builder (2026-11-06)
        "gpt-image-2.6-sunburst",  -- the 2.6 base model: finest detail, slower (25 s)
        "gpt-image-2.5-flare",     -- previous default
        "gpt-image-2.5-sunburst",
        "gpt-image-2",             -- previous flagship; OpenAI shuts it down 2027-02-10 (deprecated 2026-11-10, replacement the 2.6 pair)
        -- gpt-image-1-mini left 2026-11-07 ahead of its shutdown on 2026-12-01; a saved pick moves via _image_retired
    },
    xai = {
        "grok-imagine-image",      -- default: fast (~7 s), $0.02
        "grok-imagine-image-2.0",  -- better pictures, $0.04 at low (15 s, 2026-10-14)
    },
    gemini = {
        "gemini-nano-banana-3",         -- default since 2026-12-08: Nano Banana 3 (GA that day, paid tier), 2.1's price ($0.034 at 1K); 10.5 s at Draft through the plugin's builder
        "gemini-3.1-flash-lite-image",  -- fastest, 1K only; the same $0.034 a picture at 1K, cheaper only on input and thinking
        "gemini-3-pro-image",           -- Nano Banana Pro: finest detail, slower ($0.134)
        "gemini-nano-banana-2.1",       -- previous default (no shutdown date)
    },
    -- OpenRouter's Image API (image round S3, 2026-10-14): one key for
    -- several makers; "More models…" in the settings reaches the rest of its
    -- catalog. Prices per picture from each model's endpoints that day.
    -- 2026-12-08: the newest of each line (the chat lists' rule), then one previous
    -- version per line; Replicate carries the same FLUX generation (B884). Pictures
    -- drawn through the plugin's builder that day: 2.6 Flare, Nano Banana 3, FLUX 3.1
    -- and Recraft v2 (OpenRouter's own cost figures below).
    openrouter = {
        "openai/gpt-image-2.5-flare",         -- default: about $0.005 at Draft (priced per token); kept over 2.6 for its price
        "openai/gpt-image-2.6-flare",         -- the 2.6 generation (OpenAI's own default): $0.023 at Draft, 5.7 s (2026-12-08)
        "google/gemini-nano-banana-3",        -- $0.040 at Draft, 9.3 s (2026-12-08; OpenRouter names it 2.1's successor)
        "black-forest-labs/flux-3-1-image",   -- $0.01125 at Draft (low, 1K; the catalog on 2026-12-21, after the opening price of $0.0075 ended 2026-12-17); ranked above FLUX 3 Image at a quarter of its price
        "black-forest-labs/flux-3-image-klein", -- FLUX 3's small open-weights model: $0.009 at 1K, 6 s (2026-10-16)
        "bytedance-seed/seedream-5-0-flash",  -- $0.018
        "recraft/recraft-v4.1-flash-v2",      -- $0.007, 2.4 s, leans to illustration (Recraft's replacement of v4.1 Flash)
        "google/gemini-nano-banana-2.1",      -- previous Nano Banana
        "black-forest-labs/flux-3-image",     -- previous FLUX ($0.048 at 1K)
    },
}

-- Replicate (an image provider only, not a chat provider): its listed models
-- in koassistant/images/replicate_models.lua, where each carries what Shape
-- and Detail become for it; any other model is typed as owner/name
ModelLists._image_models.replicate = {}
for _idx, m in ipairs(require("koassistant.images.replicate_models")) do
    table.insert(ModelLists._image_models.replicate, m.id)
end

-- Providers whose key draws pictures and nothing else: listed under Settings
-- → Providers & Keys and read from apikeys.lua like the others, but never a
-- chat provider (getAllProviders, the pickers, the setup wizard and the
-- first key's switch of the main provider leave them out)
ModelLists._image_only = { replicate = true }

-- Image models the provider answers with another model: a stored pick goes out
-- as the replacement (ModelLists.resolveImageModel). xAI serves
-- grok-imagine-image-quality (and its alias -pro) with grok-imagine-image-2.0
-- at low quality from 2026-11-02.
ModelLists._image_retired = {
    -- OpenAI shut gpt-image-1 down 2026-10-23 (its deprecations page names the
    -- 2.5 pair as the replacement); gpt-image-1-mini follows 2026-12-01 (mapped 2026-11-07).
    openai = {
        ["gpt-image-1"] = "gpt-image-2.5-flare",
        ["gpt-image-1-mini"] = "gpt-image-2.5-flare",
    },
    xai = {
        ["grok-imagine-image-quality"] = "grok-imagine-image-2.0",
        ["grok-imagine-image-pro"] = "grok-imagine-image-2.0",
    },
    -- Recraft: "Flash V2 replaces the first version, Recraft V4.1 Flash, which is no
    -- longer available" (its docs, 2026-12-08; OpenRouter still served v1 that day).
    openrouter = {
        ["recraft/recraft-v4.1-flash"] = "recraft/recraft-v4.1-flash-v2",
    },
}

-------------------------------------------------------------------------------
-- HELPER FUNCTIONS
-------------------------------------------------------------------------------

-- Get image-generation models for a provider (nil if unsupported)
function ModelLists.getImageModels(provider)
    return ModelLists._image_models[provider]
end

-- Get the default image-generation model for a provider (first in list)
function ModelLists.getDefaultImageModel(provider)
    local list = ModelLists._image_models[provider]
    return list and list[1]
end

-- The image model a stored pick sends: nil, "" or "default" = the list's
-- first; a retired id = its replacement; anything else as stored.
function ModelLists.resolveImageModel(provider, stored)
    if type(stored) ~= "string" or stored == "" or stored == "default" then
        return ModelLists.getDefaultImageModel(provider)
    end
    local retired = ModelLists._image_retired[provider]
    return (retired and retired[stored]) or stored
end

-- The image-only providers (ModelLists._image_only), sorted
function ModelLists.getImageOnlyProviders()
    local out = {}
    for provider in pairs(ModelLists._image_only) do out[#out + 1] = provider end
    table.sort(out)
    return out
end

-- Whether a key's provider only draws pictures (never a chat provider)
function ModelLists.isImageOnly(provider)
    return ModelLists._image_only[provider] == true
end

-- Get sorted list of all provider names
function ModelLists.getAllProviders()
    local providers = {}
    for provider, _ in pairs(ModelLists) do
        -- Skip internal tables (start with _) and functions
        if type(ModelLists[provider]) == "table" and not provider:match("^_") then
            table.insert(providers, provider)
        end
    end
    table.sort(providers)
    return providers
end

--- Community-set membership (docs-based, not covered by the maintainer's keys/
--- pipeline yet — model_management_strategy.md "End-state REVISION 2").
function ModelLists.isCommunity(provider)
    return ModelLists._community[provider] == true
end

--- What kind of provider a built-in one is (_kinds): "maker", "router" or "host".
--- @return string|nil
function ModelLists.providerKind(provider)
    return ModelLists._kinds[provider]
end

--- A built-in provider's name as its brand writes it. A server of the reader's own
--- has its name in the settings: AskGPT:getProviderDisplayName knows both.
--- @return string
function ModelLists.providerName(provider)
    if provider == "openai_codex" then
        local _ = require("koassistant.core.gettext")
        return _("OpenAI Subscription")
    end
    return ModelLists._names[provider] or (provider:gsub("^%l", string.upper))
end

--- Whether nobody has tried this provider's models with the plugin (B892): one
--- known from its documentation alone, or a server the reader added. What its
--- own list states about a model is then the best word there is, and how a
--- setting is sent there is a guess that a refusal may correct.
--- @param provider string|nil
--- @return boolean
function ModelLists.isUntried(provider)
    return type(provider) == "string"
        and (ModelLists.isCommunity(provider) or provider:match("^custom_") ~= nil)
end

-- Check if a provider ID is a built-in provider
-- @param provider_id string - Provider ID to check
-- @return boolean
function ModelLists.isBuiltInProvider(provider_id)
    return ModelLists[provider_id] ~= nil and type(ModelLists[provider_id]) == "table"
end

-- Canonical tier ladder, most capable first. Fallback only ever DESCENDS this
-- list — frontier is reachable solely by asking for it explicitly.
local TIER_ORDER = {"frontier", "flagship", "standard", "fast", "ultrafast"}

-- Map legacy/unknown tier names onto the canonical ladder. The retired
-- "reasoning" tier (persisted quick_preset_tier values predate 2026-07-28)
-- resolves to flagship — deliberately NOT frontier, so no pick silently gets
-- more expensive than what the user chose.
-- @param tier string|nil
-- @return string - canonical tier name
function ModelLists.normalizeTier(tier)
    if tier == "reasoning" then return "flagship" end
    for _idx, t in ipairs(TIER_ORDER) do
        if t == tier then return tier end
    end
    return "standard"
end

-- One tier/provider lookup: user override (custom_models.lua tiers section,
-- item 18b — also how custom providers get tiers) first, curated second.
local function lookupTier(provider, tier)
    local ModelOverrides = require("koassistant.request.model_overrides")
    local override = ModelOverrides.tierOverride(provider, tier)
    if override then return override end
    local tier_map = ModelLists._tiers[tier]
    return tier_map and tier_map[provider] or nil
end

-- Get model for a specific tier and provider (with fallback)
-- @param provider string - Provider name
-- @param tier string - Tier name (frontier/flagship/standard/fast/ultrafast;
--                      legacy "reasoning" reads through to flagship)
-- @param fallback boolean - If true, falls back to next-cheaper tier (default: true)
-- @return string|nil - Model ID or nil
function ModelLists.getModelForTier(provider, tier, fallback)
    if fallback == nil then fallback = true end
    tier = ModelLists.normalizeTier(tier)

    -- Direct lookup
    local model = lookupTier(provider, tier)
    if model then return model end

    -- Fallback toward cheaper tiers
    if fallback then
        local start_idx = 1
        for i, t in ipairs(TIER_ORDER) do
            if t == tier then
                start_idx = i + 1
                break
            end
        end

        for i = start_idx, #TIER_ORDER do
            model = lookupTier(provider, TIER_ORDER[i])
            if model then return model end
        end
    end

    return nil
end

-- Resolve a speed-tier hint to a model (item 18e per-action tiers + the ⚡ Quick
-- preset's "fastest" mode — keep both consumers agreeing). "fastest" walks
-- ultrafast toward slower until the provider has a listed tier — NEVER frontier
-- (opt-in only); a named tier is EXACT (maintainer 2026-08-14): a tier is a
-- class pick, not a direction — "fast" silently degrading to ultrafast is a
-- quality cliff nobody asked for, and "fastest" already exists as the explicit
-- walk. A miss returns nil → callers keep the current model (or the pinned
-- provider's default under a provider pin). Goes through the tier override
-- layer, so custom_models.lua placements work (incl. custom providers).
-- @param provider string
-- @param tier string - "fastest" or a tier name (flagship/standard/fast/ultrafast)
-- @return string|nil model id
function ModelLists.resolveTierModel(provider, tier)
    if not provider or not tier then return nil end
    if tier == "fastest" then
        for _idx, t in ipairs({ "ultrafast", "fast", "standard", "flagship" }) do
            local m = ModelLists.getModelForTier(provider, t, false)
            if m then return m end
        end
        return nil
    end
    -- Strict: only canonical tier names resolve. getModelForTier would
    -- normalizeTier() garbage to "standard" — a silent model switch on a typo'd
    -- or sentinel value ("none") is worse than doing nothing.
    local canonical = false
    for _idx, t in ipairs(TIER_ORDER) do
        if t == tier then
            canonical = true
            break
        end
    end
    if not canonical then return nil end
    return ModelLists.getModelForTier(provider, tier, false)
end

-- Global-aware tier resolution (tier GUI phase 2, docs/tier_gui_plan.md): like
-- resolveTierModel, but each step of the walk consults the GLOBAL tier pin
-- first (ModelOverrides.globalTierPin — a usable pin names provider+model
-- regardless of the active provider), then the active provider's own ladder.
-- Returns provider, model — the provider differs from the input when a pin
-- fired; callers dispatch cross-provider via the model-override rebase (the ⚡
-- session-pick machinery). "fastest" still never touches frontier; named tiers
-- are EXACT like resolveTierModel's (maintainer 2026-08-14 — one step: pin for
-- that tier, else the provider's own placement, else nil; garbage/sentinels
-- resolve to nothing as before).
-- resolveTierModel itself stays ladder-only — it answers "what is THIS
-- provider's tier model", which the tier GUI's default rows depend on.
-- @return string|nil provider, string|nil model
function ModelLists.resolveTierTarget(provider, tier)
    if not provider or not tier then return nil end
    local ModelOverrides = require("koassistant.request.model_overrides")
    local function step(t)
        local pp, pm = ModelOverrides.globalTierPin(t)
        if pp then return pp, pm end
        local m = lookupTier(provider, t)
        if m then return provider, m end
        return nil
    end
    if tier == "fastest" then
        for _idx, t in ipairs({ "ultrafast", "fast", "standard", "flagship" }) do
            local p2, m2 = step(t)
            if p2 then return p2, m2 end
        end
        return nil
    end
    local canonical = false
    for _idx, t in ipairs(TIER_ORDER) do
        if t == tier then
            canonical = true
            break
        end
    end
    if not canonical then return nil end
    return step(tier)
end

-- Get the tier for a given model
-- @param provider string - Provider name
-- @param model_id string - Model ID
-- @return string - Tier name (defaults to "standard")
function ModelLists.getTierForModel(provider, model_id)
    -- Through lookupTier so GUI/custom_models.lua placements label correctly;
    -- TIER_ORDER walk also makes a model placed in two tiers deterministic
    -- (the old pairs() walk over _tiers was undefined-order).
    for _idx, tier_name in ipairs(TIER_ORDER) do
        if lookupTier(provider, tier_name) == model_id then
            return tier_name
        end
    end
    return "standard"
end

--- Is this one of its provider's small models: the one its "fast" or
--- "ultrafast" step names (a placement of the reader's own counts), and no
--- higher step does? A model no step names is never called small.
--- @param provider string
--- @param model_id string
--- @return boolean
function ModelLists.isSmallModel(provider, model_id)
    local tier = ModelLists.getTierForModel(provider, model_id)
    return tier == "fast" or tier == "ultrafast"
end

-- Get tier info (description and typical use)
-- @param tier string - Tier name
-- @return table|nil - {description, typical_use}
function ModelLists.getTierInfo(tier)
    return ModelLists._tier_info[tier]
end

-- Get documentation URLs for a provider
-- @param provider string - Provider name
-- @return table|nil - {api_list, docs, curl, ...}
function ModelLists.getDocs(provider)
    return ModelLists._docs[provider]
end

--- Where a reader makes this provider's API key, as somebody types it into a
--- phone's browser ("console.anthropic.com"); nil for a provider without one
--- (Ollama, the OpenAI Subscription, a custom one). Pure.
--- @param provider string
--- @param features table|nil the settings: Qwen's and Kimi's keys belong to a region
function ModelLists.keyAddress(provider, features)
    local docs = ModelLists._docs[provider]
    if not docs then return nil end
    local region = type(features) == "table" and features[provider .. "_region"]
    local url = region == "china" and docs.keys_china or docs.keys
    return url and (url:gsub("^https?://", ""):gsub("^www%.", ""):gsub("/$", "")) or nil
end

--- The id that replaces a model the provider no longer serves (_retired).
--- @param provider string|nil
--- @param model string|nil
--- @return string|nil replacement id, nil when the model is not retired
function ModelLists.retiredReplacement(provider, model)
    local retired = provider and ModelLists._retired[provider]
    local replacement = retired and model and retired[model]
    return type(replacement) == "string" and replacement or nil
end

--- Decide what to do with a persisted `features.model` when the provider's default may have
--- moved on, or when the id no longer exists (defaults_propagation_plan.md §3, gaps G2/G3).
--- PURE: no settings/UI access, so it is unit-testable and safe to call on every load.
---
--- Decision order:
---   nil/empty model           -> keep    (nil already resolves to the provider default)
---   retired id                -> retired (the provider no longer serves it; even a
---                                         deliberate pick moves, to its replacement)
---   explicit user pick        -> keep    (never clobber a deliberate choice)
---   no current default        -> keep    (custom providers may have none)
---   already the default       -> keep
---   matches a shipped default -> refresh (it was auto-baked by a provider switch)
---   not a known valid id      -> reset   (stale id: would 404; G3 safety net)
---   otherwise                 -> keep    (user picked a non-default model at some point)
---
--- @param opts table {
---   model            string|nil  persisted features.model
---   current_default  string|nil  the provider's default today
---   explicit         boolean|nil user explicitly picked a model for this provider
---   known_models     table|nil   valid ids for this provider (built-ins + user customs)
---   shipped_defaults table|nil   ids ever shipped as this provider's default
---   retired          table|nil   retired id -> replacement (ModelLists._retired[provider])
--- }
--- @return string action  "keep" | "refresh" | "reset" | "retired"
--- @return string|nil new_model  the id to move to (nil when action == "keep")
function ModelLists.resolveModelRefresh(opts)
    opts = opts or {}
    local model = opts.model
    if type(model) ~= "string" or model == "" then return "keep", nil end
    local replacement = type(opts.retired) == "table" and opts.retired[model]
    if type(replacement) == "string" and replacement ~= "" then return "retired", replacement end
    if opts.explicit then return "keep", nil end

    local current_default = opts.current_default
    if type(current_default) ~= "string" or current_default == "" then return "keep", nil end
    if model == current_default then return "keep", nil end

    for _idx, id in ipairs(opts.shipped_defaults or {}) do
        if id == model then return "refresh", current_default end
    end

    -- Unknown ids are only treated as stale when we actually have a list to judge against;
    -- an empty/absent list must never trigger a reset (custom providers, unseeded callers).
    local known = opts.known_models
    if type(known) == "table" and #known > 0 then
        for _idx, id in ipairs(known) do
            if id == model then return "keep", nil end
        end
        return "reset", current_default
    end

    return "keep", nil
end

--- THE one place that puts a provider and its model in use, both together
--- (features.provider, features.model), and says whether the model is the reader's
--- own pick. A picked one is theirs for good; one that was taken for them (a
--- tap on a provider takes its default; what replaces a removed model; a first
--- key's provider) goes along when that default changes (resolveModelRefresh).
--- Saving and passing on is the caller's.
--- @param features table
--- @param provider string
--- @param model string|nil  nil: the provider's default at every request
--- @param picked boolean|nil  true: the reader tapped this model
function ModelLists.putInUse(features, provider, model, picked)
    features.provider, features.model = provider, model
    if picked then
        features.model_explicit = features.model_explicit or {}
        features.model_explicit[provider] = true
    elseif features.model_explicit then
        features.model_explicit[provider] = nil
    end
end

return ModelLists
