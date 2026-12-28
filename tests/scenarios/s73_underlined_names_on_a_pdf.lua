--[[
An X-Ray's names underlined on the pages of a PDF (B956, its eighth step), as they are in an EPUB.

KOReader shows such a page zoomed, moved, several under one another, or with its text laid out anew, and
says little of it. So a page's names are kept with the page, and stand where KOReader shows that page at
that moment. The book here is invented and it is known what stands on which page: what is underlined is
read back from the screen's places through KOReader's own reading of a selection, and the dots off the
screen itself. The engine is slowed to an e-reader's pace.

  1. Page by page: every name on every page, and nothing else. A name over a line's end, cut at an
     apostrophe, in a longer name; a name printed over the pages once the name index is in; a word in
     small letters that the book also writes as a name.
  2. A turn of the page waits for nothing, and a page that is only turned over is never read. The page
     after the one in view is looked at ahead: its lines come with it.
  3. The continuous view (a PDF's as shipped), under a finger: down, up, and at the screen's foot.
  4. Zoomed in and moved; the text laid out anew, at two sizes.
  5. A tap on a name: its card, as a panel and as a popup beside the name.
  6. How often a name is marked; names from the next checkpoint; an entry deleted; switched off.
  7. KOReader's own search beside the lines.
  8. A DjVu; a PDF whose pages are pictures.
Step 1 for both kinds of X-Ray: an older one, and one that is updated entry by entry.

The rules one by one: tests/unit/test_xray_marks.lua, tests/unit/test_xray_index.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayEntry = require("koassistant.xray.xray_entry")
local XrayIndex = require("koassistant.xray.xray_index")
local XrayMarks = require("koassistant.xray.xray_marks")
local XrayParser = require("koassistant.xray.xray_parser")
local ffiutil = require("ffi/util")
local json = require("json")
local time = require("ui/time")
local UIManager, Screen = S.UIManager, S.Screen
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.allowForks()

S.features({ provider = "anthropic", api_keys = { anthropic = "x" }, enable_emoji_icons = false,
    enable_emoji_panel_icons = false, spoiler_free_chat = false, xray_marking_density = "all" })
-- settings changed while the book is open, as their rows do it
local function set(values)
    W.features(values)
    S.plugin:syncXrayMarks()
    S.settle()
    UIManager:forceRePaint()
end

-- ── The book ────────────────────────────────────────────────────────────────
local PAGES, PACE = 24, 15 -- a page takes the engine this many milliseconds
local pages, written = {}, {}
for n = 1, PAGES do
    local lines = { { n % 2 == 0 and n .. "   Mara Quill and the Ferry" or "THE CROSSING   " .. n, y = 575 } }
    local here = {}
    local function add(line, ...)
        lines[#lines + 1] = line
        for _i, what in ipairs({ ... }) do here[#here + 1] = what end
    end
    add("This is page " .. n .. " of the log.")
    if n % 6 == 1 then add("At dusk Mara Quill came aboard and said nothing.", "Mara Quill = Mara Quill") end
    -- (KOReader cuts a word after a typeset apostrophe: what is underlined is the name)
    if n % 6 == 2 then add("The rope was Quill\226\128\153s, as the whole quay knew.", "Mara Quill = Quill\226\128\153") end
    if n % 6 == 3 then
        add("Nobody on the quay had ever told Tobias", "Tobias Venn = Tobias")
        add("Venn what the toll was for.", "Tobias Venn = Venn")
    end
    if n % 6 == 4 then add("Hannah counted the lamps; Ann did not.", "Hannah Vey = Hannah", "Ann Holt = Ann") end
    if n % 6 == 5 then
        add("In the ledger stood the name of Theo-", "Theodora Lint = Theo-")
        add("dora Lint, twice struck out.", "Theodora Lint = dora Lint,")
    end
    if n % 6 == 0 then
        add("They said that the Drowned sang under the pier.", "The Drowned = the Drowned")
        add("In the morning the drowned were counted again.")
    end
    if n > 1 and n % 5 == 0 then add("Old Vex barked at the rope.", "Old Vex = Old Vex") end
    for k = 1, 22 do
        if k == 20 then add("Nobody slept in Ulmen Harbour that night.", "Ulmen Harbour = Ulmen Harbour")
        else add("The water was low, entry " .. n * 100 + k .. ", and it rose before noon.") end
    end
    lines[#lines + 1] = { tostring(n), y = 30, x = 205 }
    pages[n], written[n] = lines, here
end
local function printed(name)
    return PagedBooks.pdf(S.BOOKS .. "/" .. name .. ".pdf", { title = "The Ferry Log", author = "A. Fixture", pages = pages,
        toc = { { "The Crossing", 1 }, { "Ulmen Harbour", 13 } } })
end
local pdf = printed("ferry_log")

local function person(name, aliases) return { name = name, aliases = aliases, role = "Ferry people", description = name .. " is of the ferry." } end
local VEX = person("Old Vex")
local function xray(by_entry, more)
    local data = { type = "fiction", characters = { person("Mara Quill", { "Quill" }), person("Tobias Venn"),
        person("Hannah Vey", { "Hannah" }), person("Ann Holt", { "Ann" }), person("Theodora Lint"), person("The Drowned"), more },
        locations = { { name = "Ulmen Harbour", description = "Where the ferry ends." } }, themes = {}, lexicon = {},
        timeline = { { event = "The rope is cut", chapter = "The Crossing", significance = "It starts." } },
        current_state = { summary = "The ferry is in." } }
    if by_entry then
        for _i, p in ipairs(data.characters) do p.identity = p.name .. ", of the ferry." end
        data = XrayEntry.begin(data, 100)
    end
    return json.encode(data)
end
local function save(result, share)
    ActionCache.setXrayCache(pdf, result, share or 1, { model = "a model", full_document = share == nil, used_book_text = true })
    S.settle()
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
local function send(event, ...)
    S.ui:handleEvent(Event:new(event, ...))
    UIManager:forceRePaint()
end
-- (KOReader opens a PDF in the continuous view, as wide as its text)
local function onePage()
    send("SetScrollMode", false)
    send("SetZoomMode", "page")
    S.settle()
    UIManager:forceRePaint()
end
local function now() return time.to_ms(time.now()) end
-- the X-Ray's names are found by a process of its own while the reader reads
local function indexIn(name)
    local stop = now() + 30000
    local set = XrayParser.matchTermSet({ name = name or "Mara Quill" })
    local function there()
        local layout = XrayIndex.layout(S.ui.document.file, XrayIndex.stamp(S.ui))
        return layout and XrayIndex.covers(layout, set) or false
    end
    while not there() and now() < stop do
        S.settle(1)
        ffiutil.usleep(20000)
    end
    S.settle()
    UIManager:forceRePaint()
    return there()
end
-- what is underlined on the screen: "Mara Quill = Quill’s," (the entry, and the words read back)
local function underlined(filter)
    local out = {}
    for _i, m in ipairs(S.marks({ as_drawn = true })) do
        if not filter or filter(m) then out[#out + 1] = m.name .. " = " .. tostring(m.words) end
    end
    table.sort(out)
    return table.concat(out, " | ")
end
local function expected(page, but)
    local out = {}
    for _i, what in ipairs(written[page]) do if not (but and what:find(but, 1, true) == 1) then out[#out + 1] = what end end
    table.sort(out)
    return table.concat(out, " | ")
end
-- a mark with its dots on the screen, under words that are printed there (of a name the screen's
-- upper edge cuts, the dots alone: too little of its letters is left to look for their ink)
local function dotted(m)
    local dots, _at, ink = S.dottedLine({ x = m.x, y = m.y, w = m.w, h = m.h })
    return dots >= math.floor(m.w / (Screen:scaleBySize(3) + Screen:scaleBySize(2))) - 2 and (ink < 100 or m.y < 0)
end
local function allDotted()
    local n, bad = 0, 0
    for _i, m in ipairs(S.marks({ as_drawn = true })) do
        n = n + 1
        if not dotted(m) then bad = bad + 1 end
    end
    return n > 0 and bad == 0, n
end

-- ── 1. Page by page ─────────────────────────────────────────────────────────
for _i, kind in ipairs({ "an older X-Ray", "an X-Ray updated entry by entry" }) do
    S.note("── " .. kind)
    S.open(pdf)
    onePage()
    save(xray(kind ~= "an older X-Ray"))
    slow(S.ui.document)
    S.check(indexIn(), "the names were found in the background")
    local wrong, plain = 0, 0
    for p = 1, PAGES do
        send("GotoPage", p)
        S.settle()
        UIManager:forceRePaint()
        local got, want = underlined(), expected(p, "Old Vex")
        if got ~= want then
            wrong = wrong + 1
            if wrong <= 3 then S.note("page", p, "\n      is:     ", got, "\n      should: ", want) end
        end
        if not allDotted() then plain = plain + 1 end
    end
    S.check(wrong == 0, "every name on every page, and nothing else, " .. wrong .. " of " .. PAGES .. " pages wrong")
    S.check(plain == 0, "each has its dots on the screen, under printed words (" .. plain .. " pages without)")
    if kind == "an older X-Ray" then
        send("GotoPage", 5)
        S.settle()
        S.shot("page")
    end
end

-- ── 2. A turn of the page ───────────────────────────────────────────────────
S.close()
S.open(pdf)
onePage()
slow(S.ui.document)
send("GotoPage", 1)
S.settle()
read_by_app = 0
local longest = 0
for _i = 1, 8 do
    local from = now()
    S.ui.paging:onGotoViewRel(1)
    UIManager:forceRePaint()
    longest = math.max(longest, now() - from)
end
S.check(read_by_app == 0, "eight pages turned at a stretch: none was read for it")
S.note(string.format("the slowest turn took %.0f ms", longest))
local from = now()
S.settle()
UIManager:forceRePaint()
S.check(read_by_app == 2 and underlined() == expected(9, "Old Vex"),
    "only the one the reader stayed on, page 9, and the one after it (" .. read_by_app .. ")")
S.note(string.format("both were looked at within %.0f ms, %d of them the engine's", now() - from, 2 * PACE))
read_by_app = 0
S.ui.paging:onGotoViewRel(1)
UIManager:forceRePaint()
S.check(read_by_app == 0 and underlined() == expected(10, "Old Vex") and allDotted(), "turned to, it brings its lines along: " .. underlined())
S.ui.paging:onGotoViewRel(-1)
UIManager:forceRePaint()
S.check(read_by_app == 0 and underlined() == expected(9, "Old Vex"), "and so does the page before")

-- ── 3. The continuous view ──────────────────────────────────────────────────
S.close()
pdf = printed("ferry_log_again") -- (KOReader keeps a book's view with the book: this one opens as shipped)
S.open(pdf)
save(xray(true))
S.check(indexIn(), "a book opened for the first time")
slow(S.ui.document)
S.check(S.ui.view.page_scroll == true, "it is in the continuous view, as shipped (zoom: " .. tostring(S.ui.zooming.zoom_mode) .. ")")
local w, h = Screen:getWidth(), Screen:getHeight()
local clock = time.now()
local function drag(dy)
    local moved = 0
    local function finger(kind, by)
        moved = moved + (by or 0)
        clock = clock + time.s(1)
        UIManager:sendEvent(Event:new("Gesture", { ges = kind, direction = dy < 0 and "north" or "south", distance = math.abs(moved),
            relative = Geom:new{ x = 0, y = moved, w = 0, h = 0 }, time = clock,
            pos = Geom:new{ x = math.floor(w / 2), y = math.floor(h / 2), w = 0, h = 0 } }))
        UIManager:forceRePaint()
    end
    for _k = 1, 6 do finger("pan", math.floor(dy / 6)) end
    finger("pan_release")
    S.settle()
    UIManager:forceRePaint()
end
local function inView() return table.concat(S.ui.view:getCurrentPageList(), ",") end
-- every mark is a name of a page in view, with its own words under it and its dots drawn
local function right()
    local could = {}
    for _i, p in ipairs(S.ui.view:getCurrentPageList()) do
        for _j, what in ipairs(written[p]) do could[what] = true end
    end
    local n = 0
    for _i, m in ipairs(S.marks({ as_drawn = true })) do
        if not could[m.name .. " = " .. tostring(m.words)] then return false, m.name .. " = " .. tostring(m.words) end
        if not dotted(m) then return false, "no dots under " .. m.name end
        n = n + 1
    end
    return n > 0, n
end
send("GotoPage", 7)
S.settle()
UIManager:forceRePaint()
local ok, what = right()
S.check(ok, "page 7: its names are underlined (" .. tostring(what) .. "), in view: " .. inView())
local both, up_and_down = false, true
for _i = 1, 12 do
    drag(-math.floor(h * 0.4))
    local fine, why = right()
    if not fine then
        up_and_down = false
        S.note("   wrong with", inView(), "in view:", why)
    end
    if inView():find(",") then both = true end
end
S.check(up_and_down and both, "twelve drags down: right each time, two pages in view included (now " .. inView() .. ")")
S.shot("two_pages")
read_by_app = 0
for _i = 1, 6 do
    drag(math.floor(h * 0.4))
    local fine, why = right()
    if not fine then
        up_and_down = false
        S.note("   wrong with", inView(), "in view:", why)
    end
end
S.check(up_and_down and read_by_app == 0, "six drags up: right, and nothing is read again (" .. read_by_app .. " reads)")
-- a line cut by the foot of the screen
local foot = h - S.ui.view.footer:getHeight()
local over, cut = 0, 0
for i = 1, 200 do
    if i > 40 and cut > 0 then break end -- (on a finer screen a line comes there later)
    S.ui.paging:onScrollPanRel(7)
    UIManager:forceRePaint()
    for _j, m in ipairs(S.marks({ as_drawn = true })) do if m.y + m.h > foot then over = over + 1 end end
    for _j, m in ipairs(S.marks({ as_drawn = true })) do if m.y + m.h > foot - 14 then cut = cut + 1 end end
end
S.check(over == 0 and cut > 0, "scrolled on in small steps: no line is drawn over the status bar (" .. cut .. " just above it)")
S.settle()

-- ── 4. Zoomed in and moved; the text laid out anew ──────────────────────────
onePage()
send("GotoPage", 4)
S.settle()
read_by_app = 0
send("SetZoomMode", "pagewidth")
S.check(right(), "as wide as the page: right at once")
S.ui.zooming:onZoom("in")
S.ui.zooming:onZoom("in")
UIManager:forceRePaint()
S.settle()
S.ui.view:PanningUpdate(120, 40)
UIManager:forceRePaint()
S.settle()
S.note("zoom", S.ui.view.state.zoom, "moved to", S.ui.view.visible_area.x, S.ui.view.visible_area.y)
for _j, m in ipairs(S.marks({ as_drawn = true })) do S.note("   ", m.name, "=", tostring(m.words), m.x, m.y, m.w, m.h) end
S.check(read_by_app == 0, "zoomed and moved, no page is read again")
S.shot("zoomed")

local function tap(m)
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(),
        pos = Geom:new{ x = m.x + math.floor(m.w / 2), y = m.y + math.floor(m.h / 2), w = 0, h = 0 } }))
    S.settle()
    UIManager:forceRePaint()
    return S.top()
end
local function markOf(name)
    for _i, m in ipairs(S.marks({ as_drawn = true })) do if m.name == name then return m end end
end
local function cardOf(name)
    local window = tap(assert(markOf(name), name .. " is underlined"))
    return window.htmlwidget ~= nil and tostring(window.html):find(name, 1, true) ~= nil, window
end

set({ xray_card_style = "footnote" })
local function reflow(on, size)
    S.ui.document.configurable.text_wrap = on
    if size then S.ui.document.configurable.font_size = size end
    send("ReflowUpdated")
    send("RedrawCurrentPage")
    send("GotoPage", 5)
    S.settle()
    UIManager:forceRePaint()
end
onePage()
-- (KOReader moves a line there in pieces, whole where it fits: the line stands under the name alone)
local laid = {}
for _i, size in ipairs({ 1.0, 1.6 }) do
    reflow(1, size)
    ok, what = right()
    laid[#laid + 1] = S.marks({ as_drawn = true })
    S.check(ok and underlined():find("Theodora Lint = Theo- | Theodora Lint = dora Lint,", 1, true) ~= nil,
        "the text laid out anew at size " .. size .. ", the name alone in its line: " .. underlined() .. (ok and "" or " (" .. tostring(what) .. ")"))
    S.shot("laid_out_anew_" .. size * 10)
    S.check((cardOf("Theodora Lint")), "a tap on it opens her card")
    S.closeAll()
end
S.check(laid[1][1].x .. "," .. laid[1][1].y ~= laid[2][1].x .. "," .. laid[2][1].y, "each size has its own places")
reflow(0)
onePage()
send("GotoPage", 5)
S.settle()
UIManager:forceRePaint()
S.check(underlined() == expected(5, "Old Vex"), "as it is printed again: " .. underlined())

-- ── 5. A tap on a name ──────────────────────────────────────────────────────
send("GotoPage", 4)
S.settle()
UIManager:forceRePaint()
S.check((cardOf("Hannah Vey")), "her card opens at the foot of the screen")
S.closeAll()
set({ xray_card_style = "popup" })
local hannah = assert(markOf("Hannah Vey"))
local top = tap(hannah)
local box = top.frame and top.frame.dimen
S.check(box ~= nil, "as a popup")
if box then
    local gap = box.y >= hannah.y + hannah.h and box.y - hannah.y - hannah.h or hannah.y - box.y - box.h
    S.check(gap >= 0 and gap < Screen:scaleBySize(40), "beside the name, not over it (" .. gap .. " px away)")
end
S.shot("card")
S.closeAll()
send("SetScrollMode", true)
send("GotoPage", 7)
S.settle()
S.ui.paging:onScrollPanRel(math.floor(h * 0.7))
UIManager:forceRePaint()
S.settle()
UIManager:forceRePaint()
local quill
for _i, m in ipairs(S.marks({ as_drawn = true })) do if m.text == "Quill" then quill = m end end
S.check(quill ~= nil, "two pages in view (" .. inView() .. "), Quill on the lower one")
if quill then
    top = tap(quill)
    box = top.frame and top.frame.dimen
    S.check(box ~= nil and (box.y >= quill.y + quill.h or box.y + box.h <= quill.y), "a tap there opens the card beside it")
end
S.closeAll()
onePage()

-- ── 6. How often, who is ahead, what goes ───────────────────────────────────
set({ xray_marking_density = "10" })
local seen = {}
for p = 1, PAGES do
    send("GotoPage", p)
    S.settle()
    UIManager:forceRePaint()
    if underlined():find("Ulmen Harbour", 1, true) then seen[#seen + 1] = p end
end
S.check(table.concat(seen, ",") == "1", "after ten pages unseen: who is on every page is marked on the first alone (" .. table.concat(seen, ",") .. ")")
set({ xray_marking_density = "all", xray_marking_families = "people" })
send("GotoPage", 1)
S.settle()
UIManager:forceRePaint()
S.check(underlined() == "Mara Quill = Mara Quill", "people only: " .. underlined())
set({ xray_marking_families = "all" })

save(xray(true), 0.3)
ActionCache.pushXrayLadderRung(pdf, { result = xray(true, VEX), progress_decimal = 0.6, timestamp = os.time(), model = "a model",
    used_book_text = true })
XrayMarks.refresh(S.plugin)
S.settle()
S.check(indexIn("Old Vex"), "the next checkpoint's names are looked for too")
send("GotoPage", 10)
S.settle()
UIManager:forceRePaint()
local vex
for _i, m in ipairs(XrayMarks._pageMarks() or {}) do if m.name == "Old Vex" then vex = m end end
S.check(vex ~= nil and vex.ahead == true, "a name only the next checkpoint knows is marked as one ahead")
S.shot("ahead")
ActionCache.clearXrayLadder(pdf)

save(xray(true, VEX))
send("GotoPage", 10)
S.check(indexIn("Old Vex"), "an entry more, looked for")
S.check(underlined() == expected(10), "it is underlined: " .. underlined())
save(xray(true))
UIManager:forceRePaint()
S.check(underlined() == expected(10, "Old Vex"), "deleted from the X-Ray under the open page, its line goes: " .. underlined())
local harbour = assert(markOf("Ulmen Harbour"))
set({ xray_marking = false })
S.check(#S.marks({ as_drawn = true }) == 0 and not dotted(harbour), "switched off: no line")
tap(harbour)
S.check(S.ui.view.state.page ~= 10, "and a tap there turns the page, as KOReader's does")
send("GotoPage", 10)
set({ xray_marking = true })
S.check(underlined() == expected(10, "Old Vex"), "and on again")

-- ── 7. KOReader's own search ────────────────────────────────────────────────
send("GotoPage", 1)
S.settle()
S.ui.search:searchText("quay")
S.settle()
UIManager:forceRePaint()
local at = S.ui.view.state.page
S.check(next(S.ui.view.highlight.temp or {}) ~= nil and underlined() == expected(at, "Old Vex"),
    "KOReader's search for \"quay\" went to page " .. at .. ": its hit and the names are both marked")
S.shot("search")
S.closeAll()

-- ── 8. A DjVu, a scan ───────────────────────────────────────────────────────
local function small(path)
    S.close()
    S.open(path)
    onePage()
    ActionCache.setXrayCache(path, xray(true), 1, { model = "a model", full_document = true, used_book_text = true })
    S.settle()
    slow(S.ui.document)
    UIManager:forceRePaint()
    S.settle()
    UIManager:forceRePaint()
end
small(PagedBooks.djvu(S.BOOKS .. "/ferry_sheet.djvu", { "At dusk Mara Quill came aboard", "and Hannah counted; Quill had", "the rope." }))
S.check(underlined() == "Hannah Vey = Hannah | Mara Quill = Mara Quill | Mara Quill = Quill", "a DjVu: " .. underlined())
small(PagedBooks.pdf(S.BOOKS .. "/ferry_scan.pdf", { title = "The Scan", author = "A. Fixture", pages = { {}, {}, {} } }))
read_by_app = 0
for _i = 1, 5 do UIManager:forceRePaint() S.settle(1) end
S.check(underlined() == "" and read_by_app == 0, "a scan: nothing is underlined, and it is not read over and over")

S.finish()
