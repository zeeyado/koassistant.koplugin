--[[
koassistant/ui/action_hold.lua - the long press of an action's button, wherever
that button stands (docs/long_press_and_settings_plan.md; backlog B122, B1077):
the highlight menu, a picture's menu, the input window, a panel, the dictionary
windows, the file browser's menu and the menu of a selection inside a window.

What it shows is drawn by koassistant/ui/hold_window.lua, the window of every long
press: the action's name; one sentence, what it does (`about` of a built-in); under it
what the reader has on and this action does not take; the ways to run it once another
way (run_options.lua); then, under the double line, the settings of what it runs
(`settings` of a built-in: a page of the Settings menu, or one row of it), Move and
Remove, Gesture… where a gesture can start it, and Edit…, its page (action_editor.lua),
which holds all the rest: the whole description, what it takes, its prompt, Duplicate
and Reset.

The two buttons of these menus that are settings and no actions (Switch model, Quick
Answer) have their tile's window (koassistant/ui/panel_tiles.lua). The long presses of
the toolbar's two buttons that are neither, Send and Attach, are `showSend` and
`showAttach`; its others are BookSettings.showChatDefault's.
]]

local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")
local Constants = require("koassistant.core.constants")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ActionHold = {}

-- Surface id -> the membership pair on action_service + the words used in rows
-- and toasts. "input" is per context (ctx): isInInput/toggleInputAction, and the
-- general dialog's own pair. "panel" is one of the panels: its lists are
-- koassistant/ui/panel_store.lua's, and ctx is { panel = its id, name = its name,
-- tile = the action's tile there }. "toolbar" is the row under the box where the reader
-- types: its buttons are no actions, but they are moved and taken off the same way.
ActionHold.SURFACES = {
    highlight     = { is_in = "isInHighlightMenu",   toggle = "toggleHighlightMenuAction" },
    dictionary    = { is_in = "isInDictionaryPopup", toggle = "toggleDictionaryPopupAction" },
    file_browser  = { is_in = "isInFileBrowser",     toggle = "toggleFileBrowserAction" },
    -- the menu a text selection gets inside a window (B824)
    selection     = { is_in = "isInSelectionMenu",   toggle = "toggleSelectionMenuAction" },
    input         = {},
    panel         = {},
    toolbar       = {},
}

-- What takes a button off the place it stands in (short: it shares its row with Move)
local REMOVE = {
    highlight = _("Remove from Menu"), file_browser = _("Remove from Menu"), selection = _("Remove from Menu"),
    panel = _("Remove from Panel"), input = _("Remove from Window"), dictionary = _("Remove from Window"),
    toolbar = _("Remove from Toolbar"),
}

-- The row that leads to a page of the Settings menu, by the page's id
local SETTINGS = {
    xray_settings_menu = _("X-Ray Settings…"),
    chapter_quiz_menu = _("Quiz Settings…"),
    web_search_submenu = _("Web Search Settings…"),
    reading_and_library = _("Library Settings…"),
    image_generation_submenu = _("Image Settings…"),
    translate_settings = _("Translate Settings…"),
    dictionary_settings = _("Dictionary Settings…"),
    notebooks = _("Notebook Settings…"),
    select_from_page_settings = _("Select from Page Image Settings…"),
}

function ActionHold.surfaceLabel(surface, ctx)
    if surface == "highlight" then return _("the highlight menu")
    elseif surface == "dictionary" then return _("the dictionary window")
    elseif surface == "panel" then return ctx.name
    elseif surface == "file_browser" then return _("the file browser menu")
    elseif surface == "input" then return _("this window")
    elseif surface == "selection" then return _("the selection menu")
    elseif surface == "toolbar" then return _("the toolbar")
    end
    return nil
end

--- Is the action on the surface right now?
--- @return boolean|nil nil when the surface has no membership
function ActionHold.isOn(plugin, surface, ctx, action_id)
    local action_service = plugin and plugin.action_service
    if not action_service then return nil end
    if surface == "input" then
        if ctx == "general" then return action_service:isInGeneralMenu(action_id) and true or false end
        if not ctx then return nil end
        return action_service:isInInput(ctx, action_id) and true or false
    end
    if surface == "panel" then
        return require("koassistant.ui.panel_store").holds(
            action_service.settings:readSetting("features") or {}, ctx.panel, ctx.tile)
    end
    if surface == "toolbar" then
        local features = action_service.settings:readSetting("features") or {}
        for _idx, id in ipairs(Constants.resolveSessionChips(features.session_chips, features._dismissed_session_chips)) do
            if id == action_id then return true end
        end
        return false
    end
    local spec = ActionHold.SURFACES[surface]
    if not spec or not spec.is_in then return nil end
    return action_service[spec.is_in](action_service, action_id) and true or false
