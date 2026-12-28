-- Unit tests: the REAL provider error wordings for "the request was too big"
-- (request-sizing audit, Track C, 2026-09-03).
--
-- Three failure classes bound how big a request may be, and each provider says
-- it differently:
--   output_cap  - max_tokens above the model's own output ceiling
--   context     - prompt, or prompt + max_tokens, above the context window
--   admission   - a per-minute token allowance counted BEFORE the model runs
--   burst       - an ordinary rate-limit 429 (often with a Used/Requested pair)
-- Everything the plugin does about them is decided by pure functions:
--   ModelConstraints.parseMaxTokensError  (self-heal: retry value / learned cap)
--   RateLimits.parseRefusal               (admission resend arithmetic)
--   RateLimits.refusalKind                (burst vs admission: resend or wait)
--   ModelConstraints.isRateLimitError     (persistent dialog vs vanishing toast)
--   ModelConstraints.decorateRequestError (WHICH tip the reader is shown)
--   XrayAuto.classifyStopReason           (the unattended ladder's verdict and
--                                          whether it retries at all)
--   RateLimits.retryAfterSeconds          (the wait the wording itself names)
--   ModelConstraints.isBillingWall        (an account wall: never retried)
--   RateLimits.parseAffordable            (OpenRouter's "can only afford N")
--
-- This file is the CORPUS: one entry per verbatim wording collected from the
-- repo's own fixtures, this repo's issues, and public provider reports. Every
-- entry carries its source. Entries WITHOUT known_miss must parse exactly as
-- `expect` says. Entries WITH known_miss must currently NOT parse that way, so
-- the day a parser learns the wording this file fails and the corpus gets
-- updated deliberately instead of drifting.
--
-- NOTHING here changes the parsers. It records what they do today.
--
-- Run: lua tests/unit/test_error_wordings.lua   (or lua tests/run_tests.lua --unit)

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

-- Load mocks BEFORE any plugin modules
require("mock_koreader")

local TestRunner = { passed = 0, failed = 0 }

function TestRunner.assert(condition, message)
    if condition then
        TestRunner.passed = TestRunner.passed + 1
    else
        TestRunner.failed = TestRunner.failed + 1
        print("  FAIL: " .. message)
    end
end

local ModelConstraints = require("koassistant.request.model_constraints")
local RateLimits = require("koassistant.request.rate_limits")
-- The unattended surface's classifier is the fourth parser over these same
-- wordings (audit B2b); the module is pure (no KOReader deps at file level).
local XrayAuto = require("koassistant.xray.xray_auto")

--------------------------------------------------------------------------------
-- THE CORPUS
--
-- text     = VERBATIM, as the provider sends it (the parsers see the whole body
--            text, so the JSON envelope shape is recorded in `envelope` where a
--            source showed it, but the parsers only ever read the message).
-- source   = where the wording was read (repo path, gh issue, provider doc).
-- expect   = the TRUE class of the wording plus every number it states.
--            kind "output_cap": parseMaxTokensError -> {output_cap, cap=limit}
--            kind "context" with retry_at: parseMaxTokensError ->
--                {context, limit, prompt, retry_at}
--            kind "context" WITHOUT retry_at: parseMaxTokensError -> nil,
--                which is correct: the prompt alone does not fit (or the
--                message states no prompt number), so no resend can help.
--            kind "window": parseMaxTokensError -> {window, limit, prompt}: the
--                answer asked for was too long, and the server did not count the
--                prompt (prompt = its "at least", or absent).
--            kind "admission"/"burst" with limit+requested:
--                parseRefusal -> {limit, requested, used}
--            kind "admission"/"burst" without them: parseRefusal -> nil
--            kind "other": both parsers -> nil
--            rate_limit = what isRateLimitError must return.
-- refusal_kind = what RateLimits.refusalKind must return ("admission", "burst",
--            or absent for nil = not a per-minute token refusal). Asserted on
--            EVERY entry, so a wording elsewhere in the corpus that started
--            classifying would fail here.
-- hint     = WHICH tip the reader gets, one of ModelConstraints.HINT_HEADS'
--            ids or "none" (audit B2: exactly one tip per refusal, and the
--            right one). The entry's text is run through decorateRequestError,
--            the way the query router builds the message, and every other
--            hint's needle must be absent — the double tip (generic rate-limit
--            plus book-text) and the suppressed tip (F12) both fail here.
-- ladder   = { kind, transient } XrayAuto.classifyStopReason must return for
--            the DECORATED string, which is what the unattended checkpoint
--            ladder really receives (audit B2b/F36: the retry decision used to
--            be driven by the plugin's own advice paragraph, and was inverted).
-- retry_after = seconds the WORDING itself names for the wait, what
--            RateLimits.retryAfterSeconds must read (absent = nil: the text
--            names none; a header-only wait like Anthropic's is not text).
--            Asserted on every entry.
-- billing  = true when ModelConstraints.isBillingWall must say so: an account
--            wall (credits, balance, a spending cap). Asserted on EVERY entry,
--            so Gemini's "check your plan and billing details" sentence can
--            never start counting as one.
-- afford   = what RateLimits.parseAffordable must read out of OpenRouter's
--            "can only afford N" (absent = nil). Asserted on every entry.
--------------------------------------------------------------------------------

local CORPUS = {

    ----------------------------------------------------------------------------
    -- Output caps: max_tokens above the model's own output ceiling
    ----------------------------------------------------------------------------
    {
        id = "openai_max_tokens_too_large",
        provider = "openai",
        status = 400,
        source = "tests/unit/test_max_tokens.lua parser fixture; wording reported at "
            .. "community.openai.com/t/batch-api-errors-max-tokens-is-too-large/738029",
        text = "max_tokens is too large: 100000. This model supports at most 16384 completion tokens, "
            .. "whereas you provided 100000.",
        expect = { kind = "output_cap", limit = 16384, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "codex_plan_model",
        provider = "openai_codex",
        status = 400,
        source = "the Codex backend to a free ChatGPT account, sweeps of 2026-08-15 and 2026-10-11 "
            .. "(model_tooling_plan.md, OpenAI Subscription section)",
        text = "HTTP 400: The 'gpt-6.1-sol' model is not supported when using Codex with a ChatGPT account.",
        expect = { kind = "other", rate_limit = false },
        hint = "plan",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "anthropic_output_cap",
        provider = "anthropic",
        status = 400,
        source = "github.com/anthropics/claude-code/issues/11302",
        envelope = '{"type":"error","error":{"type":"invalid_request_error","message":"..."},"request_id":"req_..."}',
        text = "max_tokens: 21333 > 4096, which is the maximum allowed number of output tokens for "
            .. "claude-3-opus-20240229",
        expect = { kind = "output_cap", limit = 4096, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "groq_output_cap",
        provider = "groq",
        status = 400,
        source = "github.com/sst/opencode/issues/1000 (Groq, kimi-k2); same family as issue #89",
        text = "`max_tokens` must be less than or equal to `16384`, the maximum value for `max_tokens` "
            .. "is less than the `context_window` for this model",
        expect = { kind = "output_cap", limit = 16384, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "cohere_output_cap",
        provider = "cohere",
        status = 400,
        source = "live probe 2026-09-29 (v2/chat, command-a-plus-05-2026); every X-Ray on Cohere failed "
            .. "with it (the 65536 pin), unhealed: the parser only knew 'max_tokens'",
        envelope = '{"error_type":"TOO_MANY_TOKENS","id":"...","message":"..."}',
        text = "too many tokens: max tokens must be less than or equal to 64000, the maximum output "
            .. "length for this model - received 65536.",
        expect = { kind = "output_cap", limit = 64000, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "gemini_max_output_range",
        provider = "gemini",
        status = 400,
        source = "discuss.ai.google.dev/t/unable-to-submit-request-because-it-has-a-maxoutputtokens-value-of-828858/101543",
        text = "Unable to submit request because it has a maxOutputTokens value of 828858 but the "
            .. "supported range is from 1 (inclusive) to 65537 (exclusive).",
        -- Range is exclusive at the top, so the real ceiling is 65536.
        expect = { kind = "output_cap", limit = 65536, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "dashscope_max_tokens_range",
        provider = "qwen",
        status = 400,
        -- Verbatim capture from a Qwen model on Alibaba Cloud Model Studio. The
        -- documentation page only shows the template "Range of max_tokens should be [1, xxx]".
        source = "github.com/anomalyco/opencode/issues/40770",
        envelope = '{"error":{"code":"invalid_parameter_error","param":null,"message":"...","type":"invalid_request_error"},"id":"chatcmpl-..."}',
        text = "Range of max_tokens should be [1, 131072]",
        expect = { kind = "output_cap", limit = 131072, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "bedrock_model_limit",
        provider = "bedrock",
        status = 400,
        source = "github.com/aws-samples/sample-per-model-bedrock pull 159 (Llama 4 on Converse, 2026-10-12; "
            .. "8192 itself is accepted)",
        envelope = '{"message":"..."}',
        text = "The maximum tokens you requested exceeds the model limit of 8192. Try again with a maximum "
            .. "tokens value that is lower than 8192.",
        expect = { kind = "output_cap", limit = 8192, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "bedrock_model_maximum",
        provider = "bedrock",
        status = 400,
        source = "the same repository, pulls 168, 202 and 300 (Bedrock's OpenAI-compatible address, and what a "
            .. "model there answers through Converse)",
        text = "'max_completion_tokens' (200000) exceeds model maximum (131072)",
        expect = { kind = "output_cap", limit = 131072, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "tgi_max_new_tokens",
        provider = "tgi",
        status = 422,
        source = "github.com/huggingface/text-generation-inference router/src/validation.rs (MaxNewTokens)",
        text = "`max_new_tokens` must be <= 4096. Given: 16384",
        expect = { kind = "output_cap", limit = 4096, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "fastapi_less_than_or_equal",
        provider = "vllm-family",
        status = 422,
        source = "pydantic's own sentence for a field with an upper bound; the field stands in \"loc\" alone and is "
            .. "put before it (BaseHandler.errorSentence)",
        envelope = '{"detail":[{"type":"less_than_equal","loc":["body","max_tokens"],"msg":"...","input":16384}]}',
        text = "max_tokens: Input should be less than or equal to 8192",
        expect = { kind = "output_cap", limit = 8192, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "scaleway_limited_to",
        provider = "scaleway",
        status = 400,
        source = "github.com/NousResearch/hermes-agent agent/model_metadata.py, read 2026-12-27",
        text = "max_completion_tokens is limited to 16384 for glm-5.2",
        expect = { kind = "output_cap", limit = 16384, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "agnes_exceeds_the_limit",
        provider = "agnes",
        status = 400,
        source = "github.com/NousResearch/hermes-agent issue 150519",
        text = "max_tokens exceeds the limit of 4096",
        expect = { kind = "output_cap", limit = 4096, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "fireworks_must_not_exceed",
        provider = "fireworks",
        status = 400,
        source = "asked for 10000000 tokens on 2026-12-28 (tests/fixtures/blind_answers)",
        envelope = '{"error":{"message":"...","type":"invalid_request_error"}}',
        text = "Validation: Max tokens must not exceed 1048576, got 10000000",
        expect = { kind = "output_cap", limit = 1048576, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "minimax_does_not_support_more",
        provider = "a2agent",
        status = 400,
        source = "MiniMax-M3 through A2Agent, asked for 10000000 tokens on 2026-12-28 (the same folder)",
        envelope = '{"error":{"message":"...","type":"invalid_request_error"}}',
        text = "invalid params, model[MiniMax-M3] does not support max tokens > 524288 (2013)",
        expect = { kind = "output_cap", limit = 524288, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "deepseek_max_tokens_range",
        provider = "deepseek",
        status = 400,
        source = "live probe 2026-09-28 (tests/model_audit.lua --probe, 10,000,000 asked)",
        text = "Invalid max_tokens value, the valid range of max_tokens is [1, 393216]",
        expect = { kind = "output_cap", limit = 393216, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },

    ----------------------------------------------------------------------------
    -- Context overflow, with computable room (a resend can succeed)
    ----------------------------------------------------------------------------
    {
        id = "openai_context_exceeded",
        provider = "openai",
        status = 400,
        source = "community.openai.com/t/strange-error-this-models-maximum-context-length-is-4097-tokens-"
            .. "however-you-requested-4097-tokens/100020",
        envelope = '{"message":"...","type":"invalid_request_error","param":"messages",'
            .. '"code":"context_length_exceeded"}',
        text = "This model's maximum context length is 4097 tokens. However, you requested 4097 tokens "
            .. "(999 in the messages, 3098 in the completion). Please reduce the length of the messages "
            .. "or completion.",
        expect = { kind = "context", limit = 4097, prompt = 999, retry_at = 4097 - 999 - 256,
            rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "vllm_context_room",
        provider = "vllm-family",
        status = 400,
        source = "tests/unit/test_max_tokens.lua fixture; wording from vllm-project/vllm issue 20409",
        text = "This model's maximum context length is 12288 tokens. However, you requested 20480 tokens "
            .. "(8192 in the messages, 12288 in the completion). Please reduce the length of the messages "
            .. "or completion.",
        expect = { kind = "context", limit = 12288, prompt = 8192, retry_at = 12288 - 8192 - 256,
            rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "vllm_context_new_wording",
        provider = "vllm-family",
        status = 400,
        source = "github.com/vllm-project/vllm/issues/42474 (vllm/renderers/params.py _token_len_check)",
        text = "This model's maximum context length is 128000 tokens. However, you requested 65535 output "
            .. "tokens and your prompt contains at least 62466 input tokens, for a total of at least "
            .. "128001 tokens.",
        -- "At least" is no size: vLLM stops counting where the prompt no longer fits, one
        -- token past what the answer leaves (62466 = 128000 + 1 - 65535).
        expect = { kind = "window", limit = 128000, prompt = 62466, rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "vllm_context_counted",
        provider = "vllm-family",
        status = 400,
        source = "the same function of vllm/renderers/params.py, for a prompt it could count",
        text = "This model's maximum context length is 16384 tokens. However, you requested 12000 output "
            .. "tokens and your prompt contains 5000 input tokens, for a total of 17000 tokens. Please "
            .. "reduce the length of the input prompt or the number of requested output tokens.",
        expect = { kind = "context", limit = 16384, prompt = 5000, retry_at = 16384 - 5000 - 256,
            rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "vllm_context_characters",
        provider = "vllm-family",
        status = 400,
        source = "github.com/aws-samples/sample-per-model-bedrock pull 202 (Kimi K2.5 behind Bedrock, 2026-10-14)",
        text = "This model's maximum context length is 262144 tokens. However, you requested 262144 output "
            .. "tokens and your prompt contains 210 characters (more than 0 characters, which is the upper "
            .. "bound for 0 input tokens). Please reduce the length of the input prompt or the number of "
            .. "requested output tokens. (parameter=input_text, value=210)",
        expect = { kind = "window", limit = 262144, rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "vllm_max_model_len",
        provider = "vllm-family",
        status = 400,
        source = "github.com/vllm-project/vllm vllm/renderers/params.py (TokenizeParams), read 2026-12-27; "
            .. "what still fits is trimmed by the server itself since",
        text = "max_tokens=16384 cannot be greater than max_model_len=8192. Please request fewer output tokens.",
        expect = { kind = "window", limit = 8192, rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        -- Its text and its answer together (256,000 and 32,768), and the longest answer is not said
        id = "cohere_max_total_tokens",
        provider = "cohere",
        status = 400,
        source = "Command A Reasoning at Cohere's OpenAI-compatible address, asked for 10000000 tokens on "
            .. "2026-12-28 (tests/fixtures/blind_answers)",
        envelope = '{"error":{"message":"...","param":"max_tokens"}}',
        text = "max_tokens=10000000 cannot be greater than max_model_len=max_total_tokens=288768. Please request "
            .. "fewer output tokens. (parameter=max_tokens, value=10000000)",
        expect = { kind = "window", limit = 288768, rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "vllm_prompt_alone",
        provider = "vllm-family",
        status = 400,
        source = "the same file (_token_len_check), read 2026-12-27",
        text = "This model's maximum context length is 8192 tokens. However, your prompt contains at least 8193 "
            .. "input tokens, which exceeds this limit even without any output tokens. Please reduce the "
            .. "length of the input prompt.",
        expect = { kind = "context", limit = 8192, rate_limit = false },
        hint = "book_text",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "featherless_no_room",
        provider = "featherless",
        status = 400,
        source = "featherless.ai/docs/api-reference-error-codes (an observed response), read 2026-12-27",
        envelope = '{"error":{"message":"...","type":"invalid_request_error","param":"max_tokens",'
            .. '"code":"max_tokens_too_large"}}',
        text = "max_tokens=32768 leaves no room for the prompt in the model's context size of 32768 tokens for "
            .. "'Qwen/Qwen3.8-27B'. Set max_tokens below 32768, leaving room for the prompt.",
        expect = { kind = "window", limit = 32768, rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "sglang_larger_than_window",
        provider = "sglang",
        status = 400,
        source = "github.com/sgl-project/sglang python/sglang/srt/entrypoints/openai/serving_chat.py, read "
            .. "2026-12-27 (the number is the window, and the space is missing there)",
        text = "max_completion_tokens is too large: 16384.This model supports at most 8192 completion tokens.",
        expect = { kind = "window", limit = 8192, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "sglang_context_room",
        provider = "sglang",
        status = 400,
        source = "github.com/sgl-project/sglang python/sglang/srt/managers/tokenizer_manager.py, read 2026-12-27",
        text = "Requested token count exceeds the model's maximum context length. This model's maximum context "
            .. "length is 8192 tokens on this server. You requested a total of 8692 tokens: 500 tokens from the "
            .. "input messages and 8192 tokens for the completion. Please reduce the number of tokens in the input "
            .. "messages or the completion to fit within the limit.",
        expect = { kind = "context", limit = 8192, prompt = 500, retry_at = 8192 - 500 - 256, rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "tgi_total_tokens",
        provider = "tgi",
        status = 422,
        source = "github.com/huggingface/text-generation-inference router/src/validation.rs (MaxTotalTokens)",
        text = "`inputs` tokens + `max_new_tokens` must be <= 4096. Given: 500 `inputs` tokens and 16384 "
            .. "`max_new_tokens`",
        expect = { kind = "context", limit = 4096, prompt = 500, retry_at = 4096 - 500 - 256, rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "openrouter_context_free_model",
        provider = "openrouter",
        status = 400,
        source = "tests/unit/test_max_tokens.lua + tests/tools/tpm_stub_server.py --openrouter (issue #106)",
        text = "This endpoint's maximum context length is 32768 tokens. However, you requested about 33002 "
            .. "tokens (234 of text input, 32768 in the output). Please reduce the length of either one, "
            .. "or use the \"middle-out\" transform to compress your prompt automatically.",
        expect = { kind = "context", limit = 32768, prompt = 234, retry_at = 32768 - 234 - 256,
            rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "openrouter_context_big_model",
        provider = "openrouter",
        status = 400,
        source = "github.com/hotovo/aider-desk/issues/597",
        envelope = '{"error":{"message":"..."}}',
        text = "This endpoint's maximum context length is 1000000 tokens. However, you requested about "
            .. "1012124 tokens (12124 of text input, 1000000 in the output). Please reduce the length of "
            .. "either one, or use the 'middle-out' transform to compress your prompt automatically.",
        expect = { kind = "context", limit = 1000000, prompt = 12124, retry_at = 1000000 - 12124 - 256,
            rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },

    ----------------------------------------------------------------------------
    -- Context overflow where no resend can help (prompt alone over the window,
    -- or the message states no prompt number). nil is the CORRECT answer.
    ----------------------------------------------------------------------------
    {
        id = "vllm_context_prompt_alone_too_big",
        provider = "vllm-family",
        status = 400,
        source = "github.com/vllm-project/vllm/issues/20409",
        text = "This model's maximum context length is 16384 tokens. However, you requested 122946 tokens "
            .. "(112946 in the messages, 10000 in the completion). Please reduce the length of the "
            .. "messages or completion.",
        expect = { kind = "context", limit = 16384, prompt = 112946, rate_limit = false },
        hint = "book_text",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "deepseek_context",
        provider = "deepseek",
        status = 400,
        source = "github.com/zed-industries/zed/issues/57718",
        envelope = '{"error":{"message":"...","type":"invalid_request_error","param":null,'
            .. '"code":"invalid_request_error"}}',
        text = "This model's maximum context length is 1048576 tokens. However, you requested 1787370 "
            .. "tokens (1403370 in the messages, 384000 in the completion). Please reduce the length of "
            .. "the messages or completion.",
        expect = { kind = "context", limit = 1048576, prompt = 1403370, rate_limit = false },
        hint = "book_text",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "lmstudio_keep_tokens",
        provider = "lmstudio",
        status = 400,
        source = "github.com/lmstudio-ai/lmstudio-bug-tracker/issues/237",
        text = "Trying to keep the first 15857 tokens when context the overflows. However, the model is "
            .. "loaded with context length of only 4096 tokens, which is not enough.",
        -- The "context length of only N" alternative reads the window; the
        -- 15857 is not in any prompt-token shape, and it is over the window
        -- anyway, so declining is right.
        expect = { kind = "context", limit = 4096, prompt = 15857, rate_limit = false },
        hint = "book_text",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "anthropic_prompt_too_long",
        provider = "anthropic",
        status = 400,
        source = "github.com/anthropics/claude-code/issues/57296",
        envelope = '{"type":"error","error":{"type":"invalid_request_error","message":"..."},'
            .. '"request_id":"req_..."}',
        text = "prompt is too long: 209375 tokens > 200000 maximum",
        -- 200000 is the model's WINDOW and is not prompt-dependent (the T2
        -- research doc proposed learning it); nothing reads it today.
        expect = { kind = "context", limit = 200000, prompt = 209375, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "xai_prompt_length",
        provider = "xai",
        status = 400,
        source = "github.com/cline/cline/issues/3120 (xAI grok-3)",
        text = "This model's maximum prompt length is 131072 but the request contains 136973 tokens.",
        expect = { kind = "context", limit = 131072, prompt = 136973, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "perplexity_messages_tokens",
        provider = "perplexity",
        status = 400,
        source = "community.make.com/t/400-messages-have-xx-tokens-which-exceeds-the-max-limit-of-xx-tokens/53291",
        text = "[400] Messages have 16865 tokens, which exceeds the max limit of 8192 tokens.",
        expect = { kind = "context", limit = 8192, prompt = 16865, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "cohere_too_many_tokens",
        provider = "cohere",
        status = 400,
        source = "portkey.ai/error-library/input-limit-exceeded-error-10146 (Cohere, input_limit_exceeded_error)",
        text = "Too many tokens: the total number of tokens in the prompt exceeds the limit of 4081. "
            .. "Try using a shorter prompt or enable prompt truncating. "
            .. "See https://docs.cohere.com/reference/generate for more details.",
        expect = { kind = "context", limit = 4081, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "moonshot_token_limit",
        provider = "moonshot",
        status = 400,
        source = "github.com/MoonshotAI/kimi-cli/issues/2011",
        envelope = "{'error': {'message': '...', 'type': 'invalid_request_error'}}",
        text = "Invalid request: Your request exceeded model token limit: 262144 (requested: 269030)",
        expect = { kind = "context", limit = 262144, requested = 269030, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "nvidia_nim_input_length",
        provider = "nvidia",
        status = 400,
        source = "forums.developer.nvidia.com/t/api-input-length-1217-exceeds-maximum-allowed-token-size-512-"
            .. "but-configured-the-api-parameters-to-4096/314917",
        text = "Input length 1217 exceeds maximum allowed token size 512",
        expect = { kind = "context", limit = 512, prompt = 1217, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "openrouter_poolside_input_length",
        provider = "openrouter",
        status = 400,
        source = "github.com/earendil-works/pi/issues/4943 (OpenRouter, poolside backend)",
        text = "Input length 131393 exceeds the maximum allowed input length of 131040 tokens.",
        expect = { kind = "context", limit = 131040, prompt = 131393, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "gemini_input_token_count",
        provider = "gemini",
        status = 400,
        source = "github.com/google-gemini/gemini-cli/issues/12493",
        envelope = '{"error":{"code":400,"message":"...","errors":[{"message":"..."}]}}',
        text = "The input token count (1236488) exceeds the maximum number of tokens allowed (1048576).",
        expect = { kind = "context", limit = 1048576, prompt = 1236488, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "dashscope_input_range",
        provider = "qwen",
        status = 400,
        -- Verbatim capture (a Qwen model on Alibaba Cloud Model Studio, printed by the
        -- qwen-code client as "[API Error: 400 <400> InternalError.Algo.InvalidParameter:
        -- Range of input length should be [1, 1048576]]"). The documentation page only
        -- shows the template "Range of input length should be [1, xxx]".
        source = "github.com/QwenLM/qwen-code/issues/350",
        text = "InternalError.Algo.InvalidParameter: Range of input length should be [1, 1048576]",
        expect = { kind = "context", limit = 1048576, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "together_input_validation",
        provider = "together",
        status = 400,
        source = "github.com/BerriAI/litellm/issues/4934 (Together, TGI dialect)",
        text = "Input validation error: `inputs` tokens + `max_new_tokens` must be <= 4097. "
            .. "Given: 80125 `inputs` tokens and 4096 `max_new_tokens`",
        -- States the window AND the exact prompt, but in TGI's wording: no
        -- pattern reads either. Harmless here (80125 > 4097 anyway), not
        -- harmless on the shape where max_new_tokens is the whole problem.
        expect = { kind = "context", limit = 4097, prompt = 80125, rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "openai_context_legacy_semicolon",
        provider = "openai",
        status = 400,
        source = "community.openai.com/t/annoying-error-if-max-completion-tokens-is-too-high/1111015",
        text = "This model's maximum context length is 4097 tokens, however you requested 5360 tokens "
            .. "(1360 in your prompt; 4000 for the completion). Please reduce your prompt; or completion "
            .. "length.",
        expect = { kind = "context", limit = 4097, prompt = 1360, retry_at = 4097 - 1360 - 256,
            rate_limit = false },
        hint = "context",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "anthropic_input_plus_max_tokens",
        provider = "anthropic",
        status = 400,
        source = "github.com/run-llama/llama_index/issues/18520 (same wording in anthropics/claude-code 476)",
        envelope = "{'type': 'error', 'error': {'type': 'invalid_request_error', 'message': '...'}}",
        text = "input length and max_tokens exceed context limit: 154690 + 64000 > 200000, "
            .. "decrease input length or max_tokens and try again",
        -- Anthropic's OWN "the answer budget broke it" wording: window, prompt
        -- and budget are all stated and a resend at 45054 would succeed.
        expect = { kind = "context", limit = 200000, prompt = 154690, retry_at = 200000 - 154690 - 256,
            rate_limit = false },
        hint = "none",
        ladder = { kind = "too_large", transient = false },
    },

    ----------------------------------------------------------------------------
    -- Wordings that carry no usable numbers at all
    ----------------------------------------------------------------------------
    {
        id = "zai_glm_overflow",
        provider = "zai",
        status = 400,
        source = "github.com/anomalyco/opencode/issues/27629 (Z.AI glm-5 family)",
        text = "tokens in request more than max tokens allowed",
        expect = { kind = "other", rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "minimax_context_window",
        provider = "minimax",
        status = 400,
        source = "github.com/agentscope-ai/QwenPaw/issues/1273 (MiniMax code 2013)",
        text = "invalid params, context window exceeds limit",
        expect = { kind = "other", rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "llamacpp_context",
        provider = "llama.cpp",
        status = 400,
        source = "github.com/continuedev/continue/issues/9797 (llama-server, send_error)",
        text = "the request exceeds the available context size, try increasing it",
        -- (no number in it to answer with: the text is what is too long)
        expect = { kind = "other", rate_limit = false },
        hint = "book_text",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "llamacpp_context_numbers",
        provider = "llama.cpp",
        status = 400,
        source = "llama-server on a Mac, build 13368, 2026-12-27",
        envelope = '{"error":{"code":400,"message":"...","type":"exceed_context_size_error",'
            .. '"n_prompt_tokens":60030,"n_ctx":8192}}',
        text = "request (60030 tokens) exceeds the available context size (8192 tokens), try increasing it",
        -- It counts the text alone, so no shorter answer would make it fit
        expect = { kind = "other", rate_limit = false },
        hint = "book_text",
        ladder = { kind = "too_large", transient = false },
    },

    ----------------------------------------------------------------------------
    -- Per-minute ADMISSION refusals: prompt + requested budget counted before
    -- the model runs (issue #106)
    ----------------------------------------------------------------------------
    {
        id = "groq_413_reddit",
        provider = "groq",
        status = 413,
        source = "docs/max_tokens_tpm_investigation.md + issue #106 (Reddit screenshot, free plan)",
        envelope = '{"error":{"message":"...","type":"tokens","code":"rate_limit_exceeded"}}',
        text = "Request too large for model `openai/gpt-oss-20b` in organization `org_01kx` service tier "
            .. "`on_demand` on tokens per minute (TPM): Limit 8000, Requested 32979, please reduce your "
            .. "message size and try again. Need more tokens? Upgrade to Dev Tier today at "
            .. "https://console.groq.com/settings/billing",
        expect = { kind = "admission", limit = 8000, requested = 32979, rate_limit = true },
        refusal_kind = "admission",
        hint = "admission",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "groq_413_continue",
        provider = "groq",
        status = 413,
        source = "github.com/continuedev/continue/issues/10218",
        text = "413 Request too large for model `llama-3.3-70b-versatile` in organization "
            .. "`org_01kgg5588eftc8k70aes4864eb` service tier `on_demand` on tokens per minute (TPM): "
            .. "Limit 12000, Requested 14137, please reduce your message size and try again.",
        expect = { kind = "admission", limit = 12000, requested = 14137, rate_limit = true },
        refusal_kind = "admission",
        hint = "admission",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "groq_413_eliza",
        provider = "groq",
        status = 413,
        source = "github.com/elizaOS/eliza/issues/4040",
        text = "Request too large for model `llama-3.1-8b-instant` in organization `xxxx` service tier "
            .. "`on_demand` on tokens per minute (TPM): Limit 6000, Requested 6294",
        expect = { kind = "admission", limit = 6000, requested = 6294, rate_limit = true },
        refusal_kind = "admission",
        hint = "admission",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "openai_413_admission",
        provider = "openai",
        status = 429,
        source = "tests/unit/test_rate_limits.lua fixture (OpenAI 'tokens per min' spelling)",
        text = "Request too large for gpt-4o in organization org-abc on tokens per min (TPM): Limit 30000, "
            .. "Requested 40000. The input or output tokens must be reduced in order to run successfully.",
        expect = { kind = "admission", limit = 30000, requested = 40000, rate_limit = true },
        refusal_kind = "admission",
        hint = "admission",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "cerebras_tpm",
        provider = "cerebras",
        status = 429,
        source = "github.com/anomalyco/opencode/issues/7463; mechanism documented at "
            .. "inference-docs.cerebras.ai/support/rate-limits",
        text = "Tokens per minute limit exceeded - too many tokens processed",
        -- Cerebras gates on max_completion_tokens the same way Groq does but
        -- states NO numbers, so only the headers can size the budget (they ride
        -- the refusal's own response, so the next request is capped). Without
        -- numbers nothing proves the request could never fit, so the wording is
        -- graded a burst: the wait tip, and the ladder's one retry. (Re-audit
        -- 2026-09-04: "no Used count = admission" gave every Anthropic and
        -- Gemini per-minute 429 a false plan explanation and stopped the chain.)
        expect = { kind = "burst", rate_limit = true },
        refusal_kind = "burst",
        hint = "burst",
        ladder = { kind = "rate_limited", transient = true },
    },

    ----------------------------------------------------------------------------
    -- Per-minute TOKEN wordings from providers that never count max_tokens at
    -- admission. The signature is there, the numbers are not: a burst.
    ----------------------------------------------------------------------------
    {
        id = "anthropic_429_itpm",
        provider = "anthropic",
        status = 429,
        source = "github.com/cline/cline/issues/879 (verbatim error.message)",
        envelope = '{"type":"error","error":{"type":"rate_limit_error","message":"..."}}',
        text = "This request would exceed your organization's rate limit of 80,000 input tokens per minute. "
            .. "For details, refer to: https://docs.anthropic.com/en/api/rate-limits; see the response headers "
            .. "for current usage. Please reduce the prompt length or the maximum tokens requested, or try "
            .. "again later. You may also contact sales at https://www.anthropic.com/contact-sales to discuss "
            .. "your options for a rate limit increase.",
        -- Anthropic's most common 429. "input tokens per minute" carries the
        -- per-minute signature and nothing after it; the bucket refills with
        -- time, so: wait tip, never resent, the ladder retries once.
        expect = { kind = "burst", rate_limit = true },
        refusal_kind = "burst",
        hint = "burst",
        ladder = { kind = "rate_limited", transient = true },
    },
    {
        id = "gemini_429_input_tpm",
        provider = "gemini",
        status = 429,
        source = "github.com/google-gemini/gemini-cli/issues/8883 (verbatim error.message and QuotaFailure "
            .. "details; the two trailing lines are what ModelConstraints.formatQuotaDetails renders from "
            .. "those details, appended by the handler before the parsers ever see the text)",
        envelope = '{"error":{"code":429,"message":"...","status":"RESOURCE_EXHAUSTED","details":['
            .. '{"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":[{"quotaId":'
            .. '"GenerateContentInputTokensPerModelPerMinute-FreeTier","quotaValue":"125000",'
            .. '"quotaDimensions":{"model":"gemini-2.5-pro"}}]},'
            .. '{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"15s"}]}}',
        text = "You exceeded your current quota, please check your plan and billing details. For more "
            .. "information on this error, head to: https://ai.google.dev/gemini-api/docs/rate-limits.\n"
            .. "* Quota exceeded for metric: generativelanguage.googleapis.com/generate_content_free_tier_input_token_count, limit: 125000\n"
            .. "Please retry in 15.002899939s.\n\n"
            .. "Limit reached: 125000 input tokens per minute (free tier), model gemini-2.5-pro.\n"
            .. "You can retry in 15s.",
        -- The per-minute signature here is the PLUGIN's own rendering of the
        -- quota id. Gemini never counts max_tokens at admission: a burst.
        expect = { kind = "burst", rate_limit = true },
        -- Stated twice (Gemini's own sentence, then the plugin's rendering of
        -- the same RetryInfo): the earliest in the text wins.
        retry_after = 15.002899939,
        refusal_kind = "burst",
        hint = "burst",
        ladder = { kind = "rate_limited", transient = true },
    },

    ----------------------------------------------------------------------------
    -- Ordinary rate-limit bursts (the window is already spent)
    ----------------------------------------------------------------------------
    {
        id = "groq_429_tpm_burst",
        provider = "groq",
        status = 429,
        source = "github.com/danielmiessler/fabric/issues/364",
        envelope = "{'error': {'message': '...', 'type': 'tokens', 'code': 'rate_limit_exceeded'}}",
        text = "Rate limit reached for model `llama3-70b-8192` in organization "
            .. "`org_01hrsvc1b8ey0anvbgha0xckf2` on tokens per minute (TPM): Limit 7000, Used 0, "
            .. "Requested ~12903. Please try again in 50.597142857s.",
        -- The numbers are read after the per-minute signature only. An
        -- unanchored search captured the "3" of "llama3" (the first digits
        -- after the word "limit" in "Rate limit reached...") instead of 7000.
        -- "Used 0" with a request larger than the whole allowance: the bucket
        -- is EMPTY and the request still does not fit, so no wait admits it.
        -- By the numbers this is an admission refusal, whatever the wording's
        -- "try again in 50s" (re-audit 2026-09-04; it used to be filed as a
        -- burst on the Used count alone and was never resent).
        expect = { kind = "admission", limit = 7000, requested = 12903, used = 0, rate_limit = true },
        retry_after = 50.597142857,
        refusal_kind = "admission",
        hint = "admission",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "groq_429_tpm_burst_gemma",
        provider = "groq",
        status = 429,
        source = "github.com/Aider-AI/aider/issues/3265 (Groq via litellm; the organization id is "
            .. "redacted as `...` at the source)",
        envelope = '{"error":{"message":"...","type":"tokens","code":"rate_limit_exceeded"}}',
        text = "Rate limit reached for model `gemma2-9b-it` in organization `...` service tier "
            .. "`on_demand` on tokens per minute (TPM): Limit 15000, Used 11972, Requested 4351. "
            .. "Please try again in 5.289s. Visit https://console.groq.com/docs/rate-limits for more "
            .. "information.",
        -- A second model id, because the digit an unanchored search steals moves
        -- with the name: `llama3` gave 3 above, `gemma2` gives 2 here.
        expect = { kind = "burst", limit = 15000, requested = 4351, used = 11972, rate_limit = true },
        retry_after = 5.289,
        refusal_kind = "burst",
        hint = "burst",
        ladder = { kind = "rate_limited", transient = true },
    },
    -- Groq's per-organization OUTPUT bucket (docs: "some organizations are subject
    -- to separate per-minute limits on input tokens (ITPM) and output tokens
    -- (OTPM)"). Seen live 2026-09-07 on a free key, OTPM 1000 on the qwen preview
    -- ids: "Requested" is Groq's EXPECTED output (max_tokens, or its own estimate
    -- from recent answers: 821 against a 16384 budget), never prompt + budget, so
    -- promptTokensFromRefusal must stay nil here and the resend is limit - margin.
    {
        id = "groq_429_otpm_admission",
        provider = "groq",
        status = 429,
        source = "live probe 2026-09-07 (a reader's free key; organization id redacted)",
        envelope = '{"error":{"message":"...","type":"tokens","code":"rate_limit_exceeded"}}',
        text = "Request too large for model `qwen/qwen3.6-27b` in organization `...` service tier "
            .. "`on_demand` on output tokens per minute (OTPM): Limit 1000, Requested 1024. The "
            .. "request's expected output tokens exceed the enforced limit; reduce max_tokens (or the "
            .. "request's expected output) and try again. Need more tokens? Upgrade to Dev Tier today "
            .. "at https://console.groq.com/settings/billing",
        -- 1024 asked of a 1000 bucket can never fit: admission by the numbers,
        -- resent once at limit - MARGIN (744); the bucket itself is not learned
        -- (1000 sits under saneTokenCount's floor, and a header-stated TPM wins).
        expect = { kind = "admission", limit = 1000, requested = 1024, used = nil, rate_limit = true },
        retry_after = nil,
        refusal_kind = "admission",
        hint = "admission",
        ladder = { kind = "too_large", transient = false },
    },
    {
        id = "groq_429_otpm_burst",
        provider = "groq",
        status = 429,
        source = "live probe 2026-09-07 (a reader's free key; organization id redacted); "
            .. "retry-after: 34 rode as a header too",
        envelope = '{"error":{"message":"...","type":"tokens","code":"rate_limit_exceeded"}}',
        text = "Rate limit reached for model `qwen/qwen3.8-27b` in organization `...` service tier "
            .. "`on_demand` on output tokens per minute (OTPM): Limit 1000, Used 739, Requested 821. "
            .. "Please try again in 33.6s. Need more tokens? Upgrade to Dev Tier today at "
            .. "https://console.groq.com/settings/billing",
        expect = { kind = "burst", limit = 1000, requested = 821, used = 739, rate_limit = true },
        retry_after = 33.6,
        refusal_kind = "burst",
        hint = "burst",
        ladder = { kind = "rate_limited", transient = true },
    },
    {
        id = "openai_429_tpm_burst",
        provider = "openai",
        status = 429,
        source = "github.com/openai/codex/issues/88",
        envelope = '{"type":"tokens","code":"rate_limit_exceeded","param":null,"message":"..."}',
        text = "Rate limit reached for o4-mini in organization org-**** on tokens per min (TPM): "
            .. "Limit 200000, Used 162960, Requested 42288. Please try again in 1.574s. "
            .. "Visit https://platform.openai.com/account/rate-limits to learn more.",
        -- Same anchoring point; the unanchored pattern captured the "4" of
        -- "o4-mini" here.
        expect = { kind = "burst", limit = 200000, requested = 42288, used = 162960, rate_limit = true },
        retry_after = 1.574,
        refusal_kind = "burst",
        hint = "burst",
        ladder = { kind = "rate_limited", transient = true },
    },
    {
        id = "groq_429_tpd_burst",
        provider = "groq",
        status = 429,
        source = "github.com/continuedev/continue/issues/10920",
        text = "Rate limit reached for model `llama-3.3-70b-versatile` in organization "
            .. "`org_01kjh7p9n8f1qs6nz2bz77vy6b` service tier `on_demand` on tokens per day (TPD): "
            .. "Limit 100000, Used 97050, Requested 3619. Please try again in 9m38.016s.",
        -- A DAILY bucket: a per-minute resend must never fire here, and does
        -- not (no per-minute signature in the text). refusal_kind is therefore
        -- absent = nil: not a per-minute refusal at all.
        expect = { kind = "burst", rate_limit = true },
        retry_after = 578.016,  -- "9m38.016s", a Go duration
        hint = "burst",
        ladder = { kind = "rate_limited", transient = true },
    },
    {
        id = "openai_429_rpm_burst",
        provider = "openai",
        status = 429,
        source = "developers.openai.com/cookbook/examples/how_to_handle_rate_limits",
        text = "Rate limit reached for default-codex in organization org-{id} on requests per min. "
            .. "Limit: 20.000000 / min. Current: 24.000000 / min.",
        -- Requests, not tokens: nothing to resize, and refusal_kind is absent =
        -- nil for the same reason (no per-minute TOKEN signature).
        expect = { kind = "burst", rate_limit = true },
        hint = "burst",
        ladder = { kind = "rate_limited", transient = true },
    },

    ----------------------------------------------------------------------------
    -- Account walls (2026-09-05): credits, balance, a spending cap. Neither a
    -- wait nor a smaller request helps, so the reader is pointed at the account
    -- and the unattended ladder stops without its retry (borrowed from
    -- assistant.koplugin, which stops its retry loop on insufficient_quota and
    -- billing errors). Where the sentence is not distinctive the trailing
    -- "(code)" is what RateLimits.withErrorCode appends from the body's own
    -- error.code / type, in every consumer, before the parsers see the text.
    ----------------------------------------------------------------------------
    {
        id = "openai_429_insufficient_quota",
        provider = "openai",
        status = 429,
        source = "community.openai.com/t/error-code-429-you-exceeded-your-current-quota-please-check-your-plan-and-billing-details/649547 "
            .. "(verbatim error.message; type and code insufficient_quota, appended as the trailing code)",
        envelope = '{"error":{"message":"...","type":"insufficient_quota","param":null,"code":"insufficient_quota"}}',
        text = "You exceeded your current quota, please check your plan and billing details. For more information "
            .. "on this error, read the docs: https://platform.openai.com/docs/guides/error-codes/api-errors. "
            .. "(insufficient_quota)",
        -- The SAME sentence Gemini uses for its ordinary per-minute 429, so only
        -- the code can tell them apart. It says "quota", so isRateLimitError is
        -- true and, without the wall check first, the reader was told to wait.
        expect = { kind = "other", rate_limit = true },
        billing = true,
        hint = "billing",
        ladder = { kind = "billing", transient = false },
    },
    {
        id = "anthropic_400_credit_balance",
        provider = "anthropic",
        status = 400,
        source = "github.com/anthropics/claude-code/issues/1491 (verbatim; type invalid_request_error appended as the code)",
        envelope = '{"type":"error","error":{"type":"invalid_request_error","message":"..."}}',
        text = "Your credit balance is too low to access the Anthropic API. Please go to Plans & Billing to upgrade "
            .. "or purchase credits. (invalid_request_error)",
        expect = { kind = "other", rate_limit = false },
        billing = true,
        hint = "billing",
        ladder = { kind = "billing", transient = false },
    },
    {
        id = "anthropic_429_spend_cap",
        provider = "anthropic",
        status = 429,
        source = "platform.claude.com/docs/en/api/rate-limits, section \"Reaching your spend cap\" (verbatim example; "
            .. "type rate_limit_error appended as the code; the docs note this 429 carries NO retry-after header)",
        envelope = '{"type":"error","error":{"type":"rate_limit_error","message":"...","details":{"error_code":"enforced_spend_limit_reached"}}}',
        text = "You have reached your API usage limits: your organization has crossed its monthly API usage threshold, "
            .. "set based on your organization's API tier. You will regain access on 2026-09-01 at 00:00 UTC. "
            .. "(rate_limit_error)",
        -- Wears the rate_limit_error type, so isRateLimitError is true; the
        -- sentence is the wall. No delay is named (a date is not a duration).
        expect = { kind = "other", rate_limit = true },
        billing = true,
        hint = "billing",
        ladder = { kind = "billing", transient = false },
    },
    {
        id = "deepseek_402_insufficient_balance",
        provider = "deepseek",
        status = 402,
        source = "github.com/continuedev/continue/issues/4766 (verbatim body; api-docs.deepseek.com/quick_start/error_codes "
            .. "documents 402 Insufficient Balance); code invalid_request_error appended",
        envelope = '{"error":{"message":"Insufficient Balance","type":"unknown_error","param":null,"code":"invalid_request_error"}}',
        text = "Insufficient Balance (invalid_request_error)",
        expect = { kind = "other", rate_limit = false },
        billing = true,
        hint = "billing",
        ladder = { kind = "billing", transient = false },
    },
    {
        id = "nanogpt_402_insufficient_balance",
        provider = "nanogpt",
        status = 402,
        source = "docs.nano-gpt.com/api-reference/miscellaneous/error-handling, \"Balance Errors (402)\" (the documented "
            .. "body, 2026-12-24: the error is a plain sentence, so there is no code to append)",
        envelope = '{"error":"Insufficient balance","requiredBalance":0.0035,"status":402}',
        text = "Insufficient balance",
        expect = { kind = "other", rate_limit = false },
        billing = true,
        hint = "billing",
        ladder = { kind = "billing", transient = false },
    },
    {
        id = "openrouter_402_afford_0",
        provider = "openrouter",
        status = 402,
        source = "github.com/anomalyco/opencode/issues/12219 (verbatim; openrouter.ai/docs/api-reference/errors documents 402)",
        envelope = '{"error":{"message":"...","code":402}}',
        text = "This request requires more credits, or fewer max_tokens. You requested up to 32000 tokens, but can only "
            .. "afford 0. To increase, visit https://openrouter.ai/settings/keys and create a key with a higher monthly limit",
        -- OpenRouter checks the key's remaining credit against the WHOLE answer
        -- budget before the model runs: the item-27 default of 32,768 fails a
        -- low-credit key on a one-line question. "afford 0" leaves nothing to
        -- resend at; the tip names the account.
        expect = { kind = "other", rate_limit = false },
        billing = true,
        afford = 0,
        hint = "billing",
        ladder = { kind = "billing", transient = false },
    },
    {
        id = "openrouter_402_afford_2",
        provider = "openrouter",
        status = 402,
        source = "community.activepieces.com/t/apicallerror-ai-apicallerror-this-request-requires-more-credits-or-fewer-"
            .. "max-tokens-you-requested-up-to-400-tokens-but-can-only-afford-2-to-increase-visit-https-openrouter-ai-"
            .. "settings-keys-and-create-a-key-with-a-higher-total-limit/11680 (verbatim)",
        envelope = '{"error":{"message":"...","code":402}}',
        text = "This request requires more credits, or fewer max_tokens. You requested up to 400 tokens, but can only "
            .. "afford 2. To increase, visit https://openrouter.ai/settings/keys and create a key with a higher total limit",
        -- Below RateLimits.FLOOR: still nothing worth resending at. A larger
        -- affordable count is resent once at that budget (test_dispatch_sizing).
        expect = { kind = "other", rate_limit = false },
        billing = true,
        afford = 2,
        hint = "billing",
        ladder = { kind = "billing", transient = false },
    },

    ----------------------------------------------------------------------------
    -- A refused key (B614). Z.AI, Qwen, Kimi and Amazon Bedrock have a server
    -- for each region, and the region is a setting: a key made for another
    -- region is refused in these ordinary words for a wrong key, so the tip
    -- names the region the request went to. Read from the servers with a
    -- made-up key; `text` is the line as the plugin words it, status first,
    -- since Kimi's and Z.AI's sentences name no key.
    ----------------------------------------------------------------------------
    {
        id = "qwen_401_key",
        provider = "qwen",
        status = 401,
        source = "dashscope-intl.aliyuncs.com and dashscope-us.aliyuncs.com to a made-up key, 2026-12-22 (the Beijing "
            .. "server the same with its Chinese page); help.aliyun.com/en/model-studio/error-code names a key of another "
            .. "region among the causes",
        envelope = '{"error":{"message":"...","id":"...","type":"invalid_request_error","code":"invalid_api_key"}}',
        text = "HTTP 401: Invalid API-key provided. For details, see: "
            .. "https://www.alibabacloud.com/help/en/model-studio/error-code#apikey-error (invalid_api_key)",
        expect = { kind = "other", rate_limit = false },
        hint = "region",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "kimi_401_key",
        provider = "kimi",
        status = 401,
        source = "api.moonshot.ai and api.moonshot.cn to a made-up key, 2026-12-22; "
            .. "kimi.ai/help/kimi-api/api-troubleshooting names the other platform's key among the causes",
        envelope = '{"error":{"message":"Invalid Authentication","type":"invalid_authentication_error"}}',
        text = "HTTP 401: Invalid Authentication (invalid_authentication_error)",
        expect = { kind = "other", rate_limit = false },
        hint = "region",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "zai_401_key",
        provider = "zai",
        status = 401,
        source = "api.z.ai to a made-up key, 2026-12-22",
        envelope = '{"error":{"code":"401","message":"token expired or incorrect"}}',
        text = "HTTP 401: token expired or incorrect",
        expect = { kind = "other", rate_limit = false },
        hint = "region",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "zai_401_key_china",
        provider = "zai",
        status = 401,
        source = "open.bigmodel.cn to a made-up key, 2026-12-22",
        envelope = '{"error":{"code":"401","message":"令牌已过期或验证不正确"}}',
        text = "HTTP 401: 令牌已过期或验证不正确",
        expect = { kind = "other", rate_limit = false },
        hint = "region",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "bedrock_403_key",
        provider = "bedrock",
        status = 403,
        source = "bedrock-runtime.us-east-1.amazonaws.com to a made-up key, 2026-12-22",
        envelope = '{"Message":"Invalid API Key format: Must start with pre-defined prefix"}',
        text = "HTTP 403: Invalid API Key format: Must start with pre-defined prefix",
        expect = { kind = "other", rate_limit = false },
        hint = "region",
        ladder = { kind = "other", transient = false },
    },
    {
        id = "mistral_401_key",
        provider = "mistral",
        status = 401,
        source = "api.mistral.ai to a made-up key, 2026-12-22: a provider with one server for everybody, so no tip",
        envelope = '{"detail":"Invalid API Key"}',
        text = "HTTP 401: Invalid API Key",
        expect = { kind = "other", rate_limit = false },
        hint = "none",
        ladder = { kind = "other", transient = false },
    },
}

--------------------------------------------------------------------------------
-- Matching: what the three parsers must produce for one entry
--------------------------------------------------------------------------------

--- @return boolean ok, string detail
local function checkEntry(entry)
    local e = entry.expect
    local mt = ModelConstraints.parseMaxTokensError(entry.text)
    local rf = RateLimits.parseRefusal(entry.text)

    if e.kind == "output_cap" then
        if not mt then return false, "parseMaxTokensError returned nil" end
        if mt.kind ~= "output_cap" then return false, "kind is " .. tostring(mt.kind) end
        if mt.cap ~= e.limit then
            return false, "cap is " .. tostring(mt.cap) .. ", expected " .. tostring(e.limit)
        end
        if rf ~= nil then return false, "parseRefusal fired on an output cap" end
        return true, "output_cap " .. tostring(mt.cap)
    end

    if e.kind == "window" then
        if rf ~= nil then return false, "parseRefusal fired on a context overflow" end
        if not mt then return false, "parseMaxTokensError returned nil" end
        if mt.kind ~= "window" or mt.limit ~= e.limit or mt.prompt ~= e.prompt or mt.retry_at then
            return false, string.format("kind %s, limit %s, prompt %s, retry_at %s", tostring(mt.kind),
                tostring(mt.limit), tostring(mt.prompt), tostring(mt.retry_at))
        end
        return true, "window " .. tostring(mt.limit)
    end

    if e.kind == "context" then
        if rf ~= nil then return false, "parseRefusal fired on a context overflow" end
        if e.retry_at == nil then
            if mt ~= nil then
                return false, "expected no retry, got " .. tostring(mt.kind) .. " retry_at=" .. tostring(mt.retry_at)
            end
            return true, "no retry (correct: the prompt alone does not fit)"
        end
        if not mt then return false, "parseMaxTokensError returned nil" end
        if mt.kind ~= "context" then return false, "kind is " .. tostring(mt.kind) end
        if mt.limit ~= e.limit then
            return false, "limit is " .. tostring(mt.limit) .. ", expected " .. tostring(e.limit)
        end
        if mt.prompt ~= e.prompt then
            return false, "prompt is " .. tostring(mt.prompt) .. ", expected " .. tostring(e.prompt)
        end
        if mt.retry_at ~= e.retry_at then
            return false, "retry_at is " .. tostring(mt.retry_at) .. ", expected " .. tostring(e.retry_at)
        end
        return true, "context retry_at " .. tostring(mt.retry_at)
    end

    if e.kind == "admission" or e.kind == "burst" then
        if mt ~= nil then return false, "parseMaxTokensError fired on a rate-limit message" end
        if e.limit == nil and e.requested == nil then
            if rf ~= nil then
                return false, "expected no numbers, got limit=" .. tostring(rf.limit)
                    .. " requested=" .. tostring(rf.requested)
            end
            return true, "no numbers (correct)"
        end
        if not rf then return false, "parseRefusal returned nil" end
        if rf.limit ~= e.limit then
            return false, "limit is " .. tostring(rf.limit) .. ", expected " .. tostring(e.limit)
        end
        if rf.requested ~= e.requested then
            return false, "requested is " .. tostring(rf.requested) .. ", expected " .. tostring(e.requested)
        end
        -- "Used N" is what separates a spent bucket from a request that was too
        -- big to admit, so the corpus asserts it (absent in the expectation
        -- means the wording carries none).
        if rf.used ~= e.used then
            return false, "used is " .. tostring(rf.used) .. ", expected " .. tostring(e.used)
        end
        return true, "limit " .. tostring(rf.limit) .. " requested " .. tostring(rf.requested)
            .. " used " .. tostring(rf.used)
    end

    -- kind "other": nothing may be extracted
    if mt ~= nil then return false, "parseMaxTokensError fired on a numberless message" end
    if rf ~= nil then return false, "parseRefusal fired on a numberless message" end
    return true, "nothing extracted (correct)"
end

--------------------------------------------------------------------------------
-- Run
--------------------------------------------------------------------------------

print("test_error_wordings: real provider wordings for output caps, context overflow and per-minute limits")

local seen_ids = {}
local misses, hits = 0, 0

for _idx, entry in ipairs(CORPUS) do
    -- Corpus hygiene: ids unique, every entry sourced and verbatim.
    TestRunner.assert(entry.id and not seen_ids[entry.id], "corpus id is unique: " .. tostring(entry.id))
    seen_ids[entry.id] = true
    TestRunner.assert(type(entry.source) == "string" and entry.source ~= "",
        entry.id .. ": carries a source")
    TestRunner.assert(type(entry.text) == "string" and #entry.text > 0,
        entry.id .. ": carries the verbatim text")
    TestRunner.assert(type(entry.provider) == "string" and entry.provider ~= "",
        entry.id .. ": names a provider")
    TestRunner.assert(type(entry.status) == "number", entry.id .. ": records an HTTP status")

    -- isRateLimitError decides persistent dialog vs 3-second toast.
    local is_rl = ModelConstraints.isRateLimitError(entry.text)
    TestRunner.assert(is_rl == entry.expect.rate_limit,
        entry.id .. ": isRateLimitError is " .. tostring(is_rl)
            .. ", expected " .. tostring(entry.expect.rate_limit))

    -- refusalKind decides whether a resend can help: a burst waits for the
    -- bucket to refill, an admission refusal can be resized. Every entry is
    -- asserted, so a wording outside the two per-minute sections must classify
    -- as nil (its refusal_kind field is absent).
    local rk = RateLimits.refusalKind(entry.text)
    TestRunner.assert(rk == entry.refusal_kind,
        entry.id .. ": refusalKind is " .. tostring(rk)
            .. ", expected " .. tostring(entry.refusal_kind))

    -- ONE tip per refusal, and the right one (audit B2). The message the reader
    -- sees is the decorated one, so build it the way the query router does and
    -- assert that the expected hint fired, once, and no other did.
    local decorated = ModelConstraints.decorateRequestError(entry.text, entry.provider, nil, nil)
    TestRunner.assert(entry.hint == "none" or ModelConstraints.HINT_HEADS[entry.hint] ~= nil,
        entry.id .. ": names a known hint (" .. tostring(entry.hint) .. ")")
    for head_id, needle in pairs(ModelConstraints.HINT_HEADS) do
        local fired = decorated:find(needle, 1, true) ~= nil
        TestRunner.assert(fired == (head_id == entry.hint),
            entry.id .. ": hint '" .. head_id .. "' fired = " .. tostring(fired)
                .. ", expected hint '" .. tostring(entry.hint) .. "'")
    end
    if entry.hint ~= "none" then
        -- A tip must not be appended twice either (the F12 double-tip shape).
        local needle, count, pos = ModelConstraints.HINT_HEADS[entry.hint], 0, 1
        while true do
            local at = decorated:find(needle, pos, true)
            if not at then break end
            count = count + 1
            pos = at + 1
        end
        TestRunner.assert(count == 1,
            entry.id .. ": the '" .. entry.hint .. "' tip appears " .. count .. " times, expected once")
    end

    -- The unattended ladder grades the SAME decorated string (audit B2b): an
    -- admission refusal or a size 400 must never buy the one 60-second retry.
    local lk, lt = XrayAuto.classifyStopReason(decorated)
    TestRunner.assert(lk == entry.ladder.kind and lt == entry.ladder.transient,
        entry.id .. ": classifyStopReason is " .. tostring(lk) .. "/" .. tostring(lt)
            .. ", expected " .. tostring(entry.ladder.kind) .. "/" .. tostring(entry.ladder.transient))

    -- The wait the wording names (retry_after), the account wall (billing) and
    -- OpenRouter's affordable count (afford): asserted on EVERY entry, absent =
    -- nil, so no wording elsewhere in the corpus can start reading as one.
    local ra = RateLimits.retryAfterSeconds(entry.text)
    local ra_ok = (ra == nil and entry.retry_after == nil)
        or (ra ~= nil and entry.retry_after ~= nil and math.abs(ra - entry.retry_after) < 1e-6)
    TestRunner.assert(ra_ok, entry.id .. ": retryAfterSeconds is " .. tostring(ra)
        .. ", expected " .. tostring(entry.retry_after))
    local bw = ModelConstraints.isBillingWall(entry.text)
    TestRunner.assert(bw == (entry.billing == true), entry.id .. ": isBillingWall is " .. tostring(bw)
        .. ", expected " .. tostring(entry.billing == true))
    local af = RateLimits.parseAffordable(entry.text)
    TestRunner.assert(af == entry.afford, entry.id .. ": parseAffordable is " .. tostring(af)
        .. ", expected " .. tostring(entry.afford))
    -- The named wait reaches the reader exactly when the burst tip fired: as
    -- its closing sentence, and nowhere else (an admission refusal that also
    -- says "try again in 50s" is not told to wait: no wait admits it).
    local wait_said = decorated:find("asks for a wait of about", 1, true) ~= nil
    TestRunner.assert(wait_said == (entry.retry_after ~= nil and entry.hint == "burst"),
        entry.id .. ": the wait sentence fired = " .. tostring(wait_said))

    local ok, detail = checkEntry(entry)
    if entry.known_miss then
        misses = misses + 1
        TestRunner.assert(not ok,
            entry.id .. ": marked known_miss but the parsers now match it -- update the corpus (" .. detail .. ")")
        if not ok then
            print("  KNOWN MISS: " .. entry.id .. " (" .. entry.provider .. ", "
                .. entry.expect.kind .. ") -- " .. detail)
        end
    else
        hits = hits + 1
        TestRunner.assert(ok, entry.id .. ": " .. detail)
    end
end

print(string.format("\n  corpus: %d entries (%d parsed as expected, %d known misses)",
    #CORPUS, hits, misses))

-- The corpus must keep covering every failure class and both wire families,
-- otherwise a future trim could quietly delete the interesting half.
do
    local kinds, providers = {}, {}
    for _idx, entry in ipairs(CORPUS) do
        kinds[entry.expect.kind] = (kinds[entry.expect.kind] or 0) + 1
        providers[entry.provider] = true
    end
    for _idx, k in ipairs({ "output_cap", "context", "window", "admission", "burst", "other" }) do
        TestRunner.assert((kinds[k] or 0) > 0, "corpus still covers the " .. k .. " class")
    end
    for _idx, p in ipairs({ "openai", "anthropic", "gemini", "groq", "openrouter", "vllm-family" }) do
        TestRunner.assert(providers[p], "corpus still covers " .. p)
    end
end

-- The lever sentence names what the failing surface can actually change (F35).
do
    -- The Groq admission wording with the requested size raised so that the
    -- prompt ALONE exceeds the allowance (45000 - 32768 = 12232 > 8000): that is
    -- the branch that names the lever; a budget-was-the-problem refusal says
    -- "wait a minute" instead. (Synthetic on purpose: it drives the sentence
    -- choice, it is not a corpus entry.)
    local refusal = "Request too large for model `openai/gpt-oss-20b` in organization `org_01kx` "
        .. "service tier `on_demand` on tokens per minute (TPM): Limit 8000, Requested 45000, please "
        .. "reduce your message size and try again."
    local function decorated(features)
        return ModelConstraints.decorateRequestError(refusal, "groq", nil, { features = features })
    end
    local cases = {
        { { is_library_context = true }, "Library scanning", "library action names the folder list" },
        { { is_general_context = true }, "Attach button", "general chat names the Attach button" },
        { { _spoiler_live = false }, "whole artifact", "artifact chat is told the artifact is the prompt" },
        { { _xray_chat_active = true }, "new X-Ray chat", "X-Ray chat names a new X-Ray chat" },
        { {}, "smaller scope", "book request keeps the scope wording" },
        { nil, "smaller scope", "no features at all: the book wording" },
    }
    -- TestRunner.assert is a plain function (line 51): a colon call would pass
    -- the runner table as the condition and every assertion here would be
    -- vacuously true (mutation testing 2026-09-04 found exactly that).
    for _idx, c in ipairs(cases) do
        local out = decorated(c[1])
        TestRunner.assert(out:find(c[2], 1, true) ~= nil, "lever: " .. c[3] .. " -- got: " .. out:sub(-160))
    end
    TestRunner.assert(decorated(nil):find("smaller scope", 1, true) ~= nil, "nil config falls back to the book wording")
    TestRunner.assert(decorated({}):find(ModelConstraints.HINT_HEADS.admission, 1, true) ~= nil,
        "the lever rides the admission explanation")
end

-- Decorating an already-decorated message adds nothing (retry surfaces re-report).
do
    for _idx, entry in ipairs(CORPUS) do
        local once = ModelConstraints.decorateRequestError(entry.text, entry.provider, nil, nil)
        local twice = ModelConstraints.decorateRequestError(once, entry.provider, nil, nil)
        TestRunner.assert(twice == once, entry.id .. ": a second decoration changes nothing")
    end
end

print(string.format("\n%d passed, %d failed", TestRunner.passed, TestRunner.failed))
return TestRunner.failed == 0
