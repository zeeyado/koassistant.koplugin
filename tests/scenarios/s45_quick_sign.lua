--[[
A toolbar button that Quick has changed says so (B1052).

Quick turns Web and Text off for what is typed and for the few actions that take
it; every other action goes by the button's own value. The buttons read "OFF" and
nothing told the reader that this did not count for all. With the reader's own
taps, in the input window, in a chat's Reply box and in the same chat opened
again; every request is read as it would go out:

- turned on, Quick puts an asterisk on each button it has changed, and one short
  line says that not every action follows; the long press on such a button says
  what the asterisk means;
- no asterisk on a button that was off anyway, nor on one the reader taps while
  Quick is on; the domain gets one only where the preset leaves the domain out;
- what is typed goes without web and text search, an action that takes Quick goes
  without the web, one that does not goes with it;
- a chat begun with Quick on gets its Web and Text back when Quick is turned off
  in the Reply box, also after it was opened again; a button the reader turned on
  against Quick stays on.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_streaming = false, enable_emoji_icons = false, enable_data_access_indicators = false,
    tool_whole_text = false })
S.open("Mock Series 3")
W.features({ enable_book_text_extraction = true, enable_web_search = true, enable_book_tools = true,
    quick_answer_default = false })
W.prose(4)
local book = S.ui.document.file

local BookToolRunner = require("koassistant.tools.book_tool_runner")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")
local Manager = require("koassistant.chat.chat_history_manager")
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end

