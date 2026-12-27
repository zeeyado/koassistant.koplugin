--[[--
SambaNova API Handler (docs-based). Plain OpenAI-compatible chat wire: how each of
its models is told to reason is a row of ModelConstraints.reasoning_profiles, from
SambaNova's own pages, and the shared base puts it on the request.

@module sambanova
]]

local OpenAICompatibleHandler = require("koassistant.api.openai_compatible")

local SambaNovaHandler = OpenAICompatibleHandler:new()

function SambaNovaHandler:getProviderName()
    return "SambaNova"
end

function SambaNovaHandler:getProviderKey()
    return "sambanova"
end

-- Shared OpenAI-shaped transformer: the thinking in `reasoning`, tool calls
function SambaNovaHandler:getResponseParserKey()
    return "openai"
end

-- ...and in <think> tags, as some models write it
function SambaNovaHandler:supportsReasoningExtraction()
    return true
end

return SambaNovaHandler
