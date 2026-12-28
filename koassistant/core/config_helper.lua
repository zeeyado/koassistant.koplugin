local Defaults = require("koassistant.api.defaults")
local ModelConstraints = require("koassistant.request.model_constraints")

local ConfigHelper = {}

-- configuration.lua's provider, recorded once by main.lua at load, so every
-- reader of the main provider resolves it the same way (B462).
local file_provider = nil

--- Record configuration.lua's provider (main.lua, once at load).
function ConfigHelper.setFileProvider(provider)
    file_provider = provider
end

--- THE main chat provider: the one picked in Settings, else configuration.lua's,
--- else Anthropic. main.lua's settings sync and the image button's gates read it.
function ConfigHelper.mainProvider(features)
    return (type(features) == "table" and features.provider) or file_provider or "anthropic"
end

-- configuration.lua's provider_settings, recorded once by main.lua at load,
-- for a reader of a provider's address that has only the settings (chatUrl)
local file_provider_settings = nil

--- Record configuration.lua's provider_settings (main.lua, once at load).
function ConfigHelper.setFileProviderSettings(provider_settings)
    file_provider_settings = type(provider_settings) == "table" and provider_settings or nil
end

-- The Ollama server picked on its page (the row Server), as a chat
-- address (nil without one): Settings UI > configuration.lua > default
local function ollamaServerUrl(features)
    local eps = type(features) == "table" and features.ollama_endpoints
    if type(eps) == "table" and type(eps.active) == "string" and eps.active ~= "" then
        return eps.active .. "/api/chat"
    end
end

--- The reader's own address for a built-in provider: the Ollama server picked
--- on its page, else configuration.lua's base_url; nil without one. With
--- one a provider's Region setting decides nothing.
function ConfigHelper.ownAddress(provider, features)
    local url = provider == "ollama" and ollamaServerUrl(features) or nil
    if url then return url end
    local own = file_provider_settings and file_provider_settings[provider]
    own = type(own) == "table" and own.base_url
    return type(own) == "string" and own ~= "" and own or nil
end

