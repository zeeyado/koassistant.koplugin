local BaseHandler = require("koassistant.api.base")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local json = require("json")
local Defaults = require("koassistant.api.defaults")
local ResponseParser = require("koassistant.api.response_parser")
local ModelConstraints = require("koassistant.request.model_constraints")
local Pictures = require("koassistant.request.pictures")
local DebugUtils = require("koassistant.core.debug_utils")

local GeminiHandler = BaseHandler:new()

--- Google's default content filter blocks answers about violent or sexual
--- passages in books (finishReason SAFETY, no parts). Least strict = the four
--- adjustable categories off for this plugin's requests; Provider default
--- sends nothing (nil). Settings > Advanced > Provider Settings > Content
--- Filter, mirrored in the Gemini model menu (parity audit F060, 2026-09-07);
--- the setting's one reader is Constants.leastStrictFilter.
--- One copy: chat requests and image requests (koassistant/images) read it.
function GeminiHandler.safetySettings(features)
    if not require("koassistant.core.constants").leastStrictFilter(features) then return nil end
    return {
        { category = "HARM_CATEGORY_SEXUALLY_EXPLICIT", threshold = "BLOCK_NONE" },
        { category = "HARM_CATEGORY_HATE_SPEECH", threshold = "BLOCK_NONE" },
        { category = "HARM_CATEGORY_HARASSMENT", threshold = "BLOCK_NONE" },
        { category = "HARM_CATEGORY_DANGEROUS_CONTENT", threshold = "BLOCK_NONE" },
    }
end

-- Build the full Gemini API URL with model name
-- @param base_url string: Base URL (without model)
-- @param model string: Model name
-- @param streaming boolean: Whether to use streaming endpoint
-- @return string: Full URL
local function buildGeminiUrl(base_url, model, streaming)
    local endpoint = streaming and ":streamGenerateContent" or ":generateContent"
    local url = base_url .. "/" .. model .. endpoint
    if streaming then
        url = url .. "?alt=sse"
    end
    return url
end

-- Helper: Check if message has non-empty content
local function hasContent(msg)
    if not msg then return false end
    if type(msg.parts) == "table" then
        return #msg.parts > 0
    end
    if not msg.content then return false end
    if type(msg.content) == "string" then
        return msg.content:match("%S") ~= nil
    end
    return true
end

-- Gemini only accepts "user" and "model"; function response turns also use "user"
local function geminiRole(role)
    if role == "assistant" or role == "model" then
        return "model"
    end
    return "user"
end

