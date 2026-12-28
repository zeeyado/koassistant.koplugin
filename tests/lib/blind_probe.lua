--[[
The pure part of `lua tests/model_audit.lua --blind` (B892): the app's own Test
Model run on models we know, while everything we know about them is hidden,
and what it found held against our own tables. Every battery of that tool in
OpenAI's format ends with it too (`--probe`): what our own probing finds out about
a model is held against what the app finds out about it.

The model is added as a reader adds one we never had: its provider's chat address
as a server of their own. The plugin then knows the address and the id, and
nothing else. (A provider marked * is asked the very same, its documented way of
reasoning first: tests/unit/test_blind_probe.lua holds the two together.)

What is compared is what the plugin would DO with the model: its own functions
answer for both sides, so a record nobody reads counts for nothing. The requests
it would send at each reasoning setting stand side by side as well: where they
are the ones the tested provider sends, nothing has to be paid to know that they
work.

The real answers of a run are kept (--keep: tests/fixtures/blind_answers), and
the unit tests run the same test against them, so a later change to how an answer
is read is held against real servers for nothing.

No network in here. Tests: tests/unit/test_blind_probe.lua
]]

local BaseHandler = require("koassistant.api.base")
local ConfigHelper = require("koassistant.core.config_helper")
local ModelConstraints = require("koassistant.request.model_constraints")
local ModelFacts = require("koassistant.request.model_facts")
local ModelOverrides = require("koassistant.request.model_overrides")
local ProviderProbe = require("koassistant.api.provider_probe")
local StreamTurn = require("koassistant.api.stream_turn")
local ToolWire = require("koassistant.api.tool_wire")
local ChatStream = require("chat_stream")
local json = require("json")

local BlindProbe = {}

-- The cheapest model we have tried of each kind: how it is told to reason or
-- not is what differs between them, and what a test has to find out
BlindProbe.MODELS = {
    { provider = "openai", model = "gpt-5.6-luna" },               -- no temperature but 1; max_completion_tokens; tools only while it does not reason
    { provider = "deepseek", model = "deepseek-flash" },           -- a switch of its own (thinking.type)
    { provider = "qwen", model = "qwen3.8-flash" },                -- a switch of its own (enable_thinking)
    { provider = "zai", model = "glm-5.3-flash" },                 -- always reasons
    { provider = "groq", model = "openai/gpt-oss-120b" },          -- always reasons, three levels, no pictures
    { provider = "together", model = "deepseek-ai/DeepSeek-V4.1-Flash-1017" },  -- off and four levels
    { provider = "mistral", model = "mistral-small-latest" },      -- quiet unless asked, one level; its server names seven
    { provider = "mistral", model = "ministral-8b-latest" },       -- does not reason
    { provider = "mistral", model = "mistral-large-latest" },      -- always reasons; the refusal of "off" names its levels
    { provider = "openai", model = "gpt-6-luna" },                 -- as gpt-5.6-luna
    { provider = "deepseek", model = "deepseek-v4-pro" },          -- takes a picture and does not see it
    { provider = "groq", model = "qwen/qwen3.8-27b" },             -- quiet unless asked, three levels its refusals do not name
    { provider = "kimi", model = "kimi-k3" },                      -- one temperature; names no longest answer
    -- in OpenAI's format at a provider with one of its own
    { provider = "anthropic", model = "claude-haiku-5-5" },        -- no temperature; a switch and no level
    { provider = "gemini", model = "gemini-3.5-flash-lite" },      -- shows nothing of its reasoning; a refusal in a list of one
    { provider = "cohere", model = "command-a-reasoning-08-2025" },  -- one level, which only the refusal of the others says
    -- hosts and gateways
    { provider = "fireworks", model = "accounts/fireworks/models/deepseek-v4p1-flash" },  -- refuses a level and names none
    { provider = "a2agent", model = "MiniMax-M3" },                -- names its levels as "(allowed: ...)"
    { provider = "nanogpt", model = "z-ai/glm-5.3-flash" },        -- always reasons, whichever way it is told not to
    { provider = "opencode", model = "deepseek-v4.1-flash" },      -- its list states nearly all of it
    { provider = "openrouter", model = "z-ai/glm-5.4" },           -- its list states all of it
}

