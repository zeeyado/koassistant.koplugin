--[[--
OpenRouter API Handler

OpenAI-compatible handler with custom headers required by OpenRouter.

@module openrouter
]]

local OpenAICompatibleHandler = require("koassistant.api.openai_compatible")
local Constants = require("koassistant.core.constants")
local ModelConstraints = require("koassistant.request.model_constraints")

local OpenRouterHandler = OpenAICompatibleHandler:new()

function OpenRouterHandler:getProviderName()
    return "OpenRouter"
end

function OpenRouterHandler:getProviderKey()
    return "openrouter"
end

-- OpenRouter requires HTTP-Referer and X-Title headers
function OpenRouterHandler:customizeHeaders(headers, config)
    headers["HTTP-Referer"] = Constants.GITHUB.URL
    headers["X-Title"] = "KOAssistant"
    return headers
end

-- Whether no later request begins like this one (config.system.one_shot, B728)
local function oneShot(config)
    return type(config.system) == "table" and config.system.one_shot or false
end

-- Claude and OpenAI's models from GPT-5.6 on read back by marks alone here too, and each takes its
-- own maker's. (The mark for the request as a whole is OpenRouter's, below.) Of a one-shot request
-- OpenAI's models keep the system text, as at OpenAI itself; Claude keeps nothing of it.
function OpenRouterHandler:cacheMarks(config, model)
    if ModelConstraints.supportsCapability("openrouter", model, "cache_breakpoints") then
        return "openai", nil, oneShot(config)
    end
    return model:find("^anthropic/claude") and not oneShot(config) and "claude" or nil
end

-- Add web search via :online suffix if enabled
-- OpenRouter uses Exa search ($0.007/request incl. up to 10 results, +$0.001
-- each beyond; 5 results default — price re-verified against OR's server-tool
-- page, campaign T6 2026-08-14)
-- Works with ALL models - no capability check needed
function OpenRouterHandler:customizeRequestBody(body, config, messages)
    -- Prompt caching (campaign T6, probe OR-A/OR-B: $0.0138 → $0.0014 per
    -- reuse on an OR-routed Claude turn): OpenRouter's top-level cache_control
    -- is an AUTO-ADVANCING breakpoint (placed on the last cacheable block,
    -- moves as the chat grows) that OR translates per backend (Anthropic
    -- cache_control, OpenAI prompt_cache_breakpoint, …). Before this we sent
    -- nothing, so every OR-routed Claude/Gemini turn re-paid full input.
    -- Backends without explicit caching ignore it.
    -- Not on a one-shot request (config.system.one_shot, B728): an answer saved
    -- as a result has no later turn, and a cache write is billed above the
    -- input price (a quarter more on a Claude backend; the same probe's first
    -- run: $0.0172).
    -- OpenAI's models from GPT-5.6 on write by themselves, at that price, whatever we leave out:
    -- told to keep what is marked and nothing else.
    if not oneShot(config) then
        body.cache_control = { type = "ephemeral" }
    elseif ModelConstraints.supportsCapability("openrouter", body.model, "cache_breakpoints") then
        body.prompt_cache_options = { mode = "explicit" }
    end
    -- Requests with one session_id land on the endpoint that holds their cache (B285), and
    -- OpenRouter makes the provider's cache key of it: those with another read nothing of theirs.
    -- So it is the chat's, or the text's that goes along, for the next chat about it. An answer
    -- that is saved has none: the next step of a chain begins with its system text alone.
    if not oneShot(config) then
        body.session_id = require("koassistant.request.message_history").cacheKey(messages, config.conversation_id)
    end
    -- Check if web search is enabled (per-action > global)
    local enable_web_search = false
    if config.enable_web_search ~= nil then
        enable_web_search = config.enable_web_search
    elseif config.features and config.features.enable_web_search then
        enable_web_search = true
    end

    -- Append :online suffix to model name
    -- Only if model looks valid (OpenRouter models contain "/" like "anthropic/claude-3")
    if enable_web_search and body.model and body.model:find("/") then
        local effort = ModelConstraints.webSearchEffort(config.features)
        if effort ~= "standard" then
            -- Non-default effort: use the explicit web plugin (the :online suffix is
            -- shorthand for it with defaults and takes no options) so max_results
            -- applies; strip a baked-in suffix to avoid double activation
            body.model = body.model:gsub(":online$", "")
            body.plugins = { {
                id = "web",
                max_results = effort == "light" and 3 or 10,
            } }
        elseif not body.model:match(":online$") then
            -- Avoid double-appending if already has :online
            body.model = body.model .. ":online"
        end
    elseif not enable_web_search and body.model then
        -- Strip a baked-in :online (e.g. saved in a custom model id) when web search is
        -- off — the tool runner forces it off during tool turns, and a lingering suffix
        -- would keep paid Exa search active on every turn.
        body.model = body.model:gsub(":online$", "")
    end

    -- Add reasoning object (OpenRouter auto-translates to backend provider format).
    -- enabled=false disables reasoning on disable-capable backends; effort sets the level.
    local or_reasoning = config.api_params and config.api_params.openrouter_reasoning
    if or_reasoning then
        if or_reasoning.enabled == false then
            body.reasoning = { enabled = false }
        elseif or_reasoning.effort then
            body.reasoning = { effort = or_reasoning.effort }
        end
    end

    return body
end

return OpenRouterHandler
