--[[
koassistant/ui/model_switch.lua - the model button in the highlight menu and the
dictionary popup (issue #86; B345 step 4, docs/run_options_plan.md 3.6 and Q5).

The button is the `model_switch` pseudo-action (koassistant/prompts/actions.lua), placed and
ordered in the Highlight Menu Actions and Dictionary Popup Actions editors like
any action; main.lua draws it. It shows your model. A tap lists your favorites
and recent picks, then "More models…"; a pick switches your model for good
(AskGPT:switchModel, the model menu's own switch) and the button relabels in
place, so the menu and the selection stay open. Actions with their own model
keep it: this changes what "your model" is, while an action's long-press menu
runs it once on another one.

`entries()` is pure (unit-tested); `show()` draws the list; `relabel()` updates
the button.

The same list is the model row of every gear menu of a window that sends
something (B806, `gearRows`): the input dialog and the box that starts a chat
about a saved result switch your model, as the button does. In a chat window
and its reply box (`opts.chat`) the list has the two tabs of every setting
with two layers, **For this chat** and **Global** (the maintainer, 2026-12-01:
"perhaps a choice, two tabs? global/this chat?"). For this chat, the tab it
opens on: a pick is that chat's model alone (its next reply and the later
ones go there, your model stays what it is, which is what a long-press on
Send has always done), and "Follow global (<model>)" takes the chat's own
pick away. Global: a pick switches your model for good, and the chat follows
it. Whatever was picked last from inside a chat is what that chat's next
reply goes to. Quick Settings is the row after the model; a model changed
there while it was opened from a chat is your model, and the chat follows it.
]]

local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ModelSwitch = {}

--- A model as the row or button names it.
function ModelSwitch.labelFor(features, model)
    model = model or "?"
    if features and features.enable_emoji_icons == true then
        return "\u{1F916} " .. model
    end
    return T(_("Model: %1"), model)
end

--- The button's text: the model in effect, as the Quick Settings Model button reads.
function ModelSwitch.label(plugin)
    return ModelSwitch.labelFor(plugin.settings:readSetting("features") or {}, plugin:getCurrentModel())
end

--- Relabel the button in place after a switch.
--- @param holder table|nil what holds the button (the highlight menu's
---   ButtonDialog, the dictionary popup's ButtonTable)
--- @param id string the button's id
function ModelSwitch.relabel(plugin, holder, id)
    local btn = holder and holder:getButtonById(id)
    if btn then
        btn:setText(ModelSwitch.label(plugin), btn.width)
        btn:refresh()
    end
end

--- The list's models: the favorites in their order, then the recent "More
--- models…" picks not already listed. A provider without a key is left out.
--- @param features table
--- @param configured function|nil (provider) -> boolean; nil = no key filter
--- @param first table|nil models listed before the others when they are
---   neither a favorite nor a recent pick (a chat's own model, the reader's):
---   { { provider, model }, ... }, in their order, whatever the key filter says
--- @return table { { provider, model, favorite }, ... }
function ModelSwitch.entries(features, configured, first)
    local RunOptions = require("koassistant.request.run_options")
    local out, seen = {}, {}
    local function add(e, favorite)
        local key = e.provider .. "/" .. e.model
        if seen[key] or (configured and not configured(e.provider)) then return end
        seen[key] = true
        out[#out + 1] = { provider = e.provider, model = e.model, favorite = favorite }
    end
    for _idx, f in ipairs(RunOptions.favoriteModels(features)) do add(f, true) end
    for _idx, r in ipairs(RunOptions.recentModels(features)) do add(r, false) end
    local lead = {}
    for _idx, e in ipairs(first or {}) do
        if type(e) == "table" and e.provider and e.model and not seen[e.provider .. "/" .. e.model] then
            seen[e.provider .. "/" .. e.model] = true
            lead[#lead + 1] = { provider = e.provider, model = e.model, favorite = false }
        end
    end
    for i = #lead, 1, -1 do table.insert(out, 1, lead[i]) end
    return out
end

local function providerName(plugin, provider)
    local cp = plugin.getCustomProvider and plugin:getCustomProvider(provider)
    if cp then return cp.name or provider end
    return plugin.getProviderDisplayName and plugin:getProviderDisplayName(provider) or provider
end

--- Show the list over the menu that holds the button.
--- @param on_switched function|nil runs after a switch (the caller relabels its button)
--- @param opts table|nil a list for something else than the reader's own model:
---   current = { provider, model } (the row marked, where More models… starts);
---             false = no row is marked (the model in use is named by a row
---             of `lead`), More models… then starts at `start`
---   start = { provider, model } where More models… starts when not at `current`
---   pick = function(provider, model) (in place of the switch for good),
---   first = models listed first when no favorite or recent pick (entries),
---   title = a line above the rows,
---   tabs = { { text, active, callback }, ... } one row of buttons above
---          everything (a tap on another tab than the active one closes the
---          list, then runs),
---   lead = { { text, callback }, ... } rows of their own between the tabs and
---          the models (a tap closes the list, then runs),
---   same = function() a tap on the row that is marked already (nil: nothing),
---   only = function(provider, model) -> boolean: the models listed here and
---          under More models… (nil: all)
function ModelSwitch.show(plugin, on_switched, opts)
    opts = opts or {}
    local RunOptions = require("koassistant.request.run_options")
    local features = plugin.settings:readSetting("features") or {}
    local cur_provider, cur_model = plugin:getCurrentProvider(), plugin:getCurrentModel()
    local start_provider, start_model = cur_provider, cur_model
    if opts.current then
        cur_provider, cur_model = opts.current.provider, opts.current.model
        start_provider, start_model = cur_provider, cur_model
    elseif opts.current == false then
        cur_provider, cur_model = nil, nil
    end
    if opts.start then
        start_provider, start_model = opts.start.provider, opts.start.model
    end
    local function switchTo(provider, model)
        if opts.pick then
            opts.pick(provider, model)
        else
            plugin:switchModel(provider, model)
        end
        if on_switched then on_switched() end
    end
    local function more()
        require("koassistant.ui.dialogs").pickProviderModel({
            plugin = plugin,
            current = { provider = start_provider, model = start_model },
            start_provider = start_provider,
            only = opts.only,
            on_pick = function(provider, model)
                RunOptions.rememberPick(plugin, provider, model)
                switchTo(provider, model)
            end,
        })
    end
    local filter = plugin.hasAnyRealApiKey and plugin:hasAnyRealApiKey()
    local list = ModelSwitch.entries(features,
        filter and function(p) return plugin:isProviderConfigured(p) end or nil, opts.first)
    if opts.only then
        for i = #list, 1, -1 do
            if not opts.only(list[i].provider, list[i].model) then table.remove(list, i) end
        end
    end
    local others = 0
    for _idx, e in ipairs(list) do
        if not (e.provider == cur_provider and e.model == cur_model) then others = others + 1 end
    end
    if not opts.tabs and (#list == 0 or (opts.first and others == 0)) then
        -- Nothing to list yet, or nothing but the model in use: the full picker
        -- at once (never under tabs: the choice of the tab comes first)
        more()
        return
    end
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}
    -- the caller's own rows: a tap closes the list, then runs
    local function own(spec)
        return { text = spec.text, callback = function()
            UIManager:close(dialog)
            if spec.callback then spec.callback() end
        end }
    end
    if opts.tabs then
        local row = {}
        for _idx, tab in ipairs(opts.tabs) do
            -- the tab that is shown stays as it is
            row[#row + 1] = tab.active and { text = tab.text, callback = function() end } or own(tab)
        end
        table.insert(buttons, row)
    end
    for _idx, spec in ipairs(opts.lead or {}) do
        table.insert(buttons, { own(spec) })
    end
    for _idx, e in ipairs(list) do
        local entry = e
        local is_current = entry.provider == cur_provider and entry.model == cur_model
        local text = (is_current and "● " or "○ ")
            .. (entry.favorite and RunOptions.FAVORITE_MARK or "") .. entry.model
        if entry.provider ~= start_provider then
            text = text .. " · " .. providerName(plugin, entry.provider)
        end
        table.insert(buttons, {{
            text = text,
            callback = function()
                UIManager:close(dialog)
                if not is_current then
                    switchTo(entry.provider, entry.model)
                elseif opts.same then
                    opts.same()
                    if on_switched then on_switched() end
                end
            end,
            -- Long-press: add to or remove from the favorites, as in every picker
            hold_callback = function()
                UIManager:close(dialog)
                RunOptions.toggleFavorite(plugin, entry.provider, entry.model)
                ModelSwitch.show(plugin, on_switched, opts)
            end,
        }})
    end
    table.insert(buttons, {{
        text = (features.enable_emoji_icons == true and "\u{1F916} " or "") .. _("More models…"),
        callback = function()
            UIManager:close(dialog)
            more()
        end,
    }})
    dialog = ButtonDialog:new{
        title = opts.title,
        title_align = opts.title and "center" or nil,
        width_factor = 0.7,
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--- A chat's model row as its gear names it: the model, and "(this chat)" when
--- the chat has a model of its own. Pure.
function ModelSwitch.chatLabel(features, model, follows)
    local label = ModelSwitch.labelFor(features, model)
    if follows then return label end
    return T(_("%1 (this chat)"), label)
end

--- The rows a gear menu of a window that sends something starts with (B806):
--- the model the next message goes to, then Quick Settings.
--- @param plugin the plugin's instance
--- @param opts table
---   close()  closes the gear menu (before the panel opens, after a pick)
---   after()  the window draws again what follows the model (a pick, the panel closed)
---   chat     nil = the reader's own model, switched for good (the input
---            dialog); for an open chat {
---              target = function() -> provider, model   what its next reply goes to,
---              follows = function() -> boolean          it has no model of its own,
---              pick = function(provider, model)         this chat's own model,
---              follow = function() }                    this chat follows the reader's model
---   language nil = no language row; else the AI response language row's spec
---            (LanguageSwitch.row: picked, follows, pick, say), placed under
---            the model when Your Languages holds two or more (B893)
--- @return table rows in a ButtonDialog's shape: { { model row }, [{ language row },] { settings row } }
function ModelSwitch.gearRows(plugin, opts)
    opts = opts or {}
    local chat = opts.chat
    local features = plugin.settings:readSetting("features") or {}
    local function close() if opts.close then opts.close() end end
    local function after() if opts.after then opts.after() end end
    local function done()
        close()
        after()
    end
    local function say(model)
        UIManager:show(require("ui/widget/notification"):new{
            text = T(_("This chat's replies now go to %1."), model or "?"),
        })
    end
    local model_row
    if chat then
        local function dot(on) return on and "\u{25CF} " or "\u{25CB} " end
        -- The list under one of its two tabs. For this chat: the chat's own
        -- model, with the way back to following. Global: the reader's model,
        -- switched for good, which this chat then follows.
        local function list(tab)
            local on_chat = tab ~= "global"
            local provider, model = chat.target()
            local my_provider, my_model = plugin:getCurrentProvider(), plugin:getCurrentModel()
            local follows = chat.follows()
            local spec = {
                title = _("Model"),
                tabs = {
                    { text = dot(on_chat) .. _("For this chat"), active = on_chat,
                      callback = function() list("chat") end },
                    { text = dot(not on_chat) .. _("Global"), active = not on_chat,
                      callback = function() list("global") end },
                },
            }
            if on_chat then
                spec.lead = { { text = dot(follows) .. T(_("Follow global (%1)"), my_model or "?"), callback = function()
                    if not follows then
                        chat.follow()
                        say(my_model)
                    end
                    done()
                end } }
                -- following: the Follow row is the one marked
                spec.current = (not follows) and { provider = provider, model = model } or false
                spec.start = { provider = provider, model = model }
                -- the chat's model and the reader's own lead the list when
                -- they are no favorite and no recent pick
                spec.first = {
                    { provider = provider, model = model },
                    { provider = my_provider, model = my_model },
                }
                spec.pick = function(new_provider, new_model)
                    chat.pick(new_provider, new_model)
                    say(new_model)
                end
            else
                spec.current = { provider = my_provider, model = my_model }
                -- the reader's model is listed (and marked) also when it is no
                -- favorite and no recent pick: the tab says what Global is
                spec.first = { { provider = my_provider, model = my_model } }
                spec.pick = function(new_provider, new_model)
                    -- for good, as the model button switches; the chat follows
                    plugin:switchModel(new_provider, new_model)
                    chat.follow()
                end
                -- the reader's model tapped as it is: a chat with a model of
                -- its own goes back to following
                spec.same = function()
                    if not follows then
                        chat.follow()
                        say(my_model)
                    end
                end
            end
            ModelSwitch.show(plugin, done, spec)
        end
        local _provider, model = chat.target()
        model_row = { text = ModelSwitch.chatLabel(features, model, chat.follows()), callback = function()
            list("chat")
        end }
    else
        model_row = { text = ModelSwitch.label(plugin), callback = function()
            ModelSwitch.show(plugin, done)
        end }
    end
    local settings_row = { text = _("Quick Settings"), callback = function()
        close()
        local before_provider, before_model = plugin:getCurrentProvider(), plugin:getCurrentModel()
        plugin:onKOAssistantAISettings(function()
            plugin:updateConfigFromSettings()
            local provider, model = plugin:getCurrentProvider(), plugin:getCurrentModel()
            if chat and (provider ~= before_provider or model ~= before_model) then
                -- the reader's model was changed from inside this chat: the chat follows it
                chat.follow()
                say(model)
            end
            after()
        end)
    end }
    local rows = { { model_row } }
    local language_row = opts.language
        and require("koassistant.ui.language_switch").row(plugin, opts.language, done)
    if language_row then rows[#rows + 1] = { language_row } end
    rows[#rows + 1] = { settings_row }
    return rows
end

return ModelSwitch
