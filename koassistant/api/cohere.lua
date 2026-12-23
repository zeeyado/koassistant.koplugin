local BaseHandler = require("koassistant.api.base")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local json = require("json")
local Defaults = require("koassistant.api.defaults")
local ResponseParser = require("koassistant.api.response_parser")
local DebugUtils = require("koassistant.core.debug_utils")
local ModelConstraints = require("koassistant.request.model_constraints")
local Pictures = require("koassistant.request.pictures")

local CohereHandler = BaseHandler:new()

-- Helper: Check if message has non-empty content
local function hasContent(msg)
    if not msg or not msg.content then return false end
    if type(msg.content) == "string" then
        return msg.content:match("%S") ~= nil
    end
    return true
end

--- Build the request body, headers, and URL without making the API call.
--- @param message_history table: Array of message objects
--- @param config table: Unified config from buildUnifiedRequestConfig
--- @return table: { body = table, headers = table, url = string }
function CohereHandler:buildRequestBody(message_history, config)
    local defaults = Defaults.ProviderDefaults.cohere
    local model = config.model or defaults.model

    local request_body = {
        model = model,
        messages = {},
    }

    if config.system and config.system.text and config.system.text ~= "" then
        table.insert(request_body.messages, {
            role = "system",
            content = config.system.text,
        })
    end

    for _, msg in ipairs(message_history) do
        if msg.role ~= "system" and hasContent(msg) then
            table.insert(request_body.messages, {
                role = msg.role == "assistant" and "assistant" or "user",
                content = Pictures.content(msg, "chat", "cohere", model),
            })
        end
    end

    local api_params = config.api_params or {}
    local default_params = defaults.additional_parameters or {}

    request_body.temperature = api_params.temperature or default_params.temperature or 0.7
    request_body.max_tokens = api_params.max_tokens
        or ModelConstraints.resolveMaxTokens("cohere", model, default_params.max_tokens or 16384)
    request_body.max_tokens = ModelConstraints.clampMaxTokens("cohere", model, request_body.max_tokens)
    -- Model parameter constraints (curated + custom_models.lua)
    request_body = ModelConstraints.apply("cohere", model, request_body)

    local headers = {
        ["Content-Type"] = "application/json",
        ["Authorization"] = "Bearer " .. (config.api_key or ""),
    }

    return {
        body = request_body,
        headers = headers,
        url = config.base_url or defaults.base_url,
        model = model,
        provider = "cohere",
    }
end

function CohereHandler:query(message_history, config)
    if not config or not config.api_key then
        return "Error: Missing API key in configuration"
    end

    local defaults = Defaults.ProviderDefaults.cohere
    local model = config.model or defaults.model

    -- Cohere v2 API uses a similar format to OpenAI
    local request_body = {
        model = model,
        messages = {},
    }

    -- Add system message (preamble) from unified config
    -- Cohere v2 supports system role in messages array
    if config.system and config.system.text and config.system.text ~= "" then
        table.insert(request_body.messages, {
            role = "system",
            content = config.system.text,
        })
    end

    -- Add conversation messages (filter out system role and empty content)
    for _, msg in ipairs(message_history) do
        if msg.role ~= "system" and hasContent(msg) then
            table.insert(request_body.messages, {
                role = msg.role == "assistant" and "assistant" or "user",
                content = Pictures.content(msg, "chat", "cohere", model),
            })
        end
    end

    -- Apply API parameters from unified config
    local api_params = config.api_params or {}
    local default_params = defaults.additional_parameters or {}

    request_body.temperature = api_params.temperature or default_params.temperature or 0.7
    request_body.max_tokens = api_params.max_tokens
        or ModelConstraints.resolveMaxTokens("cohere", model, default_params.max_tokens or 16384)
    request_body.max_tokens = ModelConstraints.clampMaxTokens("cohere", model, request_body.max_tokens)
    -- Model parameter constraints (curated + custom_models.lua)
    request_body = ModelConstraints.apply("cohere", model, request_body)

    -- Check if streaming is enabled
    local use_streaming = config.features and config.features.enable_streaming ~= false

    -- Debug: Print request body
    if config and config.features and config.features.debug then
        DebugUtils.print("Cohere Request Body:", request_body, config)
        print("Streaming enabled:", use_streaming and "yes" or "no")
    end

    local requestBody = BaseHandler.encodeBody(request_body)
    local headers = {
        ["Content-Type"] = "application/json",
        ["Authorization"] = "Bearer " .. config.api_key,
        ["Content-Length"] = tostring(#requestBody),
    }

    local base_url = config.base_url or defaults.base_url

    -- If streaming is enabled, return the background request function
    if use_streaming then
        -- Add stream parameter to request body
        local stream_request_body = json.decode(requestBody)
        stream_request_body.stream = true
        local stream_body = json.encode(stream_request_body)
        headers["Content-Length"] = tostring(#stream_body)
        headers["Accept"] = "text/event-stream"

        return self:backgroundRequest(base_url, headers, stream_body)
    end

    -- Non-streaming mode: use background request for non-blocking UI
    local debug_enabled = config and config.features and config.features.debug

    local response_parser = function(response)
        -- Debug: Print parsed response
        if debug_enabled then
            DebugUtils.print("Cohere Parsed Response:", response, config)
        end

        local parse_success, result, reasoning = ResponseParser:parseResponse(response, "cohere")
        if not parse_success then
            return false, "Error: " .. result
        end

        return true, result, reasoning
    end

    return {
        _background_fn = self:backgroundRequest(base_url, headers, requestBody),
        _non_streaming = true,
        _response_parser = response_parser,
    }
end

return CohereHandler