--- Build the request body, headers, and URL without making the API call.
--- This is used by the test inspector to see exactly what would be sent.
--- @param message_history table: Array of message objects
--- @param config table: Unified config from buildUnifiedRequestConfig
--- @return table: { body = table, headers = table, url = string }
function GeminiHandler:buildRequestBody(message_history, config)
    local defaults = Defaults.ProviderDefaults.gemini
    local model = config.model or defaults.model

    -- Build request body using unified config
    local request_body = {
        contents = {},
    }

    -- The content filter per the Content Filter setting (nil = Google's own)
    request_body.safetySettings = GeminiHandler.safetySettings(config.features)

    -- Add system instruction from unified config (Gemini's native approach)
    if config.system and config.system.text and config.system.text ~= "" then
        request_body.system_instruction = {
            parts = {{ text = config.system.text }}
        }
    end

    -- Add conversation messages (filter out system role and empty content)
    -- Gemini uses "model" role instead of "assistant" and parts format
    for _, msg in ipairs(message_history) do
        if msg.role ~= "system" and hasContent(msg) then
            local parts = msg.parts
            if type(parts) ~= "table" then
                parts = Pictures.content(msg, "gemini", "gemini", model)
                if type(parts) ~= "table" then parts = {{ text = parts }} end
            end
            table.insert(request_body.contents, {
                role = geminiRole(msg.role),
                parts = parts,
            })
        end
    end

    -- Apply API parameters via generationConfig (Gemini's native approach)
    local api_params = config.api_params or {}
    local default_params = defaults.additional_parameters or {}

    -- Check if thinking will be enabled (affects default max_tokens)
    -- Gemini 3: thinkingLevel from settings
    local thinking_enabled = api_params.thinking_level and
                             ModelConstraints.supportsCapability("gemini", model, "thinking")

    -- Gemini 2.5: thinkingBudget from settings (-1=dynamic, 0=disabled, 128-24576=specific)
    -- Gemini 2.5 thinks by default even when reasoning toggle is off (budget nil → dynamic).
    -- Budget compensation must always apply unless thinking is explicitly disabled (budget = 0).
    local has_budget_support = ModelConstraints.supportsCapability("gemini", model, "thinking_budget")
    local thinking_budget = api_params.thinking_budget  -- may be nil, 0, -1, or 128-24576
    if has_budget_support and thinking_budget ~= 0 then
        thinking_enabled = true
    end

    -- Default via the ceiling-aware resolver (raise-where-known, item 27):
    -- gemini-3.x/2.5 resolve to 32768 (thinking tokens count toward
    -- maxOutputTokens); unknown/fetched models keep 16384.
    local max_tokens = api_params.max_tokens
        or ModelConstraints.resolveMaxTokens("gemini", model, default_params.max_tokens or 16384)

    -- Gemini 2.5: thinking tokens share the maxOutputTokens budget.
    -- Double maxOutputTokens to compensate; the clamp below caps the result.
    if has_budget_support and thinking_enabled then
        max_tokens = max_tokens * 2
    end
    -- Clamp last, against the real ceiling: covers explicit action pins (X-Ray's
    -- 65536) AND the doubling above, instead of the old hardcoded 65536 literal
    -- which ignored both the ceiling table and any custom_models.lua override.
    max_tokens = ModelConstraints.clampMaxTokens("gemini", model, max_tokens)

    request_body.generationConfig = {
        temperature = api_params.temperature or default_params.temperature or 0.7,
        maxOutputTokens = max_tokens,
    }

    -- Build thinkingConfig
    -- Gemini REST API uses camelCase: generationConfig.thinkingConfig
    -- Gemini 3 uses thinkingLevel (LOW/MEDIUM/HIGH/MINIMAL)
    -- Gemini 2.5 uses thinkingBudget (0=off, -1=dynamic, 128-24576=specific)
    local adjustments = {}

    -- Model parameter constraints (curated + custom_models.lua), under Gemini's
    -- own key names (temperature, maxOutputTokens)
    local constrained
    request_body.generationConfig, constrained = ModelConstraints.apply("gemini", model, request_body.generationConfig)
    for param, adj in pairs(constrained) do adjustments[param] = adj end

    -- Google deprecated temperature/topP/topK for every Gemini 3 model (changelog
    -- 2026-07-21: "remove these parameters from all requests"); still accepted
    -- (recheck 2026-10-08), so this is ahead of the refusal, as on Anthropic.
    if ModelConstraints.supportsCapability("gemini", model, "no_sampling_params") then
        if request_body.generationConfig.temperature ~= nil then
            adjustments.temperature = {
                from = request_body.generationConfig.temperature,
                to = nil,
                reason = "Gemini 3 models no longer take sampling params",
            }
            request_body.generationConfig.temperature = nil
        end
        request_body.generationConfig.topP = nil
        request_body.generationConfig.topK = nil
    end

    if api_params.thinking_level and
       ModelConstraints.supportsCapability("gemini", model, "thinking") then
        -- Gemini 3: thinkingLevel
        request_body.generationConfig.thinkingConfig = {
            thinkingLevel = api_params.thinking_level:upper(),
            includeThoughts = true,
        }
    elseif has_budget_support then
        -- Gemini 2.5: thinkingBudget
        if thinking_budget == 0 then
            -- Explicitly disabled
            request_body.generationConfig.thinkingConfig = {
                thinkingBudget = 0,
            }
        elseif thinking_budget then
            -- Enabled: specific budget or dynamic (-1)
            request_body.generationConfig.thinkingConfig = {
                thinkingBudget = thinking_budget,
                includeThoughts = true,
            }
        else
            -- No thinking_budget in api_params (backward compat / direct API calls):
            -- default to dynamic thinking with thoughts exposed
            request_body.generationConfig.thinkingConfig = {
                thinkingBudget = -1,
                includeThoughts = true,
            }
        end
    elseif ModelConstraints.supportsCapability("gemini", model, "thinking") then
        -- No reasoning decision to send (send_nothing: the model runs at its
        -- API default) — but STILL ask for thought summaries. includeThoughts
        -- is display-only: it cannot change whether or how much the model
        -- thinks, so it sits inside the send_nothing carve-out, exactly like
        -- anthropic_request.lua's display="summarized". Without it a Gemini
        -- 3.x request that thinks hard (device round: ~2800 thinking tokens on
        -- a merge) streamed as pure silence, while the same model via
        -- OpenRouter streamed its reasoning — OpenRouter needs no opt-in.
        request_body.generationConfig.thinkingConfig = { includeThoughts = true }
    elseif api_params.thinking_level then
        -- thinking_level set but model doesn't support it
        adjustments.thinking_skipped = {
            reason = "model " .. model .. " does not support thinking"
        }
    end

    -- Add Google Search grounding if enabled
    -- Logic: per-action override > global setting (same pattern as Anthropic)
    local enable_web_search = false
    if config.enable_web_search ~= nil then
        -- Per-action override (true = force on, false = force off)
        enable_web_search = config.enable_web_search
    elseif config.features and config.features.enable_web_search then
        -- Global setting
        enable_web_search = true
    end

    local tools = {}

    -- Book-tool function declarations (provider-neutral config.tools = { specs, mode }).
    if config.tools
       and type(config.tools.specs) == "table"
       and #config.tools.specs > 0 then
        -- Gemini rejects OBJECT schemas with empty properties ("parameters.properties:
        -- should be non-empty for OBJECT type") — gather mode's no-arg `done` tool has
        -- exactly that shape. Omit `parameters` for such specs (Google's documented
        -- no-arg pattern); other specs pass through verbatim. Anthropic/OpenAI keep the
        -- empty object (Anthropic requires input_schema; OpenAI documents it).
        local declarations = {}
        for _idx, spec in ipairs(config.tools.specs) do
            local params = spec.parameters
            if type(params) == "table" and type(params.properties) == "table"
                and next(params.properties) == nil then
                declarations[#declarations + 1] = {
                    name = spec.name,
                    description = spec.description,
                }
            else
                declarations[#declarations + 1] = spec
            end
        end
        table.insert(tools, {
            functionDeclarations = declarations,
        })
        -- a model that refuses a forced call gets AUTO (no_forced_tool_choice)
        local tool_mode = config.tools.mode or "AUTO"
        if tool_mode == "ANY" and ModelConstraints.supportsCapability("gemini", model, "no_forced_tool_choice") then
            tool_mode = "AUTO"
        end
        request_body.toolConfig = {
            functionCallingConfig = {
                mode = tool_mode,
            },
        }
    end

    if enable_web_search then
        if ModelConstraints.supportsCapability("gemini", model, "google_search") then
            table.insert(tools, { googleSearch = {} })  -- Empty object enables Google Search
        else
            adjustments.web_search_skipped = {
                reason = "model " .. model .. " does not support Google Search"
            }
        end
    end

    if #tools > 0 then
        request_body.tools = tools
    end

    local headers = {
        ["Content-Type"] = "application/json",
        ["x-goog-api-key"] = config.api_key or "",
    }

    local base_url = config.base_url or defaults.base_url
    local url = buildGeminiUrl(base_url, model, false)

    return {
        body = request_body,
        headers = headers,
        url = url,
        model = model,
        provider = "gemini",
        adjustments = adjustments,  -- Include for test inspector visibility
    }
end

function GeminiHandler:query(message_history, config)
    if not config or not config.api_key then
        return "Error: Missing API key in configuration"
    end

    -- Use buildRequestBody to construct the request (single source of truth)
    local built = self:buildRequestBody(message_history, config)
    local request_body = built.body
    local model = built.model
    local adjustments = built.adjustments

    -- Check if streaming is enabled
    local use_streaming = config.features and config.features.enable_streaming ~= false

    -- Debug: Print request body and adjustments
    if config and config.features and config.features.debug then
        if adjustments and next(adjustments) then
            ModelConstraints.logAdjustments("Gemini", adjustments)
        end
        DebugUtils.print("Gemini Request Body:", request_body, config)
        print("Streaming enabled:", use_streaming and "yes" or "no")
        print("Model:", model)
    end

    local requestBody = BaseHandler.encodeBody(request_body)

    -- Use header-based authentication (more secure than query param)
    local headers = {
        ["Content-Type"] = "application/json",
        ["x-goog-api-key"] = config.api_key,
        ["Content-Length"] = tostring(#requestBody),
    }

    local defaults = Defaults.ProviderDefaults.gemini
    local base_url = config.base_url or defaults.base_url

    -- If streaming is enabled, return the background request function
    if use_streaming then
        local stream_url = buildGeminiUrl(base_url, model, true)
        headers["Accept"] = "text/event-stream"

        return self:backgroundRequest(stream_url, headers, requestBody)
    end

    -- Non-streaming mode: use background request for non-blocking UI
    local url = buildGeminiUrl(base_url, model, false)
    local debug_enabled = config and config.features and config.features.debug

    local response_parser = function(response)
        -- Debug: Print parsed response
        if debug_enabled then
            DebugUtils.print("Gemini Parsed Response:", response, config)
        end

        local parse_success, result, reasoning, web_search_used = ResponseParser:parseResponse(response, "gemini")
        if not parse_success then
            return false, "Error: " .. result
        end

        return true, result, reasoning, web_search_used
    end

    return {
        _background_fn = self:backgroundRequest(url, headers, requestBody),
        _non_streaming = true,
        _response_parser = response_parser,
    }
end

return GeminiHandler
