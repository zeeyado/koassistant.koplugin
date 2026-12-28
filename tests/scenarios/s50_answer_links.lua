--[[
What came with an answer is a tap away at its end (B1055): "Reasoning · Sources
(4)" under the answer, each a link to that answer's own. A saved chat of a book
is opened from the history as a reader opens it, its pages are read back from
the page engine, and a finger goes where the engine says the links stand.

  1. Under each answer a line with what came with it, over the dotted line of
     every link of ours; an answer that came with nothing has none, and none
     stands above an answer any more.
  2. A tap on one, or just beside it, opens that answer's own and nothing of
     the other's; one further off is the page's. More… still has every
     answer's.
  3. A book that is protected from spoilers: the link to the thinking says so
     before it is opened.
  4. The line that names a picture of the chat is such a link too.
  5. Plain Text, and KOReader's own switch for links off: words, and where the
     same things are.
  6. A chat with nothing in front of its first answer: no label, the window's
     first words are the answer's.
  7. The reader's switches: a kind that is off is named nowhere.
  8. A dictionary window of a right-to-left language (B645): its pronunciation
     guide gets marks that hold its slashes in place, and the links' addresses,
     which have slashes too, get none: what the answer came with, a named link
     and an address written out are links there as anywhere.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen, UIManager = S.Screen, S.UIManager
local tr = require("koassistant.core.gettext")

-- (before the plugin is loaded: its dialogs keep the function they find; for part 8)
local reply, came_with
require("koassistant.request.gpt_query").query = function(_messages, _cfg, cb) cb(true, reply, nil, nil, came_with) end
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end

S.shippedSettings()
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_streaming = false })
S.open("Mock Series 3")
local book = S.ui.document.file

local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")
local ChatHistoryDialog = require("koassistant.chat.chat_history_dialog")
local BookSettings = require("koassistant.books.book_settings")

-- ── The chat ────────────────────────────────────────────────────────────────
local SOURCES = {}
for i = 1, 4 do SOURCES[i] = { title = "Lamps of the coast " .. i, url = "https://example.org/lamps/" .. i } end
local function chat(spec)
    local history = MessageHistory:new(nil, nil)
    history:addUserMessage("The book, and what is asked about it.", true)
    -- (what is attached to a question goes before it, in a message of its own)
    if spec.pictures then history:addUserMessage("What was attached.", true, spec.pictures) end
    if not spec.bare then history:addUserMessage("Who keeps the lamp?", false) end
    history:addAssistantMessage("The keeper's daughter keeps it.", "claude-haiku-5-5",
        "FIRSTTHOUGHT: a lamp needs somebody who is awake.",
        nil, { web_search = true, sources = SOURCES, queries = { "coast lamp keepers" },
            book_tools = { lookups = 3, trace = { "search_text: lamp", "read_around: page 12" } } })
    if not spec.bare then
        history:addUserMessage("And before her?", false)
        history:addAssistantMessage("Nobody the book names.", "claude-haiku-5-5")
        history:addUserMessage("And after her?", false)
        history:addAssistantMessage("Her brother, for one winter.", "claude-haiku-5-5",
            "SECONDTHOUGHT: the brother is named late.")
    end
    return Manager:new():saveConversation(history, { path = book, ui = S.ui,
        config = { provider = "anthropic", features = { _spoiler_live = true } },
        book_metadata = { title = "Its own title", author = "Its author" } })
end
local function open(id)
    S.closeAll()
    Manager:new():setLastOpenedChat(book, id)
    S.plugin:onKOAssistantContinueLastOpened()
    S.settle()
    UIManager:forceRePaint()
    return ChatHistoryDialog.current_chat_viewer
