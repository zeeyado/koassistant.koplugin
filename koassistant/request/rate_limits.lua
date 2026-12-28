--[[
Per-minute admission limits (2026-09-03, docs/tpm_admission_plan.md).

Some providers (Groq, Cerebras, OpenAI) admit a request only if prompt tokens PLUS the
requested answer budget (max_tokens) fit the plan's tokens-per-minute allowance, and
refuse BEFORE running anything otherwise. Groq's free plan allows 8,000/min on the
gpt-oss models while the plugin's default budget is 32,768, so every request was
refused (docs/max_tokens_tpm_investigation.md).

This module learns the allowance from the providers' own rate-limit response headers
(x-ratelimit-limit-tokens, OpenAI-style) and, as a fallback, from the refusal text
("Limit N, Requested M"), keeps it in memory per provider+model for THIS SESSION only,
and sizes the answer budget to fit. Nothing is persisted: the allowance belongs to the
account's plan, not the model, and changes when the plan changes.

Pure: no KOReader requires, unit-tested in tests/unit/test_rate_limits.lua.
]]

local RateLimits = {}

--- Marker line the forked fetch child writes into the pipe so the parent learns the
--- response headers (the pipe carries only the body otherwise). Same shape as
--- BaseHandler.PROTOCOL_NON_200: "\r\n<marker><fields>\n\n".
RateLimits.PROTOCOL_MARKER = "X-KOA-RATELIMIT:"

--- Response headers worth forwarding (lower-case). The OpenAI-style family is exactly
--- the family sent by the providers that gate on max_tokens (OpenAI, Groq; Cerebras with a
--- "-minute" suffix). Anthropic (anthropic-ratelimit-*) and Gemini (none) use other names
--- and never gate this way; OpenRouter sends only a generic X-RateLimit-Limit on its own
--- errors. Daily buckets (*-tokens-day, and Groq's x-ratelimit-limit-requests = RPD) are
--- deliberately NOT read: only the per-minute allowance decides admission.
RateLimits.HEADER_FIELDS = {
    ["x-ratelimit-limit-tokens"] = "limit_tokens",
    ["x-ratelimit-limit-tokens-per-minute"] = "limit_tokens",
    ["x-ratelimit-limit-tokens-minute"] = "limit_tokens",          -- Cerebras spelling
    ["x-ratelimit-remaining-tokens"] = "remaining_tokens",
    ["x-ratelimit-remaining-tokens-per-minute"] = "remaining_tokens",
    ["x-ratelimit-remaining-tokens-minute"] = "remaining_tokens",
    ["x-ratelimit-reset-tokens"] = "reset_tokens",
    ["x-ratelimit-limit-requests"] = "limit_requests",
    ["x-ratelimit-remaining-requests"] = "remaining_requests",
    -- The provider's own wait, sent with a refusal (Groq, Anthropic, OpenAI and
    -- OpenRouter document it; the ms spellings are OpenAI's and Azure's). Read
    -- by RateLimits.retryAfter, never by the budget arithmetic.
    ["retry-after"] = "retry_after",
    ["retry-after-ms"] = "retry_after_ms",
    ["x-ms-retry-after-ms"] = "retry_after_ms",
}

RateLimits.MARGIN = 256   -- tokens kept free under the allowance (estimate slack)
RateLimits.FLOOR = 512    -- below this an answer is not worth asking for
RateLimits.BYTES_PER_TOKEN = 3  -- conservative across scripts (CJK ~3 bytes/token)

--- Could this number be a real model or plan token count?
--- NOT a provider constant: it is the "a token count that could be a real model
--- or plan number" bound that already lived in the tree, in the self-heal parser
--- (koassistant/request/model_constraints.lua parseMaxTokensError now delegates here, so there is
--- ONE definition). It rejects a digit lifted out of a model name (`llama3` -> 3),
--- a number too small for an allowance worth sizing against, and the 800030000
--- that a duplicated response header welds into one value on the device transport.
--- @param n any
--- @return boolean
function RateLimits.saneTokenCount(n)
    return type(n) == "number" and n >= 1024 and n < 10000000
