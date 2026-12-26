--[[
A part of the open book's text, attached to a message (B1065).

The input window of a book's chat has a Scope button for it. A reply had nothing of the kind, nor
had a chat that is about something else than the open book: the text could not go along at all.
Attach has "Book text…" now, which opens the Scope button's own list: where the window shows that
button the pick is the button's, anywhere else its text is attached. Walked with the reader's taps,
every request read as it would go out:

  1. A reply, protection on, in the middle of the book: the whole text after a yes to the unread
     part. The box comes back with the typed words, Attach (1) and nothing to search; ONE question
     names the text; a Cancel keeps words and text; allowed, the request holds the first and the
     last page, searches nothing and leaves the spoiler line out for this once.
  2. The next reply is as before: it searches, and it is told where the reader is. A reply with the
     text up to the reader's place keeps that line.
  3. A reply that fails and is tried again still searches nothing: the text is in the chat.
  4. The same chat reopened from the history; a text a limit cuts, said as it is attached and above
     the answer.
  5. A general chat with the book open: the question names the book, and so does the request.
  6. A book's window: with the Scope button on its row the pick is that button's; without it, it is
     attached.
  7. "Also send book text…" beside a selection: the list opens over the window as it stands, and
     what was picked before it shows on the button once the list is left.

The list's rows, the names and the size question one by one: tests/unit/test_book_part.lua; the
Scope button itself: s46_whole_text_in_a_chat.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

-- (the mock books are short: as shipped, a search of one hands the model the whole text)
S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_streaming = false, enable_emoji_icons = false, enable_data_access_indicators = false,
    enable_web_search = false, tool_whole_text = false })
local ui = S.open("Mock Series 3")
local book = ui.document.file

local BookToolRunner = require("koassistant.tools.book_tool_runner")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")
local Manager = require("koassistant.chat.chat_history_manager")

