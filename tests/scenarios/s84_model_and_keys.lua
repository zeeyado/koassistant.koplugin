--[[
Settings → Model & Keys in its order (B291), drawn by KOReader's own menu:

- the page has six rows; behind Model stand the providers that are set up, each with its
  models and nothing else; a tap on a model puts it and its provider in use, a tap on a
  provider changes nothing;
- Providers & Keys says how each provider is set up; each has a page of its own: its key,
  its models, its tiers, what is its alone (a region), and what its refusals taught. The
  words of a row are new after a change behind it, on the way back too;
- a server of the reader's own: named, addressed, with and without a key, taken away;
- Add Provider… lists what is not set up, in three groups; with its key saved a provider
  stands in the list of those that are, and the menu is on it; so does a server just added;
- a held model has one window in every list of them: favorites, the default, the tiers, its
  page, the test, and Remove from List for one the reader added;
- the panels' lists of providers and of models are the same ones, and Settings opens on a
  provider's own page;
- a reader with nothing set up finds the way to a first provider.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local UIManager = S.UIManager
local ModelLists = require("koassistant.request.model_lists")
local ModelOverrides = require("koassistant.request.model_overrides")
local Schema = require("koassistant.ui.settings_schema")
local SettingsWindow = require("koassistant.ui.settings_window")

S.features({
    provider = "anthropic", model = "claude-sonnet-5-6", model_explicit = { anthropic = true },
    api_keys = {
        anthropic = "fixture-key-anthropic", qwen = "fixture-key-qwen", vercel = "fixture-key-vercel",
        gemini = { { key = "fixture-key-gemini-1", alias = "phone" }, { key = "fixture-key-gemini-2" } },
        replicate = "fixture-key-replicate",
    },
    openai_codex_oauth = { refresh_token = "fixture-token", chatgpt_account_id = "fixture-account" },
    ollama_endpoints = { list = {}, active = "http://192.168.1.20:11434" },
    ollama_live_models = { url = "http://192.168.1.20:11434", models = { "qwen3:8b", "llama4:latest" } },
    custom_providers = {
        { id = "custom_lm_studio", name = "LM Studio", base_url = "192.168.1.20:1234", default_model = "gemma-3-12b-it", api_key_required = false },
    },
    custom_models = { custom_lm_studio = { "qwen3.8-9b-instruct" } },
    _emoji_font_offered = true,
})
S.open("Mock Series 3")
local plugin = S.plugin

-- nothing here reaches the network: what would is written down
local asked = {}
for _idx, name in ipairs({ "startFetchModels", "testModel", "refreshOllamaModels", "fetchDerivedModelCaps", "readStatedFacts" }) do
    S.check(type(plugin[name]) == "function", "the plugin has " .. name)
    plugin[name] = function(_self, ...)
        asked[#asked + 1] = { name = name, ... }
        return nil, "stubbed"
    end
end
local function lastAsked(name)
    local one = asked[#asked]
    return one and one.name == name and one or nil
end

local function features() return plugin.settings:readSetting("features") end

-- ── the menu ────────────────────────────────────────────────────────────────
local window
local function open(id)
    window = SettingsWindow.show(plugin, id)
    S.settle()
    UIManager:forceRePaint()
    return window
end
local function rows()
    local out = {}
    for _idx, item in ipairs(window.item_table) do out[#out + 1] = tostring(S.itemText(item)) end
    return table.concat(out, " | ")
end
local function title() return tostring(SettingsWindow.titleOf(window)) end
local function row(text)
    for i, item in ipairs(window.item_table) do
        local t = tostring(S.itemText(item))
        if t == text or (type(text) == "table" and t:find(text[1])) then return item, i end
    end
    error("no row " .. tostring(type(text) == "table" and text[1] or text) .. " in: " .. rows())
end
local function tap(text)
    local item, i = row(text)
    window:updateItems(math.ceil(i / window.perpage))
    window:onMenuSelect(item)
    S.settle()
    UIManager:forceRePaint()
end
local function hold(text)
    local item, i = row(text)
    window:updateItems(math.ceil(i / window.perpage))
    window:onMenuHold(item)
    S.settle()
    UIManager:forceRePaint()
end
local function back()
    window:backToUpperMenu()
    S.settle()
    UIManager:forceRePaint()
end
local function marked()
    local out = {}
    for _idx, item in ipairs(window.item_table) do
        if item.checked_func and item.checked_func() then out[#out + 1] = tostring(S.itemText(item)) end
    end
    return table.concat(out, " | ")
end
-- The rows on the page of the list that is drawn
local function onScreen(text)
    for _idx, drawn in ipairs(window.item_group) do
        if drawn.item and tostring(S.itemText(drawn.item)) == text then return true end
    end
    return false
end
local function cutShort()
    local out = {}
    for _idx, drawn in ipairs(window.item_group) do
        if drawn.text_truncated then out[#out + 1] = tostring(S.itemText(drawn.item)) end
    end
    return table.concat(out, " | ")
end
local function is(got, want, what)
    S.check(got == want, what .. (got == want and "" or ": " .. tostring(got)))
end
-- The box to type in that is open (its keyboard lies over it)
local function inputBox()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.input_fields or w._input_widget then return w end
    end
end

-- ── the page ────────────────────────────────────────────────────────────────
open("model_and_keys")
is(rows(), "Model: claude-sonnet-5-6 (Anthropic) | Providers & Keys | Tier Models (Global) | Faster Models for Quick Actions"
    .. " | Content Filter: Least strict | Test Model", "the page has six rows")
is(title(), "Model & Keys", "its name in the bar")
S.shot("1_page")
tap("Test Model")
local test = lastAsked("testModel")
S.check(test and test[1] == "anthropic" and test[2] == "claude-sonnet-5-6", "Test Model tests the model in use")

-- ── Model ───────────────────────────────────────────────────────────────────
tap("Model: claude-sonnet-5-6 (Anthropic)")
is(rows(), "Anthropic | Gemini | Ollama | OpenAI Subscription | Qwen | Vercel AI Gateway * | ★ LM Studio | Providers & Keys…",
    "behind it: the providers that are set up")
is(marked(), "Anthropic", "the one in use is ticked")
is(title(), "Model", "the list is called Model")
S.shot("2_model")
local before = features().provider .. "/" .. features().model
tap("Qwen")
is(title(), "Qwen", "a provider's models are called after it")
is(features().provider .. "/" .. features().model, before, "to open a provider changes nothing")
is(marked(), "", "and none of its models is in use")
local models = {}
for _idx, m in ipairs(ModelLists.qwen) do models[#models + 1] = m end
S.check(#window.item_table == #models + 1, "its models, and one row more (" .. #window.item_table .. ")")
is(tostring(S.itemText(window.item_table[#window.item_table])), "All Models at Qwen…", "which reads the whole list")
S.shot("3_its_models")
tap({ "^" .. models[2]:gsub("%p", "%%%0") })
is(features().provider .. "/" .. features().model, "qwen/" .. models[2], "a tap on a model puts it and its provider in use")
S.check(features().model_explicit.qwen == true, "as the reader's own pick")
S.check(marked():find(models[2], 1, true) ~= nil, "its box is the one that is filled: " .. marked())
S.check(UIManager:isWidgetShown(window.show_parent), "and the menu is still there")
tap("All Models at Qwen…")
S.check(lastAsked("startFetchModels") and lastAsked("startFetchModels")[1] == "qwen", "All Models at Qwen… reads Qwen's list")
back()
is(marked(), "Qwen", "back: the provider in use is Qwen")
back()
is(tostring(S.itemText(window.item_table[1])), "Model: " .. models[2] .. " (Qwen)", "back on the page: the row says both")
window:closeMenu()
S.settle()

-- ── Providers & Keys ────────────────────────────────────────────────────────
ModelOverrides._setDerivedForTests({ qwen = { ["qwen3.8-max"] = { learned = { temperature = false } } } })
open("api_keys")
is(rows(), "Anthropic · key set | Gemini · 2 keys | Ollama · 192.168.1.20 | OpenAI Subscription · signed in | Qwen · key set"
    .. " | Vercel AI Gateway * · key set | ★ LM Studio · 192.168.1.20:1234 | Replicate · pictures only · key set | Add Provider…",
    "every provider that is set up, and how")
is(title(), "Providers & Keys", "the list's name")
is(cutShort(), "", "no row is cut short")
S.shot("4_providers")

tap("Qwen · key set")
is(rows(), "API Key: set | Models | Tier Models | Region: International (Singapore) | Forget Refused Settings (1)…", "Qwen's own page")
is(title(), "Qwen", "is called Qwen")
S.shot("5_its_page")
tap("Region: International (Singapore)")
is(rows(), "International (Singapore) | China (Beijing) | US (Virginia)", "its regions")
is(title(), "Region", "the list is called Region")
tap("China (Beijing)")
is(tostring(features().qwen_region), "china", "a pick is stored")
back()
S.check(rows():find("Region: China (Beijing)", 1, true) ~= nil, "back on the page the row says it: " .. rows())
is(title(), "Qwen", "which is Qwen's still")
tap("Forget Refused Settings (1)…")
S.check(tostring(S.top().text):find("qwen3.8-max", 1, true) ~= nil, "what the refusals taught, by model")
S.top().ok_callback()
UIManager:close(S.top())
S.settle()
is(rows(), "API Key: set | Models | Tier Models | Region: China (Beijing)", "forgotten, the row is gone")

tap("Models")
is(title(), "Models", "its models")
is(tostring(S.itemText(window.item_table[#window.item_table - 1])) .. " | " .. tostring(S.itemText(window.item_table[#window.item_table])),
    "All Models at Qwen… | Add Model by Name…", "end with two rows")
S.shot("6_its_models_page")
tap("Add Model by Name…")
local typed = inputBox()
S.shot("7_add_model")
typed:setInputText("  qwen-of-tomorrow ")
S.tap("Add")
is(features().model, "qwen-of-tomorrow", "a model by its name is picked, without the spaces around it")
S.check(rows():find("★ qwen-of-tomorrow", 1, true) ~= nil, "and stands in the list with its star: " .. rows())

-- held: the window every list of models has
hold({ "qwen%-of%-tomorrow" })
is(table.concat(S.texts(), " | "), "♥ Add to Favorites | Set as Default for Qwen | Tier: None ▾ | About This Model… | Test Model | Remove from List | Close",
    "a model held")
S.shot("8_held")
S.tap("♥ Add to Favorites")
S.check(#features().favorite_models == 1, "a favorite")
S.tap("Set as Default for Qwen")
is(tostring((features().provider_default_models or {}).qwen), "qwen-of-tomorrow", "the default there")
S.tap("Tier: None ▾")
S.shot("9_tiers")
S.tap({ "^Fast" })
is(tostring(((features().tier_overrides or {}).qwen or {}).fast), "qwen-of-tomorrow", "the pick of a tier")
S.tap("Close")
S.settle()
S.check(S.find("Tier: Fast ▾") ~= nil, "which the window says: " .. table.concat(S.texts(), " | "))
S.tap("Test Model")
test = lastAsked("testModel")
S.check(test and test[1] == "qwen" and test[2] == "qwen-of-tomorrow" and type(test[3].on_close) == "function", "Test Model tests the one held")
test[3].on_close()
S.settle()
S.check(S.find("Remove from Favorites") ~= nil, "the window comes back after the test")
S.tap("About This Model…")
S.check(S.top().title == "qwen-of-tomorrow" and S.find("Remove from Favorites") == nil, "its page (s91), in the window's place: " .. tostring(S.top().title))
S.top():onCloseAllMenus()
S.settle()
S.check(S.find("Remove from Favorites") ~= nil, "and the window comes back after the page")
S.tap("Close")
S.settle()
S.check(rows():find("♥ ★ qwen-of-tomorrow · fast (your default)", 1, true) ~= nil, "the list says it all: " .. rows())
hold({ "qwen%-of%-tomorrow" })
S.tap("Remove from List")
S.top().ok_callback()
UIManager:close(S.top())
S.settle()
S.check(not rows():find("qwen-of-tomorrow", 1, true), "removed, it is in no row: " .. rows())
is(features().model, ModelLists.qwen[1], "and the provider's default is in use again")
S.check((features().provider_default_models or {}).qwen == nil, "nor is it the default any more")
back()
back()

-- the pages of the other kinds
tap("Gemini · 2 keys")
is(rows(), "API Keys: 2 | Models | Tier Models", "Gemini's page")
tap("API Keys: 2")
S.check(tostring(S.top().title):find("Gemini API keys", 1, true) ~= nil, "two keys: their window")
S.shot("10_keys")
S.tap("Close")
back()
tap("OpenAI Subscription · signed in")
is(rows(), "Signed In… | Models | Tier Models", "the subscription's page")
back()
tap("Ollama · 192.168.1.20")
is(rows(), "Server: 192.168.1.20 | Context Window: server decides | Models | Tier Models", "Ollama's page")
tap("Models")
is(tostring(S.itemText(window.item_table[#window.item_table - 1])), "Refresh Installed Models", "its list is what is installed")
back()
back()
tap("Replicate · pictures only · key set")
is(rows(), "API Key: set", "a provider of pictures only")
back()

-- ── a server of the reader's own ────────────────────────────────────────────
tap("★ LM Studio · 192.168.1.20:1234")
is(rows(), "Models | Tier Models | Name: LM Studio | Address: 192.168.1.20:1234 | API Key Required | Remove Provider…", "its page")
is(marked(), "", "it takes no key")
S.shot("11_own_server")
tap("API Key Required")
is(rows(), "API Key: none | Models | Tier Models | Name: LM Studio | Address: 192.168.1.20:1234 | API Key Required | Remove Provider…",
    "with the box filled there is a row for one")
back()
S.check(rows():find("★ LM Studio · 192.168.1.20:1234 · no key", 1, true) ~= nil, "and the list says that it lacks it: " .. rows())
tap("★ LM Studio · 192.168.1.20:1234 · no key")
tap("API Key Required")
tap("Address: 192.168.1.20:1234")
local fields = inputBox()
S.shot("12_edit")
fields.input_fields[1]:setText("Desk")
fields.input_fields[2]:setText("192.168.1.21:1234/v1")
S.tap("Save")
is(rows(), "Models | Tier Models | Name: Desk | Address: 192.168.1.21:1234 | API Key Required | Remove Provider…", "a new name and address")
is(plugin:getProviderDescriptor("custom_lm_studio").base_url, "http://192.168.1.21:1234/v1/chat/completions", "which is where its requests go")
tap("Remove Provider…")
S.top().ok_callback()
UIManager:close(S.top())
S.settle()
is(title(), "Providers & Keys", "removed: back on the list")
S.check(not rows():find("Desk", 1, true) and not rows():find("LM Studio", 1, true), "without it: " .. rows())

-- ── Add Provider… ───────────────────────────────────────────────────────────
tap("Add Provider…")
is(title(), "Add Provider", "the list to add from")
local groups = rows()
S.check(groups:find("^%* = not tested by KOAssistant %(tap for info%) | Your Own Server or Service… | Makers of Models %(%d+%)"
    .. " | Many Makers Through One Key %(%d+%) | Hosts of Open Models %(%d+%)$") ~= nil, "a server of one's own first, then three groups: " .. groups)
S.shot("13_add")
local listed, set_up = 0, 0
for n in groups:gmatch("%((%d+)%)") do listed = listed + tonumber(n) end
for _idx, id in ipairs(ModelLists.getAllProviders()) do
    if plugin:isProviderConfigured(id) or id == plugin:getCurrentProvider() then set_up = set_up + 1 end
end
is(listed, #ModelLists.getAllProviders() - set_up, "every built-in provider that is not set up is in one of them")
tap("* = not tested by KOAssistant (tap for info)")
S.shot("14_not_tested")
UIManager:close(S.top())
S.settle()
tap({ "^Many Makers Through One Key" })
S.check(rows():find("OpenRouter", 1, true) and rows():find("Requesty *", 1, true) and not rows():find("Vercel", 1, true),
    "the group without the one that is set up: " .. rows())
S.shot("15_group")
tap("OpenRouter")
S.shot("16_key_box")
S.tap("Cancel")
is(title(), "Many Makers Through One Key", "the box closed with nothing in it: still on the group")
tap("OpenRouter")
inputBox():setInputText("fixture-key-openrouter")
S.tap("Save")
S.settle()
for i = #UIManager._window_stack, 1, -1 do -- (the notice that says so)
    local w = UIManager._window_stack[i].widget
    if type(w.text) == "string" and w.text:find("API key saved", 1, true) then UIManager:close(w) end
end
S.settle()
is(title(), "Providers & Keys", "with a key saved: back on the list of those that are set up")
S.check(onScreen("OpenRouter · key set"), "on the page where it stands now: " .. rows())
is(features().provider, "qwen", "and the provider in use is the one it was")
S.shot("17_added")

tap("Add Provider…")
tap("Your Own Server or Service…")
S.shot("18_programs")
S.check(S.find("LM Studio  (port 1234)") ~= nil and S.find("Another Server or Service…") ~= nil, "programs with their ports, and any other server")
S.tap("Another Server or Service…")
fields = inputBox()
S.shot("19_own")
fields.input_fields[1]:setText("Example")
fields.input_fields[2]:setText("api.example.com")
S.tap("Add")
S.settle()
is(title(), "Providers & Keys", "a server just added: back on the list")
S.check(onScreen("★ Example · api.example.com · no key"), "where it stands, and what it lacks: " .. rows())
is(plugin:getProviderDescriptor("custom_example").base_url, "https://api.example.com/v1/chat/completions", "its requests go where such an address means")
window:closeMenu()
S.settle()

-- ── a tap on a provider in the panels' list ─────────────────────────────────
local function tileList(items)
    local out = {}
    for _idx, item in ipairs(items) do out[#out + 1] = (item.checked_func and item.checked_func() and "●" or "") .. S.itemText(item) end
    return table.concat(out, " | "), items
end
local list, items = tileList(plugin:buildProviderMenu(true))
is(list, "Anthropic | Gemini | Ollama | OpenAI Subscription | OpenRouter | ●Qwen | Vercel AI Gateway * | ★ Example (no key) | Providers & Keys…",
    "the panels' list of providers")
items[1].callback()
S.settle()
is(features().provider .. "/" .. features().model, "anthropic/" .. plugin:getEffectiveDefaultModel("anthropic"), "a tap puts one in use with its default model")
S.check(features().model_explicit.anthropic == nil, "which is no pick of the reader's: a default that changes later still reaches them")
list = tileList(plugin:buildModelMenu(true))
S.check(list:find("●" .. plugin:getEffectiveDefaultModel("anthropic"), 1, true) ~= nil, "the panels' list of models: " .. list)

-- ── Settings opened on a provider's page ────────────────────────────────────
open(Schema.providerRow("qwen"))
is(title(), "Qwen", "Settings opens on a provider's own page")
window:closeMenu()
S.settle()
open("qwen_region")
is(title(), "Region", "and on its region")
window:closeMenu()
S.settle()
is(Schema.pathOf("qwen_region"), "Settings → Model & Keys → Providers & Keys → Qwen → Region", "which a text names so")

-- ── nothing set up ──────────────────────────────────────────────────────────
local f = features()
for _idx, key in ipairs({ "provider", "model", "model_explicit", "api_keys", "openai_codex_oauth", "ollama_endpoints", "ollama_live_models",
        "custom_providers", "custom_models", "favorite_models", "tier_overrides", "provider_default_models" }) do f[key] = nil end
plugin.settings:saveSetting("features", f)
plugin.settings:flush()
plugin:updateConfigFromSettings()
open("model_and_keys")
S.note("nothing set up: " .. rows())
S.shot("20_nothing")
tap("Providers & Keys")
S.note("providers: " .. rows())
S.shot("21_nothing_providers")
S.check(rows():find("no key", 1, true) ~= nil and rows():find("Add Provider…", 1, true) ~= nil, "the provider in use says that it has no key; the way to another is there")
window:closeMenu()
S.settle()
S.finish()
