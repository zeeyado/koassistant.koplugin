--[[
Answer now (B547): the button beside Stop while an answer is on its way. The
same question goes to the same model once more, told to answer at once: no
search of the web, and no thinking where the model can stop it (its lowest
level where it cannot). In the window of a text search the lookups end first,
and what they found goes along.

It counts for that one answer. What is sent is a copy: the chat, its settings
and its next reply stay as they were (Quick is the preset that stays).

What the model had thought until then does not go along. Measured on ten models
(docs/research/2026-12-25/answer_now): with it the answers were worse than
without it, and Claude refuses a request that hands its own thinking back.
]]

local ModelConstraints = require("koassistant.request.model_constraints")

local AnswerNow = {}

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

-- A request's parameters with the thinking off, or at the lowest level of a
-- model that always thinks; nil where that changes nothing (a model that does
-- not think, one that is at its lowest already, one whose thinking no request
-- can set). A model a gateway serves and nobody described counts as thinking:
-- nothing says that it does not.
local function lessThinking(config)
    local provider = config.provider or config.default_provider
    if type(provider) ~= "string" or provider == "" then return nil end
    local model = ModelConstraints.dispatchModel(config)
    model = require("koassistant.request.model_lists").retiredReplacement(provider, model) or model
    local before = config.api_params or {}
    local as_set = before._reasoning or ModelConstraints.resolveReasoning(provider, model, {})
    local off = ModelConstraints.resolveReasoning(provider, model, { session_override = { force = "off" } })
    if as_set.mode ~= "on" and not off.profile.generic then return nil end
    local after = {}
    for k, v in pairs(before) do after[k] = v end
    for _idx, key in ipairs(ModelConstraints.REASONING_WIRE_KEYS) do after[key] = nil end
    ModelConstraints.applyReasoningParams(provider, after, off)
    for _idx, key in ipairs(ModelConstraints.REASONING_WIRE_KEYS) do
        if key ~= "_reasoning" and not same(before[key], after[key]) then
            after._reasoning = off
            return after
        end
    end
    return nil
end

--- Whether a request searches the web as it is set (a value of its own, else
--- the reader's) and can (ModelConstraints.requestCanSearch).
--- @param config table the config a request is sent with
--- @return boolean
function AnswerNow.searches(config)
    local on = config.enable_web_search
    if on == nil then
        on = require("koassistant.books.book_settings").resolveWebSearch(nil, config.features,
            config.provider or config.default_provider)
    end
    return on == true and ModelConstraints.requestCanSearch(config)
end

--- A request without the plugin's own words about searching the web
--- (Templates.withoutSearchWords), in its system text and in its messages. They
--- are taken out on copies: the chat keeps its text.
--- @param config table
--- @param messages table
--- @return table, table the config and the messages to send (the ones it was
---   handed, where they say nothing of the kind)
function AnswerNow.withoutSearchWords(config, messages)
    local plain = require("koassistant.prompts.templates").withoutSearchWords
    local function copyOf(t)
        local copy = {}
        for k, v in pairs(t) do copy[k] = v end
        return copy
    end
    local system = config.system
    if type(system) == "table" then
        local text = plain(system.text)
        if text ~= system.text then
            config = copyOf(config)
            config.system = copyOf(system)
            config.system.text = text
        end
    end
    local all
    for i, message in ipairs(messages) do
        local content = plain(message.content)
        if content ~= message.content then
            all = all or copyOf(messages)
            all[i] = copyOf(message)
            all[i].content = content
        end
    end
    return config, all or messages
end

--- Whether anything a request does before its answer can be left out.
--- @param config table|nil the config a request is sent with
--- @return boolean
function AnswerNow.canSkip(config)
    return type(config) == "table" and (AnswerNow.searches(config) or lessThinking(config) ~= nil)
end

--- The same request, to be answered at once: whatever can be left out of it is.
--- @param config table the config it was sent with (never changed)
--- @param messages table its messages (never changed)
--- @return table, table the config and the messages to send, the config marked
---   `_answering_now` for the window that waits
function AnswerNow.request(config, messages)
    local now = {}
    for k, v in pairs(config) do now[k] = v end
    now._answering_now, now._can_answer_now = true, nil  -- (one tap is enough)
    now.api_params = lessThinking(config) or config.api_params
    if AnswerNow.searches(config) then
        now.enable_web_search = false
        -- the plugin's own words about searching go with the search
        now, messages = AnswerNow.withoutSearchWords(now, messages)
    end
    return now, messages
end

--- Which answers have the button: what the reader typed (every reply is), and
--- an action's answer where ActionService.canAnswerNow says so (the bake's
--- `_can_answer_now`). Not an answer that is saved as a result or read by the
--- plugin: how well it is thought through is what it was made for.
--- @param config table|nil the config of the send
--- @param messages table|nil the chat's messages
--- @return boolean
function AnswerNow.offered(config, messages)
    if type(config) ~= "table" or config._whole_answer then return false end
    local features = config.features or {}
    if features.hidden_streaming or features.plain_streaming then return false end
    if features._can_answer_now then return true end
    for _idx, message in ipairs(messages or {}) do
        if message.role == "assistant" then return true end
    end
    return false
end

return AnswerNow
