--[[
koassistant/ui/action_hold.lua - one long-press menu for every action trigger surface
(docs/action_hold_unification_plan.md, 2026-09-07; backlog B122 / D9).

A hold on an action button used to show the description on some surfaces and
nothing on others, and every add/remove lived in a manager screen under
Settings. Now every surface opens the same small menu: the description, add to
or remove from THIS menu, and the action's own page (action_editor.lua: its
settings, its prompt, every menu it stands in).

Surfaces that can run the action pass `opts.run(variant, label)`: the menu
then opens with run buttons on top (B345, docs/run_options_plan.md), each
running the action once another way (Quick, a model, no reasoning, web), then
a double line, then the rows that change the action for good.

`plan(action, surface, on_surface)` and `layout(rows)` are pure (rows as data,
unit-tested); `show(plugin, action, opts)` renders them as a ButtonDialog.
]]

local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local logger = require("koassistant.core.logger")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ActionHold = {}

-- Surface id -> the membership pair on action_service + the words used in rows
-- and toasts. "input" is per context (ctx): isInInput/toggleInputAction, and the
-- general dialog's own pair. "panel" is one of the panels: its lists are
-- koassistant/ui/panel_store.lua's, and ctx is { panel = its id, name = its name,
-- tile = the action's tile there }.
ActionHold.SURFACES = {
    highlight     = { is_in = "isInHighlightMenu",   toggle = "toggleHighlightMenuAction" },
    dictionary    = { is_in = "isInDictionaryPopup", toggle = "toggleDictionaryPopupAction" },
    file_browser  = { is_in = "isInFileBrowser",     toggle = "toggleFileBrowserAction" },
    -- the menu a text selection gets inside a window (B824)
    selection     = { is_in = "isInSelectionMenu",   toggle = "toggleSelectionMenuAction" },
    input         = {},
    panel         = {},
}

function ActionHold.surfaceLabel(surface, ctx)
    if surface == "highlight" then return _("the highlight menu")
    elseif surface == "dictionary" then return _("the dictionary popup")
    elseif surface == "panel" then return ctx.name
    elseif surface == "file_browser" then return _("the file browser menu")
    elseif surface == "input" then return _("this input dialog")
    elseif surface == "selection" then return _("the selection menu")
    end
    return nil
end

--- Is the action on the surface right now?
--- @return boolean|nil nil when the surface has no membership
function ActionHold.isOn(action_service, surface, ctx, action_id)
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
    local spec = ActionHold.SURFACES[surface]
    if not spec or not spec.is_in then return nil end
    return action_service[spec.is_in](action_service, action_id) and true or false
end

--- Flip membership on the surface.
--- @return boolean|nil the new state, nil when nothing was toggled
function ActionHold.toggle(action_service, surface, ctx, action_id)
    local before = ActionHold.isOn(action_service, surface, ctx, action_id)
    if before == nil then return nil end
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
    else
        local spec = ActionHold.SURFACES[surface]
        action_service[spec.toggle](action_service, action_id)
    end
    return ActionHold.isOn(action_service, surface, ctx, action_id)
end

--- The rows the menu shows, as data.
--- @param action table Action object (source: builtin | ui | config)
--- @param surface string|nil Surface id the reader is holding on
--- @param on_surface boolean|nil Membership right now (nil = no membership here)
--- @return table rows { {id = "membership", on = bool} | {id = "edit"} | {id = "duplicate"} | {id = "reset"} }
function ActionHold.plan(action, surface, on_surface)
    local rows = {}
    if surface and on_surface ~= nil then
        table.insert(rows, { id = "membership", on = on_surface })
    end
    table.insert(rows, { id = "edit" })
    if not action.local_handler and not action.no_duplicate then
        table.insert(rows, { id = "duplicate" })
    end
    if (action.source or "builtin") == "builtin" and action.has_override then
        table.insert(rows, { id = "reset" })
    end
    return rows
end

function ActionHold.rowLabel(row, surface)
    if row.id == "membership" then
        -- (short: it shares its row with Move)
        if surface == "panel" then return _("Remove from Panel") end
        local where = ActionHold.surfaceLabel(surface) or _("this menu")
        return row.on and T(_("Remove from %1"), where) or T(_("Add to %1"), where)
    elseif row.id == "edit" then return _("Edit…")
    elseif row.id == "duplicate" then return _("Duplicate")
    elseif row.id == "reset" then return _("Reset to default")
    end
    return row.id
end