-- Every request as it would go out, nothing on the network; `fail` = why the next one fails
local sent, fail = {}, nil
local queryWith = BookToolRunner.queryWith
BookToolRunner.queryWith = function(_query, messages, config, done, plugin, reader)
    return queryWith(function(wire, cfg, on_done)
        local text = {}
        for i, m in ipairs(wire) do text[i] = tostring(m.content) end
        sent[#sent + 1] = { searched = cfg.tools ~= nil, text = table.concat(text, "\n") }
        if fail then
            local why = fail
            fail = nil
            on_done(false, nil, why)
            return nil
        end
        on_done(true, "An answer.")
        return "An answer."
    end, messages, config, done, plugin, reader)
end

-- What only the first and only the last chapter say (the prose between them repeats)
local FIRST, LAST = "Tamsin Vael came inland to Hollowmere", "Tamsin took the warden's oath under the oldest tree"
local WHOLE = "[Attached: the whole text of the work]"
local function last() return sent[#sent] or { text = "" } end
local PAGE = "[Attached: text of the reader's current page]"
local function times(words)
    local n, from = 0, 1
    local text = last().text:gsub("%s+", " ")
    while true do
        local a, b = text:find(words, from, true)
        if not a then return n end
        n, from = n + 1, b + 1
    end
end
local function holds(words) return times(words) > 0 end

-- The box the reader types in, under its keyboard or not
local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
local function boxes()
    local n = 0
    for _i, layer in ipairs(UIManager._window_stack) do
        if type(layer.widget.setInputText) == "function" then n = n + 1 end
    end
    return n
end
-- Whether KOReader's keyboard, which stands over every other window, is up
local function keyboard()
    local w = box()
    return w ~= nil and w:isKeyboardVisible() and true or false
end
local function button(name)
    for _i, b in ipairs(S.buttons(box())) do
        if tostring(b.text):find("^" .. name) then return b.text end
    end
end
local function says()
    local w = S.top()
    return (tostring(type(w.title) == "string" and w.title or w.text or ""):gsub("\n", " / "))
end
local function type_(text) box():setInputText(text) end
local function rows() return table.concat(S.texts(), " | ") end
local viewer
local function replyBox()
    viewer():askAnotherQuestion()
    S.settle()
    UIManager:forceRePaint()
    return box()
end
local function send()
    local before = #sent
    S.tap("Send", box())
    S.settle()
    return #sent - before
end
-- Attach ▸ Book text… ▸ the pick
local function bookText(pick, yes)
    S.tap({ "^Attach" }, box())
    S.tap("Book text…")
    local list = rows()
    S.tap({ pick })
    if yes then S.tap(yes) end
    S.settle()
    return list
end

W.prose(4)
local place = require("koassistant.request.context_extractor"):new(ui, {}):getReadingProgress()
S.note("the reader's place:", tostring(place.formatted))

-- ── 1. A reply ──────────────────────────────────────────────────────────────
S.plugin:onKOAssistantBookChat()
S.settle()
S.closeAll()
S.plugin:onKOAssistantBookChat()
S.settle()
S.tap("Text ON", box())
type_("Who keeps the lamp?")
S.check(send() == 1 and not last().searched, "a book chat begun with the search turned off: nothing of the text")
viewer = function() return _G.ActiveChatViewer end
replyBox()
S.tap("Text OFF", box())
type_("What becomes of her in the end?")
S.tap({ "^Attach" }, box())
S.note("the menu:", rows())
S.shot("reply_attach_menu")
S.tap("Book text…")
S.note("the list:", rows())
S.check(rows():find("^● No book text | ○ Current page | ○ Full document | ○ Up to current position"), "the Scope button's own list")
S.check(not keyboard(), "with no keyboard over it")
S.shot("reply_list")
S.tap({ "Full document$" })
S.check(says() == "This covers parts you haven't read yet.", "it asks about the part not read yet: " .. says())
S.tap("Continue")
S.settle()
S.check(box():getInputText() == "What becomes of her in the end?" and boxes() == 1, "the box is back with the typed words")
S.check(button("Attach") == "Attach (1)" and button("Text") == "Text N/A",
    "the text goes along, so nothing is searched: " .. tostring(button("Attach")) .. ", " .. tostring(button("Text")))
S.shot("reply_box")
S.tap("Text N/A", box())
S.check(says():find("The book text you attached goes with this message", 1, true), "a tap says why: " .. says())
UIManager:close(S.top())
S.tap({ "^Attach" }, box())
S.tap({ "^Attached %(1%)" })
S.check(rows():find("Remove: Book text: Full document", 1, true), "in Attach's list by its name: " .. rows())
S.tap("Close", S.top())
S.check(send() == 0, "Send asks first")
S.check(says() == "Reply will send to Anthropic: / • the whole text of this book", "one question, by what it is: " .. says())
S.shot("reply_question")
S.tap("Cancel")
S.settle()
replyBox()
S.check(#sent == 1 and box():getInputText() == "What becomes of her in the end?" and button("Attach") == "Attach (1)",
    "a Cancel keeps the words and the text")
send()
S.tap("Allow once")
S.settle()
S.check(#sent == 2 and holds(WHOLE) and holds(FIRST) and holds(LAST), "the whole text goes out")
S.check(not last().searched, "and the book is not searched for it")
S.check(not holds(WHOLE .. ' Title: "'), "the chat is about this book: it is not named again")
S.check(not holds("Do not reveal"), "the reader said yes to the unread part: no spoiler line for this once")
S.check(viewer().original_history.data_kinds and table.concat(viewer().original_history.data_kinds, " "):find("book_text", 1, true),
    "the chat's record holds that it was given the text")

-- ── 2. The next replies ─────────────────────────────────────────────────────
replyBox()
S.check(button("Attach") == "Attach" and button("Text") == "Text ON", "attached for the one message; the search is back on: "
    .. tostring(button("Attach")) .. ", " .. tostring(button("Text")))
type_("And before that?")
send()
S.check(last().searched and holds("Do not reveal"), "the next reply searches, and is told where the reader is")
replyBox()
bookText("Up to current position")
type_("Up to here, then.")
S.check(send() == 1, "allowed for this chat: not asked again")
S.check(holds("[Attached: text from the beginning to the reader's current position") and holds("Do not reveal"),
    "up to the reader's place: named so, and the spoiler line stays")

-- ── 3. A reply that fails ───────────────────────────────────────────────────
replyBox()
bookText("Current page$")
type_("What does this page say?")
fail = "HTTP 503: the server is overloaded"
send()
S.settle()
S.note("a failure:", says(), "|", rows())
S.check(not last().searched and times(PAGE) == 1, "the page went with it, nothing searched")
S.tap({ "^Try again$" })
S.settle()
S.check(not last().searched and times(PAGE) == 1, "tried again: the page is there once, and still nothing is searched")
replyBox()
bookText("Full document$", "Continue")
type_("And the end?")
fail = "Request cancelled by user."
send()
replyBox()
S.check(box():getInputText() == "And the end?" and button("Attach") == "Attach (1)" and button("Text") == "Text N/A",
    "stopped: the words are back in the box, and so is the text")
S.shot("reply_given_back")
S.tap({ "^Attach" }, box())
S.tap("Book text…")
S.check(rows():find("○ No book text | ○ Current page | ● Full document", 1, true) ~= nil, "the list knows the pick: " .. rows())
S.tap({ "No book text$" })
S.settle()
S.check(button("Attach") == "Attach" and button("Text") == "Text ON", "taken off again")
send()
S.check(last().searched and times(WHOLE) == 1 and times(PAGE) == 1,
    "and the reply goes without it: the chat holds the text it was answered with, once")
S.closeAll()

-- ── 4. The same chat from the history; a cut text ───────────────────────────
local id = Manager:new():getLastOpenedChat()
S.note("the last chat:", tostring(id and id.chat_id or id))
S.plugin:onKOAssistantContinueLastOpened()
S.settle()
viewer = function() return ChatHistoryDialog.current_chat_viewer end
S.check(viewer() ~= nil, "the chat, opened again from the history")
W.features({ max_book_text_chars = 2000, enable_book_text_extraction = true })
viewer().configuration.features.max_book_text_chars = 2000
replyBox()
type_("From the last pages?")
bookText("Full document$", "Continue")
S.note("a cut text:", says(), rows())
S.check(says():find("Only part of the text would be sent: from ", 1, true) and S.find("Attach this part"),
    "a text over the reader's limit says so as it is attached")
S.shot("reply_cut")
S.tap("Attach this part")
S.settle()
local before = #sent
send()
if #sent == before and S.find("Allow once") then S.tap("Allow once") end
S.settle()
S.check(#sent > before and holds("[Attached: text from the work]") and holds(LAST) and not last().searched,
    "the part goes out, and is not called the whole")
S.check(viewer().text:find("The AI read part of this document", 1, true), "the chat says above the answer which part it was")
S.closeAll()
W.features({ max_book_text_chars = 4000000 })

-- ── 5. A general chat with the book open ────────────────────────────────────
W.features({ enable_book_text_extraction = false })
S.plugin:startGeneralChat()
S.settle()
type_("Is this a sea story?")
S.check(not button("Scope"), "a general chat has no Scope button")
S.tap({ "^Attach" }, box())
S.note("a general chat's menu:", rows())
S.shot("general_attach_menu")
S.tap("Book text…")
S.tap({ "Full document$" })
S.check(says() == "This covers parts you haven't read yet.", "by the open book's own protection")
S.tap("Continue")
S.settle()
S.check(button("Attach") == "Attach (1)" and box():getInputText() == "Is this a sea story?", "attached, the words kept")
send()
S.check(says():find("Send will send to Anthropic: / • the whole text of this book / ", 1, true) and says():find("This book: .*Mock Series 3"),
    "the question names the book: " .. says())
S.shot("general_question")
S.tap("Allow once")
S.settle()
S.check(holds(WHOLE .. ' Title: "') and holds("Mock Series 3") and holds(FIRST) and holds(LAST), "so does the request")
S.closeAll()

-- ── 6. A book's window, with the Scope button and without it ────────────────
W.features({ enable_book_text_extraction = true, spoiler_free_chat = false })
S.plugin:onKOAssistantBookChat()
S.settle()
type_("What is it about?")
local list = bookText("Full document$")
S.check(list:find("^● No book text %(metadata only%)") and button("Scope") == "Scope (1)" and button("Attach") == "Attach",
    "with the Scope button there the pick is that button's: " .. tostring(button("Scope")) .. ", " .. tostring(button("Attach")))
S.closeAll()
W.features({ session_chips = { "web_search", "book_tools", "attach", "send" },
    _dismissed_session_chips = { "domain", "quick", "scope", "spoiler" } })
S.plugin:onKOAssistantBookChat()
S.settle()
type_("What is it about?")
S.check(not button("Scope"), "the reader hid it")
bookText("Full document$")
S.check(button("Attach") == "Attach (1)" and button("Text") == "Text N/A", "then it is attached")
send()
S.check(holds(WHOLE) and holds(LAST) and not holds("The whole text of the work:") and not last().searched, "and goes out once")
S.closeAll()
W.features({ session_chips = { "domain", "web_search", "book_tools", "quick", "scope", "attach", "spoiler", "send" },
    _dismissed_session_chips = {} })

-- ── 7. Beside a selection ───────────────────────────────────────────────────
W.select(0, 16)
W.highlightMenu()
S.tap({ "^Chat/Action" })
S.settle()
type_("Who says this?")
S.note("the button:", tostring(button("Ctx")))
S.tap({ "^Ctx" }, box())
S.tap({ "Off$" })
S.note("the popup:", rows())
S.tap("Also send book text...")
S.check(rows():find("^● No extra book text | ○ Current page"), "the same list: " .. rows())
S.check(boxes() == 1 and not keyboard(), "over the window as it stands, no keyboard over it")
S.shot("beside_a_selection")
S.tap("Close", S.top())
S.settle()
S.check(boxes() == 1 and button("Ctx") == "Ctx off" and box():getInputText() == "Who says this?",
    "left again: one window, and the button says what was picked before it: " .. tostring(button("Ctx")))
S.tap({ "^Ctx" }, box())
S.tap("Also send book text...")
S.tap({ "Full document$" })
S.settle()
S.check(button("Ctx") == "Ctx (1)", "a pick counts: " .. tostring(button("Ctx")))
S.tap({ "^Ctx" }, box())
S.check(S.find("Also send: Full document") ~= nil, "by its own name: " .. rows())
S.closeAll()

BookToolRunner.queryWith = queryWith
S.finish()
