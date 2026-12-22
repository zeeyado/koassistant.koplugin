--[[
A chat reopened from the history is about what it was about (B1022).

A reopened chat's window starts from the plugin's own settings table, where the
window before it left what IT was about. A book's chat reopened after the
General Chat window was a general chat too: its replies went out without the
line that keeps an answer from spoiling the book, and its Reply box had lost
its Text button. Walked here with the reader's doors (the General Chat and the
library windows, the Continue Last Opened Chat gesture) on saved chats of the
three kinds; every reply is read as it would go out:

- a book's chat, after nothing, after a general chat's window and after the
  library's: its replies ask for no spoilers past the reader's place, its Reply
  box can search the text, its passage stands over it as a passage;
- a general and a library chat, with a book open: no line about spoilers, no
  Text button, and an export of theirs goes to their own folder under a name
  that names no book (a library chat's lists its books).
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local lfs = require("libs/libkoreader-lfs")

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_streaming = false, enable_emoji_icons = false, enable_data_access_indicators = false,
    export_content = "full" })
S.open("Mock Series 3")
W.features({ enable_book_text_extraction = true })
local book = S.ui.document.file

local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")

-- A saved chat of each kind
local function saved(path, features, spec)
    local history = MessageHistory:new(nil, nil)
    history:addUserMessage("Who keeps the lamp?")
    history:addAssistantMessage("The keeper's daughter.", "claude-haiku-5-5")
    features._spoiler_live = path == book or nil
    spec = spec or {}
    spec.path, spec.ui, spec.config = path, S.ui, { provider = "anthropic", features = features }
    return Manager:new():saveConversation(history, spec)
end
local PASSAGE = "the lamp room"
local ids = {
    [book] = saved(book, {}, { highlighted_text = PASSAGE,
        book_metadata = { title = "Its own title", author = "Its author" } }),
    ["__GENERAL_CHATS__"] = saved("__GENERAL_CHATS__", { is_general_context = true }),
    ["__LIBRARY_CHATS__"] = saved("__LIBRARY_CHATS__", { is_library_context = true,
        books_info = { { title = "First of two" }, { title = "Second of two" } } }),
}
S.check(ids[book] and ids["__GENERAL_CHATS__"] and ids["__LIBRARY_CHATS__"], "a chat of each kind is saved")

-- A reply as it would go out: the request's messages, nothing on the network
local sent
local queryWith = BookToolRunner.queryWith
BookToolRunner.queryWith = function(_query, messages, config, done, plugin, ui)
    return queryWith(function(wire, _config, on_done)
        sent = {}
        for i, m in ipairs(wire) do sent[i] = tostring(m.content) end
        on_done(true, "An answer.")
        return "An answer."
    end, messages, config, done, plugin, ui)
end

local function reopen(path)
    Manager:new():setLastOpenedChat(path, ids[path])
    S.plugin:onKOAssistantContinueLastOpened()
    S.settle()
    return ChatHistoryDialog.current_chat_viewer
end
-- The Reply box's buttons
local function replyBox(viewer)
    viewer:askAnotherQuestion()
    S.settle()
    local texts = S.texts(viewer.input_dialog or S.top())
    S.tap("Close")
    return " " .. table.concat(texts, " | ") .. " "
end
local function reply(viewer)
    sent = nil
    viewer.onAskQuestion(viewer, "And after her?")
    S.settle()
    return sent and table.concat(sent, "\n") or ""
end

local WINDOWS = {
    { "nothing", function() end },
    { "a general chat's window", function() S.plugin:startGeneralChat() end },
    { "the library's window", function() S.plugin:openLibraryDialog() end },
}
for _i, before in ipairs(WINDOWS) do
    local what = "a book's chat after " .. before[1]
    before[2]()
    S.settle()
    S.closeAll()
    local viewer = reopen(book)
    S.check(viewer and viewer.text:find('Highlighted text: "' .. PASSAGE .. '"', 1, true),
        what .. ": its passage stands over it as a passage")
    S.check(replyBox(viewer):find(" Text ", 1, true), what .. ": its Reply box can search the text")
    local out = reply(viewer)
    S.check(out:find("Do not reveal", 1, true), what .. ": a reply asks for no spoilers")
    S.check(out:find("currently at %d+%% of this book"), what .. ": with the reader's place")
    S.closeAll()
end

local EXPORTS = require("datastorage"):getDataDir() .. "/koassistant_exports"
local function exported(folder)
    local dir = EXPORTS .. "/" .. folder
    if lfs.attributes(dir, "mode") ~= "directory" then return nil end
    for name in lfs.dir(dir) do
        if name:match("%.md$") then
            local h = assert(io.open(dir .. "/" .. name, "r"))
            local text = h:read("*a")
            h:close()
            return name, text
        end
    end
end
for _i, kind in ipairs({ { "__GENERAL_CHATS__", "a general chat", "general_chats" },
        { "__LIBRARY_CHATS__", "a library chat", "library_chats" } }) do
    local viewer = reopen(kind[1])
    S.check(viewer, kind[2] .. " opens")
    S.check(not replyBox(viewer):find(" Text ", 1, true), kind[2] .. ": no button that searches the open book")
    S.check(not reply(viewer):find("Do not reveal", 1, true), kind[2] .. ": no line about a book's spoilers")
    viewer = ChatHistoryDialog.current_chat_viewer
    viewer:showExportDialog()
    S.settle()
    local name, text = exported(kind[3])
    S.check(name, kind[2] .. ": its export is in its own folder")
    S.check(name and not name:find("CHATS", 1, true), kind[2] .. ": its file's name names no book: " .. tostring(name))
    if kind[1] == "__LIBRARY_CHATS__" then
        S.check(text and text:find('"First of two"', 1, true) and text:find('"Second of two"', 1, true),
            kind[2] .. ": and its books are listed in it")
    end
    S.closeAll()
end
S.check(not exported("book_chats"), "neither went to the books' chats")

BookToolRunner.queryWith = queryWith
S.finish()
