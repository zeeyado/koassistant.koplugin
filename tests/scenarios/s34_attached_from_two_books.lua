--[[
Saved results of two books attached to one chat, each allowed once.

Picking a saved result under Attach asks for what it was made from, when that is on Ask. The
answer is kept with what was picked: both results go out with the message, whatever was picked
after the first one. (The run's own allowance holds one book, so the second pick took the first
one's away, and the first was left out at the Send with a notice.)

Walked with the reader's taps in the book's window, and read off the request as it goes out:
BookToolRunner.queryWith is the last function before the wire.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    enable_web_search = false, enable_book_tools = false, quick_answer_default = false })
local ui = S.open("Mock Series 3")

local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local sent
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages)
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent = table.concat(text, "\n")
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
        { path = here, ui = ui })) == "ask", "book text is on Ask, as shipped")

local function texts() return table.concat(S.texts(), " | ") end
local Attachments = require("koassistant.request.attachments")

S.plugin:onKOAssistantBookChat()
S.settle()
S.plugin.current_input_dialog:setInputText("compare the two")

S.tap({ "^Attach" })
S.tap("Artifact…")
S.note("this book's:", texts())
S.tap({ "^Summary" })
S.note("asked:", texts())
S.check(S.find("Allow once") ~= nil, "a result made from the book's text asks for it")
S.tap("Allow once")
S.check(Attachments.count() == 1, "the open book's summary is attached")

S.tap({ "^Attach" })
S.tap("Artifact…")
S.tap({ "^All books" })
S.note("books:", texts())
S.tap({ "Mock Series 1" })
S.note("the other's:", texts())
S.tap({ "^Summary" })
S.check(S.find("Allow once") ~= nil, "another book's asks for that book's")
S.tap("Allow once")
S.check(Attachments.count() == 2, "and is attached beside it")

S.tap("Send")
S.note("after Send:", texts())
S.check(type(sent) == "string", "the message goes out")
S.check(sent and sent:find("RESULT OF ANOTHER BOOK", 1, true) ~= nil, "with the second book's summary")
S.check(sent and sent:find("RESULT OF THE OPEN BOOK", 1, true) ~= nil, "and with the first one's, allowed once before it")
UIManager:forceRePaint()
S.finish()
