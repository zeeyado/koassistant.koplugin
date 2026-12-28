--[[
An X-Ray's names underlined in an EPUB's continuous view (B1118), as they are in its page view and in a PDF.

There a page has no place of its own on the screen: its names are kept from the top of the book, and stand
where KOReader shows them at that moment. The book here is invented. Where each name stands is asked of
KOReader's own search, once, and of the engine at every look; what is underlined is read from the plugin's
places and from the dots on the screen itself.

  1. The whole book, a screen at a time: in page view (as before) and in the continuous view.
  2. With the finger, down and up: what was read is not read again; at the foot of the screen; the page after
     the ones in view is looked at ahead.
  3. The two views in turn on one page; larger letters; a tap on a name.
  4. What KOReader draws stays: its search's hits, one of its list of all results, the passage an answer is
     about, a word the reader holds, a passage chosen over a page's end.
  5. A name's first place alone; an entry deleted; switched off.

The rules one by one: tests/unit/test_xray_marks.lua. A PDF: s73.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayIndex = require("koassistant.xray.xray_index")
local XrayMarks = require("koassistant.xray.xray_marks")
local XrayParser = require("koassistant.xray.xray_parser")
local SelectionMark = require("koassistant.ui.selection_mark")
local Trapper = require("ui/trapper")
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
-- What is written, and the entry it is of (the last three words are nobody's name)
local WRITTEN = { { "Mara Quill", "Mara Quill" }, { "Quill", "Mara Quill" }, { "Tobias Venn", "Tobias Venn" },
    { "Hannah", "Hannah Vey" }, { "Ann", "Ann Holt" }, { "Theodora Lint", "Theodora Lint" }, { "the Drowned", "The Drowned" },
    { "Ulmen Harbour", "Ulmen Harbour" } }
local function chapter(n)
    local parts = { "<h2>Chapter " .. n .. "</h2>" }
    local function add(text) parts[#parts + 1] = "<p>" .. text .. "</p>" end
    for i = 1, 12 do
        add("The water was low, entry " .. n * 100 + i .. ", and it rose before noon; nobody on the quay had asked for it, and "
            .. "the lamps were counted twice before the ledger was put away.")
        if i % 6 == 1 then add("At dusk Mara Quill came aboard and said nothing. The rope was Quill\226\128\153s, as the whole quay knew.") end
        if i % 6 == 2 then add("Nobody on the quay had ever told the old ferryman, and least of all Tobias Venn, what the toll was for.") end
        if i % 6 == 3 then add("Hannah counted the lamps; Ann did not. In the ledger stood the name of Theodora Lint, twice struck out.") end
        if i % 6 == 4 then add("They said that the Drowned sang under the pier. In the morning the drowned were counted again.") end
        if i % 6 == 5 then add("Nobody slept in Ulmen Harbour that night.") end
    end
    return table.concat(parts, "\n")
end
local files = {}
for n = 1, 9 do files[n] = chapter(n) end
-- three pages of a line each, which stand on the screen together
table.insert(files, 4, "<p>For Ann, who asked.</p>")
table.insert(files, 5, "<p>Ulmen Harbour, at night.</p>")
table.insert(files, 6, "<p>And for Tobias Venn.</p>")
local book = S.makeEpub(S.BOOKS .. "/Ferry", "ferry", "The Ferry Ledger", files)

local function person(name, aliases) return { name = name, aliases = aliases, role = "Ferry people", description = name .. " is of the ferry." } end
local function xray(without)
    local data = { type = "fiction", characters = {}, locations = { { name = "Ulmen Harbour", description = "Where the ferry ends." } },
        themes = {}, lexicon = {}, timeline = {}, current_state = { summary = "The ferry is in." } }
    for _i, p in ipairs({ person("Mara Quill", { "Quill" }), person("Tobias Venn"), person("Hannah Vey", { "Hannah" }),
        person("Ann Holt", { "Ann" }), person("Theodora Lint"), person("The Drowned") }) do
        if p.name ~= without then table.insert(data.characters, p) end
    end
    return json.encode(data)
end
local function save(result)
    ActionCache.setXrayCache(book, result, 1, { model = "a model", full_document = true, used_book_text = true })
    S.settle()
end

-- ── The reader ──────────────────────────────────────────────────────────────
S.open(book)
local doc = S.ui.document
local w, h = Screen:getWidth(), Screen:getHeight()
-- the pages that are read for their names
local looked, run_of = {}, XrayIndex.pageRun
XrayIndex.pageRun = function(document, page, ...)
    looked[#looked + 1] = page
    return run_of(document, page, ...)
end
local function send(event, ...)
    S.ui:handleEvent(Event:new(event, ...))
    UIManager:forceRePaint()
end
local function show(view)
    doc.configurable.view_mode = view == "scroll" and 1 or 0
    send("SetViewMode", view)
end
local function rest()
    S.settle()
    UIManager:forceRePaint()
end
local function scrolls() return S.ui.view.view_mode == "scroll" end
local function foot() return h - (S.ui.view.footer_visible and S.ui.view.footer:getHeight() or 0) end

-- Where each name stands in the book, by KOReader's own search
local truth = {}
do
    local ends = {} -- a name inside a longer one is no name of its own there
    for _i, what in ipairs(WRITTEN) do
        for _j, hit in ipairs(doc:findAllText(what[1], false, 0, 5000, false) or {}) do
            if not ends[hit["end"]] then truth[#truth + 1] = { text = what[1], name = what[2], from = hit.start, to = hit["end"] } end
            ends[hit["end"]] = true
        end
    end
    doc:clearSelection()
end
local function key(name, b) return name .. " @ " .. table.concat({ b.x, b.y, b.w, b.h }, " ") end
-- The places on the screen now that a line belongs under
local function expected(but)
    local out, n = {}, 0
    for _i, t in ipairs(truth) do
        for _j, b in ipairs(t.name ~= but and doc:getScreenBoxesFromPositions(t.from, t.to, true) or {}) do
            local seen
            if scrolls() then seen = b.y + b.h > 0 and b.y + b.h <= foot() else seen = b.y >= 0 and b.y < h end
            if b.h > 0 and seen then out[key(t.name, b)], n = b, n + 1 end
        end
    end
    return out, n
end
-- A mark with its dots on the screen, under words that are printed there (of a name the screen's
-- upper edge cuts, the dots alone: too little of its letters is left to look for their ink)
local function dotted(b)
    local dots, _at, ink = S.dottedLine({ x = b.x, y = b.y, w = b.w, h = b.h })
    return dots >= math.floor(b.w / (Screen:scaleBySize(3) + Screen:scaleBySize(2))) - 2 and (ink < 100 or b.y < 0)
end
-- What is wrong with the lines on the screen (nil = every name has its own, and nothing else has one)
local function wrong(but)
    local want, seen = expected(but), {}
    for _i, m in ipairs(XrayMarks._pageMarks() or {}) do
        local k = key(m.name, m)
        if not want[k] then return "a line where none belongs: " .. k end
        seen[k] = true
        if not dotted(m) then return "no dots there: " .. k end
    end
    for k in pairs(want) do if not seen[k] then return "no line: " .. k end end
    return nil
end
local function indexIn(name)
    local set_of = XrayParser.matchTermSet({ name = name })
    return S.waitFor(function()
        local layout = XrayIndex.layout(book, XrayIndex.stamp(S.ui))
        return layout and XrayIndex.covers(layout, set_of) or false
    end, 30)
end

-- ── 1. The whole book, a screen at a time ───────────────────────────────────
local function wholeBook(what)
    send("GotoPage", 1)
    rest()
    local screens, bad, names, most = 0, 0, 0, 0
    local last
    repeat
        last = scrolls() and doc:getCurrentPos() or doc:getCurrentPage()
        local why = wrong()
        if why then
            bad = bad + 1
            if bad <= 3 then S.note("   at " .. last .. ": " .. why) end
        end
        local _want, n = expected()
        screens, names, most = screens + 1, names + n, math.max(most, n)
        S.ui.rolling:onGotoViewRel(1)
        rest()
    until (scrolls() and doc:getCurrentPos() or doc:getCurrentPage()) == last or screens > 200
    S.closeAll() -- (KOReader's window at the end of a book)
    S.check(bad == 0 and names > #truth * 0.9, what .. ": every name is underlined and nothing else, on " .. screens .. " screens with "
        .. names .. " names (" .. bad .. " wrong)")
    return screens
end
save(xray())
S.check(indexIn("Mara Quill"), "the names were found in the background")
S.note(#truth .. " names in the book, " .. doc.info.number_of_pages .. " pages")
wholeBook("page view")
local stamp = XrayIndex.stamp(S.ui)
show("scroll")
S.check(scrolls() and XrayIndex.stamp(S.ui) == stamp, "the continuous view is the same layout: the names' index serves both")
wholeBook("the continuous view")

-- ── 2. With the finger ──────────────────────────────────────────────────────
local clock = time.now()
local moved = 0
local function finger(kind, by)
    moved = moved + (by or 0)
    clock = clock + time.s(1)
    UIManager:sendEvent(Event:new("Gesture", { ges = kind, direction = moved < 0 and "north" or "south", distance = math.abs(moved),
        relative = Geom:new{ x = 0, y = moved, w = 0, h = 0 }, time = clock,
        pos = Geom:new{ x = math.floor(w / 2), y = math.floor(h / 2), w = 0, h = 0 } }))
    UIManager:forceRePaint()
end
local function drag(dy)
    moved = 0
    for _k = 1, 6 do finger("pan", math.floor(dy / 6)) end
    finger("pan_release")
    rest()
end
send("GotoPage", 3)
rest()
local bad = 0
local function look(what)
    local why = wrong()
    if why then
        bad = bad + 1
        S.note("   " .. what .. ": " .. why)
    end
end
for i = 1, 14 do
    drag(-math.floor(h * 0.4))
    look("drag " .. i .. " down")
end
S.check(bad == 0, "fourteen drags down: right each time (now at page " .. doc:getCurrentPage() .. ")")
S.shot("scrolled")
looked = {}
for i = 1, 6 do
    drag(math.floor(h * 0.4))
    look("drag " .. i .. " up")
end
S.check(bad == 0 and #looked == 0, "six drags up: right, and no page is read again (" .. table.concat(looked, ",") .. ")")
-- a line cut by the foot of the screen, and three pages of one line each, which stand on it together
local from, to = doc:getPageFromXPointer(doc:findAllText("who asked", false, 0, 1, false)[1].start), 0
send("GotoPage", from)
rest()
local over, just_above = 0, 0
for _i = 1, 40 do
    S.ui.rolling:_gotoPos(doc:getCurrentPos() - 7)
    UIManager:setDirty(S.ui.dialog, "partial")
    rest()
    look("in small steps")
    local names = {}
    for _j, m in ipairs(XrayMarks._pageMarks() or {}) do
        if m.y + m.h > foot() then over = over + 1 end
        if m.y + m.h > foot() - 14 then just_above = just_above + 1 end
        names[m.name] = (names[m.name] or 0) + 1
    end
    if names["Ann Holt"] and names["Ulmen Harbour"] and names["Tobias Venn"] then to = to + 1 end
end
S.check(bad == 0 and to > 20, "three pages of a line each on one screen, each with its name (" .. to .. " of 40 looks)")
S.check(over == 0 and just_above > 0, "scrolled in small steps: no line is drawn over the status bar (" .. just_above .. " just above it)")

-- the page after the ones in view is looked at ahead
local function inView()
    local bottom, pages = doc:getCurrentPos() + h, { doc:getCurrentPage() }
    for page = pages[1] + 1, doc.info.number_of_pages do
        if doc:getPosFromXPointer(doc:getPageXPointer(page)) >= bottom then break end
        pages[#pages + 1] = page
    end
    return pages
end
send("GotoPage", 20)
rest()
local after = inView()
after = after[#after] + 1
looked = {}
S.ui.rolling:_gotoPos(doc:getPosFromXPointer(doc:getPageXPointer(after)) - h + 250)
UIManager:setDirty(S.ui.dialog, "partial")
UIManager:forceRePaint()
local seen, why = inView(), wrong()
S.check(#looked == 0 and why == nil and seen[#seen] == after, "page " .. after .. " was looked at ahead: it comes with its lines"
    .. (why and " (" .. why .. ")" or ""))
rest()
moved = 0
for _k = 1, 6 do finger("pan", -20) end
XrayMarks.refresh(S.plugin) -- (every page is to be looked at again)
looked = {}
rest()
seen = inView()
seen[#seen + 1] = seen[#seen] + 1
S.check(UIManager.currently_scrolling and wrong() == nil and table.concat(looked, ",") == table.concat(seen, ","),
    "a finger that rests on the glass: the pages in view get their lines, and the one after is looked at (" .. table.concat(looked, ",") .. ")")
finger("pan_release")
rest()

-- ── 3. The two views in turn; larger letters; a tap ─────────────────────────
local function names()
    local out = {}
    for _i, m in ipairs(XrayMarks._pageMarks() or {}) do out[#out + 1] = { name = m.name, x = m.x, y = m.y, w = m.w, h = m.h, text = m.text } end
    return out
end
-- Lines left from before, where no name stands now
local function left(old)
    local want, n = expected(), 0
    for _i, m in ipairs(old) do
        local free = true
        for _k, b in pairs(want) do
            if m.x < b.x + b.w and b.x < m.x + m.w and m.y < b.y + b.h and b.y < m.y + m.h then free = false end
        end
        if free and dotted(m) then n = n + 1 end
    end
    return n
end
show("page")
send("GotoPage", 9)
rest()
local old = names()
S.check(#old > 0 and wrong() == nil, "page view again, page 9: right")
-- (KOReader tells no turn of the page here: it is the same one)
show("scroll")
local at_once = left(old)
rest()
S.check(at_once == 0 and wrong() == nil and doc:getCurrentPage() == 9, "to the continuous view on that page: no line of the page view stays, and each name has its own")
old = names()
show("page")
at_once = left(old)
rest()
S.check(at_once == 0 and wrong() == nil, "and back")
show("scroll")
S.ui.rolling:_gotoPos(doc:getCurrentPos() + 100)
UIManager:setDirty(S.ui.dialog, "partial")
rest()
old = names()
local as_before = doc.configurable.font_size
for _i, size in ipairs({ 30, 17 }) do
    send("SetFontSize", size)
    at_once = left(old)
    rest()
    why = wrong()
    S.check(at_once == 0 and why == nil and #names() > 0, "letters of size " .. size .. ": no old line, and each name has its own ("
        .. #names() .. (why and "; " .. why or "") .. ")")
    old = names()
end
S.shot("small_letters")
send("SetFontSize", as_before)
rest()

local function tap(m)
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(),
        pos = Geom:new{ x = m.x + math.floor(m.w / 2), y = m.y + math.floor(m.h / 2), w = 0, h = 0 } }))
    rest()
    return S.top()
end
-- the names' index is through between the look at the pages in view and the look at the page after them
do
    local request, ready = XrayIndex.request, nil
    XrayIndex.request = function(ui, forms, done) ready = done; return request(ui, forms, done) end
    S.plugin:syncXrayMarks()
    S.settle(1)
    local before = #names()
    assert(ready)()
    rest()
    S.check(before > 2 and #names() == before,
        "the names' index comes in between: every name in view still takes a tap (" .. #names() .. " of " .. before .. ")")
    XrayIndex.request = request
end
for _i, style in ipairs({ "footnote", "popup" }) do
    set({ xray_card_style = style })
    local m = assert(names()[3])
    local window = tap(m)
    if style == "popup" then
        local box = window.frame and window.frame.dimen
        S.check(box ~= nil and (box.y >= m.y + m.h or box.y + box.h <= m.y), "as a popup, beside the name and not over it")
        S.shot("card")
    else
        S.check(window.htmlwidget ~= nil and tostring(window.html):find(m.name, 1, true) ~= nil, "a tap on a name opens its card")
    end
    S.closeAll()
    rest()
end

-- ── 4. What KOReader draws stays ────────────────────────────────────────────
local function wordAt(from_xp, to_xp) return doc:getScreenBoxesFromPositions(from_xp, to_xp, true)[1] end
-- Whether words are marked as selected: crengine lays gray behind them. KOReader shows its picture of the
-- page until it is scrolled or left, and only then is missed what a scan took away: it is drawn anew here
local function marked(from_xp, to_xp)
    doc:resetBufferCache()
    UIManager:setDirty(S.ui.dialog, "partial")
    UIManager:forceRePaint()
    local b, most = wordAt(from_xp, to_xp), 0
    for y = math.floor(b.y) + 1, math.floor(b.y + b.h / 4) do -- (above the letters; the gray begins some rows down)
        local n = 0
        for x = math.floor(b.x), math.floor(b.x + b.w) - 1 do
            local a = Screen.bb:getPixel(x, y):getColor8().a
            if a > 100 and a < 250 then n = n + 1 end
        end
        most = math.max(most, n)
    end
    return most > b.w * 0.8
end
send("GotoPage", 9)
rest()
local function find(word)
    local out
    for _i, t in ipairs(doc:findAllText(word, false, 0, 1000, false)) do
        local box = wordAt(t.start, t["end"])
        -- (KOReader's search window stands at the foot of the screen)
        if not out and box and box.y >= 0 and box.y < h / 2 then out = { t.start, t["end"] } end
    end
    doc:clearSelection()
    return assert(out, word .. " is on the screen")
end
S.ui.search:searchText("toll")
S.settle()
UIManager:forceRePaint()
local hit = find("toll") -- (KOReader has gone to the first hit from here)
S.closeAll()
rest()
S.ui.search:searchText("toll")
S.settle()
UIManager:forceRePaint()
S.check(marked(hit[1], hit[2]), "KOReader's search for \"toll\" marks its hits")
local lines = #names()
XrayMarks.refresh(S.plugin)
S.settle()
S.check(marked(hit[1], hit[2]), "the X-Ray changes meanwhile: the hits stay marked")
S.check(lines > 0 and #names() == lines, "and the names keep their lines (" .. lines .. ")")
S.shot("search")
S.closeAll()
rest()
S.check(wrong() == nil, "the search closed: right")
S.check(not marked(hit[1], hit[2]), "and its hit is a word like any other again")

-- KOReader's list of all results: a tap on one shows it on its page, under a small window that goes to the next
local at
for _i, view in ipairs({ "scroll", "page" }) do
    show(view)
    send("GotoPage", 9)
    rest()
    Trapper:wrap(function() S.ui.search:findAllText("toll") end)
    S.waitFor(function() return S.ui.search.result_menu and UIManager:isWidgetShown(S.ui.search.result_menu) end, 20)
    local results = S.ui.search.result_menu
    at = results.item_table[5]
    XrayMarks.refresh(S.plugin) -- (every page is to be looked at again)
    results:onMenuSelect(at)
    local first = marked(at.start, at["end"])
    S.settle()
    S.ui.search:askForPageTurnRelative(1)
    rest()
    S.ui.search:askForPageTurnRelative(-1)
    rest()
    S.check(first and marked(at.start, at["end"]), "one of all results, a page on and back, "
        .. (view == "page" and "page view" or "the continuous view") .. ": it stays marked")
    S.closeAll()
    rest()
    why = wrong()
    S.check(why == nil and #names() > 0, "its window closed: right" .. (why and " (" .. why .. ")" or ""))
end
-- the passage an answer on its way is about: the reader scrolls on meanwhile
show("scroll")
S.ui.rolling:onGotoXPointer(at.start)
S.ui.rolling:_gotoPos(doc:getCurrentPos() - 200)
rest()
hit = { at.start, at["end"] }
SelectionMark.show(S.ui, { pos0 = hit[1], pos1 = hit[2] })
XrayMarks.refresh(S.plugin)
S.check(marked(hit[1], hit[2]), "a passage an answer is about")
S.settle()
for _i, by in ipairs({ 40, -40 }) do
    S.ui.rolling:_gotoPos(doc:getCurrentPos() + by)
    S.settle()
end
S.check(marked(hit[1], hit[2]), "the reader scrolls on while it is on its way: it stays marked")
SelectionMark.clear()
UIManager:forceRePaint()
rest()
S.check(wrong() == nil, "the answer is there: right")
hit = find("toll")

local function hold(b_)
    S.ui.highlight:onHold(nil, { pos = Geom:new{ x = b_.x + math.floor(b_.w / 2), y = b_.y + math.floor(b_.h / 2), w = 0, h = 0 } })
    UIManager:forceRePaint()
end
hold(wordAt(hit[1], hit[2]))
S.check(marked(hit[1], hit[2]), "a word is held")
XrayMarks.refresh(S.plugin)
S.settle()
S.check(marked(hit[1], hit[2]), "the X-Ray changes meanwhile: the word stays marked")
S.ui.highlight:clear()
UIManager:forceRePaint()
looked = {}
rest()
S.check(#looked > 0 and wrong() == nil, "the word let go: the pages are looked at then")

-- over a page's end, in page view: KOReader shows the continuous view until the passage is chosen
show("page")
local low, last_word = 8, nil
repeat -- (a page with text down to its foot)
    low = low + 1
    send("GotoPage", low)
    for _i, t in ipairs(doc:findAllText("before", false, 0, 1000, false)) do
        local box = doc:getPageFromXPointer(t.start) == low and wordAt(t.start, t["end"])
        if box and box.y > h * 0.7 then last_word = { t.start, t["end"] } end
    end
until last_word
doc:clearSelection()
-- (nothing is kept from the continuous view, as for a reader who never uses it)
set({ xray_marking = false })
set({ xray_marking = true })
old = names()
hold(wordAt(last_word[1], last_word[2]))
local function pan(x, y)
    S.ui.highlight:onHoldPan(nil, { pos = Geom:new{ x = x, y = y, w = 0, h = 0 } })
    UIManager:forceRePaint()
end
pan(math.floor(w / 2), math.floor(h / 2))
pan(w - 5, h - 5)
S.check(scrolls(), "a passage chosen over the page's end: KOReader scrolls on")
S.check(#old > 0 and left(old) == 0, "no line of the page view stays where it was")
pan(math.floor(w / 2), math.floor(h * 0.7))
S.settle()
S.check(marked(last_word[1], last_word[2]), "the passage stays marked")
S.shot("over_the_page")
S.ui.highlight:clear()
UIManager:forceRePaint()
rest()
S.check(not scrolls() and doc:getCurrentPage() == low and wrong() == nil, "let go: page " .. low .. " in page view, with its lines")
hold(wordAt(last_word[1], last_word[2]))
XrayMarks.refresh(S.plugin)
S.settle()
S.check(marked(last_word[1], last_word[2]), "a word held in page view stays marked too, when the X-Ray changes")
looked = {}
S.ui.highlight:clear()
UIManager:forceRePaint()
rest()
S.check(#looked > 0 and wrong() == nil, "and the page is looked at once it is let go")

-- ── 5. The first place alone; an entry deleted; switched off ────────────────
show("scroll")
set({ xray_marking_density = "once" })
send("GotoPage", 1)
rest()
local first = {}
for _i = 1, 200 do
    local before = doc:getCurrentPos()
    for _j, m in ipairs(names()) do first[m.name .. " " .. m.y + before] = m.name end
    S.ui.rolling:onGotoViewRel(1)
    rest()
    if doc:getCurrentPos() == before then break end
end
S.closeAll()
local each = {}
for _k, name in pairs(first) do each[name] = (each[name] or 0) + 1 end
local count, most = 0, 0
for _name, n in pairs(each) do count, most = count + 1, math.max(most, n) end
S.check(count == 7 and most == 1, "a name's first place alone: seven names, one line each in the whole book (" .. count .. ", " .. most .. ")")
set({ xray_marking_density = "all" })
send("GotoPage", 9)
rest()
S.check(wrong() == nil, "every place again")
save(xray("Mara Quill"))
UIManager:forceRePaint()
rest()
why = wrong("Mara Quill")
S.check(why == nil and #names() > 0, "an entry deleted under the open page: its lines go" .. (why and " (" .. why .. ")" or ""))
old = names()
set({ xray_marking = false })
local dots = 0
for _i, m in ipairs(old) do if dotted(m) then dots = dots + 1 end end
S.check(#old > 0 and #names() == 0 and dots == 0, "switched off: no line")

S.finish()
