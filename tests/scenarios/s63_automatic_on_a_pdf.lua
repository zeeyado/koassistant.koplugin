--[[
Automatic X-Ray on a PDF (B956, its sixth step).

Automatic X-Ray builds a book's checkpoints by itself as the reader reads, always one ahead of them.
Until then it did nothing for a PDF or a DjVu. The books here are invented, and every page says its
number, so what a step read is told from its request.

  1. Picked in the form: one question that says how many requests are needed now; the checkpoints up
     to the reader's place and one ahead are built behind the page.
  2. Read on, in pages and in the continuous view: passed, the checkpoint that waited comes in, and
     the next one is asked for by itself, with the pages after it.
  3. A look ahead: nothing is built for it. Five page turns there are reading, and then it is.
  4. Turned off for the book nothing more is asked for; turned on again it asks, and goes on.
  5. A stretch of pages without text is passed over: nothing is sent for it, and the next checkpoint
     reads on from where the last one ended.
  6. Where nothing after the reader can be read any more: the notice says why, once, and it pauses.
     A scan does the same at its start. No page turn asks again, and the X-Ray's popup says why.
  7. On for all books: a PDF without an X-Ray is left alone, one that has an X-Ray goes on with it
     (here a research paper's, which is updated the older way).
  8. Turned on while the book was closed: it asks before the first request, and Cancel turns it off.

The rules one by one: tests/unit/test_xray_auto.lua, test_xray_build_rows.lua; the same as a reader
does it by hand on a PDF: s54; what is said where no X-Ray comes: s56.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local XrayAuto = require("koassistant.xray.xray_auto")
local XrayParser = require("koassistant.xray.xray_parser")
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_web_search = false,
    enable_emoji_icons = false, enable_emoji_panel_icons = false, enable_data_access_indicators = false,
    _emoji_font_offered = true })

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

-- ── The books ───────────────────────────────────────────────────────────────
local PAGES = 60
local function pagesOf(words, empty)
    local pages = {}
    for n = 1, PAGES do
        pages[n] = { "This is page " .. n .. " of " .. words .. ". Sheet " .. PagedBooks.inLetters(n) .. ".", "The keeper wrote the toll down before the boat",
            "was made fast, and nobody on the quay asked", "what it was for. Entry " .. n * 7 .. ".",
            { tostring(n), y = 30, x = 205 } }
        if empty and empty(n) then pages[n] = {} end
    end
    return pages
end
local CHAPTERS = { { "The Ferry", 1 }, { "The Quay", 13 }, { "The Flood", 25 }, { "The Ledger", 37 }, { "The Toll", 49 } }
local function pdf(name, title, words, empty)
    return PagedBooks.pdf(S.BOOKS .. "/" .. name .. ".pdf", { title = title, pages = pagesOf(words, empty), toc = CHAPTERS })
end
local ferry = pdf("ferry_ledger", "The Ferry Ledger", "the ledger")
local plates = pdf("plates_ledger", "The Ledger with Plates", "the ledger", function(n) return n > 24 and n < 37 or n > 48 end)
local paper = pdf("toll_paper", "On Tolls", "the paper")
local scan = pdf("scanned_ledger", "The Scanned Ledger", "the ledger", function() return true end)
local shelf = pdf("shelf_ledger", "The Ledger on the Shelf", "the ledger")

-- The pages a request read: "13-24", or every one of them when they are no run
local function pagesIn(text)
    local got = {}
    for n in tostring(text):gmatch("This is page (%d+) of") do got[#got + 1] = tonumber(n) end
    if #got == 0 then return "none" end
    for i = 2, #got do
        if got[i] ~= got[i - 1] + 1 then return table.concat(got, " ") end
    end
    return got[1] .. "-" .. got[#got]
end
local function read()
    local out = {}
    for i, text in ipairs(sent) do out[i] = pagesIn(text) end
    return table.concat(out, ", ")
end

-- ── What a model answers ────────────────────────────────────────────────────
local BY_ENTRY = "Every listed entry has a number in square brackets: its id."
local function answerTo(text)
    local last = tonumber((pagesIn(text)):match("(%d+)$")) or 0
    if text:find(BY_ENTRY, 1, true) then
        local id = text:match("the numbers go on from (%d+)")
        return string.format('{"current_state":{"summary":"The road is flooded at page %d."},"new":{"characters":[{"id":%s,'
            .. '"name":"Keeper %d","identity":"Keeper %d, who has the ledger of page %d.","role":"Keeper","description":'
            .. '"Writes the tolls down.","ties":[]}]}}', last, id, last, last, last)
    elseif text:find("of the paper.", 1, true) then
        return string.format('{"type":"academic","key_concepts":[{"name":"Toll %d","description":"What a boat pays."}],'
            .. '"methodology":[],"findings":[{"name":"Finding %d","description":"Told at page %d."}],"key_figures":[],'
            .. '"terminology":[],"argument_development":[],"current_position":{"summary":"The tolls are counted."}}', last, last, last)
    end
    return string.format('{"type":"fiction","characters":[{"name":"Keeper %d","identity":"Keeper %d, who has the ledger of page '
        .. '%d.","role":"Keeper","description":"Writes the tolls down."}],"locations":[],"themes":[],"lexicon":[],"timeline":'
        .. '[{"event":"The flood","chapter":"The Ferry","significance":"It starts."}],"current_state":{"summary":"The road '
        .. 'is flooded."}}', last, last, last)
end
-- the request on its way is answered
local function answer()
    local done, text = waiting, sent[#sent]
    waiting = nil
    done(true, answerTo(text), nil, nil, {})
    S.settle(4)
end

-- ── The reader ──────────────────────────────────────────────────────────────
local function open(file)
    S.open(file)
    W.features({ enable_book_text_extraction = true })
    local ds = S.plugin:_openBookDS()
    ds:saveSetting(BookSettings.KEY_XRAY_SPACING, 0.20)
    ds:flush()
    -- whole pages, one at a time (KOReader opens a PDF in its continuous view, at the text's width)
    S.ui:handleEvent(Event:new("SetScrollMode", false))
    S.ui:handleEvent(Event:new("SetZoomMode", "page"))
    S.settle()
    S.closeAll()
    sent, waiting = {}, nil
end
local function page() return S.ui:getCurrentPage() end
-- a tap on the page's right side, n times; or up to a page
local function turn(n)
    for _i = 1, n or 1 do
        S.ui.paging:onGotoViewRel(1)
        S.settle()
    end
end
local function readTo(goal)
    for _i = 1, 200 do
        if page() >= goal then return end
        turn()
    end
end
-- a tap in the contents, or a page number typed
local function jump(to)
    S.ui:handleEvent(Event:new("GotoPage", to))
    S.settle()
end
local function row(pattern)
    for _i, t in ipairs(S.texts()) do if type(t) == "string" and t:find(pattern) then return t end end
end
local function title() return (tostring(S.top() and (S.top().title or S.top().text)):gsub("\n", " / ")) end
local function says(part) return title():find(part, 1, true) ~= nil end
local function popup()
    S.closeAll()
    -- (the popup itself: a tap on X-Ray opens the X-Ray once there is one)
    S.plugin:executeBookLevelAction("xray", nil, nil, true)
    S.settle()
end
local function lastPage(share) return math.floor((tonumber(share) or 0) * PAGES + 0.031) end
local function live() return ActionCache.get(S.ui.document.file, "xray") or {} end
local function reach() return lastPage(live().progress_decimal) end
local function built()
    local out = {}
    for _i, r in ipairs(ActionCache.getXrayLadder(S.ui.document.file)) do
        out[#out + 1] = r.intro and 0 or lastPage(r.progress_decimal)
    end
    table.sort(out)
    return table.concat(out, " ")
end
local function people()
    local out = {}
    for _i, c in ipairs((XrayParser.parse(live().result or "") or {}).characters or {}) do out[#out + 1] = c.name end
    return table.concat(out, ", ")
end
-- nothing but the page is on the screen
local function onThePage() return S.top() == S.ui end
local function quiet() return waiting == nil and XrayAuto.ladderBuild() == nil and onThePage() end

-- ── 1. Picked in the form ───────────────────────────────────────────────────
open(ferry)
readTo(8)
popup()
S.tap("Create X-Ray…")
S.shot("form")
S.tap("Create") -- (as I read is what a long book under spoiler protection starts with)
S.check(says("Automatic X-Ray on: background requests build checkpoints up to your position, plus one ahead.")
    and says("Requests needed now: 2.") and says("Start now?"), "the one question: " .. title())
S.shot("question")
S.tap("Start")
S.settle(3)
S.closeAll()
S.check(read() == "1-8", "the first request, up to the reader's page: " .. read())
answer()
S.check(read() == "1-8, 9-24" and sent[2]:find(BY_ENTRY, 1, true) ~= nil, "the second brings it one checkpoint ahead: " .. read())
answer()
S.check(#sent == 2 and quiet() and reach() == 8 and built() == "8 24",
    "and there it stops: the X-Ray reaches page " .. reach() .. ", built to pages " .. built())

-- ── 2. Read on ──────────────────────────────────────────────────────────────
readTo(23)
S.check(#sent == 2 and reach() == 8 and quiet(), "on page " .. page() .. " nothing more is asked for")
readTo(24)
S.check(reach() == 24 and people() == "Keeper 8, Keeper 24", "at its last page the checkpoint comes in: " .. people())
turn()
S.check(#sent == 3 and pagesIn(sent[3]) == "25-36" and onThePage(), "on page " .. page() .. " the next one is asked for, behind the page: "
    .. pagesIn(sent[3]))
turn(2)
S.check(#sent == 3, "once, while the reader turns on to page " .. page())
answer()
S.check(quiet() and reach() == 24 and built() == "8 24 36", "it waits ahead: built to pages " .. built())
S.ui:handleEvent(Event:new("SetScrollMode", true))
S.settle()
S.check(S.ui.view.page_scroll == true, "in the continuous view")
readTo(36)
S.check(reach() == 36 and #sent == 3, "it comes in there too: up to page " .. reach() .. ", on page " .. page())
readTo(37)
S.check(#sent == 4 and pagesIn(sent[4]) == "37-48" and onThePage(), "and the one after it is asked for: " .. pagesIn(sent[4]))
answer()
S.check(quiet() and built() == "8 24 36 48", "built to pages " .. built())
S.ui:handleEvent(Event:new("SetScrollMode", false))
S.settle()

-- ── 3. A look ahead ─────────────────────────────────────────────────────────
local function clean()
    for _i, key in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do ActionCache.clear(S.ui.document.file, key) end
    ActionCache.clearXrayLadder(S.ui.document.file)
    XrayAuto.recordLadderStop(nil)
    S.plugin:_refreshXrayAutoState()
    sent, waiting = {}, nil
end
-- an X-Ray of the open book up to a page, as a build by hand leaves it
local function keep(upto)
    local text = answerTo("This is page " .. upto .. " of the ledger.")
    for _i, key in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do
        ActionCache.set(S.ui.document.file, key, text, upto / PAGES,
            { model = "none", used_book_text = true, progress_page = upto })
    end
    S.plugin:_refreshXrayAutoState()
end
S.close()
open(ferry)
clean()
jump(8)
XrayAuto.readsHere(ferry)
keep(12)
jump(40)
turn(4)
S.check(#sent == 0 and quiet(), "a jump to page 40 and four page turns: nothing is built for it")
jump(9)
turn(2)
S.check(#sent == 0 and quiet() and page() == 11, "back on page " .. page() .. ", before the X-Ray's end: nothing")
jump(20)
turn(4)
S.check(#sent == 0, "a jump to page 20, four page turns: not yet")
turn()
S.check(#sent == 1 and pagesIn(sent[1]):find("^13%-") ~= nil, "the fifth in a row is reading: pages " .. read())
while waiting do answer() end
S.check(quiet() and tonumber(built():match("(%d+)$")) > page(), "built to one ahead of page " .. page() .. ": pages " .. built() .. ", asked for "
    .. read())

-- ── 4. Off, and on again ────────────────────────────────────────────────────
local function automatic(pick)
    popup()
    S.tap("X-Ray Settings…")
    S.tap({ "^Automatic X%-Ray: " })
    S.shot("picker_" .. pick:match("^%a+"):lower())
    S.tap({ pick .. "$" })
end
automatic("Off: never automatic")
S.closeAll()
sent = {}
readTo(52)
S.check(#sent == 0 and quiet(), "turned off for the book: nothing is asked for up to page " .. page())
automatic("On: fully automatic")
S.check(says("Automatic X-Ray on:") and says("Requests needed now:") and row("^Cancel %(leave Automatic X%-Ray off%)$") ~= nil,
    "turned on again, it asks: " .. title())
S.tap("Start")
S.settle(3)
S.closeAll()
while waiting do answer() end
S.check(#sent > 0 and quiet() and built():match("(%d+)$") == "60", "and goes on, to the book's end: " .. read())
S.close()

-- ── 5. A stretch without text ───────────────────────────────────────────────
open(plates)
readTo(12)
keep(12)
S.plugin:_openBookDS():saveSetting(BookSettings.KEY_XRAY_AUTO, "on")
S.plugin:_refreshXrayAutoState()
W.features({ xray_auto_notify = true })
turn()
S.check(read() == "13-24", "the X-Ray that ends at page 12 goes on: " .. read())
answer()
readTo(24)
local said = {}
do -- what is told on the way
    local show = UIManager.show
    UIManager.show = function(self, w, ...)
        if type(w) == "table" and type(w.text) == "string" then said[#said + 1] = w.text end
        return show(self, w, ...)
    end
    turn()
    UIManager.show = show
end
S.check(#sent == 2 and pagesIn(sent[2]) == "37-48", "pages 25 to 36 hold no text: the next request reads " .. pagesIn(sent[2]))
S.note("said: " .. table.concat(said, " | "))
S.check(table.concat(said, " | "):find("No readable text in this part (to 60%). Reading on…", 1, true) ~= nil,
    "one line says so where the reader wants to be told")
answer()
S.check(quiet() and built() == "24 48", "the checkpoint after it is at page 48: " .. built())

-- ── 6. Nothing left to read ─────────────────────────────────────────────────
readTo(48)
S.check(reach() == 48, "read up to there, it comes in")
sent = {}
turn()
S.check(#sent == 0 and says("The X-Ray was not updated.") and says("No readable text was found in these pages."),
    "the rest holds no text: nothing is sent, and it says so: " .. title())
S.shot("nothing_left")
S.closeAll()
turn(3)
S.check(#sent == 0 and quiet(), "once: page " .. page() .. " asks nothing more")
popup()
S.check(row("^Resume automatic building %(paused: no readable text%)…$") ~= nil, "the popup says why it pauses: "
    .. tostring(row("^Resume")))
S.shot("paused")
S.close()
open(scan)
readTo(14)
popup()
S.tap("Create X-Ray…")
S.tap("Create")
S.tap("Start")
S.settle(6)
S.check(#sent == 0 and XrayAuto.ladderBuild() == nil and says("No readable text was found in these pages."),
    "a scan: nothing is sent, and it says why: " .. title())
S.shot("scan")
S.closeAll()
turn(4)
S.check(#sent == 0 and quiet(), "and nothing more is said as the reader turns on")
S.close()

-- ── 7. On for all books ─────────────────────────────────────────────────────
XrayAuto.clearScheduled() -- (the quarter of an hour that nothing builds after a stop has passed)
open(shelf)
W.features({ xray_auto_update = true, xray_auto_notify = false })
S.plugin:_refreshXrayAutoState()
readTo(14)
S.check(#sent == 0 and quiet(), "on for all books: a PDF without an X-Ray is left alone")
S.close()
open(paper)
readTo(12)
do
    local text = answerTo("This is page 12 of the paper.")
    for _i, key in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do
        ActionCache.set(paper, key, text, 12 / PAGES, { model = "none", used_book_text = true, progress_page = 12 })
    end
end
S.plugin:_refreshXrayAutoState()
turn()
S.check(#sent == 1 and pagesIn(sent[1]) == "13-24" and sent[1]:find(BY_ENTRY, 1, true) == nil and onThePage(),
    "one that has an X-Ray goes on with it, a research paper's the older way: " .. read())
answer()
readTo(24)
S.check(quiet() and reach() == 24 and tostring(live().result):find("Toll 12", 1, true) ~= nil
    and tostring(live().result):find("Toll 24", 1, true) ~= nil, "and holds what both brought: up to page " .. reach())
W.features({ xray_auto_update = false })
S.close()

-- ── 8. Turned on while the book was closed ──────────────────────────────────
do
    local ds = require("koassistant.storage.doc_settings").resolve(shelf)
    ds:saveSetting(BookSettings.KEY_XRAY_AUTO, "on")
    ds:flush()
end
open(shelf)
turn()
S.check(#sent == 0 and says("Automatic X-Ray is on for this book, but the X-Ray has not been built yet."),
    "before the first request it asks: " .. title())
S.shot("first_build")
S.tap({ "^Cancel %(turn Automatic X%-Ray off%)$" })
turn(3)
S.check(#sent == 0 and quiet() and S.plugin:_openBookDS():readSetting(BookSettings.KEY_XRAY_AUTO) == "off",
    "Cancel turns it off for the book, and nothing asks again")
S.close()

S.finish()