end

local memo = {}  -- ["provider/model"] = { limit_tokens=, remaining_tokens=, source= }
--- ["provider/model"] = the moment (RateLimits._now() seconds) a provider said a
--- refused request may be retried, from the retry-after header the fetch child
--- forwarded with the refusal. Session-only like the allowance; read by
--- RateLimits.retryAfter, never by the budget arithmetic.
local waits = {}
RateLimits._now = os.time     -- clock seam for tests
RateLimits.MAX_WAIT_S = 86400 -- a "wait" longer than a day is not a wait

local function key(provider, model)
    return tostring(provider or "?") .. "/" .. tostring(model or "?")
end

--- A refusal's retry-after (seconds, or one of the ms spellings) becomes a deadline.
--- An HTTP-date form arrives mangled by the marker's charset and is not a number: ignored.
local function noteWait(k, fields)
    local secs = tonumber(fields.retry_after)
    if not secs then
        local ms = tonumber(fields.retry_after_ms)
        if ms then secs = ms / 1000 end
    end
    if not secs or secs <= 0 or secs > RateLimits.MAX_WAIT_S then return end
    waits[k] = RateLimits._now() + secs
end

--- Pick the forwardable fields out of a headers table (any key case).
--- @param headers table|nil
--- @return table|nil fields (nil when nothing relevant is present)
function RateLimits.fromHeaders(headers)
    if type(headers) ~= "table" then return nil end
    local out, any = {}, false
    for k, v in pairs(headers) do
        local name = RateLimits.HEADER_FIELDS[tostring(k):lower()]
        if name and out[name] == nil then
            out[name] = tostring(v)
            any = true
        end
    end
    return any and out or nil
end

--- fromHeaders with every value reduced to a safe charset: what a fetch child
--- sends its parent through the pipe (the marker line below, and the Test
--- provider probe's fetch through BaseHandler.fetchAsync's keep_headers).
--- @param headers table|nil raw response headers
--- @return table|nil fields
function RateLimits.safeFields(headers)
    local fields = RateLimits.fromHeaders(headers)
    if not fields then return nil end
    for name, v in pairs(fields) do
        fields[name] = (tostring(v):gsub("[^%w%.:%-]", ""))
    end
    return fields
end

