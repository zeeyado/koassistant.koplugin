-- Wiki shots for the Providers and Models page (docs/assets/wiki_shotlist.txt).
-- Staged with fake keys only: Anthropic (one entered here, one in
-- apikeys.lua), Gemini (a named one entered here, one in apikeys.lua), one
-- community provider; a custom provider that needs no key; DeepSeek selected
-- without a key; a favorite, a custom tier, a saved Ollama server; what the
-- custom provider's list and a test say of its model.
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({
    provider = "deepseek",
    api_keys = {
        anthropic = W.FAKE.anthropic,
        gemini = { { key = W.FAKE.gemini, alias = "Phone" } },
        together = "tgp_v1_wikishot00000000000000000000000000000000",
    },
    custom_providers = { {
        id = "custom_home_server", name = "Home Server", base_url = "http://192.168.1.20:8080/v1",
        default_model = "local-model", api_key_required = false,
    } },
    favorite_models = { { provider = "anthropic", model = "claude-opus-5-5" } },
    tier_overrides = { anthropic = { fast = "claude-sonnet-5-5" } },
    ollama_endpoints = { list = { { url = "http://192.168.1.30:11434", name = "Desk PC" } } },
})
W.fileKeys({ anthropic = "sk-ant-api03-wikishotfile00000000000000000000000000000000000000000",
    gemini = W.FAKE.gemini_file })

S.open(S.shotsBook("standalone") or "Mock Series 3")
W.prose()

-- Settings → Model & Keys → Model: the providers that are set up
S.menuPath({ "KOAssistant", "Model & Keys" })
S.menuTap({ "^Model: " })
S.note("hub:", table.concat(S.menuRows(), " | "))
S.wiki("provider-model-hub.png")

-- Anthropic's models
S.menuTap("Anthropic")
S.note("anthropic:", table.concat(S.menuRows(), " | "))
S.wiki("model-menu.png")
S.closeAll()

-- The page of the model at home, tested: from its row, held
local DAY = os.time{ year = 2026, month = 12, day = 12, hour = 12 }
require("koassistant.request.model_overrides")._setDerivedForTests({ custom_home_server = { ["local-model"] = { fetched = 0, params = {},
    stated = { at = DAY, context = 131072, pictures = false },
    tested = { at = DAY, reasoning = true, can_disable = true, efforts = { "low", "high" }, tools = true, tools_streamed = true,
        pictures = true, temperature = true, max_output = 8192 } } } })
S.menuPath({ "KOAssistant", "Model & Keys" })
S.menuTap({ "^Model: " })
S.menuTap({ "Home Server" })
require("koassistant.ui.provider_pages").holdModel(S.plugin, "custom_home_server", "local-model")
S.settle()
S.tap("About This Model…")
S.note("a model's page:", table.concat(S.texts(), " | "))
S.wiki("model-page.png")
S.closeAll()

-- A provider's own page, and a row of it
local function onItsPage(provider, row)
    S.menuPath({ "KOAssistant", "Model & Keys", "Providers & Keys" })
    S.menuTap({ "^" .. provider .. " · " })
    S.note(provider .. ":", table.concat(S.menuRows(), " | "))
    S.menuTap(row)
end

-- Anthropic's Tier Models, one tier custom
onItsPage("Anthropic", "Tier Models")
S.note("tiers:", table.concat(S.menuRows(), " | "))
S.wiki("model-tiers.png")
S.closeAll()

-- Gemini's keys: a named key entered here and one from apikeys.lua
onItsPage("Gemini", { "^API Keys: " })
S.note("gemini keys:", table.concat(S.texts(), " | "))
S.wiki("api-key-manager.png")
S.closeAll()

-- Ollama's servers: this device and a named one
onItsPage("Ollama", { "^Server: " })
S.note("servers:", table.concat(S.texts(), " | "))
S.wiki("ollama-servers.png")
S.closeAll()

S.finish()
