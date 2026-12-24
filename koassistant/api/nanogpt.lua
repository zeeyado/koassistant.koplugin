--[[--
NanoGPT API Handler (curated; B888).

NanoGPT (https://nano-gpt.com) is a gateway to several hundred models behind
one key, on the plain OpenAI-compatible chat wire. A model's thinking arrives
beside the answer (`reasoning`), which the shared parser and the stream reader
know. Some models are listed twice: the id that ends in ":thinking" thinks
first, the plain one may not.

Reasoning wire (measured 2026-12-24, by the thinking tokens each setting cost:
this gateway answers 200 to an off some models ignore):
  - reasoning_effort sets the level.
  - Off is effort "none" on GPT and DeepSeek, and reasoning = {enabled=false}
    on Claude Haiku, which refuses "none". GLM and Claude Sonnet always think
    (their profiles never resolve to off).

The same key and address serve NanoGPT's monthly plan and prepaid credit. Send
no `cache_control` here: its docs (2026-12-24) say such a mark takes a request
out of the plan and charges the credit.

@module nanogpt
]]

local OpenAICompatibleHandler = require("koassistant.api.openai_compatible")
local ModelConstraints = require("koassistant.request.model_constraints")

local Handler = OpenAICompatibleHandler:new()

function Handler:getProviderName()
    return "NanoGPT"
end

function Handler:getProviderKey()
    return "nanogpt"
end

-- Shared OpenAI-shaped transformer (incl. tool-call extraction).
function Handler:getResponseParserKey()
    return "openai"
end

-- The resolver emits api_params.nanogpt_reasoning: { effort = X } for a level
-- or an off that is one ("none"), { enabled = false } for the bare switch.
function Handler:customizeRequestBody(body, config)
    if not ModelConstraints.supportsCapability(self:getProviderKey(), body.model or "", "reasoning") then
        return body
    end
    local r = config.api_params and config.api_params.nanogpt_reasoning
    if type(r) == "table" then
        if r.enabled == false then
            body.reasoning = { enabled = false }
        elseif r.effort then
            body.reasoning_effort = r.effort
        end
    end
    return body
end

return Handler
