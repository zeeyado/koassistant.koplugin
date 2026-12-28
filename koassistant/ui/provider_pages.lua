-- The providers' and models' side of Settings (Model & Keys): the menus of the
-- providers and of one provider's models, the tiers, the API keys, and the windows
-- behind their rows. Item tables of KOReader's menu and dialogs over them.
--
-- Every function takes the plugin first. main.lua has a method of the same name
-- for each: that is how the settings' rows, the panels, the wizard and the
-- picture windows call them, and how the functions in here call each other.
-- What a menu shows and stores is asked of the plugin's own methods; reading a
-- provider's list, testing one and AskGPT:switchModel stay in main.lua.

local InfoMessage = require("ui/widget/infomessage")
local ModelLists = require("koassistant.request.model_lists")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local Notification = require("ui/widget/notification")
local SettingsSchema = require("koassistant.ui.settings_schema")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local ProviderPages = {}

-- Helper: Build provider selection sub-menu
-- @param simplified: if true, shows only provider list without management options (for quick settings)
function ProviderPages.buildProviderMenu(self, simplified, show_all, hub)
  -- hub = the unified provider/model navigation (maintainer 2026-08-14): each
  -- provider row drills into its model panel (buildModelMenu w/ override)
  -- instead of switching on tap — switching happens by PICKING A MODEL there.
  local self_ref = self
  local current = self:getCurrentProvider()
  local ModelLists = require("koassistant.request.model_lists")
  local builtin_providers = ModelLists.getAllProviders()
  local custom_providers = self:getCustomProviders()
  local items = {}

  -- In-place refresh hook for mutations triggered from this menu (add/edit/
  -- remove custom providers): nil-tmi (quick settings) degrades to no-op
  local function menuRefresher(touchmenu_instance)
    return function()
      self_ref:refreshTouchMenu(touchmenu_instance, function()
        return self_ref:buildProviderMenu(simplified, show_all, hub)
      end)
    end
  end

  -- Helper to create provider select callback
  local function createProviderCallback(prov_id, display_name)
    return function(touchmenu_instance)
      local features = self_ref.settings:readSetting("features") or {}
      local old_provider = features.provider

      -- Reset model to new provider's effective default when provider changes
      if old_provider ~= prov_id then
        features.model = self_ref:getEffectiveDefaultModel(prov_id)
        -- Baked, not chosen -> the new provider's model is refreshable again.
        if features.model_explicit then features.model_explicit[prov_id] = nil end
      end

      features.provider = prov_id
      self_ref.settings:saveSetting("features", features)
      self_ref.settings:flush()
      self_ref:updateConfigFromSettings()
      -- Show toast confirmation
      UIManager:show(Notification:new{
        text = T(_("Provider: %1"), display_name),
        timeout = 1.5,
      })
      -- Selecting an unconfigured provider offers its setup right here instead
      -- of failing politely at send time (device 2026-08-13). The selection
      -- STANDS either way — Cancel just leaves the key for later. Checked at
      -- tap time (not the build-time no_key marker) so a key added since the
      -- menu was built doesn't re-prompt. Codex has no key — its connect
      -- dialog is the equivalent. menuRefresher(nil) in the QS popup path is
      -- the documented safe no-op (QS rebuilds per open).
      if not self_ref:isProviderConfigured(prov_id) then
        if prov_id == "openai_codex" then
          require("koassistant.api.openai_codex_oauth").showManageDialog(self_ref)
        else
          self_ref:showApiKeyDialog(prov_id, display_name, false,
            menuRefresher(touchmenu_instance))
        end
      else
        self_ref:readStatedFacts(prov_id, features.model, { quiet = true })
      end
    end
  end

  -- Build unified list of all providers for sorting
  local all_providers = {}

  -- Add built-in providers
  for _i, provider in ipairs(builtin_providers) do
    table.insert(all_providers, {
      id = provider,
      display_name = self:getProviderDisplayName(provider),
      is_custom = false,
    })
  end

  -- Add custom providers
  for _i, cp in ipairs(custom_providers) do
    table.insert(all_providers, {
      id = cp.id,
      display_name = cp.name,
      is_custom = true,
      config = cp,
    })
  end

  -- Sort alphabetically by display name (case-insensitive)
  table.sort(all_providers, function(a, b)
    return a.display_name:lower() < b.display_name:lower()
  end)

  -- Key-filtering (controls parity; extended from quick-settings to FULL settings
  -- mode 2026-08-12): once any real API key exists, show only configured providers
  -- (+ the current selection, marked) with a "Show all" escape hatch. Display-only —
  -- stored selections are never touched.
  local hidden_count = 0
  do
    local has_real_key = self:hasAnyRealApiKey()
    for _i, prov in ipairs(all_providers) do
      -- unconfigured drives the select-time key-dialog offer (and its QS
      -- opens_dialog routing below) on EVERY install state; no_key stays the
      -- display/filter marker, meaningful only once some real key exists
      prov.unconfigured = not self:isProviderConfigured(prov.id, prov.config)
      if has_real_key and prov.unconfigured then
        prov.no_key = true
      end
    end
    if has_real_key and not show_all then
      local kept = {}
      for _i, prov in ipairs(all_providers) do
        if not prov.no_key or prov.id == current then
          table.insert(kept, prov)
        else
          hidden_count = hidden_count + 1
        end
      end
      all_providers = kept
    end
  end

  -- Community-set legend up top (only when a marked row can appear below it).
  -- Full settings mode only (maintainer 2026-08-14): the QS popup keeps the *
  -- markers but not the legend row — the main menu is where the set is explained.
  local has_community = false
  if not simplified then
    for _i, prov in ipairs(all_providers) do
      if not prov.is_custom and ModelLists.isCommunity(prov.id) then
        has_community = true
        break
      end
    end
  end
  if has_community then
    -- Tappable legend (maintainer 2026-08-14: the * was explained nowhere
    -- in-plugin) — the disabled see-README row became a real explainer.
    table.insert(items, {
      text = _("* = community set (tap for info)"),
      keep_menu_open = true,
      callback = function()
        UIManager:show(InfoMessage:new{
          text = _("Providers marked * are the community set: wired up from documentation and community reports, not maintainer-tested end to end. Their model lists are seed lists: use \"Fetch models from provider…\" inside the provider for the live list, and \"Test provider…\" to verify your key and connection.\n\nUnmarked providers are the curated set."),
        })
      end,
    })
  end

  -- Create menu items from sorted list
  for _i, prov in ipairs(all_providers) do
    local prov_copy = prov  -- Capture for closure
    local text = prov.is_custom and ("★ " .. prov.display_name) or prov.display_name
    -- Community-set marker (REVISION 2 M3): docs-based, not maintainer-tested
    if not prov.is_custom and ModelLists.isCommunity(prov.id) then
      text = text .. " *"
    end
    if prov.no_key then
      text = T(_("%1 (no key)"), text)
    end
    local item = {
      text = text,
      checked_func = function() return self_ref:getCurrentProvider() == prov_copy.id end,
      radio = true,
    }
    if hub then
      -- Round 3 (maintainer 2026-08-14): provider rows are PLAIN submenus —
      -- entering a panel never switches anything (the panel hosts settings:
      -- key, tiers, fetch/test, later capabilities). The models inside are
      -- the radio rows; picking one switches provider+model together and is
      -- the ONLY switch path. The checkmark (checked_func, re-evaluated per
      -- repaint) just marks the active provider. sub_item_table_func stays
      -- side-effect-free, so KOReader's menu-search indexing (which evaluates
      -- every sub_item_table_func) is safe here.
      item.radio = nil
      item.sub_item_table_func = function()
        return self_ref:buildModelMenu(false, prov_copy.id)
      end
    else
      item.callback = createProviderCallback(prov_copy.id, prov_copy.display_name)
      item.keep_menu_open = true
      -- QS path (device 2026-08-13): selecting an unconfigured provider opens
      -- the key dialog, and the QS popup's reopen-after-select buried it —
      -- opens_dialog is the popup's own close-first-don't-reopen contract for
      -- exactly this. Build-time state is fine here: the QS popup rebuilds on
      -- every open. TouchMenu ignores the field.
      item.opens_dialog = prov_copy.unconfigured or nil
    end

    -- Add hold callback for custom providers
    if prov.is_custom then
      item.hold_callback = function(touchmenu_instance)
        self_ref:showCustomProviderOptions(prov_copy.config, menuRefresher(touchmenu_instance))
      end
    end

    table.insert(items, item)
  end

  -- "Show all" escape hatch so the filtered list never hides the existence of
  -- more providers (keys are added in the API Keys & Auth row)
  if hidden_count > 0 then
    table.insert(items, {
      text = T(_("Show all providers (%1 more)…"), hidden_count),
      replace_items = function() return self_ref:buildProviderMenu(true, true) end,
      -- TouchMenu path (full settings mode): swap this submenu's list in place.
      -- The QS popup checks replace_items before callback, so it never gets here.
      callback = function(touchmenu_instance)
        self_ref:refreshTouchMenu(touchmenu_instance, function()
          return self_ref:buildProviderMenu(simplified, true, hub)
        end)
      end,
      keep_menu_open = true,
    })
  end

  -- Add management options (only in full mode, not quick settings)
  if not simplified then
    -- Split line on the row above instead of a padded dash row
    -- (maintainer 2026-08-14; covers both the Show-all and all-shown cases)
    if #items > 0 then items[#items].separator = true end

    -- Add local provider preset option
    table.insert(items, {
      text = _("Quick setup: Local provider..."),
      callback = function(touchmenu_instance)
        self_ref:showLocalProviderPresets(menuRefresher(touchmenu_instance))
      end,
      keep_menu_open = true, -- dialog stacks on top; menu refreshes in place on save
    })

    -- Add custom provider option
    table.insert(items, {
      text = _("Add custom provider..."),
      callback = function(touchmenu_instance)
        self_ref:showAddCustomProviderDialog(nil, menuRefresher(touchmenu_instance))
      end,
      keep_menu_open = true, -- dialog stacks on top; menu refreshes in place on save
    })

    -- Manage custom providers (only if there are any)
    if #custom_providers > 0 then
      table.insert(items, {
        text = T(_("Manage custom providers (%1)..."), #custom_providers),
        callback = function(touchmenu_instance)
          self_ref:showManageCustomProvidersMenu(menuRefresher(touchmenu_instance))
        end,
        keep_menu_open = true,
      })
    end
  end

  return items
end

-- The unified provider/model hub (maintainer 2026-08-14): ONE settings row —
-- providers listed (key-filtered, active radio-marked), each drilling into its
-- model panel where a model pick switches provider+model in one tap. The
-- legacy two-row shape survives only in the quick-settings popups.
function ProviderPages.buildProviderModelHub(self)
  return self:buildProviderMenu(false, false, true)
end

-- Helper: Show options for a custom provider (on hold)
-- @param on_change function: optional, called after any mutation (edit/toggle/
--        remove) so the menu behind can refresh its rows in place
function ProviderPages.showCustomProviderOptions(self, provider, on_change)
  local self_ref = self
  local ButtonDialog = require("ui/widget/buttondialog")
  local ConfirmBox = require("ui/widget/confirmbox")

  -- Text for API key toggle
  local api_key_text
  if provider.api_key_required ~= false then
    api_key_text = _("API key: Required [tap to toggle]")
  else
    api_key_text = _("API key: Not required [tap to toggle]")
  end

  local buttons = {
    {{
      text = _("Edit provider..."),
      callback = function()
        UIManager:close(self_ref._provider_options_dialog)
        self_ref:showEditCustomProviderDialog(provider, on_change)
      end,
    }},
    {{
      text = _("Fetch models from provider..."),
      callback = function()
        UIManager:close(self_ref._provider_options_dialog)
        self_ref:startFetchModels(provider.id)
      end,
    }},
    {{
      text = _("Test this provider..."),
      callback = function()
        UIManager:close(self_ref._provider_options_dialog)
        self_ref:testProvider(provider.id)
      end,
    }},
    {{
      text = api_key_text,
      callback = function()
        UIManager:close(self_ref._provider_options_dialog)
        local new_required = provider.api_key_required == false
        self_ref:updateCustomProvider(provider.id, {
          api_key_required = new_required,
        })
        local status = new_required and _("required") or _("not required")
        UIManager:show(Notification:new{
          text = T(_("API key: %1"), status),
          timeout = 1.5,
        })
        if on_change then on_change() end
      end,
    }},
    {{
      text = _("Remove provider"),
      callback = function()
        UIManager:close(self_ref._provider_options_dialog)
        UIManager:show(ConfirmBox:new{
          text = T(_("Remove custom provider '%1'?\n\nThis will also remove any custom models and API key for this provider."), provider.name),
          ok_callback = function()
            self_ref:removeCustomProvider(provider.id)
            UIManager:show(Notification:new{
              text = T(_("Removed: %1"), provider.name),
              timeout = 1.5,
            })
            if on_change then on_change() end
          end,
        })
      end,
    }},
    {{
      text = _("Cancel"),
      callback = function()
        UIManager:close(self_ref._provider_options_dialog)
      end,
    }},
  }

  self._provider_options_dialog = ButtonDialog:new{
    title = provider.name,
    buttons = buttons,
  }
  UIManager:show(self._provider_options_dialog)
end

-- Local provider presets for quick setup
-- All use OpenAI-compatible API format, no API key needed
local LOCAL_PROVIDER_PRESETS = {
  { name = "LM Studio",     port = 1234, desc = _("Popular GUI, drag-and-drop models") },
  { name = "llama.cpp",     port = 8080, desc = _("Fast CLI server (llama-server)") },
  { name = "Jan",           port = 1337, desc = _("Desktop app, easy setup") },
  { name = "vLLM",          port = 8000, desc = _("Production-grade serving") },
  { name = "KoboldCpp",     port = 5001, desc = _("Optimized for creative writing") },
  { name = "LocalAI",       port = 8080, desc = _("Drop-in OpenAI replacement") },
}

-- Helper: Show local provider preset selection
function ProviderPages.showLocalProviderPresets(self, on_change)
  local self_ref = self
  local ButtonDialog = require("ui/widget/buttondialog")

  local buttons = {}
  for _idx, preset in ipairs(LOCAL_PROVIDER_PRESETS) do
    table.insert(buttons, {{
      text = T("%1  (%2)", preset.name, T(_("port %1"), preset.port)),
      callback = function()
        UIManager:close(self_ref._local_presets_dialog)
        self_ref:showAddCustomProviderDialog({
          name = preset.name,
          base_url = string.format("http://localhost:%d/v1/chat/completions", preset.port),
          api_key_required = false,
        }, on_change)
      end,
    }})
  end
  table.insert(buttons, {{
    text = _("Cancel"),
    callback = function()
      UIManager:close(self_ref._local_presets_dialog)
    end,
  }})

  self._local_presets_dialog = ButtonDialog:new{
    title = _("Select local provider"),
    info_text = _("Pre-fills name and URL. Change 'localhost' to your server's IP if needed."),
    buttons = buttons,
  }
  UIManager:show(self._local_presets_dialog)
end

-- (The 2026-08-04 hosted provider presets were RETIRED the same day: those hosts
-- are now community-set BUILT-INS — model_management_strategy.md "End-state
-- REVISION 2" M1. Custom providers remain for personal endpoints only.)

-- Helper: Show dialog to add a new custom provider
-- @param preset table: Optional pre-fill values {name, base_url, api_key_required}
-- @param on_change function: optional, called after a successful add with the
--        new provider's id
-- @param on_cancel function: optional, called when the dialog is cancelled
function ProviderPages.showAddCustomProviderDialog(self, preset, on_change, on_cancel)
  local self_ref = self

  local dialog
  dialog = MultiInputDialog:new{
    title = preset and T(_("Add: %1"), preset.name) or _("Add Custom Provider"),
    fields = {
      {
        text = preset and preset.name or "",
        hint = _("Provider name (e.g., LM Studio)"),
      },
      {
        text = preset and preset.base_url or "",
        hint = _("Base URL (e.g., http://localhost:1234/v1/chat/completions)"),
      },
      {
        text = "",
        hint = _("Default model name (optional)"),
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

-- Helper: Show dialog to edit a custom provider
-- @param on_change function: optional, called after a successful save
function ProviderPages.showEditCustomProviderDialog(self, provider, on_change)
  local self_ref = self

  local dialog
  dialog = MultiInputDialog:new{
    title = T(_("Edit: %1"), provider.name),
    fields = {
      {
        text = provider.name or "",
        hint = _("Provider name"),
      },
      {
        text = provider.base_url or "",
        hint = _("Base URL"),
      },
      {
        text = provider.default_model or "",
        hint = _("Default model name (optional)"),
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
                text = _("Base URL is required"),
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

-- Helper: Show menu to manage custom providers
-- @param on_change function: optional, called after any mutation
function ProviderPages.showManageCustomProvidersMenu(self, on_change)
  local self_ref = self
  local custom_providers = self:getCustomProviders()

  if #custom_providers == 0 then
    UIManager:show(Notification:new{
      text = _("No custom providers to manage"),
      timeout = 1.5,
    })
    return
  end

  local ButtonDialog = require("ui/widget/buttondialog")
  local ConfirmBox = require("ui/widget/confirmbox")
  local buttons = {}

  -- Add each custom provider as an option
  for _idx, cp in ipairs(custom_providers) do
    local cp_copy = cp
    table.insert(buttons, {{
      text = T(_("Edit: %1"), cp_copy.name),
      callback = function()
        UIManager:close(self_ref._manage_providers_dialog)
        self_ref:showEditCustomProviderDialog(cp_copy, on_change)
      end,
    }})
  end

  -- Add remove all option
  table.insert(buttons, {{
    text = "────────────────────",
    enabled = false,
  }})

  table.insert(buttons, {{
    text = T(_("Remove all (%1)"), #custom_providers),
    callback = function()
      UIManager:close(self_ref._manage_providers_dialog)
      UIManager:show(ConfirmBox:new{
        text = T(_("Remove all %1 custom provider(s)?\n\nThis will also remove their custom models and API keys."), #custom_providers),
        ok_callback = function()
          local features = self_ref.settings:readSetting("features") or {}

          -- Reset provider if current is custom
          if self_ref:isCustomProvider(features.provider) then
            features.provider = "anthropic"
            features.model = nil
          end

          -- Clear all custom provider data
          local old_providers = features.custom_providers or {}
          for _idx, cp in ipairs(old_providers) do
            -- Remove custom models for this provider
            if features.custom_models and features.custom_models[cp.id] then
              features.custom_models[cp.id] = nil
            end
            -- Its image model, and the image Provider when it was this one (B845)
            features["image_gen_model_" .. cp.id] = nil
            features["image_gen_change_model_" .. cp.id] = nil
            if features.image_gen_provider == cp.id then features.image_gen_provider = "auto" end
            -- and the prompt writer's own model when it was one of this provider's (B850)
            if type(features.image_gen_writer_pick) == "table" and features.image_gen_writer_pick.provider == cp.id then
              features.image_gen_writer_pick = false
              if features.image_gen_writer_model == "pick" then features.image_gen_writer_model = "chat" end
            end
            -- and Select from Page's (B1100)
            if type(features.picture_model) == "table" and features.picture_model.provider == cp.id then
              features.picture_model = false
            end
            -- Remove API key
            if features.api_keys and features.api_keys[cp.id] then
              features.api_keys[cp.id] = nil
            end
          end

          features.custom_providers = {}
          self_ref.settings:saveSetting("features", features)
          self_ref.settings:flush()
          self_ref:updateConfigFromSettings()

          UIManager:show(Notification:new{
            text = _("All custom providers removed"),
            timeout = 1.5,
          })
          if on_change then on_change() end
        end,
      })
    end,
  }})

  table.insert(buttons, {{
    text = _("Close"),
    callback = function()
      UIManager:close(self_ref._manage_providers_dialog)
    end,
  }})

  self._manage_providers_dialog = ButtonDialog:new{
    title = _("Manage Custom Providers"),
    buttons = buttons,
  }
  UIManager:show(self._manage_providers_dialog)
end

-- Helper: Build model selection sub-menu for current provider
-- @param simplified: if true, shows only model list without management options (for quick settings)
function ProviderPages.buildModelMenu(self, simplified, provider_override)
  local self_ref = self
  -- provider_override = a specific provider's panel inside the provider/model
  -- HUB (any provider, not just the active one); nil = the active provider
  -- (legacy Model menu shape, still used by the quick-settings popups).
  local provider = provider_override or self:getCurrentProvider()
  local is_custom_provider = self:isCustomProvider(provider)
  local custom_provider_config = is_custom_provider and self:getCustomProvider(provider) or nil

  -- Get models: built-in providers have model lists, custom providers only have custom models
  local models = {}
  local ollama_installed = nil  -- set = installed names on the active server (nil = never fetched)
  if provider == "ollama" then
    -- Live list: a local server can only run PULLED models, so the menu renders
    -- the cached /api/tags list — never the curated seed array (that stays
    -- internal for defaults/tiers). NO fetching here: menu-search indexes
    -- sub_item_table_funcs, so the cache refreshes only behind explicit actions
    -- (the refresh row, server switches).
    models = self:getOllamaCachedModels() or {}
    if #models > 0 then
      ollama_installed = {}
      for _idx, m in ipairs(models) do ollama_installed[m] = true end
    end
  elseif not is_custom_provider then
    models = ModelLists[provider] or {}
  end

  -- Get defaults
  local Defaults = require("koassistant.api.defaults")
  local provider_defaults = Defaults.ProviderDefaults[provider]
  local system_default = nil
  if is_custom_provider and custom_provider_config then
    system_default = custom_provider_config.default_model
  elseif provider_defaults then
    system_default = provider_defaults.model
  end

  local user_default = self:getUserDefaultModel(provider)
  local effective_default = user_default or system_default or ""
  local custom_models = self:getCustomModels(provider)
  local items = {}

  -- Get display name for provider (used in messages)
  local provider_display_name
  if is_custom_provider and custom_provider_config then
    provider_display_name = custom_provider_config.name
  else
    provider_display_name = provider:gsub("^%l", string.upper)
  end

  -- In-place refresh hook for mutations triggered from this menu (add/remove
  -- custom models, default changes — the "(default)" suffixes live in row text)
  local function menuRefresher(touchmenu_instance)
    return function()
      self_ref:refreshTouchMenu(touchmenu_instance, function()
        return self_ref:buildModelMenu(simplified, provider_override)
      end)
    end
  end

  -- Helper to create hold callback for model items
  local function createHoldCallback(model, is_custom)
    return function(touchmenu_instance)
      local refresh = menuRefresher(touchmenu_instance)
      local ButtonDialog = require("ui/widget/buttondialog")
      local current_user_default = self_ref:getUserDefaultModel(provider)
      local buttons = {}

      -- Favorites (B345): the model spots of every long-press menu fill from them
      local RunOptions = require("koassistant.request.run_options")
      local is_fav = RunOptions.isFavorite(self_ref.settings:readSetting("features") or {}, provider, model)
      table.insert(buttons, {{
        text = is_fav and _("Remove from favorites")
          or (RunOptions.FAVORITE_MARK .. _("Add to favorites")),
        callback = function()
          UIManager:close(self_ref._model_hold_dialog)
          RunOptions.toggleFavorite(self_ref, provider, model)
          refresh()
        end,
      }})

      -- Option to set as default (if not already user default)
      if model ~= current_user_default then
        table.insert(buttons, {{
          text = T(_("Set as default for %1"), provider_display_name),
          callback = function()
            UIManager:close(self_ref._model_hold_dialog)
            self_ref:setUserDefaultModel(provider, model)
            UIManager:show(Notification:new{
              text = T(_("Default for %1: %2"), provider_display_name, model),
              timeout = 1.5,
            })
            refresh()
          end,
        }})
      end

      -- Option to clear custom default (if this is the user default)
      if current_user_default and model == current_user_default then
        table.insert(buttons, {{
          text = _("Clear custom default"),
          callback = function()
            UIManager:close(self_ref._model_hold_dialog)
            self_ref:clearUserDefaultModel(provider)
            UIManager:show(Notification:new{
              text = T(_("Cleared custom default for %1"), provider_display_name),
              timeout = 1.5,
            })
            refresh()
          end,
        }})
      end

      -- Option to remove custom model
      if is_custom then
        table.insert(buttons, {{
          text = _("Remove custom model"),
          callback = function()
            UIManager:close(self_ref._model_hold_dialog)
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{
              text = T(_("Remove custom model '%1'?"), model),
              ok_callback = function()
                self_ref:removeCustomModel(provider, model)
                UIManager:show(Notification:new{
                  text = T(_("Removed: %1"), model),
                  timeout = 1.5,
                })
                refresh()
              end,
            })
          end,
        }})
      end

      -- Cancel button
      table.insert(buttons, {{
        text = _("Cancel"),
        callback = function()
          UIManager:close(self_ref._model_hold_dialog)
        end,
      }})

      if #buttons > 1 then  -- More than just cancel
        self_ref._model_hold_dialog = ButtonDialog:new{
          buttons = buttons,
        }
        UIManager:show(self_ref._model_hold_dialog)
      end
    end
  end

  -- Reverse tier map for this provider: show at a glance which models the tier
  -- ladder points at ("· fast/ultrafast"). B362: this provider's tiers with the
  -- reader's own picks (Model tiers…, custom_models.lua) included, as the action
  -- editor shows them (a global tier pin is not marked here)
  local model_tiers = {}
  for _tidx, tier_name in ipairs({ "frontier", "flagship", "standard", "fast", "ultrafast" }) do
    local tier_model = ModelLists.getModelForTier(provider, tier_name, false)
    if tier_model then
      model_tiers[tier_model] = model_tiers[tier_model] or {}
      table.insert(model_tiers[tier_model], tier_name)
    end
  end

  -- Helper to build display name with default indicators
  local fav_features = self.settings:readSetting("features") or {}
  local function buildDisplayName(model, is_custom)
    local display_name = model
    if is_custom then
      display_name = "★ " .. display_name
    end
    display_name = require("koassistant.request.run_options").favoriteMark(fav_features, provider, model)
      .. display_name
    if model_tiers[model] then
      display_name = display_name .. " · " .. table.concat(model_tiers[model], "/")
    end

    -- Ollama: mark rows the active server does not have (custom adds and a
    -- selected model that vanished from /api/tags). Only when a live list
    -- exists — before the first fetch we know nothing.
    if ollama_installed and not ollama_installed[model] then
      display_name = display_name .. " " .. _("(not installed)")
    end

    -- Add default indicators
    local is_system_default = (model == system_default)
    local is_user_default = (model == user_default)

    if is_user_default and user_default == system_default then
      -- User explicitly set system default as their default - just show "(default)"
      display_name = display_name .. " " .. _("(default)")
    elseif is_user_default then
      -- User has a custom default different from system default
      display_name = display_name .. " " .. _("(your default)")
    elseif is_system_default and not user_default then
      -- No user default set, show system default
      display_name = display_name .. " " .. _("(default)")
    elseif is_system_default and user_default then
      -- User has a different default, mark system default
      display_name = display_name .. " " .. _("(system default)")
    end

    return display_name
  end

  -- Add helper text at the top (only in full mode)
  if not simplified then
    table.insert(items, {
      text = _("Hold to manage. ★ = custom, ♥ = favorite"),
      enabled = false,
    })
  end

  -- Build unified list of all models (custom first, then built-in)
  local all_models = {}
  local listed = {}

  -- The model typed in with a server of the reader's own is the one in use from
  -- then on: without a row there was no way back to it after another was picked
  if is_custom_provider and type(system_default) == "string" and system_default ~= "" then
    local added = false
    for _idx, model in ipairs(custom_models) do added = added or model == system_default end
    if not added then
      table.insert(all_models, { name = system_default, is_custom = false })
      listed[system_default] = true
    end
  end

  -- Add custom models at the top (user-defined, most likely to be used)
  for _idx, model in ipairs(custom_models) do
    table.insert(all_models, {
      name = model,
      is_custom = true,
    })
    listed[model] = true
  end

  -- Add built-in models (preserves order from model lists file). Skip names
  -- already present as custom rows — with Ollama's live list a fetched-and-added
  -- model would otherwise render twice.
  for i = 1, #models do
    if not listed[models[i]] then
      table.insert(all_models, {
        name = models[i],
        is_custom = false,
      })
      listed[models[i]] = true
    end
  end

  if provider == "ollama" then
    -- Keep the SELECTED model visible even when the server no longer lists it
    -- (deleted there, or the list came from another server) — it renders with
    -- the "(not installed)" marker instead of silently vanishing.
    if self:getCurrentProvider() == "ollama" then
      local f = self.settings:readSetting("features") or {}
      local selected = f.model
      if type(selected) == "string" and selected ~= "" and not listed[selected] then
        table.insert(all_models, { name = selected, is_custom = false })
        listed[selected] = true
      end
    end
    if #all_models == 0 then
      table.insert(items, {
        text = _("No installed models listed yet"),
        enabled = false,
      })
      if not simplified then
        -- The refresh row only exists in the full menu; the QS popup points home
        table.insert(items, {
          text = _("Tap 'Refresh installed models' below with the server running."),
          enabled = false,
        })
      end
    end
  end

  -- Create menu items from model list
  for _idx, model_info in ipairs(all_models) do
    local model_copy = model_info.name  -- Capture for closure
    local is_custom = model_info.is_custom

    table.insert(items, {
      text = buildDisplayName(model_copy, is_custom),
      checked_func = function()
        -- Hub panels exist for NON-active providers too: a coincidental
        -- same-named f.model must not render checked there.
        if self_ref:getCurrentProvider() ~= provider then return false end
        local f = self_ref.settings:readSetting("features") or {}
        local selected = f.model or effective_default
        return selected == model_copy
      end,
      radio = true,
      callback = function()
        self_ref:switchModel(provider, model_copy, provider_display_name)
      end,
      hold_callback = createHoldCallback(model_copy, is_custom),
      keep_menu_open = true,
      menu_item_id = "koassistant_model:" .. model_copy,
    })
  end

  -- Open on the page holding the model in effect (TouchMenu jumps to the row
  -- whose menu_item_id this returns): OpenRouter, OpenCode Go and a live
  -- Ollama list run to several pages. A non-active provider's panel opens on
  -- its default, the row a tap there most likely wants.
  items.open_on_menu_item_id_func = function()
    local target = effective_default
    if self_ref:getCurrentProvider() == provider then
      local f = self_ref.settings:readSetting("features") or {}
      target = f.model or effective_default
    end
    return "koassistant_model:" .. tostring(target)
  end

  -- Add management options (only in full mode)
  if not simplified then
    -- Split line on the last model row instead of a padded dash row
    if #items > 0 then items[#items].separator = true end

    -- Ollama: server picker in the API-key row's place (keyless provider; the
    -- server address is its equivalent of "where do requests go")
    if provider == "ollama" then
      table.insert(items, {
        text_func = function()
          local root = self_ref:ollamaRootUrl()
          local label = root:gsub("^https?://", "")
          for _idx, ep in ipairs(self_ref:getOllamaEndpoints().list) do
            if ep.url == root and type(ep.name) == "string" and ep.name ~= "" then
              label = ep.name
              break
            end
          end
          return T(_("Server: %1"), label)
        end,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
          self_ref:showOllamaServerManager(menuRefresher(touchmenu_instance))
        end,
      })
      -- Ollama sizes its context window PER REQUEST and truncates anything
      -- longer without a word, so the plugin sends a fitted num_ctx. The cap
      -- is the VRAM dial for that (and the way out for a tuned local setup).
      table.insert(items, {
        text_func = function()
          return T(_("Context window: %1"), self_ref:ollamaContextLabel())
        end,
        help_text = _("Ollama gives each request a context window and quietly cuts anything longer. By default your server decides how big it is; KOAssistant can instead fit one to each request, up to a limit you set here."),
        keep_menu_open = true,
        sub_item_table_func = function() return self_ref:buildOllamaContextMenu() end,
      })
    end

    -- Per-provider auth, right where you're looking at the provider (round 3;
    -- the top-level API Keys overview stays as the cross-provider view)
    if provider == "openai_codex" then
      table.insert(items, {
        text = _("Connect / manage subscription..."),
        keep_menu_open = true,
        callback = function()
          require("koassistant.api.openai_codex_oauth").showManageDialog(self_ref)
        end,
      })
    elseif provider ~= "ollama"
        and not (is_custom_provider and custom_provider_config
                 and custom_provider_config.api_key_required == false) then
      table.insert(items, {
        text_func = function()
          local n = #require("koassistant.api.base").listApiKeys(provider, self_ref.settings)
          if n > 1 then
            return T(_("API keys (%1)..."), n)
          end
          return _("API key...")
        end,
        keep_menu_open = true, -- dialog stacks on top
        callback = function(touchmenu_instance)
          if #require("koassistant.api.base").listApiKeys(provider, self_ref.settings) > 0 then
            self_ref:showApiKeyManager(provider, provider_display_name, false,
              menuRefresher(touchmenu_instance))
          else
            self_ref:showApiKeyDialog(provider, provider_display_name, false,
              menuRefresher(touchmenu_instance))
          end
        end,
      })
    end

    -- Custom providers: endpoint/name/etc. editor (also on hold at hub level)
    if is_custom_provider and custom_provider_config then
      table.insert(items, {
        text = _("Edit provider..."),
        keep_menu_open = true,
        callback = function(touchmenu_instance)
          self_ref:showCustomProviderOptions(custom_provider_config,
            menuRefresher(touchmenu_instance))
        end,
      })
    end

    -- Provider-specific settings (regional endpoints, Z.AI search engine),
    -- MIRRORED from the Provider Settings page — same features
    -- keys, two doors to one setting (maintainer 2026-08-14; option lists must
    -- stay in sync with the schema rows, cross-noted there). Row labels
    -- refresh via text_func; sub_item_table_func stays side-effect-free
    -- (menu-search evaluates it while indexing).
    local provider_radio_rows = {
      zai = {
        { key = "zai_region", tpl = _("Region: %1"), default = "international",
          options = {
            { value = "international", text = _("International (api.z.ai)") },
            { value = "china", text = _("China (open.bigmodel.cn)") },
          } },
        { key = "zai_search_engine", tpl = _("Search engine: %1"), default = "search_pro_jina",
          options = {
            { value = "search_pro_jina", text = _("Jina (international, default)") },
            { value = "search_pro_bing", text = _("Bing (international)") },
            { value = "search_pro_quark", text = _("Quark (Chinese web)") },
            { value = "search_pro_sogou", text = _("Sogou (Chinese web)") },
            { value = "search_pro", text = _("Pro (Chinese web)") },
            { value = "search_std", text = _("Basic (Chinese web)") },
          } },
      },
      gemini = {
        { key = "gemini_safety", tpl = _("Content filter: %1"), default = "relaxed",
          options = {
            { value = "relaxed", text = _("Least strict (default)") },
            { value = "google", text = _("Provider default") },
          } },
      },
      qwen = {
        { key = "qwen_region", tpl = _("Region: %1"), default = "international",
          options = {
            { value = "international", text = _("International (Singapore)") },
            { value = "china", text = _("China (Beijing)") },
            { value = "us", text = _("US (Virginia)") },
          } },
      },
      bedrock = {
        { key = "bedrock_region", tpl = _("Region: %1"), default = "us-east-1",
          options = {
            { value = "us-east-1", text = _("US East (N. Virginia)") },
            { value = "us-east-2", text = _("US East (Ohio)") },
            { value = "us-west-2", text = _("US West (Oregon)") },
            { value = "ca-central-1", text = _("Canada (Central)") },
            { value = "eu-central-1", text = _("Europe (Frankfurt)") },
            { value = "eu-west-1", text = _("Europe (Ireland)") },
            { value = "eu-west-2", text = _("Europe (London)") },
            { value = "eu-west-3", text = _("Europe (Paris)") },
            { value = "eu-north-1", text = _("Europe (Stockholm)") },
            { value = "ap-south-1", text = _("Asia Pacific (Mumbai)") },
            { value = "ap-southeast-1", text = _("Asia Pacific (Singapore)") },
            { value = "ap-southeast-2", text = _("Asia Pacific (Sydney)") },
            { value = "ap-northeast-1", text = _("Asia Pacific (Tokyo)") },
            { value = "sa-east-1", text = _("South America (São Paulo)") },
          } },
      },
      kimi = {
        { key = "kimi_region", tpl = _("Region: %1"), default = "international",
          options = {
            { value = "international", text = _("International (api.moonshot.ai)") },
            { value = "china", text = _("China (api.moonshot.cn)") },
          } },
      },
    }
    for _idx, spec in ipairs(provider_radio_rows[provider] or {}) do
      local spec_copy = spec
      table.insert(items, {
        text_func = function()
          local f = self_ref.settings:readSetting("features") or {}
          local current = f[spec_copy.key] or spec_copy.default
          local label = current
          for _i, opt in ipairs(spec_copy.options) do
            if opt.value == current then label = opt.text break end
          end
          return T(spec_copy.tpl, label)
        end,
        sub_item_table_func = function()
          local sub = {}
          for _i, opt in ipairs(spec_copy.options) do
            local opt_copy = opt
            table.insert(sub, {
              text = opt_copy.text,
              radio = true,
              checked_func = function()
                local f = self_ref.settings:readSetting("features") or {}
                return (f[spec_copy.key] or spec_copy.default) == opt_copy.value
              end,
              callback = function()
                local f = self_ref.settings:readSetting("features") or {}
                f[spec_copy.key] = opt_copy.value
                self_ref.settings:saveSetting("features", f)
                self_ref.settings:flush()
                self_ref:updateConfigFromSettings()
              end,
              keep_menu_open = true,
            })
          end
          return sub
        end,
      })
    end

    -- Add custom model input option (now saves to list)
    table.insert(items, {
      text = _("Add custom model..."),
      keep_menu_open = true, -- dialog stacks on top; menu refreshes in place on add
      callback = function(touchmenu_instance)
        local refresh = menuRefresher(touchmenu_instance)
        do
          local InputDialog = require("ui/widget/inputdialog")
          local input_dialog
          input_dialog = InputDialog:new{
            title = _("Add Custom Model"),
            input = "",
            input_hint = _("e.g., claude-3-opus-20240229"),
            description = _("Enter the exact model identifier. It will be saved and selected."),
            buttons = {
              {
                {
                  text = _("Cancel"),
                  id = "close",
                  callback = function()
                    UIManager:close(input_dialog)
                  end,
                },
                {
                  text = _("Add"),
                  is_enter_default = true,
                  callback = function()
                    -- D6: trimmed, a trailing space from an e-reader keyboard made the id fail
                    local new_model = (input_dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                    if new_model ~= "" then
                      local success, err = self_ref:saveCustomModel(provider, new_model)
                      if success then
                        -- The hub opens every provider's panel, so the pick goes
                        -- through switchModel: the provider moves with the model
                        -- (an inline write left the model under the active
                        -- provider, sweep 2026-11-06); it records the Ollama pick
                        -- and shows its own notice
                        -- (and reads what the provider's own list states about the
                        -- new model, readStatedFacts; Ollama's capabilities likewise)
                        self_ref:switchModel(provider, new_model, provider_display_name)
                        refresh()
                      else
                        UIManager:show(Notification:new{
                          text = err or _("Failed to add model"),
                          timeout = 2,
                        })
                      end
                    end
                    UIManager:close(input_dialog)
                  end,
                },
              },
            },
          }
          UIManager:show(input_dialog)
          input_dialog:onShowKeyboard()
        end
      end,
    })

    -- Add manage custom models option (only if there are custom models)
    if #custom_models > 0 then
      table.insert(items, {
        text = T(_("Manage custom models (%1)..."), #custom_models),
        keep_menu_open = true, -- dialog stacks on top; menu refreshes in place
        callback = function(touchmenu_instance)
          self_ref:showManageCustomModelsMenu(provider, menuRefresher(touchmenu_instance))
        end,
      })
    end

    -- Universal provider tooling (REVISION 2 M2): live model-list fetch and the
    -- micro probe for ANY provider with a fetchable endpoint, built-in or custom.
    -- Ollama: the fetch is a cache REFRESH, not an add-picker — the live list IS
    -- the menu, so there is nothing to hand-pick into it.
    if provider == "ollama" then
      table.insert(items, {
        text = _("Refresh installed models"),
        keep_menu_open = true,
        callback = function(touchmenu_instance)
          local refresh = menuRefresher(touchmenu_instance)
          UIManager:show(Notification:new{ text = _("Checking the server..."), timeout = 1 })
          UIManager:scheduleIn(0.2, function()
            local ids, err = self_ref:refreshOllamaModels()
            if ids then
              UIManager:show(Notification:new{
                text = T(_("%1 installed model(s)"), #ids),
                timeout = 1.5,
              })
              refresh()
            else
              UIManager:show(InfoMessage:new{
                text = T(_("Could not reach the Ollama server: %1"), err or _("unknown error")),
              })
            end
          end)
        end,
      })
    elseif self_ref:providerSupportsFetch(provider) then
      table.insert(items, {
        text = _("Fetch models from provider..."),
        keep_menu_open = true, -- picker stacks on top; menu refreshes as models are added
        callback = function(touchmenu_instance)
          self_ref:startFetchModels(provider, menuRefresher(touchmenu_instance))
        end,
      })
    end
    if self_ref:providerSupportsTest(provider) then
      table.insert(items, {
        text = _("Test provider..."),
        keep_menu_open = true, -- result dialog stacks on top; no list change
        callback = function()
          self_ref:testProvider(provider)
        end,
      })
    end
    -- What this provider's refusals of a setting taught about its models
    -- (B953), listed and forgotten: the row is there while there is a lesson,
    -- about a listed model too
    local taught = #require("koassistant.request.model_overrides").learnedModels(provider)
    if taught > 0 then
      table.insert(items, {
        text = T(_("Forget refused settings (%1)..."), taught),
        keep_menu_open = true, -- the question stacks on top; the row leaves in place
        callback = function(touchmenu_instance)
          self_ref:showRefusedSettings(provider, menuRefresher(touchmenu_instance))
        end,
      })
    end
    -- Tier GUI (docs/tier_gui_plan.md): per-provider speed-ladder editor
    table.insert(items, {
      text = _("Model tiers..."),
      sub_item_table_func = function()
        return self_ref:buildTierMenu(provider)
      end,
    })
  end

  if #items == 0 then  -- No models at all (simplified mode with no models)
    -- No predefined models, add a note
    table.insert(items, 1, {
      text = _("No predefined models"),
      enabled = false,
    })
  end

  return items
end

-- Tier GUI (docs/tier_gui_plan.md): edit this provider's speed ladder. Tiers are
-- RELATIVE — per-action model_tier hints and the ⚡ "fastest" walk resolve
-- through them, always within the current provider. The GUI layer
-- (features.tier_overrides) beats custom_models.lua placements, which beat the
-- curated defaults in koassistant/request/model_lists.lua.
function ProviderPages.buildTierMenu(self, provider)
  local self_ref = self
  local ModelOverrides = require("koassistant.request.model_overrides")
  local tiers = { "frontier", "flagship", "standard", "fast", "ultrafast" }
  local tier_labels = {
    frontier = _("Frontier"), flagship = _("Flagship"), standard = _("Standard"),
    fast = _("Fast"), ultrafast = _("Ultrafast"),
  }

  -- The resolution a cleared tier falls back to: custom_models.lua > curated.
  local function defaultFor(tier)
    local tier_map = ModelLists._tiers[tier]
    return ModelOverrides.userTierOverride(provider, tier)
        or (tier_map and tier_map[provider]) or nil
  end

  -- Pick-list source: provider array + user-added models, deduped, plus the
  -- current override even when it's in neither (stays visible and clearable).
  local function candidateModels(override)
    local seen, list = {}, {}
    local function add(m)
      if type(m) == "string" and m ~= "" and not seen[m] then
        seen[m] = true
        list[#list + 1] = m
      end
    end
    if not self_ref:isCustomProvider(provider) then
      for _idx, m in ipairs(ModelLists[provider] or {}) do add(m) end
    end
    for _idx, m in ipairs(self_ref:getCustomModels(provider)) do add(m) end
    add(override)
    return list
  end

  local function buildPickList(tier)
    local pick = {}
    -- Tier description behind a tap (rows truncate, descriptions don't fit)
    local info = ModelLists.getTierInfo(tier)
    if info and info.description then
      pick[#pick + 1] = {
        text = T(_("About: %1"), tier_labels[tier]),
        keep_menu_open = true,
        callback = function()
          UIManager:show(InfoMessage:new{ text = info.description })
        end,
      }
    end
    pick[#pick + 1] = {
      text_func = function()
        local def = defaultFor(tier)
        return def and T(_("Default (%1)"), def) or _("Default (not set)")
      end,
      checked_func = function()
        return self_ref:getTierOverride(provider, tier) == nil
      end,
      callback = function()
        self_ref:setTierOverride(provider, tier, nil)
      end,
    }
    for _idx, m in ipairs(candidateModels(self_ref:getTierOverride(provider, tier))) do
      pick[#pick + 1] = {
        -- ♥ = favorite; a long-press adds or removes it (B345)
        text_func = function()
          return require("koassistant.request.run_options").favoriteMark(
            self_ref.settings:readSetting("features") or {}, provider, m) .. m
        end,
        checked_func = function()
          return self_ref:getTierOverride(provider, tier) == m
        end,
        callback = function()
          self_ref:setTierOverride(provider, tier, m)
        end,
        hold_callback = function(touchmenu_instance)
          require("koassistant.request.run_options").toggleFavorite(self_ref, provider, m)
          if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
      }
    end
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
    for _idx, tier in ipairs(tiers) do
      if self_ref:getGlobalTierPin(tier) then
        pinned[#pinned + 1] = tier_labels[tier]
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
  for _idx, tier in ipairs(tiers) do
    items[#items + 1] = {
      text_func = function()
        local override = self_ref:getTierOverride(provider, tier)
        if override then
          return T(_("%1: %2 (custom)"), tier_labels[tier], override)
        end
        local def = defaultFor(tier)
        if def then
          return T(_("%1: %2"), tier_labels[tier], def)
        end
        return T(_("%1: not set"), tier_labels[tier])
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
        return self_ref:buildTierMenu(provider)
      end)
    end,
  }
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
  local tiers = { "frontier", "flagship", "standard", "fast", "ultrafast" }
  local tier_labels = {
    frontier = _("Frontier"), flagship = _("Flagship"), standard = _("Standard"),
    fast = _("Fast"), ultrafast = _("Ultrafast"),
  }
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
  for _idx, tier in ipairs(tiers) do
    items[#items + 1] = {
      text_func = function()
        local pin = self_ref:getGlobalTierPin(tier)
        if pin then
          return T(_("%1: %2 · %3"), tier_labels[tier], pin.provider, pin.model)
        end
        return T(_("%1: Follow active provider"), tier_labels[tier])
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
--- "Forget refused settings (N)..." of the provider's model menu. A lesson can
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
      lines[#lines + 1] = "• " .. (learned.pictures and _("Is sent pictures, as you chose") or _("Reads no pictures"))
    end
    if learned.thinking_count == false then
      lines[#lines + 1] = "• " .. _("Sends no running count of its thinking")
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

-- Helper: Show manage custom models menu
-- @param on_change function: optional, called after any mutation
function ProviderPages.showManageCustomModelsMenu(self, provider, on_change)
  local self_ref = self
  local custom_models = self:getCustomModels(provider)

  if #custom_models == 0 then
    UIManager:show(Notification:new{
      text = _("No custom models to manage"),
      timeout = 1.5,
    })
    return
  end

  local ButtonDialog = require("ui/widget/buttondialog")
  local ConfirmBox = require("ui/widget/confirmbox")
  local buttons = {}

  -- Add each custom model as a remove option
  for _idx, model in ipairs(custom_models) do
    local model_copy = model
    table.insert(buttons, {{
      text = T(_("Remove: %1"), model_copy),
      callback = function()
        UIManager:close(self_ref._manage_models_dialog)
        UIManager:show(ConfirmBox:new{
          text = T(_("Remove custom model '%1'?"), model_copy),
          ok_callback = function()
            self_ref:removeCustomModel(provider, model_copy)
            UIManager:show(Notification:new{
              text = T(_("Removed: %1"), model_copy),
              timeout = 1.5,
            })
            if on_change then on_change() end
          end,
        })
      end,
    }})
  end

  -- Read again what the provider says about every custom model: its own model
  -- list where that has a reader (B953), Ollama's /api/show capabilities.
  -- Covers models added before the feature existed and offline adds.
  local has_reader = require("koassistant.request.model_facts").hasReader(provider)
  if has_reader or provider == "ollama" then
    table.insert(buttons, {{
      text = _("Refresh model capabilities"),
      callback = function()
        UIManager:close(self_ref._manage_models_dialog)
        if has_reader then
          return self_ref:refreshStatedFacts(provider, self_ref:pickableModels(provider, true))
        end
        local updated = 0
        for _idx, model in ipairs(custom_models) do
          if self_ref:fetchDerivedModelCaps(provider, model) then
            updated = updated + 1
          end
        end
        UIManager:show(Notification:new{
          text = T(_("Capabilities updated for %1 of %2 model(s)"), updated, #custom_models),
          timeout = 2,
        })
      end,
    }})
  end

  -- Add clear all option
  table.insert(buttons, {{
    text = _("Clear all custom models"),
    callback = function()
      UIManager:close(self_ref._manage_models_dialog)
      UIManager:show(ConfirmBox:new{
        text = T(_("Remove all %1 custom model(s) for %2?"), #custom_models, provider:gsub("^%l", string.upper)),
        ok_callback = function()
          local features = self_ref.settings:readSetting("features") or {}
          local current_model = features.model

          -- Check if current model is a custom one that will be removed
          local was_custom = self_ref:getCurrentProvider() == provider
            and self_ref:isCustomModel(provider, current_model)

          features.custom_models = features.custom_models or {}
          features.custom_models[provider] = {}

          -- If current model was custom, reset to effective default
          if was_custom then
            features.model = self_ref:getEffectiveDefaultModel(provider)
            if features.model_explicit then features.model_explicit[provider] = nil end
          end

          self_ref.settings:saveSetting("features", features)
          self_ref.settings:flush()
          self_ref:updateConfigFromSettings()

          UIManager:show(Notification:new{
            text = _("All custom models cleared"),
            timeout = 1.5,
          })
          if on_change then on_change() end
        end,
      })
    end,
  }})

  -- Cancel button
  table.insert(buttons, {{
    text = _("Cancel"),
    callback = function()
      UIManager:close(self_ref._manage_models_dialog)
    end,
  }})

  self._manage_models_dialog = ButtonDialog:new{
    title = T(_("Custom Models for %1"), provider:gsub("^%l", string.upper)),
    buttons = buttons,
  }
  UIManager:show(self._manage_models_dialog)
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

-- Helper: Build API Keys management menu
function ProviderPages.buildApiKeysMenu(self)
  local self_ref = self
  local items = {}
  local builtin_providers = ModelLists.getAllProviders()
  local custom_providers = self:getCustomProviders()
  local features = self.settings:readSetting("features") or {}
  local gui_keys = features.api_keys or {}

  -- Build unified list of all providers for sorting
  local all_providers = {}

  -- Add built-in providers
  for _i, provider in ipairs(builtin_providers) do
    local is_subscription = provider == "openai_codex"
    local has_gui_key = not is_subscription and guiKeyCount(gui_keys[provider]) > 0
    local has_file_key = hasFileApiKey(provider)
    local key_count = not is_subscription
      and #require("koassistant.api.base").listApiKeys(provider, self.settings) or 0
    local status = ""
    if is_subscription and require("koassistant.api.openai_codex_oauth").isConfigured(self.settings) then
      status = " [connected]"
    elseif key_count > 1 then
      status = " [" .. key_count .. " " .. _("keys") .. "]"
    elseif has_gui_key then
      status = " [set]"
    elseif has_file_key then
      status = " (file)"
    end

    table.insert(all_providers, {
      id = provider,
      display_name = self:getProviderDisplayName(provider),
      status = status,
      is_custom = false,
    })
  end

  -- The keys that only draw pictures (Replicate): listed with the others,
  -- their row saying what the key is for
  for _i, provider in ipairs(ModelLists.getImageOnlyProviders()) do
    local key_count = #require("koassistant.api.base").listApiKeys(provider, self.settings)
    local status = ""
    if key_count > 1 then
      status = " [" .. key_count .. " " .. _("keys") .. "]"
    elseif guiKeyCount(gui_keys[provider]) > 0 then
      status = " [set]"
    elseif hasFileApiKey(provider) then
      status = " (file)"
    end
    table.insert(all_providers, {
      id = provider,
      display_name = self:getProviderDisplayName(provider),
      status = " " .. _("(images only)") .. status,
      is_custom = false,
    })
  end

  -- Add custom providers
  for _i, cp in ipairs(custom_providers) do
    local cp_count = guiKeyCount(gui_keys[cp.id])
    local status = ""
    if cp_count > 1 then
      status = " [" .. cp_count .. " " .. _("keys") .. "]"
    elseif cp_count > 0 then
      status = " [set]"
    elseif not cp.api_key_required then
      status = " (not required)"
    end

    table.insert(all_providers, {
      id = cp.id,
      display_name = cp.name,
      status = status,
      is_custom = true,
      api_key_optional = not cp.api_key_required,
    })
  end

  -- Sort alphabetically by display name (case-insensitive)
  table.sort(all_providers, function(a, b)
    return a.display_name:lower() < b.display_name:lower()
  end)

  -- In-place refresh: the [set]/(file)/[connected] markers live in row text,
  -- so saving or clearing a key must rebuild the rows
  local function menuRefresher(touchmenu_instance)
    return function()
      self_ref:refreshTouchMenu(touchmenu_instance, function()
        return self_ref:buildApiKeysMenu()
      end)
    end
  end

  -- Create menu items from sorted list
  for _i, prov in ipairs(all_providers) do
    local prov_copy = prov  -- Capture for closure
    local text = prov.is_custom and ("★ " .. prov.display_name .. prov.status) or (prov.display_name .. prov.status)

    table.insert(items, {
      text = text,
      keep_menu_open = true,
      callback = function(touchmenu_instance)
        if prov_copy.id == "openai_codex" then
          require("koassistant.api.openai_codex_oauth").showManageDialog(self_ref)
        elseif #require("koassistant.api.base").listApiKeys(prov_copy.id, self_ref.settings) > 0 then
          -- Keys exist: the manager (list / select / add / rename / delete)
          self_ref:showApiKeyManager(prov_copy.id, prov_copy.display_name, prov_copy.api_key_optional,
            menuRefresher(touchmenu_instance))
        else
          self_ref:showApiKeyDialog(prov_copy.id, prov_copy.display_name, prov_copy.api_key_optional,
            menuRefresher(touchmenu_instance))
        end
      end,
    })
  end

  return items
end

-- Show dialog to enter/edit API key for a provider
-- @param provider string: Provider ID
-- @param display_name string: Display name (optional, defaults to capitalized provider)
-- @param key_optional boolean: If true, shows hint that key is optional (for local servers)
-- @param on_change function: optional, called after save/clear (status markers in menu rows)
-- @param append boolean: optional, Save ADDS a key to the GUI list instead of replacing
--        the stored value (the key manager's "Add API key..." row; Clear is hidden —
--        per-key deletion lives in the manager)
-- @param quiet boolean: optional, no notice after Save: on_change gets its words and the
--        caller says them (the wizard, whose next window would stand under the notice)
function ProviderPages.showApiKeyDialog(self, provider, display_name, key_optional, on_change, append, on_cancel, quiet)
  local self_ref = self
  display_name = display_name or provider:gsub("^%l", string.upper)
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
                f.provider = provider
                f.model = self_ref:getEffectiveDefaultModel(provider)  -- the new provider's default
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
  display_name = display_name or provider:gsub("^%l", string.upper)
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
    self_ref:showApiKeyManager(provider, display_name, key_optional, on_change)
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
                        self_ref:showApiKeyManager(provider, display_name, key_optional, on_change)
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
        self_ref:showApiKeyManager(provider, display_name, key_optional, on_change)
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
