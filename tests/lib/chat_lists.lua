-- The lists of chats (koassistant/chat/chat_history_dialog.lua) loaded on
-- stand-ins for KOReader's windows, for a test of what they do: a page is what
-- ChatList.page was handed, kept in the order the pages came.
--
--     require("chat_lists").with(function(CHD, pages)
--         CHD:showStarredChats(nil, manager, {}, nil)
--         pages[1].item_table[1].callback()
--     end)
--
-- `flow` = the same with the windows recorded (ui_recorder), a shelf of saved
-- chats in memory and a child process that runs at once.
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

-- ── A shelf of saved chats ──────────────────────────────────────────────────

--- A chat: { id, title, time, said = questions and answers in turn, hidden =
--- what the message with the context carries, model, … }
function Lists.chat(o)
    local messages = { { role = "user", is_context = true, content = o.hidden or "The text of the book: a lighthouse." } }
    for i, text in ipairs(o.said or { "Who rings it?", "The keeper does." }) do
        messages[#messages + 1] = { role = i % 2 == 1 and "user" or "assistant", content = text }
    end
    return {
        id = o.id or "c1", title = o.title or "A chat", timestamp = o.time or 100, messages = messages,
        tags = o.tags, starred = o.starred, model = o.model or "m", launched_from = o.launched_from,
        prompt_action = o.action,
        original_highlighted_text = o.passage, book_title = o.book_title, book_author = o.book_author,
        launch_context = o.launch_context,
    }
end

local HARBOUR, LANTERN, GENERAL = "/books/harbour.epub", "/books/lantern.epub", "__GENERAL_CHATS__"
Lists.HARBOUR, Lists.LANTERN, Lists.GENERAL = HARBOUR, LANTERN, GENERAL
Lists.HARBOUR_DOC = { path = HARBOUR, title = "The Harbour" }

--- The chats of three places, with what the lists ask of the manager:
--- m.store[path] = the chats of a place, m.settled = how many places each
--- walk in a child process made ready first
function Lists.shelf()
    local chat = Lists.chat
    local m = { store = {
        [HARBOUR] = {
            chat({ id = "h1", time = 300, title = "Who rings", book_title = "The Harbour", said = { "Who rings the bell?", "Nobody." } }),
            chat({ id = "h2", time = 200, title = "Tides", book_title = "The Harbour", said = { "And the tides?", "Low." } }),
        },
        [LANTERN] = {
            chat({ id = "l1", time = 400, title = "A lantern", book_title = "The Lantern Road", said = { "Is there a bell?", "One." } }),
        },
        [GENERAL] = { chat({ id = "g1", time = 100, title = "Bells", said = { "How is a bell cast?", "In sand." } }) },
    }, settled = {} }
    local names = { [HARBOUR] = "The Harbour", [LANTERN] = "The Lantern Road", [GENERAL] = "General AI Chats" }
    function m.getChatsUnified(_m, _ui, path) return m.store[path] or {} end
    function m.getChatById(_m, path, id)
        for _idx, c in ipairs(m.store[path] or {}) do if c.id == id then return c end end
    end
    function m.chatPlaces() return { GENERAL, HARBOUR, LANTERN } end
    function m.settlePlaces(_m, places) m.settled[#m.settled + 1] = #places end
    function m.eachChat(_m, fn, places)
        for _idx, path in ipairs(places or m.chatPlaces()) do
            for _jdx, c in ipairs(m.store[path] or {}) do if fn(c, path) then return end end
        end
    end
    function m.findChats(_m, pass, places)
        local out = {}
        m:eachChat(function(c, path) if pass(c, path) then out[#out + 1] = { chat = c, document_path = path } end end, places)
        table.sort(out, function(a, b) return a.chat.timestamp > b.chat.timestamp end)
        return out
    end
    function m.getAllDocumentsUnified()
        local out = {}
        for _idx, path in ipairs(m.chatPlaces()) do
            local n = #(m.store[path] or {})
            if n > 0 then
                out[#out + 1] = { path = path, title = names[path], count = n, starred = 0,
                    author = path == HARBOUR and "A. Writer" or nil, last_modified = 1000000000 }
            end
        end
        return out
    end
    function m.deleteAllChatsForDocument(_m, path) m.store[path] = nil end
    function m.waitingNote() return "" end
    return m
end

--- A chat of the shelf is deleted
function Lists.drop(m, path, id)
    for i, c in ipairs(m.store[path]) do if c.id == id then table.remove(m.store[path], i) break end end
end

-- A result of the child process comes through a pipe: plain data alone
local function plain(value)
    local kind = type(value)
    if kind == "function" or kind == "userdata" then error("a " .. kind .. " came out of the child process", 0) end
    if kind ~= "table" then return end
    for k, v in pairs(value) do plain(k) plain(v) end
end

--- fn(CHD, pages, rec, m, walk): the lists on stand-ins. walk = { completed =
--- false for a wait the reader ends, runs, text = its message }
function Lists.flow(fn)
    local rec = require("ui_recorder").install({ "ui/widget/menu" })
    local Waiting = require("koassistant.ui.waiting")
    local had_run, had_trapper = Waiting.runInSubprocess, package.loaded["ui/trapper"]
    local walk = { completed = true, runs = 0 }
    Waiting.runInSubprocess = function(text, task)
        walk.runs, walk.text = walk.runs + 1, text
        if not walk.completed then return false end
        local result = task()
        plain(result)
        return true, result
    end
    package.loaded["ui/trapper"] = { wrap = function(_self, run) return run() end }
    local ok, err = pcall(Lists.with, function(CHD, pages) fn(CHD, pages, rec, Lists.shelf(), walk) end)
    package.loaded["ui/trapper"], Waiting.runInSubprocess = had_trapper, had_run
    rec:restore()
    if not ok then error(err, 0) end
end

--- A page's rows by their names
function Lists.rowsOf(page)
    local out = {}
    for i, row in ipairs(page.item_table) do out[i] = row.text end
    return table.concat(out, " | ")
end

--- A row's second line and what stands at its end
function Lists.detail(row)
    local r, d = row.list_row.right, row.list_row.detail
    return (type(d) == "function" and d() or d) .. " @ " .. (type(r) == "function" and r() or r)
end

function Lists.day(t) return os.date("%Y-%m-%d", t) end

return Lists
