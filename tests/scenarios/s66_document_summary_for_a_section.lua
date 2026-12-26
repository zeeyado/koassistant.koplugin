--[[
The whole text's summary, picked for a section the reader has read (B594).

A run on a section can take the document's summary in place of the section's text ("Use document
summary"). That summary tells of the whole text, the parts ahead too, and the question of spoiler
protection looked at the section alone: a section that was read asked nothing. Shown here on an
EPUB of five sections, with the request read at the last step before the wire:

  1. Under spoiler protection the run asks first, in words that name the summary; Cancel brings
     the popup back, Continue sends the summary.
  2. With the text on Ask it is one question: what goes (a summary) and what it covers.
  3. What asks nothing: a section's own summary, a reader on the last page, protection off.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic },
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false })

-- The network counts as there, and a request ends at the last step before the wire
local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local sent, waiting = {}, nil
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages, cfg, callback)
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    sent[#sent + 1] = table.concat(text, "\n")
    waiting = callback
    if type(cfg._register_cancel) == "function" then
        cfg._register_cancel(function() callback(false, nil, "Request cancelled by user.") end)
    end
end
local function over()
    if waiting then waiting(false, nil, "stopped") end
    waiting = nil
    S.settle()
end

local html, places = {}, {}
for i, name in ipairs({ "Setting", "People", "Tools", "Results", "Closing" }) do
    places[i] = { i .. " " .. name, "h" .. i, 1 }
    html[#html + 1] = string.format('<h3 id="h%d">%d %s</h3>', i, i, name)
    for n = 1, 30 do html[#html + 1] = string.format("<p>%s line %d: the keeper wrote the toll down.</p>", name, n) end
end
local book = S.makeEpub(S.BOOKS .. "/Report", "toll_report", "Toll Report", { table.concat(html, "\n") }, places)
S.open(book)
W.features({ enable_book_text_extraction = true, spoiler_free_chat = true })
S.ui.toc:fillToc()

local WHOLE, PEOPLE = "SUMMARY OF THE WHOLE REPORT", "SUMMARY OF THE PEOPLE"
ActionCache.setSummaryCache(book, WHOLE, 1.0, { model = "test", used_book_text = true })

local function pageOf(title)
    for _i, entry in ipairs(S.ui.toc.toc) do if entry.title == title then return entry.page end end
end
local function goTo(page)
    S.closeAll()
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
end
local function row(pattern)
    for _i, t in ipairs(S.texts()) do if t:find(pattern) then return t end end
end
local function nameBox()
    for i = #S.UIManager._window_stack, 1, -1 do
        local w = S.UIManager._window_stack[i].widget
        if w.getInputText then return w end
    end
end
-- the words of the window on top, a question's among them
local function says()
    local out, seen = {}, {}
    local function walk(w, depth)
        if type(w) ~= "table" or seen[w] or depth > 30 then return end
        seen[w] = true
        if type(w.text) == "string" then out[#out + 1] = w.text end
        for i = 1, #w do walk(w[i], depth + 1) end
    end
    walk(S.top(), 0)
    return table.concat(out, " | ")
end
-- the list of sections: a tap on its row
local function pick(title)
    local function find(w, depth)
        if type(w) ~= "table" or depth > 6 then return nil end
        if w.item_table and w.onMenuSelect then return w end
        for i = 1, #w do
            local m = find(w[i], depth + 1)
            if m then return m end
        end
    end
    local menu = assert(find(S.top(), 0), "no list of sections")
    for _i, section in ipairs(menu.item_table) do
        if section.text == title then
            menu:onMenuSelect(section)
            S.settle()
            return
        end
    end
    error("no section " .. title)
end
-- the popup of an action, a section picked in it
local function popup(id, title)
    S.closeAll()
    S.plugin:executeBookLevelAction(id)
    S.settle()
    if row("^New ") then S.tap({ "^New " }) end
    S.tap("Pick section…")
    pick(title)
    S.tap("Confirm", nameBox())
    if row("^Replace$") then S.tap("Replace") end
    sent = {}
end
local function run()
    S.tap("Run")
    S.settle(3)
end

-- ── 1. Asked first ──────────────────────────────────────────────────────────
local QUESTION = "The document summary covers the whole text, including parts you haven't read yet."
goTo(pageOf("4 Results"))
popup("counterarguments", "2 People")
S.tap({ "^Use document summary" })
S.shot("popup")
run()
S.note("Run with the document's summary: " .. #sent .. " requests; the window on top says: " .. says():sub(1, 200))
S.check(#sent == 0 and says():find(QUESTION, 1, true) ~= nil, "the whole summary, for a section that was read, is asked about first")
S.shot("question")
if #sent == 0 then
    S.tap("Cancel")
    S.check(row("^Run$") ~= nil and row("^Use document summary") ~= nil, "Cancel brings the popup back")
    S.tap("Run")
    S.tap("Continue")
    S.settle(3)
end
S.check(#sent == 1 and sent[1]:find(WHOLE, 1, true) ~= nil and not sent[1]:find("the keeper wrote", 1, true),
    "Continue sends that summary, and none of the text: " .. #sent .. " requests")
over()

-- ── 2. The text on Ask: one question ────────────────────────────────────────
W.features({ enable_book_text_extraction = false })
popup("counterarguments", "2 People")
S.tap({ "^Use document summary" })
run()
S.note("with the text on Ask: " .. says():sub(1, 500))
S.check(#sent == 0 and says():find("a summary built from this book's text", 1, true) ~= nil,
    "the text on Ask: the question names a summary, not the section's text")
S.check(says():find(QUESTION, 1, true) ~= nil, "and says what it covers")
S.shot("question_ask")
S.tap("Allow once")
S.settle(3)
S.check(#sent == 1 and sent[1]:find(WHOLE, 1, true) ~= nil, "Allow once sends it, with no second question: " .. #sent .. " requests; " .. says():sub(1, 80))
over()
S.closeAll()
W.features({ enable_book_text_extraction = true })

-- ── 3. What asks nothing ────────────────────────────────────────────────────
popup("counterarguments", "2 People")
S.tap({ "^Generate section summary" })
run()
S.check(#sent == 1 and sent[1]:find("People line 30", 1, true) ~= nil and not sent[1]:find("Tools line", 1, true),
    "a section's own summary is made from that section, without a question")
waiting(true, PEOPLE, nil, nil, {})
S.settle(4)
S.check(#sent == 2 and sent[2]:find(PEOPLE, 1, true) ~= nil and not sent[2]:find(WHOLE, 1, true), "and goes in place of the whole one")
over()
goTo(S.ui.document.info.number_of_pages)
popup("counterarguments", "3 Tools")
S.tap({ "^Use document summary" })
run()
S.check(#sent == 1 and sent[1]:find(WHOLE, 1, true) ~= nil, "on the last page nothing is ahead: " .. says():sub(1, 80))
over()
W.features({ spoiler_free_chat = false })
goTo(pageOf("4 Results"))
popup("counterarguments", "3 Tools")
S.tap({ "^Use document summary" })
run()
S.check(#sent == 1 and sent[1]:find(WHOLE, 1, true) ~= nil, "nor is it asked with spoiler protection off: " .. says():sub(1, 80))
over()
S.finish()
