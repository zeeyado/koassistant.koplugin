--[[
The plugin as the pages behind Settings → Model & Keys ask it (koassistant/ui/provider_pages.lua):
main.lua's OWN methods about providers, their models, tiers and keys, cut from its text, over
settings in memory. Nothing reaches the network: a provider's list asked for, a model tested or
its facts read is written down instead. The keys file is a stand-in, never the reader's own.

    local ProviderPlugin = require("provider_plugin")   -- after mock_koreader, and the recorder
    local plugin = ProviderPlugin.new({ provider = "anthropic", api_keys = { anthropic = "…" } })
    plugin.data.features        -- what is stored
    plugin.asked                -- { { "testModel", "anthropic", "claude-…", {…} }, … }
    ProviderPlugin.keysFile({ gemini = "…" })           -- what apikeys.lua holds
    ProviderPlugin.done()       -- what it stood in for goes back

`ProviderPlugin.methods()` is the class alone, for a stand-in plugin with settings of its own.
]]

local PLUGIN_DIR = debug.getinfo(1, "S").source:match("@?(.*)/tests/lib/[^/]+$") or "."

local ProviderPlugin = {}

local METHODS = {
    "getCurrentProvider", "getCurrentModel", "getCustomModels", "saveCustomModel", "removeCustomModels", "isCustomModel",
    "getTierOverride", "setTierOverride", "clearTierOverrides", "hasTierOverrides", "getGlobalTierPin", "setGlobalTierPin",
    "getOllamaEndpoints", "ollamaRootUrl", "getOllamaCachedModels", "recordOllamaModelPick", "getOllamaContextPref",
    "setOllamaContextPref", "ollamaContextLabel", "buildOllamaContextMenu", "showOllamaServerManager",
    "getProviderDescriptor", "providerSupportsFetch", "pickableModels",
    "getCustomProviders", "getCustomProvider", "isCustomProvider", "getProviderDisplayName", "isProviderConfigured",
    "hasAnyRealApiKey", "generateCustomProviderId", "saveCustomProvider", "updateCustomProvider", "removeCustomProvider",
    "getUserDefaultModel", "setUserDefaultModel", "clearUserDefaultModel", "getEffectiveDefaultModel",
    "refreshTouchMenu", "switchModel", "useProvider", "offerKey", "testModelInUse",
    "buildModelPage", "buildProvidersPage", "buildGlobalTierMenu", "buildProviderMenu", "buildModelMenu",
    "showAddCustomProviderDialog", "showApiKeyDialog", "showQuickSettingsPopup",
}

--- What sends a request in the plugin
ProviderPlugin.REQUESTS = { "testModel", "startFetchModels", "refreshOllamaModels", "fetchDerivedModelCaps", "readStatedFacts" }

--- main.lua's methods, by name. The widgets they show are those loaded now (the recorder's).
function ProviderPlugin.methods()
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = f:read("*a")
    f:close()
    local chunk = { "local UIManager, InfoMessage, Notification, MultiInputDialog, T, _, Screen = ...\nlocal AskGPT = {}\n",
        (assert(src:match("\n(AskGPT%.OLLAMA_CONTEXT_CHOICES = [^\n]+\n)"), "main.lua: no OLLAMA_CONTEXT_CHOICES")) }
    for _idx, name in ipairs(METHODS) do
        local from = assert(src:find("\nfunction AskGPT:" .. name .. "(", 1, true), "main.lua has no AskGPT:" .. name)
        local _from, to = src:find("\nend\n", from, true)
        chunk[#chunk + 1] = src:sub(from + 1, to)
    end
    chunk[#chunk + 1] = "return AskGPT"
    return assert(load(table.concat(chunk), "=main.lua (cut)"))(require("ui/uimanager"), require("ui/widget/infomessage"),
        require("ui/widget/notification"), require("ui/widget/multiinputdialog"), require("ffi/util").template,
        require("koassistant.core.gettext"),
        { getWidth = function() return 1072 end, getHeight = function() return 1448 end })
end

local found  -- what this file's caller found

--- What apikeys.lua holds from here on (nothing at first)
function ProviderPlugin.keysFile(keys)
    if not found then
        local Overrides = require("koassistant.request.model_overrides")
        found = { keys = package.loaded.apikeys or false, tiers = Overrides._gui_tiers or false, pins = Overrides._global_tier_pins or false }
    end
    package.loaded.apikeys = keys or {}
end

--- @param features table  the settings as they are stored
function ProviderPlugin.new(features)
    ProviderPlugin.keysFile({})
    local Overrides = require("koassistant.request.model_overrides")
    local plugin = { data = { features = features or {} }, asked = {}, configuration = {}, flushed = 0 }
    plugin.settings = {
        readSetting = function(_s, key) return plugin.data[key] end,
        saveSetting = function(_s, key, value) plugin.data[key] = value end,
        flush = function() plugin.flushed = plugin.flushed + 1 end,
    }
    for _idx, name in ipairs(ProviderPlugin.REQUESTS) do
        plugin[name] = function(_self, ...) plugin.asked[#plugin.asked + 1] = { name, ... } end
    end
    -- (what the real one does with them: the tiers of the settings are asked by everybody)
    function plugin.updateConfigFromSettings()
        Overrides.setGuiTiers(plugin.data.features.tier_overrides)
        Overrides.setGlobalTierPins(plugin.data.features.global_tier_models)
    end
    plugin.updateConfigFromSettings()
    return setmetatable(plugin, { __index = ProviderPlugin.methods() })
end

--- The keys file and the tiers as they were found
function ProviderPlugin.done()
    if not found then return end
    local Overrides = require("koassistant.request.model_overrides")
    package.loaded.apikeys = found.keys or nil
    Overrides.setGuiTiers(found.tiers or nil)
    Overrides.setGlobalTierPins(found.pins or nil)
    found = nil
end

return ProviderPlugin