-- Every request as it would go out, nothing on the network. searched = it hands
-- the model the tools that search the text, and with this provider the web beside them
local sent = {}
local function answer(wire, cfg, on_done)
    sent[#sent + 1] = { searched = cfg.tools ~= nil, web = cfg.enable_web_search == true, asks = tostring(wire[#wire].content) }
    on_done(true, "An answer.")
    return "An answer."
end
local queryWith = BookToolRunner.queryWith
BookToolRunner.queryWith = function(_query, messages, config, done, plugin, ui)
    return queryWith(answer, messages, config, done, plugin, ui)
end

-- the notices shown since the last look (they are gone once S.settle has run)
local notices = {}
do
    local show = UIManager.show
    UIManager.show = function(ui_manager, widget, ...)
        if type(widget) == "table" and widget.toast and widget.text then notices[#notices + 1] = widget end
        return show(ui_manager, widget, ...)
    end
end
local function noticed()
    local texts, cut = {}, false
    for _i, w in ipairs(notices) do
        texts[#texts + 1] = w.text
        if w.frame[1][1]:isTruncated() then cut = true end
    end
    notices = {}
    return table.concat(texts, " | ") .. (cut and " (CUT)" or "")
end

-- The box the reader types in, under its keyboard or not
local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
-- What its buttons read: "Web ON | Text OFF* | Quick ON"
local function reads(names)
    local out = {}
    for _i, name in ipairs(names or { "Web", "Text", "Quick" }) do
        for _j, b in ipairs(S.buttons(box())) do
            if tostring(b.text):find("^" .. name) then out[#out + 1] = b.text break end
        end
    end
    return table.concat(out, " | ")
end
local function says(expected, what, names)
    local got = reads(names)
    S.check(got == expected, what .. ": " .. got .. (got ~= expected and " (expected " .. expected .. ")" or ""))
end
local function title()
    local w = S.top()
    local name = type(w.title) == "string" and w.title or ""
    -- (a long press' window keeps the words under its name apart)
    return type(w.text) == "string" and name .. "\n" .. w.text or name
end
-- a long press on a button: the words above the picker it opens
local function held(text)
    S.hold(text)
    local words = title()
    S.tap("Close", S.top())
    return words
end
local NOTE = "* Quick turned this off for what you type and for actions that take Quick"
-- What each request of a send carries, in order (a search of the text and the
-- web never go in one request: with both on the search comes first, and here
-- the model answers from it)
local function send(text)
    box():setInputText(text)
    local before = #sent
    S.tap("Send", box())
    S.settle()
    local each = {}
    for i = before + 1, #sent do
        each[#each + 1] = (sent[i].searched and "text search" or "plain") .. (sent[i].web and " + web" or "")
    end
    return table.concat(each, ", then ")
end
local viewer
local function replyBox()
    viewer():askAnotherQuestion()
    S.settle()
    UIManager:forceRePaint()
end

-- ── The input window ────────────────────────────────────────────────────────

local function bookChat()
    S.closeAll()
    S.plugin:onKOAssistantBookChat()
    S.settle()
    notices = {}
end
bookChat()
says("Web ON | Text ON | Quick", "a window opens with the reader's own")
S.tap("Quick", box())
says("Web OFF* | Text OFF* | Quick ON", "Quick turned on: what it changed carries the asterisk")
local said = noticed()
S.check(said == "Web and text search off*, but not for every action", "one line says that not all follow: " .. said)
S.shot("input_quick_on")

local words = held("Web OFF*")
S.check(words:find("^Web Search\n") and words:find(NOTE, 1, true), "the long press on Web says what the asterisk means: "
    .. words:gsub("\n", " / "))
S.hold("Text OFF*")
S.shot("text_held")
words = title()
S.check(words:find("^Text Search\n") and words:find(NOTE, 1, true) and not words:find("before it answers", 1, true),
    "on Text too, in the place of what the search does: " .. words:gsub("\n", " / "))
S.tap("○ For this book", S.top())
S.check(title():find(NOTE, 1, true) ~= nil and S.find("● For this book") ~= nil, "it stays on the picker's other half")
S.tap("Close", S.top())
says("Web OFF* | Text OFF* | Quick ON", "a look changes nothing")

noticed()
S.tap("Web OFF*", box())
says("Web ON | Text OFF* | Quick ON", "a tap makes Web the reader's: on, no asterisk")
S.check(noticed() == "Web search on (overrides Quick preset)", "and says so")
words = held("Web ON")
S.check(words:find("^Web Search\n") and not words:find("* Quick", 1, true), "its long press then has nothing to explain: "
    .. words:gsub("\n", " / "))
S.tap("Web ON", box())
says("Web OFF | Text OFF* | Quick ON", "off again by hand: no asterisk")

bookChat()
S.tap("Quick", box())
noticed()
S.tap("Quick ON", box())
says("Web ON | Text ON | Quick", "Quick off again: the reader's own are back")
said = noticed()
S.check(said == "Quick answer off: web search and text search back on", "and it says so: " .. said)

-- a button that was off anyway
W.features({ enable_web_search = false })
bookChat()
S.tap("Quick", box())
says("Web OFF | Text OFF* | Quick ON", "Web was off anyway: no asterisk")
said = noticed()
S.check(said == "Text search off*, but not for every action", "and only Text is named: " .. said)
W.features({ enable_web_search = true })

-- ── A chat begun with Quick on, and its replies ─────────────────────────────

bookChat()
S.tap("Quick", box())
local went = send("Who keeps the lamp?")
S.check(went == "plain", "what is typed follows Quick: " .. went)
viewer = function() return _G.ActiveChatViewer end
replyBox()
says("Web OFF* | Text OFF* | Quick ON", "the Reply box says the same")
S.shot("reply_quick_on")
words = held("Web OFF*")
S.check(words:find(NOTE, 1, true) ~= nil, "and so does its long press")
S.tap("Quick ON", box())
says("Web ON | Text ON | Quick", "Quick off: what the chat began with is back")
went = send("And after them?")
S.check(went == "text search + web", "and the reply searches the text: " .. went)
replyBox()
S.tap("Text ON", box())
went = send("And elsewhere?")
S.check(went == "plain + web", "with Text off by hand, the web: " .. went)
replyBox()
S.tap("Text OFF", box())
S.tap("Quick", box())
says("Web OFF* | Text OFF* | Quick ON", "Quick on again: it holds for what was tapped here before, too")
S.tap("Quick ON", box())
S.tap("Text ON", box())
S.tap("Web ON", box())
S.tap("Text OFF", box())
S.tap("Quick", box())
says("Web OFF | Text OFF* | Quick ON", "Web turned off by hand and then Quick: only Text is Quick's doing")
S.tap("Quick ON", box())
says("Web OFF | Text ON | Quick", "Quick off: each as it was tapped")
S.closeAll()

-- (a chat with nothing tapped in it)
bookChat()
S.tap("Quick", box())
send("Who keeps the lamp?")
replyBox()
went = send("In a word?")
S.check(went == "plain", "a quick reply: " .. went)
replyBox()
S.tap("Web OFF*", box())
says("Web ON | Text OFF* | Quick ON", "Web turned on against Quick")
went = send("What does the web say?")
S.check(went == "plain + web", "the reply goes to the web alone: " .. went)
local id = viewer().original_history.chat_id
S.closeAll()

Manager:new():setLastOpenedChat(book, id)
S.plugin:onKOAssistantContinueLastOpened()
S.settle()
viewer = function() return ChatHistoryDialog.current_chat_viewer end
replyBox()
says("Web ON | Text OFF* | Quick ON", "opened again it has the buttons it was left with")
went = send("And now?")
S.check(went == "plain + web", "which its next reply follows: " .. went)
replyBox()
S.tap("Quick ON", box())
says("Web ON | Text ON | Quick", "Quick off after that: Text is back")
went = send("Where is it said?")
S.check(went == "text search + web", "for the reply too: " .. went)

-- ── Actions started from a window with Quick on ─────────────────────────────

-- (Explain follows the Web button here, a change of the reader's own: as shipped
-- the five actions that take Quick never search the web)
S.plugin.settings:saveSetting("builtin_action_overrides", { ["highlight:explain"] = { enable_web_search = "global" } })
local service = S.plugin.action_service
service:loadActions()
local function run(action_id)
    S.closeAll()
    W.select(12, 9)
    W.highlightMenu()
    S.tap({ "^Chat/Action" })
    S.settle()
    S.tap("Quick", box())
    says("Web OFF* | Text OFF* | Quick ON", action_id .. ", from a passage's window")
    local before = #sent
    S.tap(service:getAction("highlight", action_id).text, box())
    S.settle()
    return #sent > before and (sent[#sent].web and "web" or "no web") or "nothing sent"
end
went = run("connect")
S.check(went == "web", "Connect does not take Quick: it goes with the web, as its button was: " .. went)
went = run("explain")
S.check(went == "no web", "Explain takes it: " .. went)
viewer = function() return _G.ActiveChatViewer end
replyBox()
says("Web OFF* | Text OFF* | Quick ON", "its Reply box: Quick is why the web and the search are off, in an action's chat too")
S.tap("Quick ON", box())
says("Web ON | Text ON | Quick", "Quick off: both are back")

-- ── The domain, where the preset leaves it out ──────────────────────────────

W.features({ selected_domain = "synthesis" })
bookChat()
local name = require("koassistant.prompts.domain_loader").getDomainById("synthesis", {}).name
says(name, "the domain by its name", { name, "Domain" })
S.tap("Quick", box())
says(name, "Quick leaves it alone as shipped", { name, "Domain" })
W.features({ quick_preset_skip_domain = true })
bookChat()
S.tap("Quick", box())
says("Domain*", "with Skip domain lens on it is left out, and says so", { name, "Domain" })
S.tap("Domain*", box())
S.check(title():find("^Domain & Type\n") and title():find(NOTE, 1, true), "and its picker says why: "
    .. title():gsub("\n", " / "))
S.tap("Close", S.top())
S.closeAll()
W.features({ quick_preset_skip_domain = false, selected_domain = "" })

-- ── With icons ──────────────────────────────────────────────────────────────

W.features({ enable_emoji_icons = true })
bookChat()
-- (one line, in the size it had: the row keeps its height)
local function height() return box().button_table:getSize().h end
local before = height()
S.tap("⚡ OFF", box())
says("🌐 OFF* | 🔍 OFF* | ⚡ ON", "with icons", { "🌐", "🔍", "⚡" })
S.check(height() == before, "the row is as high as it was: " .. height() .. ", " .. before)
S.shot("input_icons")
S.closeAll()

BookToolRunner.queryWith = queryWith
S.finish()
