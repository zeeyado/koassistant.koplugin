--[[
A chat that has all the text the AI may read brings no search along (B1154).

A chat that starts with the text goes out without the search, which has nothing to look up. Its
replies brought the search all the same, as shipped: another request to a provider's cache than the
one before, so the whole text was paid for once more. Walked with the reader's own taps on
KOReader's own windows; every request is read as it would go out, and the model (this script) looks
a page up before it answers wherever it is handed the search:

  1. The whole text under Scope: the Reply box says Text OFF, its long press says why; the reply
     begins with all of the request before it. A tap on Text brings the search back: what is looked
     up goes back, and never the whole text a second time (as shipped a short text is given whole at
     the first lookup).
  2. Up to the reader's place: the same, until they have read on behind the window; the next reply
     has the search again.
  3. An action that takes the text itself (Explain in Context, Send the text): its chat the same.
  4. The text attached to a reply: that one searches nothing, and nor do the ones after it.
  5. A chapter, and a text a limit cuts: there is more to read, so the search stays on.
  6. The chat of 1 opened again from the history: what its messages reach is not known, so it has
     the search as any chat.

When the search is on at all: tests/unit/test_text_search_default.lua; what Claude's cache reads
back of such a chat: tests/unit/test_search_conversation.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_streaming = false, enable_emoji_icons = false, enable_data_access_indicators = false,
    minimal_popup_mode = "off" })
local ui = S.open("Mock Series 3")
W.features({ enable_book_text_extraction = true, spoiler_free_chat = false })
S.plugin.action_service:addToHighlightMenu("explain_in_context")
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end

