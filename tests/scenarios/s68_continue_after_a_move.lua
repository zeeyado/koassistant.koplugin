--[[
Continue Last Chat after its book was moved or renamed (B660).

A book's chats go with it, and the chat history shows them at its new place; the Continue Last Chat
gesture knew the book by the path it had when the chat was last opened, and said there was no chat.
In KOReader's own file browser, the gesture after each:

  1. The book's file renamed.
  2. The book cut, and pasted into another folder.
  3. That folder renamed.
  4. The book copied, and another book renamed: the gesture stays with the book the chat was opened in.
  5. A general chat opened last: a move changes nothing about it.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local lfs = require("libs/libkoreader-lfs")
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false })
local Manager = require("koassistant.chat.chat_history_manager")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")
local MessageHistory = require("koassistant.request.message_history")

local ANSWER = "The keeper's daughter lights it."
local function saved(path, features)
    local history = MessageHistory:new(nil, nil)
    history:addUserMessage("Who keeps the lamp?")
    history:addAssistantMessage(ANSWER, "a-model")
    return Manager:new():saveConversation(history, { path = path, ui = S.ui,
        config = { provider = "anthropic", features = features or {} } })
end
local function book(dir, name)
    return S.makeEpub(dir, name, name, { "<h1>" .. name .. "</h1><p>The lamp burns all night.</p>" })
end

-- A chat about a book, saved, and opened again from the history; the book then closed
local file, other = book(S.BOOKS, "the_lamp"), book(S.BOOKS, "the_ferry")
S.open(file)
local id = saved(file)
S.check(id ~= nil, "(a chat about the book is saved)")
ChatHistoryDialog:continueChat(S.ui, file, Manager:new():getChatById(file, id), Manager:new(), { provider = "anthropic", features = {} })
S.settle()
S.closeAll()
S.close()
local fm = S.fileManager(S.BOOKS)

-- The gesture: the chat it opens, or what it says instead
local function continueLast()
    S.closeAll()
    ChatHistoryDialog.current_chat_viewer = nil
    S.plugin:onKOAssistantContinueLastOpened()
    S.settle()
    local viewer = ChatHistoryDialog.current_chat_viewer
    if viewer then return (viewer.text or ""):find(ANSWER, 1, true) ~= nil, viewer.title or "" end
    return false, tostring(S.top() and S.top().text)
end
local function check(where, at)
    local ok, said = continueLast()
    local _chat, path = Manager:new():getLastOpenedChat()
    S.check(lfs.attributes(at, "mode") == "file", "(" .. where .. ": the book is at its new place)")
    S.check(ok and path == at, where .. ": the gesture opens the chat (" .. said .. ")")
end
check("before any move", file)

-- ── 1. the file renamed ─────────────────────────────────────────────────────
local renamed = S.BOOKS .. "/the_old_lamp.epub"
fm:renameFile(file, "the_old_lamp.epub", true)
S.settle()
check("1, the book's file renamed", renamed)
S.shot("1_renamed")

-- ── 2. cut and pasted into another folder ───────────────────────────────────
local DIR = S.BOOKS .. "/Read"
lfs.mkdir(DIR)
fm.cutfile, fm.clipboard = true, renamed
fm:pasteFileFromClipboard(DIR)
S.settle()
check("2, the book moved into a folder", DIR .. "/the_old_lamp.epub")

-- ── 3. the folder renamed ───────────────────────────────────────────────────
local NEW = S.BOOKS .. "/Finished"
fm:renameFile(DIR, "Finished", false)
S.settle()
check("3, its folder renamed", NEW .. "/the_old_lamp.epub")

-- ── 4. a copy, and another book ─────────────────────────────────────────────
local COPIES = S.BOOKS .. "/Copies"
lfs.mkdir(COPIES)
fm.cutfile, fm.clipboard = false, NEW .. "/the_old_lamp.epub"
fm:pasteFileFromClipboard(COPIES)
fm:renameFile(other, "the_last_ferry.epub", true)
S.settle()
S.check(lfs.attributes(COPIES .. "/the_old_lamp.epub", "mode") == "file"
    and lfs.attributes(S.BOOKS .. "/the_last_ferry.epub", "mode") == "file", "(a copy of the book, and another book renamed)")
check("4, after both", NEW .. "/the_old_lamp.epub")

-- ── 5. a general chat ───────────────────────────────────────────────────────
S.closeAll()
Manager:new():setLastOpenedChat("__GENERAL_CHATS__", saved("__GENERAL_CHATS__", { is_general_context = true }))
fm:renameFile(NEW, "Done", false)
S.settle()
local ok, said = continueLast()
S.check(ok, "5: a general chat opened last still opens after a move (" .. said .. ")")
S.finish()
