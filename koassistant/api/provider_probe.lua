-- Test Model: what is asked of a model, and what its answers say about it.
-- ProviderProbe.start hands out one request after the other and reads the
-- replies; main.lua (testModel) sends them, shows what is being tried and
-- keeps what was found for this exact model (ModelOverrides.recordTested).
-- No window, no network and nothing stored in here.
--
-- Each request is built by the provider's own handler, so the test sends what a
-- real request sends: thinking off in DeepSeek's forced lookups, the Responses
-- endpoint for OpenAI's and xAI's book tools, the renamed token field, forced
-- temperatures, the region host. A test that wrote its own requests reported
-- book tools broken on DeepSeek, whose real requests switch thinking off.
--
-- An answer is judged by what is in it, never by its "200" alone: many servers
-- take a field they do not know and leave it out without a word. A "no" that rests
-- on a model's words takes two answers: a small one misspells a word now and then.
-- docs/model_onboarding_plan.md, 12.3

local BaseHandler = require("koassistant.api.base")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelOverrides = require("koassistant.request.model_overrides")
local json = require("json")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local ProviderProbe = {}

--------------------------------------------------------------------------------
-- What is asked (tests/model_audit.lua asks the same questions)
--------------------------------------------------------------------------------

ProviderProbe.SHORT = "Reply with only: ok"
-- A question worth thinking about: a model that reasons where it sees a need
-- does not for "ok"
ProviderProbe.THINK = "If a book has 300 pages and I read 40 percent and then 25 more pages, what page am I on? Reply with only the number."
-- ...and some see none there either (Claude Sonnet 5.5), yet do on this one
ProviderProbe.HARD = "Find the number of ordered pairs of positive integers (a, b) with a <= b such that 1/a + 1/b = 1/2026. Reply with only the number."

-- One harmless function in the book tools' declaration shape
ProviderProbe.PING = {
    name = "ping",
    description = "Connectivity test. Answers with a word.",
    parameters = { type = "object",
        properties = { ping = { type = "string", description = "Any value." } } },
}
local USE_PING = "Call the ping tool once, with the value 'page'. Then tell me the word it answered with."
-- What the tool answers: an invented word, so that a model which repeats it has read it
local FOUND = "SOLVANE"

-- An invented word and number in black on white (402 x 90): only a model that
-- sees the picture can name either
local PICTURE = "data:image/png;base64,"
    .. "iVBORw0KGgoAAAANSUhEUgAAAZIAAABaAQAAAAC6Ne06AAAAnElEQVR42u3WQQ6FIAwE0Ek4AEfi6j0SBzDpb6lUfowLl+oQ"
    .. "bcD0bcigQu8P0NDQ0DzEFL8EVQFot9LsLnuDLE+8hyYNqpTetDfHNrER1SfIZfTQpLHFldmqjBqbTnM2exA9kfUwlssI8dh0"
    .. "sR6aw8z8ZQrTxJGeXpe9pllMBHE92w5kvjdproxGWM9mw8jo3/fn64b/YjQ0NG80P4rOWnA0KYhcAAAAAElFTkSuQmCC"
local PICTURE_WORD, PICTURE_NUMBER = "MARET", "4739"
local USE_PICTURE = "What is written in this picture? Reply with only that."

-- A level no server has: a refusal names the levels there are
local NO_SUCH_LEVEL = "no-such-level"
-- More than any model writes: a refusal names the limit
local TOO_LONG = 10000000

-- The room of an answer: a bare "ok"; one that only has to show that a level its
-- server named is taken; one that may reason first; one that only has to show
-- whether it reasons (it may be cut); one that is told to reason (a gateway may
-- turn a level into 4,096 tokens of thinking and refuse less)
local PLAIN_TOKENS, LEVEL_TOKENS, ANSWER_TOKENS, REASONING_TOKENS, TOLD_TOKENS = 16, 256, 1024, 512, 6000
-- ...and where nothing but whether it works is asked: its thinking is not seen there, and
-- an answer it left no room for would look like none
local ROOMY_TOKENS = 4096
-- Seconds a request may stay silent: the first shows whether anybody is there,
-- the others may think on a slow machine of the reader's own
local FIRST_WAIT, LATER_WAIT = 60, 120
-- Seconds to wait where a busy server says for how long, and where it does not
local LONGEST_PAUSE, SHORT_PAUSE = 60, 5

--------------------------------------------------------------------------------
-- What an answer says (tests/model_audit.lua reads with the same functions: what our own
-- probing finds out about a model is what the app can find out about it)
--------------------------------------------------------------------------------

--- Whether a body is a stream of events. It shows that the server takes
--- stream = true, not that it sends the words as they are written.
function ProviderProbe.looksLikeSSE(text)
    if type(text) ~= "string" then return false end
    return text:find("^data:") ~= nil or text:find("\ndata:") ~= nil
        or text:find("^event:") ~= nil or text:find("\nevent:") ~= nil
end

