--[[--
NanoGPT API Handler (community set, model_management_strategy.md "End-state
REVISION 2"; B888). A gateway to several hundred models on the plain
OpenAI-compatible chat wire; capabilities come from family fallbacks and the
derived layer ("Test this provider"), not curated lists.

A model's thinking arrives beside the answer (`reasoning`), which the shared
parser and the stream reader know. Some models are listed twice: the id that
ends in ":thinking" thinks first, the plain one may not.

The same key and address serve NanoGPT's monthly plan and prepaid credit. Send
no `cache_control` here: its docs (2026-12-24) say such a mark takes a request
out of the plan and charges the credit.

@module nanogpt
]]

local OpenAICompatibleHandler = require("koassistant.api.openai_compatible")

local Handler = OpenAICompatibleHandler:new()

function Handler:getProviderName()
    return "NanoGPT"
end

function Handler:getProviderKey()
    return "nanogpt"
end

-- Shared OpenAI-shaped transformer (incl. tool-call extraction), as for the
-- rest of the community set.
function Handler:getResponseParserKey()
    return "openai"
end

return Handler
