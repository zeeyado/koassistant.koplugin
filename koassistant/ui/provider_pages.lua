-- Settings → Model & Keys (B291): what stands behind its rows Model, Providers & Keys and
-- Tier Models (Global). The providers that are set up, each with its models; a provider's
-- own page (its key, its models, its tiers, its own settings); the list a provider is added
-- from; the window of a long press on a model. Item tables of KOReader's menu, and the
-- dialogs over them.
--
-- ONE builder makes a provider's model rows (modelRows) and one list says which providers
-- are set up (setUp): the settings, the panels' lists and the pickers of dialogs.lua show
-- the same. A key is entered on its provider's page and nowhere else.
--
-- Every function takes the plugin first. What a menu shows and stores is asked of the
-- plugin's own methods; reading a provider's list, testing a model and AskGPT:switchModel
-- stay in main.lua, which has a method of the same name for what is called from elsewhere
-- (the settings' rows, the panels, the wizard, the picture windows).

local ConfigHelper = require("koassistant.core.config_helper")
local InfoMessage = require("ui/widget/infomessage")
local ModelLists = require("koassistant.request.model_lists")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local Notification = require("ui/widget/notification")
local SettingsSchema = require("koassistant.ui.settings_schema")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local ProviderPages = {}

-- The speed tiers, the strongest first, and what the reader calls them
local TIERS = { "frontier", "flagship", "standard", "fast", "ultrafast" }
local TIER_NAMES = {
  frontier = _("Frontier"), flagship = _("Flagship"), standard = _("Standard"),
  fast = _("Fast"), ultrafast = _("Ultrafast"),
}

-- A model's row in a menu, by its id (a menu opens on the page with the row it is told)
local MODEL_ROW = "koassistant_model:"

local function notice(text)
  UIManager:show(Notification:new{ text = text, timeout = 1.5 })
end

-- What a row of the settings is called, by its id
local function nameOfRow(id)
  return SettingsSchema.nameOf(SettingsSchema:getItemById(id))
end

-- A list that opens from another one: its name for our Settings window, and how KOReader's
-- menu makes it again on the way back from a list that was opened from it
local function asList(title, items, build)
  items.page_title = title
  items.needs_refresh, items.refresh_func = true, build
  return items
end

-- For what a row opens: the menu's list made again, on the page it shows
local function again(self, menu, build)
  return function() self:refreshTouchMenu(menu, build) end
end

-- A provider as the lists name it: ★ = one of the reader's own, * = not tested by KOAssistant
local function nameInLists(self, id)
  local name = self:getProviderDisplayName(id)
  if self:isCustomProvider(id) then return "★ " .. name end
  return ModelLists.isCommunity(id) and name .. " *" or name
end

local function byName(a, b) return a.name:lower() < b.name:lower() end

--- The providers that are set up: they have a key, are signed in or need neither; the
--- reader's own, whatever they lack; and the one in use. The built-in ones by their names,
--- then the reader's own.
--- @param also string|nil  one more that is in the list whatever it lacks (what a picker has now)
--- @return table { { id, name = as the lists show it, text = that and what it lacks
---   ("Anthropic (no key)"), ready = it lacks nothing }, ... }
function ProviderPages.setUp(self, also)
  local in_use = self:getCurrentProvider()
  local function entry(id, own)
    local ready = self:isProviderConfigured(id, own)
    if not (ready or own or id == in_use or id == also) then return nil end
    local name = nameInLists(self, id)
    return { id = id, name = name, ready = ready,
      text = ready and name or T(id == "openai_codex" and _("%1 (not signed in)") or _("%1 (no key)"), name) }
  end
  local out, own = {}, {}
  for _idx, id in ipairs(ModelLists.getAllProviders()) do out[#out + 1] = entry(id) end
  for _idx, provider in ipairs(self:getCustomProviders()) do own[#own + 1] = entry(provider.id, provider) end
  table.sort(out, byName)
  table.sort(own, byName)
  for _idx, provider in ipairs(own) do out[#out + 1] = provider end
  return out
end

--- The models of a provider, a row each: what every list of models shows. In front of a
--- name ♥ = a favorite, ★ = one the reader added; behind it the tiers it is the pick of
--- (with the reader's own picks for this provider: Tier Models, custom_models.lua; a global tier is
--- not marked), whether Ollama's server lacks it, and whose default it is.
--- @return table { { model = its id, text = the row's words, added = true for one the reader added }, ... }
function ProviderPages.modelRows(self, provider)
  local RunOptions = require("koassistant.request.run_options")
  local features = self.settings:readSetting("features") or {}
  local own = self:getCustomProvider(provider)
  local rows, seen = {}, {}
  local function add(model, added)
    if type(model) ~= "string" or model == "" or seen[model] then return end
    seen[model] = true
    rows[#rows + 1] = { model = model, added = added }
  end

  -- The model typed in with a server of the reader's own has no row among the added ones
  local added = self:getCustomModels(provider)
  if own then
    local listed = false
    for _idx, model in ipairs(added) do listed = listed or model == own.default_model end
    if not listed then add(own.default_model) end
  end
  for _idx, model in ipairs(added) do add(model, true) end
  local installed
  if provider == "ollama" then
    -- A server at home runs what was pulled there: its own list, never the plugin's. Read
    -- behind a tap alone (Refresh Installed Models, another server), and kept.
    for _idx, model in ipairs(self:getOllamaCachedModels() or {}) do
      installed = installed or {}
      installed[model] = true
      add(model)
    end
  elseif not own then
    for _idx, model in ipairs(ModelLists[provider] or {}) do add(model) end
  end
  -- The one in use where no list has it (configuration.lua names it, the server lost it)
  if self:getCurrentProvider() == provider then add(self:getCurrentModel()) end

  local tiers = {}
  for _idx, tier in ipairs(TIERS) do
    local model = ModelLists.getModelForTier(provider, tier, false)
    if model then tiers[model] = tiers[model] and tiers[model] .. "/" .. tier or tier end
  end
  local default, picked = self:getEffectiveDefaultModel(provider), self:getUserDefaultModel(provider)
  local shipped
  if own then
    shipped = own.default_model
  else
    shipped = (require("koassistant.api.defaults").ProviderDefaults[provider] or {}).model
  end
  for _idx, row in ipairs(rows) do
    local model = row.model
    local text = RunOptions.favoriteMark(features, provider, model) .. (row.added and "★ " or "") .. model
    if tiers[model] then text = text .. " · " .. tiers[model] end
    if installed and not installed[model] then text = text .. " " .. _("(not installed)") end
    if model == default then
      text = text .. " " .. (picked and picked ~= shipped and _("(your default)") or _("(default)"))
    elseif model == shipped then
      text = text .. " " .. _("(system default)")
    end
    row.text = text
  end
  return rows
end

-- A provider's models as the rows of a menu: a tap picks one for good, its provider with it.
-- `build` makes the list again; `back` (a panel's list, which closes for the window of a
-- long press) shows it again
local function modelItems(self, provider, build, back)
  local items = {}
  for _idx, row in ipairs(ProviderPages.modelRows(self, provider)) do
    items[#items + 1] = {
      text = row.text,
      radio = true,
      checked_func = function()
        return self:getCurrentProvider() == provider and self:getCurrentModel() == row.model
      end,
      callback = function() self:switchModel(provider, row.model) end,
      hold_callback = function(menu)
        ProviderPages.holdModel(self, provider, row.model, back or again(self, menu, build))
      end,
      keep_menu_open = true,
      menu_item_id = MODEL_ROW .. row.model,
    }
  end
  if not items[1] then items[1] = { text = _("No models yet"), enabled = false } end
  return items
end

--- Settings → Model & Keys → Model: which model answers. The providers that are set up, each
--- with its models behind it. Opening one changes nothing: the tap on a model does.
function ProviderPages.buildModelPage(self)
  local items = {}
  for _idx, provider in ipairs(ProviderPages.setUp(self)) do
    local id = provider.id
    items[#items + 1] = {
      text = provider.text,
      checked_func = function() return self:getCurrentProvider() == id end,
      sub_item_table_func = function() return ProviderPages.buildProviderModels(self, id) end,
      menu_item_id = SettingsSchema.providerRow(id),
    }
  end
  items[#items].separator = true
  items[#items + 1] = {
    text = nameOfRow("api_keys") .. "…",
    sub_item_table_func = function() return ProviderPages.buildProvidersPage(self) end,
    ignored_by_menu_search = true,  -- (KOReader's search finds it all once, at its own place)
  }
  return asList(nameOfRow("provider_model"), items, function() return ProviderPages.buildModelPage(self) end)
end

-- What is installed on Ollama's server, read again
local function refreshInstalled(self, on_change)
  UIManager:show(Notification:new{ text = _("Checking the server..."), timeout = 1 })
  UIManager:scheduleIn(0.2, function()
    local ids, err = self:refreshOllamaModels()
    if ids then
      notice(T(_("%1 installed model(s)"), #ids))
      on_change()
    else
      UIManager:show(InfoMessage:new{
        text = T(_("Could not reach the Ollama server: %1"), err or _("unknown error")),
      })
    end
  end)
end

-- A model by the name its provider knows it by: added to the list, and picked
local function addModelByName(self, provider, on_change)
  local InputDialog = require("ui/widget/inputdialog")
  local name, example = self:getProviderDisplayName(provider), self:getEffectiveDefaultModel(provider)
  local box
  box = InputDialog:new{
    title = _("Add Model by Name"),
    input = "",
    input_hint = example and example ~= "" and T(_("For example %1"), example) or nil,
    description = T(_("The model's exact name at %1. It is added to the list and picked."), name),
    buttons = { {
      { text = _("Cancel"), id = "close", callback = function() UIManager:close(box) end },
      { text = _("Add"), is_enter_default = true, callback = function()
        -- D6: trimmed, a trailing space from an e-reader keyboard made the id fail
        local model = (box:getInputText() or ""):match("^%s*(.-)%s*$")
        UIManager:close(box)
        if model == "" then return end
        local added, err = self:saveCustomModel(provider, model)
        if not added then return notice(err or _("Failed to add model")) end
        self:switchModel(provider, model)
        on_change()
      end },
    } },
  }
  UIManager:show(box)
  box:onShowKeyboard()
end

-- A question before something goes for good
local function askRemove(text, run)
  UIManager:show(require("ui/widget/confirmbox"):new{ text = text, ok_text = _("Remove"), ok_callback = run })
end

--- The models of one provider: to pick from (the page Model), and on the provider's own page
--- to see to them, too (`own_page`)
function ProviderPages.buildProviderModels(self, provider, own_page)
  local name = self:getProviderDisplayName(provider)
  local function build() return ProviderPages.buildProviderModels(self, provider, own_page) end
  local items = modelItems(self, provider, build)
  -- (a list of several pages opens on the one with the model in use, else with the default)
  items.open_on_menu_item_id_func = function()
    local model = self:getCurrentProvider() == provider and self:getCurrentModel()
      or self:getEffectiveDefaultModel(provider)
    return MODEL_ROW .. tostring(model)
  end

  local rows = {}
  if provider == "ollama" then
    -- (its list IS what is installed: nothing to pick from beyond it)
    rows[1] = {
      text = _("Refresh Installed Models"),
      callback = function(menu) refreshInstalled(self, again(self, menu, build)) end,
    }
  elseif self:providerSupportsFetch(provider) then
    rows[1] = {
      text = T(_("All Models at %1…"), name),
      callback = function(menu) self:startFetchModels(provider, again(self, menu, build)) end,
    }
  end
  if own_page then
    -- (KOReader's menu search finds each model once, on the page Model)
    for _idx, item in ipairs(items) do item.ignored_by_menu_search = true end
    if rows[1] then rows[1].ignored_by_menu_search = true end
    rows[#rows + 1] = {
      text = _("Add Model by Name…"),
      callback = function(menu) addModelByName(self, provider, again(self, menu, build)) end,
    }
    local added = #self:getCustomModels(provider)
    if added > 1 then
      rows[#rows + 1] = {
        text = T(_("Remove All Added Models (%1)…"), added),
        callback = function(menu)
          askRemove(T(_("Remove the %1 models you added at %2?"), added, name), function()
            self:removeCustomModels(provider)
            notice(T(_("Removed: %1 models"), added))
            again(self, menu, build)()
          end)
        end,
      }
    end
  end
  if rows[1] then items[#items].separator = true end
  for _idx, row in ipairs(rows) do
    row.keep_menu_open = true
    items[#items + 1] = row
  end
  return asList(own_page and _("Models") or name, items, build)
end

-- The model a tier has while the reader picked none for it here: custom_models.lua's, else
-- the plugin's own
local function usualTierModel(provider, tier)
  local tier_map = ModelLists._tiers[tier]
  return require("koassistant.request.model_overrides").userTierOverride(provider, tier)
      or (tier_map and tier_map[provider]) or nil
end

-- The tiers a model can be the pick of, as boxes to tick: what the row Tier Models of the
-- provider's page holds, from the model's side
local function tierItems(self, provider, model)
  local QuickPanel = require("koassistant.ui.quick_panel")
  local items = {}
  for _idx, tier in ipairs(TIERS) do
    local now = ModelLists.getModelForTier(provider, tier, false)
    local ticked = now == model
    items[#items + 1] = {
      text = now and not ticked and T(_("%1 (now %2)"), TIER_NAMES[tier], now) or TIER_NAMES[tier],
      checked_func = function() return ticked end,
      -- (a tick changes the words of the row, too: the list is made again)
      replace_items = function()
        local usual = usualTierModel(provider, tier)
        if ticked and usual == model then
          UIManager:nextTick(function()
            UIManager:show(InfoMessage:new{ text = T(_("%1 is the usual model of this tier at %2. To use another one, long-press that model and tick the tier there."),
              model, self:getProviderDisplayName(provider)) })
          end)
        else
          self:setTierOverride(provider, tier, not ticked and usual ~= model and model or nil)
        end
        return QuickPanel.popupItems(tierItems(self, provider, model))
      end,
    }
  end
  return items
end

--- The window of a long press on a model, the same in every list of models.
--- @param back function|nil  shows the list it was held in, with the values as they are then
function ProviderPages.holdModel(self, provider, model, back)
  local RunOptions = require("koassistant.request.run_options")
  local name = self:getProviderDisplayName(provider)
  local added = self:isCustomModel(provider, model)

  local function rows(win)
    local favorite = RunOptions.isFavorite(self.settings:readSetting("features") or {}, provider, model)
    local is_default = self:getUserDefaultModel(provider) == model
    local tiers = {}
    for _idx, tier in ipairs(TIERS) do
      if ModelLists.getModelForTier(provider, tier, false) == model then tiers[#tiers + 1] = TIER_NAMES[tier] end
    end
    return {
      { {
        text = favorite and _("Remove from Favorites") or RunOptions.FAVORITE_MARK .. _("Add to Favorites"),
        callback = function()
          RunOptions.toggleFavorite(self, provider, model)
          win.redraw()
        end,
      } },
      { {
        text = T(is_default and _("Remove as Default for %1") or _("Set as Default for %1"), name),
        callback = function()
          if is_default then
            self:clearUserDefaultModel(provider)
          else
            self:setUserDefaultModel(provider, model)
          end
          win.redraw()
        end,
      } },
      { {
        text = T(_("Tier: %1"), tiers[1] and table.concat(tiers, ", ") or _("None")) .. " ▾",
        callback = function()
          require("koassistant.ui.quick_panel").list(self, T(_("Tier of %1"), model),
            tierItems(self, provider, model), win.redraw)
        end,
      } },
      { {
        text = _("About This Model…"),
        callback = function()
          win.close()
          require("koassistant.ui.model_page").show(self, provider, model, { on_close = win.redraw })
        end,
      } },
      { {
        text = nameOfRow("test_connection"),
        callback = function()
          win.close()
          self:testModel(provider, model, { on_close = win.redraw })
        end,
      } },
    }
  end

  require("koassistant.ui.hold_window").show{
    plugin = self,
    name = model,
    about = T(_("A model at %1"), name),
    rows = rows,
    place = added and function(win)
      return { {
        text = _("Remove from List"),
        callback = function()
          askRemove(T(_("Remove %1 from the list?"), model), function()
            self:removeCustomModels(provider, { model })
            notice(T(_("Removed: %1"), model))
            win.leave(function() if back then back() end end)
          end)
        end,
      } }
    end or nil,
    on_close = back and function() back() end,
  }
end

--- The panels' Provider tile: the providers that are set up. A tap puts one in use, with the
--- model it starts with.
function ProviderPages.buildProviderMenu(self)
  local items = {}
  for _idx, provider in ipairs(ProviderPages.setUp(self)) do
    local id = provider.id
    items[#items + 1] = {
      text = provider.text,
      radio = true,
      checked_func = function() return self:getCurrentProvider() == id end,
      -- (one without a key asks for it: the list makes room, and what it was opened from is
      -- back after that)
      opens_dialog = not provider.ready or nil,
      callback = function(menu)
        self:useProvider(id, menu and function() menu:updateItems() end)
      end,
      keep_menu_open = true,
    }
  end
  items[#items + 1] = {
    text = nameOfRow("api_keys") .. "…",
    opens_dialog = true,
    callback = function(menu)
      self:onKOAssistantSettings("api_keys", menu and function() menu:updateItems() end)
    end,
  }
  return items
end

--- The panels' Model tile: the models of the provider in use.
--- @param provider string|nil  another one's
--- @param back function|nil  shows the list again after the window of a long press
function ProviderPages.buildModelMenu(self, provider, back)
  provider = type(provider) == "string" and provider or self:getCurrentProvider()
  return modelItems(self, provider, function() return ProviderPages.buildModelMenu(self, provider, back) end, back)
end

-- An address as a row shows it: without the endings that need not be typed
-- (ConfigHelper.serverChatUrl adds them again). Never what stands before an @ or behind
-- a ?, where a key can be.
local function shortAddress(typed)
  local address = tostring(typed or ""):gsub("%s+", ""):gsub("^%a[%w+.-]*://", ""):gsub("[?#].*$", "")
  address = address:gsub("^[^/]*@", ""):gsub("/+$", "")
  for _idx, ending in ipairs({ "/chat/completions$", "/v1$" }) do
    local shorter = address:gsub(ending, "")
    if ConfigHelper.serverChatUrl(shorter) == ConfigHelper.serverChatUrl(address) then address = shorter end
  end
  return address
end

-- Ollama's server in a word: the name the reader gave it, else its address
local function ollamaServer(self)
  local root = self:ollamaRootUrl()
  for _idx, server in ipairs(self:getOllamaEndpoints().list) do
    if server.url == root and type(server.name) == "string" and server.name ~= "" then return server.name end
  end
  local address = shortAddress(root):gsub(":11434$", "")
  return (address == "localhost" or address == "127.0.0.1") and _("this device") or address
end

-- How a provider is set up, in a word or two
local function howSetUp(self, id)
  if id == "openai_codex" then
    return self:isProviderConfigured(id) and _("signed in") or _("not signed in")
  elseif id == "ollama" then
    return ollamaServer(self)
  end
  local keys = #require("koassistant.api.base").listApiKeys(id, self.settings)
  local key = keys > 1 and T(_("%1 keys"), keys) or keys == 1 and _("key set") or _("no key")
  if ModelLists.isImageOnly(id) then return T("%1 · %2", _("pictures only"), key) end
  local own = self:getCustomProvider(id)
  if not own then return key end
  local address = shortAddress(own.base_url)
  return self:isProviderConfigured(id, own) and address or T("%1 · %2", address, key)
end

--- Settings → Model & Keys → Providers & Keys: every provider that is set up, and how
function ProviderPages.buildProvidersPage(self)
  local items = {}
  local function add(id, name)
    items[#items + 1] = {
      text = T("%1 · %2", name, howSetUp(self, id)),
      sub_item_table_func = function() return ProviderPages.buildProviderPage(self, id) end,
      menu_item_id = SettingsSchema.providerRow(id),
    }
  end
  for _idx, provider in ipairs(ProviderPages.setUp(self)) do add(provider.id, provider.name) end
  -- A key that only draws pictures (Replicate) makes no chat provider
  for _idx, id in ipairs(ModelLists.getImageOnlyProviders()) do
    if #require("koassistant.api.base").listApiKeys(id, self.settings) > 0 then add(id, nameInLists(self, id)) end
  end
  items[#items].separator = true
  items[#items + 1] = {
    text = _("Add Provider…"),
    sub_item_table_func = function() return ProviderPages.buildAddProvider(self) end,
  }
  return asList(nameOfRow("api_keys"), items, function() return ProviderPages.buildProvidersPage(self) end)
end

--- A provider's own page: its key (or its sign-in, its server), its models, its tiers, the
--- settings that are its alone, and for a server of the reader's own its name and address
function ProviderPages.buildProviderPage(self, provider)
  local Base = require("koassistant.api.base")
  local name = self:getProviderDisplayName(provider)
  local own = self:getCustomProvider(provider)
  local function build() return ProviderPages.buildProviderPage(self, provider) end
  local items = {}
  local function add(row)
    row.keep_menu_open = true
    items[#items + 1] = row
  end

  local keys = #Base.listApiKeys(provider, self.settings)
  if provider == "openai_codex" then
    add{
      text = self:isProviderConfigured(provider) and _("Signed In…") or _("Sign In…"),
      callback = function(menu)
        require("koassistant.api.openai_codex_oauth").showManageDialog(self, again(self, menu, build))
      end,
    }
  elseif provider == "ollama" then
    add{
      text = T(_("Server: %1"), ollamaServer(self)),
      callback = function(menu) self:showOllamaServerManager(again(self, menu, build)) end,
    }
    -- Ollama sizes its context window PER REQUEST and truncates anything longer without a
    -- word, so the plugin can send a fitted num_ctx. The cap is the VRAM dial for that (and
    -- the way out for a tuned local setup).
    add{
      text = T(_("Context Window: %1"), self:ollamaContextLabel()),
      help_text = _("Ollama gives each request a context window and quietly cuts anything longer. By default your server decides how big it is; KOAssistant can instead fit one to each request, up to a limit you set here."),
      sub_item_table_func = function()
        local sizes = self:buildOllamaContextMenu()
        sizes.page_title = _("Context Window")
        return sizes
      end,
    }
  elseif not own or own.api_key_required ~= false or keys > 0 then
    add{
      text = keys > 1 and T(_("API Keys: %1"), keys) or keys == 1 and _("API Key: set") or _("API Key: none"),
      callback = function(menu)
        local show = keys > 0 and ProviderPages.showApiKeyManager or ProviderPages.showApiKeyDialog
        show(self, provider, name, own ~= nil and own.api_key_required == false, again(self, menu, build))
      end,
    }
  end
  if ModelLists.isImageOnly(provider) then return asList(name, items, build) end

  add{
    text = _("Models"),
    sub_item_table_func = function() return ProviderPages.buildProviderModels(self, provider, true) end,
  }
  add{
    text = _("Tier Models"),
    sub_item_table_func = function() return ProviderPages.buildTierMenu(self, provider) end,
  }
  -- The provider's own settings: rows of the schema (its region, Z.AI's search engine)
  for _idx, row in ipairs(SettingsSchema:getItemById("api_keys").foot_rows) do
    if row.provider == provider then
      add(require("koassistant.ui.settings_manager"):createMenuItem(self, row, SettingsSchema))
    end
  end
  -- What its refusals of a setting taught about its models (B953): there while there is a
  -- lesson, about a listed model too
  local taught = #require("koassistant.request.model_overrides").learnedModels(provider)
  if taught > 0 then
    add{
      text = T(_("Forget Refused Settings (%1)…"), taught),
      callback = function(menu) ProviderPages.showRefusedSettings(self, provider, again(self, menu, build)) end,
    }
  end
  if own then
    items[#items].separator = true
    add{
      text = T(_("Name: %1"), own.name),
      callback = function(menu) ProviderPages.showEditCustomProviderDialog(self, own, again(self, menu, build), 1) end,
    }
    add{
      text = T(_("Address: %1"), shortAddress(own.base_url)),
      callback = function(menu) ProviderPages.showEditCustomProviderDialog(self, own, again(self, menu, build), 2) end,
    }
    add{
      text = _("API Key Required"),
      help_text = _("Turn this off for a server that takes requests without a key, as most programs on a computer at home do."),
      checked_func = function() return (self:getCustomProvider(provider) or own).api_key_required ~= false end,
      callback = function(menu)
        local now = (self:getCustomProvider(provider) or own).api_key_required ~= false
        self:updateCustomProvider(provider, { api_key_required = not now })
        again(self, menu, build)()  -- (the row for the key comes or goes)
      end,
    }
    add{
      text = _("Remove Provider…"),
      callback = function(menu)
        askRemove(T(keys > 0 and _("Remove %1?\n\nThe models you added there and its API key go with it.")
            or _("Remove %1?\n\nThe models you added there go with it."), name), function()
          self:removeCustomProvider(provider)
          notice(T(_("Removed: %1"), name))
          if menu then menu:backToUpperMenu(true) end
        end)
      end,
    }
  end
  return asList(name, items, build)
end

-- Programs on a computer at home that speak OpenAI's format, with the port each uses
local LOCAL_PROVIDER_PRESETS = {
  { name = "LM Studio",     port = 1234, desc = _("Popular GUI, drag-and-drop models") },
  { name = "llama.cpp",     port = 8080, desc = _("Fast CLI server (llama-server)") },
  { name = "Jan",           port = 1337, desc = _("Desktop app, easy setup") },
  { name = "vLLM",          port = 8000, desc = _("Production-grade serving") },
  { name = "KoboldCpp",     port = 5001, desc = _("Optimized for creative writing") },
  { name = "LocalAI",       port = 8080, desc = _("Drop-in OpenAI replacement") },
}

-- The list of those programs, and any other server under them
-- @param on_change function(id)  run once one was added
local function showServerPrograms(self, on_change)
  local dialog
  local function row(text, preset)
    return { {
      text = text,
      callback = function()
        UIManager:close(dialog)
        ProviderPages.showAddCustomProviderDialog(self, preset, on_change)
      end,
    } }
  end
  local buttons = {}
  for _idx, preset in ipairs(LOCAL_PROVIDER_PRESETS) do
    buttons[#buttons + 1] = row(T("%1  (%2)", preset.name, T(_("port %1"), preset.port)), {
      name = preset.name,
      base_url = string.format("http://localhost:%d/v1/chat/completions", preset.port),
      api_key_required = false,
    })
  end
  buttons[#buttons + 1] = row(_("Another Server or Service…"))
  buttons[#buttons + 1] = { { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end } }
  dialog = require("ui/widget/buttondialog"):new{
    title = _("Your Own Server or Service"),
    info_text = _("Pick the program and its name and address are filled in. Where it runs on another computer, that computer's address goes in place of localhost."),
    buttons = buttons,
  }
  UIManager:show(dialog)
end

-- The groups a provider is added from, by what kind of provider it is (ModelLists.providerKind)
local GROUPS = {
  { kind = "maker",  name = _("Makers of Models") },
  { kind = "router", name = _("Many Makers Through One Key") },
  { kind = "host",   name = _("Hosts of Open Models") },
}

-- The built-in providers of a kind that are not set up, by their names
local function notSetUp(self, kind)
  local there, out = {}, {}
  for _idx, provider in ipairs(ProviderPages.setUp(self)) do there[provider.id] = true end
  local function add(id, says)
    if there[id] or ModelLists.providerKind(id) ~= kind then return end
    local name = nameInLists(self, id)
    out[#out + 1] = { id = id, name = says and T("%1 · %2", name, says) or name }
  end
  for _idx, id in ipairs(ModelLists.getAllProviders()) do add(id) end
  for _idx, id in ipairs(ModelLists.getImageOnlyProviders()) do
    if #require("koassistant.api.base").listApiKeys(id, self.settings) == 0 then add(id, _("pictures only")) end
  end
  table.sort(out, byName)
  return out
end

--- Providers & Keys → Add Provider…: a server of the reader's own, and the built-in
--- providers that are not set up. With its key saved, one is set up: back on the list of
--- those that are, where it now stands.
function ProviderPages.buildAddProvider(self)
  -- `levels` = the lists between this one and that list
  local function done(menu, id, levels)
    for _i = 1, levels do menu:backToUpperMenu(true) end
    menu:updateItems(1, SettingsSchema.providerRow(id))
  end
  local function group(kind, name)
    local items = {}
    for _idx, provider in ipairs(notSetUp(self, kind)) do
      local id = provider.id
      items[#items + 1] = {
        text = provider.name,
        keep_menu_open = true,
        callback = function(menu)
          self:offerKey(id, function()
            -- (a box closed with nothing in it leaves the reader where they are)
            if menu and self:isProviderConfigured(id) then done(menu, id, 2) end
          end)
        end,
      }
    end
    return asList(name, items, function() return group(kind, name) end)
  end

  local items = {
    {
      text = _("* = not tested by KOAssistant (tap for info)"),
      keep_menu_open = true,
      callback = function()
        UIManager:show(InfoMessage:new{
          text = _("A provider marked * was set up from what it writes about itself and from what readers report. KOAssistant has not tried it with a key of its own, so its list of models may be out of date: All Models at… in its list shows what it has today, and Test Model (long-press a model) tells you whether it works with your key.\n\nThe others were tried."),
        })
      end,
    },
    {
      text = _("Your Own Server or Service…"),
      keep_menu_open = true,
      separator = true,
      callback = function(menu)
        showServerPrograms(self, function(id) if menu then done(menu, id, 1) end end)
      end,
    },
  }
  for _idx, kind in ipairs(GROUPS) do
    local left = #notSetUp(self, kind.kind)
    if left > 0 then
      items[#items + 1] = {
        text = T(_("%1 (%2)"), kind.name, left),
        sub_item_table_func = function() return group(kind.kind, kind.name) end,
      }
    end
  end
  return asList(_("Add Provider"), items, function() return ProviderPages.buildAddProvider(self) end)
end

-- The box a server of the reader's own is added with
-- @param preset table: Optional pre-fill values {name, base_url, api_key_required}
-- @param on_change function: optional, called after a successful add with the
--        new provider's id
-- @param on_cancel function: optional, called when the dialog is cancelled
function ProviderPages.showAddCustomProviderDialog(self, preset, on_change, on_cancel)
  local self_ref = self

  local dialog
  dialog = MultiInputDialog:new{
    title = preset and T(_("Add: %1"), preset.name) or _("Your Own Server or Service"),
    fields = {
      {
        text = preset and preset.name or "",
        hint = _("Name (for example LM Studio)"),
      },
      {
        text = preset and preset.base_url or "",
        hint = _("Address (for example 192.168.1.20:1234, or https://api.example.com/v1)"),
      },
      {
        text = "",
        hint = _("Model (optional)"),
      },
    },
    buttons = {
      {
        {
          text = _("Cancel"),
          id = "close",
          callback = function()
            UIManager:close(dialog)
            if on_cancel then on_cancel() end
          end,
        },
        {
          text = _("Add"),
          callback = function()
            local fields = dialog:getFields()
            -- D6: trimmed, a trailing space from an e-reader keyboard broke the URL or the id
            local name = (fields[1] or ""):match("^%s*(.-)%s*$")
            local base_url = (fields[2] or ""):match("^%s*(.-)%s*$")
            local default_model = (fields[3] or ""):match("^%s*(.-)%s*$")

            local api_key_required = true
            if preset and preset.api_key_required ~= nil then api_key_required = preset.api_key_required end

            local success, result = self_ref:saveCustomProvider({
              name = name,
              base_url = base_url,
              default_model = default_model,
              api_key_required = api_key_required,
            })

            if success then
              UIManager:close(dialog)
              UIManager:show(Notification:new{
                text = T(_("Added provider: %1"), name),
                timeout = 1.5,
              })
              if on_change then on_change(result) end
            else
              UIManager:show(Notification:new{
                text = result,
                timeout = 2,
              })
            end
          end,
        },
      },
    },
  }
  UIManager:show(dialog)
  dialog:onShowKeyboard()
end

-- The box its name, its address and its first model are changed in
-- @param on_change function: optional, called after a successful save
-- @param field number: optional, the one of the three to type in first
function ProviderPages.showEditCustomProviderDialog(self, provider, on_change, field)
  local self_ref = self

  local dialog
  dialog = MultiInputDialog:new{
    title = T(_("Edit: %1"), provider.name),
    focused_field_idx = field,
    fields = {
      {
        text = provider.name or "",
        hint = _("Name"),
      },
      {
        text = provider.base_url or "",
        hint = _("Address"),
      },
      {
        text = provider.default_model or "",
        hint = _("Model (optional)"),
      },
    },
    buttons = {
      {
        {
          text = _("Cancel"),
          id = "close",
          callback = function()
            UIManager:close(dialog)
          end,
        },
        {
          text = _("Save"),
          callback = function()
            local fields = dialog:getFields()
            -- D6: trimmed, a trailing space from an e-reader keyboard broke the URL or the id
            local name = (fields[1] or ""):match("^%s*(.-)%s*$")
            local base_url = (fields[2] or ""):match("^%s*(.-)%s*$")
            local default_model = (fields[3] or ""):match("^%s*(.-)%s*$")

            if name == "" then
              UIManager:show(Notification:new{
                text = _("Provider name is required"),
                timeout = 2,
              })
              return
            end

            if base_url == "" then
              UIManager:show(Notification:new{
                text = _("Address is required"),
                timeout = 2,
              })
              return
            end

            self_ref:updateCustomProvider(provider.id, {
              name = name,
              base_url = base_url,
              default_model = default_model,
            })

            UIManager:close(dialog)
            UIManager:show(Notification:new{
              text = T(_("Updated: %1"), name),
              timeout = 1.5,
            })
            if on_change then on_change() end
          end,
        },
      },
    },
  }
  UIManager:show(dialog)
  dialog:onShowKeyboard()
end

-- Tier GUI (docs/tier_gui_plan.md): edit this provider's speed ladder. Tiers are
-- RELATIVE — per-action model_tier hints and the ⚡ "fastest" walk resolve
-- through them, always within the current provider. The GUI layer
-- (features.tier_overrides) beats custom_models.lua placements, which beat the
-- curated defaults in koassistant/request/model_lists.lua.
function ProviderPages.buildTierMenu(self, provider)
  local self_ref = self

  local function buildPickList(tier)
    local pick = {}
    -- (the rows say which tiers a model is the pick of: made again after a change)
    local function set(menu, model)
      self_ref:setTierOverride(provider, tier, model)
      again(self_ref, menu, function() return buildPickList(tier) end)()
    end
    -- Tier description behind a tap (rows truncate, descriptions don't fit)
    local info = ModelLists.getTierInfo(tier)
    if info and info.description then
      pick[#pick + 1] = {
        text = T(_("About: %1"), TIER_NAMES[tier]),
        keep_menu_open = true,
        callback = function()
          UIManager:show(InfoMessage:new{ text = info.description })
        end,
      }
    end
    pick[#pick + 1] = {
      text_func = function()
        local def = usualTierModel(provider, tier)
        return def and T(_("Default (%1)"), def) or _("Default (not set)")
      end,
      checked_func = function()
        return self_ref:getTierOverride(provider, tier) == nil
      end,
      callback = function(menu) set(menu, nil) end,
    }
    local rows, override = ProviderPages.modelRows(self, provider), self:getTierOverride(provider, tier)
    -- (the pick of now is there even when no list has it: it can be seen, and taken back)
    local listed = override == nil
    for _idx, row in ipairs(rows) do listed = listed or row.model == override end
    if not listed then rows[#rows + 1] = { model = override, text = override } end
    for _idx, row in ipairs(rows) do
      local m = row.model
      pick[#pick + 1] = {
        text = row.text,
        checked_func = function()
          return self_ref:getTierOverride(provider, tier) == m
        end,
        callback = function(menu) set(menu, m) end,
        hold_callback = function(touchmenu_instance)
          ProviderPages.holdModel(self_ref, provider, m,
            again(self_ref, touchmenu_instance, function() return buildPickList(tier) end))
        end,
      }
    end
    pick.page_title = TIER_NAMES[tier]
    return pick
  end

  -- Menu rows truncate rather than wrap, so the explanation lives behind a tap
  -- (maintainer 2026-08-09: long disabled info rows overflow the row width)
  local items = {
    {
      text = _("About tiers"),
      keep_menu_open = true,
      callback = function()
        UIManager:show(InfoMessage:new{
          text = _("A speed ladder for this provider: actions that declare a speed tier (like Quick Define and Translate) and the Quick Answer preset pick their model from it.\n\nTiers never switch providers: use a per-action provider pin or a global tier pin for that.\n\nFrontier is never chosen automatically."),
        })
      end,
    },
  }
  -- Masking marker (tier GUI phase 2): global pins outrank this ladder for
  -- tier-invoking requests — say so instead of letting the rows look dead.
  do
    local pinned = {}
    for _idx, tier in ipairs(TIERS) do
      if self_ref:getGlobalTierPin(tier) then
        pinned[#pinned + 1] = TIER_NAMES[tier]
      end
    end
    if #pinned > 0 then
      local pinned_list = table.concat(pinned, ", ")
      table.insert(items, {
        text = T(_("Global pins: %1"), pinned_list),
        keep_menu_open = true,
        callback = function()
          UIManager:show(InfoMessage:new{
            text = T(_("Global tier pins override this ladder for: %1.\n\nEdit them under %2."), pinned_list,
              SettingsSchema.pathOf("global_tier_pins")),
          })
        end,
      })
    end
  end
  for _idx, tier in ipairs(TIERS) do
    items[#items + 1] = {
      text_func = function()
        local override = self_ref:getTierOverride(provider, tier)
        if override then
          return T(_("%1: %2 (custom)"), TIER_NAMES[tier], override)
        end
        local def = usualTierModel(provider, tier)
        if def then
          return T(_("%1: %2"), TIER_NAMES[tier], def)
        end
        return T(_("%1: not set"), TIER_NAMES[tier])
      end,
      sub_item_table_func = function()
        return buildPickList(tier)
      end,
    }
  end
  items[#items + 1] = {
    text = _("Reset all tiers to defaults"),
    keep_menu_open = true,
    enabled_func = function() return self_ref:hasTierOverrides(provider) end,
    callback = function(touchmenu_instance)
      self_ref:clearTierOverrides(provider)
      UIManager:show(Notification:new{
        text = _("Tier customizations cleared"),
        timeout = 1.5,
      })
      self_ref:refreshTouchMenu(touchmenu_instance, function()
        return ProviderPages.buildTierMenu(self_ref, provider)
      end)
    end,
  }
  items.page_title = _("Tier Models")
  return items
end

-- Global tier pins screen (tier GUI phase 2, docs/tier_gui_plan.md; schema
-- callback "buildGlobalTierMenu"): each slot either follows the active
-- provider's ladder (default) or pins ONE provider+model that any
-- tier-invoking request (action model_tier hints, the ⚡ fastest walk)
-- switches to — for that request only, via the model-override rebase. Normal
-- chats, explicit picks and action pins are never affected. A pin whose
-- provider loses its key silently falls back to the ladder.
function ProviderPages.buildGlobalTierMenu(self)
  local self_ref = self
  local items = {
    {
      text = _("About global pins"),
      keep_menu_open = true,
      callback = function()
        UIManager:show(InfoMessage:new{
          text = _("Each tier either follows the active provider's ladder (default) or pins one provider and model.\n\nA pin applies only when an action or Quick Answer asks for a speed tier, and overrides the selected provider and model for that request only.\n\nIf the pinned provider has no usable API key, the pin is ignored and the active provider's ladder applies."),
        })
      end,
    },
  }
  for _idx, tier in ipairs(TIERS) do
    items[#items + 1] = {
      text_func = function()
        local pin = self_ref:getGlobalTierPin(tier)
        if pin then
          return T(_("%1: %2 · %3"), TIER_NAMES[tier], self_ref:getProviderDisplayName(pin.provider), pin.model)
        end
        return T(_("%1: Follow active provider"), TIER_NAMES[tier])
      end,
      keep_menu_open = true,
      callback = function(touchmenu_instance)
        local function refresh()
          self_ref:refreshTouchMenu(touchmenu_instance, function()
            return self_ref:buildGlobalTierMenu()
          end)
        end
        require("koassistant.ui.dialogs").pickProviderModel({
          plugin = self_ref,
          current = self_ref:getGlobalTierPin(tier),
          top_row = {
            text = _("Follow active provider (default)"),
            callback = function()
              self_ref:setGlobalTierPin(tier, nil)
              refresh()
            end,
          },
          on_pick = function(provider_id, model_name)
            self_ref:setGlobalTierPin(tier, { provider = provider_id, model = model_name })
            refresh()
          end,
        })
      end,
    }
  end
  items[#items + 1] = {
    text = _("Clear all pins"),
    keep_menu_open = true,
    enabled_func = function()
      local features = self.settings:readSetting("features") or {}
      return type(features.global_tier_models) == "table"
        and next(features.global_tier_models) ~= nil
    end,
    callback = function(touchmenu_instance)
      local features = self.settings:readSetting("features") or {}
      features.global_tier_models = nil
      self.settings:saveSetting("features", features)
      self.settings:flush()
      self:updateConfigFromSettings()
      UIManager:show(Notification:new{
        text = _("Global tier pins cleared"),
        timeout = 1.5,
      })
      self_ref:refreshTouchMenu(touchmenu_instance, function()
        return self_ref:buildGlobalTierMenu()
      end)
    end,
  }
  return items
end

--- What a provider's refusals of a setting taught about its models (B953;
--- ModelOverrides.learned), in words, and the one way to forget it: the row
--- "Forget Refused Settings (N)…" of the provider's page. A lesson can
--- be wrong (a refusal's sentence is read, not a stated rule) and a provider
--- can change a model's rules: forgotten, the settings go out as before at the
--- next request, and a refusal teaches again.
--- @param provider string  the provider's id (a reader's own: custom_<slug>)
--- @param on_change function|nil  run after a forget (the menu's refresh)
function ProviderPages.showRefusedSettings(self, provider, on_change)
  local ConfirmBox = require("ui/widget/confirmbox")
  local ModelOverrides = require("koassistant.request.model_overrides")
  local models = ModelOverrides.learnedModels(provider)
  if #models == 0 then return end
  local SHOWN = 6  -- models named: the question stays on one screen
  local lines = { _("A provider refused a setting for these models. KOAssistant now sends them what they accept:"), "" }
  for i = 1, math.min(#models, SHOWN) do
    local learned = models[i].learned
    lines[#lines + 1] = models[i].model
    if learned.reasoning_param == false then
      lines[#lines + 1] = "• " .. _("Takes no reasoning setting")
    else
      if learned.can_disable == false then
        lines[#lines + 1] = "• " .. _("Always reasons: Off sends its lowest level")
      end
      if type(learned.efforts) == "table" and #learned.efforts > 0 then
        lines[#lines + 1] = "• " .. T(_("Reasoning levels: %1"), table.concat(learned.efforts, ", "))
      elseif type(learned.no_efforts) == "table" and #learned.no_efforts > 0 then
        lines[#lines + 1] = "• " .. T(_("Lacks the reasoning level: %1"), table.concat(learned.no_efforts, ", "))
      end
    end
    if learned.forced_tool == false then
      lines[#lines + 1] = "• " .. _("Picks for itself whether to search the text")
    end
    if learned.temperature == false then
      lines[#lines + 1] = "• " .. _("Takes no temperature")
    end
    if learned.tools == false then
      lines[#lines + 1] = "• " .. _("Cannot search the text: it takes no tools")
    end
    if learned.thinking_back then
      lines[#lines + 1] = "• " .. _("Wants its reasoning sent back after a lookup")
    end
    if learned.pictures ~= nil then
      lines[#lines + 1] = "• " .. (learned.pictures and _("Is sent images, as you chose") or _("Does not read images"))
    end
    if learned.thinking_count == false then
      lines[#lines + 1] = "• " .. _("Sends no running count of its thinking")
    end
    if learned.context then
      lines[#lines + 1] = "• " .. T(_("Takes %1 tokens, the text and the answer together"),
        require("koassistant.request.model_about").exactTokens(learned.context))
    end
  end
  if #models > SHOWN then
    lines[#lines + 1] = T(_("and %1 more"), #models - SHOWN)
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = _("Forget this? The next request tries the settings again.")
  UIManager:show(ConfirmBox:new{
    text = table.concat(lines, "\n"),
    ok_text = _("Forget"),
    ok_callback = function()
      ModelOverrides.forgetLearned(provider)
      UIManager:show(Notification:new{
        text = _("Forgotten. The next request tries the settings again."),
        timeout = 2,
      })
      if on_change then on_change() end
    end,
  })
end

-- Helper: Mask API key for display (e.g., "sk-...abc123")
local function maskApiKey(key)
  if not key or key == "" then return "" end
  local len = #key
  if len <= 8 then
    return string.rep("*", len)
  end
  -- Show first 3 and last 4 characters
  return key:sub(1, 3) .. "..." .. key:sub(-4)
end

-- Helper: Check if apikeys.lua has a real (non-placeholder) key for provider
local function hasFileApiKey(provider)
  -- Shape-safe via the shared enumerator (string / array / {key, alias} entries;
  -- placeholders filtered): nil settings = file entries only.
  return #require("koassistant.api.base").listApiKeys(provider, nil) > 0
end

-- Count of usable entries in one provider's GUI key store value (legacy string
-- or the multi-key array shape).
local function guiKeyCount(value)
  if type(value) == "string" then
    return value ~= "" and 1 or 0
  end
  if type(value) == "table" then
    return #value
  end
  return 0
end

-- The first API key switches the main provider to it (a fresh install). A
-- reader whose provider needs no key of this kind (the OpenAI Subscription's
-- sign-in, Ollama, a configuration.lua key) or who already has another key is
-- adding a provider, not choosing one; re-saving the current provider's own
-- key switches nothing either (the sweep of 2026-11-06). A key that only
-- draws pictures (Replicate) never makes its provider the chat provider.
local function firstKeySwitches(current, provider, current_configured, other_keys)
  return current ~= provider and not current_configured and not other_keys
    and not require("koassistant.request.model_lists").isImageOnly(provider)
end

-- Helper: Check if user has any API keys configured (GUI or file), excluding a specific provider
local function hasAnyApiKeys(gui_keys, exclude_provider)
  -- Check GUI keys
  for provider, key in pairs(gui_keys or {}) do
    -- a key that only draws pictures is no chat provider in use
    if provider ~= exclude_provider and guiKeyCount(key) > 0 and not ModelLists.isImageOnly(provider) then
      return true
    end
  end
  -- Check apikeys.lua file
  local builtin_providers = ModelLists.getAllProviders()
  for _idx, provider in ipairs(builtin_providers) do
    if provider ~= exclude_provider and hasFileApiKey(provider) then
      return true
    end
  end
  return false
end

-- Show dialog to enter/edit API key for a provider
-- @param provider string: Provider ID
-- @param display_name string: Display name (optional: the provider's own)
-- @param key_optional boolean: If true, shows hint that key is optional (for local servers)
-- @param on_change function: optional, called after save/clear (status markers in menu rows)
-- @param append boolean: optional, Save ADDS a key to the GUI list instead of replacing
--        the stored value (the key manager's "Add API key..." row; Clear is hidden —
--        per-key deletion lives in the manager)
-- @param quiet boolean: optional, no notice after Save: on_change gets its words and the
--        caller says them (the wizard, whose next window would stand under the notice)
function ProviderPages.showApiKeyDialog(self, provider, display_name, key_optional, on_change, append, on_cancel, quiet)
  local self_ref = self
  display_name = display_name or self:getProviderDisplayName(provider)
  local features = self.settings:readSetting("features") or {}
  local gui_keys = features.api_keys or {}
  local current_value = gui_keys[provider]
  local current_key = (not append and type(current_value) == "string") and current_value or ""
  local masked = maskApiKey(current_key)
  local has_file_key = hasFileApiKey(provider)

  -- Build hint text
  local hint_text
  if append then
    hint_text = _("Enter additional API key...")
  elseif masked ~= "" then
    hint_text = T(_("Current: %1"), masked)
  elseif has_file_key then
    hint_text = _("Using key from apikeys.lua")
  elseif key_optional then
    hint_text = _("Optional - leave empty for local servers")
  else
    hint_text = _("Enter API key...")
  end
  -- Where a key comes from, and the way that spares typing it: the two things
  -- a new reader cannot know (B1063). A provider with no address of its own
  -- here (Ollama, a custom one) gets neither.
  local address = require("koassistant.request.model_lists").keyAddress(provider, features)
  if address then
    hint_text = hint_text .. "\n\n" .. T(_("Where to get one: %1"), address)
      .. "\n\n" .. _("Long to type? From a file… reads it from a text file that you copy over from a computer.")
  end
  -- KOReader's selection starts at the start of the letters and digits under
  -- the finger, and a dot, dash or underscore ends them: a key copied in a
  -- file opened in KOReader loses its start ("AQ.", "sk-") unless the hold
  -- began on its first character, and nothing at Save can tell (#125).
  hint_text = hint_text .. "\n\n" .. _("Copied it in KOReader? Check its first characters after pasting: a selection can leave them out.")

  local InputDialog = require("ui/widget/inputdialog")
  local input_dialog
  input_dialog = InputDialog:new{
    title = display_name .. " " .. _("API Key"),
    input = "",  -- Start empty, show hint with masked value
    input_hint = hint_text,
    input_type = "text",
    use_available_height = true,
    buttons = {
      {
        {
          -- a key a computer wrote (B1103): it lands in this box, Save keeps it
          text = _("From a file…"),
          callback = function()
            local function back() input_dialog:onShowKeyboard() end
            input_dialog:onCloseKeyboard()  -- (it stays above every window)
            require("koassistant.ui.key_file").pick{
              mask = maskApiKey,
              on_key = function(key)
                input_dialog:setInputText(key, nil, false)  -- (the cursor after it, as after a paste)
                back()
              end,
              on_cancel = back,
            }
          end,
        },
      },
      {
        {
          text = _("Cancel"),
          id = "close",
          callback = function()
            UIManager:close(input_dialog)
            -- the screen that opened this dialog comes back (the wizard's
            -- provider list; the sweep of 2026-11-06)
            if on_cancel then on_cancel() end
          end,
        },
        {
          text = _("Clear"),
          enabled = current_key ~= "",
          callback = function()
            local f = self_ref.settings:readSetting("features") or {}
            f.api_keys = f.api_keys or {}
            f.api_keys[provider] = nil
            self_ref.settings:saveSetting("features", f)
            self_ref.settings:flush()
            UIManager:close(input_dialog)
            UIManager:show(InfoMessage:new{
              text = T(_("%1 API key cleared"), display_name),
              timeout = 2,
            })
            if on_change then on_change() end
          end,
        },
        {
          text = _("Save"),
          is_enter_default = true,
          callback = function()
            local raw_key = input_dialog:getInputText() or ""
            -- Strip everything an auth header cannot carry: whitespace ANYWHERE
            -- (not just the ends) plus NBSP / zero-width / BOM. On Kindle the key
            -- is usually copied out of a text file opened in KOReader, and a key
            -- long enough to wrap arrives with the line break inside it.
            local new_key = require("koassistant.api.base").sanitizeKey(raw_key)
            local removed = #(raw_key:gsub("^%s*(.-)%s*$", "%1")) - #new_key
            if new_key and new_key ~= "" then
              local f = self_ref.settings:readSetting("features") or {}
              f.api_keys = f.api_keys or {}
              -- Check if this is the user's first API key (before saving)
              local current = self_ref:getCurrentProvider()
              local is_first_key = firstKeySwitches(current, provider,
                self_ref:isProviderConfigured(current), hasAnyApiKeys(f.api_keys, provider))
              local stored = f.api_keys[provider]
              if append or type(stored) == "table" then
                -- Multi-key shape: append as a { key } entry, converting a legacy
                -- single string in place. Never replace an existing list — even a
                -- non-append call must not nuke keys the manager owns.
                local list
                if type(stored) == "table" then
                  list = stored
                elseif type(stored) == "string" and stored ~= "" then
                  list = { { key = stored } }
                else
                  list = {}
                end
                table.insert(list, { key = new_key })
                f.api_keys[provider] = list
              else
                f.api_keys[provider] = new_key
              end
              -- The key just saved is the key in use (#125): an added key used
              -- to wait behind the first one until it was tapped in the key
              -- list, so a reader replacing a dead key kept sending the dead one.
              f.api_key_selected = f.api_key_selected or {}
              f.api_key_selected[provider] = require("koassistant.api.base").keyFingerprint(new_key)
              local message = T(_("%1 API key saved"), display_name)
              if removed > 0 then
                -- Never silent: the user typed/pasted something we changed.
                message = T(_("%1 API key saved (%2 stray character(s) removed)"),
                  display_name, removed)
              end
              -- Auto-select provider if this is the first API key
              if is_first_key then
                ModelLists.putInUse(f, provider, self_ref:getEffectiveDefaultModel(provider))
                message = T(_("%1 API key saved. %1 selected as provider."), display_name)
              end
              self_ref.settings:saveSetting("features", f)
              self_ref.settings:flush()
              self_ref:updateConfigFromSettings()
              UIManager:close(input_dialog)
              if not quiet then
                UIManager:show(InfoMessage:new{
                  text = message,
                  timeout = 2,
                })
              end
              if on_change then on_change(message) end
            else
              UIManager:close(input_dialog)
              if on_cancel then on_cancel() end
            end
          end,
        },
      },
    },
  }
  UIManager:show(input_dialog)
  input_dialog:onShowKeyboard()
end

-- Multi-key manager (2026-08-15): list every configured key for a provider with
-- provenance, pick the active one, add / rename / delete keys added in the app.
-- apikeys.lua entries are listed read-only (edit the file to change them; entries
-- there may carry their own alias: { key = "...", alias = "name" }). The selection
-- is stored as a masked FINGERPRINT (features.api_key_selected[provider]), never
-- the key itself, and resolves inside BaseHandler.getApiKey — the single
-- chokepoint — so chat, provider tests and image generation all follow it. A
-- stale fingerprint (key deleted, file edited) silently falls back to the default
-- GUI-then-file order.
function ProviderPages.showApiKeyManager(self, provider, display_name, key_optional, on_change)
  local self_ref = self
  local Base = require("koassistant.api.base")
  display_name = display_name or self:getProviderDisplayName(provider)
  local ButtonDialog = require("ui/widget/buttondialog")

  -- Normalize this provider's GUI store to the list shape and run fn(list, idx)
  -- on the entry matching fp; persists and returns true when fn changed it.
  local function mutateGuiEntry(fp, fn)
    local f = self_ref.settings:readSetting("features") or {}
    f.api_keys = f.api_keys or {}
    local stored = f.api_keys[provider]
    local list
    if type(stored) == "string" and stored ~= "" then
      list = { { key = stored } }
    elseif type(stored) == "table" then
      list = stored
    else
      return false
    end
    for idx, entry in ipairs(list) do
      local key = type(entry) == "string" and entry or entry.key
      if type(key) == "string"
          and Base.keyFingerprint(Base.sanitizeKey(key)) == fp then
        -- Normalize the touched entry to table shape so fn can set fields
        if type(entry) == "string" then
          entry = { key = entry }
          list[idx] = entry
        end
        fn(list, idx)
        if #list == 0 then
          f.api_keys[provider] = nil
        else
          f.api_keys[provider] = list
        end
        self_ref.settings:saveSetting("features", f)
        self_ref.settings:flush()
        self_ref:updateConfigFromSettings()
        return true
      end
    end
    return false
  end

  local dialog
  local function rebuild()
    UIManager:close(dialog)
    ProviderPages.showApiKeyManager(self_ref, provider, display_name, key_optional, on_change)
    if on_change then on_change() end
  end

  local features = self.settings:readSetting("features") or {}
  local keys = Base.listApiKeys(provider, self.settings)
  local selected_fp = (features.api_key_selected or {})[provider]
  -- The entry getApiKey would actually use: selection match, else the first
  local active_idx = 1
  if selected_fp then
    for i, e in ipairs(keys) do
      if Base.keyFingerprint(e.key) == selected_fp then
        active_idx = i
        break
      end
    end
  end

  local buttons = {}
  for i, entry in ipairs(keys) do
    local fp = Base.keyFingerprint(entry.key)
    local shown = entry.alias and (entry.alias .. "  " .. maskApiKey(entry.key))
      or maskApiKey(entry.key)
    local source_label = entry.source == "gui" and _("added in app") or "apikeys.lua"
    table.insert(buttons, { {
      text = (i == active_idx and "● " or "○ ") .. shown .. "  (" .. source_label .. ")",
      align = "left",
      callback = function()
        local f = self_ref.settings:readSetting("features") or {}
        f.api_key_selected = f.api_key_selected or {}
        f.api_key_selected[provider] = fp
        self_ref.settings:saveSetting("features", f)
        self_ref.settings:flush()
        self_ref:updateConfigFromSettings()
        UIManager:show(Notification:new{
          text = T(_("%1 now uses %2"), display_name, entry.alias or maskApiKey(entry.key)),
          timeout = 2,
        })
        rebuild()
      end,
      hold_callback = function()
        if entry.source ~= "gui" then
          UIManager:show(InfoMessage:new{
            text = _("This key comes from apikeys.lua. Edit that file to change or remove it. A file entry can carry a name too: { key = \"...\", alias = \"paid\" }"),
          })
          return
        end
        local opts
        opts = ButtonDialog:new{
          title = shown,
          buttons = {
            { {
              text = _("Rename..."),
              callback = function()
                UIManager:close(opts)
                local InputDialog = require("ui/widget/inputdialog")
                local rename_dialog
                rename_dialog = InputDialog:new{
                  title = T(_("Name for %1"), maskApiKey(entry.key)),
                  input = entry.alias or "",
                  input_hint = _("e.g. personal, work, paid"),
                  buttons = { {
                    { text = _("Cancel"), id = "close",
                      callback = function() UIManager:close(rename_dialog) end },
                    { text = _("Save"), is_enter_default = true,
                      callback = function()
                        local alias = rename_dialog:getInputText()
                        alias = alias and alias:match("^%s*(.-)%s*$") or ""
                        mutateGuiEntry(fp, function(list, idx)
                          list[idx].alias = alias ~= "" and alias or nil
                        end)
                        UIManager:close(rename_dialog)
                        UIManager:close(dialog)
                        ProviderPages.showApiKeyManager(self_ref, provider, display_name, key_optional, on_change)
                        if on_change then on_change() end
                      end },
                  } },
                }
                UIManager:show(rename_dialog)
                rename_dialog:onShowKeyboard()
              end,
            } },
            { {
              text = _("Delete this key"),
              callback = function()
                UIManager:close(opts)
                UIManager:show(require("ui/widget/confirmbox"):new{
                  text = T(_("Delete key %1 for %2?"), shown, display_name),
                  ok_text = _("Delete"),
                  ok_callback = function()
                    mutateGuiEntry(fp, function(list, idx)
                      table.remove(list, idx)
                    end)
                    -- A selection pointing at the deleted key is stale: clear it
                    -- so resolution returns to the default order explicitly.
                    local f = self_ref.settings:readSetting("features") or {}
                    if f.api_key_selected and f.api_key_selected[provider] == fp then
                      f.api_key_selected[provider] = nil
                      self_ref.settings:saveSetting("features", f)
                      self_ref.settings:flush()
                    end
                    rebuild()
                  end,
                })
              end,
            } },
            { { text = _("Cancel"), callback = function() UIManager:close(opts) end } },
          },
        }
        UIManager:show(opts)
      end,
    } })
  end

  table.insert(buttons, { {
    text = _("Add API key..."),
    callback = function()
      UIManager:close(dialog)
      self_ref:showApiKeyDialog(provider, display_name, key_optional, function()
        ProviderPages.showApiKeyManager(self_ref, provider, display_name, key_optional, on_change)
        if on_change then on_change() end
      end, true)
    end,
  } })
  table.insert(buttons, { {
    text = _("Close"),
    callback = function() UIManager:close(dialog) end,
  } })

  dialog = ButtonDialog:new{
    title = T(_("%1 API keys (tap to use, hold to manage)"), display_name),
    title_align = "left",
    buttons = buttons,
  }
  UIManager:show(dialog)
end

return ProviderPages