--------------------------------------------------------------------------------
-- A model nobody tried
--------------------------------------------------------------------------------

-- Where a provider with an API of its own answers in OpenAI's chat format too:
-- the address somebody who adds it by hand would type
local CHAT_DOORS = {
    anthropic = "https://api.anthropic.com/v1/chat/completions",
    gemini = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
    cohere = "https://api.cohere.ai/compatibility/v1/chat/completions",
}

--- The chat address a reader would add by hand for a provider we have, or nil
--- where it has none in OpenAI's format.
function BlindProbe.door(provider)
    if CHAT_DOORS[provider] then return CHAT_DOORS[provider] end
    local url = ConfigHelper.chatUrl(provider, {})
    if type(url) == "string" and url:find("/chat/completions$") then return url end
    return nil
end

local BLIND = "custom_blind"

--- A model we know, as one we do not.
--- @param provider string
--- @param model string
--- @param key string|nil
--- @return table|nil subject  { id = the provider id the plugin sees, model, base, handler,
---   list = { url, headers, one = the address of this model's own entry or nil } }
--- @return string|nil why not
function BlindProbe.open(provider, model, key)
    local door = BlindProbe.door(provider)
    if not door then return nil, "no address that speaks OpenAI's chat format" end
    local base = ConfigHelper:mergeWithDefaults({ provider = BLIND, model = model, api_key = key,
        features = { custom_providers = { { id = BLIND, name = "Blind", base_url = door, default_model = model } } } })
    base.base_url = door
    -- (as main.lua's modelListRequest: the list beside the chat address)
    local url = door:gsub("/chat/completions$", "") .. "/models"
    return { id = BLIND, model = model, base = base, handler = require("koassistant.api.custom_openai"),
        list = { url = url, one = (ModelFacts.oneModelUrl(BLIND, url, model)),
            headers = key and { ["Authorization"] = "Bearer " .. key } or {} } }
end

--- What an answer of the provider's list states about the subject's model.
--- @return table|nil facts
--- @return table|nil entry  the model's own entry, as it was sent
function BlindProbe.stated(subject, body)
    local ok, decoded = pcall(json.decode, body or "")
    if not ok or type(decoded) ~= "table" then return nil end
    local entry = ModelFacts.entryFor(decoded, subject.model)
    return ModelFacts.read(subject.id, entry), entry
end

--- Test Model on the subject, as the app runs it, and what it found kept: what its server's
--- list states is read first, then each question is asked.
--- @param subject table
--- @param facts table|nil  BlindProbe.stated's
--- @param send function  request (as ProviderProbe hands it) -> reply { code, body }
--- @return table run, number asked
function BlindProbe.test(subject, facts, send)
    ModelOverrides.recordStated(subject.id, { [subject.model] = facts or {} })
    local run = ProviderProbe.start{ handler = subject.handler, base = subject.base }
    local request, asked = run.next(), 0
    while request do
        asked = asked + 1
        request = run.next(send(request))
    end
    ModelOverrides.recordTested(subject.id, subject.model, run.found)
    return run, asked
end

--- Its report, a line for each part: v = it does, x = it does not, - = it could not be told.
--- @param results table  a run's
--- @return table lines
function BlindProbe.report(results)
    local lines = {}
    for i, line in ipairs(results) do
        lines[i] = (line.ok and "v " or line.ok == false and "x " or "- ") .. line.label
            .. (line.detail and ": " .. line.detail or "")
    end
    return lines
end

--------------------------------------------------------------------------------
-- What the plugin would do with a model
--------------------------------------------------------------------------------

local MANY = 1000000000

--- @return table  every field nil where the plugin does not know:
---   tools, forced_tool, pictures = true|false · temperature = "free" | "none" | "only 1" ·
---   reasons, by_itself, off (it can be turned off) = true|false · levels = array ·
---   longest, window = tokens
function BlindProbe.knows(id, model)
    local profile = ModelConstraints.getReasoningProfile(id, model)
    local sent = ModelConstraints.apply(id, model, { temperature = 0.7 }).temperature
    local rejected = ModelConstraints.temperatureSupport(id, model) == "rejected"
    local _over, window = ModelConstraints.checkContextWindow(id, model, 4)
    local longest = ModelConstraints.clampMaxTokens(id, model, MANY)
    local known = {
        tools = ModelConstraints.supportsCapability(id, model, "tools") and ToolWire.hasAdapter(id),
        forced_tool = not ModelConstraints.supportsCapability(id, model, "no_forced_tool_choice"),
        pictures = ModelConstraints.readsPictures(id, model),
        temperature = (rejected or sent == nil) and "none" or sent == 0.7 and "free" or "only " .. string.format("%g", sent),
        window = window,
        longest = longest < MANY and longest or nil,
    }
    if profile.unknown then return known end
    known.by_itself = profile.default_state == "on"
    known.reasons = known.by_itself or profile.axis ~= "none"
    if known.reasons then known.off = profile.axis ~= "none" and profile.can_disable == true end
    for _idx, level in ipairs(profile.options or {}) do
        if type(level) == "string" then
            known.levels = known.levels or {}
            known.levels[#known.levels + 1] = level
        end
    end
    return known
end

local FIELDS = {
    { "tools", "Text Search" }, { "forced_tool", "a lookup it must make" }, { "temperature", "temperature" },
    { "reasons", "reasons" }, { "by_itself", "by itself" }, { "off", "can be turned off" }, { "levels", "levels" },
    { "longest", "longest answer" }, { "window", "window" }, { "pictures", "pictures" },
}
-- A yes here is something a reader can use
local A_GAIN = { tools = true, forced_tool = true, off = true, pictures = true }

local function words(value)
    if value == nil then return "?" end
    if value == true then return "yes" end
    if value == false then return "no" end
    if type(value) == "table" then return table.concat(value, " ") end
    return tostring(value)
end

--- What was found about a model, held against what we know of it.
--- @param ours table, found table  BlindProbe.knows of each
--- @return table rows  { field, label, ours, found (in words), verdict }, a verdict being
---   "same" | "open" (not found out: the app asks nothing of it, or guesses) |
---   "new" (we have no word on it ourselves) | "less" (a reader would lose something: Text
---   Search, a level, a longer answer) | "more" (something we do not use ourselves) |
---   "other" (a contradiction)
function BlindProbe.compare(ours, found)
    local rows = {}
    for _idx, field in ipairs(FIELDS) do
        local a, b = ours[field[1]], found[field[1]]
        local verdict
        if a == nil and b == nil then
            verdict = nil
        elseif b == nil then
            verdict = "open"
        elseif a == nil then
            verdict = "new"
        elseif type(a) == "table" then
            local in_a, in_b, lacks, adds = {}, {}, false, false
            for _i, level in ipairs(a) do in_a[level] = true end
            for _i, level in ipairs(b) do
                in_b[level] = true
                if not in_a[level] then adds = true end
            end
            for _i, level in ipairs(a) do if not in_b[level] then lacks = true end end
            verdict = lacks and adds and "other" or lacks and "less" or adds and "more" or "same"
        elseif type(a) == "number" then
            verdict = b < a and "less" or b > a and "more" or "same"
        elseif field[1] == "temperature" then
            -- (none sent is the server's own, and 1 is the one it takes)
            verdict = (a == b or a ~= "free" and b ~= "free") and "same" or b == "free" and "more" or "less"
        elseif a == b then
            verdict = "same"
        else
            verdict = not A_GAIN[field[1]] and "other" or b and "more" or "less"
        end
        if verdict then
            rows[#rows + 1] = { field = field[1], label = field[2], ours = words(a), found = words(b), verdict = verdict }
        end
    end
    return rows
end

--------------------------------------------------------------------------------
-- What it would send
--------------------------------------------------------------------------------

-- Not a setting: what is asked, and what a provider's own handler adds of its own
local NO_SETTING = { model = true, messages = true, input = true, include = true, tools = true, stream = true,
    stream_options = true, max_tokens = true, max_completion_tokens = true, max_output_tokens = true,
    prompt_cache_key = true, store = true }

local function inOrder(value)
    if type(value) ~= "table" then return tostring(value) end
    local parts = {}
    for name, inner in pairs(value) do parts[#parts + 1] = tostring(name) .. "=" .. inOrder(inner) end
    table.sort(parts)
    return "{" .. table.concat(parts, " ") .. "}"
end

--- The settings of a Reasoning menu for this model: "default", "off" where it
--- can be, and each level.
function BlindProbe.wishes(id, model)
    local profile = ModelConstraints.getReasoningProfile(id, model)
    local wishes = { "default" }
    if profile.axis == "none" then return wishes end
    if profile.can_disable then wishes[#wishes + 1] = "off" end
    for _idx, level in ipairs(profile.options or {}) do wishes[#wishes + 1] = tostring(level) end
    if not profile.options then wishes[#wishes + 1] = "on" end
    return wishes
end

--- The reasoning decision of one of them, as a reader's own pick for the model.
function BlindProbe.decision(id, model, wish)
    local pref
    if wish == "off" then
        pref = { state = "off" }
    elseif wish == "on" then
        pref = { state = "on" }
    elseif wish ~= "default" then
        pref = { state = "on", effort = wish }
    end
    return ModelConstraints.resolveReasoning(id, model, { global_stance = "default", model_pref = pref })
end

-- The parameters a request leaves with, as the router corrects them (gpt_query.lua): a model
-- that takes tools only while it does not reason gets them with its reasoning off
local function sent(id, model, api_params, with_tools)
    return ModelConstraints.healedApiParams(id, model, api_params, with_tools) or api_params
end

--- The settings a request carries beside its text, as one line.
--- @param handler table, base table  as ProviderProbe.request takes them
--- @param wish string  one of BlindProbe.wishes
--- @param tools string|nil  "AUTO" | "ANY"
--- @return string settings, string url
function BlindProbe.wire(handler, base, wish, tools)
    local decision = BlindProbe.decision(base.provider, base.model, wish)
    local request = ProviderProbe.request(handler, base, { max_tokens = 1024, tools = tools,
        reasoning = sent(base.provider, base.model, { _reasoning = decision }, tools ~= nil)._reasoning })
    local kept = {}
    for name, value in pairs(json.decode(request.payload)) do
        if not NO_SETTING[name] then kept[name] = value end
    end
    return (inOrder(kept):sub(2, -2)), request.url
end

--- The requests the tested provider and the blind one send at each setting.
--- @param ours table { handler, base }, subject table  BlindProbe.open's
--- @return table rows  { wish, ours, found (the settings of each), same }; `ours` is nil
---   where the tested provider has no such setting or asks at another address
function BlindProbe.wires(ours, subject)
    local rows, there = {}, {}
    for _idx, wish in ipairs(BlindProbe.wishes(ours.base.provider, ours.base.model)) do there[wish] = true end
    for _idx, wish in ipairs(BlindProbe.wishes(subject.id, subject.model)) do
        for _i, tools in ipairs({ false, "AUTO" }) do
            local row = { wish = wish .. (tools and ", with a lookup" or "") }
            local url
            row.found, url = BlindProbe.wire(subject.handler, subject.base, wish, tools or nil)
            if there[wish] then
                local settings, address = BlindProbe.wire(ours.handler, ours.base, wish, tools or nil)
                if address == url then row.ours = settings end
            end
            row.same = row.ours == row.found
            rows[#rows + 1] = row
        end
    end
    return rows
end

--- The requests that show what the test did not: that each level the menu would
--- offer is taken, and that the app's own lookups are. Built with what was found.
--- @param subject table
--- @param specs table  the runner's own tool declarations
--- @return table list  { name, url, headers, payload, wants = "calls" for the lookups,
---   stream = whether it is asked in a stream, as the app does it }
function BlindProbe.proof(subject, specs)
    local list = {}
    for _idx, wish in ipairs(BlindProbe.wishes(subject.id, subject.model)) do
        if wish ~= "default" then
            local request = ProviderProbe.request(subject.handler, subject.base, { max_tokens = 256,
                reasoning = BlindProbe.decision(subject.id, subject.model, wish) })
            request.name = wish
            list[#list + 1] = request
        end
    end
    if BlindProbe.knows(subject.id, subject.model).tools then
        local config = {}
        for name, value in pairs(subject.base) do config[name] = value end
        config.system = { text = "You answer questions about the book the reader has open. Look things up in it." }
        config.api_params = sent(subject.id, subject.model, { max_tokens = 1024, temperature = 0.7 }, true)
        config.enable_web_search = false
        -- (in one conversation the model is free to look things up and is asked in a stream, in a
        -- step of its own it must, and is asked whole)
        local while_answering = ModelConstraints.canLookUpWhileAnswering(subject.id, subject.model, false)
        config.tools = { specs = specs, mode = while_answering and "AUTO" or "ANY" }
        local built = subject.handler:buildRequestBody({ { role = "user",
            content = "Where in this book is the lighthouse first mentioned? Search its text." } }, config)
        if while_answering then
            built.body.stream, built.headers["Accept"] = true, "text/event-stream"
        end
        local payload = BaseHandler.encodeBody(built.body)
        built.headers["Content-Length"] = tostring(#payload)
        list[#list + 1] = { name = "the app's own lookups", wants = "calls", stream = while_answering,
            url = built.url, headers = built.headers, payload = payload }
    end
    return list
end

--- What came back to one of them, read as the app reads it.
--- @param asks table  one of BlindProbe.proof's, body string
--- @return string kind  ProviderProbe.answer's
--- @return boolean fine  whether it is what the request wants
function BlindProbe.judge(subject, asks, body)
    local kind
    if asks.stream then
        kind = ProviderProbe.streamed(body)
    else
        kind = ProviderProbe.answer(subject.handler, body, false, subject.id)
    end
    return kind, kind ~= "unreadable" and (not asks.wants or kind == asks.wants)
end

--------------------------------------------------------------------------------
-- What a run may cost
--------------------------------------------------------------------------------

--- The requests of one model's run, as visionPrice counts them: a text of
--- about 150 tokens each (the lookups' declarations: 900), the answers' length
--- as it usually comes and as it is allowed to be.
--- @param by_itself boolean|nil  whether the model reasons by itself
--- @return table jobs
function BlindProbe.jobs(provider, model, by_itself)
    local jobs = {}
    -- `rare` = a request most models never get: in the most it may cost alone
    local function add(times, tin, tout, tout_most, rare)
        for _i = 1, times do
            jobs[#jobs + 1] = { provider = provider, model = model, tin = rare and 0 or tin, tin_most = 2 * tin,
                tout = rare and 0 or tout, tout_most = tout_most }
        end
    end
    add(1, 150, 250, 1024)       -- does it answer
    add(1, 50, 16, 16)           -- as a stream
    add(3, 250, 150, 1024)       -- Text Search
    add(2, 250, 150, 1024, true) -- its first question whole and as a stream again, where the stream showed no lookup
    add(1, 100, 500, 512)        -- the hard question
    add(1, 50, 16, 16)           -- a level that does not exist
    add(5, 50, 100, 6000)        -- the highest and the lowest level it names, or each where it names none
    if by_itself then
        add(4, 100, 200, 512)    -- off, asked twice, one way after the other
        add(1, 100, 400, 6000)   -- a level
    else
        add(5, 100, 300, 6000)   -- made to reason, one way after the other
    end
    add(1, 50, 50, 1024)         -- the longest answer (its room is no limit: "ok" is what is asked for)
    add(1, 700, 60, 1024)        -- a picture
    add(6, 50, 60, 256)          -- each level
    add(1, 900, 150, 1024)       -- the app's own lookups
    return jobs
end

--------------------------------------------------------------------------------
-- The answers that are kept
--------------------------------------------------------------------------------

-- What the test's questions are, by words of theirs
local QUESTIONS = {
    { ProviderProbe.THINK, "the easy question" }, { ProviderProbe.HARD, "the hard question" },
    { ProviderProbe.SHORT, "ok" }, { "Call the ping tool", "ping" }, { "lighthouse", "lighthouse" },
}
-- (more than this is the question for the longest answer)
local TOO_LONG = 1000000

--- What one request asks, in a line that stays the same when a number or the wording around
--- it changes: which question, and the settings that go with it.
--- @param payload string
--- @return string
function BlindProbe.askedFor(payload)
    local body = json.decode(payload)
    local first, last = body.messages[1], body.messages[#body.messages]
    local parts = {}
    for _idx, message in ipairs(body.messages) do
        if message.role == "user" then first = message end
    end
    if type(first.content) == "table" then
        parts[1] = "a picture"
    else
        for _idx, question in ipairs(QUESTIONS) do
            if not parts[1] and first.content:find(question[1], 1, true) then parts[1] = question[2] end
        end
    end
    parts[1] = parts[1] or "?"
    if last.role == "tool" then parts[#parts + 1] = "answered" end
    if body.stream then parts[#parts + 1] = "stream" end
    if body.tools then parts[#parts + 1] = "tools " .. tostring(body.tool_choice) end
    if (body.max_tokens or body.max_completion_tokens or 0) > TOO_LONG then parts[#parts + 1] = "too long" end
    if body.max_completion_tokens then parts[#parts + 1] = "max_completion_tokens" end
    if body.temperature then parts[#parts + 1] = "temperature" end
    local rest = {}
    for name, value in pairs(body) do
        if not NO_SETTING[name] and name ~= "temperature" and name ~= "tool_choice" then rest[name] = value end
    end
    if next(rest) then parts[#parts + 1] = (inOrder(rest):sub(2, -2)) end
    return table.concat(parts, " · ")
end

-- A value as JSON on one line, its names in order: a run that changes nothing
-- changes no line of the file
local function written(value)
    if type(value) ~= "table" then return json.encode(value) end
    local parts = {}
    if #value > 0 then
        for _idx, inner in ipairs(value) do parts[#parts + 1] = written(inner) end
        return "[" .. table.concat(parts, ", ") .. "]"
    end
    local names = {}
    for name in pairs(value) do names[#names + 1] = name end
    table.sort(names)
    for _idx, name in ipairs(names) do parts[#parts + 1] = json.encode(name) .. ": " .. written(value[name]) end
    return "{" .. table.concat(parts, ", ") .. "}"
end

-- Of a refusal, what the app reads (BaseHandler.errorSentence, RateLimits.withErrorCode), in the
-- shape it came in; nil where the app reads nothing in it
local function keptRefusal(decoded, clean)
    local function text(v)
        return type(v) == "string" and clean((v:gsub("%s*%(request_id: [^)]*%)", ""))) or nil
    end
    local function word(v) return type(v) == "string" and #v <= 64 and v:match("^[%a_][%w_]*$") or nil end
    local first = decoded.error == nil and decoded[1]
    if type(first) == "table" and first.error ~= nil then  -- (Gemini's: a list of one)
        local inner = keptRefusal(first, clean)
        return inner and { inner }
    end
    if type(decoded.error) == "string" then return { error = text(decoded.error) } end
    local said = type(decoded.error) == "table" and decoded.error or decoded
    local sentence = { message = text(said.message), param = text(said.param), type = word(said.type),
        code = word(said.code), status = word(said.status) }
    if not sentence.message then
        -- (a shape of its own, FastAPI's "detail": the sentence the app makes of it)
        sentence = { message = text((BaseHandler.errorSentence(decoded))) }
        return sentence.message and { error = sentence }
    end
    return decoded.error and { error = sentence } or sentence
end

-- Of a stream with a lookup in it, every piece that adds to it, as it came: a later change to
-- how a stream is read is held against real ones. Three pieces of its thinking are enough
local function keptPieces(body, clean)
    local lines, ids, known, thoughts = {}, {}, 0, 0
    for line in body:gmatch("([^\r\n]*)[\r\n]") do
        local data = StreamTurn.dataOf(line)
        local event = data and StreamTurn.eventOf(data)
        local choice = event and type(event.choices) == "table" and event.choices[1]
        if data == "[DONE]" then
            lines[#lines + 1] = "data: [DONE]"
        elseif event and StreamTurn.errorOf(event) then
            lines[#lines + 1] = "data: " .. written(keptRefusal(event, clean) or {})
        elseif type(choice) == "table" then
            local delta = type(choice.delta) == "table" and choice.delta or {}
            local function text(v) return type(v) == "string" and v or nil end
            local piece = { role = text(delta.role), content = text(delta.content),
                reasoning_content = text(delta.reasoning_content), reasoning = text(delta.reasoning) }
            local thinks = (piece.reasoning_content or piece.reasoning or "") ~= ""
            if type(delta.content) == "table" then
                piece.content = delta.content
                thinks = type(delta.content[1]) == "table" and delta.content[1].type == "thinking"
            end
            for i, call in ipairs(type(delta.tool_calls) == "table" and delta.tool_calls or {}) do
                local id = text(call.id)
                if id and id ~= "" and not ids[id] then
                    known = known + 1
                    ids[id] = "call_" .. known
                end
                piece.tool_calls = piece.tool_calls or {}
                piece.tool_calls[i] = { index = type(call.index) == "number" and call.index or nil,
                    id = id and (ids[id] or id), type = text(call.type), ["function"] = call["function"] }
            end
            if thinks then thoughts = thoughts + 1 end
            if not thinks or thoughts <= 3 or piece.tool_calls then
                lines[#lines + 1] = "data: " .. written({ choices = { { index = 0, delta = piece,
                    finish_reason = text(choice.finish_reason) } } })
            end
        elseif event then
            lines[#lines + 1] = 'data: {"choices": []}'  -- (the usage, with no choice in it)
        elseif line:sub(1, 1) == ":" and lines[#lines] ~= ": a comment" then
            lines[#lines + 1] = ": a comment"
        end
    end
    return table.concat(lines, "\n\n") .. "\n\n"
end

-- Of an answer, what the test reads: no ids, no dates, no counts but the answer's own
local function kept(body, clean, ask)
    local ok, decoded = pcall(json.decode, body)
    if not ok or type(decoded) ~= "table" then
        if not ProviderProbe.looksLikeSSE(body) then return clean(body) end
        if ask:find(" · tools ", 1, true) then return keptPieces(body, clean) end
        -- another stream: its first event shows that it is one
        return 'data: {"choices":[{"delta":{"content":"ok"}}]}\n\ndata: [DONE]\n\n'
    end
    local choice = type(decoded.choices) == "table" and decoded.choices[1]
    if not choice then return keptRefusal(decoded, clean) or clean(body) end
    local message, usage = choice.message or {}, type(decoded.usage) == "table" and decoded.usage or {}
    local details = type(usage.completion_tokens_details) == "table" and usage.completion_tokens_details or {}
    local function text(v, max)
        if type(v) ~= "string" then return nil end
        return max and require("koassistant.request.scope_resolver").utf8Head(v, max) or v
    end
    local calls, parts
    for i, call in ipairs(type(message.tool_calls) == "table" and message.tool_calls or {}) do
        calls = calls or {}
        calls[i] = { id = "call_" .. i, type = "function", ["function"] = call["function"] }
    end
    for i, part in ipairs(type(message.content) == "table" and message.content or {}) do
        parts = parts or {}
        local thought = type(part.thinking) == "table" and part.thinking[1]
        parts[i] = { type = part.type, text = text(part.text),
            thinking = thought and { { type = thought.type, text = text(thought.text, 60) } } or nil }
    end
    return { choices = { { finish_reason = text(choice.finish_reason), message = { role = "assistant",
        content = parts or text(message.content), reasoning_content = text(message.reasoning_content, 60),
        reasoning = text(message.reasoning, 60), tool_calls = calls } } },
        usage = { completion_tokens = usage.completion_tokens,
            completion_tokens_details = type(details.reasoning_tokens) == "number"
                and { reasoning_tokens = details.reasoning_tokens } or nil } }
end

-- The codes of a server that was busy, or did not answer: they say nothing of the model
local BUSY = { [0] = true, [429] = true, [503] = true }

--- One model's run as it is kept, a line for each answer: the first to each question, or
--- the first after a busy server's.
--- @param row table  a run's row: provider, model, entry (the provider's list's own), records
--- @param date string
--- @param clean function  takes ids and keys out of a sentence (ModelAudit.redact)
--- @return string  JSON: { provider, model, date, entry, answers = { { ask, code, body }, ... } }
function BlindProbe.keep(row, date, clean)
    local lines, at = {}, {}
    for _idx, record in ipairs(row.records) do
        local ask = BlindProbe.askedFor(record.payload)
        local before = at[ask]
        if not before or BUSY[before.code] then
            at[ask] = { code = record.code, line = before and before.line or #lines + 1 }
            lines[at[ask].line] = "  " .. written({ ask = ask, code = record.code, body = kept(record.body, clean, ask) })
        end
    end
    local entry = {}
    for name, value in pairs(row.entry or {}) do entry[name] = value end
    entry.created = nil  -- (Mistral's is the time of the question)
    return string.format('{"provider": %s, "model": %s, "date": %s,\n "entry": %s,\n "answers": [\n%s\n]}\n',
        json.encode(row.provider), json.encode(row.model), json.encode(date), written(entry), table.concat(lines, ",\n"))
end

-- The pieces a provider was seen to send a lookup in (tests/lib/chat_stream.lua), where that is
-- not the usual way
local SHAPE = { groq = "whole", nanogpt = "details", openrouter = "comments", mistral = "parts" }

--- A server that answers as a kept run did. A run from before Text Search was asked in a stream
--- has those answers whole: they are given in pieces, as that provider sends its own.
--- @param run table  a decoded file of BlindProbe.keep's
--- @return function  request -> code, body; the second value names what was never asked
function BlindProbe.replay(run)
    local by_ask = {}
    for _idx, answer in ipairs(run.answers) do by_ask[answer.ask] = answer end
    return function(request)
        local ask = BlindProbe.askedFor(request.payload)
        local answer = by_ask[ask]
        if not answer and ask:find(" · stream · tools ", 1, true) then
            answer = by_ask[(ask:gsub(" · stream · ", " · ", 1))]
            local choice = answer and answer.code == 200 and type(answer.body) == "table" and answer.body.choices[1]
            if choice then return 200, ChatStream.of(choice.message, choice.finish_reason, SHAPE[run.provider]) end
        end
        if not answer then return nil, ask end
        return answer.code, type(answer.body) == "string" and answer.body or json.encode(answer.body)
    end
end

--- Whether a run that was just kept says the same when it is asked again: what the copy
--- lost, or a question that was answered twice, shows at once and not months later.
--- @param text string  BlindProbe.keep's
--- @param results table  the run's own report
--- @param clean function  as in BlindProbe.keep
--- @return table lines  what the copy says otherwise (none: it says the same)
function BlindProbe.differs(text, results, clean)
    local copy = json.decode(text)
    local subject = assert(BlindProbe.open(copy.provider, copy.model, "a-key"))
    local server = BlindProbe.replay(copy)
    local again = BlindProbe.report(BlindProbe.test(subject, ModelFacts.read(subject.id, copy.entry), function(request)
        local code, body = server(request)
        return { code = code or 0, body = body }
    end).results)
    -- (a refusal's own sentence is cut in the report, and its ids are out of the copy)
    local function start(line) return clean(line or ""):sub(1, 100) end
    local lines = {}
    for i, line in ipairs(BlindProbe.report(results)) do
        if start(again[i]) ~= start(line) then lines[#lines + 1] = start(line) .. "  ->  " .. start(again[i]) end
    end
    return lines
end

return BlindProbe
