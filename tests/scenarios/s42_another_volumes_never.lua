--[[
What another volume of the series gave to this book's X-Ray, and that volume's own privacy
setting (B1027), with an entry's text wherever a request takes it along (B1060).

The third volume's X-Ray holds an entry with a sentence from the first one. With the first
volume's text on Never that sentence stays on the reader's screen and in no request, whichever
way the request starts; and an entry's text is asked for wherever it leaves the device.

Walked with the reader's taps on the third volume, each way twice: with nobody on Never the
sentence is in the request (so the scenario sees it), with the first volume on Never it is not,
and the entry itself still goes.
  1. Chat about this, a typed message
  2. an action from that window; its answer in another language; the same when the model was
     overloaded and Try again repeats it
  3. Translate from that window, with Google
  4. AI Wiki
  5. words held on the entry's page, and Quick Explain from their menu
  6. words held on the entry's card, over the book
  7. words held in the X-Ray's full view, and the full view's Chat
  8. the X-Ray attached whole
Then the entry's text on Ask: Google is named in the question, a Cancel sends nothing, and Try
again asks again after an Allow once.

Read off the request as it goes out: BookToolRunner.queryWith is the last function before the wire.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = S.UIManager
local tr = require("koassistant.core.gettext")

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_streaming = false,
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    enable_web_search = false, enable_book_tools = false, quick_answer_default = false,
    xray_card_style = "popup" })
local ui = S.open("Mock Series 3")
W.features({ interaction_languages = { "English", "German" }, primary_language = "English" })
local file = ui.document.file
local function allowed(yes)
    W.features({ enable_book_text_extraction = yes and true or "ask" })
end

local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
-- every request, and how it ends: an answer, or the error put here
local sent, fails = {}, nil
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages, config, done)
    local machine = config.features._machine_translate
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent[#sent + 1] = { text = machine and machine.text or table.concat(text, "\n"), google = machine ~= nil }
    if fails then
        local err = fails
        fails = nil
        done(false, nil, err)
        return
    end
    done(true, "An answer.")
end
local OVERLOADED = "HTTP 503: The model is overloaded. Please try again later."

local LINE = "Kept the harbor lantern and read the tide ledgers."
local OWN = "distrusts the quiet"
local FIRST = S.book("Mock Series 1")
local KEY = require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND.book_text
local function firstVolumeNever(on)
    local ds = require("koassistant.storage.doc_settings").resolve(FIRST, ui)
    if on then ds:saveSetting(KEY, false) else ds:delSetting(KEY) end
    ds:flush()
end
local function has(text, words) return type(text) == "string" and text:find(words, 1, true) ~= nil end
local function texts(w) return table.concat(S.texts(w), " | ") end
local function question()
    local window = S.find("Allow once")
    return window and tostring(window.title or ""):gsub("\n", " / ") or nil
end
local function box()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end

-- ── A finger that holds a word, or drags over several ───────────────────────
local function gesture(kind, x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = kind,
        pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = require("ui/time").now() }))
    S.settle(1)
end
-- the middle of a word on the page an HTML widget shows
local function wordAt(html, word)
    local pg = html.document:openPage(html.page_number)
    local lines = pg:getPageText()
    pg:close()
    for _i, line in ipairs(lines) do
        for _j, w in ipairs(line) do
            if type(w) == "table" and w.word == word then
                return html.dimen.x + math.floor((w.x0 + w.x1) / 2), html.dimen.y + math.floor((w.y0 + w.y1) / 2)
            end
        end
    end
    error("not on the page: " .. word)
end
-- the words from one to another held and dragged over, then a row of their menu
local function selectWords(html, from, to, row)
    local x1, y1 = wordAt(html, from)
    local x2, y2 = wordAt(html, to)
    gesture("hold", x1, y1)
    gesture("hold_pan", x2, y2)
    gesture("hold_release", x2, y2)
    S.settle()
    UIManager:forceRePaint()
    S.tap(row)
    S.settle()
end

-- ── The ways ────────────────────────────────────────────────────────────────
local function xray(row)
    S.closeAll()
    S.plugin:_showLiveXray(file)
    S.settle()
    UIManager:forceRePaint()
    S.tap(row)
    return S.top()
end
local function page()
    xray({ "^" .. tr("Cast") })
    S.tap({ "^Tamsin Vael" })
    return S.top()
end
local function window()
    page()
    S.tap("Chat about this")
    return box()
end
local function typed(words)
    box():setInputText(words)
    S.tap("Send", box())
    S.settle()
end
-- the Dictionary's answer on the entry, then its Language button
local function inGerman(open, err)
    open()
    S.tap("Show More Actions…")
    S.tap("Dictionary")
    S.settle()
    if question() then S.tap("Allow once") S.settle() end
    fails = err
    S.tap("Language")
    S.tap({ "Deutsch" })
    S.settle()
