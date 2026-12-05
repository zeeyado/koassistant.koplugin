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
