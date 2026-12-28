--[[--
Custom OpenAI-Compatible Handler

Generic handler for user-defined providers that follow the OpenAI API format.
Supports optional authentication (for local servers like LM Studio) and
max_completion_tokens for newer OpenAI-style models.

@module custom_openai
]]

local ConfigHelper = require("koassistant.core.config_helper")
local OpenAICompatibleHandler = require("koassistant.api.openai_compatible")
local ModelConstraints = require("koassistant.request.model_constraints")

local CustomOpenAIHandler = OpenAICompatibleHandler:new()

function CustomOpenAIHandler:getProviderName()
    return "Custom Provider"
end

function CustomOpenAIHandler:getProviderKey()
    return "custom"
end

--- Every custom provider shares this handler, so the static key above cannot
--- identify one. Capability data (ceilings in _max_output_tokens, user layers in
--- custom_models.lua) is keyed by the RUNTIME id `custom_<slug>` — which arrives
--- on config.provider (koassistant/request/gpt_query.lua matches it against
--- features.custom_providers[].id). Without this, no ceiling and no user
--- override could ever resolve for a custom provider.
function CustomOpenAIHandler:getConstraintsKey(config)
    local id = config and config.provider
    if type(id) == "string" and id ~= "" then return id end
    return self:getProviderKey()
end

-- Custom providers require base_url, not api_key
function CustomOpenAIHandler:validateConfig(config)
    if not config or not config.base_url or config.base_url == "" then
        return false, "Error: Missing base URL for custom provider"
    end
    return true
end

-- An address may be typed as its server's maker writes it
function CustomOpenAIHandler:customizeUrl(url, _config)
    return ConfigHelper.serverChatUrl(url)
end

-- API key is optional for local servers like LM Studio
function CustomOpenAIHandler:customizeHeaders(headers, config)
    if not config.api_key or config.api_key == "" then
        headers["Authorization"] = nil
    end
    -- A custom provider pointed at opencode.ai (users who added OpenCode by
    -- hand before the built-in landed, #107) gets the header OpenCode requires;
    -- wire correctness for a documented protocol, never sent to any other host.
    local url = ConfigHelper.serverChatUrl(config.base_url) or ""
    local cid = config.conversation_id
    if type(cid) == "string" and cid ~= "" and url:match("^https?://opencode%.ai/") then
        headers["x-opencode-session"] = cid
    end
    return headers
end

-- Handle max_completion_tokens for newer OpenAI models (the reasoning setting is
-- the shared base's)
function CustomOpenAIHandler:customizeRequestBody(body, config)
    -- Newer OpenAI models use max_completion_tokens instead of max_tokens
    if body.max_tokens and ModelConstraints.usesMaxCompletionTokens(body.model, self:getConstraintsKey(config)) then
        body.max_completion_tokens = body.max_tokens
        body.max_tokens = nil
    end
    return OpenAICompatibleHandler.customizeRequestBody(self, body, config)
end

-- Use "openai" parser for maximum compatibility
function CustomOpenAIHandler:getResponseParserKey()
    return "openai"
end

-- Support R1-style reasoning models that users might run locally
function CustomOpenAIHandler:supportsReasoningExtraction()
    return true
end

return CustomOpenAIHandler
