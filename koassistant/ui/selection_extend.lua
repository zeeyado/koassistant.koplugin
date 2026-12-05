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
                 again, if they like.
    Select all   the window's whole text, the menu again.

Both work on the widget that draws the text and its selection, KOReader's two
(the plain-text one, which knows a selection as two character positions in
its whole text, and the HTML one, which knows a page's words), so every window
with a selection menu has them and no window builds them itself.

`start(inner)` remembers the selection the widget shows and wraps the
widget's hold release until the next one that selects: that release hands the
window's own callback the joined text, as a long hold (a window reads a short
hold on a word as a lookup), so whatever the window does with a selection it
does with the longer one. Nothing is kept beyond that release, and nothing of
KOReader's classes is changed.

Pure: `order`, `wordsBetween`. The rest reads and marks a widget.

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

-- The two ends of the selection an HTML widget shows, as places on its page
local function htmlEnds(inner)
    local lines, a, b = inner.page_boxes, inner.hold_start_pos, inner.hold_end_pos
    if not (type(lines) == "table" and #lines > 0 and a and b) then return nil end
    local HtmlSelection = require("koassistant.ui.html_selection")
    local l0, w0 = HtmlSelection.wordAt(lines, a)
    local l1, w1 = HtmlSelection.wordAt(lines, b)
    local first = { page = inner.page_number, line = l0, word = w0 }
    local last = { page = inner.page_number, line = l1, word = w1 }
    if not SelectionExtend.order(first, last) then first, last = last, first end
    return first, last
end

-- Mark the part of a stretch that stands on the page an HTML widget shows
-- (`lines` = that page's)
local function markHtml(inner, lines, first, last, text)
    if type(lines) ~= "table" or #lines == 0 then return end
    local page = inner.page_number
    if first.page > page or last.page < page then
        inner.highlight_rects, inner.highlight_text = nil, text
        return
    end
    local l0, w0 = 1, 1
    if first.page == page then l0, w0 = first.line, first.word end
    local l1 = #lines
    local w1 = #lines[l1]
    if last.page == page then l1, w1 = last.line, last.word end
    local _text, rects = require("koassistant.ui.html_selection").between(lines, l0, w0, l1, w1)
    local Geom = require("ui/geometry")
    for i, r in ipairs(rects or {}) do rects[i] = Geom:new(r) end
    inner.highlight_rects, inner.highlight_text = rects, text
end

-- Mark the part of a stretch of characters that stands on the lines a
-- plain-text widget shows
local function markPlain(inner, a, b)
    local first = inner.virtual_line_num or 1
    local last = math.min(first + (inner.lines_per_page or 1) - 1, #inner.vertical_string_list)
    inner.highlight_start_idx, inner.highlight_end_idx = a, b
    inner.highlight_start_line, inner.highlight_end_line = first, last
    local ok, rects = pcall(function()
        if inner.use_xtext then return inner:getXtextHighlightRects(a, b, first, last) end
        return inner:getNonXtextHighlightRects(a, b, first, last)
    end)
    inner.highlight_rects = ok and rects or nil
end

local function redraw(inner)
    if type(inner.redrawHighlight) == "function" then pcall(inner.redrawHighlight, inner) end
end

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

--- Forget a start that was remembered and give the widget its own release back
function SelectionExtend.stop(inner)
    if type(inner) ~= "table" then return end
    local state = rawget(inner, "_koassistant_select")
    if not state then return end
    inner._koassistant_select = nil
    -- (only where the wrapper is still the one on the widget)
    if rawget(inner, "onHoldReleaseText") == state.wrapper then
        inner.onHoldReleaseText = state.prior
    end
end

--- Whether a start is remembered on this widget
function SelectionExtend.started(inner)
    return type(inner) == "table" and rawget(inner, "_koassistant_select") ~= nil
end

--- "Select": remember the selection the widget shows as one end. The next
--- hold on this widget that selects something hands the window's own callback
--- everything from the remembered selection to the new one, whichever comes
--- first in the text, with that stretch marked on the page shown.
--- @return boolean started
function SelectionExtend.start(inner)
    if not SelectionExtend.can(inner) then return false end
    SelectionExtend.stop(inner)
    local state = { prior = rawget(inner, "onHoldReleaseText") }
    if isPlain(inner) then
        state.a, state.b = inner.highlight_start_idx, inner.highlight_end_idx
    else
        state.first, state.last = htmlEnds(inner)
        if not state.first then return false end
        -- (the page's own lines: its words are counted in them)
        state.lines = inner.page_boxes
    end
    local own = inner.onHoldReleaseText
    if type(own) ~= "function" then return false end
    state.wrapper = function(self, callback, ges)
        if not callback then return own(self, callback, ges) end
        return own(self, function(text, hold_duration, start_idx, end_idx, to_source)
            local st = rawget(self, "_koassistant_select")
            if st ~= state then return callback(text, hold_duration, start_idx, end_idx, to_source) end
            SelectionExtend.stop(self)
            local ok, joined, a, b = pcall(function()
                if isPlain(self) then
                    if not (start_idx and end_idx) then return nil end
                    local from, to = math.min(state.a, start_idx), math.max(state.b, end_idx)
                    markPlain(self, from, to)
                    local all = self._xtext and self._xtext:getText(from, to) or table.concat(self.charlist, "", from, to)
                    return all, from, to
                end
                local first, last = htmlEnds(self)
                if not first then return nil end
                if SelectionExtend.order(state.first, first) then first = state.first end
                if SelectionExtend.order(last, state.last) then last = state.last end
                local words = {}
                for page = first.page, last.page do
                    local lines = (page == state.first.page and state.lines) or pageLines(self, page)
                    local got = SelectionExtend.wordsBetween(lines,
                        page == first.page and first or nil, page == last.page and last or nil)
                    for _i, w in ipairs(got) do words[#words + 1] = w end
                end
                local all = table.concat(words, " ")
                markHtml(self, self.page_boxes, first, last, all)
                return all
            end)
            if not (ok and type(joined) == "string" and joined ~= "") then
                return callback(text, hold_duration, start_idx, end_idx, to_source)
            end
            redraw(self)
            return callback(joined, longHold(), a or start_idx, b or end_idx, to_source)
        end, ges)
    end
    inner._koassistant_select = state
    inner.onHoldReleaseText = state.wrapper
    return true
end

--- "Select all": the widget's whole text, what stands on the page shown
--- marked. For an HTML widget the text is its pages' words joined by spaces
--- (the menu maps them onto the window's own text where it has one).
--- @return string|nil the text
function SelectionExtend.all(inner)
    if not SelectionExtend.canAll(inner) then return nil end
    SelectionExtend.stop(inner)
    local ok, text = pcall(function()
        if isPlain(inner) then
            local n = #inner.charlist
            if n == 0 then return nil end
            markPlain(inner, 1, n)
            return inner._xtext and inner._xtext:getText(1, n) or table.concat(inner.charlist, "", 1, n)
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
        markHtml(inner, pageLines(inner, inner.page_number), { page = 0, line = 1, word = 1 },
            { page = count + 1, line = 1, word = 1 }, all)
        return all
    end)
    if not (ok and type(text) == "string" and text ~= "") then return nil end
    redraw(inner)
    return text
end

return SelectionExtend
