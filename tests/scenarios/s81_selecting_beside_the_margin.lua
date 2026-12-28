--[[
Selecting by hand on a PDF's page keeps to the text (B1138), and so does what the AI gets of the page
(B1137). The paper is invented and set as a journal sets one: a title over the text; up the outer margin
the journal's address, the page's number beside the text and the citation, three lines of the file; and
up the other one who downloaded it. Real touches on KOReader's own reader: KOReader finds the words,
marks them, saves the highlight and draws it.

KOReader reads these as more lines, the page's last ones. A finger that rests beside the end of a
line can be nearer to the address than to the line's last word: by itself KOReader then selects to the
end of the page. That is the control here (the setting turned off): the same touches, the same places.

  1. A drag that ends beside a line: its words and its marks, with the setting off and on.
  2. What stands in the margin itself: a long press on it, a drag along it.
  3. A highlight: what is saved of it, what is drawn of it on the page, the same after the book was
     closed; an end moved by a word.
  4. One over the page's end (KOReader's Select), with the title, the number and the address between.
  5. KOReader's search finds what stands in the margin; a highlight KOReader made by itself is left alone.
  6. The page as the AI gets it: no address, no number, and the sentence goes on over the page's end.
  7. A page with nothing beside its text: KOReader's own list of words, the very same table.

The rules one by one: tests/unit/test_page_heads.lua, test_fixed_page.lua, test_page_selection.lua.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local PagedBooks = dofile(S.PLUGIN .. "/tests/lib/paged_books.lua")
local ButtonDialog = require("ui/widget/buttondialog")
local Event = require("ui/event")
local FixedPage = require("koassistant.request.fixed_page")
local Geom = require("ui/geometry")
local time = require("ui/time")
local UIManager, Screen = S.UIManager, S.Screen
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)

S.features({ provider = "anthropic", api_keys = { anthropic = "x" }, enable_emoji_icons = false })

