--[[--
The plugin's own Settings window (AskGPT:onKOAssistantSettings: the gesture, the panels'
More Settings…, every All Settings… row): KOReader's menu over the whole width, with our
settings as its one tab. What a tap opens (SettingsOrder.OPEN) is in KOReader's own menu
alone: this window is for the settings.

Two things of ours in it:

- the page's name stands in the bar, beside the gear. KOReader's menu says nowhere on
  which page it is, and its own bar is full of icons; this one has room. A list brings its
  name along (`page_title` on its table: SettingsManager:createMenuItem); one that has
  none is called what the list it was opened from is;
- it opens on what is asked for by its id in the schema.

@module koassistant.ui.settings_window
]]

local _ = require("koassistant.core.gettext")

local SettingsWindow = {}

local function schema() return require("koassistant.ui.settings_schema") end

--- The rows to tap on the way to what is asked for, by their ids, the outermost first:
--- a page or a list is opened, a row that runs something is run, as a tap on it does
--- (Search Settings… from a panel); for a switch or a number the page it stands on. Pure.
-- @param id string|nil a row's or a page's id, or a provider's row (SettingsSchema.providerRow:
--   its page under Providers & Keys); nil, or none of ours: the first page
function SettingsWindow.wayTo(id)
    if type(id) == "string" and id:sub(1, #schema().PROVIDER_ROW) == schema().PROVIDER_ROW then
        local way = SettingsWindow.wayTo("api_keys")
        way[#way + 1] = id
        return way
    end
    local item = type(id) == "string" and schema():getItemById(id)
    local way = {}
    if not item then return way end
    -- (a setting that another row stands for: that row)
    if schema().holder[id] then item = schema().holder[id] end
    for i, page in ipairs(schema().above[item.id] or {}) do way[i] = page.id end
    if item.provider then way[#way + 1] = schema().providerRow(item.provider) end
    if item.type == "action" or item.type == "submenu" or item.options then way[#way + 1] = item.id end
    return way
end

--- What the list that is open is called.
-- @param menu a TouchMenu: item_table, and item_table_stack = the ones it was opened from
function SettingsWindow.titleOf(menu)
    local stack = menu.item_table_stack or {}
    for depth = #stack + 1, 1, -1 do
        local list = depth > #stack and menu.item_table or stack[depth]
        local title = list and list.page_title
        if type(title) == "function" then title = title() end
        if title then return title end
    end
end

-- The page's name in the menu's bar, made again with every page
local function nameInBar(menu)
    local bar = menu.bar
    if not (bar and bar.paintTo and bar.icon_widgets and bar.icon_widgets[1]) then return end
    local Font = require("ui/font")
    local TextWidget = require("ui/widget/textwidget")
    local width = menu.width
    -- (as far from the middle on both sides as the gear reaches on one)
    local room = width - 2 * bar.icon_widgets[1]:getSize().w
    local name
    local function set()
        if name then name:free() end
        name = TextWidget:new{ text = SettingsWindow.titleOf(menu) or "", face = Font:getFace("smalltfont"), max_width = room }
    end
    local update, paint = menu.updateItems, bar.paintTo
    menu.updateItems = function(...)
        set()
        return update(...)
    end
    bar.paintTo = function(self, bb, x, y)
        paint(self, bb, x, y)
        local size = name:getSize()
        name:paintTo(bb, x + math.floor((width - size.w) / 2), y + math.floor((self.dimen.h - size.h) / 2))
    end
    set()
end

--- Show the window.
-- @param plugin the plugin's instance, initialized
-- @param open_id string|nil what it opens on (SettingsWindow.wayTo)
-- @param on_close function|nil runs once the window is closed (a picker's All Settings…
--   row: what stands under it shows the values as they are then)
function SettingsWindow.show(plugin, open_id, on_close)
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Screen = require("device").screen
    local SettingsManager = require("koassistant.ui.settings_manager")
    local TouchMenu = require("ui/widget/touchmenu")
    local UIManager = require("ui/uimanager")

    local items = SettingsManager:generateMenuFromSchema(plugin, schema(), schema().settings)
    items.icon = "appbar.settings"  -- TouchMenu builds its icon bar from each tab's .icon
    items.page_title = _("KOAssistant Settings")
    local container = CenterContainer:new{
        covers_header = true,
        ignore = "height",
        dimen = Screen:getSize(),
    }
    local menu = TouchMenu:new{
        width = Screen:getWidth(),
        tab_item_table = { items },
        show_parent = container,
    }
    menu.close_callback = function()
        UIManager:close(container)
        if type(on_close) == "function" then on_close() end
    end
    nameInBar(menu)
    container[1] = menu
    UIManager:show(container)
    for _idx, id in ipairs(menu.onMenuSelect and SettingsWindow.wayTo(open_id) or {}) do
        local row
        for _i, item in ipairs(menu.item_table) do
            if item.menu_item_id == id then row = item end
        end
        -- (a row the menu does not show now: as far as it goes)
        if not row then break end
        menu:onMenuSelect(row)
    end
    return menu
end

return SettingsWindow
