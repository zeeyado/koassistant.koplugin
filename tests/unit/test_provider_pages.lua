-- Settings → Model & Keys (koassistant/ui/provider_pages.lua): which providers are
-- set up, a provider's models, its own page, the list one is added from, and the
-- window of a long press on a model.
--
-- They run on the plugin's own methods, cut from main.lua over settings in memory
-- (tests/lib/provider_plugin.lua); their windows are recorded, KOReader's menu is
-- stood in for. What is asked here is asked of EVERY provider there is; a reader's
-- way through the same pages, in KOReader's own menu: tests/scenarios/s84_model_and_keys.lua.
--
-- Run: lua tests/unit/test_provider_pages.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Unit Tests: the pages of Model & Keys")
print(string.rep("=", 50))

-- Every module of the plugin is loaded anew in here: one an earlier file of the suite loaded holds
-- that file's stand-ins (its windows and its next tick). At the end those are there again
local kept_modules = {}
for name, module in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") then kept_modules[name] = module end
end
for name in pairs(kept_modules) do package.loaded[name] = nil end

local ui = require("ui_recorder").install()
local UIManager = require("ui/uimanager")
local saved_next_tick = rawget(UIManager, "nextTick")
UIManager.nextTick = function(_um, fn) fn() end

local Defaults = require("koassistant.api.defaults")
local ModelLists = require("koassistant.request.model_lists")
local ModelOverrides = require("koassistant.request.model_overrides")
local OAuth = require("koassistant.api.openai_codex_oauth")
local ProviderPages = require("koassistant.ui.provider_pages")
local ProviderPlugin = require("provider_plugin")
local Schema = require("koassistant.ui.settings_schema")
local saved_user, saved_derived = ModelOverrides._user, ModelOverrides._derived
ModelOverrides._setUserForTests(false)     -- no custom_models.lua from disk
ModelOverrides._setDerivedForTests(false)  -- nothing learned, from disk
-- What is learned in here stays in memory
local saved_storage = package.loaded["datastorage"]
package.loaded["datastorage"] = {
    getSettingsDir = function() return "/nonexistent-koa-unit-test" end,
    getDataDir = function() return "/nonexistent-koa-unit-test" end,
}

local ALL, IMAGE_ONLY = ModelLists.getAllProviders(), ModelLists.getImageOnlyProviders()

local function eq(got, want, what) TestRunner:assertEqual(got, want, what) end
local function ok(value, what) TestRunner:assertTrue(value and true or false, what) end

-- ------------------------------------------------------------------ a reader's settings
local SIGNED_IN = { refresh_token = "unit-token", chatgpt_account_id = "unit-account" }
local function keysFor(ids)
    local keys = {}
    for _idx, id in ipairs(ids) do keys[id] = "unit-key-" .. id end
    return keys
end
-- Every provider set up, and one server of the reader's own
local function everything()
    local keys = keysFor(ALL)
    for _idx, id in ipairs(IMAGE_ONLY) do keys[id] = "unit-key-" .. id end
    keys.openai_codex, keys.ollama = nil, nil
    return {
        provider = "anthropic", model = Defaults.ProviderDefaults.anthropic.model, api_keys = keys, openai_codex_oauth = SIGNED_IN,
        ollama_live_models = { url = "http://localhost:11434", models = { "qwen3:8b" } },
        custom_providers = { { id = "custom_home", name = "Home", base_url = "192.168.1.20:1234", default_model = "gemma", api_key_required = false } },
        custom_models = { custom_home = { "llama" }, qwen = { "qwen-of-tomorrow" } },
    }
end
local function world(features)
    for i = #ui.stack, 1, -1 do ui.stack[i] = nil end
    for i = #ui.shown, 1, -1 do ui.shown[i] = nil end
    return ProviderPlugin.new(features)
end

-- ------------------------------------------------------------------ KOReader's menu
-- As far as these lists use it (frontend/ui/widget/touchmenu.lua): a row that opens a list
-- puts it on top of the one it stands in; on the way back a list that says how is made again.
local Menu = {}
Menu.__index = Menu
local function menuOn(build)
    local menu = setmetatable({ item_table_stack = {} }, Menu)
    menu.item_table = build
    return menu
end
local function words(item) return item.text_func and item.text_func() or item.text end
function Menu:updateItems(_page, row_id) self.at = row_id end
function Menu:backToUpperMenu(no_close)
    if #self.item_table_stack == 0 then
        if not no_close then self.closed = true end
        return
    end
    self.item_table = table.remove(self.item_table_stack)
    if self.item_table.needs_refresh and self.item_table.refresh_func then self.item_table = self.item_table.refresh_func() end
