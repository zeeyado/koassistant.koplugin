-- Where a chat was started stays on its record through every save (B822), and
-- every save of a chat goes through one builder of that record (B930).
--
-- A chat about an X-Ray entry is an ordinary chat of its book with a mark,
-- `launched_from = "xray_chat"`, and the X-Ray browser's X-Ray chats row lists
-- the chats that carry it (a chat about a saved result carries "artifact").
-- The store replaces a chat's record whole at every save, so what a save does
-- not hand on is lost: the two saves after a reply to a chat CONTINUED from
-- the chat list dropped the mark, and the chat left the row at its first reply
-- (measured in the real app: 1 of 2 chats left on the row). The id of the
-- action that started a chat rides the record the same way (ref #97): an
-- action finds its earlier runs by it.
--
-- Until B930 six places built that record by hand. ChatHistoryManager's
-- saveConversation is the one builder now, and this file runs it on data: a
-- first save, a save after a reply, and the saves of a chat opened from Chat
-- History. The real-app run continues an X-Ray chat from its row and replies.
--
-- Run: lua tests/unit/test_chat_record_kind.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  Where a chat was started stays on its record")
print(string.rep("=", 50))

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local function count(src, needle)
    local n, from = 0, 1
    while true do
        local a, b = src:find(needle, from, true)
        if not a then return n end
        n, from = n + 1, b + 1
    end
end

local ChatHistoryManager = require("koassistant.chat.chat_history_manager")
local BackgroundTasks = require("koassistant.ui.background_tasks")
local MessageHistory = require("koassistant.request.message_history")

-- The store as saveConversation sees it: what was written, by path and id
local BOOK = "/books/lantern.epub"
local store
local manager = setmetatable({
    getChatById = function(_self, path, id)
        return store[path] and store[path][id] or nil
    end,
    saveGeneralChat = function(_self, record)
        store["__GENERAL_CHATS__"][record.id] = record
        return record.id
    end,
    saveLibraryChat = function(_self, record)
        store["__LIBRARY_CHATS__"][record.id] = record
        return record.id
    end,
    saveChatToDocSettings = function(_self, ui, record)
        store.ui = ui
        store[BOOK][record.id] = record
        return record.id
    end,
}, { __index = ChatHistoryManager })
local function fresh()
    store = { [BOOK] = {}, ["__GENERAL_CHATS__"] = {}, ["__LIBRARY_CHATS__"] = {} }
end
local function only(path)
    local id, record = next(store[path])
    TestRunner:assertEqual(next(store[path], id), nil, "one record of one chat")
    return record, id
end

-- A chat as a question about an X-Ray entry starts it
local function xrayChat()
    local history = MessageHistory:new(nil, "Explain", "explain")
    history.launched_from = "xray_chat"
    history.data_kinds = { "book_text" }
    history.provider = "one"
    history.domain = "history"
    history.used_cache, history.cached_progress, history.cache_action_id = true, "40%", "xray"
    history.book_text_truncated, history.book_text_coverage_start, history.book_text_coverage_end = true, 10, 40
    history.unavailable_data = { "highlights" }
    history:addUserMessage("[Context]", true)
    history:addUserMessage("Who is Orsolya Venn?")
    history:addAssistantMessage("The keeper of the light.", "a-model")
    return history
end
local CONFIG = { provider = "one", model = "a-model", system = { text = "the system prompt" }, features = {} }
local SPEC = { path = BOOK, config = CONFIG, highlighted_text = "the lamp room",
    book_metadata = { title = "The Lantern Road", author = "Ada Venn" }, launch_context = { title = "Another Book" } }

TestRunner:test("a chat's first save: the mark, the action, the book, what its answer was made from", function()
    fresh()
    local history = xrayChat()
    local ui = {}
    SPEC.ui = ui
    local id = manager:saveConversation(history, SPEC)
    local record, key = only(BOOK)
    TestRunner:assertEqual(id, history.conversation_id, "the chat keeps the id it was born with")
    TestRunner:assertEqual(key, id)
    TestRunner:assertEqual(history.chat_id, id, "and is known as saved")
    TestRunner:assertTrue(store.ui == ui, "written through the open reader")
    TestRunner:assertEqual(record.launched_from .. "," .. record.action_id .. "," .. record.prompt_action, "xray_chat,explain,Explain")
    TestRunner:assertEqual(record.book_title .. "," .. record.book_author, "The Lantern Road,Ada Venn")
    TestRunner:assertEqual(record.launch_context.title, "Another Book", "where it was started, when that is not over its own book")
    TestRunner:assertEqual(record.original_highlighted_text .. "," .. record.metadata.original_highlighted_text,
        "the lamp room,the lamp room", "its passage, in both places it is read from")
    TestRunner:assertEqual(record.domain .. "," .. record.metadata.domain, "history,history")
    TestRunner:assertEqual(record.data_kinds[1] .. "," .. record.provider, "book_text,one", "what it was given, and who answered")
    TestRunner:assertEqual(record.system_metadata.text, "the system prompt", "for the debug view")
    TestRunner:assertEqual(tostring(record.used_cache) .. "," .. record.cached_progress .. "," .. record.cache_action_id, "true,40%,xray")
    TestRunner:assertEqual(tostring(record.book_text_truncated) .. "," .. record.book_text_coverage_start .. "," .. record.book_text_coverage_end,
        "true,10,40")
    TestRunner:assertEqual(record.unavailable_data[1], "highlights")
    TestRunner:assertEqual(#record.messages, 3)
    TestRunner:assertEqual(record.model, "a-model")
    TestRunner:assertEqual(record.title, history:getSuggestedTitle(), "a title of its own making")
    TestRunner:assertEqual(#record.tags, 0)
end)

TestRunner:test("the save after a reply: the same record, whole, and what the reader changed in the list stays", function()
    fresh()
    local history = xrayChat()
    local id = manager:saveConversation(history, SPEC)
    -- in Chat History meanwhile: another name, a tag, a star
    store[BOOK][id].title, store[BOOK][id].tags, store[BOOK][id].starred = "The keeper", { "people" }, true
    history:addUserMessage("And her brother?")
    history:addAssistantMessage("Drowned at the narrows.", "b-model")
    TestRunner:assertEqual(manager:saveConversation(history, SPEC), id)
    local record = only(BOOK)
    TestRunner:assertEqual(#record.messages .. "," .. record.model, "5,b-model")
    TestRunner:assertEqual(record.title .. "," .. record.tags[1] .. "," .. tostring(record.starred), "The keeper,people,true")
    TestRunner:assertEqual(record.launched_from .. "," .. record.action_id, "xray_chat,explain", "the mark and the action's id")
    TestRunner:assertEqual(record.data_kinds[1], "book_text", "and the kinds: a reopened chat asks by them")
end)

TestRunner:test("a chat opened from Chat History: every save after a reply carries on what its record held", function()
    fresh()
    local first = xrayChat()
    local id = manager:saveConversation(first, SPEC)
    local chat = store[BOOK][id]
    chat.title = "The keeper"
    -- (as continueChat makes its history from the record)
    local history = MessageHistory:fromSavedMessages(chat.messages, chat.model, chat.id, chat.prompt_action,
        chat.launch_context, { launched_from = chat.launched_from, action_id = chat.action_id })
    history:addUserMessage("And her brother?")
    history:addAssistantMessage("Drowned at the narrows.", "c-model")
    local config = { provider = "two", model = "c-model", features = {} }
    TestRunner:assertEqual(manager:saveConversation(history, { from = chat, path = BOOK, config = config }), id)
    local record = only(BOOK)
    TestRunner:assertTrue(record ~= chat, "a new record: the one that was read is not written into")
    TestRunner:assertEqual(#chat.messages, 3, "(nor its messages)")
    TestRunner:assertEqual(#record.messages .. "," .. record.model .. "," .. record.provider, "5,c-model,two",
        "its new answer, and who gave it")
    TestRunner:assertEqual(record.launched_from .. "," .. record.action_id, "xray_chat,explain",
        "without the mark the chat leaves the X-Ray chats row at its first reply")
    TestRunner:assertEqual(record.title .. "," .. record.book_title .. "," .. record.original_highlighted_text,
        "The keeper,The Lantern Road,the lamp room")
    TestRunner:assertEqual(record.metadata.original_highlighted_text .. "," .. record.metadata.domain, "the lamp room,history")
    TestRunner:assertEqual(record.data_kinds[1] .. "," .. record.system_metadata.text .. "," .. record.unavailable_data[1],
        "book_text,the system prompt,highlights")
    TestRunner:assertEqual(record.cached_progress .. "," .. record.book_text_coverage_end, "40%,40")
end)

TestRunner:test("a library chat keeps its books and the group it was started from, through a reopened chat's save too", function()
    fresh()
    local history = MessageHistory:new(nil, "Compare", "compare")
    history:addUserMessage("Which first?")
    history:addAssistantMessage("The first volume.", "a-model")
    local books = { { title = "The Lantern Road" }, { title = "The Salt Stair" } }
    local id = manager:saveConversation(history, { path = "__LIBRARY_CHATS__", config = { provider = "one", features = {
        is_library_context = true, books_info = books, _group_launch = { id = "g1", name = "Venn", more = "no" } } } })
    local chat = only("__LIBRARY_CHATS__")
    TestRunner:assertEqual(#chat.metadata.books_info .. "," .. chat.metadata.group_launch.id .. "," .. chat.metadata.group_launch.name, "2,g1,Venn")
    TestRunner:assertEqual(chat.metadata.group_launch.more, nil, "the group's id and name alone")
    local again = MessageHistory:fromSavedMessages(chat.messages, chat.model, chat.id, chat.prompt_action)
    again:addUserMessage("Why?")
    again:addAssistantMessage("It names the places.", "a-model")
    TestRunner:assertEqual(manager:saveConversation(again, { from = chat, path = "__LIBRARY_CHATS__", config = { features = {} } }), id)
    local record = only("__LIBRARY_CHATS__")
    TestRunner:assertEqual(#record.messages .. "," .. #record.metadata.books_info .. "," .. record.metadata.group_launch.name, "4,2,Venn",
        "they were lost at a reopened chat's first reply until B930")
    -- a general chat carries neither, whatever its features still hold
    local general = MessageHistory:new()
    general:addUserMessage("Hello")
    general:addAssistantMessage("Hello.", "a-model")
    manager:saveConversation(general, { path = "__GENERAL_CHATS__", config = { features = { books_info = books } } })
    TestRunner:assertEqual(only("__GENERAL_CHATS__").metadata.books_info, nil)
end)

TestRunner:test("which answers are saved unasked, and where: one rule for every chat window", function()
    local by = ChatHistoryManager.savesByItself
    TestRunner:assertEqual(by({}, false), true, "Auto-save All Chats, as shipped")
    TestRunner:assertEqual(by({ auto_save_all_chats = false }, false), false, "off: a first answer waits for Save")
    TestRunner:assertEqual(by({ auto_save_all_chats = false }, true), false, "and so does a reply in a chat that was never saved")
    TestRunner:assertEqual(by({ auto_save_all_chats = false, chat_saved = true }, true), true, "one in a saved chat is saved (Continued Chats)")
    TestRunner:assertEqual(by({ auto_save_all_chats = false, auto_save_chats = false, chat_saved = true }, true), false)
    TestRunner:assertEqual(by({ auto_save_all_chats = false, chat_saved = true }, false), false)
    local function saved(features, chat, is_reply)
        fresh()
        chat = chat or {}
        chat.history, chat.config = xrayChat(), { provider = "one", features = features }
        local id = manager:autoSave(chat, is_reply == true)
        for _idx, path in ipairs({ BOOK, "__GENERAL_CHATS__", "__LIBRARY_CHATS__" }) do
            if next(store[path]) then return path, id, features end
        end
        return nil, id, features
    end
    local path, id, features = saved({}, { document_path = BOOK })
    TestRunner:assertEqual(path, BOOK, "a book's chat, with its book")
    TestRunner:assertTrue(type(id) == "string")
    TestRunner:assertEqual(features.chat_saved, true, "Continued Chats takes it from here")
    TestRunner:assertEqual(saved({ is_general_context = true }), "__GENERAL_CHATS__")
    TestRunner:assertEqual(saved({ is_library_context = true }), "__LIBRARY_CHATS__")
    TestRunner:assertEqual(saved({ storage_key = "__GENERAL_CHATS__" }, { document_path = BOOK }), "__GENERAL_CHATS__", "a store the action names")
    path, id, features = saved({ storage_key = "__SKIP__" }, { document_path = BOOK })
    TestRunner:assertEqual(path, nil, "an action whose answers are not kept")
    TestRunner:assertEqual(id, nil)
    TestRunner:assertEqual(features.chat_saved, nil)
    TestRunner:assertEqual(saved({ auto_save_all_chats = false }, { document_path = BOOK }), nil)
    -- the same answer in a window to chat in: kept with the first reply, not before (B687)
    TestRunner:assertEqual(saved({ expanded_from_skip = true }, { document_path = BOOK }), nil)
    TestRunner:assertEqual(saved({ expanded_from_skip = true }, { document_path = BOOK }, true), BOOK)
    TestRunner:assertEqual(saved({ expanded_from_skip = true, auto_save_all_chats = false }, { document_path = BOOK }, true), nil,
        "with Auto-save All Chats off a chat nobody saved stays unsaved")
end)

TestRunner:test("a chat deleted while its answer was on the way in the background is not written back by itself", function()
    fresh()
    local history = xrayChat()
    local id = manager:saveConversation(history, SPEC)
    store[BOOK][id] = nil
    history:addUserMessage("And her brother?")
    history:addAssistantMessage("Drowned at the narrows.", "a-model")
    local real = BackgroundTasks.offerOf
    BackgroundTasks.offerOf = function() return { away = function() return true end } end
    local ok, away = pcall(manager.saveConversation, manager, history, SPEC)
    BackgroundTasks.offerOf = real
    TestRunner:assertTrue(ok, tostring(away))
    TestRunner:assertEqual(away, false, "not saved")
    TestRunner:assertEqual(next(store[BOOK]), nil, "nothing came back")
    TestRunner:assertEqual(manager:saveConversation(history, SPEC), id, "the reader's own Save, in its window, still saves it")
    TestRunner:assertEqual(#only(BOOK).messages, 5)
end)

TestRunner:test("no other place builds a chat's record, and the chat takes its action's id where the action starts it", function()
    local dialogs = read("koassistant/ui/dialogs.lua")
    local list = read("koassistant/chat/chat_history_dialog.lua")
    for name, src in pairs({ dialogs = dialogs, list = list }) do
        for _idx, writer in ipairs({ ":saveGeneralChat(", ":saveLibraryChat(", ":saveChatToDocSettings(" }) do
            TestRunner:assertEqual(count(src, writer), 0, name .. " writes a record of its own: " .. writer)
        end
        TestRunner:assertEqual(count(src, "captureControlState("), 0, name .. " builds one")
    end
    -- the chat takes the id where the action starts it, and the action asks for its runs by it
    TestRunner:assertTrue(dialogs:find("MessageHistory:new(nil, prompt.text, prompt.id)", 1, true) ~= nil)
    TestRunner:assertTrue(dialogs:find("buildPreviousResults(chats, prompt.text, 3, prompt.id)", 1, true) ~= nil)
    -- both are handed to a continued chat's history when it is opened, a chat
    -- that has nothing else to hand over included
    TestRunner:assertTrue(list:find("launched_from = chat.launched_from,", 1, true) ~= nil)
    TestRunner:assertTrue(list:find("action_id = chat.action_id,", 1, true) ~= nil)
    TestRunner:assertTrue(list:find("or chat.launched_from or chat.action_id then", 1, true) ~= nil)
end)

return TestRunner:summary()