end
local function last() return sent[#sent] and sent[#sent].text or nil end
local WAYS = {
    { "Chat about this", function() window() typed("Who is she?") end },
    { "an action from that window", function() window() S.tap("Explain") end },
    { "its answer in another language", function() inGerman(window) end },
    { "Try again after an error", function()
        inGerman(window, OVERLOADED)
        S.check(S.find("Try again") ~= nil, "(an overloaded model: Try again is offered)")
        S.tap("Try again")
    end },
    { "Translate with Google", function()
        W.features({ translate_engine = "machine" })
        window()
        S.tap("Show More Actions…")
        S.tap("Translate")
        S.settle()
        W.features({ translate_engine = "ai" })
        S.check(sent[#sent] and sent[#sent].google == true, "(the translation went to Google)")
    end },
    { "AI Wiki", function()
        -- (the one kept from the time before would only be shown)
        require("koassistant.artifacts.action_cache").clearWikiEntries(file)
        page()
        S.tap("More…")
        S.tap("AI Wiki")
    end },
    { "words on the entry's page", function()
        selectWords(page().scroll_text_w.htmlbox_widget, "inland", "mind", "Quick Explain")
    end },
    { "words on the entry's card", function()
        S.closeAll()
        S.chapter("The Orchard Post")
        for _i, m in ipairs(S.marks()) do
            if m.name == "Tamsin Vael" then
                gesture("tap", m.x + math.floor(m.w / 2), m.y + math.floor(m.h / 2))
                break
            end
        end
        S.settle()
        UIManager:forceRePaint()
        selectWords(S.top().scroll_w.htmlbox_widget, "inland", "mind", "Quick Explain")
    end },
    { "words in the full view", function()
        -- (a long text gives the words' own paragraph, unless its reader wants all of it)
        W.features({ window_selection_context = "whole" })
        local w = xray("Full View")
        selectWords(w.scroll_text_w.htmlbox_widget, "inland", "mind", "Quick Explain")
    end },
    { "the full view's Chat", function() xray("Full View") S.tap("→ Chat") typed("Who is she?") end },
    { "the X-Ray attached whole", function()
        S.closeAll()
        S.plugin:onKOAssistantBookChat()
        S.settle()
        S.tap({ "^Attach" })
        S.tap("Artifact…")
        S.tap({ "^X%-Ray" })
        typed("Who is she?")
    end },
}

-- (a home that starts here shows its privacy notice over the first window)
S.plugin:onKOAssistantBookChat()
S.settle()
S.closeAll()

allowed(true)
for _i, way in ipairs(WAYS) do
    local name, go = way[1], way[2]
    firstVolumeNever(false)
    sent = {}
    go()
    S.settle()
    local before = last()
    S.check(has(before, LINE), name .. ": the first volume's sentence goes along")
    firstVolumeNever(true)
    sent = {}
    go()
    S.settle()
    local after = last()
    if not S.check(has(after, OWN) and not has(after, LINE) and not has(after, "The Lantern"),
            name .. ": that volume on Never: the entry goes, its sentence and its title do not") then
        S.note("sent:", tostring(after):gsub("\n", " / "):sub(1, 900))
    end
    S.check(question() == nil, name .. ": and nothing is asked: the book itself is allowed")
end

-- ── On the reader's screen it stays ─────────────────────────────────────────
S.check(has(page().text, LINE), "the entry's page still shows the sentence")
S.shot("page")

-- ── The entry on Ask ────────────────────────────────────────────────────────
allowed(false)
W.features({ translate_engine = "machine" })
sent = {}
window()
S.tap("Show More Actions…")
S.tap("Translate")
S.settle()
S.note("asked:", tostring(question()))
S.check(#sent == 0 and has(question(), "Google Translate") and has(question(), "this X-Ray entry, built from the book's text"),
    "Translate with Google asks before the entry's text goes, and names Google")
S.shot("google_question")
S.tap("Cancel")
S.settle()
S.check(#sent == 0, "a Cancel sends nothing")
W.features({ translate_engine = "ai" })
inGerman(window, OVERLOADED)
S.check(#sent == 2 and S.find("Try again") ~= nil, "allowed once in this window: its other language goes out, and fails")
S.tap("Try again")
S.settle()
S.check(#sent == 2 and has(question(), "this X-Ray entry, built from the book's text"), "Try again asks: that was once")
S.tap("Allow once")
S.settle()
S.check(#sent == 3 and has(last(), OWN) and has(last(), "German") and not has(last(), LINE), "and sends what it may")

firstVolumeNever(false)
S.finish()
