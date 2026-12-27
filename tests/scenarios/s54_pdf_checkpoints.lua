--[[
An X-Ray in checkpoints on a PDF (B956, its fourth step).

Until then only an EPUB's X-Ray could be built in checkpoints, resumed, bounded at a section's end or
updated behind the page. The books here are invented, and every page says its number, so what a step
read is told from its request.

  1. The form: the ways to build a PDF's X-Ray and the one that is picked, as for an EPUB. (What
     Automatic X-Ray builds by itself there: s62.)
  2. The build: each step reads the pages after the ones the step before it read, none twice and none
     left out; the contents that go with it name the chapters up to there. Cancelled at its third
     step, resumed from the X-Ray's popup and from the open X-Ray's menu.
  3. A checkpoint ahead of the reader is installed as they pass it, page by page and in the
     continuous view. Nothing is asked for meanwhile.
  4. An update behind the page and one in its window: the pages since the X-Ray's last one.
  5. "To the end of a section…", in checkpoints and in one request.
  6. A PDF without a table of contents: "Up to a page…".
  7. A scan: the build stops before anything is sent, and says why.
  8. A research paper, whose X-Ray is updated the older way.

The rules one by one: tests/unit/test_xray_auto.lua, test_fixed_page.lua, test_xray_build_rows.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local BookSettings = require("koassistant.books.book_settings")
local XrayAuto = require("koassistant.xray.xray_auto")
local XrayBrowser = require("koassistant.xray.xray_browser")
local XrayParser = require("koassistant.xray.xray_parser")
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_web_search = false,
    enable_emoji_icons = false, enable_emoji_panel_icons = false })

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
local function pagesOf(words)
    local pages = {}
    for n = 1, PAGES do
        pages[n] = { "This is page " .. n .. " of " .. words .. ". Sheet " .. PagedBooks.inLetters(n) .. ".", "The keeper wrote the toll down before the boat",
            "was made fast, and nobody on the quay asked", "what it was for. Entry " .. n * 7 .. ".",
            { tostring(n), y = 30, x = 205 } }
    end
    return pages
end
local CHAPTERS = { { "The Ferry", 1 }, { "The Quay", 10 }, { "The Flood", 19 }, { "The Ledger", 28 },
    { "The Lamp", 37 }, { "The Winter", 46 }, { "The Toll", 55 } }
local ferry = PagedBooks.pdf(S.BOOKS .. "/ferry_ledger.pdf", { title = "The Ferry Ledger", pages = pagesOf("the ledger"), toc = CHAPTERS })
local plain = PagedBooks.pdf(S.BOOKS .. "/plain_ledger.pdf", { title = "The Plain Ledger", pages = pagesOf("the ledger") })
local paper = PagedBooks.pdf(S.BOOKS .. "/toll_paper.pdf", { title = "On Tolls", pages = pagesOf("the paper"), toc = CHAPTERS })
local scan = PagedBooks.pdf(S.BOOKS .. "/scanned_ledger.pdf", { title = "The Scanned Ledger", pages = (function()
    local empty = {}
    for n = 1, PAGES do empty[n] = {} end
    return empty
end)(), toc = CHAPTERS })

