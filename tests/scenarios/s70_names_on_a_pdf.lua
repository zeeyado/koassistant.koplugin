--[[
An X-Ray's names found on the pages of a PDF (B956, its seventh step).

Until then a PDF had no name index: Chapter Appearances searched the whole book anew for every entry,
and an entry never said where it first appears. The book here is invented. Its left pages print a name
over the text, its right ones the chapter, as books do, and the names stand in the text at places that
are known, some broken by a line's end, some cut at a typeset apostrophe. Its engine is slowed to an
e-reader's pace.

  1. Chapter Appearances: the book is read once, by a process of its own, behind a message that moves.
     The counts are the names as they were written, what is printed over the pages left out. The entry
     says where it first appears, and the next entry's chapters are there at once.
  2. A mention tapped: its page, KOReader's own search standing on that very name, the way back.
  3. Mentions: the names carried from an earlier book too, without a wait.
  4. A name the book writes in capitals and in small letters is matched in capitals alone, by itself.
  5. The index in the background: the reader turns pages meanwhile and every page of the open book
     stays as it is. A file that cannot be opened a second time is not read then; asked for, it is.
  6. A DjVu, and a PDF whose pages are pictures.
Steps 1 to 3 for both kinds of X-Ray: an older one, and one that is updated entry by entry.

The rules one by one: tests/unit/test_xray_index.lua, test_fixed_page.lua, test_flow_xray_entry.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local ActionCache = require("koassistant.artifacts.action_cache")
local FixedPage = require("koassistant.request.fixed_page")
local XrayBrowser = require("koassistant.xray.xray_browser")
local XrayEntry = require("koassistant.xray.xray_entry")
local XrayIndex = require("koassistant.xray.xray_index")
local XrayParser = require("koassistant.xray.xray_parser")
local ffiutil = require("ffi/util")
local json = require("json")
local time = require("ui/time")
local UIManager = S.UIManager
S.allowForks()

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic }, enable_emoji_icons = false,
    enable_emoji_panel_icons = false, spoiler_free_chat = false })

-- ── The book ────────────────────────────────────────────────────────────────
local PAGES, PACE = 120, 15 -- a page takes the engine this many milliseconds
local CHAPTERS = { { "The Crossing", 1, 40 }, { "The Storm", 41, 80 }, { "Ulmen Harbour", 81, 120 } }
local function chapterOf(page)
    for i, c in ipairs(CHAPTERS) do if page <= c[3] then return i, c[1] end end
end
-- what is written where: name → page → how often
local written = {}
local function has(name, page, ...)
    written[name] = written[name] or {}
    written[name][page] = (written[name][page] or 0) + 1
    return ...
