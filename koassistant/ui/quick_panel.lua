--[[--
A feature's settings as a short panel (B807): the rows of a Settings screen
that a reader changes while reading, in the window of a long press
(koassistant/ui/hold_window.lua). A long press on that feature's tile shows them
under the tile's own name and sentence (koassistant/ui/panel_tiles.lua); its
other doors (a popup's menu, the X-Ray browser's, the highlight menu) under the
screen's name, with QuickPanel.show.

WHICH rows is the screen's own word: `quick` in koassistant/ui/settings_order.lua
names them, in their groups (a double line between two groups) and their order.
Everything else on the screen is one tap away (All Settings…). A page with a
`window` there has a window of its own in the panel's place (X-Ray). A panel stays
short: what is changed often, never what is set once (the first panels showed
every row of their screen; the maintainer, 2026-12-01: "too many options and
they are a bit mixed").

The rows ARE the Settings rows: each is built from the schema's own row
(SettingsManager:createMenuItem), so its name, its value, its list and what a
pick does are the screen's. Nothing about a setting is written twice.

How a row looks, one setting to a row:
- a row with `quick_choices = true` shows its choices side by side, the one in
  use marked ("● AI model" "○ Google Translate"; an option's `short` label
  where it has one): a tap picks;
- a switch reads "Name: On" and a tap flips it (under the row's `quick_text`
  where its Settings name is longer than a panel's row holds at its size); the
  switch a tile itself stands for is On and Off side by side (QuickPanel.onOff);
- a list reads "Name: value ▾" and opens in the quick list popup; a number
  opens its spinner;
- a row that is a switch and leads to a list (`box` in the schema) is two buttons, the
  switch and what it runs: that can be picked while it is off, and stays when it is
  turned off;
- a held row shows the Settings row's own help.
Then the caller's own rows (`group = n`: that group's last rows; without one:
under a double line of their own, as a list of actions), and the window's foot:
All Settings…, Close. A caller whose own window stands under the panel is told
before the whole Settings screen opens (`on_settings`).

One of these rows in a menu elsewhere: QuickPanel.entry and QuickPanel.buttons
(the Minimal Popup's own menu, whose switches are these), or QuickPanel.row
for a list's row alone.

@module koassistant.ui.quick_panel
]]

local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local QuickPanel = {}

--- The longest value a dial shows before it is cut (a dial has a row to itself)
QuickPanel.VALUE_MAX = 30

--- The most choices shown side by side; a row with more is a dial
QuickPanel.CHOICES_MAX = 3

--- A picker's items as the quick list popup shows them: each with the words the
--- menu shows for it (a computed label goes first, as in KOReader's own menus),
--- and whether it can be tapped now. Pure.
function QuickPanel.popupItems(items)
    local out = {}
    for _idx, it in ipairs(items or {}) do
        local copy = {}
        for k, v in pairs(it) do copy[k] = v end
        if copy.text_func then copy.text = copy.text_func() end
        if copy.enabled == nil and copy.enabled_func then copy.enabled = copy.enabled_func() end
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

--- A row's name and the value it shows, pure but for the row's own reads: On or
--- Off for a switch, the choice for a list, the number for a number.
-- @param item the schema's row
-- @param menu_item that row as the Settings menu shows it (createMenuItem)
-- @return string name, string|nil value (nil: a row that runs something)
function QuickPanel.words(item, menu_item)
    local label = labelOf(menu_item)
    if item.type == "toggle" then
        -- (a switch's shorter name for a panel: KOReader draws a row wider
        -- than the panel in a smaller font)
        return item.quick_text or label, menu_item.checked_func() and _("On") or _("Off")
    end
    if item.type == "action" then return label end
    local name, value = label, nil
    if item.type == "radio" and not item.text_func then
        -- a radio row names itself alone: its value is the checked choice
        value = checkedText(menu_item.sub_item_table)
    else
        -- a list, a number, a row that builds its list when asked: the label
        -- already holds the value ("Name: value")
        local before, after = label:match("^(.-): (.+)$")
        if before then name, value = before, after end
    end
    return name, value and shown(value, QuickPanel.VALUE_MAX)
end

--- A dial's words: "Name: On" for a switch, "Name: value ▾" for a list or a
--- number, the row's own label for a row that runs something.
function QuickPanel.dialText(item, menu_item)
    local name, value = QuickPanel.words(item, menu_item)
    local text = value and T(_("%1: %2"), name, value) or name
    if item.type == "toggle" or item.type == "action" then return text end
    return text .. " ▾"
end

--- A row's choices for showing side by side, or nil for a row that is a
--- dial: the schema's own options in their order, each with what the Settings
--- row's own option does.
-- @return table|nil { { text, checked, pick }, ... }
function QuickPanel.choices(item, menu_item)
    local options, subs = item.options, menu_item.sub_item_table
    if not (item.quick_choices and type(options) == "table" and type(subs) == "table") then return nil end
    if #options ~= #subs or #options < 2 or #options > QuickPanel.CHOICES_MAX then return nil end
    local out = {}
    for i, option in ipairs(options) do
        local sub = subs[i]
        if type(sub.callback) ~= "function" then return nil end
        out[i] = {
            text = option.short or option.label or option.text or sub.text or "",
            checked = sub.checked_func ~= nil and sub.checked_func() == true,
            pick = sub.callback,
        }
    end
    return out
end

-- What a row's own code takes for the menu it stands in: it asks that menu to
-- draw itself again after a change, which here is the panel
local function standIn(redraw)
    return setmetatable({ updateItems = function() redraw() end },
        { __index = function() return function() end end })
end

--- A list of the Settings menu's in the quick list popup; one of boxes to tick
--- stays open until it is closed.
-- @param items as a builder of the menu's makes them (AskGPT:build…Menu)
-- @param on_done function|nil runs at every exit of the list, and once a choice
--   that leads on (a box to type in, the full list of models) made its pick
-- @param anchor function|nil the button it hangs from (nil: the middle of the screen)
function QuickPanel.list(plugin, title, items, on_done, anchor)
    items = QuickPanel.popupItems(items)
    local ticks = false
    for _idx, it in ipairs(items) do
        if it.checked_func and not it.radio then ticks = true end
        -- (a choice that leads on, to the model list or a box to type in, closes
        -- this list first; it says to its menu when it made its pick)
        if it.opens_dialog and it.callback and on_done then
            local lead_on = it.callback
            it.callback = function() lead_on(standIn(on_done)) end
        end
    end
    plugin:showQuickSettingsPopup(title, items, not ticks, on_done, anchor)
end

-- A row's list of choices, titled with the row's name without its value
local function openList(plugin, item, menu_item, on_done, anchor)
    QuickPanel.list(plugin, require("koassistant.ui.settings_schema").nameOf(item, plugin),
        menu_item.sub_item_table or menu_item.sub_item_table_func(), on_done, anchor)
end

--- One Settings row by its id, for a menu elsewhere (QuickPanel.buttons)
-- @return table|nil { item = the schema's row, menu_item = it as the Settings menu shows it }
function QuickPanel.entry(plugin, item_id)
    local SettingsSchema = require("koassistant.ui.settings_schema")
    local SettingsManager = require("koassistant.ui.settings_manager")
    local item = SettingsSchema:getItemById(item_id)
    local menu_item = item and SettingsManager:createMenuItem(plugin, item, SettingsSchema)
    return menu_item and { item = item, menu_item = menu_item } or nil
end

--- One Settings row that opens a list, as a row of a menu elsewhere (a
--- page's own setting in that page's menu, a button's in its long press): the
--- words a panel shows for it, and its list.
-- @param item_id the row's id in the schema
-- @return table|nil { text ("Name: value ▾"), value ("value ▾", for a menu
--   that names it otherwise), pick(on_done, anchor) }: on_done runs at every
--   exit of the list, which hangs from `anchor` where one is given
function QuickPanel.row(plugin, item_id)
    local entry = QuickPanel.entry(plugin, item_id)
    local item, menu_item = entry and entry.item, entry and entry.menu_item
    if not (menu_item and (menu_item.sub_item_table or menu_item.sub_item_table_func)) then return nil end
    local text = QuickPanel.dialText(item, menu_item)
    return {
        text = text,
        value = text:match("^.-: (.+)$") or text,
        pick = function(on_done, anchor) openList(plugin, item, menu_item, on_done, anchor) end,
    }
end

--- Buttons two to a row where both have room for their words there, else one:
--- a menu's own rows, in their order. Pure but for `fits`.
-- @param entries { { text, ... }, ... } ButtonTable entries
-- @param fits function(text) -> boolean the words have room in half a row
-- @return table rows
function QuickPanel.twoToARow(entries, fits)
    local rows, i = {}, 1
    while i <= #entries do
        local one, two = entries[i], entries[i + 1]
        if two and fits(one.text) and fits(two.text) then
            rows[#rows + 1] = { one, two }
            i = i + 2
        else
            rows[#rows + 1] = { one }
            i = i + 1
        end
    end
    return rows
end

--- A screen's panel rows in their groups, without widgets: the ones its `quick`
--- names, without a group that has no row to show now.
-- @return table|nil groups { { number = its place in `quick`, { item, menu_item }, ... }, ... }
function QuickPanel.groups(plugin, screen_id)
    local screen = require("koassistant.ui.settings_schema"):getItemById(screen_id)
    if not (screen and type(screen.items) == "table") then return nil end
    local groups = {}
    for n, ids in ipairs(screen.quick or {}) do
        local group = { number = n }
        for _idx, id in ipairs(ids) do group[#group + 1] = QuickPanel.entry(plugin, id) end
        if group[1] then groups[#groups + 1] = group end
    end
    return groups
end

-- What a held row says: the Settings row's own help
local function helpOf(menu_item)
    if not menu_item.help_text then return nil end
    return function()
        UIManager:show(require("ui/widget/infomessage"):new{ text = menu_item.help_text })
    end
end

--- A tap on a Settings row that stands elsewhere: a switch turns over, a list
--- opens, a number opens its spinner, any other row runs its own code.
-- @param entry { item, menu_item } (QuickPanel.entry, a row of QuickPanel.groups)
-- @param redraw function() shows what the row stands on again, with the values as
--   they are by then: after a switch, at every exit of a list, after a number was
--   set (its spinner stands over it: closed with nothing set, it tells nobody)
function QuickPanel.run(plugin, entry, redraw)
    local item, menu_item = entry.item, entry.menu_item
    if item.type == "toggle" then
        menu_item.callback(nil)
        redraw()
    elseif menu_item.sub_item_table or menu_item.sub_item_table_func then
        openList(plugin, item, menu_item, redraw)
    elseif menu_item.callback then
        -- a number's spinner, a row that runs or opens something: the row's own
        -- code, which redraws "its menu" when it is done
        menu_item.callback(standIn(redraw))
    end
end

--- One Settings row as a panel's row of buttons: its choices side by side
--- where it has them (QuickPanel.choices), a switch and what it runs side by side
--- where it is both (`box`), else one button (dialText). A held button says what
--- the Settings row's help says.
-- @param entry { item, menu_item } (QuickPanel.entry, a row of QuickPanel.groups)
-- @param redraw function() shows the panel again with the values as they are
--   by then: after a tap, after the row's own list or spinner
-- @return table ButtonTable entries
function QuickPanel.buttons(plugin, entry, redraw)
    local item, menu_item = entry.item, entry.menu_item
    local help = helpOf(menu_item)
    local choices = QuickPanel.choices(item, menu_item)
    if choices then
        local row = {}
        for i, choice in ipairs(choices) do
            row[i] = {
                text = (choice.checked and "\u{25CF} " or "\u{25CB} ") .. choice.text,
                callback = function()
                    if not choice.checked then choice.pick() end
                    redraw()
                end,
                hold_callback = help,
            }
        end
        return row
    end
    if item.box then
        local switch, what = QuickPanel.entry(plugin, item.of[1]), QuickPanel.entry(plugin, item.of[2])
        local on, which = QuickPanel.buttons(plugin, switch, redraw)[1], QuickPanel.buttons(plugin, what, redraw)[1]
        on.text = T(_("%1: %2"), require("koassistant.ui.settings_schema").nameOf(item, plugin),
            select(2, QuickPanel.words(switch.item, switch.menu_item)))
        which.text = select(2, QuickPanel.words(what.item, what.menu_item)) .. " ▾"
        return { on, which }
    end
    return { {
        text = QuickPanel.dialText(item, menu_item),
        enabled = not menu_item.enabled_func or menu_item.enabled_func() ~= false,
        callback = function() QuickPanel.run(plugin, entry, redraw) end,
        hold_callback = help,
    } }
end

--- The switch a tile stands for, as the first row of its window: On and Off
--- side by side, the one in use marked. A held one says what the Settings row's
--- help says.
-- @param entry { item, menu_item } (QuickPanel.entry) of a switch
-- @return table ButtonTable entries
function QuickPanel.onOff(entry, redraw)
    local menu_item = entry.menu_item
    local help = helpOf(menu_item)
    local row = {}
    for i, on in ipairs({ true, false }) do
        local current = (menu_item.checked_func() == true) == on
        row[i] = {
            text = (current and "\u{25CF} " or "\u{25CB} ") .. (on and _("On") or _("Off")),
            callback = function()
                if not current then menu_item.callback(nil) end
                redraw()
            end,
            hold_callback = help,
        }
    end
    return row
end

--- A screen's panel rows, for whichever window shows them.
-- @param plugin the plugin's instance
-- @param screen_id the Settings screen's id in the schema ("translate_settings")
-- @param win table what a row has of the window (HoldWindow.show): redraw, close
-- @param own function(redraw, close)|nil the feature's own rows: a list of
--   button rows, each { [group = n,] { text, callback, hold_callback, enabled }, ... }
--   (a row closes nothing by itself). With `group` the row ends that group;
--   with `top = true` it stands first, above the screen's own rows (the values
--   of the one thing the panel was opened for); without either, the rows stand
--   together under a double line of their own, last.
-- @return table|nil button rows ({} = a double line); nil: there is no such screen
function QuickPanel.rows(plugin, screen_id, win, own)
    local groups = QuickPanel.groups(plugin, screen_id)
    if not groups then return nil end
    local grouped, loose, top = {}, {}, {}
    for _idx, row in ipairs(own and own(win.redraw, win.close) or {}) do
        local buttons = {}
        for _j, b in ipairs(row) do
            buttons[#buttons + 1] = { text = b.text, callback = b.callback, hold_callback = b.hold_callback, enabled = b.enabled }
        end
        if #buttons > 0 then
            if row.top then
                top[#top + 1] = buttons
            elseif row.group ~= nil then
                grouped[row.group] = grouped[row.group] or {}
                table.insert(grouped[row.group], buttons)
            else
                loose[#loose + 1] = buttons
            end
        end
    end

    local rows = {}
    for _idx, row in ipairs(top) do rows[#rows + 1] = row end
    for _g, group in ipairs(groups) do
        if #rows > 0 then rows[#rows + 1] = {} end
        for _idx, entry in ipairs(group) do
            rows[#rows + 1] = QuickPanel.buttons(plugin, entry, win.redraw)
        end
        for _idx, row in ipairs(grouped[group.number] or {}) do rows[#rows + 1] = row end
        grouped[group.number] = nil
    end
    -- a row for a group the screen does not have stands with the loose ones
    for _n, left in pairs(grouped) do
        for _idx, row in ipairs(left) do loose[#loose + 1] = row end
    end
    if #loose > 0 then
        if #rows > 0 then rows[#rows + 1] = {} end
        for _idx, row in ipairs(loose) do rows[#rows + 1] = row end
    end
    return rows
end

--- Whether a Settings page has a short panel to open.
function QuickPanel.has(plugin, screen_id)
    local screen = require("koassistant.ui.settings_schema"):getItemById(screen_id)
    return screen ~= nil and (screen.window ~= nil or #(QuickPanel.groups(plugin, screen_id) or {}) > 0)
end

--- Show a screen's panel, under the screen's own name.
-- @param opts table|nil
--   about        one sentence under the name: what the feature is
--   on_close()   the panel was closed (Close, a tap outside)
--   on_settings()  All Settings… was tapped: the Settings screen opens next
--   back()       that screen was closed
--   rows(redraw, close)  the caller's own rows (QuickPanel.rows, `own`)
--   file         the book it is opened for, for a page with a window of its own
-- @return table|nil the dialog, shown
function QuickPanel.show(plugin, screen_id, opts)
    opts = opts or {}
    local schema = require("koassistant.ui.settings_schema")
    local screen = schema:getItemById(screen_id)
    if not (screen and type(screen.items) == "table") then return nil end
    if screen.window then return require(screen.window).show(plugin, opts) end
    return require("koassistant.ui.hold_window").show{
        plugin = plugin,
        name = schema.nameOf(screen, plugin),
        about = opts.about,
        rows = function(win) return QuickPanel.rows(plugin, screen_id, win, opts.rows) end,
        settings = screen_id,
        leave = opts.on_settings, back = opts.back,
        on_close = opts.on_close and function() opts.on_close() end,
    }
end

return QuickPanel
