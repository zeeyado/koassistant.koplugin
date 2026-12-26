--[[--
KOReader's own functions, and those other plugins add to them, for the tiles of
a panel (B501): Toggle night mode, Table of contents, Font size: 22, a profile
of the reader's. They are what KOReader's Gesture manager, its profiles and its
hotkeys pick from: the list of its Dispatcher.

That list is a local of KOReader's file. What is in it is read from the menu
KOReader makes of it for those three (Dispatcher:addSubMenu). A row of that
menu asks the record it is made for whether its own function is in it, so a
record that notes what it is asked learns each row's function; and picking a
value writes it into the record. Reading runs no function: `run` alone does.

A function as a tile keeps it, its `run`: { [its id in KOReader's list] = the
value it is called with }, which is the record KOReader's execute takes. One that
takes no value has `true` there.

@module koassistant.ui.koreader_functions
]]

local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")

local KOReaderFunctions = {}

local function dispatcher()
    local Dispatcher = require("dispatcher")
    Dispatcher:init()
    return Dispatcher
end

-- What has to be open for the functions of a section, by the section's place in
-- the list (their names are in KOReader's language; the seven and their order are
-- the same in every release since 2024)
local PLACES = { [4] = "files", [5] = "book", [6] = "reflowable", [7] = "fixed" }

-- Of the section File browser, those that change the list of files itself. The
-- others (its search, its shortcuts) work in a book too, and KOReader offers them
-- there
local ON_THE_FILES = {
    set_display_mode = true, set_sort_by = true, set_reverse_sorting = true, set_mixed_sorting = true,
    set_flat_view = true, show_plus_menu = true, toggle_select_mode = true, refresh_content = true,
    folder_up = true,
}
KOReaderFunctions.ON_THE_FILES = ON_THE_FILES

local function readList()
    local asked
    local noting = setmetatable({}, { __index = function(_record, id) asked = id end })
    local held, menu = { record = noting }, {}
    -- (`profiles`: a number is then asked as for a profile, with no "gesture distance")
    dispatcher():addSubMenu({ profiles = true }, menu, held, "record")
    local list = { sections = {}, by_id = {} }
    -- (behind the sections stand the menu's rows about order and QuickMenus)
    for i = 1, menu.max_per_page or #menu do
        local rows = menu[i].sub_item_table
        local section = rows and { name = menu[i].text, functions = {} }
        if section then list.sections[#list.sections + 1] = section end
        for _idx, row in ipairs(rows or {}) do
            asked = nil
            row.checked_func()
            local id = asked
            -- (ours have tiles of their own)
            if id and id:sub(1, 12) ~= "koassistant_" then
                local one = { id = id, name = row.text or row.text_func(), place = PLACES[#list.sections] }
                if row.sub_item_table_func or row.sub_item_table then
                    function one.values()
                        -- (KOReader makes some of them when they are asked for: its fonts, its presets)
                        local ok, choices = pcall(function() return row.sub_item_table_func and row.sub_item_table_func() or row.sub_item_table end)
                        local values = {}
                        for j, choice in ipairs(ok and choices or {}) do
                            held.record = {}
                            choice.callback()
                            values[j] = { name = choice.text, value = held.record[id] }
                        end
                        return values
                    end
                elseif row.text_func then
                    function one.askNumber(now, on_pick)
                        held.record = { [id] = now }
                        row.callback({ updateItems = function() on_pick(held.record[id]) end })
                    end
                end
                table.insert(section.functions, one)
                -- (one in two sections needs a book where one of them does)
                if not list.by_id[id] or one.place then list.by_id[id] = one end
            end
        end
    end
    return list
end

--- KOReader's list as it is now: what this device has, with the plugins that are on.
-- @return table { sections = { { name, functions = { one, ... } }, ... }, by_id = { [id] = one } },
--   each `one`:
--     id, name    in KOReader's words
--     place       what has to be open: "files" (the file browser), "book", "reflowable",
--                 "fixed" (a book of that kind), nil: nothing
--     values      function|nil -> { { name, value }, ... }: what it can be called with,
--                 where that is picked from a list
--     askNumber   function(now, on_pick)|nil: the same for a number, in KOReader's own
--                 box, `now` in it; on_pick(number) runs at its OK alone
function KOReaderFunctions.list()
    local ok, list = pcall(readList)
    if ok then return list end
    logger.warn("KOAssistant: KOReader's list of functions could not be read:", list)
    return { sections = {}, by_id = {} }
end

--- What KOReader calls it, with its value ("Set night mode: on"), or nil for one that
--- is gone: its plugin is off, the profile was deleted.
function KOReaderFunctions.nameOf(run)
    local Dispatcher, id = dispatcher(), next(run)
    local name = Dispatcher:getNameFromItem(id)
    -- (it has the same words for whatever it does not know)
    if name == Dispatcher:getNameFromItem("") then return nil end
    -- (the words of a value may need a window that is not there)
    local ok, with_value = pcall(Dispatcher.getNameFromItem, Dispatcher, id, run)
    return ok and with_value or name
end

--- Whether it can do something where the reader is.
-- @param one a function of the list
-- @param ui KOReader's reader while a book is open, else nil
function KOReaderFunctions.fits(one, ui)
    if one.place == "files" then return ui == nil or not ON_THE_FILES[one.id] end
    if one.place == "reflowable" then return ui ~= nil and not ui.paging end
    if one.place == "fixed" then return ui ~= nil and ui.paging ~= nil end
    return one.place == nil or ui ~= nil
end

--- Makes KOReader do it. It tells the window on top and no other one: under a page
--- of ours neither the book nor the file browser would hear of it.
-- @param ui KOReader's reader, or its file browser
-- @return boolean false where another window is on top: nothing was done
function KOReaderFunctions.run(run, ui)
    local windows = UIManager._window_stack
    for i = #windows, 1, -1 do
        local window = windows[i].widget
        -- (a short notice lets everything through)
        if not window.toast then
            if window ~= ui then return false end
            break
        end
    end
    dispatcher():execute(run)
    return true
end

return KOReaderFunctions