end

--- Flip membership on the surface.
--- @return boolean|nil the new state, nil when nothing was toggled
function ActionHold.toggle(plugin, surface, ctx, action_id)
    local before = ActionHold.isOn(plugin, surface, ctx, action_id)
    if before == nil then return nil end
    local action_service = plugin.action_service
    if surface == "input" then
        if ctx == "general" then
            action_service:toggleGeneralMenuAction(action_id)
        else
            action_service:toggleInputAction(ctx, action_id)
        end
    elseif surface == "panel" then
        local PanelStore = require("koassistant.ui.panel_store")
        PanelStore.change(action_service.settings, function(features)
            PanelStore[before and "take" or "put"](features, ctx.panel, ctx.tile)
        end)
    elseif surface == "toolbar" then
        require("koassistant.ui.prompts_manager"):new(plugin):toggleToolbarButton(action_id)
    else
        local spec = ActionHold.SURFACES[surface]
        action_service[spec.toggle](action_service, action_id)
    end
    return ActionHold.isOn(plugin, surface, ctx, action_id)
end

--- The row about where a button itself stands, right above the foot of its window:
--- [Move | Remove from Menu], or what puts it there where it is not on that menu.
--- @param win table the window (HoldWindow.show)
--- @param o table { surface, ctx, id = the action's or the button's,
---   move = function()|nil (a panel's own), fixed = true: only its order can be changed here,
---   on_change = function(now_on)|nil: the place is to be shown again }
--- @return table|nil a row of buttons; nil: it stands in no menu that can be changed
function ActionHold.place(plugin, win, o)
    local on = ActionHold.isOn(plugin, o.surface, o.ctx, o.id)
    if on == nil or (o.fixed and not on) then return nil end
    local where = ActionHold.surfaceLabel(o.surface, o.ctx)
    local function change()
        win.leave(function()
            local now_on = ActionHold.toggle(plugin, o.surface, o.ctx, o.id)
            if o.on_change then o.on_change(now_on) end
            UIManager:show(require("koassistant.ui.notice"):new{
                text = now_on and T(_("Added to %1"), where) or T(_("Removed from %1"), where),
                timeout = 2,
            })
        end)
    end
    if not on then return { { text = T(_("Add to %1"), where), callback = change } } end
    local row = {}
    local move = o.move
    if not move and require("koassistant.ui.prompts_manager").canMove(o.surface, o.ctx) then
        move = function()
            require("koassistant.ui.prompts_manager"):new(plugin):moveInMenu(o.surface, o.ctx, o.id, o.on_change)
        end
    end
    if move then row[1] = { text = _("Move"), callback = function() win.leave(function() move() end) end } end
    if not o.fixed then row[#row + 1] = { text = REMOVE[o.surface], callback = change } end
    return #row > 0 and row or nil
end

-- A menu's buttons two to a row
local function pairedRows(buttons)
    local rows = {}
    for i = 1, #buttons, 2 do rows[#rows + 1] = { buttons[i], buttons[i + 1] } end
    return rows
end

--- The run buttons: the run options that apply to this action here, then
--- "More models…". Each entry is { label, run = function() }.
--- @param st table|nil RunOptions.stateFor's, where the caller has read it
function ActionHold.runButtons(plugin, action, opts, st)
    local RunOptions = require("koassistant.request.run_options")
    st = st or RunOptions.stateFor(plugin, action, opts)
    local features = (plugin.settings and plugin.settings:readSetting("features")) or {}
    local out = {}
    local list = RunOptions.list(features, { send = opts.send })
    for _idx, b in ipairs(RunOptions.buttons(list, action, st)) do
        local variant, label = b.variant, b.label
        out[#out + 1] = { label = label, run = function() opts.run(variant, label) end }
    end
    out[#out + 1] = {
        label = (st.emoji and "\u{1F916} " or "") .. _("More models…"),
        run = function()
            require("koassistant.ui.dialogs").pickProviderModel({
                plugin = plugin,
                current = st.base,
                -- Opens on the models of the provider a tap would use
                start_provider = st.base.provider,
                only = st.reads,
                on_pick = function(provider, model)
                    -- The pick fills a model spot from now on
                    RunOptions.rememberPick(plugin, provider, model)
                    opts.run({ provider = provider, model = model }, model)
                end,
            })
        end,
    }
    return out
end

-- What a long press on Send stands for: a message that takes Quick from the
-- chip (so the state reads the ⚡ chip) and sets nothing itself
local SEND = { id = "send", accept_quick_answer = true }

--- A long press on Send (input window, Reply box, a saved result's chat box): the model
--- spots, Without reasoning and More models…; the pick applies to this message and the rest of
--- the chat (run_options_plan.md step 3). Quick and web stay on their chips.
--- @param opts table { run = function(variant, label)|nil (nil: nothing typed that could go),
---   base = {provider, model}|nil (the chat's model, for a reply), session = { quick }|nil
---   (the ⚡ chip), picture = true with a picture, on_change = function()|nil: Send stands on
---   the reader's toolbar, and the window that has it is to be shown again }
function ActionHold.showSend(plugin, opts)
    require("koassistant.ui.hold_window").show{
        plugin = plugin, name = _("Send"),
        about = opts.run and _("Sends your message to another model. The chat goes on with it.")
            or _("Sends what you typed. Type a message first."),
        rows = opts.run and function(win)
            local ok, res = pcall(ActionHold.runButtons, plugin, SEND,
                { run = opts.run, base = opts.base, session = opts.session, picture = opts.picture, send = true })
            if not ok then
                logger.warn("KOAssistant: Send run options failed:", res)
                return {}
            end
            local buttons = {}
            for i, b in ipairs(res) do
                buttons[i] = { text = b.label, callback = function() win.leave(b.run) end }
            end
            return pairedRows(buttons)
        end or nil,
        place = opts.on_change and function(win)
            return ActionHold.place(plugin, win, { surface = "toolbar", id = Constants.TOOLBAR_SEND, fixed = true,
                on_change = opts.on_change })
        end or nil,
    }
end

--- A long press on Attach (input window, Reply box): what can be taken along, and what is
--- already.
--- @param menu table Dialogs.showAttachMenu's { open, manage }
--- @param opts table { on_change = function(): the toolbar the button stands on is to be
---   shown again, fixed = true in the Reply box (ActionHold.place) }
function ActionHold.showAttach(plugin, menu, opts)
    require("koassistant.ui.hold_window").show{
        plugin = plugin, name = _("Attach"),
        about = _("Takes something of yours along: a notebook, a chat, a file, an image of the page."),
        rows = function(win)
            local rows = { { { text = _("Attach Something…"), callback = function()
                win.leave(function() menu.open() end)
            end } } }
            local n = require("koassistant.request.attachments").count()
            if n > 0 then
                rows[2] = { { text = T(_("Attached (%1): manage…"), n), callback = function()
                    win.leave(function() menu.manage() end)
                end } }
            end
            return rows
        end,
        place = function(win)
            return ActionHold.place(plugin, win, { surface = "toolbar", id = "attach", fixed = opts.fixed,
                on_change = opts.on_change })
        end,
    }
end

-- The input window's toolbar chips, in their row's order
local CHIPS = { "domain", "web", "tools", "quick", "ctx", "attach", "spoiler" }

--- What ONE action takes of the input window's toolbar chips, and of the
--- settings they stand for wherever else the action is started (B849): what its page
--- says in full and `leavesOut` in one line. The chips describe a typed message; an
--- action follows a chip only where its own definition leaves that open. Each
--- fact is read from what the request's assembly reads, never restated:
---   domain   the reader's domain (the chip's): unless the action leaves it out or
---            names a domain of its own
---   web      the action's own flag beats the chip (always / never); none = the chip
---   tools    a typed message alone. An action that can search the text is asked
---            about it in its own source popup, whatever the chip says, so the
---            chip is in none of the three lists for it; any other action's
---            chat stays free of the search
---   quick    only an action that takes the Quick preset, and never one that saves
---            a result (RunOptions.isModelOnly: the bake refuses it whatever the flag)
---   ctx      the text around the selection, by the rule of the request itself
---            (Actions.effectiveSurroundingContextMode); highlight actions only
---   attach   plain actions (Attachments.skippedBy)
---   spoiler  book and highlight actions, unless the action opts out
--- Pure. `picture`: the run is about a picture of the page, which has no text
--- around it (no word about Ctx then).
--- @return table { follows = { chip ids }, always = { ... }, never = { ... },
---   dict_context = true when the action's own context is the dictionary's,
---   own_domain = the id of the domain the action names for itself }
function ActionHold.chipFacts(action, features, picture)
    local facts = { follows = {}, always = {}, never = {} }
    if type(action) ~= "table" then return facts end
    features = features or {}
    local state = {}
    state.domain = (action.skip_domain or action.domain) and "never" or "follows"
    if action.domain and not action.skip_domain then facts.own_domain = action.domain end
    if action.enable_web_search == true then state.web = "always"
    elseif action.enable_web_search == nil then state.web = "follows"
    else state.web = "never" end
    local context = action.original_context or action.context
    -- (the action's half of "does this run search" and of "does it take
    -- Quick": one function each, the marks' too)
    local ActionService = require("koassistant.prompts.action_service")
    state.quick = ActionService.takesQuick(action) and "follows" or "never"
    state.tools = not ActionService.offersBookSearch(action) and "never" or nil
    if (context == "highlight" or context == "both") and not picture then
        local Actions = require("koassistant.prompts.actions")
        if Actions.effectiveSurroundingContextMode(action, features, nil) then
            state.ctx = "always"
        elseif Actions.effectiveSurroundingContextMode(action, features, "sentence") then
            state.ctx = "follows"
        else
            state.ctx = "never"
        end
        facts.dict_context = Actions.takesWordContext(action) or nil
    end
    state.attach = require("koassistant.request.attachments").skippedBy(action) and "never" or "follows"
    if context == "highlight" or context == "both" or context == "book" then
        state.spoiler = action.skip_spoiler == true and "never" or "follows"
    end
    for _idx, id in ipairs(CHIPS) do
        local list = state[id] and facts[state[id]]
        if list then list[#list + 1] = id end
    end
    return facts
end

-- The most a sentence of the reader's own takes: two lines
local ABOUT_BYTES = 110

--- What an action does, in one sentence: a built-in's own (`about`), else the first one
--- of the description the reader gave it. Nil when there is none.
function ActionHold.about(action)
    if action.about then return action.about end
    local first = require("koassistant.xray.xray_card").firstSentence(action.description)
    if first == "" then return nil end
    local head = require("koassistant.request.scope_resolver").utf8Head(first, ABOUT_BYTES)
    return #head < #first and head .. "…" or head
end

--- What the reader has on and this action does not take, in one line; nil when it takes all
--- of it, as it does while nothing of the kind is on (B762, B849). Its page says what it
--- takes at all. Spoiler Protection and the text around a selection are never named: an
--- action that leaves one of those out has its own handling of it.
--- @param st table RunOptions.stateFor's: what is on (`standing`), the domain's name, and
---   whether this run keeps off the web (an Automatic does not for each)
--- @param opts table|nil ActionHold.show's (surface, picture)
function ActionHold.leavesOut(action, features, st, opts)
    opts = opts or {}
    -- (Google translates with none of them)
    if action.local_handler or action.menu_button or st.engine.current == "machine" then return nil end
    local never, on, names = {}, st.standing, {}
    for _idx, id in ipairs(ActionHold.chipFacts(action, features, opts.picture).never) do never[id] = true end
    if never.domain and on.domain and on.domain ~= action.domain then names[#names + 1] = T(_("Domain (%1)"), st.domain.name) end
    if st.web.never and on.web then names[#names + 1] = _("Web Search") end
    if never.quick and on.quick then names[#names + 1] = _("Quick Answer") end
    -- (what is staged goes with a run from the window it is staged in alone)
    if never.attach and opts.surface == "input" and require("koassistant.request.attachments").count() > 0 then
        names[#names + 1] = _("what you attached")
    end
    return #names > 0 and T(_("Does not use: %1"), table.concat(names, ", ")) or nil
end

--- An action's own page, over whatever is on the screen.
--- @param done function(changed) runs when it is closed
function ActionHold.edit(plugin, action, done)
    require("koassistant.ui.action_editor").open(require("koassistant.ui.prompts_manager"):new(plugin), action,
        { on_close = done })
end

-- The row that leads to the settings of what an action runs: its page of the Settings menu,
-- as the short panel where it has one, or the one row of that menu there is
local function settingsRow(plugin, action, opts, win)
    local id = action.settings
    local item = id and require("koassistant.ui.settings_schema"):getItemById(id)
    if not item then return nil end
    local QuickPanel = require("koassistant.ui.quick_panel")
    if type(item.items) ~= "table" then
        local entry = QuickPanel.entry(plugin, id)
        return entry and QuickPanel.buttons(plugin, entry, win.redraw)
    end
    return { { text = SETTINGS[id], callback = function()
        win.close()
        if QuickPanel.has(plugin, id) then
            plugin:showFeaturePanel(id, { file = opts.book_file, on_close = win.redraw, back = win.redraw })
        else
            plugin:onKOAssistantSettings(id, win.redraw)
        end
    end } }
end

-- The two buttons that stand for a setting, by their handler: the tile whose window they
-- have
local TILES = { model_switch = "model", quick_switch = "quick_answer" }

--- Open the long press of an action's button.
--- @param plugin table The AskGPT instance (action_service, settings)
--- @param action table The action held
--- @param opts table { surface = string|nil, ctx = what else says where it stands (an input
---   context, a panel), on_change = function(now_on)|nil: the place is to be shown again,
---   run = function(variant, label, popup)|nil (the surface runs the action once with a run option;
---   popup = true, with no option: the X-Ray's popup, where a tap opens the X-Ray itself),
---   move = function()|nil (Move, on a panel),
---   session = { quick, web }|nil (input dialog chips), book_file = string|nil (file-browser row),
---   picture = true on the menu of a picture of the page (B085) }
function ActionHold.show(plugin, action, opts)
    opts = opts or {}
    if not action then return end
    if not (plugin and plugin.action_service) then
        return require("koassistant.ui.hold_window").show{
            name = action.text or action.id, about = ActionHold.about(action),
        }
    end
    local function place(win)
        return ActionHold.place(plugin, win, { surface = opts.surface, ctx = opts.ctx, id = action.id,
            move = opts.move, on_change = opts.on_change })
    end
    local function closed(changed)
        if changed and opts.on_change then opts.on_change() end
    end
    local tile = TILES[action.local_handler]
    if tile then
        -- (among what can be done with a pick from a page the model is the one kept for those)
        local for_picks = tile == "model" and opts.picture
        return require("koassistant.ui.panel_tiles").window(plugin, for_picks and "select_from_page" or tile, {
            name = for_picks and _("Model") or nil,
            about = for_picks and _("The AI model for what you pick from a page.") or nil,
            place = place, on_close = closed, back = opts.on_change,
        })
    end

    local KeptSource = require("koassistant.ui.kept_source")
    -- What a tap would run with, read once for each drawing, and what a tap takes of the
    -- book where the reader keeps that (B202)
    local st, source, runs_once
    local GestureTargets = require("koassistant.ui.gesture_targets")
    return require("koassistant.ui.hold_window").show{
        plugin = plugin, name = action.text or action.id,
        about = function()
            local features = plugin.settings:readSetting("features") or {}
            source = KeptSource.holdRows(plugin, action, opts)
            local words, left = ActionHold.about(action), nil
            -- (a failure here must never cost the reader the window)
            local ok, res = pcall(require("koassistant.request.run_options").stateFor, plugin, action, opts)
            st = ok and res or nil
            if ok then
                left = ActionHold.leavesOut(action, features, st, opts)
            else
                logger.warn("KOAssistant: an action's run options failed:", res)
            end
            return words and left and words .. "\n" .. left or words or left
        end,
        rows = function(win)
            local rows = {}
            -- (none for a handler of its own: Generate Image's choices are in the
            -- popup its tap opens, as an action's with a scope popup are)
            if opts.run and st and not action.local_handler then
                local buttons = {}
                for i, b in ipairs(ActionHold.runButtons(plugin, action, opts, st)) do
                    buttons[i] = { text = b.label, callback = function() win.leave(b.run) end }
                end
                rows = pairedRows(buttons)
            end
            runs_once = #rows > 0
            -- Where a tap opens the book's X-Ray itself (as shipped: Settings, X-Ray,
            -- X-Ray Button Opens), its popup stays one long press away
            if opts.run and action.cache_as_xray and plugin:_xrayTapOpens() then
                rows[#rows + 1] = { { text = _("Open the X-Ray popup…"), callback = function()
                    win.leave(function() opts.run(nil, nil, true) end)
                end } }
            end
            -- While a pick of the source is kept, its popup stays one long press away
            if source and source.once then
                rows[#rows + 1] = { { text = source.once.text, callback = function() win.leave(source.once.callback) end } }
            end
            return rows
        end,
        heading = function() return runs_once and _("Run once:") or nil end,
        own = function(win)
            local rows = {}
            if source then
                rows[1] = { { text = source.always.text, callback = function()
                    win.close()
                    source.always.callback(win.redraw)
                end } }
            end
            rows[#rows + 1] = settingsRow(plugin, action, opts, win)
            return rows
        end,
        place = place,
        gesture = GestureTargets.offered() and GestureTargets.forAction(plugin, action) or nil,
        edit = function(changed)
            ActionHold.edit(plugin, action, function(edited) closed(edited or changed) end)
        end,
        on_close = closed,
    }
end

return ActionHold