-- Every request as it would go out, nothing on the network
local sent = {}
local BookToolRunner = require("koassistant.tools.book_tool_runner")
local queryWith = BookToolRunner.queryWith
BookToolRunner.queryWith = function(_query, messages, config, done, plugin, reader)
    local looked = false
    return queryWith(function(wire, cfg, on_done)
        local heads, text = {}, {}
        for i, m in ipairs(wire) do
            heads[i] = tostring(m.role) .. ": " .. tostring(m.content)
            text[i] = type(m.content) == "table" and require("json").encode(m.content) or tostring(m.content)
        end
        sent[#sent + 1] = { searched = cfg.tools ~= nil, messages = heads, text = table.concat(text, "\n") }
        if cfg.tools and not looked then
            looked = true
            local args = { pages = { 1 } }
            on_done(true, { _tool_calls = true, calls = { { id = "look", name = "read_around", args = args } },
                raw_assistant_turn = { role = "assistant",
                    content = { { type = "tool_use", id = "look", name = "read_around", input = args } } } })
            return nil
        end
        on_done(true, "An answer.")
        return "An answer."
    end, messages, config, done, plugin, reader)
end

-- What only the last chapter says (the prose between the first and it repeats), and how often the
-- newest request has it
local LAST = "Tamsin took the warden's oath under the oldest tree"
local function times(words)
    return select(2, (sent[#sent] or { text = "" }).text:gsub("%s+", " "):gsub(words:gsub("%p", "%%%0"), ""))
end

local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
local function button(name)
    for _i, b in ipairs(S.buttons(box())) do
        if tostring(b.text):find("^" .. name) then return b.text end
    end
    return "(no such button)"
end
local viewer = function() return _G.ActiveChatViewer end
local function replyBox()
    viewer():askAnotherQuestion()
    S.settle()
    UIManager:forceRePaint()
end
-- The words typed into the box on top and sent: how many requests that made
local function send(words)
    local before = #sent
    box():setInputText(words)
    S.tap("Send", box())
    S.settle()
    return #sent - before
end
-- A reply goes out with no search, and begins with what the request before it said, message by
-- message: all but the plugin's own lines at its end (where the reader is, the language), which
-- are said anew each time.
local function plainReply(words, what)
    local earlier = sent[#sent].messages
    local n = send(words)
    local now, same, all, going_on = sent[#sent], 0, 0, true
    for i, message in ipairs(earlier) do
        going_on = going_on and message == now.messages[i]
        all = all + #message
        if going_on then same = same + #message end
    end
    S.check(n == 1 and not now.searched, what .. ": one request, and it brings no search")
    S.check(same > 3000 and all - same < 700, what .. ": it begins with the request before it ("
        .. same .. " of " .. all .. " characters)")
end
local function chatWith(pick, words)
    S.closeAll()
    S.plugin:onKOAssistantBookChat()
    S.settle()
    S.tap({ "^Scope" }, box())
    S.tap({ pick })
    S.settle()
    local n = send(words)
    S.check(n == 1 and not sent[#sent].searched, pick .. ": the chat's first request has the text and no search")
end

-- (a home that starts here shows its privacy notice over the first window)
S.plugin:onKOAssistantBookChat()
S.settle()

-- ── 1. The whole text ───────────────────────────────────────────────────────
chatWith("Full document$", "What is it about?")
S.check(times(LAST) == 1, "all of it")
local chat_id = viewer().original_history.chat_id
replyBox()
S.check(button("Text") == "Text OFF", "the Reply box: " .. button("Text"))
S.shot("reply_box")
S.hold("Text OFF")
local said = tostring(S.top().title or "") .. " " .. tostring(S.top().text or "")
S.check(said:find("all the text the AI may read is in this chat already", 1, true) ~= nil, "a long press says why: " .. said:gsub("\n", " / "))
S.shot("why")
S.tap("Close", S.top())
plainReply("Who is she?", "the reply")
replyBox()
S.tap("Text OFF", box())
S.check(button("Text") == "Text ON", "a tap turns it on: " .. button("Text"))
local n = send("Where is that said?")
S.check(n == 2 and sent[#sent].searched, "and the reply looks things up: " .. n .. " requests")
S.check(times(LAST) == 1 and sent[#sent].text:find("tool_result", 1, true) ~= nil,
    "what was looked up goes back, the whole text once: " .. times(LAST))

-- ── 2. Up to the reader's place ─────────────────────────────────────────────
W.features({ spoiler_free_chat = true })
local at = W.prose(4)
chatWith("Up to current position", "What happened so far?")
S.check(times(LAST) == 0, "nothing of the last chapter")
replyBox()
S.check(button("Text") == "Text OFF", "up to the reader's place: " .. button("Text"))
plainReply("And before that?", "a reply on the same page")
W.page(at + 3)
replyBox()
S.check(button("Text") == "Text ON", "they have read on: " .. button("Text"))
n = send("And now?")
S.check(n == 2 and sent[#sent].searched, "the reply can look up what came since: " .. n .. " requests")

-- ── 3. An action that takes the text itself ─────────────────────────────────
S.closeAll()
W.select(0, 16)
W.highlightMenu()
S.tap({ "^Explain in Context" })
S.tap("Send the text")
local before = #sent
S.tap("Run")
S.settle()
S.check(#sent == before + 1 and not sent[#sent].searched
    and sent[#sent].text:find("Text from the beginning up to the reader's current page:", 1, true) ~= nil,
    "Explain in Context goes out with the text up to the page")
replyBox()
S.check(button("Text") == "Text OFF", "its chat: " .. button("Text"))
plainReply("Say it in other words.", "a reply to the action")

-- ── 4. Attached to a reply ──────────────────────────────────────────────────
S.closeAll()
S.plugin:onKOAssistantBookChat()
S.settle()
S.check(button("Text") == "Text ON", "a chat with nothing of the text: " .. button("Text"))
send("Good evening!")
replyBox()
S.tap({ "^Attach" }, box())
S.tap("Book text…")
S.tap({ "Up to current position" })
S.settle()
S.check(button("Text") == "Text N/A", "the reply that brings it: " .. button("Text"))
n = send("Who is with her?")
S.check(n == 1 and not sent[#sent].searched, "one request, no search")
replyBox()
S.check(button("Text") == "Text OFF", "the next one: " .. button("Text"))
plainReply("Why?", "the reply after it")

-- ── 5. There is more to read ────────────────────────────────────────────────
chatWith("Current chapter", "What happens here?")
replyBox()
S.check(button("Text") == "Text ON", "a chapter is not all: " .. button("Text"))
W.features({ max_book_text_chars = 2000 })
S.closeAll()
S.plugin:onKOAssistantBookChat()
S.settle()
S.tap({ "^Scope" }, box())
S.tap({ "Up to current position" })
S.settle()
send("And so far?")
S.tap("Send this part")
S.settle()
replyBox()
S.check(button("Text") == "Text ON", "nor is a text that was cut: " .. button("Text"))
W.features({ max_book_text_chars = 4000000, spoiler_free_chat = false })
S.closeAll()

-- ── 6. Opened again from the history ────────────────────────────────────────
S.plugin.settings:flush()
local Manager = require("koassistant.chat.chat_history_manager")
local History = require("koassistant.chat.chat_history_dialog")
S.check(chat_id ~= nil, "the first chat was saved")
Manager:new():setLastOpenedChat(ui.document.file, chat_id)
S.plugin:onKOAssistantContinueLastOpened()
S.settle()
viewer = function() return History.current_chat_viewer end
S.check(viewer() ~= nil, "and opens again")
replyBox()
S.check(button("Text") == "Text ON", "its search is as in any chat: " .. button("Text"))

BookToolRunner.queryWith = queryWith
S.finish()
