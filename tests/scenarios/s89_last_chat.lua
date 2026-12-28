--[[
Continue Last Chat, This Book's Last Chat and This Book's Chats (B1144, B1145), on
KOReader's own widgets, and the signs of the tiles a reader adds (B1146).

Two books with chats, a third with none, one chat about no book:

1. Quick Actions as it comes: This Book's Last Chat and This Book's Chats, where Continue
   Last Chat and Chat History stood; the chat the first one opens is the book's, whatever
   was open last;
2. a chat read again without a word in it: both tiles go on with it;
3. the choice in the long press of Continue Last Chat, side by side: Last saved, and both
   tiles take the chat with the newest message; the gesture Continue Last Saved Chat took it
   all along;
4. a book without chats: both tiles are gray, their long press opens all the same; the file
   browser has no tile that needs a book, and the way of all chats works there;
5. with Emoji Panel Icons on, a setting put on a panel has the sign of its Settings page, a
   function of KOReader's its own, an action none;
6. every window of these tiles whole on the screen, no word cut.

Run it at two sizes: KOA_SCREEN=1072x1448 EMULATE_READER_DPI=300 KOA_EMOJI=1, and
KOA_SCREEN=600x800 EMULATE_READER_DPI=167.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager, Screen = S.UIManager, S.Screen
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")
local Constants = require("koassistant.core.constants")
local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")
local PanelStore = require("koassistant.ui.panel_store")

S.shippedSettings()
S.features({ provider = "anthropic", model = "claude-sonnet-5-6", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_streaming = false, _emoji_font_offered = true })

local function book(name, title)
    return S.makeEpub(S.BOOKS, name, title, { "<h1>" .. title .. "</h1><p>The lamp burns all night, and nobody asks who fills it.</p>" })
end
local lamp, ferry, empty = book("the_lamp", "The Lamp"), book("the_ferry", "The Ferry"), book("the_quiet", "The Quiet Book")

local function says(w) return table.concat(S.texts(w or S.top()), " | ") end
local function features() return S.plugin.settings:readSetting("features") or {} end

-- A chat saved some minutes after the last one (the clock of the pictures stands still)
local clock, minutes = os.time, 0
local function chat(path, answer, more)
    minutes = minutes + 10
    local at = clock() + minutes * 60
    os.time = function(t) if t then return clock(t) end return at end --luacheck: ignore
    local history = MessageHistory:new(nil, nil)
    history:addUserMessage("A question")
    history:addAssistantMessage(answer, "claude-sonnet-5-6")
    local opts = { path = path, ui = S.ui, config = { provider = "anthropic", features = {} } }
    for k, v in pairs(more or {}) do opts[k] = v end
    local id = Manager:new():saveConversation(history, opts)
    os.time = clock --luacheck: ignore
    S.check(id ~= nil, "(saved: " .. answer .. ")")
    return id
end

-- What is open now: the answer in the chat's window, or the notice's words
local ANSWERS = { "The lamp, first", "The lamp, second", "The ferry", "No book" }
local function opened()
    local viewer = ChatHistoryDialog.current_chat_viewer
    if viewer then
        for _i, answer in ipairs(ANSWERS) do
            if (viewer.text or ""):find(answer .. ".", 1, true) then return answer end
        end
        return "a chat with none of the answers"
    end
    return "no chat: " .. tostring(S.top() and S.top().text)
end
local function away()
    S.closeAll()
    ChatHistoryDialog.current_chat_viewer = nil
end
local function panel(which)
    away()
    S.plugin[which == "settings" and "onKOAssistantAISettings" or "onKOAssistantQuickActions"](S.plugin)
    S.settle()
    UIManager:forceRePaint()
end
local function buttonOf(text)
    for _i, b in ipairs(S.buttons(S.top())) do
        if b.text == text then return b.button end
    end
end
-- (a full page or a chat covers the panel: it went away)
local function tapped(which, tile)
    panel(which)
    S.tap(tile)
    return opened()
end

-- ── The chats: two about the lamp, one about the ferry, one about no book ───

S.open(lamp)
local first = chat(lamp, "The lamp, first.")
chat(lamp, "The lamp, second.")
chat("__GENERAL_CHATS__", "No book.")
chat(ferry, "The ferry.")

-- ── 1. Quick Actions as it comes ────────────────────────────────────────────

panel("actions")
S.check(says():find("Book Chat/Action | This Book's Last Chat | General Chat/Action | This Book's Chats | Notebook | ", 1, true) ~= nil,
    "Quick Actions has the book's own chats: " .. says():sub(1, 260))
S.check(S.find("Continue Last Chat") == nil and S.find("Chat History") == nil, "and no tile of the old names")
S.check(buttonOf("This Book's Last Chat").enabled ~= false, "the book has chats: the tile can be tapped")
S.shot("quick_actions")
S.check(tapped("actions", "This Book's Last Chat") == "The lamp, second",
    "the chat open last is about the ferry: the book's newest opens (" .. opened() .. ")")
S.shot("this_books_last_chat")
panel("actions")
S.tap("This Book's Chats")
S.check(says():find("lamp", 1, true) == nil and #(S.top().item_table or {}) >= 2 and S.top().title == "Chats (2)"
        and S.top().title_bar.subtitle_widget.text == "The Lamp",
    "This Book's Chats lists the book's (" .. tostring(S.top().title) .. ")")
S.shot("this_books_chats")

-- ── 2. A chat read again, with nothing written in it ────────────────────────

away()
ChatHistoryDialog:continueChat(S.ui, lamp, Manager:new():getChatById(lamp, first), Manager:new(), { provider = "anthropic", features = {} })
S.settle()
S.check(opened() == "The lamp, first", "(the older chat is read again)")
S.check(tapped("actions", "This Book's Last Chat") == "The lamp, first", "the book's tile goes on with it: " .. opened())
S.check(tapped("settings", "Continue Last Chat") == "The lamp, first", "and so does Continue Last Chat: " .. opened())

-- ── 3. The choice ───────────────────────────────────────────────────────────

panel("settings")
S.hold("Continue Last Chat")
S.check(S.top().title == "Continue Last Chat"
        and says():find("^● Last opened | ○ Last saved | This Book's Last Chat | ") ~= nil and S.find("All Settings…") == S.top(),
    "its long press has the choice, side by side: " .. says())
S.shot("hold_continue_last_chat")
S.tap("○ Last saved")
S.check(S.top().title == "Continue Last Chat" and says():find("^○ Last opened | ● Last saved | ") ~= nil
        and features().continue_last_chat == "saved", "picked, and the window stays: " .. says())
S.tap("Close")
S.check(S.top().title == "Quick Settings", "closed, the panel is back")
S.check(tapped("settings", "Continue Last Chat") == "The ferry", "Last saved: the chat with the newest message of all (" .. opened() .. ")")
S.check(tapped("actions", "This Book's Last Chat") == "The lamp, second", "and of the book (" .. opened() .. ")")
W.features({ continue_last_chat = "opened" })
away()
ChatHistoryDialog:continueChat(S.ui, lamp, Manager:new():getChatById(lamp, first), Manager:new(), { provider = "anthropic", features = {} })
S.settle()
away()
S.plugin:onKOAssistantContinueLast()
S.settle()
S.check(opened() == "The ferry", "the gesture Continue Last Saved Chat takes the newest, whatever is picked: " .. opened())

-- The book's own two, and the way from one to the other
panel("actions")
S.hold("This Book's Last Chat")
S.check(S.top().title == "This Book's Last Chat" and says():find("^This Book's Chats | Continue Last Chat | ") ~= nil,
    "its long press leads to the book's chats and to the last one of all: " .. says())
S.shot("hold_this_books_last_chat")
S.hold("Continue Last Chat")
S.check(S.top().title == "Continue Last Chat" and says():find("● Last opened", 1, true) ~= nil and S.find("Add to Quick Actions") == S.top(),
    "held there, a row opens that tile's own window: " .. says())
panel("actions")
S.hold("This Book's Chats")
S.check(says():find("^Chat History | ") ~= nil, "This Book's Chats leads to those of all books: " .. says())
S.shot("hold_this_books_chats")
S.tap("Chat History")
S.check(S.find("Quick Actions") == nil and S.top().item_table ~= nil and says():find("General AI Chats", 1, true) ~= nil,
    "the page of all of them: " .. says():sub(1, 120))

-- ── 4. A book without chats, and the file browser ───────────────────────────

away()
S.close()
S.open(empty)
panel("actions")
S.check(buttonOf("This Book's Last Chat").enabled == false and buttonOf("This Book's Chats").enabled == false,
    "a book without chats: both tiles are gray")
S.shot("no_chats")
S.hold("This Book's Last Chat")
S.check(S.top().title == "This Book's Last Chat" and S.find("Remove from Panel") == S.top(), "its long press opens all the same: " .. says())
panel("settings")
S.hold("Continue Last Chat")
S.check(buttonOf("This Book's Last Chat") ~= nil and buttonOf("This Book's Last Chat").enabled == false, "gray as a row too: " .. says())
S.shot("no_chats_row")
S.plugin:continueLastBookChat()
S.settle()
S.check(S.top().text == "No saved chats found for this document", "its gesture says that there is none: " .. opened())
away()
S.close()
S.fileManager(S.BOOKS)
panel("settings")
S.hold("Continue Last Chat")
S.check(says():find("^● Last opened | ○ Last saved | ") ~= nil and S.find("This Book's Last Chat") == nil,
    "in the file browser its window has the choice alone: " .. says())
S.check(tapped("settings", "Continue Last Chat") == "The ferry", "and the tile works there: " .. opened())
away()
S.closeFileManager()

-- ── 5. The signs of what a reader adds ──────────────────────────────────────

S.open(lamp)
W.features({ enable_emoji_panel_icons = true })
do
    local f = features()
    local id = PanelStore.create(f, "Mine")
    PanelStore.setTiles(f, id, { "book_last_chat", "setting:auto_save", "setting:render_markdown", "action:recap",
        PanelStore.functionEntry("toc", true), "browse_notebooks" })
    S.plugin.settings:saveSetting("features", f)
    S.plugin.settings:flush()
    away()
    require("koassistant.ui.panels").show(S.plugin, id)
    S.settle()
    UIManager:forceRePaint()
end
do
    local words = says()
    local schema = require("koassistant.ui.settings_schema")
    local function signed(sign, name) return words:find(Constants.getEmojiText(sign, name, true), 1, true) ~= nil end
    local function page(item) return schema.above[item][1].emoji end
    S.note(words)
    S.check(signed(page("auto_save"), "Auto-save Chats: "), "a setting has its page's sign: " .. words)
    S.check(signed(page("render_markdown"), "View Mode: ") and page("render_markdown") ~= page("auto_save"), "each its own page's")
    S.check(signed(Constants.SIGNS.koreader, "Table of contents"), "a function of KOReader's has the small tablet")
    S.check(words:find("| Recap", 1, true) ~= nil or words:find("^Recap") ~= nil, "an action none")
    S.shot("signs")
end
W.features({ enable_emoji_panel_icons = false })

-- ── 6. Every window whole ───────────────────────────────────────────────────

local function cutOff(w, out, depth)
    if type(w) ~= "table" or depth > 14 then return out end
    if type(w.text) == "string" and type(w.isTruncated) == "function" and w:isTruncated() then out[#out + 1] = w.text end
    for i = 1, #w do cutOff(w[i], out, depth + 1) end
    return out
end
for _i, one in ipairs({ { "settings", "Continue Last Chat" }, { "actions", "This Book's Last Chat" }, { "actions", "This Book's Chats" } }) do
    panel(one[1])
    local cut = cutOff(S.top(), {}, 0)
    S.check(#cut == 0, "the panel's words are whole " .. table.concat(cut, "; "))
    S.hold(one[2])
    local w = S.top()
    cut = cutOff(w, {}, 0)
    S.check(w.movable and w.movable.dimen and w.movable.dimen.h <= Screen:getHeight() * 0.8 and #cut == 0,
        one[2] .. ": its window is whole on the screen " .. table.concat(cut, "; "))
end

S.finish()