local function toast(text)
    UIManager:show(Notification:new{ text = text, timeout = 2 })
end

--- Run one row.
function ActionHold.run(plugin, action, row, opts)
    local svc = plugin.action_service
    if row.id == "membership" then
        local now_on = ActionHold.toggle(svc, opts.surface, opts.ctx, action.id)
        local where = ActionHold.surfaceLabel(opts.surface, opts.ctx) or _("this menu")
        toast(now_on and T(_("Added to %1"), where) or T(_("Removed from %1"), where))
        if opts.on_change then opts.on_change(now_on) end
        return
    end
    local pm = require("koassistant.ui.prompts_manager"):new(plugin)
    local ActionEditor = require("koassistant.ui.action_editor")
    -- Closing the page leads back here: what was changed there shows
    local function on_close(changed)
        if changed and opts.on_change then opts.on_change() end
    end
    if row.id == "edit" then
        ActionEditor.open(pm, action, { on_close = on_close })
    elseif row.id == "duplicate" then
        ActionEditor.openCopy(pm, action, { on_close = on_close })
    elseif row.id == "reset" then
        pm:resetBuiltinOverride(action)
    end
end

--- Split the manage rows (run_options_plan.md Q1): membership and Edit stay in
--- the menu; duplicate and reset go under "More…". A single folded row is shown
--- directly (a group of one is a detour).
--- @return table primary, table more
function ActionHold.layout(rows)
    local primary, more = {}, {}
    for _idx, r in ipairs(rows) do
        if r.id == "membership" or r.id == "edit" then
            primary[#primary + 1] = r
        else
            more[#more + 1] = r
        end
    end
    if #more == 1 then
        primary[#primary + 1] = more[1]
        more = {}
    end
    return primary, more
end

--- The run buttons: the run options that apply to this action here, then
--- "More models…". Each entry is { label, run = function() }.
function ActionHold.runButtons(plugin, action, opts)
    local RunOptions = require("koassistant.request.run_options")
    local st = RunOptions.stateFor(plugin, action, opts)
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

-- What a long-press on Send stands for: a message that takes Quick from the
-- chip (so the state reads the ⚡ chip) and sets nothing itself
local SEND = { id = "send", accept_quick_answer = true }

--- A long-press on Send (input dialog, reply, artifact chat): the model spots,
--- No reasoning and More models…; the pick applies to this message and the rest
--- of the chat (run_options_plan.md step 3). Quick and web stay on their chips.
--- @param opts table { run = function(variant, label), base = {provider, model}|nil (the chat's
---   model, for a reply), session = { quick }|nil (the ⚡ chip), title = string|nil }
function ActionHold.showSend(plugin, opts)
    local ok, res = pcall(ActionHold.runButtons, plugin, SEND,
        { run = opts.run, base = opts.base, session = opts.session, picture = opts.picture, send = true })
    if not ok then
        logger.warn("KOAssistant: Send run options failed:", res)
        return
    end
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons, row = {}, {}
    for _idx, b in ipairs(res) do
        local rb = b
        table.insert(row, {
            text = rb.label,
            callback = function()
                UIManager:close(dialog)
                rb.run()
            end,
        })
        if #row == 2 then
            table.insert(buttons, row)
            row = {}
        end
    end
    if #row > 0 then table.insert(buttons, row) end
    dialog = ButtonDialog:new{
        title = opts.title,
        title_align = "left",
        width_factor = 0.7,
        buttons = buttons,
    }
    UIManager:show(dialog)
end

local function showMore(plugin, action, rows, opts)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}
    for _idx, row in ipairs(rows) do
        local r = row
        table.insert(buttons, { {
            text = ActionHold.rowLabel(r, opts.surface),
            callback = function()
                UIManager:close(dialog)
                ActionHold.run(plugin, action, r, opts)
            end,
        } })
    end
    dialog = ButtonDialog:new{
        title = action.text or action.id or "",
        title_align = "left",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

-- The input window's toolbar chips, in their row's order
local CHIPS = { "domain", "web", "tools", "quick", "ctx", "attach", "spoiler" }

-- A chip by the name a reader knows it by (the domain chip shows the domain's own name)
local function chipName(id)
    if id == "domain" then return _("your domain")
    elseif id == "web" then return _("Web")
    elseif id == "tools" then return _("Text Search")
    elseif id == "quick" then return _("Quick")
    elseif id == "ctx" then return _("Ctx")
    elseif id == "attach" then return _("Attach")
    elseif id == "spoiler" then return _("Spoiler Protection")
    end
    return id
end

--- What ONE action takes of the input window's toolbar chips, and of the
--- settings they stand for wherever else the action is started (B849; the
--- maintainer, 2026-12-06: "should we have some indicators that those dont
--- affect certain actions somehow?"). The chips describe a typed message; an
--- action follows a chip only where its own definition leaves that open. Each
--- fact is read from what the request's assembly reads, never restated:
---   domain   the reader's domain (the chip's): unless the action leaves it out or
---            names a domain of its own, which the line then says. The book's
---            Background has no chip and is not said here (the action's page says it)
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
    elseif action.enable_web_search == false then state.web = "never"
    else state.web = "follows" end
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
        local prompt = type(action.prompt) == "string" and action.prompt or ""
        facts.dict_context = (prompt:find("{context_section}", 1, true) ~= nil
            or prompt:find("{context}", 1, true) ~= nil) or nil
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

local function chipNames(ids)
    local names = {}
    for _idx, id in ipairs(ids) do names[#names + 1] = chipName(id) end
    return table.concat(names, ", ")
end

--- The same as one line for the hold menu, under the action's description.
--- nil for a button that is no request (a local action, the model button).
function ActionHold.followsLine(action, features, picture)
    if type(action) ~= "table" or action.local_handler or action.menu_button then return nil end
    local facts = ActionHold.chipFacts(action, features, picture)
    local parts = {}
    if #facts.follows > 0 then
        parts[#parts + 1] = T(_("Follows: %1."), chipNames(facts.follows))
        if #facts.always > 0 then
            parts[#parts + 1] = T(_("Always: %1."), chipNames(facts.always))
        end
        if #facts.never > 0 then
            parts[#parts + 1] = T(_("Never: %1."), chipNames(facts.never))
        end
    elseif #facts.always > 0 then
        -- (what it leaves out is every other chip: said once)
        parts[#parts + 1] = T(_("Always: %1."), chipNames(facts.always))
        parts[#parts + 1] = _("Follows none of the other toolbar chips.")
    else
        parts[#parts + 1] = _("Follows none of the toolbar chips.")
    end
    if facts.own_domain then
        local domain = require("koassistant.prompts.domain_loader")
            .getDomainById(facts.own_domain, (features or {}).custom_domains or {})
        parts[#parts + 1] = T(_("Its own domain: %1."),
            domain and (domain.display_name or domain.name) or facts.own_domain)
    end
    if facts.dict_context then
        parts[#parts + 1] = _("Its context: Dictionary Settings.")
    end
    return table.concat(parts, " ")
end

--- Open the hold menu.
--- @param plugin table The AskGPT instance (action_service, settings)
--- @param action table The action held
--- @param opts table { surface = string|nil, ctx = input context|nil, on_change = function(now_on)|nil,
---   run = function(variant, label, popup)|nil (the surface runs the action once with a run option;
---   popup = true, with no option: the X-Ray's popup, where a tap opens the X-Ray itself),
---   rows = { { text, callback }, ... }|nil (rows of a button's own, above the double line),
---   move = function()|nil (Move, beside the row that takes the action off this menu),
---   gesture = table|nil (its target, koassistant/ui/gesture_targets.lua: Gesture…),
---   session = { quick, web }|nil (input dialog chips), book_file = string|nil (file-browser row),
---   picture = true on the menu of a picture of the page (B085) }
function ActionHold.show(plugin, action, opts)
    opts = opts or {}
    if not action then return end
    if not (plugin and plugin.action_service) then
        if action.description then UIManager:show(InfoMessage:new{ text = action.description }) end
        return
    end
    local on = ActionHold.isOn(plugin.action_service, opts.surface, opts.ctx, action.id)
    local primary, more = ActionHold.layout(ActionHold.plan(action, opts.surface, on))
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}
    -- Run once with… (B345): a failure here must never cost the reader the menu
    local run_buttons
    -- (none for a handler of its own: Generate Image's choices are in the
    -- popup its tap opens, as an action's with a scope popup are)
    if opts.run and not action.local_handler then
        local ok, res = pcall(ActionHold.runButtons, plugin, action, opts)
        if ok then
            run_buttons = res
        else
            logger.warn("KOAssistant: hold menu run options failed:", res)
        end
    end
    if run_buttons then
        local row = {}
        for _idx, b in ipairs(run_buttons) do
            local rb = b
            table.insert(row, {
                text = rb.label,
                callback = function()
                    UIManager:close(dialog)
                    rb.run()
                end,
            })
            if #row == 2 then
                table.insert(buttons, row)
                row = {}
            end
        end
        if #row > 0 then table.insert(buttons, row) end
    end
    -- Where a tap opens the book's X-Ray itself (as shipped: Settings, X-Ray,
    -- X-Ray Button Opens), its popup stays one long press away
    if opts.run and action.cache_as_xray and plugin._xrayTapOpens and plugin:_xrayTapOpens() then
        table.insert(buttons, { { text = _("Open the X-Ray popup…"), callback = function()
            UIManager:close(dialog)
            opts.run(nil, nil, true)
        end } })
    end
    -- What a tap takes of the book, kept by the reader (B202): the choice of all
    -- times is a setting below; while a pick is kept, the popup itself stays one
    -- long press away
    local source = require("koassistant.ui.kept_source").holdRows(plugin, action, opts)
    if source and source.once then
        table.insert(buttons, { { text = source.once.text, callback = function()
            UIManager:close(dialog)
            source.once.callback()
        end } })
    end
    for _idx, spec in ipairs(opts.rows or {}) do
        local own = spec
        table.insert(buttons, { { text = own.text, callback = function()
            UIManager:close(dialog)
            own.callback()
        end } })
    end
    local manage = {}
    for _idx, row in ipairs(primary) do
        local r = row
        table.insert(manage, {
            text = ActionHold.rowLabel(r, opts.surface),
            callback = function()
                UIManager:close(dialog)
                ActionHold.run(plugin, action, r, opts)
            end,
        })
    end
    -- What gives it a gesture, before what changes it
    if opts.gesture then
        local at = primary[1] and primary[1].id == "membership" and 2 or 1
        table.insert(manage, at, { text = _("Gesture…"), callback = function()
            UIManager:close(dialog)
            require("koassistant.ui.gesture_targets").show(plugin, opts.gesture, function()
                ActionHold.show(plugin, action, opts)
            end)
        end })
    end
    if #more > 0 then
        table.insert(manage, {
            text = _("More…"),
            callback = function()
                UIManager:close(dialog)
                showMore(plugin, action, more, opts)
            end,
        })
    end
    -- The X-Ray's settings: the panel its popup and its own menu open too.
    -- Closing it comes back here
    local xray_settings = action.cache_as_xray and plugin.showFeaturePanel ~= nil
    if #buttons > 0 and (#manage > 0 or source or xray_settings) then
        -- KOReader's group separator (an empty row, as in the file browser's
        -- long-press dialog): what runs now above, what changes the action below
        table.insert(buttons, {})
    end
    -- The membership row reads longest, so it stands alone, or with Move before
    -- it; the rest pair up
    local i = 1
    if primary[1] and primary[1].id == "membership" then
        table.insert(buttons, opts.move and { { text = _("Move"), callback = function()
            UIManager:close(dialog)
            opts.move()
        end }, manage[1] } or { manage[1] })
        i = 2
    end
    if source then
        table.insert(buttons, { { text = source.always.text, callback = function()
            UIManager:close(dialog)
            source.always.callback()
        end } })
    end
    if xray_settings then
        table.insert(buttons, { { text = _("X-Ray Settings…"), callback = function()
            UIManager:close(dialog)
            plugin:showFeaturePanel("xray_settings_menu", { file = opts.book_file, on_close = function()
                ActionHold.show(plugin, action, opts)
            end })
        end } })
    end
    while i <= #manage do
        table.insert(buttons, { manage[i], manage[i + 1] })
        i = i + 2
    end
    -- The description alone (the reader knows which action they held), then
    -- which of the toolbar chips and their settings the action follows (B849)
    local title
    if action.description and action.description ~= "" then
        title = action.description
    end
    local ok_line, line = pcall(ActionHold.followsLine, action,
        plugin.settings and plugin.settings:readSetting("features") or {}, opts.picture)
    if ok_line and line then
        title = title and (title .. "\n\n" .. line) or line
    end
    local gestures = opts.gesture and require("koassistant.ui.gesture_targets").words(plugin, opts.gesture)
    if gestures then
        gestures = T(_("Gesture: %1"), gestures)
        title = title and (title .. "\n\n" .. gestures) or gestures
    end
    dialog = ButtonDialog:new{
        title = title,
        title_align = "left",
        -- Narrower than the 0.9 default, so the menu underneath shows at the edges
        width_factor = 0.7,
        buttons = buttons,
    }
    UIManager:show(dialog)
end

return ActionHold