--- The address a built-in provider's chat requests go to, read from the
--- settings alone (B851: an image request to a provider with no image request
--- of its own goes to the same server): the reader's own address for it
--- (ownAddress), else the shipped one, through the handler's own URL hook
--- (Z.AI, Qwen and Kimi pick the host from the Region setting; an address of the
--- reader's own is left as it is). The order is mergeWithDefaults' and the
--- handlers'. nil for an id that is no built-in provider.
function ConfigHelper.chatUrl(provider, features)
    local defaults = type(provider) == "string" and Defaults.ProviderDefaults[provider]
    if not defaults then return nil end
    local override = ConfigHelper.ownAddress(provider, features)
    local url = override or defaults.base_url
    local ok, handler = pcall(require, "koassistant.api." .. provider)
    if ok and type(handler) == "table" and type(handler.customizeUrl) == "function" then
        local hooked = handler:customizeUrl(url, { base_url = override, features = features or {} })
        if type(hooked) == "string" and hooked ~= "" then url = hooked end
    end
    return type(url) == "string" and url ~= "" and url or nil
end

--- The address the chat requests to a server of the reader's own go to, made
--- from the one they typed (B1125): services and servers write theirs in
--- many ways, and all of these come out as the same one:
---   192.168.1.20:1234 · http://192.168.1.20:1234/ · http://192.168.1.20:1234/v1 ·
---   http://192.168.1.20:1234/v1/chat/completions
--- Without "http://" or "https://" it is https, and http for a number address, a
--- computer's bare name (localhost, desktop:1234) and a .local one: a server at
--- home. Without a path it is /v1/chat/completions; a path that ends in a version
--- (/v1, /openai/v4, /v1beta) gets /chat/completions added. Any other path goes
--- out as typed: a server may take its questions at an address of another name
--- (.../invocations, .../openai). What follows a "?" stays at the end. What is
--- typed is what is stored: whoever sends something there asks this (the router,
--- the handler, the list of its models and the test, the pictures). Asked again it
--- changes nothing. Pure.
--- @param typed string|nil
--- @return string|nil the address; `typed` as it is where it names no server
function ConfigHelper.serverChatUrl(typed)
    if type(typed) ~= "string" then return typed end
    local url = typed:match("^%s*(.-)%s*$")
    local scheme, rest = url:match("^(%a[%w+.-]*)://(.*)$")
    rest = rest or url
    local query
    rest, query = rest:match("^([^?]*)(.*)$")
    local host, path = rest:match("^([^/]*)(.*)$")
    if host == "" then return typed end
    if not scheme then
        local name = host:gsub(":%d+$", ""):lower()
        local at_home = name:match("^%[.*%]$") or name:match("^%d+%.%d+%.%d+%.%d+$")
            or not name:find(".", 1, true) or name:match("%.local$")
        scheme = at_home and "http" or "https"
    end
    local bare = path:gsub("/+$", "")
    if bare == "" then
        path = "/v1/chat/completions"
    elseif bare:match("/[vV]%d[%w.]*$") then
        path = bare .. "/chat/completions"
    end
    return scheme:lower() .. "://" .. host .. path .. query
end

function ConfigHelper:mergeWithDefaults(config, provider)
    if not config then return nil end

    -- Deep copy the config to avoid modifying the original
    local merged = {}
    for k, v in pairs(config) do
        merged[k] = type(v) == "table" and self:deepCopy(v) or v
    end

    -- Get provider, falling back to default
    provider = provider or merged.provider or "anthropic"
    local defaults = Defaults.ProviderDefaults[provider]

    -- For custom providers (not in built-in defaults), just return merged config
    -- The custom provider will be handled by gpt_query.lua with custom_openai handler
    if not defaults then
        merged.provider = provider
        merged.provider_settings = merged.provider_settings or {}
        merged.provider_settings[provider] = merged.provider_settings[provider] or {}
        merged._is_custom_provider = true  -- Flag for validation
        return merged
    end
    
    -- Ensure provider settings exist
    merged.provider = provider
    merged.provider_settings = merged.provider_settings or {}
    merged.provider_settings[provider] = merged.provider_settings[provider] or {}
    
    -- Merge with defaults
    local provider_settings = merged.provider_settings[provider]
    -- A base_url present before the merge is the user's own (configuration.lua);
    -- the loop below fills the slot with the shipped default otherwise.
    local override_url = provider_settings.base_url
    for k, v in pairs(defaults) do
        if k == "additional_parameters" then
            provider_settings[k] = provider_settings[k] or {}
            for param_k, param_v in pairs(v) do
                provider_settings[k][param_k] = provider_settings[k][param_k] or param_v
            end
        else
            provider_settings[k] = provider_settings[k] or v
        end
    end
    
    -- Handle top-level model override
    if merged.model then
        merged.provider_settings[provider].model = merged.model
    end

    -- Ollama GUI server endpoint (Settings UI > configuration.lua > default):
    -- the list behind the row Server stores a normalized ROOT url in
    -- features.ollama_endpoints.active; the chat path is appended here so the
    -- handler and every wire consumer see one canonical base_url.
    if provider == "ollama" then
        local gui_url = ollamaServerUrl(merged.features)
        if gui_url then
            provider_settings.base_url = gui_url
            override_url = gui_url
            merged.base_url = nil  -- re-propagated below from the GUI value
        end
    end

    -- Propagate a provider-specific base_url OVERRIDE to top-level for handler access.
    -- Handlers read config.base_url, not config.provider_settings[provider].base_url,
    -- and fall back to their own default when it is nil.
    -- This allows configuration.lua to set per-provider base_url overrides.
    -- Never the shipped default: a set config.base_url is an override to the
    -- handlers, and Z.AI, Qwen and Kimi then skip their region setting.
    if not merged.base_url and override_url then
        merged.base_url = override_url
    end

    return merged
end

--- How long an answer a request to a model asks for where neither the action nor the
--- reader names a length, from the settings alone (configuration.lua's among them).
--- @return number|nil tokens
function ConfigHelper.answerBudget(provider, model, features)
    local merged = ConfigHelper:mergeWithDefaults({ provider = provider, model = model,
        provider_settings = file_provider_settings })
    return ModelConstraints.effectiveMaxTokens(provider, model,
        { features = features, provider_settings = merged.provider_settings })
end

--- The model id a request is recorded under (chat history, artifact metadata):
--- the one the wire carries, through the same resolver every size guard uses
--- (audit B3). The old read consulted provider_settings[provider].model first,
--- a slot no handler reads (the merge copies the top-level model INTO it, never
--- out of it), so a configuration.lua entry there was recorded while the wire
--- sent something else.
function ConfigHelper:getModelInfo(config)
    if not config then return "default" end
    return ModelConstraints.dispatchModel(config) or "default"
end

--- Resolve the active provider from a config (robust to the various shapes).
--- @param config table
--- @return string|nil provider id
function ConfigHelper:getProvider(config)
    if not config then return nil end
    return config.provider
        or config.default_provider
        or (config.features and config.features.provider)
end

--- Whether web search can actually run for the config's active provider/model.
--- Used to gate the web-search toggles in the UI (input dialog + chat viewer).
--- @param config table
--- @return boolean
function ConfigHelper:supportsWebSearch(config)
    local provider = self:getProvider(config)
    if not provider then return false end
    -- Resolve model against the resolved provider (getModelInfo keys on config.provider)
    local model = (config.provider_settings and config.provider_settings[provider]
            and config.provider_settings[provider].model)
        or config.model
        or (Defaults.ProviderDefaults[provider] and Defaults.ProviderDefaults[provider].model)
    return ModelConstraints.supportsWebSearch(provider, model)
end

--- Friendly list of web-search-capable providers (for UI messages). Single source.
--- @return string
function ConfigHelper:getWebSearchProvidersLabel()
    return ModelConstraints.getWebSearchProvidersLabel()
end

-- Deep copy with circular reference detection
-- Keys that should be passed through as-is (contain complex/circular objects):
local SKIP_DEEP_COPY = {
    selection_data = true,  -- KOReader geometry objects (sboxes, pboxes)
    _rerun_action = true,   -- Action objects for re-execution
    _rerun_ui = true,       -- UI objects for re-execution
    _rerun_plugin = true,   -- Plugin objects for re-execution
    _source_widget = true,  -- the dictionary popup a local action came from (its whole widget graph)
}

--- Normalize a user-entered local-server address to a root URL: trimmed,
--- scheme defaulted to http, trailing slashes and a pasted /api/chat path
--- stripped. "192.168.1.20:11434" -> "http://192.168.1.20:11434".
--- Returns nil for empty/unusable input.
function ConfigHelper.normalizeServerUrl(input)
    if type(input) ~= "string" then return nil end
    local url = input:gsub("^%s+", ""):gsub("%s+$", "")
    if url == "" then return nil end
    if not url:find("://", 1, true) then
        url = "http://" .. url
    end
    url = url:gsub("/+$", "")
    url = url:gsub("/api/chat$", ""):gsub("/+$", "")
    local host = url:match("^https?://([^/]+)")
    if not host or host == "" then return nil end
    return url
end

function ConfigHelper:deepCopy(t, seen)
    if type(t) ~= "table" then return t end

    -- Initialize seen table on first call
    seen = seen or {}

    -- Detect circular reference
    if seen[t] then
        return seen[t]  -- Return already-copied table
    end

    local copy = {}
    seen[t] = copy  -- Mark as seen before recursing

    for k, v in pairs(t) do
        -- Skip known complex objects
        if SKIP_DEEP_COPY[k] then
            copy[k] = v  -- Pass through as-is
        elseif type(v) == "table" then
            copy[k] = self:deepCopy(v, seen)
        else
            copy[k] = v
        end
    end
    return copy
end

function ConfigHelper:validate(config)
    if not config then
        return false, "No configuration found"
    end

    local provider = config.provider
    if not provider then
        return false, "No provider specified in configuration"
    end

    -- Accept both built-in providers and custom providers (flagged in mergeWithDefaults)
    if not Defaults.ProviderDefaults[provider] and not config._is_custom_provider then
        return false, "Unsupported provider: " .. provider
    end

    return true
end

--- The domain a request carries, read from the system text it was built with
--- and never from the setting: an action can leave the domain out or pin its
--- own, a book can have its own, the Quick preset can drop it. Pure but for
--- the domains it lists.
--- @return string|nil|false the id of the domain whose text the request holds
---   ("custom" when no domain has that text any more), nil when it holds none,
---   false when the config has no system text to read (the caller falls back
---   to the setting)
function ConfigHelper.domainSent(config)
    local system = type(config) == "table" and config.system
    if type(system) ~= "table" or type(system.components) ~= "table" then return false end
    local text = system.components.domain
    if type(text) ~= "string" or text == "" then return nil end
    local features = config.features or {}
    local ok, DomainLoader = pcall(require, "koassistant.prompts.domain_loader")
    if ok and type(DomainLoader) == "table" and DomainLoader.getAllDomains then
        local ok_all, all = pcall(DomainLoader.getAllDomains, features.custom_domains or {})
        if ok_all and type(all) == "table" then
            -- the setting's own domain first (two domains can hold one text),
            -- then the first by id, so the answer does not depend on table order
            local preferred = features.selected_domain
            if preferred and type(all[preferred]) == "table" and all[preferred].context == text then
                return preferred
            end
            local found
            for id, domain in pairs(all) do
                if type(domain) == "table" and domain.context == text
                        and (found == nil or tostring(id) < tostring(found)) then
                    found = id
                end
            end
            if found then return found end
        end
    end
    return "custom"
end

-- Build debug info snapshot from config for message storage
-- This is stored with messages so debug shows what was USED, not current settings
function ConfigHelper:buildDebugInfo(config)
    if not config then return nil end
    local features = config.features or {}
    local provider = config.provider or config.default_provider or "unknown"

    -- The model the request went to, as the chat's own record has it: where
    -- none was picked, `config.model` is empty and the provider's default went
    local model = ConfigHelper:getModelInfo(config)

    -- Get temperature
    local temp = features.default_temperature or 0.7
    if config.api_params and config.api_params.temperature then
        temp = config.api_params.temperature
    end

    -- What the request carried, where its own system text says so: the
    -- reader's settings named a domain that an action left out, and the
    -- global behavior under an action's own (the maintainer, 2026-11-21: "if a
    -- user wants to make sure that e.g an x ray chat used the domain")
    local system = type(config.system) == "table" and config.system or nil
    local sent = ConfigHelper.domainSent(config)
    local domain
    if sent == false then domain = features.selected_domain else domain = sent end
    local debug_info = {
        provider = provider,
        model = model,
        temperature = temp,
        behavior = (system and system.behavior_id) or features.selected_behavior or "standard",
        domain = domain,
        -- the book's Background note went along (it follows the domain unless an action says otherwise)
        background = (system and type(system.components) == "table"
            and system.components.book_background ~= nil) or nil,
    }

    -- Add reasoning info based on provider
    if provider == "anthropic" and config.api_params and config.api_params.thinking then
        if config.api_params.thinking.type == "adaptive" then
            debug_info.reasoning = {
                type = "anthropic_adaptive",
                effort = config.api_params.output_config and config.api_params.output_config.effort or "high",
            }
        else
            debug_info.reasoning = {
                type = "anthropic",
                budget = config.api_params.thinking.budget_tokens,
            }
        end
    elseif provider == "openai" and config.api_params and config.api_params.reasoning then
        debug_info.reasoning = {
            type = "openai",
            effort = config.api_params.reasoning.effort,
        }
    elseif provider == "gemini" and config.api_params and config.api_params.thinking_level then
        debug_info.reasoning = {
            type = "gemini",
            level = config.api_params.thinking_level,
        }
    elseif provider == "deepseek" then
        if ModelConstraints.supportsCapability("deepseek", model, "reasoning") then
            debug_info.reasoning = {
                type = "deepseek",
            }
        end
    end

    return debug_info
end

return ConfigHelper