end
function Menu:rows()
    local out = {}
    for _idx, item in ipairs(self.item_table) do out[#out + 1] = words(item) end
    return table.concat(out, " | ")
end
function Menu:row(text)
    for _idx, item in ipairs(self.item_table) do
        if words(item) == text then return item end
    end
    for _idx, item in ipairs(self.item_table) do
        if words(item):find(text, 1, true) == 1 then return item end
    end
    error("no row " .. text .. " in: " .. self:rows(), 2)
end
function Menu:tap(...)
    for _idx, text in ipairs({ ... }) do
        local item = self:row(text)
        local below = item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table
        if below then
            self.item_table_stack[#self.item_table_stack + 1] = self.item_table
            self.item_table = below
        else
            item.callback(self)
        end
    end
    return self
end
function Menu:hold(text) self:row(text).hold_callback(self) end
function Menu:marked()
    local out = {}
    for _idx, item in ipairs(self.item_table) do
        if item.checked_func and item.checked_func() then out[#out + 1] = words(item) end
    end
    return table.concat(out, " | ")
end

local function names(list)
    local out = {}
    for _idx, provider in ipairs(list) do out[#out + 1] = provider.text end
    return table.concat(out, " | ")
end
local function models(plugin, provider)
    local out = {}
    for _idx, row in ipairs(ProviderPages.modelRows(plugin, provider)) do out[#out + 1] = row.text end
    return table.concat(out, " | ")
end
-- (which tiers a model has is another test's: test_model_tiers.lua)
local function untiered(text) return (text:gsub(" · [%a/]+", "")) end
-- Messages stand over the window they are said over: said and gone
local function said()
    local out = {}
    for i = #ui.stack, 1, -1 do
        local w = ui.stack[i]
        if w._widget == "ui/widget/notification" or w._widget == "ui/widget/infomessage" then
            table.insert(out, 1, w.text)
            table.remove(ui.stack, i)
        end
    end
    return table.concat(out, " | ")
end
-- KOReader's question closes itself once it is answered
local function yes()
    local question = ui:top()
    assert(question.ok_callback, "no question is open")
    UIManager:close(question)
    question.ok_callback()
    return question.text
end

-- ------------------------------------------------------------------ which providers are set up
print("\n  [Set up]")

TestRunner:test("the list: what has a key, is signed in or needs neither, the reader's own, and the one in use", function()
    eq(names(ProviderPages.setUp(world({}))), "Anthropic (no key) | Ollama", "nothing set up: the one a new reader starts with")
    local plugin = world({
        provider = "openai_codex",
        api_keys = { gemini = { { key = "unit-key-1" }, { key = "unit-key-2" } }, xai = "", vercel = "unit-key-vercel" },
        custom_providers = {
            { id = "custom_zeta", name = "Zeta", base_url = "zeta.example.com" },
            { id = "custom_home", name = "at home", base_url = "192.168.1.20:1234", api_key_required = false },
        },
    })
    ProviderPlugin.keysFile({ deepseek = "unit-key-deepseek", mistral = "YOUR_MISTRAL_API_KEY", groq = "" })
    eq(names(ProviderPages.setUp(plugin)), "DeepSeek | Gemini | Ollama | OpenAI Subscription (not signed in) | Vercel AI Gateway *"
        .. " | ★ at home | ★ Zeta (no key)", "by their names, the reader's own after ours")
    -- everything: every provider there is, once
    local seen = {}
    for _idx, provider in ipairs(ProviderPages.setUp(world(everything()))) do
        ok(provider.ready and not seen[provider.id], provider.id)
        seen[provider.id] = true
        local marked = provider.name:find(" %*$") ~= nil
        ok(provider.id == "custom_home" or marked == (ModelLists.isCommunity(provider.id) == true), provider.name .. ": * = not tried by us")
    end
    for _idx, id in ipairs(ALL) do ok(seen[id], id .. " is on the list") end
    ok(seen.custom_home, "and so is the reader's own")
    for _idx, id in ipairs(IMAGE_ONLY) do ok(not seen[id], id .. " answers no chat") end
end)

TestRunner:test("what a picker has now is on its list, whatever it lacks", function()
    local plugin = world({ api_keys = keysFor({ "anthropic" }) })
    eq(names(ProviderPages.setUp(plugin)), "Anthropic | Ollama")
    eq(names(ProviderPages.setUp(plugin, "xai")), "Anthropic | Ollama | xAI (no key)")
    eq(names(ProviderPages.setUp(plugin, "custom_gone")), "Anthropic | Ollama", "a server that is gone is on none")
end)

-- ------------------------------------------------------------------ a provider's models
print("\n  [Models]")

TestRunner:test("a row for each model: those the reader added, then ours, none twice, and whose default it is", function()
    local ours = ModelLists.qwen
    local plugin = world({ api_keys = keysFor({ "qwen" }), custom_models = { qwen = { "qwen-of-tomorrow", ours[2] } } })
    local want = { "★ qwen-of-tomorrow", "★ " .. ours[2] }
    for i, model in ipairs(ours) do
        if i ~= 2 then want[#want + 1] = model .. (model == Defaults.ProviderDefaults.qwen.model and " (default)" or "") end
    end
    eq(untiered(models(plugin, "qwen")), table.concat(want, " | "))
    -- a default of the reader's own, and a favorite
    plugin:setUserDefaultModel("qwen", ours[2])
    plugin.data.features.favorite_models = { { provider = "qwen", model = ours[2] }, { provider = "groq", model = ours[1] } }
    local rows = untiered(models(plugin, "qwen"))
    ok(rows:find("♥ ★ " .. ours[2] .. " (default)", 1, true), rows)
    ok(rows:find(Defaults.ProviderDefaults.qwen.model .. " (original default)", 1, true), rows)
    ok(not rows:find("♥ " .. ours[1], 1, true), "another provider's favorite is none here")
    -- every provider: each of its models once, one of them the default
    plugin = world(everything())
    for _idx, id in ipairs(ALL) do
        local seen, defaults = {}, 0
        for _i, row in ipairs(ProviderPages.modelRows(plugin, id)) do
            ok(not seen[row.model], id .. ": " .. row.model .. " once")
            seen[row.model] = true
            if row.text:find(" (default)", 1, true) then defaults = defaults + 1 end
        end
        for _i, model in ipairs(id == "ollama" and {} or ModelLists[id]) do ok(seen[model], id .. " has " .. model) end
        eq(defaults, 1, id .. ": one default")
    end
end)

TestRunner:test("a server of the reader's own: the model typed in with it, then those they added", function()
    local function server(default_model, added)
        return world({ custom_providers = { { id = "custom_home", name = "Home", base_url = "192.168.1.20:1234", default_model = default_model } },
            custom_models = { custom_home = added } })
    end
    eq(models(server("gemma", { "llama" }), "custom_home"), "gemma (default) | ★ llama")
    eq(models(server("gemma", { "llama", "gemma" }), "custom_home"), "★ llama | ★ gemma (default)", "added too: one row, where it is among those")
    eq(models(server("gemma"), "custom_home"), "gemma (default)")
    eq(models(server("", { "llama" }), "custom_home"), "★ llama", "none typed in")
    local menu = menuOn(ProviderPages.buildProviderModels(server(nil), "custom_home"))
    eq(menu:rows(), "No models yet | All Models at Home…", "no model at all")
end)

TestRunner:test("Ollama: what its server has installed, never our list", function()
    local at_home = { url = "http://192.168.1.20:11434", models = { "qwen3:8b", "llama4:latest" } }
    local plugin = world({ provider = "ollama", model = "gemma3:4b", ollama_endpoints = { active = at_home.url }, ollama_live_models = at_home })
    eq(untiered(models(plugin, "ollama")), "qwen3:8b (default) | llama4:latest | gemma3:4b (not installed)", "the one in use is there, and says what is wrong")
    plugin.data.features.ollama_endpoints.active = "http://192.168.1.30:11434"
    eq(untiered(models(plugin, "ollama")), "gemma3:4b", "another server: what the first one has is not said of it")
    plugin.data.features.provider = "anthropic"
    local menu = menuOn(ProviderPages.buildProviderModels(plugin, "ollama", true))
    eq(menu:rows(), "No models yet | Refresh Installed Models | Add Model by Name…")
end)

TestRunner:test("Ollama at an address in configuration.lua: its page, its models and its servers are the ones of the server a chat asks", function()
    local ConfigHelper = require("koassistant.core.config_helper")
    local plugin = world({ provider = "ollama", model = "qwen3:8b" })
    local function server()
        eq(plugin:getProviderDescriptor("ollama").base_url, ConfigHelper.chatUrl("ollama", plugin.data.features),
            "the installed models are asked of the server the chat asks")
        return words(menuOn(ProviderPages.buildProviderPage(plugin, "ollama")):row("Server: "))
    end
    local function servers()
        plugin:showOllamaServerManager()
        return table.concat(ui:texts(), " | ")
    end
    eq(server(), "Server: this device")
    eq(servers(), "● This device (localhost:11434) | Add server... | Close")
    ui:tap("Close")
    ConfigHelper.setFileProviderSettings({ ollama = { base_url = "http://192.168.1.50:11434/api/chat" } })
    local done, err = pcall(function()
        eq(server(), "Server: 192.168.1.50")
        plugin:recordOllamaModelPick("qwen3:8b")
        eq(servers(), "○ This device (localhost:11434) | ● 192.168.1.50:11434 (configuration.lua) | Add server... | Close")
        ui:tap("○ This device (localhost:11434)")
        eq(server(), "Server: this device", "a tap on this device means this device")
        plugin.data.features.model = "gemma3:4b"
        plugin:recordOllamaModelPick("gemma3:4b")
        eq(servers(), "● This device (localhost:11434) | ○ 192.168.1.50:11434 (configuration.lua) | Add server... | Close")
        ui:tap("○ 192.168.1.50:11434 (configuration.lua)")
        eq(server(), "Server: 192.168.1.50")
        eq(plugin.data.features.ollama_endpoints.active, nil, "it is the one without a pick: another address in the file is followed")
        eq(plugin.data.features.model, "qwen3:8b", "with the model last used there")
        -- the same server saved with a name has one row, the saved one
        servers()
        ui:tap("Add server...")
        ui:top().getFields = function() return { "192.168.1.50:11434", "Desk" } end
        ui:tap("Add")
        eq(server(), "Server: Desk")
        eq(servers(), "○ This device (localhost:11434) | ● Desk  192.168.1.50:11434 | Add server... | Close")
        ui:tap("Close")
    end)
    ConfigHelper.setFileProviderSettings(nil)
    if not done then error(err, 0) end
end)

TestRunner:test("the model in use has its row even where no list has it", function()
    local plugin = world({ provider = "groq", model = "one-of-configuration-lua", api_keys = keysFor({ "groq" }) })
    ok(models(plugin, "groq"):find("one-of-configuration-lua", 1, true))
    ok(not models(plugin, "openai"):find("one-of-configuration-lua", 1, true), "in its own provider's list alone")
    local menu = menuOn(ProviderPages.buildProviderModels(plugin, "groq"))
    eq(menu:marked(), "one-of-configuration-lua", "and it is the one that is ticked")
end)

-- ------------------------------------------------------------------ in use
print("\n  [In use]")

-- What the start of KOReader does with the model in use (AskGPT:initSettings), cut from there
local function start(plugin)
    local f = assert(io.open(PLUGIN_DIR .. "/main.lua", "r"))
    local src = f:read("*a")
    f:close()
    local from = assert(src:find("\n    do\n      local provider = features.provider or self.configuration.provider or \"anthropic\"\n", 1, true),
        "main.lua: where the start looks at the model in use")
    local to = assert(src:find("\n    if needs_save then", from, true))
    return assert(load("local self, features, ModelLists, logger = ...\nlocal needs_save = false\n" .. src:sub(from, to)
        .. "\nreturn needs_save", "=main.lua (cut)"))(plugin, plugin.data.features, ModelLists, { info = function() end })
end

TestRunner:test("a tap on a provider is no pick of a model: its default can change later; a tap on a model is one", function()
    for _idx, id in ipairs(ALL) do
        local features = everything()
        features.provider = id == "groq" and "openai" or "groq"
        features.model, features.model_explicit = "another", { [id] = true }
        local plugin = world(features)
        menuOn(plugin:buildProviderMenu()):tap(plugin:getProviderDisplayName(id))
        eq(plugin.data.features.provider, id)
        local first = plugin:getEffectiveDefaultModel(id)
        eq(plugin.data.features.model, first, id .. " starts with its default")
        eq(plugin.data.features.model_explicit[id], nil, id .. ": not picked by the reader")
        eq(start(plugin), false, id .. ": nothing changes while the default is that")
        -- an update of the plugin with another default (Ollama's is what its server has)
        if id ~= "ollama" then
            local shipped, history = Defaults.ProviderDefaults[id].model, ModelLists._shipped_defaults[id]
            Defaults.ProviderDefaults[id].model = "the-default-of-tomorrow"
            ModelLists._shipped_defaults[id] = { shipped }
            local moved = start(plugin)
            local now, notice = plugin.data.features.model, plugin.data.features._model_switch_notice
            menuOn(ProviderPages.buildProviderModels(plugin, id)):tap(ModelLists[id][1])
            local stays = start(plugin)
            Defaults.ProviderDefaults[id].model, ModelLists._shipped_defaults[id] = shipped, history
            ok(moved and now == "the-default-of-tomorrow" and notice and notice.from == shipped, id .. ": the reader goes along, and is told")
            eq(stays, false, id .. ": a model they tapped stays")
            eq(plugin.data.features.model, ModelLists[id][1], id)
            eq(plugin.data.features.model_explicit[id], true, id)
        end
    end
end)

TestRunner:test("one without its key is put in use all the same, and asks for it", function()
    local plugin = world({ api_keys = keysFor({ "anthropic" }) })
    local came_back = 0
    local function back() came_back = came_back + 1 end
    plugin:useProvider("groq", back)
    eq(plugin.data.features.provider, "groq")
    eq(ui:top().title, "Groq API Key")
    ui:tap("Cancel")
    eq(came_back, 1, "closed with nothing in it: what the list was opened from is back")
    plugin:useProvider("groq", back)
    ui:tap("Cancel")
    eq(came_back, 2, "in use and still without one: asked again")
    plugin:useProvider("openai_codex", back)
    eq(ui:top().title, "OpenAI Subscription · Not connected", "the subscription asks for a sign-in")
    ui:tap("Close")
    eq(came_back, 3)
    said()
    plugin:useProvider("ollama", back)
    eq(said() .. #ui.stack, "Provider: Ollama, model: " .. plugin:getEffectiveDefaultModel("ollama") .. "0", "Ollama needs none")
    plugin:useProvider("anthropic", back)
    said()
    eq(#ui.stack, 0, "nor is a key that is there asked for")
end)

-- ------------------------------------------------------------------ a provider's own page
print("\n  [A provider's page]")

TestRunner:test("every provider has a page with its key, its models and its tiers", function()
    local plugin = world(everything())
    local menu = menuOn(ProviderPages.buildProvidersPage(plugin))
    local pages = 0
    for _idx, item in ipairs(menu.item_table) do
        if item.menu_item_id then
            local id = item.menu_item_id:sub(#Schema.PROVIDER_ROW + 1)
            local page = menuOn(item.sub_item_table_func())
            pages = pages + 1
            eq(item.menu_item_id, Schema.providerRow(id), "the row Settings opens on")
            eq(page.item_table.page_title, plugin:getProviderDisplayName(id), id .. ": the page is called after it")
            local first = page:rows():match("^[^|]+") or ""
            if ModelLists.isImageOnly(id) then
                eq(page:rows(), "API Key: set", id)
            elseif id == "openai_codex" then
                ok(page:rows():find("^Signed In… | Models | Tier Models"), id .. ": " .. page:rows())
            elseif id == "ollama" then
                ok(page:rows():find("^Server: this device | Context Window: server decides | Models | Tier Models"), id .. ": " .. page:rows())
            elseif id == "custom_home" then
                eq(page:rows(), "Models | Tier Models | Name: Home | Address: 192.168.1.20:1234 | API Key Required | Remove Provider…", id)
            else
                ok(page:rows():find("^API Key: set | Models | Tier Models"), id .. ": " .. first)
            end
        end
    end
    eq(pages, #ALL + #IMAGE_ONLY + 1, "all of them")
end)

TestRunner:test("a setting that is one provider's alone stands on its page, and on no other", function()
    local plugin = world(everything())
    local own = {}
    for _idx, row in ipairs(Schema:getItemById("api_keys").foot_rows) do
        own[row.provider] = own[row.provider] or {}
        table.insert(own[row.provider], row)
    end
    for _idx, id in ipairs({ "zai", "qwen", "kimi", "bedrock" }) do ok(own[id], id .. " has a region") end
    for _idx, id in ipairs(ALL) do
        local page = menuOn(ProviderPages.buildProviderPage(plugin, id)):rows()
        local _all, rows = page:gsub(" | ", "")
        eq(rows + 1, (id == "ollama" and 4 or 3) + #(own[id] or {}), id .. ": " .. page)
        for _i, row in ipairs(own[id] or {}) do ok(page:find(" | " .. Schema.nameOf(row) .. ": ", 1, true), id .. ": " .. page) end
    end
end)

TestRunner:test("what refusals taught has its row while there is a lesson", function()
    local plugin = world(everything())
    ModelOverrides._setDerivedForTests({ qwen = { ["qwen3.8-max"] = { learned = { temperature = false } }, ["qwen-x"] = { learned = { tools = false } } } })
    local menu = menuOn(ProviderPages.buildProviderPage(plugin, "qwen"))
    menu:tap("Forget Refused Settings (2)…")
    local question = ui:top().text
    ok(question:find("qwen3.8-max\n• Takes no temperature", 1, true) and question:find("qwen-x\n• Cannot search the text", 1, true), question)
    ok(not menuOn(ProviderPages.buildProviderPage(plugin, "groq")):rows():find("Forget", 1, true), "one provider's lessons are its own")
    yes()
    ok(not menu:rows():find("Forget", 1, true), "forgotten: " .. menu:rows())
    ModelOverrides._setDerivedForTests(false)
end)

TestRunner:test("an address is shown without anything in it that may be a key", function()
    local plugin = world({ custom_providers = {
        { id = "custom_one", name = "One", base_url = "https://reader:hidden@api.example.com/openai/v1/chat/completions?key=hidden", api_key_required = false },
        { id = "custom_two", name = "Two", base_url = " api.example.com/v1/?token=hidden#hidden ", api_key_required = false },
    } })
    local menu = menuOn(ProviderPages.buildProvidersPage(plugin))
    ok(menu:rows():find("★ One · api.example.com/openai/v1 | ★ Two · api.example.com |", 1, true), menu:rows())
    for _idx, id in ipairs({ "custom_one", "custom_two" }) do
        local page = menuOn(ProviderPages.buildProviderPage(plugin, id)):rows()
        ok(page:find("Address: api.example.com", 1, true) and not page:find("hidden", 1, true), page)
    end
    plugin.data.features.ollama_endpoints = { active = "http://reader:hidden@192.168.1.20:11434" }
    ok(menuOn(ProviderPages.buildProvidersPage(plugin)):rows():find("Ollama · 192.168.1.20 |", 1, true))
end)

TestRunner:test("an address is shown short where the short one leads to the same place, and whole where it does not", function()
    local ConfigHelper = require("koassistant.core.config_helper")
    for typed, shown in pairs({
        ["http://192.168.1.20:1234/v1/chat/completions"] = "192.168.1.20:1234",
        ["https://api.example.com/v1/"] = "api.example.com",
        ["https://api.example.com/openai/v2/chat/completions"] = "api.example.com/openai/v2",
        ["https://api.example.com/openai/v1/chat/completions"] = "api.example.com/openai/v1",
        ["https://api.example.com/openai/chat/completions"] = "api.example.com/openai/chat/completions",
        ["https://api.example.com/openai"] = "api.example.com/openai",
        ["https://api.example.com/some-model/invocations"] = "api.example.com/some-model/invocations",
    }) do
        local plugin = world({ custom_providers = { { id = "custom_one", name = "One", base_url = typed, api_key_required = false } } })
        local page = menuOn(ProviderPages.buildProviderPage(plugin, "custom_one")):rows()
        ok(page:find("Address: " .. shown .. " |", 1, true), typed .. ": " .. page)
        eq(ConfigHelper.serverChatUrl(shown), (ConfigHelper.serverChatUrl(typed):gsub("/+$", "")), "typed as the page shows it, it leads there too")
    end
end)

TestRunner:test("to make a list stores nothing, sends nothing and opens nothing: KOReader's menu search makes them all", function()
    local plugin = world(everything())
    plugin.data.features.tier_overrides = { groq = { fast = "picked-and-gone" } }
    plugin.data.features.global_tier_models = { fast = { provider = "groq", model = "picked-and-gone" } }
    plugin.updateConfigFromSettings()
    local function flat(value)
        if type(value) ~= "table" then return tostring(value) end
        local out = {}
        for k, v in pairs(value) do out[#out + 1] = tostring(k) .. "=" .. flat(v) end
        table.sort(out)
        return "{" .. table.concat(out, ",") .. "}"
    end
    local before, lists, deepest = flat(plugin.data), 0, 0
    local function walk(items, depth)
        lists, deepest = lists + 1, math.max(deepest, depth)
        for _idx, item in ipairs(items) do
            local text = words(item)
            ok(type(text) == "string" and text ~= "" and not text:find("%%%d"), "a row's words: " .. tostring(text))
            if item.checked_func then item.checked_func() end
            if item.enabled_func then item.enabled_func() end
            local below = item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table
            if below then walk(below, depth + 1) end
        end
    end
    walk(ProviderPages.buildModelPage(plugin), 1)
    walk(ProviderPages.buildGlobalTierMenu(plugin), 1)
    walk(plugin:buildProviderMenu(true), 1)
    walk(plugin:buildModelMenu(true), 1)
    ok(lists > 300 and deepest == 5, "Model, the providers, one of them, its tiers, a tier's models: " .. lists .. " lists, " .. deepest .. " deep")
    eq(flat(plugin.data), before, "the settings are as they were")
    eq(plugin.flushed .. " " .. #plugin.asked .. " " .. #ui.shown, "0 0 0", "written, sent, opened")
end)

TestRunner:test("a tier's pick that no list has any more is there to be seen, and to be taken back", function()
    local plugin = world(everything())
    plugin:setTierOverride("groq", "fast", "picked-and-gone")
    local menu = menuOn(ProviderPages.buildProviderPage(plugin, "groq")):tap("Tier Models", "Fast: picked-and-gone (custom)")
    eq(menu:marked(), "picked-and-gone")
    menu:tap("Default (")
    eq(plugin:getTierOverride("groq", "fast"), nil)
    ok(menu:marked():find("^Default %(") and not menu:rows():find("picked-and-gone", 1, true), menu:rows())
end)

-- ------------------------------------------------------------------ to add one
print("\n  [Add Provider]")

local GROUPS = { maker = "Makers of Models", router = "Many Makers Through One Key", host = "Hosts of Open Models" }

TestRunner:test("Add Provider has every provider that is not set up, once, in its group", function()
    local some = {}
    for i, id in ipairs(ALL) do if i % 3 == 0 then some[#some + 1] = id end end
    for what, features in pairs({ ["nothing set up"] = {}, ["a third of them"] = { api_keys = keysFor(some) } }) do
        local plugin = world(features)
        local there = {}
        for _idx, provider in ipairs(ProviderPages.setUp(plugin)) do there[provider.id] = true end
        local menu = menuOn(ProviderPages.buildAddProvider(plugin))
        local listed = {}
        for kind, group in pairs(GROUPS) do
            local item = menu:row(group)
            local below = menuOn(item.sub_item_table_func())
            eq(words(item), group .. " (" .. #below.item_table .. ")", what .. ": the number behind it")
            eq(below.item_table.page_title, group)
            for name in (below:rows() .. " | "):gmatch("(.-) | ") do listed[name] = (listed[name] and "twice, " or "") .. kind end
        end
        for _idx, id in ipairs(ALL) do
            local name = plugin:getProviderDisplayName(id) .. (ModelLists.isCommunity(id) and " *" or "")
            eq(listed[name], not there[id] and ModelLists.providerKind(id) or nil, what .. ": " .. name)
        end
        for _idx, id in ipairs(IMAGE_ONLY) do
            eq(listed[plugin:getProviderDisplayName(id) .. " · pictures only"], ModelLists.providerKind(id), what .. ": " .. id)
        end
    end
    eq(menuOn(ProviderPages.buildAddProvider(world(everything()))):rows(),
        "* = not tested by KOAssistant (tap for info) | Your Own Server or Service…", "all set up: no group without a provider")
end)

TestRunner:test("with its key saved, each one stands in the list the reader is back on", function()
    local saved_dialog = OAuth.showManageDialog
    -- (the sign-in itself is the subscription's own: test_openai_codex)
    OAuth.showManageDialog = function(plugin, on_done)
        plugin.data.features.openai_codex_oauth = SIGNED_IN
        on_done()
    end
    local all = {}
    for _idx, id in ipairs(ALL) do all[#all + 1] = id end
    for _idx, id in ipairs(IMAGE_ONLY) do all[#all + 1] = id end
    for _idx, id in ipairs(all) do
        -- (Ollama needs nothing: it is on the list of those that are set up from the start)
        if id ~= "ollama" then
            local plugin = world({ provider = "custom_home", api_keys = {},
                custom_providers = { { id = "custom_home", name = "Home", base_url = "192.168.1.20:1234", api_key_required = false } } })
            local name = plugin:getProviderDisplayName(id)
            local menu = menuOn(ProviderPages.buildProvidersPage(plugin)):tap("Add Provider…", GROUPS[ModelLists.providerKind(id)])
            local before = menu:rows()
            if id ~= "openai_codex" then
                menu:tap(name)
                eq(ui:top().title, name .. " API Key")
                ui:tap("Cancel")
                eq(menu:rows(), before, name .. ": its box closed with nothing in it, still in the group")
                menu:tap(name)
                ui:type("unit-key-typed")
                ui:tap("Save")
            else
                menu:tap(name)
            end
            eq(menu.at, Schema.providerRow(id), name .. ": the menu is on its row")
            eq(#menu.item_table_stack, 0, name .. ": in the list of those that are set up")
            ok(menu:row(name), menu:rows())
            eq(plugin.data.features.provider, "custom_home", name .. ": the one in use is the one it was")
        end
    end
    OAuth.showManageDialog = saved_dialog
end)

TestRunner:test("the first key of all puts its provider in use, one for pictures alone does not", function()
    local plugin = world({})
    menuOn(ProviderPages.buildProvidersPage(plugin)):tap("Add Provider…", GROUPS.host, "Groq")
    ui:type("unit-key-typed")
    ui:tap("Save")
    eq(plugin.data.features.provider .. " " .. plugin.data.features.model, "groq " .. Defaults.ProviderDefaults.groq.model)
    eq((plugin.data.features.model_explicit or {}).groq, nil, "with its default, which is no pick of theirs")
    plugin = world({})
    menuOn(ProviderPages.buildProvidersPage(plugin)):tap("Add Provider…", GROUPS.host, "Replicate")
    ui:type("unit-key-typed")
    ui:tap("Save")
    eq(plugin.data.features.provider, nil)
end)

TestRunner:test("a server of the reader's own: what its box takes, and where they are after it", function()
    local plugin = world({ api_keys = keysFor({ "anthropic" }) })
    local menu = menuOn(ProviderPages.buildProvidersPage(plugin)):tap("Add Provider…", "Your Own Server or Service…")
    ok(ui:has("LM Studio  (port 1234)") and ui:has("Another Server or Service…"), table.concat(ui:texts(), " | "))
    ui:tap("LM Studio  (port 1234)")
    local box = ui:top()
    eq(box.fields[1].text .. " " .. box.fields[2].text, "LM Studio http://localhost:1234/v1/chat/completions", "its name and address are filled in")
    local typed = { " LM Studio ", " 192.168.1.20:1234 ", " gemma-3 " }
    box.getFields = function() return typed end
    ui:tap("Add")
    local own = plugin.data.features.custom_providers[1]
    eq(table.concat({ own.id, own.name, own.base_url, own.default_model, tostring(own.api_key_required) }, ", "),
        "custom_lm_studio, LM Studio, 192.168.1.20:1234, gemma-3, false", "without the spaces around, and no key asked for")
    eq(menu.at, Schema.providerRow("custom_lm_studio"), "back on the list, on its row")
    ok(menu:row("★ LM Studio · 192.168.1.20:1234"), menu:rows())
    -- what is missing is said, and what was typed is still there
    menu:tap("Add Provider…", "Your Own Server or Service…")
    ui:tap("Another Server or Service…")
    box = ui:top()
    for _idx, case in ipairs({ { { "", "api.example.com", "" }, "Provider name is required" }, { { "Service", " ", "" }, "Address is required" },
            { { "lm studio", "api.example.com", "" }, "A provider with this name already exists" } }) do
        said()
        typed = case[1]
        box.getFields = function() return typed end
        ui:tap("Add")
        eq(said(), case[2])
        eq(ui:top(), box)
    end
    typed = { "Service", "api.example.com", "" }
    ui:tap("Add")
    ok(menu:row("★ Service · api.example.com · no key"), "any other server is asked for its key: " .. menu:rows())
end)

TestRunner:test("the name, the address and the first model of one's own server are changed in one box", function()
    local plugin = world(everything())
    local menu = menuOn(ProviderPages.buildProvidersPage(plugin)):tap("★ Home")
    for row, field in pairs({ ["Name: Home"] = 1, ["Address: 192.168.1.20:1234"] = 2 }) do
        menu:tap(row)
        eq(ui:top().focused_field_idx, field, row .. ": the cursor is where the reader tapped")
        ui:tap("Cancel")
    end
    menu:tap("Address: ")
    ui:top().getFields = function() return { " Desk ", " desktop:1234 ", "" } end
    ui:tap("Save")
    eq(menu:rows(), "Models | Tier Models | Name: Desk | Address: desktop:1234 | API Key Required | Remove Provider…")
    menu:tap("Models")
    ok(not menu:rows():find("gemma", 1, true), "its first model is gone with the box emptied: " .. menu:rows())
    menu:backToUpperMenu()
    menu:tap("API Key Required")
    ok(menu:rows():find("^API Key: none | Models"), "it takes a key now: " .. menu:rows())
    eq(plugin:getCustomProvider("custom_home").api_key_required, true)
end)

TestRunner:test("taken away, a server of one's own is on no list, and no longer in use", function()
    local features = everything()
    features.provider, features.model, features.api_keys.custom_home = "custom_home", "llama", "unit-key-home"
    local plugin = world(features)
    local menu = menuOn(ProviderPages.buildProvidersPage(plugin)):tap("★ Home", "Remove Provider…")
    eq(ui:top().ok_text, "Remove")
    eq(yes(), "Remove Home?\n\nThe models you added there and its API key go with it.", "asked first")
    ok(not menu:rows():find("Home", 1, true) and #menu.item_table_stack == 0, "back on the list: " .. menu:rows())
    features = plugin.data.features
    eq(#features.custom_providers .. tostring(features.custom_models.custom_home) .. tostring(features.api_keys.custom_home), "0nilnil",
        "its models and its key are gone with it")
    eq(features.provider, "anthropic")
    eq(plugin:getCurrentModel(), Defaults.ProviderDefaults.anthropic.model, "with the model of the one that takes its place")

    menuOn(ProviderPages.buildProvidersPage(world(everything()))):tap("★ Home", "Remove Provider…")
    eq(yes(), "Remove Home?\n\nThe models you added there go with it.", "one without a key: nothing is said of one")
end)

-- ------------------------------------------------------------------ a model held
print("\n  [A model held]")

local function held() return ui:top().title:match("^[^\n]+") .. ": " .. table.concat(ui:texts(), " | ") end

TestRunner:test("a model's window is the same from every list, with one row more for one the reader added", function()
    local plugin = world(everything())
    local ours = ModelLists.qwen[2]
    ProviderPages.holdModel(plugin, "qwen", ours)
    local rows = table.concat(ui:texts(), " | ")
    ok(rows:find("^♥ Add to Favorites | Set as Default for Qwen | Tier: [%a, ]+ ▾ | About This Model… | Test Model | Close$"), rows)
    ui:tap("Close")
    ProviderPages.holdModel(plugin, "qwen", "qwen-of-tomorrow")
    eq(held(), "qwen-of-tomorrow: ♥ Add to Favorites | Set as Default for Qwen | Tier: None ▾ | About This Model… | Test Model | Remove from List | Close")
    ui:tap("♥ Add to Favorites")
    ui:tap("Set as Default for Qwen")
    said()
    eq(held(), "qwen-of-tomorrow: Remove from Favorites | Remove as Default for Qwen | Tier: None ▾ | About This Model… | Test Model | Remove from List | Close",
        "each says what a tap does now")
    eq(plugin:getEffectiveDefaultModel("qwen"), "qwen-of-tomorrow")
    ui:tap("Remove as Default for Qwen")
    ui:tap("Remove from Favorites")
    eq(plugin:getEffectiveDefaultModel("qwen") .. #plugin.data.features.favorite_models, Defaults.ProviderDefaults.qwen.model .. "0")
    said()
    ui:tap("Test Model")
    eq(#ui.stack, 0, "its window makes room for the test")
    local asked = plugin.asked[#plugin.asked]
    eq(asked[1] .. " " .. asked[2] .. " " .. asked[3], "testModel qwen qwen-of-tomorrow")
    asked[4].on_close()
    ok(ui:has("Test Model"), "and is back after it")
    -- its page (test_model_page.lua) opens in the window's place in the same way
    local opened
    package.loaded["koassistant.ui.model_page"] = { show = function(...) opened = { ... } end }
    ui:tap("About This Model…")
    package.loaded["koassistant.ui.model_page"] = nil
    eq(#ui.stack, 0)
    ok(opened[1] == plugin, "the plugin")
    eq(opened[2] .. " " .. opened[3], "qwen qwen-of-tomorrow")
    opened[4].on_close()
    ok(ui:has("About This Model…"), "closed, it brings the window back")
    ui:tapOutside()
    eq(#ui.stack, 0)
end)

TestRunner:test("the tiers of a model: ticked and taken back, and the usual one cannot be left without another", function()
    local plugin = world({ api_keys = keysFor({ "groq" }) })
    local usual = ModelLists.getModelForTier("groq", "fast", false)
    ProviderPages.holdModel(plugin, "groq", "a-new-model")
    ui:tap("Tier: None ▾")
    eq(ui:top().title, "Tier of a-new-model")
    ui:tap("Fast (now " .. usual .. ")")
    eq(plugin:getTierOverride("groq", "fast"), "a-new-model")
    ok(ui:has("✓ Fast"), table.concat(ui:texts(), " | "))
    ui:tap("Close")
    ok(ui:has("Tier: Fast ▾"), held())
    ui:tap("Tier: Fast ▾")
    ui:tap("✓ Fast")
    eq(plugin:getTierOverride("groq", "fast"), nil, "taken back, the tier has its usual model")
    ui:tap("Close")
    ui:tap("Close")
    -- from the usual one's own side
    ProviderPages.holdModel(plugin, "groq", usual)
    for _idx, text in ipairs(ui:texts()) do if text:find("^Tier: ") then ui:tap(text) break end end
    ui:tap("✓ Fast")
    ok(said():find(usual .. " is the usual model of this tier at Groq", 1, true), "said, not done")
    ok(ui:has("✓ Fast"), "it is ticked still")
    ui:tap("Close")
    ui:tap("Close")
    eq(#ui.stack, 0)
end)

TestRunner:test("removed from the list: asked first, and the list it was held in is made again", function()
    local plugin = world(everything())
    plugin.data.features.provider, plugin.data.features.model = "qwen", "qwen-of-tomorrow"
    local menu = menuOn(ProviderPages.buildProviderPage(plugin, "qwen")):tap("Models")
    menu:hold("★ qwen-of-tomorrow")
    ui:tap("Remove from List")
    eq(ui:top().text, "Remove qwen-of-tomorrow from the list?")
    ui:tap("Cancel")
    UIManager:close(ui:top())  -- (KOReader's question closes itself)
    ok(ui:has("Remove from List"), "left as it is: its window is still there")
    ui:tap("Remove from List")
    yes()
    eq(said(), "Removed: qwen-of-tomorrow")
    eq(#ui.stack, 0, "nothing is left over the list")
    ok(not menu:rows():find("qwen-of-tomorrow", 1, true), menu:rows())
    eq(plugin:getCurrentModel(), Defaults.ProviderDefaults.qwen.model, "the default is in use in its place")
end)

TestRunner:test("removed while it is the provider's default: the provider's own takes its place, in use or not", function()
    for _idx, in_use in ipairs({ "qwen", "anthropic" }) do
        local plugin = world(everything())
        local features = plugin.data.features
        features.provider_default_models = { qwen = "qwen-of-tomorrow", groq = "another" }
        features.provider, features.model = in_use, in_use == "qwen" and "qwen-of-tomorrow" or "claude-opus-5-6"
        plugin:removeCustomModels("qwen", { "qwen-of-tomorrow" })
        eq(features.provider_default_models.qwen, nil)
        eq(plugin:getEffectiveDefaultModel("qwen"), Defaults.ProviderDefaults.qwen.model)
        eq(plugin:getCurrentModel(), in_use == "qwen" and Defaults.ProviderDefaults.qwen.model or "claude-opus-5-6")
        eq(features.provider_default_models.groq, "another", "another provider's is its own")
    end
    -- one the plugin has in its own list too stays what it was: it can still be picked
    local plugin = world(everything())
    plugin.data.features.custom_models.qwen = { "qwen3.8-flash" }
    plugin.data.features.provider_default_models = { qwen = "qwen3.8-flash" }
    ok(models(plugin, "qwen"):find("qwen3.8-flash", 1, true) and models(plugin, "qwen"):find("(original default)", 1, true), models(plugin, "qwen"))
    plugin:removeCustomModels("qwen", { "qwen3.8-flash" })
    eq(plugin:getEffectiveDefaultModel("qwen"), "qwen3.8-flash")
end)

TestRunner:test("Add Model by Name: into the list, and in use as the reader's pick", function()
    local plugin = world(everything())
    local menu = menuOn(ProviderPages.buildProviderPage(plugin, "groq")):tap("Models", "Add Model by Name…")
    eq(ui:top().input_hint, "For example " .. Defaults.ProviderDefaults.groq.model)
    ui:type("  a-new-model ")
    ui:tap("Add")
    eq(said(), "Provider: Groq, model: a-new-model")
    ok(menu:row("★ a-new-model"), menu:rows())
    eq(plugin.data.features.model_explicit.groq, true)
    menu:tap("Add Model by Name…")
    ui:type("a-new-model")
    ui:tap("Add")
    eq(said(), "Model already exists")
    -- (with a second one added, all of them can go at once)
    plugin:saveCustomModel("groq", "another-new-model")
    menu = menuOn(ProviderPages.buildProviderPage(plugin, "groq")):tap("Models", "Remove All Added Models (2)…")
    eq(yes(), "Remove the 2 models you added at Groq?")
    ok(not menu:rows():find("★", 1, true) and not menu:rows():find("Remove All", 1, true), menu:rows())
    eq(plugin:getCurrentModel(), Defaults.ProviderDefaults.groq.model)
end)

-- ------------------------------------------------------------------ the other lists
print("\n  [The same lists elsewhere]")

TestRunner:test("the panels' lists and the pickers have the providers and the models of the settings", function()
    local plugin = world(everything())
    plugin.data.features.api_keys.xai = nil
    local list = names(ProviderPages.setUp(plugin))
    eq(menuOn(ProviderPages.buildModelPage(plugin)):rows(), list .. " | Providers & Keys…", "Model")
    eq(menuOn(plugin:buildProviderMenu(true)):rows(), list .. " | Providers & Keys…", "the panel's Provider")
    eq(menuOn(plugin:buildModelMenu(true)):rows(), models(plugin, "anthropic"), "the panel's Model")
    eq(menuOn(plugin:buildModelMenu("qwen")):rows(), models(plugin, "qwen"), "another provider's")
    require("koassistant.ui.dialogs").pickProviderModel({ plugin = plugin, on_pick = function() end, current = { provider = "xai", model = "grok-of-old" } })
    eq(table.concat(ui:texts(), " | "), names(ProviderPages.setUp(plugin, "xai")) .. " | Cancel",
        "the pickers', with the one they have now though its key is gone")
    ui:tap("Qwen")
    eq((table.concat(ui:texts(), " | "):gsub("○ ", "")), models(plugin, "qwen") .. " | Cancel")
    ui:tap("Cancel")
end)

-- ------------------------------------------------------------------ as it was found
ProviderPlugin.done()
ModelOverrides._user, ModelOverrides._derived = saved_user, saved_derived
package.loaded["datastorage"] = saved_storage
UIManager.nextTick = saved_next_tick
ui:restore()
for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^koassistant%.") then package.loaded[name] = nil end
end
for name, module in pairs(kept_modules) do package.loaded[name] = module end

return TestRunner:summary()
