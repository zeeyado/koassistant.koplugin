--[[
The page of an action (B571): all there is about one action on one full page, a
list as the Book Hub is, the name of a thing at the left and its value at the
right.

    ActionEditor.open(manager, action, { on_close = function(changed) end })
    ActionEditor.create(manager, { place, on_close })   a new action: its name, its prompt, then its page
    ActionEditor.openCopy(manager, action)    a copy of one as the reader's own, its page open

A grey value follows the reader's settings and says what they are now ("Follow
global (On)"), a black one is the action's own, and the pencil marks what the
reader changed on a built-in. A tap on a row turns its tick or opens the one
picker of that setting; a pick counts at once and the page shows it. The picker
of an edited row ends with Reset to Default, for that row alone; the page's menu
has the one for all of them. The prompt alone, which is typed, has a box with a
Save.

What an action's settings ARE, how they are read out of it and stored, is
koassistant/prompts/action_fields.lua; which menus an action can stand in, and
stands in, is the action service's. Here is what they look like and what they
are called. The page works on a state of its own (self.state), read again after
every pick: nothing of the action, of its stored record or of the definition it
ships with is changed in place.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local SpinWidget = require("ui/widget/spinwidget")
local ActionFields = require("koassistant.prompts.action_fields")
local ActionService = require("koassistant.prompts.action_service")
local Actions = require("koassistant.prompts.actions")
local Constants = require("koassistant.core.constants")
local DomainLoader = require("koassistant.prompts.domain_loader")
local FullPage = require("koassistant.ui.full_page")
local ModelConstraints = require("koassistant.request.model_constraints")
local SystemPrompts = require("koassistant.prompts.system_prompts")
local WindowButtons = require("koassistant.ui.window_buttons")

local ActionEditor = {}
ActionEditor.__index = ActionEditor

-- ============================================================
-- An action's values in words
-- ============================================================
-- Each takes a state or an action (the fields have the same names; `features` =
-- the settings' own) and returns the words, and true where the action says
-- nothing itself and follows the reader's settings: the page draws those grey,
-- with what the setting is now (ActionEditor:_follows).

local function follows()
    return _("Follow global"), true
end

-- What a setting is now and where that comes from, as every picker of a book's
-- settings says it: "Follow global (On)", "Follow group Novels (On)", and
-- "Follow this book (Off)" for a value of the open book's own
--- @param ds table|nil the open book's settings
--- @param key string|nil the key a book has its own value under
--- @param value string in words
--- @param by_book boolean|nil the book decides it in another way than by that key
local function followed(ds, key, value, by_book)
    local BookSettings = require("koassistant.books.book_settings")
    if by_book or (ds and key and BookSettings.layerOf(ds, key) == "own") then
        return T(_("Follow this book (%1)"), value)
    end
    return ds and key and BookSettings.followGroupLabel(ds, key, value) or T(_("Follow global (%1)"), value)
end

local function onOff(on)
    return on and _("On") or _("Off")
end

--- What an action works on: one of the four places, or two or three of them.
function ActionEditor.worksOn(context)
    return ({
        highlight = _("Selected text"),
        book = _("A book"),
        library = _("Library (several books)"),
        general = _("General chat"),
        both = _("Selected text or a book"),
        ["highlight+general"] = _("Selected text or a general chat"),
        ["book+general"] = _("A book or a general chat"),
        ["both+general"] = _("Selected text, a book or a general chat"),
    })[context] or context
end

-- The line under the page's title: whose the action is, and what it works on
local function subtitleOf(action)
    local works_on = action.picture_only and _("an image of the page") or ({
        highlight = _("selected text"),
        book = _("a book"),
        library = _("several books"),
        general = _("a general chat"),
        both = _("selected text or a book"),
        ["highlight+general"] = _("selected text or a general chat"),
        ["book+general"] = _("a book or a general chat"),
        ["both+general"] = _("selected text, a book or a general chat"),
    })[action.context] or action.context
    if action.source == "ui" then return T(_("Your own, for %1"), works_on) end
    if action.source == "config" then return T(_("From custom_actions.lua, for %1"), works_on) end
    return T(_("Built-in, for %1"), works_on)
end

-- A speed (a tier) in place of a model; "none" is a word for "no speed"
local function speedOf(action)
    if action.model_tier ~= "none" then return action.model_tier end
end

-- A speed by its name, with the model it means now: "Fast (claude-haiku-5-5)" (a
-- word the pickers do not offer, from custom_actions.lua, is live too: shown as
-- it is written)
local function speedText(tier, model)
    return T(_("%1 (%2)"), ({
        fastest = _("Fastest"),
        ultrafast = _("Ultrafast"),
        fast = _("Fast"),
        standard = _("Standard"),
        flagship = _("Flagship"),
        frontier = _("Frontier"),
    })[tier] or tier, model or _("not available"))
end

-- A model by its name, with its provider's where that is not the one in use
local function modelName(plugin, provider, model)
    if not model or provider == plugin:getCurrentProvider() then return model end
    return model .. " · " .. plugin:getProviderDisplayName(provider)
end

-- The model of a speed, of whichever provider the reader has; nil = it has none
local function speedModel(plugin, tier)
    return modelName(plugin, require("koassistant.request.model_lists").resolveTierTarget(
        plugin:getCurrentProvider(), tier))
end

--- Who answers: a model, a provider with its default model or at a speed, or a
--- speed of whichever provider the reader has. The rule is the request's own
--- (buildUnifiedRequestConfig): a model counts with its provider alone, a speed
--- only without a model, and not at all where Settings switched speeds off.
--- @param plugin table knows the providers' names, the reader's own servers' too
function ActionEditor.modelText(action, features, plugin)
    if action.provider and action.model then return action.model end
    local tier = features.use_action_tiers ~= false and speedOf(action) or nil
    if action.provider then
        local name = plugin:getProviderDisplayName(action.provider)
        if tier then
            return T(_("%1: %2"), name, speedText(tier,
                require("koassistant.request.model_lists").resolveTierModel(action.provider, tier)))
        end
        local model = ModelConstraints.dispatchModel({ provider = action.provider, features = features })
        return model and T(_("%1: default model (%2)"), name, model) or T(_("%1: default model"), name)
    end
    if tier and not action.model then return speedText(tier, speedModel(plugin, tier)) end
    return follows()
end

-- An action's reasoning says something for a provider by its name
local function byProvider(config)
    if type(config) ~= "table" then return false end
    for key in pairs(config) do
        if key ~= "default" then return true end
    end
    return false
end

--- How long it thinks before it answers: the one level for every provider, or
--- "By provider"; the fields from before reasoning_config count too (as
--- ModelConstraints.parseActionReasoning reads them).
function ActionEditor.reasoningText(action)
    local config = action.reasoning_config
    if config == "off" then return _("Off") end
    if type(config) == "table" then
        if byProvider(config) then return _("By provider") end
        local all = config.default
        if all == "off" or all == false then return _("Off") end
        if all == "on" or all == true then return _("On") end
        if type(all) == "table" then
            local level = all.effort or all.level or all.budget
            if type(level) == "number" then return T(_("On (%1 tokens)"), level) end
            return require("koassistant.request.reasoning_prefs").effortLabel(level)
        end
    end
    if config ~= nil then return follows() end
    if action.reasoning == "off" or action.extended_thinking == "off" then return _("Off") end
    if action.reasoning == "on" or action.extended_thinking == "on" then
        if action.thinking_budget then return T(_("On (%1 tokens)"), action.thinking_budget) end
        return _("On")
    end
    return follows()
end

function ActionEditor.webText(action)
    local web = action.enable_web_search
    if web == nil then return follows() end
    if web == true then return _("Always") end
    return web == ActionFields.WEB_AUTOMATIC and _("Automatic") or _("Never")
end

function ActionEditor.behaviorText(action, features)
    if action.behavior_override and action.behavior_override ~= "" then return _("Custom") end
    if action.behavior_variant == "none" then return _("None") end
    -- (one that is no longer there reads as the reader's own setting, in the request too)
    local behavior = SystemPrompts.getBehaviorById(action.behavior_variant, features.custom_behaviors)
    if behavior then return behavior.name end
    return follows()
end

function ActionEditor.domainText(action, features)
    if action.skip_domain then return _("None") end
    if not action.domain then return follows() end
    local domain = DomainLoader.getDomainById(action.domain, features.custom_domains or {})
    return domain and (domain.display_name or domain.name) or T(_("%1 (no longer there)"), action.domain)
end

--- The reader's standing note about a book: an action sends it, or leaves it out
--- (Translate and the dictionary do: it would only distract them).
function ActionEditor.backgroundText(action)
    return action.skip_background and _("Left out") or _("Sent")
end

function ActionEditor.languageText(action)
    if action.skip_language_instruction then return _("Left to the prompt") end
    return follows()
end

function ActionEditor.spoilerText(action)
    if action.skip_spoiler then return _("Left to the prompt") end
    return follows()
end

-- The windows an answer can open in, and what each is
local function windows()
    return {
        { id = "standard", text = _("Chat window"), about = _("The whole window, with all its buttons.") },
        { id = "dictionary", text = _("Dictionary window"), about = _("The whole window, with the dictionary's buttons.") },
        { id = "compact", text = _("Small dictionary window"),
          about = _("A small window with the dictionary's buttons. It grows with a longer answer.") },
        { id = "translate", text = _("Translate window"),
          about = _("The whole window, with the language and the original text one tap away.") },
    }
end

local function windowOf(action)
    if action.translate_view then return "translate" end
    if action.dictionary_view then return "dictionary" end
    if action.compact_view then return "compact" end
    return "standard"
end

function ActionEditor.windowText(action)
    for _idx, window in ipairs(windows()) do
        if window.id == windowOf(action) then return window.text end
    end
end

-- Whether an action can take the text of the book it is about: with a selection
-- there is an open book; an action of a book runs from the file browser too,
-- unless what it reads needs the book open (one of the reader's own may still be
-- given a prompt that does); several books or a general chat have none
local function canReadBookText(action)
    if Constants.contextIncludes(action.context, "highlight") then return true end
    return Constants.contextIncludes(action.context, "book")
        and (action.source ~= "builtin" or Actions.requiresOpenBook(action))
end

-- The settings each row of the page stands for: what marks it as edited
local FIELDS_OF = {
    prompt = { "prompt" },
    model = { "provider", "model", "model_tier" },
    reasoning = { "reasoning_config", "extended_thinking", "thinking_budget" },
    web = { "enable_web_search" },
    behavior = { "behavior_variant", "behavior_override" },
    domain = { "domain", "skip_domain" },
    background = { "skip_background" },
    language = { "skip_language_instruction" },
    spoiler = { "skip_spoiler" },
    quick = { "accept_quick_answer" },
    temperature = { "temperature" },
    window = { "translate_view", "dictionary_view", "compact_view", "minimal_buttons" },
    dictionary = { "dictionary_action" },
    book_info = { "include_book_context" },
    around = { "use_surrounding_context" },
    book_text = { "use_book_text", "source_selection", "smart_retrieval" },
    saved = { "use_xray_cache", "use_analyze_cache", "use_summary_cache" },
    highlights = { "use_highlights" },
    annotations = { "use_annotations" },
    notebook = { "use_notebook" },
    library = { "use_library" },
    habits = { "use_advanced_stats" },
}

-- What an action may use of the reader's data, by the setting that says so: the
-- kind of data it is in Privacy & Data, by whose name the row goes (nameOf), and
-- what a prompt with no place for it is given
local MAY_USE = {
    use_book_text = { id = "book_text", kind = "book_text", place = "{document_context_section}" },
    use_highlights = { id = "highlights", kind = "highlights", place = "{highlights_section}" },
    use_annotations = { id = "annotations", kind = "annotations", place = "{annotations_section}" },
    use_notebook = { id = "notebook", kind = "notebook", place = "{notebook_section}" },
    use_library = { id = "library", kind = "book_list", place = "{library_section}" },
    use_advanced_stats = { id = "habits", kind = "habits",
        place = "{deep_reads_section}\n{recently_finished_section}\n{stalled_section}\n{briefly_started_section}" },
}
local MAY_USE_ORDER = { "use_book_text", "use_highlights", "use_annotations", "use_notebook", "use_library", "use_advanced_stats" }

local function nameOf(field)
    return require("koassistant.ui.data_access").kindName(MAY_USE[field].kind)
end

-- The saved results a prompt can ask for, by the action that makes each
local SAVED = {
    { field = "use_xray_cache", made_by = "xray" },
    { field = "use_analyze_cache", made_by = "analyze_full_document" },
    { field = "use_summary_cache", made_by = "summarize_full_document" },
}

-- The rows of that group a few settings stand in, by name: what a new prompt
-- has switched on
local function namesOf(fields)
    local names, listed = {}, {}
    for _idx, field in ipairs(fields) do
        local name = MAY_USE[field] and nameOf(field)
            or field == "use_surrounding_context" and _("Surrounding Context") or nil
        for _j, saved in ipairs(SAVED) do
            if saved.field == field then name = _("Saved results") end
        end
        if name and not listed[name] then
            listed[name], names[#names + 1] = true, name
        end
    end
    return #names > 0 and table.concat(names, ", ") or nil
end


-- ============================================================
-- The page: opened, stored, drawn, left
-- ============================================================

local TEXT_SIZE, VALUE_SIZE = 18, 14  -- (the Book Hub's)

--- Opens an action's page.
--- @param manager table the PromptsManager it belongs to (its list, where that is open, shows what changed)
--- @param action table the action, as any menu holds it
--- @param opts table|nil { on_close = function(changed), run once the page is gone;
---   changed = true where something had changed before this page opened }
function ActionEditor.open(manager, action, opts)
    local self = setmetatable({
        manager = manager,
        plugin = manager.plugin,
        service = manager.plugin.action_service,
        action = action,
        on_close = opts and opts.on_close,
        dirty = opts and opts.changed or false,
    }, ActionEditor)
    self:_read()
    self.menu = Menu:new{
        title = self.action.text,
        subtitle = subtitleOf(self.action),
        item_table = self:_items(),
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        title_bar_fm_style = true,
        single_line = true,
        items_font_size = TEXT_SIZE,
        items_mandatory_font_size = VALUE_SIZE,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function() self:showMenu() end,
        -- (KOReader's own runs close_callback after every tap)
        onMenuSelect = function(_menu, item)
            if item.callback then item.callback() end
            return true
        end,
        onMenuHold = function() return true end,
        close_callback = function() self:_left() end,
    }
    FullPage.describe(self.menu, self:_about())
    UIManager:show(self.menu)
    return self
end

function ActionEditor:_features()
    return self.plugin.settings:readSetting("features") or {}
end

-- The action as the service holds it now, and what the page says of it
function ActionEditor:_read()
    -- (a menu's copy can be an older one; one that is off is in no menu's list)
    local action = self.service:getAction(nil, self.action.id) or self.action
    self.action = action
    self.own, self.fixed = action.source == "ui", action.source == "config"
    -- what a pick changes, and what the page showed before it: the difference is stored
    self.state, self.loaded = ActionFields.read(action), ActionFields.read(action)
    self.shipped, self.base, self.changed = nil, nil, {}
    if not (self.own or self.fixed) then
        self.shipped = Actions.getById(action.id) or {}
        self.base = ActionFields.default(self.shipped, self.state)
        self.changed = ActionFields.edits(self.state, self.shipped) or {}
    end
    -- (a release has changed the text the reader's own was made from)
    self.original_changed = self.changed.prompt ~= nil
        and self.changed.prompt_from ~= ActionFields.digest(self.base.prompt)
end

-- Something changed: the page shows it, and the list below when the page closes
function ActionEditor:_refresh()
    self.dirty = true
    self:_read()
    -- (-1: on the page of the list the reader is on)
    self.menu:switchItemTable(self.action.text, self:_items(), -1, nil, subtitleOf(self.action))
    FullPage.describe(self.menu, self:_about())
end

--- Stores what was picked (self.state against self.loaded) and shows it.
--- @return boolean false = the action is gone, and the page with it
function ActionEditor:_store()
    local service, id = self.service, self.action.id
    if self.shipped then
        service:setBuiltinEdits(self.action, ActionFields.edits(self.state, self.shipped, service:getBuiltinEdits(self.action)))
    else
        -- The stored record with what the reader changed here written over it
        -- (B575), found by the action's id, never by its place in the list or
        -- its name (B576)
        local stored = service:getUserAction(id)
        if not (stored and service:updateUserAction(id, ActionFields.merge(stored, self.state, self.loaded))) then
            self:close()
            UIManager:show(InfoMessage:new{ text = _("This action no longer exists, so nothing was saved.") })
            return false
        end
    end
    self:_refresh()
    return true
end

-- The page is gone: the list under it and whoever opened it are told
function ActionEditor:_left()
    if self.gone then return end
    self.gone = true
    if self.dirty then self.manager:refreshMenu() end
    if self.on_close then self.on_close(self.dirty) end
end

--- Closes the page; the reader's own way out is the X, and Back.
function ActionEditor:close()
    UIManager:close(self.menu)
    self:_left()
end

-- The paragraph under the title: what the action does, whole
function ActionEditor:_about()
    local action, parts = self.action, {}
    if action.description and action.description ~= "" then parts[1] = action.description end
    if action.local_handler then
        parts[#parts + 1] = action.local_note or _("This is a local action: no AI call is made.")
    elseif Constants.contextIncludes(action.context, "book") and Actions.requiresOpenBook(action) then
        parts[#parts + 1] = _("It runs while the book is open, not from the file browser.")
    end
    return #parts > 0 and table.concat(parts, "\n") or nil
end

-- The value at a row's right end, cut where the row's name needs the room
local function fitted(name, value)
    local Font = require("ui/font")
    local Screen = require("device").screen
    return require("koassistant.ui.list_rows").fitRight(name, value, {
        content_width = Screen:getWidth() - 2 * require("ui/size").padding.fullscreen,
        text_face = Font:getFace("smallinfofont", TEXT_SIZE),
        mandatory_face = Font:getFace("infont", VALUE_SIZE),
        padding = Screen:scaleBySize(10),
        min_chars = 4,
        max_share = 0.72,
    })
end

-- Whether the reader changed one of the settings a row of a built-in stands for
function ActionEditor:_edited(id)
    for _idx, field in ipairs(FIELDS_OF[id] or {}) do
        if self.changed[field] ~= nil then return true end
    end
    return false
end

-- One row of a built-in back to its default, the others as they are
function ActionEditor:_reset(id)
    local state, base = self.state, self.base
    -- (a saved summary is one of the picks of the popup for the book's text)
    if id == "book_text" and (state.source_selection or base.source_selection) then
        state.use_summary_cache = base.use_summary_cache
    end
    for _idx, field in ipairs(FIELDS_OF[id]) do state[field] = base[field] end
    self:_store()
end

-- The rows as items of KOReader's list
function ActionEditor:_items()
    local items = {}
    for _idx, row in ipairs(self:_rows()) do
        local name = (self:_edited(row.id) and Constants.SIGNS.edited .. " " or "") .. row.name
        if row.tick ~= nil then name = (row.tick and "☑ " or "☐ ") .. name end
        items[#items + 1] = {
            text = name,
            bold = row.heading,
            mandatory_func = row.value and function() return fitted(name, row.value) end or nil,
            mandatory_dim = row.follows,
            callback = row.run,
            row = row,  -- (what the page says there, for its tests)
        }
    end
    return items
end

-- ============================================================
-- What stands on the page
-- ============================================================

-- The text that is sent, as it stands now; nil for an action that sends none
-- of its own (a button, the X-Ray lookup)
function ActionEditor:_promptText()
    local action = self.action
    if action.id == "image_gen" or action.id == "image_words" then
        -- (put together by the image settings: the builder's own text)
        local ImageGenerator = require("koassistant.images.image_generator")
        local features = self:_features()
        return action.id == "image_words" and ImageGenerator.wordsTemplateText(features)
            or ImageGenerator.promptTemplateText(features)
    end
    if action.local_handler then return nil end
    return ActionFields.promptText(action) or ""
end

-- The menus this action can stand in: { id, name, note, is = whether it does
-- now, toggle = puts it in or takes it out }. Which there are for it is the
-- service's own rule for each of them, or the menu's
function ActionEditor:_places()
    local service, manager, action = self.service, self.manager, self.action
    local id, out = action.id, {}
    -- (made for a picture of the page: on that menu alone)
    if action.picture_only then return out end
    local function place(key, name, is, toggle, note)
        out[#out + 1] = { id = key, name = name, is = is, toggle = toggle, note = note }
    end
    local function list(key, name, is_in, toggle)
        place(key, name, function() return service[is_in](service, id) and true or false end,
            function() service[toggle](service, id) end)
    end
    local function input(ctx, name)
        if not service:fitsInput(ctx, action) then return end
        place("input_" .. ctx, name, function() return service:isInInput(ctx, id) and true or false end,
            function() service:toggleInputAction(ctx, id) end)
    end
    local typed = action.id == "ask" or (self:_promptText() or ""):find("{user_input}", 1, true) ~= nil
    if Constants.contextIncludes(action.context, "highlight") then
        -- (a button made for one of the two lists has no place in the other)
        if not typed and not action.popup_only then
            list("highlight", _("Highlight menu"), "isInHighlightMenu", "toggleHighlightMenuAction")
        end
        if not typed and not action.menu_only then
            list("dictionary", _("Dictionary window"), "isInDictionaryPopup", "toggleDictionaryPopupAction")
        end
        if ActionService.fitsSelectionMenu(action) and (not typed or service:isInSelectionMenu(id)) then
            list("selection", _("Selection menu"), "isInSelectionMenu", "toggleSelectionMenuAction")
        end
    end
    input("highlight", _("Chat/Action"))
    input("xray_chat", _("X-Ray Chat"))
    input("book", _("Book Chat/Action"))
    input("book_filebrowser", _("Book Chat/Action, book not open"))
    input("library", _("Library Chat/Action"))
    if Constants.contextIncludes(action.context, "general") then
        list("general", _("General Chat/Action"), "isInGeneralMenu", "toggleGeneralMenuAction")
    end
    local of_book = Constants.contextIncludes(action.context, "book")
    if of_book or Constants.contextIncludes(action.context, "general") then
        local PanelStore = require("koassistant.ui.panel_store")
        local PanelTiles = require("koassistant.ui.panel_tiles")
        -- (one for a book and for no book alike is one tile, the book's)
        local tile = { id = PanelStore.actionId(id, not of_book), name = action.text }
        for _idx, panel in ipairs(PanelStore.all(self:_features())) do
            place("panel_" .. panel.id, panel.name,
                function() return PanelTiles.on(self.plugin, panel.id)[tile.id] ~= nil end,
                function() PanelTiles.toggle(self.plugin, panel.id, tile) end)
        end
    end
    if of_book and not Actions.requiresOpenBook(action) then
        list("file_browser", _("File browser"), "isInFileBrowser", "toggleFileBrowserAction")
    end
    if manager:isGestureCompatibleContext(action.context) then
        place("gestures", _("KOReader's gesture list"), function() return manager:isGestureEnabled(action) end,
            function() manager:setGestureEnabled(action, not manager:isGestureEnabled(action)) end,
            _("after a restart"))
    end
    return out
end

-- The setting that keeps this action's tick for the Minimal Popup, and whether
-- it is ticked; nil = its answers never open there
function ActionEditor:_popupTick()
    for _idx, entry in ipairs(self.plugin:_tickableActions("minimal_popup_actions")) do
        if entry.action.id == self.action.id then
            return entry.key, self.plugin:_actionListSet(entry.key)[self.action.id] == true
        end
    end
end

-- The rows, from the top of the page to its end:
---   id        which one it is
---   name      at the left; `tick` = true or false: a box before it
---   value     at the right; `follows` = in grey
---   heading   the name of a group
---   run       what a tap does
function ActionEditor:_rows()
    local action, state, features = self.action, self.state, self:_features()
    local rows = {}
    local function add(row) rows[#rows + 1] = row end
    -- An action from custom_actions.lua is changed in that file
    local function run(show) return function() (self.fixed and self._sayFixed or show)(self) end end
    local function setting(id, name, show, text, by_setting)
        add({ id = id, name = name, value = by_setting and self:_follows(id) or text, follows = by_setting,
            run = run(show) })
    end
    local function tick(id, name, field)
        add({ id = id, name = name, tick = state[field] == true, run = run(function()
            state[field] = not state[field] and true or nil
            self:_store()
        end) })
    end

    add({ id = "on", name = _("Turned on"), tick = action.enabled ~= false, run = function()
        self.service:setActionEnabled(action.context, action.id, action.enabled == false)
        self:_refresh()
    end })
    if self.own then
        setting("name", _("Name"), self.showName, action.text)
        setting("description", _("Description"), self.showDescription, action.description or _("None"))
        setting("context", _("Works on"), self.showContexts, ActionEditor.worksOn(action.context))
    end
    local prompt = self:_promptText()
    if prompt then
        local value, by_setting = (prompt:gsub("%s+", " ")), nil
        if action.local_handler then
            value, by_setting = _("Follow Image Settings"), true
        elseif action.cache_as_xray then
            value, by_setting = _("Follow X-Ray Settings"), true
        elseif self.changed.prompt then
            value = self.original_changed and _("Edited (new default available)") or _("Edited")
        elseif self.shipped then
            value = _("Default")
        end
        add({ id = "prompt", name = _("Prompt"), value = value, follows = by_setting, run = function() self:showPrompt() end })
    end
    local places, stands_in = self:_places(), {}
    for _idx, place in ipairs(places) do
        if place.is() then stands_in[#stands_in + 1] = place.name end
    end
    if #places > 0 then
        local off = action.enabled == false
        add({ id = "menus", name = _("In menus"), run = function() self:showMenus() end, follows = off,
            value = off and _("none while it is off") or #stands_in > 0 and table.concat(stands_in, ", ") or _("None") })
    end
    -- (the one window for it, wherever it is opened from; what needs a selected
    -- passage or picked books has no gesture)
    local GestureTargets = require("koassistant.ui.gesture_targets")
    local target = GestureTargets.offered() and GestureTargets.forAction(self.plugin, action)
    if target then
        add({ id = "gesture", name = _("Gesture"), value = GestureTargets.words(self.plugin, target) or _("None"),
            run = function() GestureTargets.show(self.plugin, target, function() self:_refresh() end) end })
    end
    if action.local_handler then return rows end

    local of_text = Constants.contextIncludes(action.context, "highlight")
    local of_book = Constants.contextIncludes(action.context, "book")
    if of_text then
        add({ id = "window", name = _("Answer opens in"), run = function() self:showWindows() end,
            value = Constants.answersInPopup(features, action.id) and _("Minimal Popup") or ActionEditor.windowText(state) })
    end
    -- What the action is about, whatever window its answer opens in (B687). A
    -- translation has settings of its own, a picture is no word; one that has the
    -- tick shows it wherever the action works
    if state.dictionary_action or of_text and action.id ~= "translate" and not action.picture_only then
        add({ id = "dictionary", name = _("Dictionary action"), tick = state.dictionary_action == true,
            run = run(self._tickDictionary) })
    end

    add({ id = "answers", name = _("HOW IT ANSWERS"), heading = true })
    setting("model", _("Model"), self.showModels, ActionEditor.modelText(state, features, self.plugin))
    setting("reasoning", _("Reasoning"), self.showReasoning, ActionEditor.reasoningText(action))
    setting("web", _("Web search"), self.showWebSearch, ActionEditor.webText(state))
    setting("behavior", _("Behavior"), self.showBehaviors, ActionEditor.behaviorText(state, features))
    setting("domain", _("Domain"), self.showDomains, ActionEditor.domainText(state, features))
    if of_text or of_book then
        setting("background", _("Background note"), self.showBackground, ActionEditor.backgroundText(state))
    end
    setting("language", _("Answer language"), self.showLanguage, ActionEditor.languageText(state))
    -- (an X-Ray has its own way of keeping to the reader's place)
    if (of_text or of_book) and not action.cache_as_xray then
        setting("spoiler", _("Spoiler Protection"), self.showSpoiler, ActionEditor.spoilerText(state))
    end
    -- Takes the Quick preset (R6, 2026-10-20): never an action that saves a
    -- result, a short answer would break what it saves
    if require("koassistant.request.run_options").isModelOnly(action) then
        add({ id = "quick", name = _("Takes Quick Answer"), value = _("Never (it saves a result)"), run = function()
            UIManager:show(InfoMessage:new{
                text = _("This action's answer is kept with the book, so it is always written whole."),
            })
        end })
    else
        tick("quick", _("Takes Quick Answer"), "accept_quick_answer")
    end
    -- (no row for what is hardly used any more: an action the reader gave a
    -- temperature shows it, a built-in while it has another than its own, and a
    -- length only a built-in can have)
    if (state.temperature and (self.own or self.fixed)) or self.changed.temperature ~= nil then
        setting("temperature", _("Temperature"), self.showTemperature,
            state.temperature and string.format("%.1f", state.temperature), not state.temperature)
    end
    local longest = tonumber(action.max_tokens)
        or (type(action.api_params) == "table" and tonumber(action.api_params.max_tokens)) or nil
    if longest then
        add({ id = "length", name = _("Longest answer"), value = T(_("%1 tokens"), longest), run = function()
            UIManager:show(InfoMessage:new{
                text = T(_("Its answer is at most %1 tokens long, or as long as the model can write if that is less."), longest),
            })
        end })
    end

    self:_addMayUse(add, run, tick)
    return rows
end

-- The last group: what of the book and of the reader's data the action may ask
-- for. The same rows for every action that works on the same thing; one that is
-- on, or that the prompt asks for, shows wherever the action works
function ActionEditor:_addMayUse(add, run, tick)
    local action, state, features = self.action, self.state, self:_features()
    local needs = Actions.inferOpenBookFlags(self:_promptText())
    local privacy = require("koassistant.request.privacy_gates").summary({ features = features })
    local of_text = Constants.contextIncludes(action.context, "highlight")
    local in_book = of_text or Constants.contextIncludes(action.context, "book")
    local by_place = {
        use_book_text = canReadBookText(action),
        use_highlights = in_book, use_annotations = in_book, use_notebook = in_book,
        use_library = Constants.contextIncludes(action.context, "library"),
        -- (the habits are read from the library's books)
        use_advanced_stats = state.use_library,
    }
    local rows = {}
    for _idx, field in ipairs(MAY_USE_ORDER) do
        local spec, on = MAY_USE[field], state[field] == true
        -- (what a built-in ships with keeps its row, or a tick taken away here
        -- could never be given back)
        if by_place[field] or on or (self.base and self.base[field])
                or (needs[field] and field ~= "use_book_text") then
            -- What keeps it from going along, or what the prompt misses
            local note, grey
            local readers = not self.base or self.changed.prompt ~= nil or (self.base[field] == true) ~= on
            if on and privacy[spec.kind].state == "never" then
                note, grey = _("Never (Privacy & Data)"), true
            elseif on and readers and not needs[field] then
                note, grey = _("not in its prompt"), true
            elseif not on and needs[field] then
                note = _("its prompt asks for it")
            end
            if field == "use_book_text" then
                rows[#rows + 1] = self:_bookTextRow(note, grey, run)
            else
                rows[#rows + 1] = { id = spec.id, name = nameOf(field), tick = on, value = note, follows = grey,
                    run = run(function() self:_tickMayUse(field) end) }
            end
        end
    end
    add({ id = "may_use", name = _("WHAT IT USES"), heading = true, value = _("if Privacy & Data allows"),
        follows = true, run = function()
            UIManager:show(InfoMessage:new{
                text = _("With a tick the action may ask for it. Whether it is sent is decided in Settings → Privacy & Data: each of these is on Ask, Allow or Never there, for all books or for one."),
            })
        end })
    if of_text then
        tick("book_info", _("Title and author"), "include_book_context")
        -- (a picture of the page has no words around it)
        if not action.picture_only then add(self:_aroundRow(privacy.nearby_text.state == "never", run)) end
    end
    for _idx, row in ipairs(rows) do add(row) end
    local saved = self:_savedRow(needs, privacy.book_text.state == "never", run)
    if saved then add(saved) end
    if not action.picture_only then add(self:_attachRow()) end
end

-- The words around a selection. Two kinds of action have a way of their own for
-- them, set where their other settings are: a translation, and a word looked up
-- with the text it stands in. What a request does is
-- Actions.effectiveSurroundingContextMode's and Actions.takesWordContext's
function ActionEditor:_aroundRow(never, run)
    local prompt, value = self:_promptText() or "", self.state.use_surrounding_context
    local row = { id = "around", name = _("Surrounding Context"), run = run(self.showAround) }
    local as_word, after_prompt = Actions.takesWordContext(self.action)
    local screen
    if self.action.id == "translate" then
        screen = "translate_settings"
    elseif value ~= true and as_word then
        screen = "dictionary_settings"
    end
    if screen then
        row.value, row.follows = self:_follows("around"), true
        -- (Always and Never are to pick where the prompt has no place for the word's sentence)
        if not after_prompt then row.run = function() self.plugin:showFeaturePanel(screen) end end
        return row
    end
    local asked = prompt:find("{surrounding_context", 1, true) ~= nil
    if value == false then
        row.value = asked and _("Never, but its prompt asks for it") or _("Never")
    elseif value == nil and not asked then
        row.value, row.follows = self:_follows("around"), true
    elseif never then
        row.value, row.follows = _("Never (Privacy & Data)"), true
    else
        row.value = _("Always")
    end
    return row
end

-- The book's text: no, yes, or what a tap takes of it where a popup asks (B974,
-- B202: kept_source.lua)
function ActionEditor:_bookTextRow(note, grey, run)
    local action, how = self.action, ActionFields.bookText(self.state)
    local KeptSource = require("koassistant.ui.kept_source")
    local row = { id = "book_text", name = nameOf("use_book_text"), run = run(self.showBookText) }
    if how == "no" then
        row.value = note and T(_("No, but %1"), note) or _("No")
        -- (a part of it goes along with an action on a passage where the reader set that:
        -- Send with Every Request, B1072)
        local ui, BookSettings = self.plugin.ui, require("koassistant.books.book_settings")
        local along = BookSettings.resolveTextAlong(ui and ui.document and ui.doc_settings or nil, self:_features())
        if along ~= "none" and not note and Constants.contextIncludes(action.context, "highlight")
                and require("koassistant.ui.book_part").takes(action) then
            row.value = T(_("No (goes along: %1)"), BookSettings.textAlongLabel(along))
        end
    elseif note then
        row.value, row.follows = note, grey
    elseif how == "yes" then
        row.value = _("Yes")
    else
        -- (in the words of the window a tap on the row opens)
        local source, kept
        if KeptSource.applies(action) then source, kept = KeptSource.labelHere(self.plugin, action) end
        row.value = (kept or self.fixed) and source or _("Ask every time")
    end
    -- (what is kept for an action of the file is the reader's all the same)
    if self.fixed and how == "pick" and KeptSource.applies(action) then
        row.run = function() self:_showSource() end
    end
    return row
end

-- What a tap on a passage's action takes of the text without asking
function ActionEditor:_showSource()
    local ui = self.plugin.ui
    require("koassistant.ui.kept_source").showPicker({ plugin = self.plugin, ui = ui, action = self.action,
        document_path = ui and ui.document and ui.document.file,
        on_pick = function() self:_refresh() end })
end

-- The saved results the prompt has a place for: one tick for them, and which
function ActionEditor:_savedRow(needs, never, run)
    local state, fields, names, on = self.state, {}, {}, true
    for _idx, saved in ipairs(SAVED) do
        if needs[saved.field] then
            local maker = self.service:getAction(nil, saved.made_by) or Actions.getById(saved.made_by)
            fields[#fields + 1], names[#names + 1] = saved.field, maker.text
            on = on and state[saved.field] == true
        end
    end
    if #fields == 0 then return nil end
    never = on and never
    return { id = "saved", name = _("Saved results"), tick = on, follows = never or nil,
        value = never and _("Never (Privacy & Data)") or table.concat(names, ", "),
        run = run(function()
            for _idx, field in ipairs(fields) do state[field] = not on and true or nil end
            self:_store()
        end) }
end

-- What is attached in a chat window: only to read, since what the action is
-- decides it (Attachments.skippedBy)
function ActionEditor:_attachRow()
    local action = self.action
    local out = require("koassistant.request.attachments").skippedBy(action)
    local words = _("What you attach in a chat window goes along with this action.")
    if out then
        words = action.dictionary_action and _("It is about one word: what you attach in a chat window stays out of it.")
            or action.translate_view and _("Its answer opens in the translate window: what you attach in a chat window stays out of it.")
            or _("Its answer is kept with the book: what you attach in a chat window stays out of it.")
    end
    return { id = "attach", name = _("What you attach"), value = out and _("Left out") or _("Sent along"),
        run = function() UIManager:show(InfoMessage:new{ text = words }) end }
end

-- An action about one word, or not: what follows from it is in Dictionary
-- Settings, and is said once, when the tick is set
function ActionEditor:_tickDictionary()
    self.state.dictionary_action = not self.state.dictionary_action and true or nil
    if not (self:_store() and self.state.dictionary_action) then return end
    local words = _("A dictionary action is about one word. Dictionary Settings say for it how much of the text around the word goes along, what a note or a copy takes of its answer, and whether its answers are saved as chats.")
    if self:_features().dictionary_disable_auto_save ~= false then
        words = words .. "\n\n" .. _("As they are set now, its answers are not saved as chats.")
    end
    UIManager:show(InfoMessage:new{ text = words })
end

-- A tick of that group. Notes come with the passages they stand on, the habits
-- with the library; and what the prompt has no place for would not be sent, so
-- one is offered (B577)
function ActionEditor:_tickMayUse(field)
    local state = self.state
    if field == "use_highlights" and state.use_annotations then
        UIManager:show(InfoMessage:new{
            text = _("Your notes go along with the passages they are about. Take the tick off Notes first."),
        })
        return
    end
    -- (a built-in may get what it ships with in another way than by its prompt)
    local has_place = Actions.inferOpenBookFlags(self:_promptText())[field]
        or (self.base and self.base[field] and not self.changed.prompt)
    if not state[field] and not has_place then
        self:_offerPlace(field, function()
            self:_newPrompt((self:_promptText():gsub("%s+$", "")) .. "\n\n" .. MAY_USE[field].place)
            self:_store()
        end)
        return
    end
    state[field] = not state[field] and true or nil
    if field == "use_annotations" and state[field] then state.use_highlights = true end
    if field == "use_library" and not state[field] then state.use_advanced_stats = nil end
    self:_store()
end

-- Nothing is put into a prompt without a word
--- @param yes function puts it in
--- @param back function|nil where Cancel leads; nil = the page below
function ActionEditor:_offerPlace(field, yes, back)
    local words = _("%1: the prompt has no place for this yet, so it would not be sent.\n\nAdd %2 at its end?")
    if self.shipped and not self.changed.prompt then
        words = _("%1: the prompt has no place for this yet, so it would not be sent.\n\nAdd %2 at its end? The prompt is then edited.")
    end
    UIManager:show(ConfirmBox:new{
        text = T(words, nameOf(field), (MAY_USE[field].place:gsub("\n", ", "))),
        ok_text = _("Add it"),
        ok_callback = yes,
        cancel_callback = back,
    })
end

-- A new text for the prompt, and what follows from it: what it asks for by its
-- placeholders may go along from now on (ActionFields.followPrompt)
--- @return string|nil the names of the rows this switched on
function ActionEditor:_newPrompt(text)
    local before = self:_promptText()
    self.state.prompt, self.state.prompt_from = text, nil
    return namesOf(ActionFields.followPrompt(self.state, before, self.shipped))
end

function ActionEditor:_sayFixed()
    UIManager:show(ConfirmBox:new{
        text = _("This action stands in custom_actions.lua and is changed there. A copy of it can be changed here."),
        ok_text = _("Duplicate"),
        ok_callback = function() self:duplicate() end,
    })
end


-- ============================================================
-- The windows over the page, each kind built once
-- ============================================================

--- A popup.
---   title     what it is, and a line or two about it
---   rows      each { text, run, hold = its long press, stays = a tap leaves the
---             popup open, id }, several of them for one line, or {} = a double line
---   last      the words of the last row: Cancel, or Close where all counts already
---   back      where that row and a tap outside lead; nil = the page below
function ActionEditor:_popup(spec)
    local dialog
    local function button(row)
        return {
            text = row.text,
            id = row.id,
            callback = function()
                if not row.stays then UIManager:close(dialog) end
                row.run(dialog)
            end,
            hold_callback = row.hold and function()
                UIManager:close(dialog)
                row.hold()
            end or nil,
        }
    end
    local buttons = {}
    for _idx, row in ipairs(spec.rows) do
        local line = {}
        for _j, cell in ipairs(row.text and { row } or row) do line[#line + 1] = button(cell) end
        buttons[#buttons + 1] = line
    end
    buttons[#buttons + 1] = { button({ text = spec.last or _("Cancel"), run = spec.back or function() end }) }
    dialog = ButtonDialog:new{
        title = spec.title,
        buttons = buttons,
        tap_close_callback = spec.back,
    }
    UIManager:show(dialog)
    return dialog
end

--- A list to choose a setting's value from. A pick counts at once.
---   id        the row of the page it is for: while that is edited, the list ends
---             with Reset to Default (nil = it has none of its own)
---   choices   each { text, note, is = function(state): it is this one,
---             set = function(state), or run = what a tap does instead, hold };
---             a row of _popup otherwise. A note stands behind the text in
---             brackets: what it comes to at the moment. A built-in's default
---             says so while the reader has another
---   back, last  as _popup's
function ActionEditor:_choose(id, title, choices, back, last)
    local rows = {}
    for _idx, choice in ipairs(choices) do
        if choice.is then
            local picked, notes = choice.is(self.state), { choice.note }
            if self.base and not picked and choice.is(self.base) then notes[#notes + 1] = _("default") end
            local text = #notes > 0 and T(_("%1 (%2)"), choice.text, table.concat(notes, ", ")) or choice.text
            rows[#rows + 1] = {
                text = (picked and "● " or "○ ") .. text,
                hold = choice.hold,
                run = choice.run or function()
                    choice.set(self.state)
                    self:_store()
                end,
            }
        else
            rows[#rows + 1] = choice
        end
    end
    if id and self:_edited(id) then
        rows[#rows + 1] = {}
        rows[#rows + 1] = { text = _("Reset to Default"), run = function() self:_reset(id) end }
    end
    self:_popup({ title = title, rows = rows, back = back, last = last })
end

--- A box to type in.
---   words     title, hint, about = a line under the title, newlines, fullscreen,
---             empty = may be left empty (nothing typed otherwise changes nothing)
---   save      gets the text; back = where Cancel leads (nil = the page below)
function ActionEditor:_type(words, input, save, back)
    local dialog
    local fields = {
        title = words.title,
        input = input or "",
        input_hint = words.hint,
        description = words.about,
        allow_newline = words.newlines,
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function()
                UIManager:close(dialog)
                if back then back() end
            end },
            { text = _("Save"), is_enter_default = not words.newlines, callback = function()
                local text = dialog:getInputText() or ""
                if not text:find("%S") then
                    if not words.empty then return end
                    text = ""
                end
                UIManager:close(dialog)
                save(text)
            end },
        } },
    }
    -- (a text of many lines: from its first one, and it can be scrolled)
    if words.fullscreen then WindowButtons.longTextBox(fields) end
    dialog = InputDialog:new(fields)
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- ============================================================
-- What the reader's own setting is now
-- ============================================================

-- The settings of the open book, for an action that is about a book: what a
-- run started now would follow
function ActionEditor:_bookSettings()
    local context = self.action.context
    if not (Constants.contextIncludes(context, "highlight") or Constants.contextIncludes(context, "book")) then return nil end
    local ui = self.plugin.ui
    local file = ui and ui.document and ui.document.file
    if not file then return nil end
    return (require("koassistant.storage.doc_settings").resolve(file, ui)), file, ui
end

-- Where a setting that a book can have is looked for, for a picker's title
function ActionEditor:_isAboutBook()
    return Constants.contextIncludes(self.action.context, "highlight")
        or Constants.contextIncludes(self.action.context, "book")
end

-- The provider and the model a request of this action goes to, as it is set now:
-- what a model-bound setting comes to depends on them
function ActionEditor:_target()
    local action, plugin, features = self.action, self.plugin, self:_features()
    local model = action.model
    if not action.provider then model = plugin:getCurrentModel() end
    local provider
    provider, model = require("koassistant.request.privacy_gates").dispatchTarget(features, action,
        action.provider or plugin:getCurrentProvider(), model)
    return provider, ModelConstraints.dispatchModel({ provider = provider, model = model, features = features })
end

-- The action as it is while it says nothing itself about the words around a passage
function ActionEditor:_plain()
    local plain = {}
    for k, v in pairs(self.action) do plain[k] = v end
    plain.use_surrounding_context = nil
    return plain
end

--- What a row of the page follows while the action says nothing itself, with what
--- that is now: the row's value, and the first choice of its list.
--- @param id string the row's
function ActionEditor:_follows(id)
    local BookSettings = require("koassistant.books.book_settings")
    local plugin, features = self.plugin, self:_features()
    local ds, file, ui = self:_bookSettings()
    if id == "model" then
        -- (something picked from a page can have a model of its own, B1100)
        local mine = plugin:getCurrentModel()
        local for_picks = self.action.picture_only and require("koassistant.ui.model_switch").forPick(plugin)
        if for_picks and for_picks ~= mine then return T(_("Follow Select from Page Image (%1)"), for_picks) end
        return followed(nil, nil, mine)
    elseif id == "reasoning" then
        return followed(nil, nil, require("koassistant.request.reasoning_prefs").summaryLabel(features, self:_target()))
    elseif id == "web" then
        return followed(ds, BookSettings.KEY_WEB_SEARCH, onOff(BookSettings.resolveWebSearch(ds, features, (self:_target()))))
    elseif id == "temperature" then
        return followed(nil, nil, string.format("%.1f", features.default_temperature or 0.7))
    elseif id == "behavior" then
        local now = SystemPrompts.getBehaviorById(features.selected_behavior or "standard", features.custom_behaviors)
        return followed(nil, nil, now and (now.display_name or now.name) or _("None"))
    elseif id == "domain" then
        local now = DomainLoader.getDomainById(BookSettings.resolveDomain(ds, features), features.custom_domains or {})
        return followed(ds, BookSettings.KEY_DOMAIN, now and (now.name or now.display_name) or _("None"))
    elseif id == "language" then
        local language, from_book = BookSettings.followResponseLanguage(features, ds, file, ui)
        return followed(ds, BookSettings.KEY_RESPONSE_LANG, require("koassistant.core.languages").getDisplay(language),
            from_book and BookSettings.layerOf(ds, BookSettings.KEY_RESPONSE_LANG) == nil)
    elseif id == "spoiler" then
        -- (what kind of text it is, or that it is read to its end, is said of the book)
        local now = BookSettings.resolveSpoilerPosture(ds, features)
        return followed(ds, BookSettings.KEY_SPOILER_FREE, onOff(now.protected),
            now.reason == "type" or now.reason == "finished")
    end
    -- "around", for the words around a selection. A translation and a word looked up
    -- go by settings of their own
    if self.action.id == "translate" then return _("Follow Translate Settings") end
    local plain = self:_plain()
    if Actions.takesWordContext(plain) then
        return T(_("Follow Dictionary Settings (%1)"),
            BookSettings.contextModeLabel(BookSettings.resolveDictionaryContext(ds, features)))
    end
    -- (what the setting comes to for this action: none where the book's text goes along)
    local mode = BookSettings.resolveHighlightContext(ds, features)
    local beside = mode ~= "none" and Actions.effectiveSurroundingContextMode(plain, features, mode) == nil
    return followed(ds, BookSettings.KEY_HIGHLIGHT_CONTEXT,
        beside and _("not beside the book's text") or BookSettings.contextModeLabel(mode))
end

-- ============================================================
-- One picker per setting
-- ============================================================

-- What Automatic stands for on this action (ActionService.webRule), in a line
local function automaticWeb(action)
    local when = ActionService.webExceptions(action)
    if when.paper and when.no_text then
        return _("Automatic: never, but a paper, and an answer made without the book's text, follow global.")
    elseif when.paper then
        return _("Automatic: never, but a paper follows global.")
    end
    return _("Automatic: never, but an answer made without the book's text follows global.")
end

function ActionEditor:showWebSearch()
    local function choice(text, value)
        return { text = text, is = function(s) return s.enable_web_search == value end,
            set = function(s) s.enable_web_search = value end }
    end
    local title = T(self:_isAboutBook()
        and _("Web search for %1\nFollow global: your setting for all books, unless this book or the window's Web button says otherwise.")
        or _("Web search for %1\nFollow global: your setting, unless the window's Web button says otherwise."), self.action.text)
    local choices = { choice(self:_follows("web"), nil), choice(_("Always"), true) }
    local automatic = ActionFields.WEB_AUTOMATIC
    if self.state.enable_web_search == automatic or (self.base and self.base.enable_web_search == automatic) then
        choices[#choices + 1] = choice(_("Automatic"), automatic)
        title = title .. "\n" .. automaticWeb(self.action)
    end
    choices[#choices + 1] = choice(_("Never"), false)
    self:_choose("web", title, choices)
end

function ActionEditor:showBehaviors()
    local features = self:_features()
    local own = features.custom_behaviors
    local function name(behavior) return behavior.display_name or behavior.name end
    local function is(id)
        return function(s)
            local variant = s.behavior_variant
            -- (one that is no longer there follows the reader's setting)
            if variant ~= "none" and not SystemPrompts.getBehaviorById(variant, own) then variant = nil end
            return (s.behavior_override or "") == "" and variant == id
        end
    end
    local function set(id)
        return function(s) s.behavior_variant, s.behavior_override = id, nil end
    end
    local choices = {
        { text = self:_follows("behavior"), is = is(nil), set = set(nil) },
        { text = _("None"), is = is("none"), set = set("none") },
    }
    -- All of them, as in the picker of the reader's own: the built-in ones,
    -- their files, the ones made in the app
    for _idx, behavior in ipairs(SystemPrompts.getSortedBehaviors(own)) do
        choices[#choices + 1] = { text = name(behavior), is = is(behavior.id), set = set(behavior.id),
            note = T(_("~%1 tokens"), math.floor(#(behavior.text or "") / 4)) }
    end
    choices[#choices + 1] = { text = _("Custom…"),
        is = function(s) return (s.behavior_override or "") ~= "" end,
        run = function()
            self:_type({ title = T(_("%1: how it answers"), self.action.text), fullscreen = true, newlines = true,
                hint = _("Describe how the AI should behave") }, self.state.behavior_override, function(text)
                self.state.behavior_override, self.state.behavior_variant = text, nil
                self:_store()
            end, function() self:showBehaviors() end)
        end }
    self:_choose("behavior", T(_("Behavior for %1\nWhat the model is told about how to answer."), self.action.text), choices)
end

function ActionEditor:showDomains()
    local features, state = self:_features(), self.state
    local own = features.custom_domains or {}
    local function name(domain) return domain.display_name or domain.name end
    local function is(id) return function(s) return not s.skip_domain and s.domain == id end end
    local function set(id) return function(s) s.domain, s.skip_domain = id, nil end end
    local choices = {
        { text = self:_follows("domain"), is = is(nil), set = set(nil) },
        { text = _("None"), is = function(s) return s.skip_domain == true end,
            set = function(s) s.domain, s.skip_domain = nil, true end },
    }
    for _idx, domain in ipairs(DomainLoader.getSortedDomains(own)) do
        choices[#choices + 1] = { text = name(domain), is = is(domain.id), set = set(domain.id),
            note = T(_("~%1 tokens"), math.floor(#(domain.context or "") / 4)) }
    end
    if state.domain and not state.skip_domain and not DomainLoader.getDomainById(state.domain, own) then
        choices[#choices + 1] = { text = ActionEditor.domainText(state, features), is = is(state.domain), set = set(state.domain) }
    end
    self:_choose("domain", T(self:_isAboutBook()
        and _("Domain for %1\nFollow global: your setting for all books, unless this book says otherwise.")
        or _("Domain for %1"), self.action.text), choices)
end

-- Two choices, one of them a field that says "leave it out"
function ActionEditor:_chooseOut(id, title, field, taken, left_out)
    self:_choose(id, title, {
        { text = taken, is = function(s) return not s[field] end, set = function(s) s[field] = nil end },
        { text = left_out, is = function(s) return s[field] == true end, set = function(s) s[field] = true end },
    })
end

function ActionEditor:showBackground()
    self:_chooseOut("background", T(_("Background note for %1\nWhat you wrote under Background in the book's settings."),
        self.action.text), "skip_background", _("Sent"), _("Left out"))
end

function ActionEditor:showLanguage()
    self:_chooseOut("language", T(_("Answer language for %1"), self.action.text), "skip_language_instruction",
        self:_follows("language"), _("Left to the prompt"))
end

function ActionEditor:showSpoiler()
    self:_chooseOut("spoiler", T(_("Spoiler Protection for %1\nWhile it is on, a line tells the AI to say nothing of what comes after your place. Left to the prompt: that line stays out."), self.action.text),
        "skip_spoiler", self:_follows("spoiler"), _("Left to the prompt"))
end

function ActionEditor:showAround()
    local asked = (self:_promptText() or ""):find("{surrounding_context", 1, true) ~= nil
    -- (a prompt that asks for it is reason enough: nothing is stored for that)
    local always = true
    if asked and not (self.base and self.base.use_surrounding_context) then always = nil end
    local function is(value)
        return function(s)
            local now = s.use_surrounding_context
            if asked and now == nil then now = true end
            return now == value
        end
    end
    local function set(value) return function(s) s.use_surrounding_context = value end end
    local choices = {
        { text = _("Always"), is = is(true), set = set(always) },
        { text = _("Never"), is = is(false), set = set(false) },
    }
    local title = _("Surrounding Context for %1")
    if not asked then
        table.insert(choices, 1, { text = self:_follows("around"), is = is(nil), set = set(nil) })
        title = _("Surrounding Context for %1\nFollow global: your setting for all books, unless this book or the window's Ctx button says otherwise.")
        if Actions.takesWordContext(self:_plain()) then
            title = _("Surrounding Context for %1\nFollow Dictionary Settings: as much as Surrounding Context says there, with the word marked in it.")
            choices[#choices + 1] = {}
            choices[#choices + 1] = { text = _("Dictionary Settings…"), run = function()
                self.plugin:showFeaturePanel("dictionary_settings")
            end }
        end
    end
    self:_choose("around", T(title, self.action.text), choices)
end

function ActionEditor:showTemperature()
    -- 0.0 to 2.0 in steps of 0.1
    local values = {}
    for i = 0, 20 do values[#values + 1] = i / 10 end
    local at = math.floor((self.state.temperature or 0.7) * 10 + 0.5) + 1
    local function set(value)
        self.state.temperature = value
        self:_store()
    end
    UIManager:show(SpinWidget:new{
        title_text = _("Temperature"),
        info_text = _("Range: 0.0-2.0 (Anthropic max 1.0)\nLower = focused, deterministic\nHigher = creative, varied"),
        value_table = values,
        value_index = math.max(1, math.min(at, #values)),
        default_value = not self.base and 8 or nil,
        extra_text = _("Follow global"),
        extra_callback = function() set(nil) end,
        -- (what a built-in ships with is a third thing: neither theirs here nor their setting)
        option_text = self.base and _("Reset to Default"),
        option_callback = self.base and function() self:_reset("temperature") end,
        callback = function(spin) set(spin.value) end,
    })
end

function ActionEditor:showBookText()
    local action, shipped = self.action, self.shipped
    local how = ActionFields.bookText(self.state)
    if shipped and how ~= "no" and ActionService.requiresBookText(action) then
        UIManager:show(InfoMessage:new{
            text = T(_("%1 is made from the book's text and cannot do without it."), action.text),
        })
        return
    end
    local function choice(value, text)
        return { text = text, is = function(s) return ActionFields.bookText(s) == value end,
            run = function() self:_setBookText(value) end }
    end
    -- One that saves its answer picks the part of the book in the popup, so it
    -- has the popup or it has not
    local saves, has_popup = action.use_response_caching == true, shipped and shipped.source_selection == true
    local title = T(_("%1: may it use the book's text?"), action.text)
    local choices = { choice("no", _("No")) }
    if not (saves and has_popup) then choices[2] = choice("yes", _("Yes")) end
    if has_popup or not saves then
        choices[#choices + 1] = choice("pick", _("Ask every time"))
        title = title .. "\n" .. _("Ask every time: a popup asks what of the text it takes, and how.")
    end
    local KeptSource = require("koassistant.ui.kept_source")
    if how == "pick" and KeptSource.applies(action) then
        choices[#choices + 1] = {}
        choices[#choices + 1] = { text = T(_("Source: %1 ▾"), (KeptSource.labelHere(self.plugin, action))),
            run = function() self:_showSource() end }
    end
    self:_choose("book_text", title, choices)
end

-- The pick of that window. The text needs a place in the prompt, and the popup
-- the one that takes whatever is picked in it
function ActionEditor:_setBookText(how)
    local shipped, prompt = self.shipped, self:_promptText()
    local places = Actions.placesForText(prompt)
    local function set(text)
        if text then self:_newPrompt(text) end
        ActionFields.setBookText(self.state, how, shipped or self.action)
        self:_store()
    end
    local function back() self:showBookText() end
    if how ~= "no" and not places.text then
        self:_offerPlace("use_book_text", function() set((Actions.withPlaceForText(prompt))) end, back)
        return
    end
    -- (a built-in that ships with the popup says itself what can be picked)
    if how == "pick" and not (shipped and shipped.source_selection) and not (places.search and places.summary) then
        local with_place, instead_of = Actions.withPlaceForText(prompt)
        self:_popup({
            title = T(_("The popup can also offer a search of the text or a saved summary, once the prompt has %1 in the place of %2."),
                MAY_USE.use_book_text.place, instead_of),
            rows = {
                { text = _("Change the prompt"), run = function() set(with_place) end },
                { text = _("Leave the prompt as it is"), run = function() set() end },
            },
            back = back,
        })
        return
    end
    set()
end

--- The menus the action stands in: a tick for each, counted at once.
function ActionEditor:showMenus()
    if self.action.enabled == false then
        UIManager:show(InfoMessage:new{ text = _("Turn the action on first: while it is off it stands in no menu.") })
        return
    end
    local rows = {}
    for _idx, place in ipairs(self:_places()) do
        local function label()
            local name = place.note and T(_("%1 (%2)"), place.name, place.note) or place.name
            return (place.is() and "☑ " or "☐ ") .. name
        end
        rows[#rows + 1] = { id = place.id, text = label(), stays = true, run = function(dialog)
            place.toggle()
            WindowButtons.relabel(dialog, place.id, label())
            self:_refresh()
        end }
    end
    self:_popup({ title = T(_("%1: in which menus?"), self.action.text), rows = rows, last = _("Close") })
end

--- The window an answer opens in, and whether the Minimal Popup comes first.
--- An action from custom_actions.lua has its window from that file; the tick
--- is the reader's own setting.
function ActionEditor:showWindows()
    local state, choices, about = self.state, {}, nil
    local key, ticked = self:_popupTick()
    if self.fixed and not key then return self:_sayFixed() end
    for _idx, window in ipairs(windows()) do
        local id = window.id
        if windowOf(state) == id then about = window.about end
        if not self.fixed then
            choices[#choices + 1] = { text = window.text, is = function(s) return windowOf(s) == id end, set = function(s)
                s.translate_view = id == "translate" or nil
                s.dictionary_view = id == "dictionary" or nil
                s.compact_view = id == "compact" or nil
                s.minimal_buttons = s.dictionary_view or s.compact_view
            end }
        end
    end
    if key then
        if #choices > 0 then choices[#choices + 1] = {} end
        local off = Constants.minimalPopupMode(self:_features()) == "off"
        choices[#choices + 1] = {
            text = (ticked and "☑ " or "☐ ") .. (off and _("Minimal Popup first (it is off in Settings)") or _("Minimal Popup first")),
            run = function()
                self.plugin:_toggleActionList(key, self.action.id)
                self:_refresh()
                self:showWindows()
            end,
        }
        if ticked and not off then
            about = _("First the small popup at your selection; this window where more is wanted.")
        end
    end
    self:_choose("window", T(_("Where %1 opens its answer"), self.action.text) .. "\n" .. about, choices, nil, _("Close"))
end

-- ============================================================
-- The model: one list for the provider, the model and the speed
-- ============================================================

function ActionEditor:showModels()
    local plugin, features, state = self.plugin, self:_features(), self.state
    local RunOptions = require("koassistant.request.run_options")
    local function choice(text, provider, model, tier)
        return { text = text,
            is = function(s) return s.provider == provider and s.model == model and speedOf(s) == tier end,
            set = function(s) s.provider, s.model, s.model_tier = provider, model, tier end }
    end
    local choices, tier, listed = { choice(self:_follows("model")) }, speedOf(state), false
    -- The speeds the reader's provider has a model for (a switch in Settings turns
    -- them off for every action)
    local speeds_count = features.use_action_tiers ~= false
    for _idx, t in ipairs(speeds_count and { "ultrafast", "fast", "standard", "flagship", "frontier" } or {}) do
        local model = speedModel(plugin, t)
        if model then
            choices[#choices + 1] = choice(speedText(t, model), nil, nil, t)
            listed = listed or t == tier
        end
    end
    -- The favorites (B345), of any provider with a key; a long press as in every list of models
    local favorites, is_favorite = {}, false
    local filter = plugin:hasAnyRealApiKey()
    for _idx, f in ipairs(RunOptions.favoriteModels(features)) do
        if not filter or plugin:isProviderConfigured(f.provider) then
            local row = choice(RunOptions.FAVORITE_MARK .. modelName(plugin, f.provider, f.model), f.provider, f.model)
            -- (a speed beside a model counts for nothing)
            row.is = function(s) return s.provider == f.provider and s.model == f.model end
            row.hold = function()
                require("koassistant.ui.provider_pages").holdModel(plugin, f.provider, f.model,
                    function() self:showModels() end)
            end
            favorites[#favorites + 1] = row
            is_favorite = is_favorite or row.is(state)
        end
    end
    -- What the action has now, where none of these is it
    if state.provider and not is_favorite then
        choices[#choices + 1] = choice(state.model and modelName(plugin, state.provider, state.model)
            or ActionEditor.modelText(state, features, plugin), state.provider, state.model, tier)
    elseif tier and not listed and not state.provider then
        local model = _("switched off in Settings")
        if speeds_count then model = speedModel(plugin, tier) end
        choices[#choices + 1] = choice(speedText(tier, model), nil, nil, tier)
    end
    if #favorites > 0 then
        choices[#choices + 1] = {}
        for _idx, row in ipairs(favorites) do choices[#choices + 1] = row end
    end
    choices[#choices + 1] = { text = _("Another Model…"), run = function() self:_showAllModels() end }
    self:_choose("model", T(_("Model for %1"), self.action.text), choices)
end

-- Every provider and its models
function ActionEditor:_showAllModels()
    local state = self.state
    require("koassistant.ui.dialogs").pickProviderModel({
        plugin = self.plugin,
        current = state.provider and { provider = state.provider, model = state.model } or nil,
        no_favorites = true,  -- (they stand on the list this one is opened from)
        any_model = true,     -- a provider's default model, and one typed by its name
        on_pick = function(provider, model)
            state.provider, state.model, state.model_tier = provider, model, nil
            self:_store()
        end,
        on_cancel = function() self:showModels() end,
    })
end

-- ============================================================
-- Reasoning: one level for every provider, or each one's own
-- ============================================================

-- A pick here is the whole of the action's reasoning: the fields from before
-- reasoning_config would still count beside an empty one
local function setReasoning(state, config)
    state.reasoning_config = config
    state.extended_thinking, state.thinking_budget = nil, nil
end

function ActionEditor:showReasoning()
    local ReasoningPrefs = require("koassistant.request.reasoning_prefs")
    -- (what the action says, in the page's own words: the choice with the same
    -- words is the one; `shown` = more than those)
    local function choice(text, config, shown)
        return { text = shown or text, is = function(s) return ActionEditor.reasoningText(s) == text end, set = function(s)
            -- (what a built-in ships with, in the words it ships them in: no change of it)
            if self.base and ActionEditor.reasoningText(self.base) == text then config = self.base.reasoning_config end
            setReasoning(s, config)
        end }
    end
    local choices = {
        choice(follows(), nil, self:_follows("reasoning")),
        choice(_("Off"), "off"),
        choice(ReasoningPrefs.effortLabel("low"), { default = { effort = "low" } }),
        choice(ReasoningPrefs.effortLabel("medium"), { default = { effort = "medium" } }),
        choice(ReasoningPrefs.effortLabel("high"), { default = { effort = "high" } }),
    }
    local now, listed = ActionEditor.reasoningText(self.state), false
    for _idx, c in ipairs(choices) do listed = listed or c.is(self.state) end
    if not (listed or byProvider(self.state.reasoning_config)) then
        -- (from an older version, or from a file: On, a number of tokens, another level)
        choices[#choices + 1] = { text = now, is = function(s) return ActionEditor.reasoningText(s) == now end,
            run = function() end }
    end
    choices[#choices + 1] = { text = _("By provider…"),
        is = function(s) return byProvider(s.reasoning_config) end,
        run = function() self:showReasoningByProvider() end }
    self:_choose("reasoning", T(_("Reasoning for %1\nHow long the model thinks before it answers."), self.action.text), choices)
end

-- What every provider gets that has no value of its own (nil = the reader's setting)
local function reasoningForAll(state)
    local config = state.reasoning_config
    if type(config) == "table" then return config.default end
    if config ~= nil then return config == "off" and config or nil end
    if state.extended_thinking == "off" then return "off" end
    if state.extended_thinking == "on" then return { budget = state.thinking_budget } end
end

-- One provider's own value (nil = none, false = off, true or a table = on)
local function reasoningOf(state, provider)
    local config = state.reasoning_config
    if type(config) == "table" then return config[provider] end
end

local function sameReasoning(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    return a.effort == b.effort and a.level == b.level and a.budget == b.budget
end

-- Stores one provider's value; what holds for all of them stays. A table that
-- names nothing any more is no choice at all.
function ActionEditor:_setReasoningOf(provider, value)
    local config = self.state.reasoning_config
    if type(config) ~= "table" then config = { default = reasoningForAll(self.state) } end
    config[provider] = value
    setReasoning(self.state, next(config) ~= nil and config or nil)
    return self:_store()
end

-- The words for a provider with no value of its own
function ActionEditor:_restText()
    local all = reasoningForAll(self.state)
    return (ActionEditor.reasoningText({ reasoning_config = all ~= nil and { default = all } or nil }))
end

-- The providers a value can be set for. `switch` = on or off alone; `off` = its
-- levels and off; neither = it always reasons, at one of its levels. The first
-- three have a list of their own.
local function reasoningProviders()
    return {
        { id = "anthropic", text = _("Anthropic: "), show = "showAnthropicReasoning" },
        { id = "openai", text = _("OpenAI: "), show = "showOpenAIReasoning" },
        { id = "gemini", text = _("Gemini: "), show = "showGeminiReasoning" },
        { id = "deepseek", text = _("DeepSeek: "), title = _("DeepSeek Thinking"), switch = true },
        { id = "zai", text = _("Z.AI: "), title = _("Z.AI Thinking"), switch = true },
        { id = "openrouter", text = _("OpenRouter: "), title = _("OpenRouter Reasoning"), off = true },
        { id = "requesty", text = _("Requesty: "), title = _("Requesty Reasoning"), off = true },
        { id = "sambanova", text = _("SambaNova: "), title = _("SambaNova Thinking"), switch = true },
        { id = "xai", text = _("xAI: "), title = _("xAI Reasoning Effort") },
        { id = "perplexity", text = _("Perplexity: "), title = _("Perplexity Reasoning Effort") },
        { id = "groq", text = _("Groq: "), title = _("Groq Reasoning Effort") },
        { id = "together", text = _("Together: "), title = _("Together Reasoning Effort") },
        { id = "fireworks", text = _("Fireworks: "), title = _("Fireworks Reasoning Effort") },
        { id = "a2agent", text = _("A2Agent: "), title = _("A2Agent Reasoning"), off = true },
        { id = "opencode", text = _("OpenCode Zen: "), title = _("OpenCode Zen Reasoning"), off = true },
        { id = "opencode_go", text = _("OpenCode Go: "), title = _("OpenCode Go Reasoning"), off = true },
        { id = "nanogpt", text = _("NanoGPT: "), title = _("NanoGPT Reasoning"), off = true },
    }
end

-- What a provider's row says of its value
function ActionEditor:_reasoningStatus(provider)
    local value = reasoningOf(self.state, provider)
    if value == nil then return self:_restText() end
    if value == false then return _("OFF") end
    local parts = {}
    if type(value) == "table" then
        local claude = provider == "anthropic"
        if value.effort then parts[#parts + 1] = (claude and _("adaptive: ") or "") .. value.effort end
        if value.level then parts[#parts + 1] = value.level end
        if value.budget then parts[#parts + 1] = claude and T(_("%1 tokens"), value.budget) or value.budget end
    end
    return #parts > 0 and _("ON (") .. table.concat(parts, ", ") .. ")" or _("ON")
end

function ActionEditor:showReasoningByProvider()
    -- two to a line, the first alone (its values are the longest)
    local rows, line = {}, nil
    for i, p in ipairs(reasoningProviders()) do
        local cell = { text = p.text .. self:_reasoningStatus(p.id), run = function()
            self[p.show or "showReasoningLevels"](self, p)
        end }
        if line and #line == 1 and i > 2 then
            line[2] = cell
        else
            line = { cell }
            rows[#rows + 1] = line
        end
    end
    self:_popup({ title = T(_("Reasoning for %1, by provider"), self.action.text), rows = rows, last = _("Close") })
end

-- One provider's own list. `rows` = { words, value } each, or a row as _choose
-- takes it; above them: no value of its own.
function ActionEditor:_pickReasoningOf(provider, title, rows)
    local function back() self:showReasoningByProvider() end
    local function choice(text, value)
        return { text = text,
            is = function(s) return sameReasoning(reasoningOf(s, provider), value) end,
            run = function() if self:_setReasoningOf(provider, value) then back() end end }
    end
    local out = { choice(T(_("As for the others: %1"), self:_restText()), nil) }
    for _idx, row in ipairs(rows) do out[#out + 1] = row.text and row or choice(row[1], row[2]) end
    self:_choose(nil, title, out, back)
end

function ActionEditor:showReasoningLevels(p)
    local rows = {}
    if p.switch or p.off then rows[1] = { _("OFF"), false } end
    if p.switch then
        rows[2] = { _("ON"), true }
    else
        for _idx, effort in ipairs(ModelConstraints.reasoning_defaults[p.id].effort_options) do
            rows[#rows + 1] = { effort:sub(1, 1):upper() .. effort:sub(2) .. _(" effort"), { effort = effort } }
        end
    end
    self:_pickReasoningOf(p.id, p.title, rows)
end

function ActionEditor:showOpenAIReasoning()
    self:_pickReasoningOf("openai", _("OpenAI Reasoning"), {
        { _("OFF"), false },
        { _("Low effort"), { effort = "low" } },
        { _("Medium effort"), { effort = "medium" } },
        { _("High effort"), { effort = "high" } },
        { _("Extra High effort (5.2+)"), { effort = "xhigh" } },
    })
end

-- A level for Gemini 3, a budget for Gemini 2.5
function ActionEditor:showGeminiReasoning()
    self:_pickReasoningOf("gemini", _("Gemini Thinking"), {
        { _("OFF (disable thinking)"), false },
        { _("Level: Low"), { level = "low" } },
        { _("Level: Medium"), { level = "medium" } },
        { _("Level: High"), { level = "high" } },
        { _("Budget: Dynamic"), { budget = "dynamic" } },
        { _("Budget: Low"), { budget = "low" } },
        { _("Budget: Medium"), { budget = "medium" } },
        { _("Budget: High"), { budget = "high" } },
        { _("Budget: Max"), { budget = "max" } },
    })
end

-- A Claude's two dials stand side by side: an effort for the models that
-- decide themselves when to think, a budget for the ones that take a number
function ActionEditor:showAnthropicReasoning()
    local function dial(key, text, show)
        return { text = text, run = function() show(self) end, is = function(s)
            local value = reasoningOf(s, "anthropic")
            return type(value) == "table" and value[key] ~= nil
        end }
    end
    self:_pickReasoningOf("anthropic", _("Anthropic Reasoning"), {
        { _("OFF"), false },
        dial("effort", _("Adaptive (set effort)..."), self.showAnthropicEffort),
        dial("budget", _("Extended (set budget)..."), self.showAnthropicBudget),
    })
end

-- Sets one of the two, and leaves the other as it is
function ActionEditor:_setAnthropic(key, value)
    local now = reasoningOf(self.state, "anthropic")
    local new = type(now) == "table" and { effort = now.effort, budget = now.budget } or {}
    new[key] = value
    return self:_setReasoningOf("anthropic", next(new) ~= nil and new or nil)
end

function ActionEditor:showAnthropicEffort()
    local defaults = ModelConstraints.reasoning_defaults.anthropic_adaptive
    local function back() self:showReasoningByProvider() end
    local function choice(text, effort)
        return { text = text, is = function(s)
            local value = reasoningOf(s, "anthropic")
            return (type(value) == "table" and value.effort or nil) == effort
        end, run = function() if self:_setAnthropic("effort", effort) then back() end end }
    end
    local choices = { choice(T(_("As for the others: %1"), self:_restText()), nil) }
    -- (every level there is: the request checks which of them the model takes)
    for _idx, effort in ipairs(defaults.effort_options_opus) do
        local row = choice(effort:sub(1, 1):upper() .. effort:sub(2), effort)
        if effort == "max" or effort == "xhigh" then row.note = _("top-tier models only") end
        choices[#choices + 1] = row
    end
    self:_choose(nil, _("Adaptive Thinking Effort"), choices, back)
end

function ActionEditor:showAnthropicBudget()
    local defaults = ModelConstraints.reasoning_defaults.anthropic
    local now = reasoningOf(self.state, "anthropic")
    UIManager:show(SpinWidget:new{
        title_text = _("Thinking Budget"),
        info_text = T(_("Token budget for extended thinking.\nHigher = more complex reasoning.\nRange: %1 - %2"),
            defaults.budget_min, defaults.budget_max),
        value = type(now) == "table" and now.budget or defaults.budget,
        value_min = defaults.budget_min,
        value_max = defaults.budget_max,
        value_step = defaults.budget_step,
        default_value = defaults.budget,
        ok_always_enabled = true,
        callback = function(spin) self:_setAnthropic("budget", spin.value) end,
        -- Every way out (Set, Cancel, a tap outside) returns to the list:
        -- KOReader runs this on each close, after the button's own function (B360)
        close_callback = function() self:showReasoningByProvider() end,
    })
end

-- ============================================================
-- An own action's name, its line and what it works on
-- ============================================================

function ActionEditor:showName()
    self:_type({ title = _("Name"), hint = _("What its button says") }, self.action.text, function(text)
        self.state.text = text
        self:_store()
    end)
end

function ActionEditor:showDescription()
    self:_type({ title = T(_("%1: description"), self.action.text), hint = _("What it does, in a sentence for yourself"),
        newlines = true, empty = true }, self.state.description, function(text)
        self.state.description = text ~= "" and text or nil
        self:_store()
    end)
end

-- The four places, and the two or three together that an action has already
-- (a copy of a built-in's)
local function contextsFor(context)
    local out, listed = Constants.getAllContexts(), false
    for _idx, c in ipairs(out) do listed = listed or c == context end
    if context and not listed then out[#out + 1] = context end
    return out
end

function ActionEditor:showContexts()
    local choices = {}
    for _idx, context in ipairs(contextsFor(self.action.context)) do
        choices[#choices + 1] = {
            text = ActionEditor.worksOn(context),
            is = function(s) return s.context == context end,
            run = function() self:_setContext(context) end,
        }
    end
    self:_choose("context", T(_("What %1 works on"), self.action.text), choices)
end

-- (whether it is on, and whether KOReader's gestures offer it, is kept beside
-- the place it works in: both go along)
function ActionEditor:_setContext(context)
    local was, manager, service = self.action, self.manager, self.service
    if context == was.context then return end
    local off, gesture = was.enabled == false, manager:isGestureEnabled(was)
    if off then service:setActionEnabled(was.context, was.id, true) end
    if gesture then manager:setGestureEnabled(was, false) end
    self.state.context = context
    if not self:_store() then return end
    if off then service:setActionEnabled(context, was.id, false) end
    if gesture then manager:setGestureEnabled(self.action, true) end
    if off or gesture then self:_refresh() end
end

-- ============================================================
-- The prompt
-- ============================================================

-- The placeholders, each with the contexts that fill it in
local function placeholderList()
    local in_a_book, of_books = { "highlight", "book" }, { "book", "library" }
    return {
        { "{highlighted_text}", _("Selected Text"), { "highlight" } },
        { "{user_input}", _("Typed Input"), { "highlight", "book", "library", "general" } },
        { "{title}", _("Book Title"), in_a_book },
        { "{author}", _("Author Name"), in_a_book },
        { "{author_clause}", _("Author Clause"), in_a_book },
        { "{type}", _("What the Text Is (book, paper…)"), in_a_book },
        { "{count}", _("Book Count"), { "library" } },
        { "{books_list}", _("Books List"), { "library" } },
        { "{translation_language}", _("Translation Language"), { "highlight", "book", "library", "general" } },
        -- What is read from the book and from the reader's data (each needs its switch)
        { "{reading_progress}", _("Reading Progress (%)"), in_a_book },
        { "{progress_decimal}", _("Progress (0.0-1.0)"), in_a_book },
        { "{page_number}", _("Page Number"), in_a_book },
        { "{page_text_section}", _("Current Page Text (with label)"), in_a_book },
        { "{page_text}", _("Current Page Text (raw)"), in_a_book },
        { "{document_context_section}", _("Book Text as Picked"), in_a_book },
        { "{book_text_section}", _("Book Text (with label)"), in_a_book },
        { "{book_text}", _("Book Text (raw)"), in_a_book },
        { "{highlights_section}", _("Highlights (with label)"), in_a_book },
        { "{highlights}", _("Highlights (raw)"), in_a_book },
        { "{annotations_section}", _("Annotations (with label)"), in_a_book },
        { "{annotations}", _("Annotations (raw)"), in_a_book },
        { "{chapter_title}", _("Current Chapter"), in_a_book },
        { "{chapters_read}", _("Chapters Read Count"), in_a_book },
        { "{time_since_last_read}", _("Time Since Last Read"), in_a_book },
        { "{notebook_section}", _("Notebook (with label)"), in_a_book },
        { "{notebook}", _("Notebook (raw)"), in_a_book },
        { "{full_document_section}", _("Full Document (with label)"), in_a_book },
        { "{full_document}", _("Full Document (raw)"), in_a_book },
        -- The reader's books: the list of them, and what KOReader's statistics say
        { "{library_section}", _("Your Library (with label)"), of_books },
        { "{library}", _("Your Library (raw)"), of_books },
        { "{deep_reads_section}", _("Books Read Extensively"), of_books },
        { "{recently_finished_section}", _("Books Finished Lately"), of_books },
        { "{stalled_section}", _("Books Not Gone Back To"), of_books },
        { "{briefly_started_section}", _("Books Opened Briefly"), of_books },
        -- Saved results
        { "{xray_cache_section}", _("X-Ray Cache (with label)"), in_a_book },
        { "{xray_cache}", _("X-Ray Cache (raw)"), in_a_book },
        { "{analyze_cache_section}", _("Analysis Cache (with label)"), in_a_book },
        { "{analyze_cache}", _("Analysis Cache (raw)"), in_a_book },
        { "{summary_cache_section}", _("Summary Cache (with label)"), in_a_book },
        { "{summary_cache}", _("Summary Cache (raw)"), in_a_book },
        { "{surrounding_context_section}", _("Surrounding Context (with label)"), { "highlight" } },
        { "{surrounding_context}", _("Surrounding Context (raw)"), { "highlight" } },
        -- This action's own recent answers (action_history_plan.md; it needs saved chats)
        { "{previous_results_section}", _("Previous Results of This Action (with label)"), { "general" } },
        { "{previous_results}", _("Previous Results of This Action (raw)"), { "general" } },
    }
end

-- (what a prompt that was just written has switched on, by the rows' names)
local function sayOn(names)
    if names then
        UIManager:show(InfoMessage:new{ text = T(_("Switched on, since the prompt asks for it: %1."), names) })
    end
end

--- The box a prompt is written in: the whole screen.
---   words    title, leave = the first button's words (it asks before it drops
---            what was typed), save = the last one's; wrong = function(text), why
---            this text cannot be saved, or nil
---   text     what stands in it
---   leave    where the first button leads (nil = the page below); gets the text
---   save     gets the text
---   original a built-in's default text, a tap away; nil = there is none
function ActionEditor:_promptBox(words, text, leave, save, original)
    local state, dialog = self.state, nil
    local function out(run)
        local now = dialog:getInputText() or ""
        UIManager:close(dialog)
        if run then run(now) end
    end
    local function insert()
        local rows, listed, now = {}, {}, dialog:getInputText() or ""
        local function add(name, placeholder)
            rows[#rows + 1] = { text = name .. "  →  " .. placeholder, run = function()
                -- (at the cursor; KOReader before v2024.07 has the box's own function alone)
                if dialog.addTextToInput then
                    dialog:addTextToInput(placeholder)
                else
                    dialog._input_widget:addChars(placeholder)
                end
                dialog:onShowKeyboard()
            end }
        end
        local list = placeholderList()
        for _idx, p in ipairs(list) do listed[p[1]] = true end
        -- What only the default has, once it is gone from the text: first
        for placeholder in (original or ""):gmatch("{[%w_]+}") do
            if not listed[placeholder] and not now:find(placeholder, 1, true) then
                listed[placeholder] = true
                add(_("From the default prompt"), placeholder)
            end
        end
        for _idx, p in ipairs(list) do
            for _j, context in ipairs(p[3]) do
                if Constants.contextIncludes(state.context, context) then
                    add(p[2], p[1])
                    break
                end
            end
        end
        self:_popup({ title = _("Insert Placeholder"), rows = rows, back = function() dialog:onShowKeyboard() end })
    end
    local buttons = {
        { text = words.leave, id = "close", callback = function()
            if leave or (dialog:getInputText() or "") == text then
                out(leave)
                return
            end
            UIManager:show(ConfirmBox:new{
                text = _("Leave without saving what you changed?"),
                ok_text = _("Leave"),
                ok_callback = function() out() end,
            })
        end },
        { text = _("Insert..."), opens_menu = true, callback = insert },
        { text = words.save, callback = function()
            local now = dialog:getInputText() or ""
            local wrong = not now:find("%S") and _("Action prompt cannot be empty")
                or words.wrong and words.wrong(now)
            if wrong then
                UIManager:show(InfoMessage:new{ text = wrong })
                return
            end
            out(save)
        end },
    }
    if original then
        table.insert(buttons, 2, { text = _("Default Prompt"), opens_menu = true, callback = function()
            self:_showOriginal(dialog, text, original)
        end })
    end
    dialog = InputDialog:new(WindowButtons.longTextBox{
        title = words.title,
        input = text,
        input_hint = _("What should the AI do?"),
        buttons = WindowButtons.overKeyboard({ buttons }, function() return dialog end),
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- A built-in's default text, over the box with the reader's own; Use Default Prompt
-- puts it back into the box, where Save makes it count (`saved` = what the box
-- opened with)
function ActionEditor:_showOriginal(dialog, saved, original)
    -- (seen now, so the page stops saying that it has changed)
    if self.original_changed then
        self.state.prompt_from = nil
        self:_store()
    end
    local viewer
    local function back() dialog:onShowKeyboard() end
    local function put()
        UIManager:close(viewer)
        dialog:setInputText(original, nil, true)  -- (from its first line)
        back()
    end
    local typed = dialog:getInputText() or ""
    local buttons = {
        { text = _("Close"), id = "close", callback = function()
            UIManager:close(viewer)
            back()
        end },
        -- (grey while the default is what stands in the box)
        { text = _("Use Default Prompt"), enabled = typed ~= original, callback = function()
            if typed == saved then
                put()
                return
            end
            UIManager:show(ConfirmBox:new{
                text = _("Put the default prompt in place of what you typed? What you typed has not been saved."),
                ok_text = _("Use Default Prompt"),
                ok_callback = put,
            })
        end },
    }
    -- What else the action sends by default, and no longer with an edited prompt
    local text = original
    if self.shipped.doi_prompt then
        text = _("For a paper it sends another text. An edited prompt is used for both.") .. "\n\n" .. text
    elseif self.shipped.update_prompt then
        text = _("Once you have read on, another text brings the saved result up to date. An edited prompt is used for both.") .. "\n\n" .. text
    end
    viewer = require("ui/widget/textviewer"):new{
        title = T(_("%1: default prompt"), self.action.text),
        text = text,
        buttons_table = { buttons },
        close_callback = back,
    }
    UIManager:show(viewer)
end

function ActionEditor:showPrompt()
    local text, original = self:_promptText(), nil
    if self.shipped and not ActionFields.promptIsFixed(self.shipped) then original = self.base.prompt end
    if self.own or original then
        self:_promptBox({ title = T(_("%1: prompt"), self.action.text), leave = _("Cancel"), save = _("Save"),
            wrong = self.action.interactive_quiz and function(new)
                -- (the plugin reads the answer: how it is to be written stands in there)
                if not new:find("{quiz_instructions}", 1, true) then
                    return T(_("The quiz needs %1 in its prompt: it says how the questions are to be written down, so that they can be asked one by one. Insert... has it."),
                        "{quiz_instructions}")
                end
            end or nil }, text, nil,
            function(new)
                if new == text then return end
                local names = self:_newPrompt(new)
                if self:_store() then sayOn(names) end
            end, original)
        return
    end
    -- One that is put together from settings says so, and what this one is
    local action, note = self.action, nil
    if action.id == "image_words" then
        note = _("The lines about the book are there only when you ask from a book.")
    elseif action.id == "image_gen" then
        note = _("Book title/author and surrounding text are included only when available for the request.")
    elseif action.cache_as_xray then
        note = _("An X-Ray's prompt is put together from your X-Ray settings. This is how it reads with the default settings.")
    end
    UIManager:show(require("ui/widget/textviewer"):new{
        title = T(_("%1: prompt"), action.text),
        text = note and note .. "\n\n" .. text or text,
    })
end

-- ============================================================
-- The page's own menu
-- ============================================================

function ActionEditor:showMenu()
    local IconMenu = require("koassistant.ui.icon_menu")
    local action, rows = self.action, {}
    if not action.no_duplicate then
        rows[1] = { text = _("Duplicate"), callback = function() self:duplicate() end }
    end
    if self.own then
        rows[#rows + 1] = { text = _("Delete…"), callback = function() self:delete() end }
    elseif self.shipped and not action.local_handler then
        rows[#rows + 1] = { text = _("Reset All to Default…"), enabled = next(self.changed) ~= nil,
            callback = function() self:reset() end }
    end
    IconMenu.show(self.menu, rows, self.plugin)
end

--- A copy of an action, as the reader's own, with its page open.
--- @param opts table|nil as for `open`
function ActionEditor.openCopy(manager, action, opts)
    local service = manager.plugin.action_service
    local id = manager:duplicateAction(service and service:getAction(nil, action.id) or action)
    local copy = id and service:getAction(nil, id)
    if copy then return ActionEditor.open(manager, copy, opts) end
end

-- (the copy's page takes this one's place)
function ActionEditor:duplicate()
    self.gone = true
    UIManager:close(self.menu)
    ActionEditor.openCopy(self.manager, self.action, { on_close = self.on_close, changed = true })
end

function ActionEditor:delete()
    UIManager:show(ConfirmBox:new{
        text = T(_("Delete %1?"), self.action.text),
        ok_text = _("Delete"),
        ok_callback = function()
            self.manager:deletePrompt(self.action)
            self.dirty = true
            self:close()
        end,
    })
end

function ActionEditor:reset()
    self.manager:resetBuiltinOverride(self.action, function() self:_refresh() end)
end

-- ============================================================
-- A new action
-- ============================================================

-- What a new action works on that is made from a menu's own list: what that
-- menu is for (selected text in the ones that are not here)
local WORKS_ON_IN = { input_book = "book", input_book_filebrowser = "book", file_browser = "book",
    input_library = "library", general = "general" }

--- Its name and what it works on, then its prompt; then it is there, and its
--- page opens. It stands in no menu by itself: the page's In menus puts it there.
--- @param opts table|nil { place = the menu whose own list it is made from (an id
---   of _places): it stands in that one at once, and from the dictionary popup's
---   it is a dictionary action; on_close = as for `open` }
function ActionEditor.create(manager, opts)
    local place = opts and opts.place
    local self = setmetatable({
        manager = manager,
        plugin = manager.plugin,
        service = manager.plugin.action_service,
        place = place,
        on_close = opts and opts.on_close,
        state = { text = "", prompt = "", context = WORKS_ON_IN[place] or "highlight", include_book_context = true,
            dictionary_action = place == "dictionary" or nil },
    }, ActionEditor)
    self:_askName()
    return self
end

function ActionEditor:_askName()
    local state, dialog = self.state, nil
    local function worksOn() return T(_("Works on: %1 ▾"), ActionEditor.worksOn(state.context)) end
    local function pickContext()
        local rows = {}
        for _idx, context in ipairs(contextsFor(state.context)) do
            rows[#rows + 1] = {
                text = (context == state.context and "● " or "○ ") .. ActionEditor.worksOn(context),
                run = function()
                    state.context = context
                    WindowButtons.relabel(dialog.button_table, "works_on", worksOn())
                    dialog:onShowKeyboard()
                end,
            }
        end
        self:_popup({ title = _("What it works on"), rows = rows, back = function() dialog:onShowKeyboard() end })
    end
    dialog = InputDialog:new{
        title = _("New action"),
        input = state.text,
        input_hint = _("What its button says"),
        buttons = WindowButtons.overKeyboard({
            { { text = worksOn(), id = "works_on", opens_menu = true, callback = pickContext } },
            {
                { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                { text = _("Prompt →"), is_enter_default = true, callback = function()
                    local name = dialog:getInputText() or ""
                    if not name:find("%S") then
                        UIManager:show(InfoMessage:new{ text = _("Give it a name first: it is what its button says.") })
                        return
                    end
                    state.text = name
                    UIManager:close(dialog)
                    self:_askPrompt()
                end },
            },
        }, function() return dialog end),
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function ActionEditor:_askPrompt()
    local state = self.state
    self:_promptBox({ title = T(_("%1: prompt"), state.text), leave = _("← Back"), save = _("Create") }, state.prompt,
        function(text)
            state.prompt = text
            self:_askName()
        end,
        function(text)
            state.prompt = text
            -- (it may have been given something else to work on than that menu's)
            if not Constants.contextIncludes(state.context, "highlight") then state.dictionary_action = nil end
            local names = namesOf(ActionFields.followPrompt(state, nil))
            self.action = self.service:getAction(nil, self.service:addUserAction(ActionFields.merge(nil, state)))
            for _idx, place in ipairs(self:_places()) do
                if place.id == self.place and not place.is() then place.toggle() end
            end
            self.manager:refreshMenu()
            ActionEditor.open(self.manager, self.action, { on_close = self.on_close })
            sayOn(names)
        end)
end

return ActionEditor