-- Up to here a count of reasoning tokens is no reasoning (Kimi counts one with
-- its thinking off)
local A_FEW_TOKENS = 8

--- What in an answer on the chat wire shows that the model reasoned before it
--- wrote, in a few words, or nil: its thinking in one of the fields servers use,
--- a count of it, or, where the server says nothing of either, an answer that
--- cost far more tokens than it has letters. An empty field shows nothing.
--- @param decoded table|nil  the decoded answer to a question that asks for a short one
--- @return string|nil
function ProviderProbe.reasoningEvidence(decoded)
    if type(decoded) ~= "table" then return nil end
    local choice = type(decoded.choices) == "table" and decoded.choices[1]
    local message = type(choice) == "table" and type(choice.message) == "table" and choice.message or {}
    if type(message.reasoning_content) == "string" and message.reasoning_content:find("%S") then
        return "reasoning_content present"
    end
    if type(message.reasoning) == "string" and message.reasoning:find("%S") then
        return "reasoning field present"
    end
    if type(message.reasoning_details) == "table" and #message.reasoning_details > 0 then
        return "reasoning_details present"
    end
    local content = type(message.content) == "string" and message.content or ""
    -- (Mistral's reasoning models answer in parts)
    for _idx, part in ipairs(type(message.content) == "table" and message.content or {}) do
        if type(part) == "table" then
            if type(part.thinking) == "table" and #part.thinking > 0 then return "a thinking part in content" end
            if type(part.text) == "string" then content = content .. part.text end
        end
    end
    local _from, to = content:find("<think>", 1, true)
    if to and content:sub(to + 1):gsub("</think>.*$", ""):find("%S") then
        return "<think> tags in content"
    end
    local usage = type(decoded.usage) == "table" and decoded.usage or {}
    local details = type(usage.completion_tokens_details) == "table" and usage.completion_tokens_details or {}
    if type(details.reasoning_tokens) == "number" then
        return details.reasoning_tokens > A_FEW_TOKENS and "reasoning_tokens=" .. details.reasoning_tokens or nil
    end
    if type(usage.completion_tokens) == "number" and usage.completion_tokens > #content + 60 then
        return string.format("%d tokens for %d visible characters", usage.completion_tokens, #content)
    end
    return nil
end

-- What the parser makes of a whole answer (ProviderProbe.answer's four values)
local function kindOf(parsed, parser)
    local ResponseParser = require("koassistant.api.response_parser")
    local called, success, content = pcall(ResponseParser.parseResponse, ResponseParser, parsed, parser)
    if not called or not success then return "unreadable" end
    if type(content) == "table" and content._tool_calls and type(content.calls) == "table" and #content.calls > 0 then
        return "calls", nil, content, parsed
    end
    if type(content) == "string" and content:match("%S") then
        return "text", (content:gsub("%s+", " ")), nil, parsed
    end
    return "empty", nil, nil, parsed
end

--- What the plugin's own parser makes of a 200 (B484): a host that answers in a
--- shape the parser cannot read is reachable and fails the first real request.
--- @param handler table  the provider's handler
--- @param body string  the response body
--- @param responses boolean  the request went to the Responses endpoint
--- @return string kind  "text" (an answer) | "calls" (it asks for a tool) | "empty"
---   (readable, with no text: the room ran out while it reasoned) | "unreadable"
--- @return string|nil text  the answer, for "text"
--- @return table|nil turn  { calls, raw_assistant_turn }, for "calls"
--- @return table|nil decoded  the body as it was read
function ProviderProbe.answer(handler, body, responses, provider_id)
    local ok, parsed = pcall(json.decode, body)
    if not ok or type(parsed) ~= "table" then return "unreadable" end
    -- The OpenAI and DeepSeek handlers extend BaseHandler and name no parser
    -- key, so the provider id is the last resort (without it the first step
    -- called their correct answers unreadable; sweep 2026-11-06)
    local key = responses and "openai_responses"
        or (handler.getResponseParserKey and handler:getResponseParserKey())
        or handler.provider_name
        or provider_id
    return kindOf(parsed, key)
end

--- The same of an answer that came in pieces: put together as the app does it, where the
--- window that reads them hands a lookup on (StreamTurn).
--- @param body string
--- @return string kind, string|nil text, table|nil turn, table|nil decoded  as answer()'s
--- @return string|nil err  what an event in it says went wrong
function ProviderProbe.streamed(body)
    local pieces, err = require("koassistant.api.stream_turn").read(body)
    local whole, parser = pieces:whole()
    if err or not whole then return "unreadable", nil, nil, nil, err end
    return kindOf(whole, parser)
end

-- The statuses by which a server refuses what a request says. Any other one is
-- about the key, the account or a server that is busy, and says nothing of the model.
local REFUSALS = { [400] = true, [404] = true, [405] = true, [415] = true, [422] = true }

--- Whether a refusal says that the length of the answer has another name here
--- (OpenAI's newer models, under whatever name a server gives them)
function ProviderProbe.wantsMaxCompletionTokens(err)
    local l = err:lower()
    return l:find("max_completion_tokens", 1, true) ~= nil and l:find("max_tokens", 1, true) ~= nil
        and (l:find("unsupported parameter", 1, true) or l:find("not supported", 1, true)
            or l:find("use 'max_completion_tokens'", 1, true)) ~= nil
end

--------------------------------------------------------------------------------
-- A request
--------------------------------------------------------------------------------

-- Where a body keeps its settings: at its top, or in one of these (Gemini, Bedrock, Ollama)
local function settingsOf(body)
    return { body, body.generationConfig or {}, body.inferenceConfig or {}, body.options or {} }
end

--- The request one question sends.
--- @param handler table  the provider's handler (a server of the reader's own: custom_openai)
--- @param base table  the request config after the router's merge (provider, model,
---   api_key, base_url, features)
--- @param ask table  { prompt or messages (none: SHORT), max_tokens (none: PLAIN_TOKENS),
---   stream = true, tools = "AUTO" | "ANY" (ping is offered, or has to be called),
---   reasoning = what to say about it, as resolveReasoning decides it (none: not a word),
---   too_long = true (asks for TOO_LONG tokens), no_temperature = true, token_field = name,
---   thinking_back = true (a turn that asked for the tool goes back with its thinking),
---   uncounted = true (no running count of the thinking is asked for),
---   fresh = true (built as if nothing had been found out about the model yet) }
--- @return table { url, headers, payload, responses (the Responses endpoint), temperature
---   (the one it carries: some models are sent none), forced (the tool has to be called:
---   a model known to refuse that is left to choose), counts (it asks for a running count
---   of the thinking, as a chat asks Claude's newer models for one in a stream) }
function ProviderProbe.request(handler, base, ask)
    local config = {}
    for k, v in pairs(base) do config[k] = v end
    config.api_params = {
        max_tokens = ask.max_tokens or PLAIN_TOKENS,
        temperature = (base.features or {}).default_temperature,  -- as buildUnifiedRequestConfig sets it
    }
    if ask.reasoning then
        ModelConstraints.applyReasoningParams(base.provider, config.api_params, ask.reasoning)
    end
    -- Web search off, as in the tool runner's rounds (buildToolConfig)
    config.enable_web_search = false
    if ask.tools then config.tools = { specs = { ProviderProbe.PING }, mode = ask.tools } end

    local messages = ask.messages or { { role = "user", content = ask.prompt or ProviderProbe.SHORT } }
    local forced
    local function build()
        forced = ask.tools == "ANY" and not ModelConstraints.supportsCapability(
            handler.getConstraintsKey and handler:getConstraintsKey(config) or base.provider,
            base.model, "no_forced_tool_choice")
        return handler:buildRequestBody(messages, config, ask.stream)
    end
    local built = ask.fresh and ModelOverrides.withoutFound(base.provider, base.model, build) or build()
    local body = built.body
    local headers = {}
    for k, v in pairs(built.headers or {}) do headers[k] = v end
    local temperature
    for _idx, settings in ipairs(settingsOf(body)) do
        if ask.no_temperature then settings.temperature = nil end
        temperature = temperature or settings.temperature
    end
    if ask.token_field and body.max_tokens then
        body[ask.token_field] = body.max_tokens
        body.max_tokens = nil
    end
    if ask.too_long then
        body[body.max_completion_tokens and "max_completion_tokens" or "max_tokens"] = TOO_LONG
    end
    if ask.thinking_back then
        for _idx, sent in ipairs(body.messages or {}) do
            for _k, kept in ipairs(messages) do
                if sent.tool_calls and sent.tool_calls == kept.tool_calls then sent.reasoning_content = kept.reasoning_content end
            end
        end
    end
    local url = built.url
    if ask.stream then
        -- (Gemini's stream has an address of its own)
        if built.stream_url then url = built.stream_url else body.stream = true end
        headers["Accept"] = "text/event-stream"
    end
    if ask.uncounted then headers["anthropic-beta"] = nil end
    local payload = BaseHandler.encodeBody(body)
    headers["Content-Length"] = tostring(#payload)
    return { url = url, headers = headers, payload = payload, responses = built.parser == "openai_responses",
        temperature = temperature, forced = forced,
        counts = headers["anthropic-beta"] == ModelConstraints.THINKING_COUNT_BETA }
end

--------------------------------------------------------------------------------
-- A run
--------------------------------------------------------------------------------

-- The server's own explanation of a refusal, when the body carries one: a bare
-- "HTTP 400" names nothing to act on
local function serverSays(body)
    local ok, parsed = pcall(json.decode, body)
    local sentence = ok and BaseHandler.errorSentence(parsed)
    return sentence and require("koassistant.request.scope_resolver").utf8Head(sentence, 200) or nil
end

-- Whether nothing at all came in the time a request has: a server that is busy, or none
-- (BaseHandler.cannotReach's sentence; one that broke off halfway is lostConnection's)
local function silent(answer)
    return not answer.code and tostring(answer.body):find(": .*timed? ?out$") ~= nil
end

local function failure(answer)
    if answer.ok then  -- (a gateway may say in a 200 what went wrong)
        return answer.err and require("koassistant.request.scope_resolver").utf8Head(answer.err, 200)
            or serverSays(answer.body) or _("the answer is in a shape KOAssistant cannot read")
    end
    if silent(answer) then
        return T(_("no answer within %1 seconds; it is busy, or cannot be reached"), answer.sent.timeout)
    end
    if not answer.code then return T(_("network error: %1"), tostring(answer.body)) end
    local detail = serverSays(answer.body)
    if detail then return T(_("HTTP %1 - %2"), answer.code, detail) end
    return "HTTP " .. answer.code
end

-- The start of an answer, for the report: whole words, and a mark where it goes on
local function startOf(text)
    local head = require("koassistant.request.scope_resolver").utf8Head(text, 40)
    if #head == #text then return head end
    return (head:match("^(.*%S)%s+%S*$") or head) .. "…"
end

local function grouped(n)
    local text = string.format("%d", n)
    local head = #text % 3
    return (text:sub(1, head) .. text:sub(head + 1):gsub("(%d%d%d)", ",%1")):gsub("^,", "")
end

-- One line of the report: ok = true, false or nil (it could not be told), the part's label and
-- what was found. `mark` = "odd" (it answers, but not as asked), "key" (the key was refused),
-- "listed" (the provider's list says it, so nothing was asked) or "fault" (a fault of our own):
-- what a page of the results needs to know
local function say(run, ok, detail, mark)
    local line = { id = run.stage.id, label = run.stage.label, ok = ok, detail = detail }
    if mark then line[mark] = true end
    run.results[#run.results + 1] = line
end

-- A question whose answer says nothing of the model: the server was busy, the
-- connection broke
local function sayUntold(run, answer)
    say(run, nil, T(_("could not be tested: %1"), failure(answer)))
end

-- Sends one question (main.lua does, while this waits) and reads the reply. A
-- server that is busy is asked once more after the pause it names.
-- @return table  { code, body, ok (a 200), refused, err ("HTTP 400: ...", or what a stream says
--   went wrong), sent (the request), kind, text, turn (ProviderProbe.answer), decoded }
local function put(run, ask)
    ask.no_temperature, ask.token_field, ask.fresh = run.no_temperature, run.token_field, not run.tried
    ask.uncounted = run.uncounted
    local answer, pause
    for try = 1, 2 do
        local request = ProviderProbe.request(run.handler, run.base, ask)
        request.stage, request.stages, request.label = run.stage.index, #run.stages, run.stage.label
        request.timeout = run.answered and LATER_WAIT or FIRST_WAIT
        request.pause = pause
        local reply = coroutine.yield(request)
        if reply.fault then error(reply.fault, 0) end
        answer = { code = tonumber(reply.code), body = reply.body or "", sent = request }
        if answer.code == 200 then
            answer.ok = true
            if ask.stream then
                answer.kind, answer.text, answer.turn, answer.decoded, answer.err = ProviderProbe.streamed(answer.body)
            else
                answer.kind, answer.text, answer.turn, answer.decoded =
                    ProviderProbe.answer(run.handler, answer.body, request.responses, run.provider)
            end
            return answer
        end
        answer.err = answer.code and BaseHandler.formatNon200(answer.code, answer.body) or tostring(answer.body)
        answer.refused = REFUSALS[answer.code or 0] == true
        if try == 2 or not (answer.code == 429 or answer.code == 503)
                or ModelConstraints.isBillingWall(answer.err) then
            return answer
        end
        pause = math.ceil(require("koassistant.request.rate_limits").retryAfter(answer.err, run.provider, run.model)
            or SHORT_PAUSE)
        if pause > LONGEST_PAUSE then return answer end
    end
    return answer
end

-- Whether an answer refuses the setting it was sent, and not the length that
-- went with it (OpenAI: "because max_tokens or model output limit was reached")
local function refusesSetting(answer)
    return answer.refused and not ModelConstraints.parseMaxTokensError(answer.err)
        and not answer.err:lower():find("output limit", 1, true)
end

-- What a run says about reasoning, as the resolver would decide it: on (with a
-- level) or off, in one of the ways a server may understand (ModelConstraints.reasoningWays)
local function told(on, way, level, by_itself)
    return { mode = on and "on" or "off", axis = "effort", effort = on and level or nil,
        off_option = way == "effort" and "none" or nil,
        profile = { wire = way or nil, default_state = by_itself and "on" or "off" } }
end

local STAGES = {}

-- Whether the model answers at all, in a shape that can be read, with a
-- temperature and with the length of the answer under its usual name. The rest
-- would only repeat a failure here, so it ends the test.
STAGES.answers = { label = _("Answers"), run = function(run)
    local question = { prompt = ProviderProbe.THINK, max_tokens = run.room }
    local answer = put(run, question)
    for _try = 1, 2 do
        if run.tried or not answer.refused then break end
        local refusal = ModelConstraints.parseSettingRefusal(answer.err, { provider = run.provider, model = run.model })
        if refusal and refusal.setting == "temperature" and not run.no_temperature then
            run.no_temperature = true
        elseif not run.token_field and ProviderProbe.wantsMaxCompletionTokens(answer.err) then
            run.token_field = "max_completion_tokens"
        else
            break
        end
        answer = put(run, question)
    end
    run.first = answer
    if answer.ok and answer.kind ~= "unreadable" then
        run.answered = true
        -- (a model that is sent none says nothing about it: Claude's newer ones)
        if run.no_temperature or answer.sent.temperature then run.found.temperature = not run.no_temperature end
        run.found.token_field = run.token_field
        local detail, mark
        if answer.kind == "text" then
            detail = "\"" .. startOf(answer.text) .. "\""
        elseif ProviderProbe.reasoningEvidence(answer.decoded) then
            detail, mark = _("it reasons first, and this short test left no room for the answer"), "odd"
        else
            detail, mark = _("answered without a word"), "odd"
        end
        if run.no_temperature then detail = T(_("%1 (no temperature is sent to it)"), detail) end
        return say(run, true, detail, mark)
    end
    if answer.ok then
        return say(run, false,
            _("HTTP 200, but the answer is in a shape KOAssistant cannot read; a real request would fail"))
    end
    if answer.code == 401 or answer.code == 403 then
        local region = ModelConstraints.regionTip(run.provider, run.base)
        return say(run, false, T(_("auth failed (HTTP %1) - check the API key"), answer.code)
            .. (region and "\n" .. region or ""), "key")
    end
    -- The server's own explanation where it gives one: NVIDIA retires models with
    -- a 410 whose body names the end-of-life date, which "check base URL" would hide
    -- (nothing came: whether it works could not be told)
    if silent(answer) then return say(run, nil, failure(answer)) end
    if not answer.code or serverSays(answer.body) then return say(run, false, failure(answer)) end
    say(run, false, T(_("HTTP %1 - check base URL and model id"), answer.code))
end }

STAGES.streaming = { label = _("Streaming"), run = function(run)
    local answer = put(run, { stream = true })
    if answer.ok then
        if answer.err then return sayUntold(run, answer) end
        run.streams = ProviderProbe.looksLikeSSE(answer.body)
        if run.streams then return say(run, true) end
        return say(run, false, _("the answer came in one piece; if answers fail, turn off Enable Streaming"))
    end
    if answer.refused then return say(run, false, failure(answer)) end
    sayUntold(run, answer)
end }

-- What can be read of a lookup in an answer: 0 = none, 1 = that there is one, 2 = with what goes
-- along with it (in a stream that comes in pieces of its own, and may be lost by itself)
local function lookupIn(answer)
    local call = answer.turn and answer.turn.calls[1]
    return call and (next(call.args) and 2 or 1) or 0
end

-- Text Search: the model asks for a tool by itself, asks for it when it has to,
-- and uses what the tool found
STAGES.search = { label = _("Text Search"), run = function(run)
    local messages = { { role = "user", content = USE_PING } }
    local reasoning  -- what these requests say about it: not a word, or off
    -- Where the search is a part of the answer the app asks in a stream and reads the lookup
    -- out of its pieces; a lookup the model has to make it asks for whole
    local in_stream = run.streams and ModelOverrides.withoutFound(run.provider, run.model, function()
        return ModelConstraints.canLookUpWhileAnswering(run.provider, run.model, false)
    end)
    local function offer(mode, thinking_back)
        return put(run, { messages = messages, max_tokens = run.room, tools = mode, reasoning = reasoning,
            thinking_back = thinking_back, stream = in_stream and mode == "AUTO" or nil })
    end
    -- The first question, asked as the app asks it. A stream with no lookup in it is held against
    -- the same question in one piece (did the model make none?), and is asked once more before
    -- it is blamed
    local function first()
        local free = offer("AUTO")
        if free.refused and free.sent.counts then
            -- (refused for the count it asks for, a chat goes on without)
            local refusal = ModelConstraints.parseSettingRefusal(free.err,
                { provider = run.provider, model = run.model, thinking_count = true })
            if refusal and refusal.kind == "thinking_count" then
                run.uncounted = true
                free = offer("AUTO")
            end
        end
        if not in_stream or not (free.ok or free.refused) then return free end
        local seen = lookupIn(free)
        if seen < 2 then
            in_stream = false
            local whole = offer("AUTO")
            if lookupIn(whole) > seen then
                in_stream = not free.refused
                local again = in_stream and offer("AUTO") or free
                in_stream = lookupIn(again) >= lookupIn(whole)
                if not in_stream then
                    if again.ok or again.refused then run.found.tools_streamed = false end
                    return whole
                end
                free = again
            elseif seen == 0 then
                return whole
            end
            in_stream = true
        end
        run.found.tools_streamed = true
        return free
    end
    local free = first()
    if free.refused and run.reasoning_off then
        -- OpenAI's newer models take tools at their chat address only while they
        -- do not reason; the app then looks things up before the answer
        reasoning = run.reasoning_off
        local quiet = offer("AUTO")
        if quiet.ok then free = quiet else reasoning = nil end
    end
    if not free.ok then
        if not free.refused then return sayUntold(run, free) end
        run.found.tools = false
        return say(run, false, failure(free))
    end
    local made = offer("ANY")
    if made.sent.forced and (made.ok or made.refused) then run.found.forced_tool = made.kind == "calls" end
    local turn = free.turn or made.turn
    if not turn then
        run.found.tools = false
        return say(run, false, _("it was told to use a tool and did not"))
    end
    local executed = {}
    for _idx, call in ipairs(turn.calls) do
        executed[#executed + 1] = { call = call, result = { ok = true, word = FOUND } }
    end
    require("koassistant.api.tool_wire").appendToolTurn(run.provider, messages, turn.raw_assistant_turn, executed)
    local answer = offer("AUTO")
    -- Some servers want the thinking back that the turn came with (Kimi's, DeepSeek's in its
    -- documents); the others might not know the field
    local thought = messages[2] and messages[2].reasoning_content
    if type(thought) == "string" and thought ~= "" then
        run.found.thinking_back = false
        if answer.refused then
            local again = offer("AUTO", true)
            if again.ok then answer, run.found.thinking_back = again, true end
        end
    end
    if answer.refused then
        run.found.tools = false
        return say(run, false, failure(answer))
    end
    if not answer.ok or answer.kind == "unreadable" then return sayUntold(run, answer) end
    local function usesIt(said) return said.kind == "text" and said.text:upper():find(FOUND, 1, true) ~= nil end
    if answer.kind == "text" and not usesIt(answer) and not usesIt(offer("AUTO", run.found.thinking_back)) then
        run.found.tools = false
        return say(run, false, _("it asks for a tool, but does not use what the tool found"))
    end
    run.found.tools = true
    run.found.tools_end_thinking = reasoning ~= nil
    if run.tried and run.found.tools_streamed == false then
        -- (its settings stay, so the app goes on asking in a stream)
        return say(run, false, _("KOAssistant cannot read its lookups in a stream; if answers fail, turn off Enable Streaming"))
    end
    say(run, true, reasoning and _("it looks things up without reasoning")
        or run.found.tools_streamed == false and _("it looks things up before the answer") or nil)
end }

local function isOneOf(list, wanted)
    for _idx, name in ipairs(list) do
        if name == wanted then return true end
    end
    return false
end

-- The levels a server names, without the ones the provider's list does not state
-- for this very model where it states any: a server may take more names than the
-- model has levels (DeepSeek), or know them for its other models
local function thisModels(named, stated)
    local both = {}
    for _idx, level in ipairs(stated and named or {}) do
        if isOneOf(stated, level) then both[#both + 1] = level end
    end
    return #both > 0 and both or named
end

-- The levels of reasoning, as the server's refusals name them. A level that does
-- not exist is refused with a list; it may be every level the server's format has
-- (Groq, Mistral), so the highest and the lowest of it are asked for too, and a
-- list that comes back then is this model's own. A refusal that names none (Cohere,
-- Fireworks), or in words nobody has read yet, still shows that the level is checked:
-- then each one is asked for.
-- @param stated table|nil  the levels the provider's list states for the model
-- @return table|nil levels  (nil: not told, or `stated` has them)
-- @return string|nil how  "none": it takes no such setting; "untold": no answer came to tell
local function levelsOf(run, way, stated)
    -- "taken", "none" (no such setting), "refused" and the levels it names
    -- instead, or nil where the answer does not tell
    local function try(level, room)
        local answer = put(run, { max_tokens = room, reasoning = told(true, way, level, true) })
        if answer.ok then return "taken" end
        -- (one that is refused for the length alone is known: its thinking wants more room)
        if not refusesSetting(answer) then return answer.refused and "taken" or nil end
        local refusal = ModelConstraints.parseSettingRefusal(answer.err,
            { provider = run.provider, model = run.model, reasoning = "on", effort = level })
        if refusal and refusal.setting == "reasoning_param" then return "none" end
        local named = ModelConstraints.levelsIn(answer.err)
        return "refused", named and not isOneOf(named, level) and thisModels(named, stated) or nil
    end
    local said, levels = try(NO_SUCH_LEVEL)
    if said ~= "refused" then return nil, said == "none" and "none" or not said and "untold" or nil end
    if not levels then
        said, levels = try("high", TOLD_TOKENS)
        if said ~= "taken" then return levels, not levels and (said and "none" or "untold") or nil end
        if stated then return nil end
        -- (one that takes high alone reasons at one level: nothing above it is asked for. Low
        -- and medium stay where that could not be told; the two above high count when taken)
        local taken = { "high" }
        for _idx, level in ipairs({ "low", "medium", "xhigh", "max" }) do
            local above = level == "xhigh" or level == "max"
            if above and #taken == 1 then break end
            said, levels = try(level, TOLD_TOKENS)
            if levels then return levels end
            if said == "taken" or not said and not above then taken[#taken + 1] = level end
        end
        return (require("koassistant.request.model_facts").sortEfforts(taken))
    end
    local tries, asked = 0, nil
    for _idx, highest in ipairs({ true, false }) do
        while #levels > 0 and tries < 4 do
            local place = highest and #levels or 1
            if levels[place] == asked then break end
            asked, tries = levels[place], tries + 1
            local answer, own = try(asked, LEVEL_TOKENS)
            if answer == "none" then return nil, "none" end
            if own then return own end
            if answer ~= "refused" then break end
            table.remove(levels, place)
        end
    end
    if #levels == 0 then return nil, "none" end
    return levels
end

-- Reasoning: whether the model does it by itself, how it is told to stop or to
-- start, and its levels. Every way is judged by whether the model then reasons.
STAGES.reasoning = { label = _("Reasoning"), run = function(run)
    local question = ProviderProbe.THINK
    local by_itself = ProviderProbe.reasoningEvidence(run.first.decoded) ~= nil
    if not by_itself then
        local hard = put(run, { prompt = ProviderProbe.HARD, max_tokens = REASONING_TOKENS })
        -- (without an answer to it nobody knows whether it reasons by itself)
        if not hard.ok and not hard.refused then return sayUntold(run, hard) end
        if hard.ok and ProviderProbe.reasoningEvidence(hard.decoded) then
            by_itself, question = true, ProviderProbe.HARD
        end
    end
    -- (false = the provider has a way of its own, which its handler sends)
    local ways = ModelConstraints.reasoningWays(run.provider) or { false }
    local stated = (ModelOverrides.stated(run.provider, run.model) or {}).efforts
    local levels, how = levelsOf(run, ways[1] and "effort", stated)
    if how ~= "none" then levels = levels or stated end
    local works, untold, taken
    for _idx, way in ipairs(ways) do
        if not (way == "effort" and how == "none") then
            -- (a level goes along where the server takes one, and is how "effort" asks)
            local level = levels and levels[#levels] or (way == "effort" or not way) and "high" or nil
            local ask = { prompt = question, max_tokens = by_itself and REASONING_TOKENS or TOLD_TOKENS,
                reasoning = told(not by_itself, way, level, by_itself) }
            local answer = put(run, ask)
            taken = taken or answer.ok
            if not answer.ok then
                untold = untold or not refusesSetting(answer)
            elseif (ProviderProbe.reasoningEvidence(answer.decoded) ~= nil) == not by_itself then
                -- Off is asked twice: a model may have found the first question easy
                local again = by_itself and question ~= ProviderProbe.HARD
                    and put(run, { prompt = ProviderProbe.HARD, max_tokens = REASONING_TOKENS, reasoning = ask.reasoning })
                if not (again and again.ok and ProviderProbe.reasoningEvidence(again.decoded)) then
                    works = { way = way }
                    run.reasoning_off = by_itself and ask.reasoning or nil
                    break
                end
            end
        end
    end
    local found = run.found
    if not by_itself and not works then
        -- Nothing showed any reasoning. Where the server refuses the setting too
        -- (its level, or every way of asking: Ollama names its levels and then
        -- "does not support thinking"), the model has none; a server that took
        -- it may hide it, and nothing is said then
        if not untold and (how == "none" or not taken) then
            found.reasoning = false
            return say(run, false, _("it has none"))
        end
        return say(run, nil, _("none seen"))
    end
    found.reasoning = true
    found.default_on = by_itself
    if works then
        found.can_disable = true
    elseif not untold then
        found.can_disable = false
    end
    found.wire = works and works.way or ways[1] and how ~= "none" and "effort" or nil
    found.efforts, found.levels_untold = levels, how == "untold" or nil

    local detail = not by_itself and _("only when asked")
        or works and _("can be turned off")
        or found.can_disable == false and _("always on")
        or _("on by itself")
    -- (its levels as the reasoning rows and the providers name them)
    if found.efforts then detail = detail .. " (" .. table.concat(found.efforts, ", ") .. ")" end
    say(run, true, detail)
end }

STAGES.longest = { label = _("Longest Answer"), run = function(run)
    local stated = ModelOverrides.stated(run.provider, run.model)
    if stated and type(stated.max_output) == "number" then
        return say(run, true, T(_("%1 tokens"), grouped(stated.max_output)), "listed")
    end
    local answer = put(run, { too_long = true })
    if not answer.ok and not answer.refused then return sayUntold(run, answer) end
    local limit = answer.refused and ModelConstraints.parseMaxTokensError(answer.err) or nil
    if limit and limit.kind == "output_cap" then
        run.found.max_output = limit.cap
        return say(run, true, T(_("%1 tokens"), grouped(limit.cap)))
    elseif limit and limit.limit then
        run.found.context = limit.limit
        return say(run, true, T(_("%1 tokens for the text and the answer together"), grouped(limit.limit)))
    end
    say(run, nil, _("the server names no limit"))
end }

STAGES.pictures = { label = _("Images"), run = function(run)
    local question = { max_tokens = ANSWER_TOKENS, reasoning = run.reasoning_off, messages = { { role = "user",
        content = { { type = "text", text = USE_PICTURE }, { type = "image_url", image_url = { url = PICTURE } } } } } }
    local answer = put(run, question)
    if not answer.ok then
        if not ModelConstraints.refusesPicture(answer.err, run.provider, run.model) then return sayUntold(run, answer) end
        run.found.pictures = false
        return say(run, false, _("it takes none"))
    end
    if answer.kind ~= "text" then return say(run, nil, _("answered without a word")) end
    local function reads(said)
        local read = (said.text or ""):upper():gsub("[^A-Z0-9]", "")
        return read:find(PICTURE_WORD, 1, true) ~= nil or read:find(PICTURE_NUMBER, 1, true) ~= nil
    end
    run.found.pictures = reads(answer) or reads(put(run, question))
    if run.found.pictures then return say(run, true) end
    say(run, false, _("it takes one, but does not see what is on it"))
end }

for id, stage in pairs(STAGES) do stage.id = id end

-- Whether a model can be asked all of it, which is asked in OpenAI's chat format: at every
-- server a person adds and every docs-based provider but Bedrock, and of the providers we
-- have tried at those whose chat goes to OpenAI's addresses. Anthropic, Gemini, Perplexity,
-- Ollama and Cohere have a format of their own, as Bedrock has.
local function speaksChat(handler, base)
    if require("koassistant.request.model_lists").isUntried(base.provider) then
        return type(handler.customizeRequestBody) == "function"
    end
    local request = ProviderProbe.request(handler, base, {})
    return request.responses or request.url:find("/chat/completions$") ~= nil
end

--- Start a test of one model.
---   local run = ProviderProbe.start{ handler = , base = }
---   request = run.next()       the first request, then for each reply
---   request = run.next(reply)  the next one, or nil at the end
--- A request: { url, headers, payload, timeout, pause = seconds to wait before
--- it is sent (a busy server), stage, stages, label = what is being tried }.
--- A reply: { code, body } as the fetch hands them, or { fault = words } where
--- the request could not be sent.
--- @param opts table  { handler, base } as ProviderProbe.request takes them
--- @return table run  { next, results = { { id = the part, label, ok = true|false|nil, detail } },
---   found = what was found out (ModelOverrides.recordTested's fields),
---   kept = the same as the last whole part left it: what a test stopped halfway has,
---   tried = whether the plugin has settings of its own for this model, which
---   stay: only whether it works is tested then, answered = whether it answered }
function ProviderProbe.start(opts)
    local provider, model = opts.base.provider, opts.base.model
    local run = { handler = opts.handler, base = opts.base, provider = provider, model = model,
        results = {}, found = {}, tried = ModelConstraints.isProbed(provider, model) }
    local untried = require("koassistant.request.model_lists").isUntried(provider)
    -- In a format of its own only whether it works is asked, by what its own handler sends
    local chat = speaksChat(opts.handler, opts.base)
    run.room = chat and ANSWER_TOKENS or ROOMY_TOKENS
    run.stages = { STAGES.answers }
    -- (that the ones with a format of their own stream is known)
    if chat then table.insert(run.stages, STAGES.streaming) else run.streams = opts.handler.streams ~= false end
    -- (how a provider we have tried is told to reason is known, and so is what
    -- the reader's own file says; before Text Search, which may need it off)
    if chat and untried and not run.tried and not ModelOverrides.findProfile(provider, model) then
        table.insert(run.stages, STAGES.reasoning)
    end
    if require("koassistant.api.tool_wire").hasAdapter(provider) then table.insert(run.stages, STAGES.search) end
    if chat and not run.tried then
        table.insert(run.stages, STAGES.longest)
        table.insert(run.stages, STAGES.pictures)
    end
    local thread = coroutine.create(function()
        for index, stage in ipairs(run.stages) do
            run.stage = { index = index, id = stage.id, label = stage.label }
            -- A fault of our own is a line of the report, never a silent end
            local ok, err = pcall(stage.run, run)
            if not ok then say(run, false, T(_("test error: %1"), tostring(err)), "fault") end
            if not run.answered then return end
            -- (within a part `found` also holds what is only being tried)
            run.kept = {}
            for name, value in pairs(run.found) do run.kept[name] = value end
        end
    end)
    run.next = function(reply)
        if coroutine.status(thread) == "dead" then return nil end
        local ok, request = coroutine.resume(thread, reply)
        if not ok then error(request, 0) end
        return request
    end
    return run
end

return ProviderProbe
