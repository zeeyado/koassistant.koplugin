-- A selection inside a window made longer than one hold can make it (B841;
-- koassistant/ui/selection_extend.lua).
--
-- The maintainer, 2026-12-05: "select across pages not possible, also in
-- popup. how do we solve that? can we implement koreaders select, browse,
-- select feature? ... often what you want to chat about is across a page
-- break in the text widget or footnote", and of the shape: "in koreader, the
-- way this works is you just have select. and it keeps your selection active,
-- and you can scroll and select more, at which point it will select all from
-- where you first pressed select till now, and you can even do it more times
-- ... so i think we better use koreader's way? except select all also makes
-- sense".
--
-- Here: the pure parts, and the wrapper on stand-ins for KOReader's two text
-- widgets (the plain one knows a selection as two character positions, the
-- HTML one a page's words), with the release each of them makes. The real
-- widgets, a real scroll and a real finger are the local real-app scenario's.
--
-- Run: lua tests/unit/test_selection_extend.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local PLUGIN_DIR = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  A selection made longer: Select, Select all")
print(string.rep("=", 50))

local SelectionExtend = require("koassistant.ui.selection_extend")

local function read(path)
    local f = assert(io.open(PLUGIN_DIR .. "/" .. path, "r"))
    local s = f:read("*a")
    f:close()
    return s
end

-- A page's lines as KOReader's page text gives them: words with their boxes
local function page(rows)
    local lines = {}
    for li, row in ipairs(rows) do
        local y0 = (li - 1) * 40
        local line = { x0 = 0, y0 = y0, x1 = 0, y1 = y0 + 40 }
        local x = 0
        for word in row:gmatch("%S+") do
            line[#line + 1] = { word = word, x0 = x, y0 = y0, x1 = x + 10 * #word, y1 = y0 + 40 }
            x = x + 10 * #word + 10
        end
        line.x1 = x
        lines[li] = line
    end
    return lines
end
-- the middle of a word of a page
local function at(lines, li, wi)
    local w = lines[li][wi]
    return { x = math.floor((w.x0 + w.x1) / 2), y = math.floor((w.y0 + w.y1) / 2) }
end

local PAGES = {
    page({ "one two three four", "five six seven eight" }),
    page({ "nine ten eleven twelve", "thirteen fourteen" }),
    page({ "fifteen sixteen seventeen", "eighteen nineteen twenty" }),
}

-- KOReader's HTML text widget, as far as a selection goes: its class keeps
-- the release, an instance holds a page and the hold's two points
local HtmlClass = {}
HtmlClass.__index = HtmlClass
function HtmlClass:onHoldReleaseText(callback, _ges)
    if not callback then return false end
    if not self.hold_start_pos then return false end
    self.released = (self.released or 0) + 1
    callback(self.highlight_text, 100)
    return true
end
function HtmlClass:redrawHighlight() self.redrawn = (self.redrawn or 0) + 1 end
local function htmlWidget()
    local w = setmetatable({ page_number = 1, page_count = #PAGES }, HtmlClass)
    w.document = { openPage = function(_doc, n)
        return { getPageText = function() return PAGES[n] end, close = function() end }
    end }
    -- a hold from one word to another on the page shown, as the widget's own code leaves it
    function w:hold(page_number, l0, w0, l1, w1)
        self.page_number = page_number
        self.page_boxes = PAGES[page_number]
        self.hold_start_pos, self.hold_end_pos = at(self.page_boxes, l0, w0), at(self.page_boxes, l1, w1)
        local words = SelectionExtend.wordsBetween(self.page_boxes, { line = l0, word = w0 }, { line = l1, word = w1 })
        self.highlight_text = table.concat(words, " ")
    end
    return w
end

-- KOReader's plain-text widget the same way: character positions in its whole text
local PlainClass = {}
PlainClass.__index = PlainClass
function PlainClass:onHoldReleaseText(callback, _ges)
    if not callback then return end
    if not self.pending then return false end
    local s, e = self.pending[1], self.pending[2]
    self.pending = nil
    self.highlight_start_idx, self.highlight_end_idx = s, e
    callback(table.concat(self.charlist, "", s, e), 100, s, e, function(i) return i end)
    return true
end
function PlainClass:redrawHighlight() self.redrawn = (self.redrawn or 0) + 1 end
function PlainClass:getNonXtextHighlightRects(a, b, first, last) return { { a = a, b = b, first = first, last = last } } end
local TEXT = "The harbour master keeps a ledger of every lantern that leaves the quay."
local function plainWidget()
    local w = setmetatable({ virtual_line_num = 1, lines_per_page = 2 }, PlainClass)
    w.charlist = {}
    for ch in TEXT:gmatch(".") do w.charlist[#w.charlist + 1] = ch end
    w.vertical_string_list = { { offset = 1 }, { offset = 30 }, { offset = 60 } }
    return w
end
local function span(text, words)
    local s, e = TEXT:find(words, 1, true)
    assert(s, words)
    return s, e
end

TestRunner:test("the pure parts: reading order, and the words of a page between two places", function()
    TestRunner:assertTrue(SelectionExtend.order({ page = 1, line = 2, word = 3 }, { page = 2, line = 1, word = 1 }))
    TestRunner:assertFalse(SelectionExtend.order({ page = 2, line = 1, word = 1 }, { page = 1, line = 9, word = 9 }))
    TestRunner:assertTrue(SelectionExtend.order({ page = 1, line = 1, word = 2 }, { page = 1, line = 1, word = 2 }), "the same word")
    TestRunner:assertFalse(SelectionExtend.order({ page = 1, line = 2, word = 1 }, { page = 1, line = 1, word = 4 }))
    local p = PAGES[1]
    TestRunner:assertEqual(table.concat(SelectionExtend.wordsBetween(p), " "), "one two three four five six seven eight", "a whole page")
    TestRunner:assertEqual(table.concat(SelectionExtend.wordsBetween(p, { line = 1, word = 3 }), " "), "three four five six seven eight", "from a word to the page's end")
    TestRunner:assertEqual(table.concat(SelectionExtend.wordsBetween(p, nil, { line = 2, word = 2 }), " "), "one two three four five six", "from the page's start to a word")
    TestRunner:assertEqual(table.concat(SelectionExtend.wordsBetween(p, { line = 1, word = 4 }, { line = 2, word = 1 }), " "), "four five")
    TestRunner:assertEqual(#SelectionExtend.wordsBetween(nil), 0)
end)

TestRunner:test("Select in an HTML window: the next hold, pages later, gives everything between; the window's own callback gets it", function()
    local w = htmlWidget()
    TestRunner:assertFalse(SelectionExtend.can(w), "nothing selected: nothing to make longer")
    w:hold(1, 1, 3, 1, 4)  -- "three four" on the first page
    TestRunner:assertTrue(SelectionExtend.can(w))
    TestRunner:assertTrue(SelectionExtend.start(w))
    TestRunner:assertTrue(SelectionExtend.started(w))
    TestRunner:assertTrue(rawget(w, "onHoldReleaseText") ~= nil, "the widget's release is wrapped, on this widget alone")
    TestRunner:assertEqual(HtmlClass.onHoldReleaseText ~= rawget(w, "onHoldReleaseText"), true, "KOReader's class is untouched")
    -- the reader scrolls two pages on and holds ONE word
    w:hold(3, 1, 2, 1, 2)  -- "sixteen"
    local got = {}
    w:onHoldReleaseText(function(text, hold_duration) got.text, got.dur = text, hold_duration end, {})
    TestRunner:assertEqual(got.text,
        "three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen",
        "from the first selection, through the page between, to the held word")
    TestRunner:assertTrue(got.dur >= 1000000, "handed over as a long hold: a window reads a short hold on a word as a lookup")
    TestRunner:assertFalse(SelectionExtend.started(w), "one release: nothing is kept")
    TestRunner:assertEqual(rawget(w, "onHoldReleaseText"), nil, "the widget has its own release back")
    -- the part on the page shown is marked: from the page's first word to the held one
    TestRunner:assertEqual(#w.highlight_rects, 1)
    TestRunner:assertEqual(w.highlight_rects[1].x, 0, "from the page's first word")
    TestRunner:assertEqual(w.highlight_rects[1].w, PAGES[3][1][2].x1, "to the held word")
    TestRunner:assertEqual(w.highlight_text, got.text)
    TestRunner:assertEqual(w.redrawn, 1)
    -- a release after that is the widget's own
    w:hold(3, 2, 1, 2, 2)
    w:onHoldReleaseText(function(text) got.text = text end, {})
    TestRunner:assertEqual(got.text, "eighteen nineteen")
end)

TestRunner:test("the new hold may stand BEFORE the first selection, on the same page or an earlier one; and again", function()
    local w = htmlWidget()
    w:hold(2, 2, 1, 2, 2)  -- "thirteen fourteen"
    SelectionExtend.start(w)
    w:hold(1, 2, 3, 2, 3)  -- "seven", a page before
    local got
    w:onHoldReleaseText(function(text) got = text end, {})
    TestRunner:assertEqual(got, "seven eight nine ten eleven twelve thirteen fourteen")
    -- the same page, a word after
    w = htmlWidget()
    w:hold(1, 1, 1, 1, 2)  -- "one two"
    SelectionExtend.start(w)
    w:hold(1, 2, 2, 2, 2)  -- "six"
    w:onHoldReleaseText(function(text) got = text end, {})
    TestRunner:assertEqual(got, "one two three four five six")
    TestRunner:assertEqual(#w.highlight_rects, 2, "both lines marked")
    -- a hold inside the first selection keeps it
    w = htmlWidget()
    w:hold(1, 1, 1, 2, 4)
    SelectionExtend.start(w)
    w:hold(1, 1, 3, 1, 3)
    w:onHoldReleaseText(function(text) got = text end, {})
    TestRunner:assertEqual(got, "one two three four five six seven eight")
    -- Select again on the longer selection needs the widget's own state: a start from the marks alone is refused
    -- (the menu then offers Select only where the widget still holds a hold's two points: it does, the last hold's)
    TestRunner:assertTrue(SelectionExtend.can(w))
end)

TestRunner:test("a hold that selects nothing leaves the start remembered; stop gives the release back", function()
    local w = htmlWidget()
    w:hold(1, 1, 1, 1, 2)
    SelectionExtend.start(w)
    -- a release with no hold before it: the widget's own code calls nobody
    w.hold_start_pos = nil
    local called = false
    TestRunner:assertEqual(w:onHoldReleaseText(function() called = true end, {}), false)
    TestRunner:assertFalse(called)
    TestRunner:assertTrue(SelectionExtend.started(w), "still waiting for the hold that ends it")
    -- no callback at all (an event that only asks): passed through
    TestRunner:assertEqual(w:onHoldReleaseText(nil, {}), false)
    SelectionExtend.stop(w)
    TestRunner:assertFalse(SelectionExtend.started(w))
    TestRunner:assertEqual(rawget(w, "onHoldReleaseText"), nil)
    -- a second start replaces the first
    w:hold(2, 1, 1, 1, 1)
    SelectionExtend.start(w)
    w:hold(2, 1, 2, 1, 2)
    SelectionExtend.start(w)
    w:hold(2, 2, 1, 2, 1)
    local got
    w:onHoldReleaseText(function(text) got = text end, {})
    TestRunner:assertEqual(got, "ten eleven twelve thirteen", "from the second start")
    -- a wrapper another one put on the widget meanwhile is not taken off
    w:hold(1, 1, 1, 1, 1)
    SelectionExtend.start(w)
    local theirs = function() return "theirs" end
    w.onHoldReleaseText = theirs
    SelectionExtend.stop(w)
    TestRunner:assertEqual(rawget(w, "onHoldReleaseText"), theirs)
    -- nothing to start from
    TestRunner:assertFalse(SelectionExtend.start({}))
    TestRunner:assertFalse(SelectionExtend.start(nil))
end)

TestRunner:test("Select in a plain-text window: character positions, one cut of the text", function()
    local w = plainWidget()
    TestRunner:assertFalse(SelectionExtend.can(w))
    local s, e = span(TEXT, "harbour master")
    w.highlight_start_idx, w.highlight_end_idx = s, e
    TestRunner:assertTrue(SelectionExtend.start(w))
    -- lines scrolled, a word further on held
    w.virtual_line_num = 2
    w.pending = { span(TEXT, "lantern") }
    local got = {}
    w:onHoldReleaseText(function(text, dur, a, b, to_source)
        got.text, got.dur, got.a, got.b, got.fn = text, dur, a, b, to_source
    end, {})
    TestRunner:assertEqual(got.text, "harbour master keeps a ledger of every lantern")
    TestRunner:assertEqual(got.a, s)
    TestRunner:assertEqual(got.b, select(2, span(TEXT, "lantern")))
    TestRunner:assertTrue(type(got.fn) == "function" and got.dur >= 1000000)
    -- its mark: the lines the widget shows now, the whole stretch's positions
    TestRunner:assertEqual(w.highlight_start_idx, got.a)
    TestRunner:assertEqual(w.highlight_end_idx, got.b)
    TestRunner:assertEqual(w.highlight_rects[1].first, 2)
    TestRunner:assertEqual(w.highlight_rects[1].last, 3)
    TestRunner:assertEqual(w.redrawn, 1)
    TestRunner:assertFalse(SelectionExtend.started(w))
    -- the new hold before the first
    w = plainWidget()
    w.highlight_start_idx, w.highlight_end_idx = span(TEXT, "the quay")
    SelectionExtend.start(w)
    w.pending = { span(TEXT, "ledger") }
    w:onHoldReleaseText(function(text) got.text = text end, {})
    TestRunner:assertEqual(got.text, "ledger of every lantern that leaves the quay")
end)

TestRunner:test("Select all: the whole text, what stands on the page shown marked", function()
    local w = htmlWidget()
    w.page_number = 2
    TestRunner:assertTrue(SelectionExtend.canAll(w))
    local all = SelectionExtend.all(w)
    TestRunner:assertEqual(all, "one two three four five six seven eight nine ten eleven twelve thirteen fourteen "
        .. "fifteen sixteen seventeen eighteen nineteen twenty", "every page's words")
    TestRunner:assertEqual(#w.highlight_rects, 2, "the page shown: both of its lines")
    TestRunner:assertEqual(w.highlight_rects[2].w, PAGES[2][2][2].x1)
    TestRunner:assertEqual(w.page_boxes, nil, "the widget's own lines are left for its own hold to read")
    TestRunner:assertEqual(w.redrawn, 1)
    -- a start remembered before it is dropped
    w:hold(1, 1, 1, 1, 1)
    SelectionExtend.start(w)
    SelectionExtend.all(w)
    TestRunner:assertFalse(SelectionExtend.started(w))
    -- plain
    local p = plainWidget()
    TestRunner:assertEqual(SelectionExtend.all(p), TEXT)
    TestRunner:assertEqual(p.highlight_start_idx, 1)
    TestRunner:assertEqual(p.highlight_end_idx, #TEXT)
    -- no widget of a known kind
    TestRunner:assertEqual(SelectionExtend.all({}), nil)
    TestRunner:assertFalse(SelectionExtend.canAll(nil))
end)

-- ── The widgets as KOReader's own code drives them ─────────────────────────
-- The maintainer's pass of 2026-12-06: "when you start the second selection,
-- the first disappears", and "when you try to extend a second time, it only
-- extends from the end of the last selection, rather than accumulating". Both
-- come from what KOReader's widgets do at a hold: each works its marks out in
-- `updateHighlight`, from the newest hold's two points alone, at the hold's
-- start, at every move and at the release (and takes every mark off at a
-- scroll). So the stand-ins below do the same, as htmlboxwidget.lua and
-- textboxwidget.lua do it.

local HtmlSelection = require("koassistant.ui.html_selection")

local function sameMarks(a, b)
    if (a == nil) ~= (b == nil) then return false end
    if a == nil then return true end
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i].x ~= b[i].x or a[i].y ~= b[i].y or a[i].w ~= b[i].w or a[i].h ~= b[i].h then return false end
    end
    return true
end

local KOHtml = {}
KOHtml.__index = KOHtml
function KOHtml:updateHighlight()
    self.updates = (self.updates or 0) + 1
    if self.hold_start_pos and self.hold_end_pos then
        if self.page_boxes == nil then self.page_boxes = PAGES[self.page_number] end
        local text, rects = HtmlSelection.select(self.page_boxes, self.hold_start_pos, self.hold_end_pos)
        local changed = not (text == self.highlight_text and sameMarks(rects, self.highlight_rects))
        if changed then self.highlight_rects, self.highlight_text = rects, text end
        return changed
    end
    local changed = self.highlight_rects ~= nil
    self.highlight_rects, self.highlight_text = nil, nil
    return changed
end
function KOHtml:redrawHighlight() self.redrawn = (self.redrawn or 0) + 1 end
function KOHtml:clearHighlight()
    self.hold_start_pos, self.hold_end_pos = nil, nil
    return self:updateHighlight()
end
function KOHtml:onHoldStartText(_arg, ges)
    self.hold_start_pos = ges.pos  -- nil: a hold beside the text
    self.hold_end_pos = self.hold_start_pos
    self.highlight_rects, self.highlight_text = nil, nil
    if not self.hold_start_pos then return false end
    if self:updateHighlight() then self:redrawHighlight() end
    return true
end
function KOHtml:onHoldPanText(_arg, ges)
    if not self.hold_start_pos then return false end
    self.hold_end_pos = ges.pos
    if self:updateHighlight() then self:redrawHighlight() end
    return true
end
function KOHtml:onHoldReleaseText(callback, ges)
    if not callback then return false end
    if not self.hold_start_pos then return false end
    self.hold_end_pos = ges.pos
    if self:updateHighlight() then self:redrawHighlight() end
    if not self.highlight_text then return false end
    callback(self.highlight_text, 100)
    return true
end
function KOHtml:setPageNumber(n)
    if n ~= self.page_number then
        self.page_number = n
        self.page_boxes = nil
        self:clearHighlight()
    end
end
local function koHtml()
    local w = setmetatable({ page_number = 1, page_count = #PAGES }, KOHtml)
    w.document = { openPage = function(_doc, n)
        return { getPageText = function() return PAGES[n] end, close = function() end }
    end }
    -- a finger: down on a word, moved to another, let go there
    function w:down(li, wi) return self:onHoldStartText(nil, { pos = at(PAGES[self.page_number], li, wi) }) end
    function w:move(li, wi) return self:onHoldPanText(nil, { pos = at(PAGES[self.page_number], li, wi) }) end
    function w:up(li, wi, callback) return self:onHoldReleaseText(callback or function() end, { pos = at(PAGES[self.page_number], li, wi) }) end
    return w
end
-- the right edge of a line's mark, and where it starts
local function markEnds(rect) return rect.x, rect.x + rect.w end

TestRunner:test("HTML: while the next hold rests the first selection stays marked and grows to the finger (the first no longer disappears)", function()
    local w = koHtml()
    w:down(1, 1)
    w:move(1, 2)
    w:up(1, 2)  -- "one two"
    TestRunner:assertEqual(w.highlight_text, "one two")
    TestRunner:assertTrue(SelectionExtend.start(w))
    TestRunner:assertTrue(rawget(w, "updateHighlight") ~= nil, "the marks' function is wrapped on this widget alone")
    TestRunner:assertEqual(rawget(KOHtml, "updateHighlight") ~= rawget(w, "updateHighlight"), true)
    -- the finger comes down on "six", a line further: KOReader takes the marks off and marks "six" alone
    local redrawn = w.redrawn or 0
    w:down(2, 2)
    TestRunner:assertEqual(#w.highlight_rects, 2, "both lines are marked while the finger rests")
    local x0, x1 = markEnds(w.highlight_rects[1])
    TestRunner:assertEqual(x0, PAGES[1][1][1].x0, "the first selection's first word is still marked")
    TestRunner:assertEqual(x1, PAGES[1][1][4].x1, "the line to its end")
    x0, x1 = markEnds(w.highlight_rects[2])
    TestRunner:assertEqual(x0, 0)
    TestRunner:assertEqual(x1, PAGES[1][2][2].x1, "up to the word under the finger")
    TestRunner:assertEqual(w.redrawn, redrawn + 1, "drawn once at the hold's start")
    TestRunner:assertEqual(w.highlight_text, "six", "the widget's own text is the hold's: its release decides by it")
    -- the finger moves on: the stretch grows; a move that changes nothing draws nothing (an e-ink screen)
    w:move(2, 4)
    TestRunner:assertEqual(select(2, markEnds(w.highlight_rects[2])), PAGES[1][2][4].x1)
    TestRunner:assertEqual(w.redrawn, redrawn + 2)
    w:move(2, 4)
    TestRunner:assertEqual(w.redrawn, redrawn + 2, "the same place again: nothing drawn")
    -- let go
    local got = {}
    w:up(2, 4, function(text, dur) got.text, got.dur = text, dur end)
    TestRunner:assertEqual(got.text, "one two three four five six seven eight")
    TestRunner:assertTrue(got.dur >= 1000000)
    TestRunner:assertEqual(w.redrawn, redrawn + 2, "what is drawn at the release is what was drawn while the finger rested")
    TestRunner:assertEqual(#w.highlight_rects, 2, "and it stays marked with the menu up")
    TestRunner:assertEqual(w.highlight_text, got.text)
    TestRunner:assertFalse(SelectionExtend.started(w))
    TestRunner:assertEqual(rawget(w, "updateHighlight"), nil, "the widget has its own functions back")
    TestRunner:assertEqual(rawget(w, "onHoldStartText"), nil)
    TestRunner:assertEqual(rawget(w, "onHoldReleaseText"), nil)
end)

TestRunner:test("HTML: Select again keeps everything selected so far, over the pages (a second time no longer starts from the last hold)", function()
    local w = koHtml()
    w:down(1, 3)
    w:up(1, 4)  -- "three four"
    SelectionExtend.start(w)
    w:setPageNumber(2)
    w:down(1, 2)
    local got
    w:up(1, 2, function(text) got = text end)  -- "ten"
    TestRunner:assertEqual(got, "three four five six seven eight nine ten")
    -- the widget itself knows the last hold alone: "ten"
    TestRunner:assertTrue(SelectionExtend.can(w))
    TestRunner:assertTrue(SelectionExtend.start(w), "Select again")
    w:setPageNumber(3)
    -- the page between and the pages after: what is selected so far is marked wherever it is shown
    TestRunner:assertEqual(w.highlight_rects, nil, "nothing of it on the third page yet")
    w:setPageNumber(2)
    TestRunner:assertEqual(#w.highlight_rects, 1, "back on the second page: its part is marked again")
    TestRunner:assertEqual(select(2, markEnds(w.highlight_rects[1])), PAGES[2][1][2].x1, "to the word it ends with")
    w:setPageNumber(1)
    TestRunner:assertEqual(#w.highlight_rects, 2, "and on the first page, from its first word on")
    TestRunner:assertEqual((markEnds(w.highlight_rects[1])), PAGES[1][1][3].x0)
    w:setPageNumber(3)
    w:down(2, 1)  -- "eighteen"
    TestRunner:assertEqual(#w.highlight_rects, 2, "while the finger rests: the page from its top to the word")
    TestRunner:assertEqual((markEnds(w.highlight_rects[1])), 0)
    w:up(2, 1, function(text) got = text end)
    TestRunner:assertEqual(got, "three four five six seven eight nine ten eleven twelve thirteen fourteen "
        .. "fifteen sixteen seventeen eighteen", "from the FIRST selection's first word to the word held last")
    -- and a third time, back before everything
    SelectionExtend.start(w)
    w:setPageNumber(1)
    w:down(1, 1)
    w:up(1, 1, function(text) got = text end)
    TestRunner:assertEqual(got, "one two three four five six seven eight nine ten eleven twelve thirteen fourteen "
        .. "fifteen sixteen seventeen eighteen")
    -- a hold of the reader's own after that (no Select) is a new selection: a Select then starts from it alone
    w:down(1, 2)
    w:up(1, 2, function(text) got = text end)
    TestRunner:assertEqual(got, "two")
    SelectionExtend.start(w)
    w:down(1, 4)
    w:up(1, 4, function(text) got = text end)
    TestRunner:assertEqual(got, "two three four", "the longer stretch of before is not taken up again")
end)

TestRunner:test("HTML: a hold beside the text, a scroll and KOReader's own clear leave the remembered selection marked", function()
    local w = koHtml()
    w:down(1, 2)
    w:up(1, 3)  -- "two three"
    SelectionExtend.start(w)
    -- a finger beside the text: KOReader takes the marks off and works none out
    TestRunner:assertEqual(w:onHoldStartText(nil, { pos = nil }), false)
    TestRunner:assertEqual(#w.highlight_rects, 1, "still marked")
    TestRunner:assertEqual((markEnds(w.highlight_rects[1])), PAGES[1][1][2].x0)
    local called = false
    TestRunner:assertEqual(w:onHoldReleaseText(function() called = true end, { pos = { x = 0, y = 0 } }), false)
    TestRunner:assertFalse(called, "nothing was selected: the window is not asked")
    TestRunner:assertTrue(SelectionExtend.started(w), "and the start stays remembered")
    -- KOReader's own clear (a window clears its mark when a menu closes): the remembered selection is drawn again
    w:clearHighlight()
    TestRunner:assertEqual(#w.highlight_rects, 1)
    -- stop: everything is the widget's own again, and a clear clears
    SelectionExtend.stop(w)
    w:clearHighlight()
    TestRunner:assertEqual(w.highlight_rects, nil)
end)

-- KOReader's plain-text widget: a range of characters, its marks worked out
-- for the lines it shows (ten characters to a line here, two lines on screen)
local KOPlain = {}
KOPlain.__index = KOPlain
local LINE = 10
function KOPlain:rectsFor(a, b, first, last)
    local rects = {}
    for line = first, last do
        local s, e = math.max(a, (line - 1) * LINE + 1), math.min(b, line * LINE)
        if s <= e then
            rects[#rects + 1] = { x = s - (line - 1) * LINE - 1, y = (line - self.virtual_line_num) * 20, w = e - s + 1, h = 20 }
        end
    end
    return rects
end
KOPlain.getNonXtextHighlightRects = KOPlain.rectsFor
function KOPlain:updateHighlight()
    if not self.hold_start_pos or not self.hold_end_pos then
        local changed = self.highlight_start_idx ~= nil or self.highlight_end_idx ~= nil
        self.highlight_start_idx, self.highlight_end_idx = nil, nil
        self.highlight_start_line, self.highlight_end_line, self.highlight_rects = nil, nil, nil
        return changed
    end
    -- (a point = { s, e }: the word under it; nil = no text there)
    local p, q = self.hold_start_pos, self.hold_end_pos
    local s, e
    if p.s and q.s then s, e = math.min(p.s, q.s), math.max(p.e, q.e) end
    local l0, l1 = self.virtual_line_num, self.virtual_line_num + self.lines_per_page - 1
    if s == self.highlight_start_idx and e == self.highlight_end_idx
            and l0 == self.highlight_start_line and l1 == self.highlight_end_line then
        return false
    end
    self.highlight_start_idx, self.highlight_end_idx = s, e
    self.highlight_start_line, self.highlight_end_line = l0, l1
    self.highlight_rects = s and self:rectsFor(s, e, l0, l1) or nil
    return true
end
function KOPlain:redrawHighlight() self.redrawn = (self.redrawn or 0) + 1 end
function KOPlain:clearHighlight()
    self.hold_start_pos, self.hold_end_pos = nil, nil
    return self:updateHighlight()
end
function KOPlain:onHoldStartText(_arg, ges)
    self.hold_start_pos, self.hold_end_pos = ges.pos, ges.pos
    if self:updateHighlight() then self:redrawHighlight() end
    if not self.hold_start_pos then return false end
    return true
end
function KOPlain:onHoldReleaseText(callback, ges)
    if not callback then return end
    if not self.hold_start_pos then return false end
    self.hold_end_pos = ges.pos
    if self:updateHighlight() then self:redrawHighlight() end
    self.hold_start_pos, self.hold_end_pos = nil, nil
    if self.highlight_start_idx == nil then return false end
    local s, e = self.highlight_start_idx, self.highlight_end_idx
    callback(table.concat(self.charlist, "", s, e), 100, s, e, function(i) return i end)
    return true
end
function KOPlain:scrollTo(line)  -- _updateLayout: the marks are worked out again for the lines shown
    self.virtual_line_num = line
    self:updateHighlight()
end
local function koPlain()
    local w = setmetatable({ virtual_line_num = 1, lines_per_page = 2 }, KOPlain)
    w.charlist = {}
    for ch in TEXT:gmatch(".") do w.charlist[#w.charlist + 1] = ch end
    w.vertical_string_list = {}
    for i = 1, math.ceil(#TEXT / LINE) do w.vertical_string_list[i] = { offset = (i - 1) * LINE + 1 } end
    function w:word(words)
        local s, e = span(TEXT, words)
        return { s = s, e = e }
    end
    function w:hold(words, callback)
        self:onHoldStartText(nil, { pos = self:word(words) })
        return self:onHoldReleaseText(callback or function() end, { pos = self:word(words) })
    end
    return w
end

TestRunner:test("plain text: the first selection stays marked while the next hold rests, over a scroll, and a second Select keeps it all", function()
    local w = koPlain()
    w:hold("harbour")  -- characters 5 to 11, on the first two lines
    local s0 = span(TEXT, "harbour")
    TestRunner:assertEqual(w.highlight_start_idx, s0)
    TestRunner:assertTrue(SelectionExtend.start(w))
    -- the finger comes down on "keeps": KOReader marks "keeps" alone
    w:onHoldStartText(nil, { pos = w:word("keeps") })
    TestRunner:assertEqual(w.highlight_start_idx, s0, "the range drawn starts at the first selection")
    TestRunner:assertEqual(w.highlight_end_idx, select(2, span(TEXT, "keeps")), "and ends at the word under the finger")
    TestRunner:assertEqual(w.highlight_rects[1].x, s0 - 1, "the first selection's first letter is marked")
    local got = {}
    w:onHoldReleaseText(function(text, dur, a, b) got.text, got.dur, got.a, got.b = text, dur, a, b end, { pos = w:word("keeps") })
    TestRunner:assertEqual(got.text, "harbour master keeps")
    TestRunner:assertTrue(got.dur >= 1000000)
    TestRunner:assertEqual(got.a, s0)
    TestRunner:assertFalse(SelectionExtend.started(w))
    TestRunner:assertEqual(rawget(w, "updateHighlight"), nil)
    -- Select again, a scroll, a third hold: from the first selection still
    TestRunner:assertTrue(SelectionExtend.start(w))
    w:scrollTo(4)
    TestRunner:assertEqual(w.highlight_start_idx, s0, "a scroll takes KOReader's marks off: the remembered range is kept")
    TestRunner:assertEqual(w.highlight_rects, nil, "none of it stands on the lines shown now")
    w:scrollTo(2)
    TestRunner:assertEqual(#w.highlight_rects, 2, "its part on the two lines shown is marked")
    TestRunner:assertEqual(w.highlight_rects[1].y, 0)
    TestRunner:assertEqual(w.highlight_rects[2].w, 4, "to its last letter")
    w:scrollTo(6)
    w:onHoldStartText(nil, { pos = w:word("leaves") })
    TestRunner:assertTrue(#w.highlight_rects >= 1, "while the finger rests: the lines shown, up to the word")
    TestRunner:assertEqual(w.highlight_rects[1].x, 0, "from the line's first letter")
    w:onHoldReleaseText(function(text) got.text = text end, { pos = w:word("leaves") })
    TestRunner:assertEqual(got.text, "harbour master keeps a ledger of every lantern that leaves")
    -- a finger on no text while a start is remembered: the window is not asked, the start stays
    SelectionExtend.start(w)
    local called = false
    w:onHoldStartText(nil, { pos = {} })
    TestRunner:assertEqual(w.highlight_start_idx, s0, "the remembered range is still what is marked")
    w:onHoldReleaseText(function() called = true end, { pos = {} })
    TestRunner:assertFalse(called)
    TestRunner:assertTrue(SelectionExtend.started(w))
    SelectionExtend.stop(w)
    TestRunner:assertEqual(rawget(w, "updateHighlight"), nil)
    TestRunner:assertEqual(rawget(w, "onHoldReleaseText"), nil)
end)

TestRunner:test("what stands around a selection: the words right before it and right after it (a word the text holds twice)", function()
    -- HTML: a word held on the first page's second line
    local w = koHtml()
    w:down(2, 2)
    w:up(2, 2)  -- "six"
    local near = SelectionExtend.around(w)
    TestRunner:assertEqual(near.before, "one two three four five", "the page's words before it")
    TestRunner:assertEqual(near.after, "seven eight", "and after it, to the page's end")
    TestRunner:assertEqual(SelectionExtend.around(w, 2).before, "four five", "as many words as asked for")
    -- at the page's first word: nothing before
    w = koHtml()
    w:down(1, 1)
    w:up(1, 2)  -- "one two"
    near = SelectionExtend.around(w)
    TestRunner:assertEqual(near.before, "")
    TestRunner:assertEqual(near.after, "three four five six seven eight")
    -- a selection made longer over the pages: around ALL of it, not around the last hold
    TestRunner:assertTrue(SelectionExtend.start(w))
    w:setPageNumber(2)
    w:down(1, 2)
    local got
    w:up(1, 2, function(text) got = text end)
    TestRunner:assertTrue(got:find("^one two") ~= nil and #got > 20, "the longer selection (" .. tostring(got) .. ")")
    near = SelectionExtend.around(w)
    TestRunner:assertEqual(near.before, "", "its start is the first page's first word")
    local page2 = SelectionExtend.wordsBetween(PAGES[2], { line = 1, word = 3 }, nil)
    TestRunner:assertEqual(near.after, table.concat(page2, " "), "what follows its end on the page it ends on")
    -- plain text: the characters each way, whole words
    local p = koPlain()
    p:hold("harbour")
    local s0, e0 = span(TEXT, "harbour")
    near = SelectionExtend.around(p)
    TestRunner:assertEqual(near.before, TEXT:sub(1, s0 - 1), "from the text's start: nothing is cut")
    TestRunner:assertTrue(TEXT:sub(e0 + 1, e0 + #near.after) == near.after and #near.after > 10, "the text right after it")
    TestRunner:assertTrue(near.after:sub(-1) ~= " ", "ending with a whole word")
    -- no selection, no widget of a known kind
    TestRunner:assertEqual(SelectionExtend.around(koHtml()), nil)
    TestRunner:assertEqual(SelectionExtend.around(koPlain()), nil)
    TestRunner:assertEqual(SelectionExtend.around({}), nil)
    TestRunner:assertEqual(SelectionExtend.around(nil), nil)
end)

TestRunner:test("the joins: two stretches of a page's words, two lists of marks", function()
    local a = { first = { page = 1, line = 1, word = 3 }, last = { page = 1, line = 2, word = 1 } }
    local b = { first = { page = 2, line = 1, word = 1 }, last = { page = 2, line = 1, word = 2 } }
    local j = SelectionExtend.join(a, b)
    TestRunner:assertEqual(j.first, a.first)
    TestRunner:assertEqual(j.last, b.last)
    j = SelectionExtend.join(b, a)
    TestRunner:assertEqual(j.first, a.first, "whichever comes first in the text")
    TestRunner:assertEqual(j.last, b.last)
    local inside = { first = { page = 1, line = 1, word = 4 }, last = { page = 1, line = 1, word = 4 } }
    j = SelectionExtend.join(a, inside)
    TestRunner:assertEqual(j.first, a.first, "a stretch inside the other changes nothing")
    TestRunner:assertEqual(j.last, a.last)
    TestRunner:assertEqual(SelectionExtend.join(nil, a), a)
    TestRunner:assertEqual(SelectionExtend.join(a, nil), a)
    TestRunner:assertTrue(SelectionExtend.sameRects(nil, nil))
    TestRunner:assertTrue(SelectionExtend.sameRects(nil, {}))
    TestRunner:assertTrue(SelectionExtend.sameRects({ { x = 1, y = 2, w = 3, h = 4 } }, { { x = 1, y = 2, w = 3, h = 4 } }))
    TestRunner:assertFalse(SelectionExtend.sameRects({ { x = 1, y = 2, w = 3, h = 4 } }, { { x = 1, y = 2, w = 5, h = 4 } }))
    TestRunner:assertFalse(SelectionExtend.sameRects({ { x = 1, y = 2, w = 3, h = 4 } }, nil))
end)

TestRunner:test("the wiring: every window's menu gets the widget, and the two rows stand first", function()
    local viewer = read("koassistant/ui/chatgptviewer.lua")
    local b0 = assert(viewer:find("function ChatGPTViewer.buildTextSelectionPopup(text, opts)", 1, true))
    local b1 = assert(viewer:find("\nfunction ChatGPTViewer.appendSnippetToNotebook", b0, true))
    local body = viewer:sub(b0, b1)
    TestRunner:assertTrue(body:find('text = _("Select"),', 1, true) ~= nil)
    TestRunner:assertTrue(body:find('text = _("Select all"),', 1, true) ~= nil)
    TestRunner:assertTrue(body:find("if SelectionExtend.start(inner) then", 1, true) ~= nil)
    TestRunner:assertTrue(body:find("local all = SelectionExtend.all(inner)", 1, true) ~= nil)
    -- Select closes the menu and leaves the mark; Select all opens the menu again on everything, without the two rows
    TestRunner:assertTrue(body:find("again.all_selected = true\n          ChatGPTViewer.buildTextSelectionPopup(all, again)", 1, true) ~= nil)
    TestRunner:assertTrue(body:find("if inner and not opts.all_selected and SelectionExtend.canAll(inner) then", 1, true) ~= nil)
    TestRunner:assertTrue(body:find("if select_row then buttons[1] = select_row end", 1, true) ~= nil, "a row of their own, first")
    -- the callers: the chat window (and the Minimal Popup through it), KOReader's three windows, the X-Ray browser, the quiz
    local main = read("main.lua")
    local _a, in_main = main:gsub("\n%s+text_widget = [%w_]+%([%w_]*%),\n", "")
    TestRunner:assertEqual(in_main, 3, "KOReader's text viewer, lookup window and footnote popup")
    TestRunner:assertTrue(viewer:find("text_widget = (elsewhere and elsewhere.widget) or (not elsewhere and self:_selectionWidget() or nil),", 1, true) ~= nil)
    TestRunner:assertTrue(read("koassistant/xray/xray_browser.lua"):find("        text_widget = text_widget(),\n", 1, true) ~= nil)
    TestRunner:assertTrue(read("koassistant/quiz/quiz_viewer.lua"):find("text_widget = self._html_widget and self._html_widget.htmlbox_widget or nil,", 1, true) ~= nil)
    local popup = read("koassistant/ui/minimal_popup.lua")
    TestRunner:assertTrue(popup:find("Viewer.selectionBoxes(inner), inner)", 1, true) ~= nil, "the popup hands its widget over with a selection")
    TestRunner:assertTrue(popup:find("{ clear_highlight = clear_highlight, boxes = boxes, widget = widget })", 1, true) ~= nil)
    -- every caller of the menu hands one (the count of the callers, with test_window_selection.lua)
    local callers = 0
    for _i, path in ipairs({ "main.lua", "koassistant/ui/chatgptviewer.lua", "koassistant/xray/xray_browser.lua", "koassistant/quiz/quiz_viewer.lua" }) do
        local src = read(path)
        local _b, n = src:gsub("ChatGPTViewer%.buildTextSelectionPopup%(text, {", "")
        local _c, with = src:gsub("\n%s+text_widget = ", "")
        callers = callers + n
        TestRunner:assertEqual(with, n, path .. ": each call hands the text widget")
    end
    TestRunner:assertEqual(callers, 6)
end)

return TestRunner:summary()
