-- KOReader's list of functions (its Dispatcher), as far as a test of the plugin
-- needs it: the menu KOReader makes of it, the words of one with its value, and
-- what it was given to run.
--
-- The menu's rows have the shape of KOReader's own (frontend/dispatcher.lua,
-- _addItem and addSubMenu); the headless scenario of the panels' KOReader tiles
-- reads the real one.
--
--   local List = require("koreader_list")
--   local dispatcher = List.new(List.FUNCTIONS)
--   dispatcher.executed          every record `execute` was given, in order
--
-- `new(functions, { built = true })`: the lists of values built with the menu, as
-- KOReader did until 2025, not when a row is opened.

local List = {}

-- { id, section (1 to 7), title, and for one with a value: args + toggle (a list), or
--   min + max (a number); off = this device does not have it }
List.FUNCTIONS = {
    { "history", 1, "History" },
    { "profile_exec_evening", 1, "Profile Evening" },
    { "load_dictionary_preset", 1, "Load dictionary preset", args = {}, toggle = {} },
    { "koassistant_settings", 1, "KOAssistant: Settings" },
    { "toggle_wifi", 2, "Toggle Wi-Fi", off = true },
    { "suspend", 2, "Sleep" },
    { "night_mode", 3, "Toggle night mode" },
    { "set_night_mode", 3, "Set night mode", args = { true, false }, toggle = { "on", "off" } },
    { "set_frontlight", 3, "Set frontlight brightness", min = 0, max = 24 },
    { "file_search", 4, "File search" },
    { "folder_up", 4, "Folder up" },
    { "toc", 5, "Table of contents" },
    { "koassistant_quick_actions", 5, "KOAssistant: Quick Actions" },
    { "h_page_margins", 6, "L/R Margins", args = { { 5, 5 }, { 10, 10 } }, toggle = { "5", "10" } },
    { "toggle_reflow", 7, "Toggle reflow" },
}
local SECTIONS = { "General", "Device", "Screen and lights", "File browser", "Reader", "Reflowable documents", "Fixed layout documents" }

function List.new(functions, opts)
    local by_id = {}
    for _idx, f in ipairs(functions) do by_id[f[1]] = f end
    local Dispatcher = { executed = {}, boxes = {} }

    function Dispatcher:init() self.ready = true end

    function Dispatcher:getNameFromItem(id, record)
        local f = by_id[id]
        if not f then return "Unknown item" end
        local value = record and record[id]
        if value == nil or not (f.args or f.min) then return f[3] end
        if f.min then return f[3] .. ": " .. value end
        for i, arg in ipairs(f.args) do
            if arg == value then return f[3] .. ": " .. f.toggle[i] end
        end
        return f[3] .. ": " .. (type(value) == "table" and value[1] .. " / " .. value[2] or tostring(value))
    end

    local function rowOf(f, caller, held, key)
        local id = f[1]
        local function set(value, menu)
            if held[key] == nil then held[key] = {} end
            held[key][id] = value
            caller.updated = true
            if menu then menu:updateItems() end
        end
        local row = { checked_func = function() return held[key] ~= nil and held[key][id] ~= nil end }
        if not (f.args or f.min) then
            row.text = f[3]
            row.callback = function(menu) set((held[key] == nil or held[key][id] == nil) and true or nil, menu) end
            return row
        end
        row.text_func = function() return Dispatcher:getNameFromItem(id, held[key]) end
        if f.min then
            -- (KOReader's box: a test presses its OK by `boxes[n].ok(value)`)
            row.callback = function(menu)
                table.insert(Dispatcher.boxes, { title = f[3], profiles = caller.profiles ~= nil,
                    now = held[key] ~= nil and held[key][id] or nil, ok = function(value) set(value, menu) end })
            end
            return row
        end
        local function values()
            if f.broken then error("no list of values here") end
            local choices = {}
            for i, arg in ipairs(f.args) do
                choices[i] = { text = f.toggle[i], callback = function() set(arg) end }
            end
            return choices
        end
        if opts and opts.built then row.sub_item_table = values() else row.sub_item_table_func = values end
        return row
    end

    function Dispatcher:addSubMenu(caller, menu, held, key)
        if not self.ready then error("not started") end
        menu[1] = { text = "Nothing", checked_func = function() return false end }
        for i, name in ipairs(SECTIONS) do
            local rows = {}
            for _idx, f in ipairs(functions) do
                if f[2] == i and not f.off then rows[#rows + 1] = rowOf(f, caller, held, key) end
            end
            menu[#menu + 1] = { text = name, sub_item_table = rows }
        end
        menu.max_per_page = #menu
        menu[#menu + 1] = { text = "Arrange actions" }
        menu[#menu + 1] = { text = "QuickMenu position", sub_item_table = { { text = "top", checked_func = function() return false end } } }
    end

    function Dispatcher:execute(record) table.insert(self.executed, record) end

    return Dispatcher
end

return List
