--[[
A reply that searches the book (B964).

The Reply box has the input window's buttons. Its Text button read N/A while
the book's text stood on Ask, the shipped setting: a chat could begin with a
search and never have a second one. And a default changed by a long press there
changed new chats alone. Walked here with the reader's own taps, in the window
a chat was made in and in the same chat opened again from the history; every
request is read as it would go out, and the model (this script) reads a page
before it answers wherever it is handed the search (the chat is begun with the
search, on as shipped, turned off):

- on Ask the button is a button: ON, and the reply goes out at once, with the
  search at hand and nothing of the book in it; when the model wants to look
  something up, ONE question says what of the book goes; Cancel sends nothing
  more and keeps the typed words and the button; Allow once goes on, and the
  chat is not asked again; OFF sends without a search and without a question;
- the saved chat's record holds the book's text once a reply has searched it;
- on Never the button reads N/A and says where that is set;
- what is picked by a long press on Web, Text or Quick is this chat's at once,
  a look changes nothing; the same in the input window.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

-- (the mock books are short: as shipped, a search of one hands the model the
-- whole text; and Quick keeps the reader's model)
S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_streaming = false, enable_emoji_icons = false, enable_data_access_indicators = false,
    tool_whole_text = false, quick_preset_model_mode = "fastest" })
S.open("Mock Series 3")
local book = S.ui.document.file

local BookToolRunner = require("koassistant.tools.book_tool_runner")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")
local Manager = require("koassistant.chat.chat_history_manager")

-- Every request as it would go out, nothing on the network. searched = it hands
-- the model the tools that search the book; holds = words of the page the model
-- reads stand in it
local PAGE = { pages = { 1 } }
local words_of_page
do
    local doc = S.ui.document
    local text = doc:getTextFromXPointers(doc:getPageXPointer(1), doc:getPageXPointer(2)) or ""
    words_of_page = text:match("%a+ %a+ %a+ %a+ %a+")
    S.note("the page's words: " .. tostring(words_of_page))
end
local function holds(value)
    if type(value) == "string" then return value:find(words_of_page, 1, true) ~= nil end
    for _k, v in pairs(type(value) == "table" and value or {}) do
        if holds(v) then return true end
    end
    return false
end
local sent = {}
local queryWith = BookToolRunner.queryWith
BookToolRunner.queryWith = function(_query, messages, config, done, plugin, ui)
    local looked = false
    return queryWith(function(wire, cfg, on_done)
        sent[#sent + 1] = { searched = cfg.tools ~= nil, web = cfg.enable_web_search == true,
            model = require("koassistant.request.model_constraints").dispatchModel(cfg),
            holds = holds(wire) }
        if cfg.tools and not looked then
            looked = true
            on_done(true, { _tool_calls = true, calls = { { id = "look", name = "read_around", args = PAGE } },
                raw_assistant_turn = { role = "assistant",
                    content = { { type = "tool_use", id = "look", name = "read_around", input = PAGE } } } })
            return nil
        end
        on_done(true, "An answer.")
        return "An answer."
    end, messages, config, done, plugin, ui)
end

-- What the notices said (a notice is gone once S.settle has run)
local notices = {}
do
    local show = UIManager.show
    UIManager.show = function(ui_manager, widget, ...)
        if type(widget) == "table" and type(widget.text) == "string" then notices[#notices + 1] = widget.text end
        return show(ui_manager, widget, ...)
    end
end

-- The box the reader types in, under its keyboard or not
local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
-- What one of its buttons reads ("Text", "Web", "Quick")
local function button(name)
    for _i, b in ipairs(S.buttons(box())) do
        if tostring(b.text):find("^" .. name) then return b.text end
    end
end
local function title()
    local w = S.top()
    return type(w.title) == "string" and w.title or ""
end
-- The Reply box of the chat on the screen
local viewer
local function replyBox()
    viewer():askAnotherQuestion()
    S.settle()
    UIManager:forceRePaint()
    return box()
end
local function type_(text) box():setInputText(text) end
-- Send tapped (or `button`): how many requests went out, whether one of them searched
local function send(pick)
    local before = #sent
    S.tap(pick or "Send", not pick and box() or nil)
    S.settle()
    local searched = false
    for i = before + 1, #sent do searched = searched or sent[i].searched end
    return #sent - before, searched
end
local function kinds(id)
    local chat = Manager:new():getChatById(book, id)
    return table.concat(chat and chat.data_kinds or {}, " ")
end

-- ── A chat begun with nothing of the book, and its replies ──────────────────
local function walk(where, shot)
    replyBox()
    S.check(button("Text") == "Text OFF", where .. ": on Ask the Reply box offers the search: " .. tostring(button("Text")))
    S.tap("Text OFF", box())
    S.check(button("Text") == "Text ON", where .. ": a tap turns it on: " .. tostring(button("Text")))
    if shot then S.shot(shot .. "_reply_box") end
    type_("Who else holds a key?")
    local n, searched = send()
    S.check(n == 1 and searched and not sent[#sent].holds,
        where .. ": Send sends it at once, the search at hand and nothing of the book in it")
    S.check(title():find("Text Search will send to Anthropic", 1, true) and title():find("the passages it looks up in this book", 1, true),
        where .. ": the model wants to look something up, and the reader is asked: " .. title():gsub("\n", " / "))
    if shot then S.shot(shot .. "_question") end
    notices = {}
    n = send("Cancel")
    S.check(n == 0, where .. ": Cancel sends nothing more")
    local said = table.concat(notices, " | "):gsub("\n", " / ")
    S.check(said:find("What you typed is kept", 1, true) ~= nil, where .. ": and says that the words are kept: " .. said)
    replyBox()
    S.check(box():getInputText() == "Who else holds a key?" and button("Text") == "Text ON",
        where .. ": the words and the button are kept: " .. box():getInputText())
    send()
    local before = #sent
    S.tap("Allow once")
    S.waitFor(function() return #sent > before end, 5)
    S.settle()
    S.check(#sent == before + 1 and sent[#sent].holds, where .. ": Allow once goes on: the next request has the page it asked for")
    replyBox()
    S.check(button("Text") == "Text ON", where .. ": the next reply has it on")
    type_("And after them?")
    n, searched = send()
    S.check(n == 2 and searched and sent[#sent].holds, where .. ": it searches too, and is not asked about again: " .. n)
    replyBox()
    S.tap("Text ON", box())
    type_("Without the book, then.")
    n, searched = send()
    S.check(n == 1 and not searched, where .. ": turned off, the reply goes without a search and without a question")
end

S.plugin:onKOAssistantBookChat()
S.settle()
S.check(button("Text") == "Text ON", "as shipped a book chat has the search: " .. tostring(button("Text")))
S.tap("Text ON", box())
type_("Who keeps the lamp?")
local n, searched = send()
S.check(n == 1 and not searched, "turned off, the chat begins with no search")
viewer = function() return _G.ActiveChatViewer end
walk("a chat", "chat")
local id = viewer().original_history.chat_id
S.check(id and kinds(id):find("book_text", 1, true), "its record says that it was given the book's text: " .. kinds(id))
S.closeAll()

Manager:new():setLastOpenedChat(book, id)
S.plugin:onKOAssistantContinueLastOpened()
S.settle()
viewer = function() return ChatHistoryDialog.current_chat_viewer end
S.check(viewer() ~= nil, "the same chat, opened again from the history")
walk("the chat opened again")
S.closeAll()

-- ── On Never ────────────────────────────────────────────────────────────────
W.features({ enable_book_text_extraction = "never" })
S.plugin:onKOAssistantContinueLastOpened()
S.settle()
replyBox()
S.check(button("Text") == "Text N/A", "on Never: " .. tostring(button("Text")))
S.tap("Text N/A", box())
S.check(tostring(S.top().text):find("which is set to Never", 1, true) ~= nil, "a tap says where: " .. tostring(S.top().text))
S.closeAll()

-- ── A long press on Web, Text and Quick ─────────────────────────────────────
W.features({ enable_book_text_extraction = true })
S.plugin:onKOAssistantBookChat()
S.settle()
type_("Who keeps the lamp?")
send()
viewer = function() return _G.ActiveChatViewer end
replyBox()
S.tap("Web OFF", box())
S.hold("Web ON")
S.tap("Close", S.top())
S.check(button("Web") == "Web ON", "a look at Web's default leaves the chat's own tap: " .. tostring(button("Web")))
-- (the window stays for the next pick: the button follows once it is closed)
local function pick(row)
    S.tap(row)
    S.tap("Close", S.top())
end
S.hold("Text ON")
pick("○ Off")
S.check(button("Text") == "Text OFF" and S.plugin.settings:readSetting("features").enable_book_tools == false,
    "Text's default turned off for all books: the button follows: " .. tostring(button("Text")))
S.hold("Text OFF")
pick("○ On")
S.check(button("Text") == "Text ON", "turned on again: the button follows: " .. tostring(button("Text")))
S.check(S.plugin.settings:readSetting("features").enable_book_tools == true, "and it is the default of new chats")
S.hold("Web ON")
pick("● Off")
S.check(button("Web") == "Web OFF", "Web's default, Off picked again: " .. tostring(button("Web")))
S.hold("Text ON")
S.tap("Search Depth: Standard ▾")
pick("○ Thorough (up to 16 lookups)")
S.check(viewer().configuration.features.tool_lookup_effort == "thorough", "a depth picked there is this chat's too")
type_("And who came before?")
n, searched = send()
S.check(n > 0 and searched and not sent[#sent].web, "the reply does what the buttons say")
local usual = sent[#sent].model
replyBox()
S.hold({ "^Quick" })
pick("● Off")
S.check(button("Quick") == "Quick" and viewer().configuration.features._session_quick_answer == nil,
    "Quick's default, Off picked again for a chat that is not quick: nothing changes, its own model included")
S.hold({ "^Quick" })
pick("○ On")
S.check(button("Quick") == "Quick ON" and button("Text") == "Text OFF*",
    "Quick's default turned on: the chat is quick, and its preset turns the search off, which the asterisk says: "
        .. tostring(button("Quick")) .. ", " .. tostring(button("Text")))
S.shot("quick_from_the_reply_box")
type_("In a word?")
n, searched = send()
S.check(n == 1 and not searched and sent[#sent].model ~= usual,
    "and its reply is a quick one: " .. tostring(sent[#sent].model) .. ", not " .. tostring(usual))
S.closeAll()

-- the input window: a look keeps what was tapped for this chat, a pick is taken
W.features({ quick_answer_default = false, enable_web_search = false, enable_book_tools = false })
S.plugin:onKOAssistantBookChat()
S.settle()
S.tap("Web OFF", box())
S.tap("Text OFF", box())
S.tap("\u{F132} ON", box())
for _i, look in ipairs({ { "Web", "Web ON" }, { "Text", "Text ON" }, { "\u{F132}", "\u{F132} OFF" } }) do
    S.hold(look[2])
    S.tap("Close", S.top())
    S.check(button(look[1]) == look[2], "the input window: a look keeps " .. look[2] .. ": " .. tostring(button(look[1])))
end
S.hold("Text ON")
pick("● Off")
S.check(button("Text") == "Text OFF" and button("Web") == "Web ON",
    "the input window: a pick is taken, for its own button alone: " .. button("Text") .. ", " .. button("Web"))
S.closeAll()

BookToolRunner.queryWith = queryWith
S.finish()