end
local pages = {}
for n = 1, PAGES do
    local lines = {
        { n % 2 == 0 and n .. "   Mara Quill and the Ferry" or chapterOf(n) and select(2, chapterOf(n)):upper() .. "   " .. n, y = 575 },
        { "This is page " .. n .. " of the log.", y = 540 },
    }
    local function add(...) for _i, l in ipairs({ ... }) do lines[#lines + 1] = l end end
    if n % 6 == 1 then add(has("Mara Quill", n, "At dusk Mara Quill came aboard and said nothing.")) end
    if n % 6 == 2 then add(has("Mara Quill", n, "The rope was Quill’s, as the whole quay knew.")) end
    if n % 6 == 3 then add(has("Tobias Venn", n, "Nobody on the quay had ever told Tobias", "Venn what the toll was for.")) end
    if n % 6 == 4 then add(has("Ann Holt", n, has("Hannah Vey", n, "Hannah counted the lamps; Ann did not."))) end
    if n % 6 == 5 then add(has("Theodora Lint", n, "In the ledger stood the name of Theo-", "dora Lint, twice struck out.")) end
    if n % 20 == 8 then add(has("The Drowned", n, "They said that the Drowned sang under the pier.")) end
    if n % 20 == 10 then add("In the morning the drowned were counted again.") end
    if n == 90 or n == 95 then add(has("Ulmen Harbour", n, "Nobody slept in Ulmen Harbour that night.")) end
    if n == 12 or n == 72 then add(has("Old Vex", n, "Somewhere Old Vex was barking.")) end
    add("The water was low, entry " .. n * 7 .. ".", "It rose before " .. string.rep(string.char(97 + n % 26), 4) .. ".")
    lines[#lines + 1] = { tostring(n), y = 30, x = 205 }
    pages[n] = lines
end
local pdf = PagedBooks.pdf(S.BOOKS .. "/ferry_log.pdf", { title = "The Ferry Log", author = "A. Fixture", pages = pages,
    toc = { { CHAPTERS[1][1], 1 }, { CHAPTERS[2][1], 41 }, { CHAPTERS[3][1], 81 } } })
local function countIn(name, chapter)
    local n = 0
    for page, times in pairs(written[name] or {}) do
        if not chapter or chapterOf(page) == chapter then n = n + times end
    end
    return n
end
local function firstAndLast(name)
    local first, last
    for page in pairs(written[name]) do first, last = math.min(first or page, page), math.max(last or page, page) end
    return first, last
end

local function xray(by_entry)
    local function person(name, aliases, says)
        return { name = name, aliases = aliases, role = "Ferry people", identity = name .. ", of the ferry.", description = says }
    end
    local data = { type = "fiction", characters = {
        person("Mara Quill", { "Quill" }, "Has the rope."), person("Tobias Venn", nil, "Pays no toll."),
        person("Hannah Vey", { "Hannah" }, "Counts the lamps."), person("Ann Holt", { "Ann" }, "Counts nothing."),
        person("Theodora Lint", nil, "Is struck out."), person("The Drowned", nil, "A choir."),
    }, locations = { { name = "Ulmen Harbour", description = "Where the ferry ends." } }, themes = {}, lexicon = {},
        timeline = { { event = "The rope is cut", chapter = "The Storm", significance = "It starts." } },
        current_state = { summary = "The ferry is in." } }
    if by_entry then
        data = XrayEntry.begin(data, 100)
    else
        for _i, p in ipairs(data.characters) do p.description, p.identity = p.identity .. " " .. p.description, nil end
    end
    data[XrayParser.DORMANT_KEY] = { { name = "Old Vex", category = "characters", description = "A dog of the first book.", source = "The First Log" } }
    return json.encode(data)
end

-- ── The reader ──────────────────────────────────────────────────────────────
local read_by_app = 0
local function slow(doc)
    local engine = getmetatable(doc).__index.getPageText
    doc.getPageText = function(self, page)
        ffiutil.usleep(PACE * 1000)
        read_by_app = read_by_app + 1
        return engine(self, page)
    end
end
local function goTo(page)
    S.ui:handleEvent(Event:new("GotoPage", page))
    UIManager:forceRePaint()
end
local function open(file)
    S.open(file)
    W.features({ enable_book_text_extraction = true })
    S.ui:handleEvent(Event:new("SetScrollMode", false))
    S.ui:handleEvent(Event:new("SetZoomMode", "page"))
    S.settle()
    UIManager:forceRePaint()
end
local function forget()
    XrayIndex.stop(true)
    os.remove(XrayIndex.path(S.ui.document.file))
    XrayIndex.stop(true)
end
local function openXray()
    S.closeAll()
    S.plugin:_showLiveXray(S.ui.document.file)
    S.settle()
    UIManager:forceRePaint()
    return XrayBrowser.menu
end
local function press(text)
    for _idx, b in ipairs(S.buttons(S.top())) do
        if b.text == text or b.text:find(text, 1, true) == 1 then
            b.button:onTapSelectButton()
            return true
        end
    end
    return false
end
local function rows()
    local out = {}
    for _idx, it in ipairs(XrayBrowser.menu and XrayBrowser.menu.item_table or {}) do
        out[#out + 1] = tostring(it.text) .. (it.mandatory and " = " .. tostring(it.mandatory) or "")
    end
    return out
end
local function row(start)
    for _i, text in ipairs(rows()) do if text:find(start, 1, true) == 1 then return text end end
end
-- (a histogram stands beside the number)
local function numberIn(text) return tonumber(tostring(text):match("= .-(%d+)%s*$")) end
-- (an entry's page is drawn by MuPDF, which hands its words over as it does a PDF's)
local function pageSays()
    local w = XrayBrowser._detail_viewer
    local box = w and w.scroll_text_w and w.scroll_text_w.htmlbox_widget
    if not box then return "" end
    local p = box.document:openPage(box.page_number)
    local lines = p:getPageText()
    p:close()
    return FixedPage.join(lines)
end
local function entryPage(name, list)
    S.tap({ "^" .. (list or "Cast") })
    S.tap({ "^" .. name })
    return XrayBrowser._detail_viewer and tostring(S.pageName()):find(name, 1, true) ~= nil
end

-- The app's loop, and the longest it was held up at a stretch
local function now() return time.to_ms(time.now()) end
local longest = 0
local function timed(fn)
    local from = now()
    fn()
    longest = math.max(longest, now() - from)
end
local function loopUntil(cond, seconds, each)
    local stop = now() + seconds * 1000
    while not cond() and now() < stop do
        timed(function() S.settle(1) end)
        if each then each() end
        ffiutil.usleep(10000)
    end
    return cond() and true or false
end
local function message()
    local w = S.top()
    return type(w) == "table" and type(w.text) == "string" and w.text:match("^(Finding the X%-Ray names[^\n]*)") or nil
end
-- where KOReader's search has marked the page: the printed words, and one of their boxes
local function marked(page)
    local boxes = S.ui.view.highlight.temp and S.ui.view.highlight.temp[page] or {}
    local out = {}
    for _i, box in ipairs(boxes) do
        for _j, line in ipairs(S.ui.document:getPageTextBoxes(page)) do
            for _k, w in ipairs(line) do
                if math.abs(w.x0 - box.x) < 0.01 and math.abs(w.y0 - box.y) < 0.01 then out[#out + 1] = w.word end
            end
        end
    end
    return table.concat(out, " ")
end
local function backToXray()
    for _i, entry in ipairs(UIManager._window_stack) do
        local w = entry.widget
        if type(w.text) == "string" and w.text:find("← X-Ray", 1, true) then return w end
    end
end

for _i, kind in ipairs({ "an older X-Ray", "an X-Ray updated entry by entry" }) do
    S.note("── " .. kind)
    open(pdf)
    ActionCache.setXrayCache(pdf, xray(kind ~= "an older X-Ray"), 1, { model = "a model", full_document = true, used_book_text = true })
    S.settle()
    forget()
    slow(S.ui.document)
    goTo(50)

    -- ── 1. Chapter Appearances ──────────────────────────────────────────────
    openXray()
    S.check(entryPage("Mara Quill"), "the entry's page is open: " .. tostring(S.pageName()))
    S.check(not pageSays():find("First appears", 1, true), "nothing is known yet of where it appears")
    read_by_app, longest = 0, 0
    timed(function() press("Appearances") end)
    local seen
    local there = loopUntil(function()
        seen = seen or message()
        return row("The Crossing") ~= nil
    end, 40)
    UIManager:forceRePaint()
    S.check(there and seen ~= nil, "a message while the book is read, then its chapters: " .. tostring(seen))
    S.check(read_by_app == 0 and longest < 1000,
        string.format("the app itself read %d pages of %d and was held up for %.0f ms at most", read_by_app, PAGES, longest))
    for c, chapter in ipairs(CHAPTERS) do
        S.check(numberIn(row(chapter[1])) == countIn("Mara Quill", c),
            string.format("%s has %d mentions, and none of the lines over the pages: %s", chapter[1], countIn("Mara Quill", c), tostring(row(chapter[1]))))
    end
    S.shot(_i == 1 and "chapters" or "chapters_new_kind")

    openXray()
    entryPage("Tobias Venn")
    local first, last = firstAndLast("Tobias Venn")
    S.check(pageSays():find("First appears: The Crossing %(p%. " .. first .. "%)") ~= nil and pageSays():find("(p. " .. last .. ")", 1, true) ~= nil,
        "every entry's page says now where it first appears, and last: pages " .. first .. " and " .. last)
    S.shot(_i == 1 and "first_appears" or "first_appears_new_kind")
    read_by_app, longest = 0, 0
    press("Appearances")
    S.check(loopUntil(function() return row("The Storm") ~= nil end, 5) and message() == nil and read_by_app == 0,
        "the next entry's chapters are there at once")
    S.check(numberIn(row("The Storm")) == countIn("Tobias Venn", 2), "a name that runs over a line's end is counted: " .. tostring(row("The Storm")))
    for _j, name in ipairs({ "Hannah Vey", "Ann Holt", "Theodora Lint" }) do
        openXray()
        entryPage(name)
        press("Appearances")
        loopUntil(function() return row("The Storm") ~= nil end, 5)
        S.check(numberIn(row("The Storm")) == countIn(name, 2), name .. ": " .. tostring(row("The Storm")) .. ", written " .. countIn(name, 2) .. " times")
    end
    openXray()
    entryPage("Ulmen Harbour", "World")
    press("Appearances")
    loopUntil(function() return row("The Storm") ~= nil end, 5)
    S.check(numberIn(row("Ulmen Harbour")) == 2, "a place whose name stands over every page of its chapter: " .. tostring(row("Ulmen Harbour")))

    -- ── 2. A mention tapped ─────────────────────────────────────────────────
    local function mentionOf(name, list, chapter, k, page, want)
        S.closeAll()
        goTo(50)
        openXray()
        entryPage(name, list)
        press("Appearances")
        loopUntil(function() return row(chapter) ~= nil end, 5)
        S.tap({ "^" .. chapter })
        S.check(loopUntil(function() return row(chapter .. ": ") ~= nil end, 10), "the mentions of a chapter: " .. tostring(rows()[1]))
        local item = XrayBrowser.menu.item_table[1 + k]
        S.shot("mentions_" .. name:gsub("%W", "_"))
        XrayBrowser.menu:onMenuSelect(item)
        local back = loopUntil(function() return backToXray() ~= nil end, 10)
        UIManager:forceRePaint()
        S.check(S.ui.paging.current_page == page and marked(page) == want,
            string.format("%s, mention %d of the chapter: page %s, KOReader's search stands on \"%s\"", name, k, tostring(S.ui.paging.current_page), marked(page)))
        S.shot("on_the_page_" .. name:gsub("%W", "_"))
        return back
    end
    mentionOf("Mara Quill", "Cast", "The Storm", 1, 43, "Mara Quill")
    -- (KOReader's search marks the name over the page too)
    mentionOf("Mara Quill", "Cast", "The Storm", 2, 44, "Quill Quill’")
    mentionOf("Ann Holt", "Cast", "The Crossing", 1, 4, "Ann")
    mentionOf("Theodora Lint", "Cast", "The Crossing", 1, 5, "Theo- dora Lint,")
    if S.check(mentionOf("Tobias Venn", "Cast", "Ulmen Harbour", 1, 81, "Tobias Venn"), "the way back to the X-Ray stands on the page") then
        backToXray():onTapSelectButton()
        S.check(loopUntil(function() return backToXray() == nil and S.top() == XrayBrowser.menu and row("Ulmen Harbour: ") ~= nil end, 10)
            and S.ui.paging.current_page == 50, "and leads to the list of mentions, the book on the page it was on: " .. tostring(rows()[1]))
    end

    -- ── 3. Mentions ─────────────────────────────────────────────────────────
    S.closeAll()
    openXray()
    read_by_app, longest = 0, 0
    XrayBrowser:showMentions("all")
    S.check(loopUntil(function() return tostring(XrayBrowser.current_title):find("Mentions", 1, true) ~= nil end, 10) and read_by_app == 0,
        "the Mentions of the whole book without reading a page: " .. tostring(XrayBrowser.current_title))
    S.check(numberIn(row("Mara Quill")) == countIn("Mara Quill") and numberIn(row("Ulmen Harbour")) == 2,
        "with the same counts: " .. table.concat(rows(), " | "))
    -- (a carried name is asked for beside it and is there the next time)
    S.check(loopUntil(function()
        local layout = XrayIndex.layout(pdf, XrayIndex.stamp(S.ui))
        return layout ~= nil and layout.forms["old vex"] ~= nil
    end, 20), "a name carried from an earlier book is looked for in the background")
    openXray()
    XrayBrowser:showMentions("all")
    loopUntil(function() return tostring(XrayBrowser.current_title):find("Mentions", 1, true) ~= nil end, 10)
    S.check(numberIn(row("Old Vex")) == 2, "and is there the next time: " .. tostring(row("Old Vex")))
    S.shot("mentions")
end

-- ── 4. Capitals ─────────────────────────────────────────────────────────────
local function drowned()
    local layout = XrayIndex.layout(pdf, XrayIndex.stamp(S.ui))
    local data = XrayParser.parse(ActionCache.getXrayCache(pdf).result)
    return XrayIndex.autoCaps({ layout }, data)["the drowned"], layout
end
local automatic = drowned()
S.check(automatic == true, "\"the Drowned\" stands " .. countIn("The Drowned") .. " times with its capital and 6 times without: capitals alone from now on")
openXray()
entryPage("The Drowned")
press("Appearances")
loopUntil(function() return row("The Storm") ~= nil end, 5)
S.check(numberIn(row("The Storm")) == countIn("The Drowned", 2), "and it is counted so: " .. tostring(row("The Storm")))

-- ── 5. In the background ────────────────────────────────────────────────────
local function wrongPages()
    local wrong = 0
    for page = 1, PAGES do
        local ok, text = pcall(function()
            local p = S.ui.document._document:openPage(page)
            local lines = p:getPageText()
            p:close()
            return FixedPage.join(lines)
        end)
        if not (ok and text:find("This is page " .. page .. " of the log.", 1, true)) then wrong = wrong + 1 end
    end
    return wrong
end
local FORMS = { "mara quill", "quill", "tobias venn" }
local said = {}
local logger = require("koassistant.core.logger")
local dbg = logger.dbg
logger.dbg = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    said[#said + 1] = table.concat(parts, " ")
    return dbg(...)
end
local function log(words)
    for _i, line in ipairs(said) do if line:find(words, 1, true) then return true end end
    return false
end
S.closeAll()
forget()
local turned, page_now = 0, 1
local function turnPages()
    page_now = page_now % PAGES + 1
    goTo(page_now)
    turned = turned + 1
end
longest = 0
XrayIndex.request(S.ui, FORMS)
S.check(loopUntil(function() return XrayIndex.layout(pdf, XrayIndex.stamp(S.ui)) ~= nil end, 40, turnPages),
    string.format("asked for in the background it is there after %d page turns, the app held up for %.0f ms at most", turned, longest))
S.check(turned > 3 and longest < 1000 and wrongPages() == 0, "and the open book gives every page as it is written: " .. wrongPages() .. " wrong")
local layout = XrayIndex.layout(pdf, XrayIndex.stamp(S.ui))
S.check(layout and #XrayIndex.decode(layout, "quill").pages == countIn("Mara Quill"), "with the same names on the same pages")

forget()
said = {}
local own = FixedPage.ownFile
FixedPage.ownFile = function() return false end
XrayIndex.request(S.ui, FORMS)
S.check(loopUntil(function() return log("this file is not read in the background") end, 20) and XrayIndex.layout(pdf, XrayIndex.stamp(S.ui)) == nil,
    "a file that cannot be opened a second time is left alone while the reader turns pages")
openXray()
entryPage("Mara Quill")
press("Appearances")
S.check(loopUntil(function() return row("The Storm") ~= nil end, 40) and numberIn(row("The Storm")) == countIn("Mara Quill", 2),
    "and read when Chapter Appearances asks for it: " .. tostring(row("The Storm")))
FixedPage.ownFile = own
logger.dbg = dbg

-- ── 6. A DjVu, a scan ───────────────────────────────────────────────────────
local function small(file)
    S.closeAll()
    open(file)
    ActionCache.setXrayCache(file, xray(false), 1, { model = "a model", full_document = true, used_book_text = true })
    S.settle()
    forget()
    openXray()
    entryPage("Mara Quill")
    press("Appearances")
end
small(PagedBooks.djvu(S.BOOKS .. "/ferry_sheet.djvu", { "At dusk Mara Quill came aboard", "and Hannah counted; Quill had", "the rope." }))
S.check(loopUntil(function() return row("All appearances") ~= nil or row("Pages") ~= nil end, 20), "a DjVu: " .. table.concat(rows(), " | "))
S.check(numberIn(row("All appearances")) == 2 or tostring(row("Pages")):find("2%s*$") ~= nil, "two mentions on its one page")

-- (the notice goes by itself, so it is noted as it is shown)
local show, notice = UIManager.show, nil
UIManager.show = function(self, widget, ...)
    if type(widget) == "table" and type(widget.text) == "string" and widget.text:find("^No mentions of") then notice = widget.text end
    return show(self, widget, ...)
end
small(PagedBooks.pdf(S.BOOKS .. "/ferry_scan.pdf", { title = "Ferry Scan", pages = { {}, {}, {}, {} } }))
S.check(loopUntil(function() return notice ~= nil end, 20) and notice:find("PDF text extraction may not be available", 1, true) ~= nil,
    "a PDF whose pages are pictures says that it has no text: " .. tostring(notice))
UIManager.show = show
S.closeAll()
S.finish()
