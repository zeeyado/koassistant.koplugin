--[[--
TrustedRouter API Handler (community set — M1, model_management_strategy.md
"End-state REVISION 2"). Plain OpenAI-compatible chat wire; capabilities come
from family fallbacks and the derived layer ("Test this provider"), not
curated lists.

@module trustedrouter
]]

local OpenAICompatibleHandler = require("koassistant.api.openai_compatible")
local Constants = require("koassistant.core.constants")

local Handler = OpenAICompatibleHandler:new()

function Handler:getProviderName()
    return "TrustedRouter"
end

function Handler:getProviderKey()
    return "trustedrouter"
end

-- The optional app attribution headers, as sent to OpenRouter and Requesty
function Handler:customizeHeaders(headers, config)
    headers["HTTP-Referer"] = Constants.GITHUB.URL
    headers["X-Title"] = "KOAssistant"
    return headers
end

-- Shared OpenAI-shaped transformer (incl. tool-call extraction) — same parser
-- the custom-provider path uses; no per-provider parser for the community set.
function Handler:getResponseParserKey()
    return "openai"
end

return Handler