-- ── The paper ───────────────────────────────────────────────────────────────
local PAGES, PLAIN = 6, 5 -- the fifth page has nothing beside its text
local ADDRESS, STUDIES = "harbourpress.example/journal/tolls-and-ferries", "Harbour Studies 6: 190"
local DOWNLOADED = "Downloaded from the harbour library on 3 May 1911"
local L = PagedBooks.inLetters
local pages = {}
for n = 1, PAGES do
    local lines = { { "HARBOUR STUDIES", y = 575 } }
    for r = 1, 28 do
        local row = L(n) .. L(r)
        lines[#lines + 1] = { r % 3 == 1 and "The keeper of pier " .. row .. " counted the lamps on the quay"
            or r % 3 == 2 and "before boat " .. row .. " was made fast, and the toll that"
            or "was asked of " .. row .. " stood in the ledger by noon.", y = 555 - 15 * r }
    end
    -- a sentence that goes on over the page's end
    lines[#lines][1] = "Whoever brought page" .. L(n) .. " across the water had to"
    lines[2][1] = "pay for page" .. L(n - 1) .. " as well, as the ledger says of it."
    if n ~= PLAIN then
        lines[#lines + 1] = { ADDRESS, y = 150, x = 400, up = true }
        lines[#lines + 1] = { STUDIES, y = 420, x = 400, up = true }
        lines[#lines + 1] = { tostring(200 + n), y = 555 - 15 * 28, x = 384 } -- (at the height of the last row)
        lines[#lines + 1] = { DOWNLOADED, y = 160, x = 18, up = true }
    end
    pages[n] = lines
end
local pdf = PagedBooks.pdf(S.BOOKS .. "/harbour_studies.pdf", { title = "Tolls and Ferries", author = "A. Fixture", pages = pages })

-- ── The reader ──────────────────────────────────────────────────────────────
local doc, view, reader
local function open()
    S.open(pdf)
    S.ui:handleEvent(Event:new("SetScrollMode", false))
    S.ui:handleEvent(Event:new("SetZoomMode", "page"))
    S.settle()
    UIManager:forceRePaint()
    doc, view, reader = S.ui.document, S.ui.view, S.ui.highlight
end
local function goTo(page)
    S.ui:handleEvent(Event:new("GotoPage", page))
    S.settle()
    UIManager:forceRePaint()
end
local function setting(on)
    W.features({ skip_margin_text = on })
    UIManager:setDirty("all", "full")
    UIManager:forceRePaint()
end
-- the words of a page as KOReader reads them from the file, in points: one by its text
local function wordOf(page, word, whole)
    for i, line in ipairs(doc:getPageTextBoxes(page)) do
        for _j, w in ipairs(line) do
            if whole and w.word == word or not whole and w.word:find(word, 1, true) then return w, line, i end
        end
    end
    error("not on page " .. page .. ": " .. word)
end
-- a place of the page on the screen
local function onScreen(page, x, y)
    local r = view:pageToScreenTransform(page, Geom:new{ x = x, y = y, w = 1, h = 1 })
    return math.floor(r.x + 0.5), math.floor(r.y + 0.5)
end
-- (KOReader takes so many steps of a drag in a second and drops the others: each comes a second later)
local clock = time.now()
local function touch(kind, page, x, y)
    x, y = onScreen(page, x, y)
    clock = clock + time.s(1)
    UIManager:sendEvent(Event:new("Gesture", { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = clock }))
    S.settle(1)
    UIManager:forceRePaint()
end
local function middle(w) return (w.x0 + w.x1) / 2, (w.y0 + w.y1) / 2 end
-- a finger put on a word and drawn to a place, held there
local function drag(page, from, x, y)
    local fx, fy = middle(from)
    touch("hold", page, fx, fy)
    touch("hold_pan", page, (fx + x) / 2, (fy + y) / 2)
    touch("hold_pan", page, x, y)
end
local function lift(page, x, y)
    touch("hold_release", page, x, y)
    S.settle()
    UIManager:forceRePaint()
end
local function selected() return reader.selected_text and reader.selected_text.text or "nothing" end
local function letGo()
    S.closeAll()
    reader:clear()
    S.settle()
    UIManager:forceRePaint()
end
-- the row of the page that has these words, whole
local function row(page, r) return pages[page][r + 1][1] end
local function short(text) return #text > 90 and text:sub(1, 60) .. " … " .. text:sub(-25) or text end

-- What of the screen has changed since a picture of it: a share of a place of the page
local function picture()
    local bb = Screen.bb:copy()
    return bb
end
local function changed(before, page, box)
    local x0, y0 = onScreen(page, box.x0, box.y0)
    local x1, y1 = onScreen(page, box.x1, box.y1)
    local n, all = 0, 0
    for y = y0, y1 do
        for x = x0, x1 do
            all = all + 1
            if before:getPixel(x, y):getColor8().a ~= Screen.bb:getPixel(x, y):getColor8().a then n = n + 1 end
        end
    end
    return n / all
end

open()
S.check(S.plugin ~= nil and S.ui.paging ~= nil, "the paper is open")

-- ── 1. A drag that ends beside a line ───────────────────────────────────────
local P = 3
goTo(P)
-- the long row that stands beside the middle of the address: its end is farther from a finger there.
-- (Beside a short one a finger means the end of a longer neighbour, on any page: KOReader goes by the
-- nearest middle of a word. Rows end in the same few words, so one is told by the number in it)
local address, strip = wordOf(P, "harbourpress")
local ax, ay = middle(address)
local function ends(page, r)
    local _w, line = wordOf(page, L(page) .. L(r), true)
    return line[1], line[#line], line
end
local function rowBeside(y)
    local R, off
    for r = 7, 25, 3 do
        local w = ends(P, r)
        local far_from = math.abs((w.y0 + w.y1) / 2 - y)
        if not off or far_from < off then R, off = r, far_from end
    end
    return R
end
local R = rowBeside(ay)
local first, last, line = ends(P, R)
-- a finger's width beside the line's end, still left of the address
local bx, by = ax - 14, (last.y0 + last.y1) / 2
S.check(bx > last.x1 + 4 and bx < address.x0, string.format("the finger rests beside the line, %d points after its end and %d before the address",
    math.floor(bx - last.x1), math.floor(address.x0 - bx)))

setting(false)
local clean = picture()
drag(P, first, bx, by)
local by_itself = selected()
S.check(by_itself:find(row(P, R), 1, true) ~= nil and by_itself:find("harbourpress", 1, true) ~= nil and #by_itself > 6 * #row(P, R),
    "KOReader by itself selects on to the end of the page, the address too: " .. short(by_itself))
S.check(changed(clean, P, strip) > 0.5, "and marks the address")
S.shot("1_off")
lift(P, bx, by)
letGo()

setting(true)
clean = picture()
drag(P, first, bx, by)
S.check(selected() == row(P, R), "with the setting on, the line and nothing else: " .. short(selected()))
S.check(changed(clean, P, line) > 0.5 and changed(clean, P, strip) == 0, "the line is marked, the address is not")
local _f, _l, below = ends(P, R + 2)
S.check(changed(clean, P, below) == 0, "nor is what stands below")
S.shot("1_on")
lift(P, bx, by)
letGo()
-- and to the other side, from a line's last word back to the margin before its first
local download, left_strip = wordOf(P, "Downloaded")
local dx, dy = middle(download)
local Q = rowBeside(dy)
local q_first, q_last = ends(P, Q)
local qx, qy = dx + 12, (q_last.y0 + q_last.y1) / 2
S.check(qx > download.x1 and qx < q_first.x0, "a finger between the other strip and a line's first word")
setting(false)
drag(P, q_last, qx, qy)
S.check(selected():find("harbourpress", 1, true) ~= nil and selected():find("Downloaded", 1, true) ~= nil,
    "KOReader by itself: all to the end of the page and both strips: " .. short(selected()))
lift(P, qx, qy)
letGo()
setting(true)
clean = picture()
drag(P, q_last, qx, qy)
S.check(selected() == row(P, Q) and changed(clean, P, left_strip) == 0, "with the setting on, the line: " .. short(selected()))
lift(P, qx, qy)
letGo()
-- over several lines: from the middle of one, past the address, to the middle of another
local from, to = wordOf(P, L(P) .. L(R - 6), true), wordOf(P, L(P) .. L(R + 5), true)
drag(P, from, middle(to))
local between = selected()
local expected = {}
for r = R - 6, R + 5 do expected[#expected + 1] = row(P, r) end
expected = table.concat(expected, " ")
expected = expected:sub((expected:find(L(P) .. L(R - 6), 1, true)), select(2, expected:find(L(P) .. L(R + 5), 1, true)))
S.check(between == expected, "twelve lines, from word to word: " .. short(between))
lift(P, middle(to))
letGo()

-- ── 2. The address itself ───────────────────────────────────────────────────
touch("hold", P, ax, ay)
S.check(selected() == ADDRESS, "a long press on the address means the address: " .. selected())
lift(P, ax, ay)
letGo()
local number = wordOf(P, tostring(200 + P), true)
touch("hold", P, middle(number))
S.check(selected() == tostring(200 + P), "one on the page's number, the number: " .. selected())
lift(P, middle(number))
letGo()
local studies = wordOf(P, "Studies", true)
drag(P, address, middle(studies))
S.check(selected() == ADDRESS .. " Harbour Studies", "a drag along it stays in it: " .. selected())
lift(P, middle(studies))
letGo()

-- ── 3. A highlight ──────────────────────────────────────────────────────────
local function saved() return S.ui.annotation.annotations end
local function menuHas(text)
    local top = S.top()
    return top and getmetatable(top) == ButtonDialog and table.concat(S.texts(top), " | "):find(text, 1, true) ~= nil
end
clean = picture()
drag(P, first, bx, by)
lift(P, bx, by)
S.check(menuHas("Highlight"), "the finger off: KOReader's highlight menu")
S.tap("Highlight")
S.closeAll()
UIManager:forceRePaint()
S.check(#saved() == 1 and saved()[1].text == row(P, R) and saved()[1].drawer ~= nil, "one highlight, the line's words: "
    .. tostring(saved()[1] and saved()[1].text))
S.check(#saved()[1].pboxes == 1, "of one line")
S.check(changed(clean, P, line) > 0.5 and changed(clean, P, strip) == 0, "it is drawn on the line alone")
S.shot("3_highlight")
S.close()
open()
goTo(P)
S.check(#saved() == 1 and saved()[1].text == row(P, R), "the book closed and opened: the same highlight")
S.check(changed(clean, P, line) > 0.5 and changed(clean, P, strip) == 0, "drawn as before")
-- its end a word further and back, as the arrows of its menu do it
reader:updateHighlight(1, 1, 1)
S.check(saved()[1].text == row(P, R) .. " " .. row(P, R + 1):match("^%S+"), "its end moved by a word: " .. short(saved()[1].text))
reader:updateHighlight(1, 1, -1)
S.check(saved()[1].text == row(P, R), "and back")
reader:deleteHighlight(1)
UIManager:setDirty("all", "full")
UIManager:forceRePaint()
S.check(#saved() == 0 and changed(clean, P, line) == 0, "deleted: nothing of it is left on the page")

-- ── 4. Over the page's end ──────────────────────────────────────────────────
-- from the last line of one page to the first of the next, with KOReader's Select
local function overTheEnd()
    goTo(P)
    local _w, foot = wordOf(P, "page" .. L(P), true)
    drag(P, foot[1], middle(foot[2]))
    lift(P, middle(foot[2]))
    S.tap("Select")
    S.closeAll()
    goTo(P + 1)
    local _v, head = wordOf(P + 1, "page" .. L(P), true)
    drag(P + 1, head[1], middle(head[3]))
    lift(P + 1, middle(head[3]))
    S.tap("Highlight")
    S.closeAll()
    local made = saved()
    return #made == 1 and made[1] or { text = #made .. " highlights" }
end
setting(false)
local far = overTheEnd()
S.check(far.text:find("harbourpress", 1, true) ~= nil and far.text:find("HARBOUR STUDIES", 1, true) ~= nil,
    "KOReader by itself has the address and the title in it: " .. short(far.text))
reader:deleteHighlight(1)
setting(true)
far = overTheEnd()
S.check(far.text == "Whoever brought page" .. L(P) .. " across the water had to pay for page" .. L(P),
    "with the setting on, the sentence as it goes on: " .. short(far.text))
S.check(not far.is_tmp and #S.ui.annotation.annotations == 1, "and one highlight, not the start beside it")
local _a, strip_after = wordOf(P + 1, "harbourpress")
local _t, title_after = wordOf(P + 1, "HARBOUR", true)
local _h, head_after = wordOf(P + 1, "page" .. L(P), true)
local with = picture()
reader:deleteHighlight(1)
UIManager:setDirty("all", "full")
UIManager:forceRePaint()
S.check(changed(with, P + 1, head_after) > 0.2 and changed(with, P + 1, title_after) == 0 and changed(with, P + 1, strip_after) == 0,
    "on the second page it was drawn on the sentence, not on the title nor on the address")

-- ── 5. What is not to change ────────────────────────────────────────────────
local hits = doc:findAllText("harbourpress", true, 5, 100, false)
S.check(type(hits) == "table" and #hits == PAGES - 1, "KOReader's search finds the address on every page that has it: "
    .. tostring(type(hits) == "table" and #hits))
setting(false)
goTo(P)
drag(P, first, bx, by)
lift(P, bx, by)
S.tap("Highlight")
S.closeAll()
local old = saved()[1].text
setting(true)
S.check(saved()[1].text == old and old:find("harbourpress", 1, true) ~= nil, "a highlight KOReader made by itself keeps its words")
S.check(#(S.ui.annotation.annotations) == 1, "and stays where it is")
reader:deleteHighlight(1)

-- ── 6. The page as the AI gets it ───────────────────────────────────────────
local text = FixedPage.rangeText(doc, 1, PAGES)
local margin = {}
for _i, what in ipairs({ "harbourpress", "Harbour Studies 6", "Downloaded" }) do
    if text:find(what, 1, true) then margin[#margin + 1] = what end
end
S.check(#margin == 0, "the AI's text has nothing of the margins (" .. table.concat(margin, ", ") .. ")")
S.check(text:find("203", 1, true) == nil, "nor a page number")
local joined = 0
for n = 1, PAGES - 1 do
    if text:find("page" .. L(n) .. " across the water had to pay for page" .. L(n) .. " as well", 1, true) then joined = joined + 1 end
end
S.check(joined == PAGES - 1, "the sentence goes on over every page's end: " .. joined .. " of " .. PAGES - 1)
local rows_there = 0
for n = 1, PAGES do
    for r = 1, 28 do if text:find(row(n, r), 1, true) then rows_there = rows_there + 1 end end
end
S.check(rows_there == PAGES * 28, "and every line of the paper is there: " .. rows_there .. " of " .. PAGES * 28)

-- ── 7. A page with nothing beside its text ──────────────────────────────────
goTo(PLAIN)
S.check(rawequal(doc:getTextBoxes(PLAIN), doc:getPageTextBoxes(PLAIN)), "a page with nothing beside its text: KOReader's own words")
S.check(not rawequal(doc:getTextBoxes(P), doc:getPageTextBoxes(P)), "(and the others' are ours)")

S.finish()