-- The pages a request read: "15-27", or every one of them when they are no run
local function pagesIn(text)
    local got = {}
    for n in tostring(text):gmatch("This is page (%d+) of") do got[#got + 1] = tonumber(n) end
    if #got == 0 then return "none" end
    for i = 2, #got do
        if got[i] ~= got[i - 1] + 1 then return table.concat(got, " ") end
    end
    return got[1] .. "-" .. got[#got]
end
-- The chapters its table of contents names
local function chaptersIn(text)
    local out = {}
    for _i, c in ipairs(CHAPTERS) do
        local line = tostring(text):match("\n%- (" .. c[1] .. "[^\n]*)")
        if line then out[#out + 1] = line end
    end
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
    S.closeAll()
    sent, waiting = {}, nil
end
local function goTo(page)
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
    UIManager:forceRePaint()
end
local function row(pattern)
    for _i, t in ipairs(S.texts()) do if type(t) == "string" and t:find(pattern) then return t end end
end
local function title() return tostring(S.top() and (S.top().title or S.top().text)):gsub("\n", " / ") end
local function popup()
    S.closeAll()
    S.plugin:executeBookLevelAction("xray", nil, nil, true)
    S.settle()
end
local function form()
    popup()
    S.tap("Create X-Ray…")
end
-- a row of the list of sections, which is a full page's menu
local function pickSection(name)
    local function find(w, depth)
        if type(w) ~= "table" or depth > 6 then return nil end
        if w.item_table and w.onMenuSelect then return w end
        for i = 1, #w do
            local m = find(w[i], depth + 1)
            if m then return m end
        end
    end
    local menu, rows = find(S.top(), 0), {}
    for _i, it in ipairs(menu.item_table) do
        rows[#rows + 1] = it.text .. " " .. tostring(it.mandatory)
        if it.text == name then menu:onMenuSelect(it) S.settle() return table.concat(rows, " | ") end
    end
    error("no section named " .. name .. ": " .. table.concat(rows, " | "))
end
-- which row of the form is picked, by its text
local function picked(pattern)
    for _i, b in ipairs(S.buttons()) do
        if b.checked and b.text:find(pattern) then return b.text end
    end
end
-- the plan of the build that runs, as pages: the last one inside each checkpoint's share of the
-- book, which is kept to three decimals
local function lastPage(share) return math.floor((tonumber(share) or 0) * PAGES + 0.031) end
local function plan()
    local pages = {}
    for i, share in ipairs((XrayAuto.ladderBuild() or {}).rungs or {}) do pages[i] = lastPage(share) end
    return pages
end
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
local function people(entry)
    local out = {}
    for _i, c in ipairs((XrayParser.parse(entry.result or "") or {}).characters or {}) do out[#out + 1] = c.name end
    return table.concat(out, ", ")
end
-- the pages the steps read, one after the other, against the plan
local function expected(pages, from)
    local out = {}
    for i, page in ipairs(pages) do out[i] = ((i == 1 and from or pages[i - 1] or 0) + 1) .. "-" .. page end
    return table.concat(out, ", ")
end

-- ── 1. The form ─────────────────────────────────────────────────────────────
open(ferry)
goTo(8)
W.features({ xray_auto_update = true })
popup()
S.note("the X-Ray's popup: " .. table.concat(S.texts(), " | "))
S.check(not row("[Aa]utomatic"), "Automatic X-Ray on for all books: a PDF without an X-Ray is left alone")
S.shot("popup")
S.tap("Create X-Ray…")
S.note("the form: " .. table.concat(S.texts(), " | "))
S.check(row("^In checkpoints, now %(%d+ steps%)$") ~= nil, "a PDF's X-Ray can be built in checkpoints: "
    .. tostring(row("^In checkpoints, now")))
S.check(picked("^In checkpoints, as I read %(already on; start now%)$") ~= nil and picked("^The whole book") ~= nil,
    "as I read is what is picked for a long one under spoiler protection, as for an EPUB")
S.check(row("^To the end of a section…$") ~= nil and row("^In one request, in background$") ~= nil,
    "up to a section's end and one request behind the page are there too")
S.check(row("^Spacing: every 20%%") ~= nil, "with the spacing of the checkpoints: " .. tostring(row("^Spacing")))
S.shot("form")
W.features({ xray_auto_update = false }) -- (from here on everything is started by hand)
S.plugin:_refreshXrayAutoState()
form()
S.tap({ "^In checkpoints, now" })

-- ── 2. The build ────────────────────────────────────────────────────────────
local steps_said = tonumber(row("^In checkpoints, now"):match("(%d+) steps"))
S.tap("Create")
S.check(title():find("^Build X%-Ray checkpoints%?") ~= nil and title():find("Covers the whole book from the beginning.", 1, true) ~= nil,
    "the confirm: " .. title())
S.shot("confirm")
S.tap("Build")
S.settle(3)
local pages = plan()
S.note("the checkpoints reach pages " .. table.concat(pages, ", "))
S.check(#pages == steps_said and pages[1] == 8 and pages[#pages] == PAGES,
    "the first checkpoint is at the reader's page, the last at the end")
S.closeAll()
local read = {}
for step = 1, 2 do
    S.check(#sent == step and waiting ~= nil, "step " .. step .. ": one request")
    read[step] = pagesIn(sent[step])
    -- the reader reads on, or back, while it is on its way
    goTo(step == 1 and 5 or 8)
    answer()
end
S.check(table.concat(read, ", ") == expected({ pages[1], pages[2] }), "each step reads the pages since the one before it: "
    .. table.concat(read, ", "))
S.check(sent[1]:find(BY_ENTRY, 1, true) == nil and sent[2]:find(BY_ENTRY, 1, true) ~= nil,
    "the first makes the X-Ray, the second updates it entry by entry")
S.check(chaptersIn(sent[1]) == "The Ferry (the text ends inside it)", "the contents that go with the first: " .. chaptersIn(sent[1]))
S.check(reach() == 8 and people(live()) == "Keeper 8", "the reader has the first checkpoint: up to page " .. reach())

-- cancelled at the third step
S.check(#sent == 3, "the third step's request is on its way")
popup()
S.note("the popup meanwhile: " .. table.concat(S.texts(), " | "))
S.shot("building")
S.tap({ "^Building checkpoints: 3 of " .. #pages .. ", to %d+%%… %(tap to cancel%)$" })
S.settle(4)
S.check(XrayAuto.ladderBuild() == nil and built() == pages[1] .. " " .. pages[2],
    "cancelled, what is built stays: up to pages " .. built())
popup()
local resume = row("^Resume building checkpoints")
S.check(resume == string.format("Resume building checkpoints (from %d%%, stopped: cancelled)…", math.floor(pages[2] / PAGES * 100 + 0.5))
    or resume == string.format("Resume building checkpoints (from %d%%)…", math.floor(pages[2] / PAGES * 100 + 0.5)),
    "the popup offers to go on: " .. tostring(resume))
S.check(row("paused") == nil, "and says nothing of a pause, with Automatic X-Ray off")
S.shot("resume")
S.tap({ "^Resume building checkpoints" })
S.check(title():find("Resume building X%-Ray checkpoints%?") ~= nil, "it asks first: " .. title())
S.tap("Cancel")
-- the same from the open X-Ray's menu
popup()
S.tap({ "^View X%-Ray" })
S.check(S.top() == XrayBrowser.menu, "the X-Ray opens")
S.shot("browser")
XrayBrowser:showOptions()
S.settle()
S.check(row("^Resume building checkpoints") == resume, "its menu has the same row: " .. tostring(row("^Resume building")))
S.tap({ "^Resume building checkpoints" })
S.tap("Resume")
S.settle(3)
S.closeAll()
S.check(#sent == 4 and pagesIn(sent[4]) == pagesIn(sent[3]), "resumed, the step that was cancelled is asked for again: pages "
    .. pagesIn(sent[4]))
for step = 3, #pages do
    read[step] = pagesIn(sent[#sent])
    answer()
end
S.check(#sent == #pages + 1 and table.concat(read, ", ") == expected(pages), "every page of the book is read once: " .. table.concat(read, ", "))
S.check(XrayAuto.ladderBuild() == nil and built() == table.concat(pages, " "), "all are built: up to pages " .. built())
S.closeAll()

-- ── 3. Read on ──────────────────────────────────────────────────────────────
S.check(reach() == pages[1], "the ones ahead wait: the X-Ray still ends at page " .. reach())
do
    local asked = #sent
    for page = 9, pages[2] + 1 do goTo(page) end
    S.check(reach() == pages[2], "page by page to " .. pages[2] + 1 .. ": the next checkpoint is there, up to page " .. reach())
    S.check(people(live()) == "Keeper " .. pages[1] .. ", Keeper " .. pages[2], "with what it brings: " .. people(live()))
    S.ui:handleEvent(Event:new("SetScrollMode", true))
    S.settle()
    S.check(S.ui.view.page_scroll == true, "in the continuous view")
    for page = pages[2] + 2, pages[3] + 1 do goTo(page) end
    S.check(reach() == pages[3], "the same: up to page " .. reach())
    S.ui:handleEvent(Event:new("SetScrollMode", false))
    S.settle()
    S.check(#sent == asked and XrayAuto.ladderBuild() == nil, "and nothing was asked for")
end
S.closeAll()

-- ── 4. An update behind the page ────────────────────────────────────────────
ActionCache.clearXrayLadder(ferry)
S.plugin:_refreshXrayAutoState()
do
    local from = reach()
    goTo(from + 8)
    popup()
    S.tap({ "^Update X%-Ray %(to" })
    S.note("the update's question: " .. table.concat(S.texts(), " | "))
    sent = {}
    S.shot("update")
    S.tap("Update in background (keep reading)")
    S.settle(3)
    S.check(#sent == 1 and pagesIn(sent[1]) == (from + 1) .. "-" .. (from + 8) and sent[1]:find(BY_ENTRY, 1, true) ~= nil,
        "an update behind the page reads the pages since the last one: " .. pagesIn(sent[1]))
    popup()
    S.check(row("^Updating X%-Ray in the background… %(tap to cancel%)$") ~= nil, "the popup says that it is on its way")
    S.closeAll()
    goTo(from + 9)
    answer()
    S.check(reach() == from + 8, "and it is saved: up to page " .. reach())
    -- the same in the window the answer comes in, from an X-Ray whose share of the book is kept
    -- rounded (0.733 of 60 pages is page 44)
    S.closeAll()
    goTo(from + 16)
    popup()
    S.tap({ "^Update X%-Ray %(to" })
    S.tap("Update")
    S.settle(3)
    S.check(#sent == 2 and pagesIn(sent[2]) == (from + 9) .. "-" .. (from + 16) and sent[2]:find(BY_ENTRY, 1, true) ~= nil,
        "the next one, in the window: " .. pagesIn(sent[2]))
    answer()
    S.check(reach() == from + 16 and people(live()):find("Keeper " .. from + 16, 1, true) ~= nil, "saved as well: up to page " .. reach())
end
S.closeAll()

-- ── 5. To the end of a section ──────────────────────────────────────────────
local function clean()
    for _i, key in ipairs({ "xray", ActionCache.XRAY_CACHE_KEY }) do ActionCache.clear(S.ui.document.file, key) end
    ActionCache.clearXrayLadder(S.ui.document.file)
    XrayAuto.recordLadderStop(nil)
    S.plugin:_refreshXrayAutoState()
    sent, waiting = {}, nil
end
clean()
goTo(14)
form()
S.tap("To the end of a section…")
S.shot("sections")
S.note("the sections up to the one picked: " .. pickSection("The Lamp"))
S.check(row('^To the end of "The Lamp" %(75%%%)$') ~= nil, "up to a section's end: " .. tostring(row("^To the end of")))
S.shot("form_section")
S.tap({ "^In checkpoints, now" })
S.tap("Create")
S.check(title():find('Covers the book from the beginning to 75%% %(end of "The Lamp"%)') ~= nil, "the confirm says so: " .. title())
S.tap("Build")
S.settle(3)
pages = plan()
read = {}
for step = 1, #pages do
    read[step] = pagesIn(sent[step])
    answer()
end
S.check(#pages > 1 and pages[#pages] == 45 and table.concat(read, ", ") == expected(pages), "in checkpoints: " .. table.concat(read, ", "))
S.check(XrayAuto.ladderBuild() == nil, "and there it ends")
S.closeAll()
clean()
form()
S.tap("To the end of a section…")
pickSection("The Lamp")
S.tap({ "^In one request, in background" })
S.tap("Create")
S.check(title():find("^Generate the X%-Ray%?") ~= nil and title():find("One background request.", 1, true) ~= nil, "in one request: " .. title())
S.tap("Generate")
S.settle(3)
S.check(#sent == 1 and pagesIn(sent[1]) == "1-45", "which reads pages " .. pagesIn(sent[1]))
S.check(chaptersIn(sent[1]) == "The Ferry, The Quay, The Flood, The Ledger, The Lamp",
    "with the contents up to there, the last of them whole: " .. chaptersIn(sent[1]))
answer()
S.check(built() == "45" or reach() == 45, "and is saved: up to page " .. reach() .. ", checkpoints at " .. built())
S.closeAll()

-- ── 6. Without a table of contents ──────────────────────────────────────────
open(plain)
goTo(14)
form()
S.note("the form without contents: " .. table.concat(S.texts(), " | "))
S.check(row("^To the end of a section") == nil and row("^Up to a page…$") ~= nil, "no contents: up to a page")
S.tap("Up to a page…")
S.shot("page_window")
S.note("its window: " .. title() .. " " .. tostring(S.top().value or S.top().left_value))
do
    local w = S.top()
    S.check(w.value ~= nil and w.left_value == nil, "one number is asked for")
    w.value_widget.value = 40
    w.value_widget:update()
    S.tap("OK")
end
S.check(row("^Up to page 40 %(67%%%)$") ~= nil, "the form says it: " .. tostring(row("^Up to page")))
S.shot("form_page")
S.tap({ "^In checkpoints, now" })
S.tap("Create")
S.tap("Build")
S.settle(3)
pages = plan()
read = {}
for step = 1, #pages do
    read[step] = pagesIn(sent[step])
    answer()
end
S.check(pages[#pages] == 40 and table.concat(read, ", ") == expected(pages), "in checkpoints: " .. table.concat(read, ", "))
S.closeAll()

-- ── 7. A scan ───────────────────────────────────────────────────────────────
open(scan)
goTo(14)
form()
S.tap({ "^In checkpoints, now" })
S.tap("Create")
if row("^Build$") then S.tap("Build") S.settle(4) end
S.check(#sent == 0 and XrayAuto.ladderBuild() == nil, "a scan: nothing is sent, and the build is over")
S.check(title():find("No readable text was found in these pages.", 1, true) ~= nil, "it says why: " .. title():gsub("\n", " / "))
S.shot("scan")
popup()
S.check(row("^Resume") == nil, "and nothing offers to go on with it")
S.closeAll()

-- ── 8. A research paper ─────────────────────────────────────────────────────
open(paper)
goTo(14)
form()
S.tap({ "^In checkpoints, now" })
S.tap("Create")
S.tap("Build")
S.settle(3)
pages = plan()
read = {}
do
    local older = 0
    for step = 1, #pages do
        read[step] = pagesIn(sent[step])
        if step > 1 and sent[step]:find(BY_ENTRY, 1, true) == nil then older = older + 1 end
        answer()
    end
    S.check(table.concat(read, ", ") == expected(pages) and older == #pages - 1,
        "a research paper's, updated the older way: " .. table.concat(read, ", "))
end
do
    local last
    for _i, r in ipairs(ActionCache.getXrayLadder(paper)) do
        if lastPage(r.progress_decimal) == PAGES then last = tostring(r.result) end
    end
    S.check(last ~= nil and last:find("Toll " .. pages[1], 1, true) ~= nil and last:find("Toll 60", 1, true) ~= nil,
        "the last checkpoint holds what the first and the last brought")
end
S.closeAll()
do -- and by hand, from its first checkpoint
    local from = reach()
    ActionCache.clearXrayLadder(paper)
    S.plugin:_refreshXrayAutoState()
    goTo(from + 8)
    popup()
    S.tap({ "^Update X%-Ray %(to" })
    sent = {}
    S.tap("Update")
    S.settle(3)
    S.check(#sent == 1 and pagesIn(sent[1]) == (from + 1) .. "-" .. (from + 8) and sent[1]:find(BY_ENTRY, 1, true) == nil,
        "an update by hand from page " .. from .. ": " .. pagesIn(sent[1]))
    answer()
    S.check(reach() == from + 8, "saved: up to page " .. reach())
end
S.closeAll()
S.finish()
