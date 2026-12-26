--[[--
The menu that hangs from a title bar's icon (a page's ☰).

One way for every page that lists a few rows of its own behind the icon: the
rows under the icon that opened them, as wide as their text, left-aligned, no
title of their own (the page names itself); a tap closes the menu and then
runs the row.

A full page of the plugin covers the reader, and with it KOReader's gestures
(the one that opens Quick Settings among them), so every such page's menu
ends with the way to the settings: one row, Quick Settings, under a double
line (settingsRow; the panel's own More Settings tile leads to the rest).
`show` adds it when handed the plugin; a menu a page still builds by hand
adds it with `withSettings`.

The lists that cross all books (chats, notebooks, artifacts, pictures) lead to
one another: each one's menu starts with the same rows (`places`).

@module koassistant.ui.icon_menu
]]

local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")

local IconMenu = {}

--- The row every full page's menu ends with: the Quick Settings panel, over
--- the page.
-- @param plugin the plugin's instance (nil = no row)
-- @return table|nil { text, callback }
function IconMenu.settingsRow(plugin)
    if not (plugin and plugin.onKOAssistantAISettings) then return nil end
    return { text = _("Quick Settings"), callback = function() plugin:onKOAssistantAISettings() end }
end

--- A hand-built page menu's rows (a ButtonDialog's `buttons`) with the
--- settings row added under a double line.
-- @param buttons the dialog's rows, written to and returned
-- @param plugin the plugin's instance (nil = nothing added)
-- @param close function that closes the menu, run before the panel opens
function IconMenu.withSettings(buttons, plugin, close)
    local row = IconMenu.settingsRow(plugin)
    if not row then return buttons end
    -- (a page with no rows of its own: the settings row alone)
    if #buttons > 0 then buttons[#buttons + 1] = {} end
    buttons[#buttons + 1] = {{
        text = row.text,
        align = "left",
        callback = function()
            if close then close() end
            row.callback()
        end,
    }}
    return buttons
end

-- The lists that cross all books, in the order every one's menu shows them,
-- by the names their pages have
local PLACES = {
    { id = "chats", text = _("Chat History"),
      -- (all_books: from a page that crosses books the reader lands on every
      -- book's chats, not on those of the book that happens to be open)
      open = function(plugin) plugin:showChatHistory({ all_books = true }) end },
    { id = "notebooks", text = _("Notebooks"), open = function(plugin) plugin:showNotebookBrowser() end },
    { id = "artifacts", text = _("Artifacts"), open = function(plugin) plugin:showArtifactBrowser() end },
    { id = "images", text = _("Generated Images"), open = function(plugin) plugin:showImageBrowser() end },
}

--- The rows that lead from one of these lists to the others, for the top of
--- each one's menu: always the same rows in the same order, the list that is
--- open greyed, " →" on every row that leaves the page. The page closes once
--- the other list is on the screen: a list with nothing to show only says so,
--- and the reader stays where they were.
--- @param here string|nil the list that is open ("chats", "notebooks", "artifacts", "images"); nil on a
---   page inside one (the chats by domain), where that list's own row leads back
--- @param plugin table|nil the plugin's instance (nil = the rows do nothing)
--- @param close function closes the page the rows stand on
--- @param own table|nil { [id] = function }: how a page opens one of the lists itself (it closes itself then)
--- @return table rows for `show`
function IconMenu.places(here, plugin, close, own)
    local rows = {}
    for _idx, place in ipairs(PLACES) do
        if place.id == here then
            rows[#rows + 1] = { text = place.text, enabled = false, callback = function() end }
        else
            rows[#rows + 1] = { text = place.text .. " →", callback = own and own[place.id] or function()
                if not plugin then return end
                local before = UIManager:getTopmostVisibleWidget()
                place.open(plugin)
                local now = UIManager:getTopmostVisibleWidget()
                if now and now ~= before and now.title_bar then close() end
            end }
        end
    end
    return rows
end

--- Show the rows under the page's left title-bar icon.
--- @param menu table the page: a Menu whose title bar has a left icon
--- @param rows table { { text, callback, enabled }, ... }; an empty one ({}) is a double line
--- @param plugin the plugin's instance: the settings row is added last (nil = the rows alone)
--- @return table the dialog, shown
function IconMenu.show(menu, rows, plugin)
    local dialog
    local buttons = {}
    for _idx, row in ipairs(rows) do
        local run = row.callback
        -- (an empty row is what ButtonTable draws as two lines with a gap,
        -- and what a key's cursor passes over)
        buttons[#buttons + 1] = row.text and {{
            text = row.text,
            enabled = row.enabled,
            align = "left",
            callback = function()
                UIManager:close(dialog)
                run()
            end,
        }} or {}
    end
    IconMenu.withSettings(buttons, plugin, function() UIManager:close(dialog) end)
    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = function()
            return menu.title_bar.left_button.image.dimen, true
        end,
    }
    UIManager:show(dialog)
    return dialog
end

return IconMenu