end
-- (the book's own Spoiler Protection)
local function protect(on)
    require("koassistant.storage.doc_settings").resolve(book, S.ui):saveSetting(BookSettings.KEY_SPOILER_FREE, on)
end

-- ── What the screen shows, and a finger ─────────────────────────────────────
local function boxOf(v) return v.scroll_text_w.htmlbox_widget end
local function toPage(v, n)
    for _i = 1, boxOf(v).page_count do
        if boxOf(v).page_number == n then break end
        v.scroll_text_w:scrollText(boxOf(v).page_number < n and 1 or -1)
    end
    UIManager:forceRePaint()
end
local function words(v)
    local box, out = boxOf(v), {}
    for n = 1, box.page_count do
        local pg = box.document:openPage(n)
        for _i, line in ipairs(pg:getPageText()) do
            local said = {}
            for _j, w in ipairs(line) do said[#said + 1] = w.word end
            out[#out + 1] = table.concat(said, " ")
        end
        pg:close()
    end
    return table.concat(out, " ")
end
-- Every link of the text, in its order: { text, page, x, y, w, h }, its place
-- the one on the first line it stands on
local function links(v)
    local out, box, at = {}, boxOf(v), {}
    local stood = box.page_number
    for n = 1, box.page_count do
        box.page_number = n
        for _idx, l in ipairs(S.nameLinks(box)) do
            local first = at[l.number]
            if first then
                first.text = first.text .. " " .. l.text
            else
                l.page, at[l.number], out[#out + 1] = n, l, l
            end
        end
    end
    box.page_number = stood
    -- (S.nameLinks leaves out the mark a word ends with)
    for _idx, l in ipairs(out) do
        if l.text:find("(", 1, true) and not l.text:find(")", 1, true) then l.text = l.text .. ")" end
    end
    return out
end
local function said(list)
    local out = {}
    for i, l in ipairs(list) do out[i] = l.text end
    return table.concat(out, " | ")
end
local function finger(x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = require("ui/time").now(),
        pos = Geom:new{ x = math.floor(x), y = math.floor(y), w = 0, h = 0 } }))
    S.settle(1)
    UIManager:forceRePaint()
end
local function on(v, l, dy)
    if boxOf(v).page_number ~= l.page then toPage(v, l.page) end
    finger(l.x + l.w / 2, l.y + l.h / 2 + (dy or 0))
end

-- ── 1. The line under an answer ─────────────────────────────────────────────
protect(false)
local id = chat({})
if not S.check(id, "the chat is saved") then S.finish() end
local v = open(id)
if not S.check(v and v.render_markdown, "and opens from the history, in Markdown") then S.finish() end
local all = links(v)
S.check(said(all) == "Reasoning | Sources (4) | Text search (3) | Reasoning",
    "what came with the first answer, then with the third (" .. said(all) .. ")")
local text = words(v)
local function at(part) return text:find(part, 1, true) or 0 end
S.note("the chat reads: " .. text)
S.check(at("daughter keeps") > 0 and at("Reasoning · Sources") > at("daughter keeps")
    and at("Reasoning · Sources") < at("And before her"), "under the answer it came with, before the next question")
S.check(select(2, text:gsub("Reasoning", "")) == 2, "the second answer came with nothing, and has no line")
S.check(not text:find("was used", 1, true) and not text:find("koashow", 1, true),
    "no line above an answer, no address on the page")
toPage(v, all[1].page)
for i = 1, 3 do
    local dots, where, darkest = S.dottedLine(all[i])
    local pitch = Screen:scaleBySize(3) + Screen:scaleBySize(2)
    S.check(dots >= 0.6 * all[i].w / pitch and darkest < 60,
        string.format("%s stands over the dotted line (%d dots of %.0f, at %.2f of its height, darkest %d)",
            all[i].text, dots, all[i].w / pitch, where, darkest))
end
S.shot("line")

-- ── 2. A tap opens that answer's own ────────────────────────────────────────
-- What the window on top says, once it is another than the chat's
local function opened(what)
    local top = S.top()
    if top == v or type(top) ~= "table" or type(top.text) ~= "string" then
        S.check(false, what .. ": no window")
        return "", ""
    end
    local title, shown = top.title or "", top.text
    UIManager:close(top)
    S.settle(1)
    UIManager:forceRePaint()
    return title, shown
end
on(v, all[1])
local title, shown = opened("a tap on Reasoning")
S.check(shown:find("FIRSTTHOUGHT", 1, true) and not shown:find("SECONDTHOUGHT", 1, true)
    and not shown:find("Response #", 1, true), "a tap on Reasoning opens this answer's thinking alone (" .. title .. ")")
on(v, all[2])
title, shown = opened("a tap on Sources")
S.check(title == tr("Sources") and shown:find("coast lamp keepers", 1, true) and shown:find("lamps/4", 1, true)
    and not shown:find("read_around", 1, true), "a tap on Sources opens its searches and its four pages")
on(v, all[3])
title, shown = opened("a tap on Text search")
S.check(title == tr("Text Search") and shown:find("read_around: page 12", 1, true) and not shown:find("example.org", 1, true),
    "a tap on Text search opens what was looked up in the text")
on(v, all[4])
title, shown = opened("the last answer's")
S.check(shown:find("SECONDTHOUGHT", 1, true) and not shown:find("FIRSTTHOUGHT", 1, true),
    "the last answer's link opens the last answer's thinking")
-- just beside it, and further off
local l = all[2]
local reach = Screen:scaleByDPI(10)
on(v, l, l.h / 2 + reach - 2)
title = opened("just under Sources")
S.check(title == tr("Sources"), string.format("a tap %d pixels under it is still its own (it is %d high)", reach - 2, l.h))
on(v, l, l.h / 2 + reach + 4)
S.check(S.top() == v, "one further off is the page's")
toPage(v, all[1].page)
require("koassistant.ui.window_buttons").showMore(v)
S.settle(1)
S.note("More…: " .. table.concat(S.texts(), " | "))
S.shot("more")
S.tap({ tr("Show Reasoning") })
S.settle(1)
title, shown = opened("More…")
S.check(shown:find("FIRSTTHOUGHT", 1, true) and shown:find("SECONDTHOUGHT", 1, true) and shown:find("Response #1", 1, true),
    "Show Reasoning under More… still has every answer's (" .. title .. ")")

-- ── 3. A protected book ─────────────────────────────────────────────────────
protect(true)
v = open(id)
all = links(v)
S.check(said(all):find("^Reasoning %(may contain spoilers%) | Sources %(4%)"),
    "a protected book: the link to the thinking says so (" .. said(all) .. ")")
S.shot("protected")
protect(false)

-- ── 4. A picture of the chat ────────────────────────────────────────────────
do
    local PictureMenu = require("koassistant.ui.picture_menu")
    -- (one this session took: its bytes are in memory)
    local record = require("koassistant.request.pictures").add{ data = "no picture's bytes", mime = "image/png",
        w = 40, h = 30, kind = "area", page = 12, book = book }
    local viewed
    local view = PictureMenu.view
    PictureMenu.view = function(records) viewed = records end
    v = open(chat({ pictures = { record } }))
    all = links(v)
    S.check(all[1] and all[1].text == PictureMenu.label(record), "the line that names a picture is a link ("
        .. tostring(all[1] and all[1].text) .. ")")
    if all[1] then
        toPage(v, all[1].page)
        S.check(S.dottedLine(all[1]) > 5, "with the dotted line")
        on(v, all[1])
    end
    S.check(viewed and #viewed == 1 and viewed[1].id == record.id, "a tap opens that picture")
    PictureMenu.view = view
end

-- ── 5. Where nothing can be tapped ──────────────────────────────────────────
G_reader_settings:makeFalse("tap_to_follow_links")
v = open(id)
S.check(#links(v) == 0 and words(v):gsub(" %]", "]"):find("[Reasoning · Sources (4) · Text search (3): under More…]", 1, true),
    "KOReader's links switched off: words, and where they are")
G_reader_settings:delSetting("tap_to_follow_links")
W.features({ render_markdown = false })
v = open(id)
local plain = v and v.scroll_text_w.text_widget and v.scroll_text_w.text_widget.text or ""
S.check(plain:find("[Reasoning · Sources (4) · Text search (3): under More…]", 1, true) and not plain:find("koashow", 1, true),
    "Plain Text: the same words")
S.shot("plain")
W.features({ render_markdown = true })

-- ── 6. Nothing in front of the first answer ─────────────────────────────────
v = open(chat({ bare = true }))
text = words(v)
S.check(text:find("^The keeper") and not text:find("KOAssistant:", 1, true),
    "a chat that starts with its answer has no label over it (" .. text:sub(1, 40) .. ")")
S.check(boxOf(v).page_number == 1 and #links(v) == 3, "and its line under it, on the window's page")
S.shot("bare")

-- ── 7. The reader's switches ────────────────────────────────────────────────
W.features({ show_reasoning_indicator = false, show_book_tools_indicator = false })
v = open(id)
S.check(said(links(v)) == "Sources (4)", "a kind that is switched off is named nowhere (" .. said(links(v)) .. ")")
W.features({ show_web_search_indicator = false })
v = open(id)
S.check(#links(v) == 0 and words(v):find("daughter keeps", 1, true), "all three off: the answers alone")

-- ── 8. A dictionary window of a right-to-left language ──────────────────────
W.features({ show_reasoning_indicator = true, show_web_search_indicator = true, show_book_tools_indicator = true })
do
    local LRM = "\u{200E}"
    reply = "**lamp** /læmp/ — _اسم_\n\nمصباح، أداة تعطي الضوء.\n\nانظر [ويكاموس](https://en.wiktionary.org/wiki/lamp) "
        .. "أو https://ar.wikipedia.org/wiki/lamp للمزيد."
    came_with = { web_search = true, sources = SOURCES, queries = { "lamp etymology" } }
    -- a word of the page, and Deep Analysis on it (it searches the web where that is on)
    local function dictionary(language)
        S.closeAll()
        S.ui.highlight:clear()
        W.features({ dictionary_language = language, enable_web_search = true, minimal_popup_actions = {} })
        W.prose(4)
        W.select(14, 1)
        S.plugin:runOnSelection(S.plugin.action_service:getAction("highlight", "dictionary_deep"), S.ui.highlight)
        S.settle(1)
        UIManager:forceRePaint()
        return S.top()
    end
    -- Every link's address as the page engine has it, KOReader's own of a web page too
    local function addresses(w)
        local out = {}
        local box = boxOf(w)
        for n = 1, box.page_count do
            local pg = box.document:openPage(n)
            for _idx, one in ipairs(pg:getPageLinks()) do out[#out + 1] = one.uri end
            pg:close()
        end
        return out
    end
    local asked
    S.ui.link.onGoToExternalLink = function(_self, uri) asked = uri return true end
    for _idx, language in ipairs({ "English", "Arabic" }) do
        v = dictionary(language)
        if not S.check(type(v) == "table" and v.dictionary_view and v.render_markdown,
            language .. ": the answer stands in a dictionary window") then break end
        local uris = table.concat(addresses(v), " ")
        S.note(language .. ": " .. uris)
        S.check(uris:find("https://en.wiktionary.org/wiki/lamp", 1, true) and uris:find("https://ar.wikipedia.org/wiki/lamp", 1, true),
            language .. ": the named link and the address written out are links")
        S.check(not uris:find(LRM, 1, true), language .. ": no mark in an address")
        S.check(words(v):find("/læmp/", 1, true), language .. ": the pronunciation stands in one piece")
        S.shot("dictionary_" .. language:lower())
        all = links(v)
        S.check(said(all) == "Sources (4)", language .. ": under it what it came with (" .. said(all) .. ")")
        if all[1] then
            asked = nil
            on(v, all[1])
            title = opened(language .. ": a tap on Sources")
            S.check(title == tr("Sources") and asked == nil, language .. ": a tap opens its sources ("
                .. tostring(title) .. ", " .. tostring(asked) .. ")")
        end
    end
end

S.finish()
