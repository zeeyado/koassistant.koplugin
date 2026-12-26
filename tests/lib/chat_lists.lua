-- The lists of chats (koassistant/chat/chat_history_dialog.lua) loaded on
-- stand-ins for KOReader's windows, for a test of what they do: a page is what
-- ChatList.page was handed, kept in the order the pages came.
--
--     require("chat_lists").with(function(CHD, pages)
--         CHD:showStarredChats(nil, manager, {}, nil)
--         pages[1].item_table[1].callback()
--     end)
--
-- Every module that `with` loaded or replaced is put back after it.

local Lists = {}

local NAME = "koassistant.chat.chat_history_dialog"

function Lists.with(fn)
    local ChatList = require("koassistant.chat.chat_list")
    local searchers = package.searchers or package.loaders -- luacheck: ignore
    local served = {}
    local function inert(name)
        if not (name:match("^ui/") or name:match("^apps/") or name == "dispatcher") then return nil end
        return function()
            served[#served + 1] = name
            local stub
            stub = setmetatable({}, { __index = function() return function() return stub end end,
                __call = function() return stub end })
            return stub
        end
    end
    local had, page = package.loaded[NAME], ChatList.page
    package.loaded[NAME] = nil
    local shown_pages = {}
    ChatList.page = function(o)
        -- (KOReader's list: five pages, open at the first)
        o.page, o.page_num = 1, 5
        o.onGotoPage = function(menu, n) menu.page = n end
        shown_pages[#shown_pages + 1] = o
        return o
    end
    table.insert(searchers, inert)
    local ok, err = pcall(function()
        fn(require(NAME), shown_pages)
    end)
    for i = #searchers, 1, -1 do if searchers[i] == inert then table.remove(searchers, i) end end
    for _idx, name in ipairs(served) do package.loaded[name] = nil end
    package.loaded[NAME], ChatList.page = had, page
    if not ok then error(err, 0) end
end

return Lists
