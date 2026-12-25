--[[
The whole text of the open book with a typed message, in one tap: Scope, Full document.

The text went out before only as a range picked by hand, from the first heading through the last.
Walked with the reader's taps on KOReader's own windows, and read off the request as it goes out:

  1. Protection off: the row is picked at once, the chip says so, the question before the Send
     names the whole text, and the request holds the first and the last page of the book. A
     Cancel keeps the words and the pick.
  2. Protection on, in the middle of the book: the row asks once about the part not read yet.
     Without a yes nothing is picked; with one the whole text goes out.
  3. Up to current position and the current page are what they were, each by its own name.
  4. A long text asks about its size, and a Cancel keeps the words.
  5. A text over the reader's own limit says which part would go, and the model is not told that
     it has the whole.

The names, the labels and the size question one by one: tests/unit/test_book_part.lua; which
pages a pick means: tests/unit/test_chip_scope.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    enable_web_search = false, enable_book_tools = false, quick_answer_default = false,
    enable_book_text_extraction = false, spoiler_free_chat = false })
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

-- What only the first and only the last chapter say (the prose between them repeats)
local ContextExtractor = require("koassistant.request.context_extractor")
local first, last = "Tamsin Vael came inland to Hollowmere", "Tamsin took the warden's oath under the oldest tree"
do
    local whole = ContextExtractor:new(ui, { enable_book_text_extraction = true, max_book_text_chars = 4000000 }):getFullDocumentText().text
    S.check(select(2, whole:gsub(first, "")) == 1 and select(2, whole:gsub(last, "")) == 1,
        "(the book has both, once: " .. #whole .. " characters)")
end
local function holds(words) return sent ~= nil and sent:gsub("%s+", " "):find(words, 1, true) ~= nil end

-- (a dialog's title and a confirm's question are none of its texts)
local function texts()
    local w = S.top()
    return tostring(w.title or w.text or "") .. " | " .. table.concat(S.texts(), " | ")
end
local function question()
    local window = S.find("Allow once")
    return window and tostring(window.title or ""):gsub("\n", " / ") or nil
end
local function window(words)
    S.closeAll()
    S.plugin:onKOAssistantBookChat()
    S.settle()
    S.plugin.current_input_dialog:setInputText(words)
    requests, sent = 0, nil
end
-- (a home that starts here shows its privacy notice over the first window)
window("")

-- ── 1. Nothing to protect: one tap ──────────────────────────────────────────
window("What is it about?")
S.shot("window")
S.tap({ "^Scope" })
S.note("the list:", texts())
S.shot("scope_list")
S.tap({ "Full document$" })
S.settle()
S.note("after the pick:", texts())
S.check(S.top() == S.plugin.current_input_dialog, "picked at once: the window is back")
S.shot("picked")
S.tap("Send")
S.note("the question:", tostring(question()))
S.check(tostring(question()):find("the whole text of this book", 1, true) ~= nil, "the question names the whole text")
S.shot("question")
S.tap("Cancel")
S.settle()
S.check(requests == 0 and S.plugin.current_input_dialog:getInputText() == "What is it about?", "a Cancel keeps the words")
S.tap("Send")
S.tap("Allow once")
S.settle()
S.check(requests == 1, "the message goes out")
S.check(holds("The whole text of the work:"), "the model is told that it is the whole text")
S.check(holds(first) and holds(last), "and it holds the first chapter and the last")
S.check(holds("What is it about?"), "with the question")

-- ── 2. Spoiler protection on, in the middle of the book ─────────────────────
W.features({ spoiler_free_chat = true })
W.prose(4)
local place = ContextExtractor:new(ui, {}):getReadingProgress()
S.note("the reader's place:", tostring(place.formatted))
window("What is it about?")
S.tap({ "^Scope" })
S.tap({ "Full document$" })
S.settle()
S.note("the row asks:", texts())
S.check(texts():find("This covers parts you haven't read yet", 1, true) ~= nil, "it asks about the part not read yet")
S.shot("unread")
S.tap("Cancel")
S.settle()
S.tap("Send")
S.settle()
S.check(requests == 1 and question() == nil and not holds(last), "without a yes nothing of the text goes out")

window("What is it about?")
S.tap({ "^Scope" })
S.tap({ "Full document$" })
S.settle()
S.tap("Continue")
S.settle()
S.tap("Send")
S.check(tostring(question()):find("the whole text of this book", 1, true) ~= nil, "with one, the question names the whole text")
S.tap("Allow once")
S.settle()
S.check(requests == 1 and holds("The whole text of the work:") and holds(first) and holds(last), "and all of it goes out")

-- ── 3. The other picks ──────────────────────────────────────────────────────
window("What is it about?")
S.tap({ "^Scope" })
S.tap({ "Up to current position" })
S.settle()
S.tap("Send")
S.check(tostring(question()):find("text from this book, up to your position", 1, true) ~= nil, "up to the reader's place, by its name")
S.tap("Allow once")
S.settle()
S.check(requests == 1 and holds("from the beginning to the reader's current position") and holds(first) and not holds(last),
    "and it stops there")
window("What is it about?")
S.tap({ "^Scope" })
S.tap({ "Current page$" })
S.settle()
S.tap("Send")
S.settle()
S.check(requests == 1 and question() == nil and holds("Text of the reader's current page:") and not holds(first),
    "the page goes out alone (Text Around What You Tap is allowed as shipped)")

-- ── 4. A long text ──────────────────────────────────────────────────────────
W.features({ enable_book_text_extraction = true, spoiler_free_chat = false })
local Constants = require("koassistant.core.constants")
local limit = Constants.LARGE_EXTRACTION_THRESHOLD
Constants.LARGE_EXTRACTION_THRESHOLD = 1000
window("What is it about?")
S.tap({ "^Scope" })
S.tap({ "Full document$" })
S.settle()
S.tap("Send")
S.settle()
S.note("a long text:", texts())
S.check(requests == 0 and texts():find("Large text extraction", 1, true) ~= nil, "a long text asks about its size")
S.shot("size")
S.tap("Cancel")
S.settle()
S.check(requests == 0 and S.plugin.current_input_dialog:getInputText() == "What is it about?", "a Cancel keeps the words")
S.tap("Send")
S.settle()
S.tap("Continue")
S.settle()
S.check(requests == 1 and holds(last), "Continue sends it")
Constants.LARGE_EXTRACTION_THRESHOLD = limit

-- ── 5. A text over the reader's own limit ───────────────────────────────────
W.features({ max_book_text_chars = 2000 })
window("What is it about?")
S.tap({ "^Scope" })
S.tap({ "Full document$" })
S.settle()
S.tap("Send")
S.settle()
S.note("a cut text:", texts())
S.check(requests == 0 and texts():find("Only part of the text would be sent: from ", 1, true) ~= nil
    and texts():find("Max Text Characters", 1, true) ~= nil, "a cut text says what would go, and which limit it is")
S.shot("cut")
S.tap("Send this part")
S.settle()
S.check(requests == 1 and holds("Text from the work:") and not holds("The whole text of the work:") and holds(last)
    and not holds(first), "the model is not told that it has the whole")
S.finish()
