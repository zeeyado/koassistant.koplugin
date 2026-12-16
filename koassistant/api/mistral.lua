--[[--
Mistral API Handler

OpenAI-compatible handler with thinking extraction for Magistral models.
Magistral models always think — there is no toggle to disable reasoning.
Thinking output comes as structured content blocks (type: "thinking")
rather than <think> tags. Mistral Large 4 thinks by default and takes
reasoning_effort low, medium or high (never "none"; B894).

@module mistral
]]

local OpenAICompatibleHandler = require("koassistant.api.openai_compatible")
local ModelConstraints = require("koassistant.request.model_constraints")

local MistralHandler = OpenAICompatibleHandler:new()

function MistralHandler:getProviderName()
    return "Mistral"
end

function MistralHandler:getProviderKey()
    return "mistral"
end

-- Mistral uses structured content blocks, not <think> tags.
-- Extraction is handled by the response parser and stream handler.
-- Return false here to avoid processThinkTags() interfering.
function MistralHandler:supportsReasoningExtraction()
    return false
end

-- The level the reasoning resolver picked, for a model that takes one (Large 4).
function MistralHandler:customizeRequestBody(body, config)
    local r = config.api_params and config.api_params.mistral_reasoning
    if r and r.effort and ModelConstraints.supportsCapability("mistral", body.model or "", "reasoning") then
        body.reasoning_effort = r.effort
    end
    return body
end

return MistralHandler
