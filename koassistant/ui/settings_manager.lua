local _ = require("koassistant.core.gettext")
local Constants = require("koassistant.core.constants")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template

local SettingsManager = {}

--- What a setting is on: the stored value, the schema's default where none is stored
function SettingsManager:valueOf(plugin, item)
    local value = self:getSettingValue(plugin, item.path or item.id)
    if value == nil then return item.default end
    return value
end

-- Words that may depend on the settings
local function words(text, plugin)
    if type(text) == "function" then return text(plugin) end
    return text
end

--- The option a row's list is on, nil when what is stored is none of them. A row that
--- stands for several settings (`of`) is on the first option whose `set` they all are.
function SettingsManager:currentOption(plugin, item, schema)
    for _idx, option in ipairs(item.options) do
        local on = true
        if item.of then
            for id, value in pairs(option.set) do
                on = on and self:valueOf(plugin, schema:getItemById(id)) == value
            end
        else
            on = option.value == self:valueOf(plugin, item)
        end
        if on then return option end
    end
end

-- Puts a row on one of its options. Who has to know (on_change(value, plugin, the value
-- before)) is told once everything is stored: at every pick by a setting with a list of
-- its own, for a row of several settings by those that changed
local function pickOption(self, plugin, item, option, schema)
    local tell = {}
    local function put(row, value)
        local before = self:valueOf(plugin, row)
        self:setSettingValue(plugin, row.path or row.id, value)
        if row.on_change then tell[#tell + 1] = function() row.on_change(value, plugin, before) end end
    end
    if item.of then
        for _idx, id in ipairs(item.of) do
            local row, value = schema:getItemById(id), option.set[id]
            if value ~= nil and value ~= self:valueOf(plugin, row) then put(row, value) end
        end
    else
        put(item, option.value)
    end
    plugin:updateConfigFromSettings()
    for _idx, told in ipairs(tell) do told() end
end

-- A list's own rows: one to tick for each option
local function optionItems(self, plugin, item, schema)
    local items = {}
    for _idx, option in ipairs(item.options or {}) do
        local label = option.label or option.text
        items[#items + 1] = {
            text = type(label) ~= "function" and label or nil,
            text_func = type(label) == "function" and function() return label(plugin) end or nil,
            radio = true,
            checked_func = function() return self:currentOption(plugin, item, schema) == option end,
            callback = function() pickOption(self, plugin, item, option, schema) end,
            keep_menu_open = true,
        }
    end
    return items
end

-- What opens a box of its own over the list it stands in
local OPENS_BOX = { spinner = true, number = true, text = true, action = true }

--- The rows at the end of a list that belong to one of its choices (`foot`): how many
--- days "After 7 days" are
function SettingsManager:addFoot(plugin, item, items, schema)
    for i, row in ipairs(item.foot_rows or {}) do
        local menu_item = self:createMenuItem(plugin, row, schema)
        if menu_item then
            if i == 1 and items[#items] then items[#items].separator = true end
            -- (a list shown as a popup makes room for the box, and is back after it)
            menu_item.opens_dialog = OPENS_BOX[row.type]
            items[#items + 1] = menu_item
        end
    end
    return items
end

-- Generate menu items from the settings schema
-- @param items the rows to show: schema.items (all of the menu, the default) or
--   schema.settings (without what a tap opens)
function SettingsManager:generateMenuFromSchema(plugin, schema, items)
    local menu_items = {}

    for _idx, item in ipairs(items or schema.items) do
        local menu_item = self:createMenuItem(plugin, item, schema)
        if menu_item then
            table.insert(menu_items, menu_item)
        end
    end

    return menu_items
end

-- Create a single menu item based on its schema definition
function SettingsManager:createMenuItem(plugin, item, schema)
    -- Check visibility first - if visible_func returns false, skip this item entirely
    if item.visible_func then
        local visible = item.visible_func(plugin)
        if not visible then
            return nil
        end
    end

    -- (KOReader's own field: a menu finds the row again by it when its list is left)
    local menu_item = { menu_item_id = item.id }

    -- Support for dynamic text labels via text_func
    if item.text_func then
        menu_item.text_func = function()
            return item.text_func(plugin)
        end
    else
        menu_item.text = item.text or item.id
    end

    -- Support for separator line after this item
    if item.separator then
        menu_item.separator = true
    end

    menu_item.enabled_func = function()
        -- First check if the item is explicitly disabled
        if item.enabled == false then
            return false
        end

        -- Check custom enabled_func from schema
        if item.enabled_func then
            if not item.enabled_func(plugin) then
                return false
            end
        end

        -- Then check dependencies
        if item.depends_on then
            local SettingsSchema = require("koassistant.ui.settings_schema")

            -- Helper to check a single dependency condition
            local function checkCondition(dep)
                local dep_item = SettingsSchema:getItemById(dep.id) or { id = dep.id }
                return self:valueOf(plugin, dep_item) == dep.value
            end

            -- Check if it's an array of conditions (all must be true)
            if item.depends_on[1] then
                for _idx, dep in ipairs(item.depends_on) do
                    if not checkCondition(dep) then
                        return false
                    end
                end
                return true
            elseif item.depends_on.id then
                -- Single condition with id and value
                return checkCondition(item.depends_on)
            else
                -- Simple dependency - just check if has value
                local dependency_value = self:getSettingValue(plugin, item.depends_on)
                return dependency_value ~= nil
            end
        end
        return true
    end

    -- Support for help_text (string or function(plugin): asked again at a long press, since
    -- what it says may have changed while the menu stood there)
    if item.help_text then
        menu_item.help_text = words(item.help_text, plugin)
        if type(item.help_text) == "function" then
            menu_item.help_text_func = function() return item.help_text(plugin) end
        end
    end
    
    if item.type == "toggle" then
        -- (`turned`: the row says the opposite of what is stored)
        local function on()
            return (self:valueOf(plugin, item) == true) ~= (item.turned == true)
        end
        menu_item.checked_func = on
        menu_item.callback = function(touchmenu_instance)
            local value = on() == (item.turned == true)
            self:setSettingValue(plugin, item.path or item.id, value)
            plugin:updateConfigFromSettings()

            -- Call on_change callback if provided
            if item.on_change then
                item.on_change(value, plugin)
            end

            -- If this toggle affects dependencies, refresh the menu
            if item.refresh_menu then
                if touchmenu_instance then
                    touchmenu_instance:updateItems()
                end
            end
        end
        menu_item.keep_menu_open = true

    elseif item.type == "radio" or item.type == "dropdown" then
        -- One of several values. A dropdown says its name and its value by itself; a radio
        -- row has a text_func for that, or shows its name alone
        if item.type == "dropdown" then
            menu_item.text_func = function()
                local option = self:currentOption(plugin, item, schema)
                local value = option and words(option.short or option.label, plugin)
                    or tostring(self:valueOf(plugin, item) or "?")
                return T(_("%1: %2"), item.text, value)
            end
        end
        menu_item.sub_item_table = self:addFoot(plugin, item, optionItems(self, plugin, item, schema), schema)

    elseif item.type == "number" then
        menu_item.callback = function()
            local InputDialog = require("ui/widget/inputdialog")
            local UIManager = require("ui/uimanager")
            local current_value = self:getSettingValue(plugin, item.path or item.id) or item.default
            
            local dialog
            dialog = InputDialog:new{
                title = item.text,
                description = item.description,
                input = tostring(current_value),
                input_type = "number",
                buttons = {
                    {
                        {
                            text = _("Close"),
                            id = "close",
                            callback = function()
                                UIManager:close(dialog)
                            end,
                        },
                        {
                            text = _("OK"),
                            callback = function()
                                local value = tonumber(dialog:getInputText())
                                local valid, err = schema:validateSetting(item.id, value)
                                if valid then
                                    self:setSettingValue(plugin, item.path or item.id, value)
                                    plugin:updateConfigFromSettings()
                                    UIManager:close(dialog)
                                else
                                    local InfoMessage = require("ui/widget/infomessage")
                                    UIManager:show(InfoMessage:new{
                                        text = err or _("Invalid value"),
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

    elseif item.type == "spinner" then
        -- Spinner widget for numbers (like Temperature, Thinking Budget)
        -- This branch owns text_func (a schema-declared one would be clobbered), so a
        -- spinner that needs a live annotation declares `suffix_func` instead.
        menu_item.text_func = function()
            local value = self:getSettingValue(plugin, item.path or item.id) or item.default
            local formatted
            if item.precision then
                formatted = string.format(item.precision, value)
            else
                formatted = tostring(value)
            end
            local label = T(_("%1: %2"), item.text, formatted)
            local suffix = item.suffix_func and item.suffix_func(plugin)
            if suffix and suffix ~= "" then
                label = T(_("%1 • %2"), label, suffix)
            end
            return label
        end
        menu_item.callback = function(touchmenu_instance)
            local SpinWidget = require("ui/widget/spinwidget")
            local UIManager = require("ui/uimanager")
            local current = self:getSettingValue(plugin, item.path or item.id) or item.default
            local spin = SpinWidget:new{
                value = current,
                value_min = item.min or 0,
                value_max = item.max or 100,
                value_step = item.step or 1,
                precision = item.precision,
                ok_text = _("Set"),
                title_text = item.title or item.text,
                info_text = item.info_text or item.description,
                default_value = item.default,  -- Enables "Use default" button
                callback = function(spin)
                    self:setSettingValue(plugin, item.path or item.id, spin.value)
                    plugin:updateConfigFromSettings()
                    if touchmenu_instance then
                        touchmenu_instance:updateItems()
                    end
                end,
            }
            UIManager:show(spin)
        end
        menu_item.keep_menu_open = true

    elseif item.type == "text" then
        menu_item.callback = function()
            local InputDialog = require("ui/widget/inputdialog")
            local UIManager = require("ui/uimanager")
            local current_value = self:getSettingValue(plugin, item.path or item.id)
            -- Only use default if current_value is nil or empty string
            if current_value == nil or current_value == "" then
                current_value = item.default or ""
            end
            
            local dialog
            dialog = InputDialog:new{
                title = item.text,
                input = current_value,
                input_hint = item.description,
                buttons = {
                    {
                        {
                            text = _("Close"),
                            id = "close",
                            callback = function()
                                UIManager:close(dialog)
                            end,
                        },
                        {
                            text = _("OK"),
                            is_enter_default = true,
                            callback = function()
                                local value = dialog:getInputText()
                                self:setSettingValue(plugin, item.path or item.id, value)
                                plugin:updateConfigFromSettings()
                                UIManager:close(dialog)
                            end,
                        },
                    },
                },
            }
            UIManager:show(dialog)
            dialog:onShowKeyboard()
        end

    elseif item.type == "action" then
        -- Action button
        if item.confirm then
            menu_item.callback = function(touchmenu_instance)
                local ConfirmBox = require("ui/widget/confirmbox")
                local UIManager = require("ui/uimanager")
                -- (a function where the question depends on what there is now)
                local confirm_text = item.confirm_text
                if type(confirm_text) == "function" then confirm_text = confirm_text() end
                UIManager:show(ConfirmBox:new{
                    text = confirm_text or _("Are you sure?"),
                    ok_callback = function()
                        if plugin[item.callback] then
                            plugin[item.callback](plugin, touchmenu_instance)
                        else
                            logger.warn("Settings action callback not found:", item.callback)
                        end
                    end,
                })
            end
        else
            menu_item.callback = function(touchmenu_instance)
                if plugin[item.callback] then
                    plugin[item.callback](plugin, touchmenu_instance)
                else
                    logger.warn("Settings action callback not found:", item.callback)
                end
            end
        end
        -- Support keep_menu_open for action items
        if item.keep_menu_open then
            menu_item.keep_menu_open = true
        end
        
    elseif item.type == "submenu" then
        if item.callback then
            -- Callback-based submenu
            menu_item.sub_item_table_func = function()
                if plugin[item.callback] then
                    return plugin[item.callback](plugin)
                else
                    logger.warn("Submenu callback not found:", item.callback)
                    return {}
                end
            end
        elseif item.list_of then
            -- The list of another row; which one, the settings decide
            menu_item.sub_item_table_func = function()
                local other = schema:getItemById(item.list_of(plugin) or "")
                local shown = other and self:createMenuItem(plugin, other, schema)
                return shown and (shown.sub_item_table or shown.sub_item_table_func()) or {}
            end
        elseif item.dynamic then
            -- Dynamic submenu (like provider config)
            menu_item.sub_item_table_func = function()
                return plugin:getProviderConfigMenuItems()
            end
        elseif item.items then
            -- Static submenu with predefined items
            menu_item.sub_item_table = self:generateMenuFromSchema(plugin, schema, item.items)
        end
        -- `box`: the first of the settings it stands for is a switch, and that switch is a
        -- box before the name. A tap on the box turns it over, a tap on the name opens the
        -- list (KOReader's own way, as on its page Font-family fonts)
        if item.box then
            local switch = self:createMenuItem(plugin, schema:getItemById(item.of[1]), schema)
            menu_item.checked_func, menu_item.checkmark_callback = switch.checked_func, switch.callback
        end
    end

    -- What a list is called, for the window that says so on top of it (settings_window.lua;
    -- asked there alone: some names are worked out)
    local function title() return require("koassistant.ui.settings_schema").nameOf(item, plugin) end
    if menu_item.sub_item_table then
        menu_item.sub_item_table.page_title = title
    elseif menu_item.sub_item_table_func then
        local build = menu_item.sub_item_table_func
        menu_item.sub_item_table_func = function()
            local items = build()
            items.page_title = title
            return items
        end
    end

    -- Apply optional emoji prefix (gated behind enable_emoji_icons setting)
    -- Must run AFTER type-specific handlers which may create/replace text_func
    if item.emoji then
        if menu_item.text_func then
            local original_func = menu_item.text_func
            menu_item.text_func = function()
                local f = plugin.settings:readSetting("features") or {}
                return Constants.getEmojiText(item.emoji, original_func(), f.enable_emoji_icons ~= false)
            end
        elseif menu_item.text then
            local original_text = menu_item.text
            menu_item.text_func = function()
                local f = plugin.settings:readSetting("features") or {}
                return Constants.getEmojiText(item.emoji, original_text, f.enable_emoji_icons ~= false)
            end
            menu_item.text = nil
        end
    end

    return menu_item
end

-- Get a setting value using dot notation path
function SettingsManager:getSettingValue(plugin, path)
    if not path then return nil end
    
    local parts = {}
    for part in string.gmatch(path, "[^%.]+") do
        table.insert(parts, part)
    end
    
    local value = plugin.settings.data
    for _idx, part in ipairs(parts) do
        if type(value) == "table" then
            value = value[part]
        else
            return nil
        end
    end
    
    return value
end

-- Set a setting value using dot notation path
function SettingsManager:setSettingValue(plugin, path, value)
    if not path then return end
    
    local parts = {}
    for part in path:gmatch("[^%.]+") do
        table.insert(parts, part)
    end
    
    local current = plugin.settings.data
    for i = 1, #parts - 1 do
        local part = parts[i]
        if type(current[part]) ~= "table" then
            current[part] = {}
        end
        current = current[part]
    end
    
    current[parts[#parts]] = value
    plugin.settings:flush()
end

return SettingsManager