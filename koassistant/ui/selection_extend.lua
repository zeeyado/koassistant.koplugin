--[[--
A selection inside a window made longer than one hold can make it (B841).

A window's text is selected with one hold: a finger held on a word and
dragged to another on the same screen of the window. What a reader wants to
ask about often runs over the window's page break, and sometimes it is all of
it. Two rows of the selection menu:

    Select       KOReader's own word and way for the book's page: the
                 selection stays, the reader scrolls the window and holds a
                 word (or drags over some), and the menu opens again on
                 everything from the first selection to that word. Again and
                 again, if they like: each Select keeps everything selected
                 so far.
    Select all   the window's whole text, the menu again.

Both work on the widget that draws the text and its selection, KOReader's two
(the plain-text one, which knows a selection as two character positions in
its whole text, and the HTML one, which knows a page's words), so every window
with a selection menu has them and no window builds them itself.

`start(inner)` remembers the selection the widget shows and, until the next
hold that selects, wraps two functions of THAT widget (and, on the HTML one,
the hold's start, which takes the marks off before it knows whether the hold
is on its text):

    updateHighlight     the function both widgets work out their marks in, at
                        every step of a hold and at every scroll. KOReader
                        marks the newest hold alone there (a hold's start
                        took the remembered selection's mark off, and a
                        scroll takes every mark off); the wrapper lets it,
                        then marks the remembered selection, and with a hold
                        under way everything from it to the finger, on the
                        page or the lines shown. So the selection is seen to
                        stay, and to grow while the finger rests.
    onHoldReleaseText   the release hands the window's own callback the
                        joined text, as a long hold (a window reads a short
                        hold on a word as a lookup), so whatever the window
                        does with a selection it does with the longer one.

After that release the widget has its own functions back and shows the longer
selection; a Select tapped then starts from all of it (the HTML widget itself
only knows its last hold's two points: the stretch is kept beside them).
Nothing of KOReader's classes is changed.

Pure: `order`, `wordsBetween`, `join`, `sameRects`. The rest reads and marks a
widget.

@module koassistant.ui.selection_extend
]]

local SelectionExtend = {}

-- A hold long enough for every window to read it as "the menu, not a lookup"
local function longHold()
    local ok, time = pcall(require, "ui/time")
    return ok and time and time.s and time.s(10) or 10000000
end

local function isHtml(inner)
    return type(inner) == "table" and inner.document ~= nil and inner.page_number ~= nil
end

-- (its `charlist` is a table of characters, or, with KOReader's text shaping
-- on, the shaped text itself: both have a length and both are cut by position)
local function isPlain(inner)
    return type(inner) == "table" and inner.charlist ~= nil and inner.vertical_string_list ~= nil
end

--- Whether two places in an HTML text are in reading order: { page, line, word }
function SelectionExtend.order(a, b)
    if a.page ~= b.page then return a.page < b.page end
    if a.line ~= b.line then return a.line < b.line end
    return a.word <= b.word
end

--- The words of a page's lines from one place to another, in the order the
--- page holds them. `from` / `to` = { line, word }; nil = from the page's
--- first word, to its last. Pure.
--- @return table words
function SelectionExtend.wordsBetween(lines, from, to)
    local out = {}
    for li, line in ipairs(lines or {}) do
        local before = from and li < from.line
        local after = to and li > to.line
        if not before and not after then
            for wi, word in ipairs(line) do
                if type(word) == "table" and type(word.word) == "string" then
                    local skip = (from and li == from.line and wi < from.word)
                        or (to and li == to.line and wi > to.word)
                    if not skip then out[#out + 1] = word.word end
                end
            end
        end
    end
    return out
end

--- The stretch that holds two stretches of an HTML text ({ first, last },
--- each a place): from the earlier start to the later end. Pure.
function SelectionExtend.join(a, b)
    if not a then return b end
    if not b then return a end
    local first = SelectionExtend.order(a.first, b.first) and a.first or b.first
    local last = SelectionExtend.order(b.last, a.last) and a.last or b.last
    return { first = first, last = last }
end

--- Whether two lists of marks draw the same thing. Pure.
function SelectionExtend.sameRects(a, b)
    local na, nb = type(a) == "table" and #a or 0, type(b) == "table" and #b or 0
    if na ~= nb then return false end
    for i = 1, na do
        local p, q = a[i], b[i]
        if p.x ~= q.x or p.y ~= q.y or p.w ~= q.w or p.h ~= q.h then return false end
    end
    return true
end

-- ── The HTML widget: a page's words ─────────────────────────────────────────

-- The lines of a page of an HTML widget, as KOReader reads them
local function pageLines(inner, page_number)
    if page_number == inner.page_number and type(inner.page_boxes) == "table" then return inner.page_boxes end
    local ok, lines = pcall(function()
        local page = inner.document:openPage(page_number)
        local got = page:getPageText()
        page:close()
        return got
    end)
    return ok and type(lines) == "table" and lines or {}
end

-- The two ends of the hold an HTML widget holds, as places on its page. A
-- place keeps its page's lines as the widget had them: its line and its word
-- are counted in those.
local function htmlEnds(inner)
    local lines, a, b = inner.page_boxes, inner.hold_start_pos, inner.hold_end_pos
    if not (type(lines) == "table" and #lines > 0 and a and b) then return nil end
    local HtmlSelection = require("koassistant.ui.html_selection")
    local l0, w0 = HtmlSelection.wordAt(lines, a)
    local l1, w1 = HtmlSelection.wordAt(lines, b)
    if not (l0 and w0 and l1 and w1) then return nil end
    local first = { page = inner.page_number, line = l0, word = w0, lines = lines }
    local last = { page = inner.page_number, line = l1, word = w1, lines = lines }
    if not SelectionExtend.order(first, last) then first, last = last, first end
    return first, last
end

-- The lines one end of a stretch counts in, for a page of the widget
local function linesFor(inner, stretch, page)
    if page == stretch.first.page and stretch.first.lines then return stretch.first.lines end
    if page == stretch.last.page and stretch.last.lines then return stretch.last.lines end
    return pageLines(inner, page)
end

-- The words of a stretch, over the widget's pages
local function htmlText(inner, stretch)
    local first, last = stretch.first, stretch.last
    local words = {}
    for page = first.page, last.page do
        local got = SelectionExtend.wordsBetween(linesFor(inner, stretch, page),
            page == first.page and first or nil, page == last.page and last or nil)
        for _i, w in ipairs(got) do words[#words + 1] = w end
    end
    return table.concat(words, " ")
end

-- The marks of the part of a stretch that stands on the page the widget
-- shows (nil when none of it does)
local function htmlRects(inner, stretch)
    local page = inner.page_number
    local first, last = stretch.first, stretch.last
    if first.page > page or last.page < page then return nil end
    -- (the page's own lines where the widget has read them: a hold on it)
    local lines = type(inner.page_boxes) == "table" and #inner.page_boxes > 0 and inner.page_boxes
        or linesFor(inner, stretch, page)
    if type(lines) ~= "table" or #lines == 0 then return nil end
    local l0, w0 = 1, 1
    if first.page == page then l0, w0 = first.line, first.word end
    local l1 = #lines
    local w1 = #lines[l1]
    if last.page == page then l1, w1 = last.line, last.word end
    local _text, rects = require("koassistant.ui.html_selection").between(lines, l0, w0, l1, w1)
    if type(rects) ~= "table" or #rects == 0 then return nil end
    local ok, Geom = pcall(require, "ui/geometry")
    if ok and Geom and Geom.new then
        for i, r in ipairs(rects) do rects[i] = Geom:new(r) end
    end
    return rects
end

-- ── The plain-text widget: character positions ──────────────────────────────

-- Mark the part of a stretch of characters that stands on the lines a
-- plain-text widget shows
local function markPlain(inner, a, b)
    local lines = inner.vertical_string_list
    local first = inner.virtual_line_num or 1
    local last = math.min(first + (inner.lines_per_page or 1) - 1, #lines)
    inner.highlight_start_idx, inner.highlight_end_idx = a, b
    inner.highlight_start_line, inner.highlight_end_line = first, last
    local ok, rects = pcall(function()
        if inner.use_xtext then
            -- (a line scrolled into view is shaped when it is drawn, which
            -- comes after its marks are worked out: shape it now)
            if type(inner._shapeLine) == "function" then
                for i = first, last do
                    if lines[i] then inner:_shapeLine(lines[i]) end
                end
            end
            return inner:getXtextHighlightRects(a, b, first, last)
        end
        return inner:getNonXtextHighlightRects(a, b, first, last)
    end)
    inner.highlight_rects = ok and type(rects) == "table" and #rects > 0 and rects or nil
end

local function plainText(inner, a, b)
    return inner._xtext and inner._xtext:getText(a, b) or table.concat(inner.charlist, "", a, b)
end

local function redraw(inner)
    if type(inner.redrawHighlight) == "function" then pcall(inner.redrawHighlight, inner) end
end

-- ── The two rows ────────────────────────────────────────────────────────────

--- Whether the widget shows a selection that can be made longer
function SelectionExtend.can(inner)
    if isPlain(inner) then
        return inner.highlight_start_idx ~= nil and inner.highlight_end_idx ~= nil
    elseif isHtml(inner) then
        return inner.hold_start_pos ~= nil and inner.hold_end_pos ~= nil and type(inner.page_boxes) == "table"
    end
    return false
end

--- Whether the widget is one whose whole text can be selected
function SelectionExtend.canAll(inner)
    return isPlain(inner) or isHtml(inner)
end

--- Forget a start that was remembered and give the widget its own functions back
function SelectionExtend.stop(inner)
    if type(inner) ~= "table" then return end
    local state = rawget(inner, "_koassistant_select")
    if not state then return end
    inner._koassistant_select = nil
    -- (only where the wrapper is still the one on the widget)
    if rawget(inner, "onHoldReleaseText") == state.wrapper then
        inner.onHoldReleaseText = state.prior
    end
    if state.update and rawget(inner, "updateHighlight") == state.update then
        inner.updateHighlight = state.prior_update
    end
    if state.hold_start and rawget(inner, "onHoldStartText") == state.hold_start then
        inner.onHoldStartText = state.prior_start
    end
end

--- Whether a start is remembered on this widget
function SelectionExtend.started(inner)
    return type(inner) == "table" and rawget(inner, "_koassistant_select") ~= nil
end

-- The widget's marks worked out while a start is remembered, HTML: KOReader's
-- own for the hold (it judges whether they changed against the hold's own
-- marks, so those are put back for it), then the remembered selection, and
-- with a hold that selects something everything from it to there
local function htmlUpdate(state, own)
    return function(self)
        if rawget(self, "_koassistant_select") ~= state then return own(self) end
        local shown = self.highlight_rects
        if self.hold_start_pos == nil or state.hold ~= self.hold_start_pos then
            -- a new hold, or none: nothing of its own is marked yet
            state.hold, state.own_rects, state.own_text = self.hold_start_pos, nil, nil
        end
        self.highlight_rects, self.highlight_text = state.own_rects, state.own_text
        own(self)
        state.own_rects, state.own_text = self.highlight_rects, self.highlight_text
        local stretch = state.stretch
        if self.hold_start_pos and state.own_text then
            local first, last = htmlEnds(self)
            if first then stretch = SelectionExtend.join(stretch, { first = first, last = last }) end
        end
        local ok, rects = pcall(htmlRects, self, stretch)
        self.highlight_rects = ok and rects or nil
        return not SelectionExtend.sameRects(shown, self.highlight_rects)
    end
end

-- The same for the plain-text widget, whose marks are a range of characters
local function plainUpdate(state, own)
    return function(self)
        if rawget(self, "_koassistant_select") ~= state then return own(self) end
        -- (KOReader's own search marks its finds here while no finger is down)
        if self.search_term and not self.hold_start_pos then return own(self) end
        local shown = self.highlight_rects
        if self.hold_start_pos == nil or state.hold ~= self.hold_start_pos then
            state.hold, state.own = self.hold_start_pos, nil
        end
        local mine = state.own
        self.highlight_start_idx, self.highlight_end_idx = mine and mine.a or nil, mine and mine.b or nil
        self.highlight_start_line, self.highlight_end_line = mine and mine.l0 or nil, mine and mine.l1 or nil
        own(self)
        if self.highlight_start_idx and self.highlight_end_idx then
            state.own = { a = self.highlight_start_idx, b = self.highlight_end_idx,
                l0 = self.highlight_start_line, l1 = self.highlight_end_line }
        else
            state.own = nil
        end
        local a, b = state.a, state.b
        if self.hold_start_pos and state.own then
            a, b = math.min(a, state.own.a), math.max(b, state.own.b)
        end
        markPlain(self, a, b)
        return not SelectionExtend.sameRects(shown, self.highlight_rects)
    end
end

--- "Select": remember the selection the widget shows as one end. The next
--- hold on this widget that selects something hands the window's own callback
--- everything from the remembered selection to the new one, whichever comes
--- first in the text. Until then the remembered selection stays marked
--- wherever it is on screen, and grows to the finger while a hold rests.
--- @return boolean started
function SelectionExtend.start(inner)
    if not SelectionExtend.can(inner) then return false end
    SelectionExtend.stop(inner)
    local own = inner.onHoldReleaseText
    if type(own) ~= "function" then return false end
    local state = { prior = rawget(inner, "onHoldReleaseText"), prior_update = rawget(inner, "updateHighlight") }
    local html = not isPlain(inner)
    if html then
        -- everything selected so far, where the last release here was one
        -- that made the selection longer (the widget's own two points are
        -- that release's alone)
        local kept = rawget(inner, "_koassistant_stretch")
        if kept and kept.hold ~= nil and kept.hold == inner.hold_start_pos then
            state.stretch = kept.stretch
        else
            local first, last = htmlEnds(inner)
            if not first then return false end
            state.stretch = { first = first, last = last }
        end
        state.hold, state.own_rects, state.own_text = inner.hold_start_pos, inner.highlight_rects, inner.highlight_text
    else
        state.a, state.b = inner.highlight_start_idx, inner.highlight_end_idx
    end
    inner._koassistant_stretch = nil

    state.wrapper = function(self, callback, ges)
        if not callback then return own(self, callback, ges) end
        return own(self, function(text, hold_duration, start_idx, end_idx, to_source)
            if rawget(self, "_koassistant_select") ~= state then
                return callback(text, hold_duration, start_idx, end_idx, to_source)
            end
            local ok, joined, a, b = pcall(function()
                if html then
                    local first, last = htmlEnds(self)
                    if not first then return nil end
                    local stretch = SelectionExtend.join(state.stretch, { first = first, last = last })
                    local all = htmlText(self, stretch)
                    if all == "" then return nil end
                    local shown = self.highlight_rects
                    self.highlight_rects, self.highlight_text = htmlRects(self, stretch), all
                    self._koassistant_stretch = { stretch = stretch, hold = self.hold_start_pos }
                    if not SelectionExtend.sameRects(shown, self.highlight_rects) then redraw(self) end
                    return all
                end
                -- (with the marks' function wrapped the widget's range is the
                -- joined one already; without it, it is the hold's own)
                if not (start_idx and end_idx) then return nil end
                if state.update and not state.own then return false end
                local from, to = math.min(state.a, start_idx), math.max(state.b, end_idx)
                if from ~= self.highlight_start_idx or to ~= self.highlight_end_idx then
                    markPlain(self, from, to)
                    redraw(self)
                end
                return plainText(self, from, to), from, to
            end)
            -- a hold on no text, with the remembered selection still marked:
            -- nothing new was selected, the start stays remembered
            if ok and joined == false then return end
            SelectionExtend.stop(self)
            if not (ok and type(joined) == "string" and joined ~= "") then
                return callback(text, hold_duration, start_idx, end_idx, to_source)
            end
            return callback(joined, longHold(), a or start_idx, b or end_idx, to_source)
        end, ges)
    end
    inner._koassistant_select = state
    inner.onHoldReleaseText = state.wrapper
    -- (a KOReader whose widget works its marks out elsewhere keeps the
    -- release alone: the selection is joined all the same, only not drawn
    -- while the next hold is under way)
    local own_update = inner.updateHighlight
    if type(own_update) == "function" then
        state.update = html and htmlUpdate(state, own_update) or plainUpdate(state, own_update)
        inner.updateHighlight = state.update
        -- The HTML widget takes its marks off at a hold's start before it
        -- knows whether the hold is on its text, and works none out for one
        -- that is not: the remembered selection is marked again
        local own_start = inner.onHoldStartText
        if html and type(own_start) == "function" then
            state.prior_start = rawget(inner, "onHoldStartText")
            state.hold_start = function(self, arg, ges)
                local taken = own_start(self, arg, ges)
                if rawget(self, "_koassistant_select") == state and not self.hold_start_pos then
                    local ok, rects = pcall(htmlRects, self, state.stretch)
                    self.highlight_rects = ok and rects or nil
                end
                return taken
            end
            inner.onHoldStartText = state.hold_start
        end
    end
    return true
end

-- The last `n` words of a list, or its first `n`, as text
local function lastWords(words, n)
    return table.concat(words, " ", math.max(1, #words - n + 1), #words)
end
local function firstWords(words, n)
    return table.concat(words, " ", 1, math.min(n, #words))
end

--- What stands right before and right after the selection the widget shows,
--- on the page or the lines it is on (B857): a word that a window's text
--- holds more than once is found there by its neighbours
--- (WindowChat.locate), so that the sentence sent along as its context is the
--- one the finger was on. A few words each way; an empty side where the
--- selection starts or ends its page.
--- @param n number|nil how many words each way (default 10)
--- @return table|nil { before = string, after = string }, nil when the widget shows no selection
function SelectionExtend.around(inner, n)
    n = n or 10
    local ok, out = pcall(function()
        if isPlain(inner) then
            local a, b = inner.highlight_start_idx, inner.highlight_end_idx
            if not (a and b) then return nil end
            local size = #inner.charlist
            -- (characters: about ten words' worth each way)
            local span = n * 8
            local from, to = math.max(1, a - span), math.min(size, b + span)
            local before = a > 1 and plainText(inner, from, a - 1) or ""
            local after = b < size and plainText(inner, b + 1, to) or ""
            -- (a cut inside a word is no neighbour: the words that are whole)
            if from > 1 then before = before:gsub("^%S*%s+", "", 1) end
            if to < size then after = after:gsub("%s+%S*$", "", 1) end
            return { before = before, after = after }
        elseif isHtml(inner) then
            local first, last
            -- everything selected so far, where the last release made the
            -- selection longer (the widget's own two points are that release's)
            local kept = rawget(inner, "_koassistant_stretch")
            if kept and kept.hold ~= nil and kept.hold == inner.hold_start_pos then
                first, last = kept.stretch.first, kept.stretch.last
            else
                first, last = htmlEnds(inner)
            end
            if not (first and last and first.lines and last.lines) then return nil end
            local before = SelectionExtend.wordsBetween(first.lines, nil, { line = first.line, word = first.word - 1 })
            local after = SelectionExtend.wordsBetween(last.lines, { line = last.line, word = last.word + 1 }, nil)
            return { before = lastWords(before, n), after = firstWords(after, n) }
        end
        return nil
    end)
    return ok and out or nil
end

--- "Select all": the widget's whole text, what stands on the page shown
--- marked. For an HTML widget the text is its pages' words joined by spaces
--- (the menu maps them onto the window's own text where it has one).
--- @return string|nil the text
function SelectionExtend.all(inner)
    if not SelectionExtend.canAll(inner) then return nil end
    SelectionExtend.stop(inner)
    inner._koassistant_stretch = nil
    local ok, text = pcall(function()
        if isPlain(inner) then
            local n = #inner.charlist
            if n == 0 then return nil end
            markPlain(inner, 1, n)
            return plainText(inner, 1, n)
        end
        local words = {}
        local count = inner.page_count or 1
        for page = 1, count do
            for _i, w in ipairs(SelectionExtend.wordsBetween(pageLines(inner, page))) do words[#words + 1] = w end
        end
        if #words == 0 then return nil end
        local all = table.concat(words, " ")
        -- (the page shown: all of its words; the widget's own lines are not
        -- touched, a later hold reads them its own way)
        inner.highlight_rects = htmlRects(inner, { first = { page = 0, line = 1, word = 1 },
            last = { page = count + 1, line = 1, word = 1 } })
        inner.highlight_text = all
        return all
    end)
    if not (ok and type(text) == "string" and text ~= "") then return nil end
    redraw(inner)
    return text
end

return SelectionExtend
