--[[--
A Settings screen as a quick panel (B807): the screen's rows as dial buttons
in one popup, opened by a long-press on that feature's Quick Settings tile
(Translate, Dictionary).

The dials ARE the Settings rows: each is built from the schema's own row
(SettingsManager:createMenuItem), so its name, its value, its list and what a
pick does are the screen's, and a row added to the screen is in the panel.
Nothing about a setting is written twice.

How it looks, the option popups' way: the screen's groups (its headings) apart
by a double line, two dials to a row. A switch reads "Name: On" and a tap
flips it; a list reads "Name: value ▾" and opens in the quick list popup; a
number opens its spinner; a held dial shows the row's own help. Last, under a
double line: the caller's own rows (the open book's values), the way to the
whole screen, Close.

@module koassistant.ui.quick_panel
]]

local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local QuickPanel = {}

--- The longest value a dial shows before it is cut (two dials share a row)
QuickPanel.VALUE_MAX = 26

--- A picker's items as the quick list popup shows them: a label for an item
--- that only computes one. Pure.
function QuickPanel.popupItems(items)
    local out = {}
    for _idx, it in ipairs(items or {}) do
        local copy = {}
        for k, v in pairs(it) do copy[k] = v end
        if not copy.text and copy.text_func then copy.text = copy.text_func() end
        out[#out + 1] = copy
    end
    return out
end

local function labelOf(menu_item)
    if menu_item.text_func then return menu_item.text_func() or "" end
    return menu_item.text or ""
end

-- A list's value: its checked item's words
local function checkedText(items)
    for _idx, it in ipairs(items or {}) do
        if it.checked_func and it.checked_func() then
            return it.text or (it.text_func and it.text_func()) or ""
        end
    end
end

-- A value on one line, cut on a whole character
local function shown(text, max)
    local flat = tostring(text or ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
    local head = require("koassistant.request.scope_resolver").utf8Head(flat, max)
    if #head < #flat then head = head .. "…" end
    return head
end

--- A dial's words, pure but for the row's own reads: "Name: On" for a switch,
--- "Name: value ▾" for a list or a number, the row's own label for a row that
--- runs something.
-- @param item the schema's row
-- @param menu_item that row as the Settings menu shows it (createMenuItem)
function QuickPanel.dialText(item, menu_item)
    local label = labelOf(menu_item)
    if item.type == "toggle" then
        return T(_("%1: %2"), label, menu_item.checked_func() and _("On") or _("Off"))
    end
    if item.type == "radio" and not item.text_func then
        -- a radio row names itself alone: its value is the checked choice
        local value = checkedText(menu_item.sub_item_table)
        if value then return T(_("%1: %2"), label, shown(value, QuickPanel.VALUE_MAX)) .. " ▾" end
        return label .. " ▾"
    end
    if item.type == "action" then return label end
    -- a list, a number, a row that builds its list when asked: the label
    -- already holds the value ("Name: value")
    local name, value = label:match("^(.-): (.+)$")
    if name and #value > QuickPanel.VALUE_MAX then
        label = name .. ": " .. shown(value, QuickPanel.VALUE_MAX)
    end
    return label .. " ▾"
end

--- A screen's dials in its groups (the rows between two headings), without
--- widgets.
-- @return table|nil groups { { { item, menu_item }, ... }, ... }, the screen's own schema row
function QuickPanel.groups(plugin, screen_id)
    local SettingsSchema = require("koassistant.ui.settings_schema")
    local SettingsManager = require("koassistant.ui.settings_manager")
    local screen = SettingsSchema:getItemById(screen_id)
    if not (screen and type(screen.items) == "table") then return nil end
    local groups, current = {}, {}
    for _idx, item in ipairs(screen.items) do
        if item.type == "header" or item.type == "separator" then
            if #current > 0 then groups[#groups + 1] = current end
            current = {}
        elseif item.type ~= "info" then
            local menu_item = SettingsManager:createMenuItem(plugin, item, SettingsSchema)
            if menu_item then current[#current + 1] = { item = item, menu_item = menu_item } end
        end
    end
    if #current > 0 then groups[#groups + 1] = current end
    return groups, screen
end

-- What a row's own code takes for the menu it stands in: it asks that menu to
-- draw itself again after a change, which here is the panel
local function standIn(redraw)
    return setmetatable({ updateItems = function() redraw() end },
        { __index = function() return function() end end })
end

--- Show a screen's panel.
-- @param plugin the plugin's instance
-- @param screen_id the Settings screen's id in the schema ("translate_settings")
-- @param opts table|nil
--   on_close()   the panel was closed (Close, a tap outside)
--   rows(redraw, close)  the caller's own rows, placed last above the foot:
--                { { text, callback }, ... } (a row closes nothing by itself)
-- @return table|nil the dialog, shown
function QuickPanel.show(plugin, screen_id, opts)
    opts = opts or {}
    local ButtonDialog = require("ui/widget/buttondialog")
    local groups, screen = QuickPanel.groups(plugin, screen_id)
    if not groups then return nil end
    local dialog
    local function close()
        UIManager:close(dialog)
    end
    -- The panel drawn again with the values as they are now: once per panel
    -- (a row's own code may ask for it and so may the tap that ran the row).
    -- Whatever that code put over the panel (a notice, a spinner about to
    -- close) stays on top of the new one.
    local redrawn = false
    local function redraw()
        if redrawn then return end
        redrawn = true
        local Viewer = require("koassistant.ui.chatgptviewer")
        local above = Viewer._windowsAbove and Viewer._windowsAbove(dialog) or {}
        close()
        QuickPanel.show(plugin, screen_id, opts)
        if Viewer._settleBelow then Viewer._settleBelow(above) end
    end
    local function dial(entry)
        local item, menu_item = entry.item, entry.menu_item
        local button = {
            text = QuickPanel.dialText(item, menu_item),
            enabled = not menu_item.enabled_func or menu_item.enabled_func() ~= false,
            callback = function()
                if item.type == "toggle" then
                    menu_item.callback(nil)
                    redraw()
                elseif menu_item.sub_item_table or menu_item.sub_item_table_func then
                    local items = menu_item.sub_item_table or menu_item.sub_item_table_func()
                    -- a list of boxes to tick stays open until it is closed
                    local ticks = false
                    for _idx, it in ipairs(items or {}) do
                        if it.checked_func and not it.radio then ticks = true end
                    end
                    plugin:showQuickSettingsPopup(item.text or labelOf(menu_item),
                        QuickPanel.popupItems(items), not ticks, redraw)
                elseif menu_item.callback then
                    -- a number's spinner, a row that runs something: the row's
                    -- own code, which redraws "its menu" when it is done
                    menu_item.callback(standIn(redraw))
                    if item.type == "action" then redraw() end
                end
            end,
        }
        if menu_item.help_text then
            -- a held dial says what its row's help says, as in Settings
            button.hold_callback = function()
                UIManager:show(require("ui/widget/infomessage"):new{ text = menu_item.help_text })
            end
        end
        return button
    end

    local buttons = {}
    for g, group in ipairs(groups) do
        if g > 1 then buttons[#buttons + 1] = {} end
        for i = 1, #group, 2 do
            local row = { dial(group[i]) }
            if group[i + 1] then row[2] = dial(group[i + 1]) end
            buttons[#buttons + 1] = row
        end
    end
    buttons[#buttons + 1] = {}
    for _idx, row in ipairs(opts.rows and opts.rows(redraw, close) or {}) do
        buttons[#buttons + 1] = { { text = row.text, callback = row.callback } }
    end
    buttons[#buttons + 1] = {
        {
            text = _("All Settings…"),
            callback = function()
                close()
                plugin:onKOAssistantSettings(screen_id)
            end,
        },
        {
            text = _("Close"),
            callback = function()
                close()
                if opts.on_close then opts.on_close() end
            end,
        },
    }
    dialog = ButtonDialog:new{
        title = screen.text or labelOf({ text_func = screen.text_func and function() return screen.text_func(plugin) end }),
        title_align = "center",
        buttons = buttons,
        tap_close_callback = opts.on_close,
    }
    UIManager:show(dialog)
    return dialog
end

--- How a panel is used, in a few sentences (B808): the row "How to Use This
--- Panel" of the gear menu of Quick Settings and of Quick Actions. Pure.
-- @param which "settings" | "actions"
function QuickPanel.helpText(which)
    if which == "actions" then
        return _("Tap an action to run it on the open book.")
            .. "\n\n" .. _("Hold an action to run it once another way (another model, without reasoning, with or without web search), or to edit it, move it or take it off this panel.")
            .. "\n\n" .. _("The gear chooses which actions and utilities are here, and their order.")
    end
    return _("Tap a tile to change it, or to open what it names.")
        .. "\n\n" .. _("Hold a tile for more: its value for this book and for all books, the action a bypass runs, or all the settings of that feature (Translate, Dictionary, Minimal Popup).")
        .. "\n\n" .. _("The gear puts the tiles in your order and hides the ones you do not use.")
end

--- The gear menu's row that shows it
-- @param close function that closes the gear menu first
-- @return table a ButtonDialog row
function QuickPanel.helpRow(which, close)
    return {{ text = _("How to Use This Panel"), callback = function()
        if close then close() end
        UIManager:show(require("ui/widget/infomessage"):new{ text = QuickPanel.helpText(which) })
    end }}
end

return QuickPanel