--- Child side: one marker line for the pipe. Values are sanitized to a safe charset.
--- @param headers table|nil raw response headers
--- @return string|nil the full line (with the surrounding newlines), nil when empty
function RateLimits.encodeMarker(headers)
    local fields = RateLimits.safeFields(headers)
    if not fields then return nil end
    local names = {}
    for name in pairs(fields) do names[#names + 1] = name end
    table.sort(names)
    local parts = {}
    for _idx, name in ipairs(names) do
        parts[#parts + 1] = name .. "=" .. fields[name]
    end
    return "\r\n" .. RateLimits.PROTOCOL_MARKER .. table.concat(parts, ";") .. "\n\n"
end

--- Parent side: fields out of one marker line (with or without the prefix).
--- @param line string
--- @return table|nil fields
function RateLimits.decodeMarker(line)
    if type(line) ~= "string" then return nil end
    local body = line
    local p = line:find(RateLimits.PROTOCOL_MARKER, 1, true)
    if p then body = line:sub(p + #RateLimits.PROTOCOL_MARKER) end
    body = body:match("^%s*(.-)%s*$") or ""
    if body == "" then return nil end
    local out, any = {}, false
    for pair in body:gmatch("[^;]+") do
        local k, v = pair:match("^([%w_]+)=(.*)$")
        if k and v and v ~= "" then out[k] = v; any = true end
    end
    return any and out or nil
end

--- Position of the next marker LINE in a buffer: the prefix at the very start
--- of the text or right after a newline. The child writes the line as
--- "\r\n<prefix>...\n\n", so the same bytes anywhere else are content (a model
--- quoting the prefix) and must stay untouched.
--- @param text string
--- @param init number|nil search start (default 1)
--- @return number|nil start position
function RateLimits.findMarker(text, init)
    if type(text) ~= "string" then return nil end
    local from = init or 1
    while true do
        local s = text:find(RateLimits.PROTOCOL_MARKER, from, true)
        if not s then return nil end
        if s == 1 or text:sub(s - 1, s - 1) == "\n" then return s end
        from = s + 1
    end
end

--- Non-streaming consumer: pull the marker line out of a whole pipe buffer.
--- @param text string
--- @return table|nil fields, string cleaned text (marker line removed)
function RateLimits.extractMarker(text)
    if type(text) ~= "string" then return nil, text end
    local s = RateLimits.findMarker(text)
    if not s then return nil, text end
    local e = text:find("\n", s, true) or #text
    local line = text:sub(s, e)
    local cleaned = text:sub(1, s - 1) .. text:sub(e + 1)
    return RateLimits.decodeMarker(line), cleaned
end

--- Remember what a provider told us. Only a limit that could be real is worth
--- keeping, and where two sources disagree the more reliable one wins: a header
--- (or the "Test Model" probe) is the provider stating the plan, while a
--- refusal is prose the plugin read numbers out of.
--- @param provider string
--- @param model string|nil
--- @param fields table|nil (fromHeaders/decodeMarker shape)
--- @param source string|nil "header" | "refusal" | "probe"
--- @return boolean recorded
function RateLimits.record(provider, model, fields, source)
    if type(fields) ~= "table" then return false end
    -- The wait rides the same marker as the allowance and is kept whether or
    -- not the allowance is (Anthropic's refusal carries only the wait).
    noteWait(key(provider, model), fields)
    local limit = tonumber(fields.limit_tokens)
    if not limit or limit <= 0 then return false end
    limit = math.floor(limit)
    if not RateLimits.saneTokenCount(limit) then return false end
    source = source or "header"
    local k = key(provider, model)
    local old = memo[k]
    local function stated(src) return src == "header" or src == "probe" end
    if old and stated(old.source) and not stated(source) then
        return false
    end
    local remaining = tonumber(fields.remaining_tokens)
    if remaining and (remaining < 0 or remaining >= 10000000) then remaining = nil end
    memo[k] = {
        limit_tokens = limit,
        remaining_tokens = remaining,
        source = source,
    }
    return true
end

--- @return table|nil { limit_tokens, remaining_tokens, source }
function RateLimits.known(provider, model)
    return memo[key(provider, model)]
end

function RateLimits.forget(provider, model)
    memo[key(provider, model)] = nil
end

--- Test seam.
function RateLimits._reset()
    memo = {}
    waits = {}
end

--- Conservative prompt-size estimate from byte length.
function RateLimits.estimateTokens(chars)
    local n = tonumber(chars) or 0
    if n <= 0 then return 0 end
    return math.ceil(n / RateLimits.BYTES_PER_TOKEN)
end

--- What a limit leaves for the answer beside a text of this many tokens, or nil when that
--- is not worth asking for.
function RateLimits.roomBeside(limit, used)
    local room = limit - used - RateLimits.MARGIN
    -- `not (room >= FLOOR)`, never `room < FLOOR`: every comparison with NaN is
    -- false, so the `<` form would return a NaN cap, and a NaN pinned onto
    -- max_tokens is written by the JSON encoder as a bare `NaN` that costs the
    -- whole request (issue #112 class). saneTokenCount is what keeps a
    -- non-finite allowance out of the memo today; this form does not depend on
    -- it holding, and LuaJIT's tonumber does read "nan"/"inf" out of a header.
    if not (room >= RateLimits.FLOOR) then return nil end  --luacheck: ignore 581
    return math.floor(room)
end

--- What a text and its answer together have to fit in: the plan's allowance a minute,
--- where this session knows it, or the model's window, where a refusal has named it
--- (ModelConstraints.learnedWindow). Two quantities with a store each; the smaller decides.
--- @param window number|nil  the model's window
--- @return number|nil limit, string|nil source  the memo's, or "context" for the window
function RateLimits.tightest(provider, model, window)
    local k = memo[key(provider, model)]
    if window and not (k and k.limit_tokens <= window) then return window, "context" end
    if k then return k.limit_tokens, k.source end
end

--- The largest answer budget the plan and the window admit for a prompt of this size, or
--- nil when neither is known OR the prompt itself leaves no usable room (then the request
--- goes out unchanged and the provider's refusal explains it honestly).
--- @param provider string
--- @param model string|nil
--- @param prompt_chars number byte length of everything we send as text
--- @param prompt_tokens number|nil its size in tokens, where that is known better (a refusal stated
---        it, or an answer that looks things up reckoned it: book_tool_runner.lua)
--- @param window number|nil  as tightest takes it
--- @return number|nil cap
function RateLimits.budgetCap(provider, model, prompt_chars, prompt_tokens, window)
    local limit = RateLimits.tightest(provider, model, window)
    if not limit then return nil end
    return RateLimits.roomBeside(limit, prompt_tokens or RateLimits.estimateTokens(prompt_chars))
end

--- Byte size of everything we send as text: the system prompt plus every message
--- whose content is a string. LIFTED VERBATIM from the closure in
--- koassistant/request/gpt_query.lua's dispatch path, so a pre-send check and the
--- dispatch-time cap work from the same number by construction and cannot drift.
--- A picture that goes with a message counts as the text its tokens would be.
--- @param system_text string|nil config.system.text
--- @param messages table|nil the message history
--- @return number bytes
--- @return number text_bytes  the text alone: what a server that reports how much
---         it read is compared with (a small local model reads a picture in 256
---         tokens, far below the estimate, which is no sign of a cut prompt)
function RateLimits.promptChars(system_text, messages)
    local n = 0
    if type(system_text) == "string" then
        n = n + #system_text
    end
    for _idx = 1, #(messages or {}) do
        local m = messages[_idx]
        if m and type(m.content) == "string" then n = n + #m.content end
    end
    local Pictures = require("koassistant.request.pictures")
    local pictures = 0
    for _idx, record in ipairs(Pictures.ofMessages(messages)) do
        pictures = pictures + Pictures.tokens(record) * RateLimits.BYTES_PER_TOKEN
    end
    return n + pictures, n
end

--- Do the plan this session knows about and the model's window leave no room for an
--- answer? Exactly budgetCap's own condition (the limit minus the prompt estimate minus
--- MARGIN below FLOOR), asked ahead of time: no new threshold, and it can never
--- disagree with the cap because it asks the cap.
--- @param provider string
--- @param model string|nil
--- @param prompt_chars number byte length of everything we send as text
--- @param window number|nil  as tightest takes it
--- @param prompt_tokens number|nil  as budgetCap takes it
--- @return number|nil limit, number estimate, string|nil source
---         (nil = neither is known, or they leave usable room)
function RateLimits.promptExceedsPlan(provider, model, prompt_chars, window, prompt_tokens)
    local limit, source = RateLimits.tightest(provider, model, window)
    if not limit or RateLimits.budgetCap(provider, model, prompt_chars, prompt_tokens, window) then return nil end
    return limit, prompt_tokens or RateLimits.estimateTokens(prompt_chars), source
end

--- Apply the cap to a resolved/pinned budget: only ever shrinks.
--- @return number|nil new value, boolean changed
function RateLimits.applyCap(value, cap)
    if not cap then return value, false end
    if value == nil or value > cap then return cap, true end
    return value, false
end

local PER_MINUTE_SIGNATURES = { "tokens per min", "(tpm)", "tokens-per-minute" }

--- Where the per-minute signature starts in a lowercased error text (earliest
--- of the three spellings), or nil when the text is not about a per-minute
--- token bucket at all.
local function perMinutePos(l)
    local best
    for _idx = 1, #PER_MINUTE_SIGNATURES do
        local p = l:find(PER_MINUTE_SIGNATURES[_idx], 1, true)
        if p and (not best or p < best) then best = p end
    end
    return best
end

--- Does the text name a per-minute TOKEN bucket at all? ONE definition, shared
--- with koassistant/request/model_constraints.lua's size and rate-limit gates, so the three spellings
--- ("tokens per min", "(TPM)", "tokens-per-minute") cannot drift apart.
--- @param err_text string|nil
--- @return boolean
function RateLimits.hasPerMinuteSignature(err_text)
    if type(err_text) ~= "string" or err_text == "" then return false end
    return perMinutePos(err_text:lower()) ~= nil
end

--- Does the text name a day's allowance ("requests per day (RPD)", "tokens per day (TPD)",
--- OpenRouter's "free-models-per-day")? Waiting a minute does not bring that one back, whatever
--- wait is named with it (Google has named 53 seconds). The app's own tip speaks of "per minute
--- as well as per day" under every refusal, so the words before it count.
--- @param err_text string|nil
--- @return boolean
function RateLimits.namesDay(err_text)
    if type(err_text) ~= "string" then return false end
    local l = err_text:lower()
    for _idx, words in ipairs({ "requests per day", "tokens per day", "-per-day" }) do
        if l:find(words, 1, true) then return true end
    end
    return false
end

--- Read "<word> N" out of a text, tolerating the separators providers use
--- ("Limit 8000", "limit: 12,000", "Requested ~12903"). The word must stand on
--- its own, so "delimiter" is not a limit and "caused" is not a used count, and
--- the number must follow the word directly (spaces, a colon, a tilde or an
--- equals sign in between, nothing else), so a model id such as `limit-3b` or
--- a "try again in 20s" further down the sentence never supplies the number.
local function numberAfter(text, word)
    local raw = text:match("%f[%a]" .. word .. "%f[%A][%s:~=]*(%d[%d,]*)")
    if not raw then return nil end
    return tonumber((raw:gsub(",", "")))
end

--- Does the text carry a "Used N" count, for ANY bucket (per minute, per day)?
--- A used count means the bucket is SPENT and refills with time, so a wording
--- that carries one is never a deterministic size error, whatever else it says.
--- @param err_text string|nil
--- @return boolean
function RateLimits.hasUsedCount(err_text)
    if type(err_text) ~= "string" or err_text == "" then return false end
    return numberAfter(err_text:lower(), "used") ~= nil
end

--- Recognize a per-minute refusal and read its numbers. Tolerant on purpose: a
--- per-minute signature plus a limit number and a requested number, in any prose.
--- Groq: "... on tokens per minute (TPM): Limit 8000, Requested 32979, please reduce ..."
--- OpenAI: "... on tokens per min (TPM): Limit 30000, Requested 40000. The input or output tokens must be reduced ..."
--- The numbers are read from the text AFTER the signature only. Every real
--- rate-limit 429 opens "Rate limit reached for model `llama3-70b-8192`", so a
--- search of the whole text for "limit" reads the 3 out of the model name and
--- reports an allowance of 3 tokens a minute.
--- @param err_text string
--- @return table|nil { limit = N, requested = M, used = U or nil }
function RateLimits.parseRefusal(err_text)
    if type(err_text) ~= "string" or err_text == "" then return nil end
    local l = err_text:lower()
    local at = perMinutePos(l)
    if not at then return nil end
    local tail = l:sub(at)
    local limit = numberAfter(tail, "limit")
    local requested = numberAfter(tail, "requested")
    local used = numberAfter(tail, "used")
    if not limit or not requested or limit <= 0 or requested <= 0 then return nil end
    return {
        limit = math.floor(limit),
        requested = math.floor(requested),
        used = used and math.floor(used) or nil,
    }
end

--- Which kind of per-minute refusal is this? Read off the NUMBERS, never off the
--- wording: "Rate limit reached" and "Request too large" both come in either shape.
---   "admission" the request ALONE can never fit: the wording states a limit and
---               a requested size, and requested > limit. No wait admits it, so
---               it is deterministic: resend ONCE at a smaller budget, and the
---               explanation names what was too big. "Limit 7000, Used 0,
---               Requested ~12903" is this kind, whatever its "try again in 50s".
---   "burst"     every other per-minute TOKEN refusal: the allowance is spent
---               for now ("Used N" with a request that would fit an empty
---               bucket), or the wording states no numbers at all (Anthropic's
---               "would exceed ... input tokens per minute", the plugin's own
---               Gemini quota line, Cerebras). The bucket refills with TIME, so
---               a burst is never resent and keeps the wait-and-retry tip. The
---               2026-09-04 re-audit found the old rule ("no Used count means
---               admission") calling every Anthropic and Gemini per-minute 429
---               a deterministic refusal: wrong tip, and the checkpoint chain
---               stopped for good instead of retrying.
---   nil         not a per-minute token refusal (a daily bucket, a
---               requests-per-minute 429, an output cap, ordinary prose).
--- @param err_text string|nil
--- @return string|nil
function RateLimits.refusalKind(err_text)
    if type(err_text) ~= "string" or err_text == "" then return nil end
    local l = err_text:lower()
    local at = perMinutePos(l)
    if not at then return nil end
    local tail = l:sub(at)
    local limit = numberAfter(tail, "limit")
    local requested = numberAfter(tail, "requested")
    if limit and requested and limit > 0 and requested > limit then
        return "admission"
    end
    return "burst"
end

--- Budget for the one resend after a refusal. When we know the budget the refused
--- request carried, the prompt size is exact (requested - sent); otherwise estimate.
--- @param refusal table parseRefusal output
--- @param sent_budget number|nil the max_tokens the refused request carried
--- @param prompt_chars number|nil
--- @return number|nil budget (nil = the prompt alone does not fit; do not resend)
function RateLimits.retryBudget(refusal, sent_budget, prompt_chars)
    if type(refusal) ~= "table" then return nil end
    local used
    if sent_budget and refusal.requested > sent_budget then
        used = refusal.requested - sent_budget
    else
        used = RateLimits.estimateTokens(prompt_chars)
    end
    local room = refusal.limit - used - RateLimits.MARGIN
    if room < RateLimits.FLOOR then return nil end
    return math.floor(room)
end

--- Exact prompt tokens implied by a refusal, when the sent budget is known.
function RateLimits.promptTokensFromRefusal(refusal, sent_budget)
    if type(refusal) ~= "table" or not sent_budget then return nil end
    if refusal.requested > sent_budget then return refusal.requested - sent_budget end
    return nil
end

--------------------------------------------------------------------------------
-- The provider's own wait (borrowed from assistant.koplugin's retry loop, which
-- reads Retry-After, retry-after-ms and Gemini's retryDelay before it counts
-- down; here the number is advice on the attended surfaces and the timer of the
-- unattended checkpoint ladder's one retry).
--------------------------------------------------------------------------------

--- Seconds in a duration the way providers write them: Go durations
--- ("9m38.016s", "5.289s", "1m0s", "500ms"), protobuf durations ("15s",
--- "15.002899939s") and words ("30 seconds", "2 minutes"). A bare number is
--- seconds. Reading stops at the first thing that is not a number with a unit,
--- so the sentence around it never counts ("20 tokens" is not a wait).
--- @param s string
--- @return number|nil seconds
function RateLimits.parseDuration(s)
    if type(s) ~= "string" then return nil end
    local rest = s:lower():gsub("^%s+", "")
    local total, any = 0, false
    while true do
        local num, unit, after = rest:match("^(%d+%.?%d*)%s*(%a*)()")
        local n = num and tonumber(num)
        if not n then break end
        local factor
        if unit == "" then
            factor = (not any) and 1 or nil  -- a bare number only stands alone
        elseif unit == "ms" or unit:find("^millis") then
            factor = 0.001
        elseif unit == "s" or unit:find("^sec") then
            factor = 1
        elseif unit == "m" or unit:find("^min") then
            factor = 60
        elseif unit == "h" or unit:find("^h[ro]") then
            factor = 3600
        end
        if not factor then break end
        total, any = total + n * factor, true
        if unit == "" then break end
        rest = rest:sub(after):gsub("^%s+", "")
    end
    if not any or total <= 0 then return nil end
    return total
end

--- Phrases after which a provider names its wait (lower-case). The plugin's own
--- tips say "wait and try again" and "asks for a wait of about", neither of
--- which is here, so a decorated message never reads the plugin's advice back
--- as a delay.
local WAIT_PHRASES = {
    "try again in ",    -- Groq, OpenAI: "Please try again in 5.289s"
    "retry in ",        -- Gemini: "Please retry in 15.002899939s"; the plugin's
                        -- own quota line: "You can retry in 15s"
    "retry after ",
    'retrydelay":"',    -- Google RetryInfo in a raw body
    "retrydelay: ",
}

--- Seconds the wording itself asks us to wait, or nil when it names none. The
--- earliest phrase in the text wins, so a message that states the delay twice
--- (Gemini's sentence plus the plugin's rendering of the same RetryInfo) reads
--- the provider's own first.
--- @param err_text string|nil
--- @return number|nil seconds
function RateLimits.retryAfterSeconds(err_text)
    if type(err_text) ~= "string" or err_text == "" then return nil end
    local l = err_text:lower()
    local best_pos, best
    for _idx, phrase in ipairs(WAIT_PHRASES) do
        local from = 1
        while true do
            local s, e = l:find(phrase, from, true)
            if not s then break end
            if not best_pos or s < best_pos then
                local secs = RateLimits.parseDuration(l:sub(e + 1, e + 40))
                if secs then best_pos, best = s, secs end
            end
            from = e + 1
        end
    end
    return best
end

--- The wait a provider asked for on THIS failure: the wording's own number
--- first (exact for this refusal), else the retry-after header the fetch child
--- forwarded with it (Anthropic states the delay only there), as long as that
--- moment is still ahead. nil = the provider named none.
--- @param err_text string|nil
--- @param provider string|nil
--- @param model string|nil
--- @return number|nil seconds, string|nil source ("text" | "header")
function RateLimits.retryAfter(err_text, provider, model)
    local named = RateLimits.retryAfterSeconds(err_text)
    if named then return named, "text" end
    local k = key(provider, model)
    local deadline = waits[k]
    if not deadline then return nil end
    local left = deadline - RateLimits._now()
    if left > 0 then return left, "header" end
    waits[k] = nil
    return nil
end

--- OpenRouter's 402 names the answer the remaining credits can pay for ("You
--- requested up to 32000 tokens, but can only afford 1000"): the budget the
--- self-heal may resend at, when it is worth anything.
--- @param err_text string|nil
--- @return number|nil tokens
function RateLimits.parseAffordable(err_text)
    if type(err_text) ~= "string" then return nil end
    local n = err_text:lower():match("can only afford%s+([%d,]+)")
    if not n then return nil end
    return tonumber((n:gsub(",", "")))
end

--- The provider's machine classification appended to its sentence: "message
--- (code)". error.code when it is a string, else error.type, else error.status
--- (Google's RESOURCE_EXHAUSTED). Skipped when the sentence already carries it,
--- when the code is a number (OpenRouter and Gemini put the HTTP status there),
--- or when it does not look like a code. Every consumer of a non-200 body runs
--- its message through this, so the classifiers can key on the code: OpenAI's
--- insufficient_quota shares its sentence word for word with Gemini's ordinary
--- per-minute 429.
--- @param msg string the provider's message
--- @param err table|nil the decoded error object
--- @return string
function RateLimits.withErrorCode(msg, err)
    if type(msg) ~= "string" or msg == "" or type(err) ~= "table" then return msg end
    local code
    for _idx, field in ipairs({ "code", "type", "status" }) do
        local v = err[field]
        if type(v) == "string" and #v <= 64 and v:match("^[%w_%.%-]+$") and not v:match("^%d+$") then
            code = v
            break
        end
    end
    if not code or msg:lower():find(code:lower(), 1, true) then return msg end
    return msg .. " (" .. code .. ")"
end

return RateLimits
