--[[
Saved results of two books attached to one chat: the picks ask nothing, the Send does (B1025).

Both were made from their book's text, which is on Ask. A pick under Attach only puts them on the
list; the Send asks for the other book's first, by itself and with that book named, then for the
open book's. A Cancel keeps the words and both of them; what was allowed once for the other book
is not asked again; allowed, both go out with the message, each to the one it was allowed for.
An action's run asks for what is attached in the same way. A passage's action whose source popup
sends it to search the book asks at Run, before the search, for all of it: nothing after.

Walked with the reader's taps in the book's window, and read off the request as it goes out:
BookToolRunner.queryWith is the last function before the wire.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    enable_web_search = false, enable_book_tools = false, quick_answer_default = false,
    enable_book_text_extraction = false })
local ui = S.open("Mock Series 3")

local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local sent, requests = nil, 0
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages)
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent, requests = table.concat(text, "\n"), requests + 1
end

-- Each book's own marker in its saved result
local ActionCache = require("koassistant.artifacts.action_cache")
local here = ui.document.file
local other = S.book("Mock Series 1")
for path, words in pairs({ [here] = "RESULT OF THE OPEN BOOK", [other] = "RESULT OF ANOTHER BOOK" }) do
    ActionCache.setSummaryCache(path, words, 1.0, { model = "m", used_book_text = true })
end
S.check(require("koassistant.request.privacy_gates").resolve("book_text",
    require("koassistant.request.privacy_gates").context(S.plugin.settings:readSetting("features") or {}, "anthropic",
        { path = here, ui = ui })) == "ask", "book text is on Ask")

local function texts() return table.concat(S.texts(), " | ") end
local Attachments = require("koassistant.request.attachments")

-- (a home that starts here shows its privacy notice over the first window)
S.plugin:onKOAssistantBookChat()
S.settle()
S.closeAll()
S.plugin:onKOAssistantBookChat()
S.settle()
S.plugin.current_input_dialog:setInputText("compare the two")

local function question()
    local window = S.find("Allow once")
    return window and tostring(window.title or ""):gsub("\n", " / ") or nil
end

S.tap({ "^Attach" })
S.tap("Artifact…")
S.note("this book's:", texts())
S.tap({ "^Summary" })
S.check(question() == nil and Attachments.count() == 1, "the open book's summary is attached, nothing is asked")

S.tap({ "^Attach" })
S.tap("Artifact…")
S.tap({ "^All books" })
S.note("books:", texts())
S.tap({ "Mock Series 1" })
S.note("the other's:", texts())
S.tap({ "^Summary" })
S.check(question() == nil and Attachments.count() == 2, "nor is another book's")

S.tap("Send")
S.note("the first question:", tostring(question()))
S.check(tostring(question()):find("attached, built from the book's text", 1, true) ~= nil, "the Send asks for what is attached")
S.check(tostring(question()):find("This book: .*Mock Series 1") ~= nil, "the other book's first, with its name")
S.tap("Allow once")
S.settle()
S.note("the second:", tostring(question()))
S.check(question() ~= nil and tostring(question()):find("This book:", 1, true) == nil, "then the open book's")
S.tap("Cancel")
S.settle()
S.check(requests == 0, "a Cancel sends nothing")
S.check(S.plugin.current_input_dialog and S.plugin.current_input_dialog:getInputText() == "compare the two"
    and Attachments.count() == 2, "and keeps the words and both of them")

S.tap("Send")
S.check(question() ~= nil and tostring(question()):find("This book:", 1, true) == nil,
    "the next Send asks for the open book's alone: the other's was answered")
S.tap("Allow once")
S.settle()
S.note("after Send:", texts())
S.check(requests == 1, "the message goes out")
S.check(sent and sent:find("RESULT OF ANOTHER BOOK", 1, true) ~= nil, "with the other book's summary")
S.check(sent and sent:find("RESULT OF THE OPEN BOOK", 1, true) ~= nil, "and with the open one's")
S.check(Attachments.count() == 0, "nothing stays attached for the next chat")

-- ── an action's run from the window ─────────────────────────────────────────
S.closeAll()
S.plugin:onKOAssistantBookChat()
S.settle()
S.tap({ "^Attach" })
S.tap("Artifact…")
S.tap({ "^Summary" })
S.note("the window's actions:", texts())
requests, sent = 0, nil
S.tap("About Author")
S.settle()
S.note("the run's question:", tostring(question()))
S.check(requests == 0 and tostring(question()):find("attached, built from the book's text", 1, true) ~= nil,
    "an action's run asks for what is attached")
S.tap("Allow once")
S.settle()
S.check(requests == 1 and sent and sent:find("RESULT OF THE OPEN BOOK", 1, true) ~= nil, "and sends it along, asked once")

-- ── a passage's action with a source popup ──────────────────────────────────
-- (the search of the book stands for itself: that it ran, and when)
local searched = 0
require("koassistant.tools.book_tool_runner").gatherForAction = function(spec)
    searched = searched + 1
    spec.on_complete("WHAT WAS LOOKED UP", { tool_calls = 1 })
end
local function passageWindow()
    S.closeAll()
    W.select(0, 16)
    W.highlightMenu()
    S.tap({ "^Chat/Action" })
    S.tap({ "^Attach" })
    S.tap("Artifact…")
    S.tap({ "^Summary" })
    S.tap({ "^Attach" })
    S.tap("Artifact…")
    S.tap({ "^All books" })
    S.tap({ "Mock Series 1" })
    S.tap({ "^Summary" })
    requests, sent, searched = 0, nil, 0
    S.tap({ "^Explain in Context" })
end
W.prose(4)
passageWindow()
S.check(Attachments.count() == 2, "both summaries are attached in a passage's window")
S.tap({ "^Search the text" })
S.tap("Run")
S.note("Run asks:", tostring(question()))
S.check(tostring(question()):find("This book: .*Mock Series 1") ~= nil and searched == 0, "Run asks for the other book's first")
S.tap("Allow once")
S.settle()
S.note("then:", tostring(question()))
S.check(tostring(question()):find("the passages it looks up in this book", 1, true) ~= nil
    and tostring(question()):find("Summary (attached, built from the book's text)", 1, true) ~= nil,
    "then for the search and this book's summary, in one question")
S.check(searched == 0 and requests == 0, "with nothing looked up or sent yet")
S.tap("Allow once")
S.settle()
S.check(question() == nil and searched == 1 and requests == 1, "allowed, it searches and answers without another question")
S.check(sent and sent:find("WHAT WAS LOOKED UP", 1, true) and sent:find("RESULT OF ANOTHER BOOK", 1, true)
    and sent:find("RESULT OF THE OPEN BOOK", 1, true) and true or false, "with what was looked up and both summaries")

passageWindow()
S.tap({ "^Search the text" })
S.tap("Run")
S.tap("Allow once")
S.settle()
S.tap("Cancel")
S.settle()
S.check(searched == 0 and requests == 0 and question() == nil, "a Cancel there searches and sends nothing")

passageWindow()
S.tap({ "^Send the text" })
S.tap("Run")
S.tap("Allow once")
S.settle()
S.note("the text sent:", tostring(question()))
S.check(tostring(question()):find("text from this book", 1, true) ~= nil
    and tostring(question()):find("Summary (attached, built from the book's text)", 1, true) ~= nil,
    "with the text sent, the same: one question for the text and the summary")
S.tap("Allow once")
S.settle()
S.check(question() == nil and searched == 0 and requests == 1 and sent
    and sent:find("RESULT OF THE OPEN BOOK", 1, true) ~= nil, "and it goes, asked once")
UIManager:forceRePaint()
S.finish()
