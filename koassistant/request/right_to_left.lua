--[[--
The words of a PDF's page where its lines run from right to left (Arabic, Persian, Urdu, Hebrew),
put right where KOReader hands them out.

KOReader takes a page's words from its engine, which knows shapes and their places and guesses the
reading order from them. In such lines that breaks words: letters change places, vowel signs land
on the wrong letter, words come backwards, stick together or stand in the wrong order. How they are
put right is print_order.lua. This is where: selecting and looking up a word, KOReader's search,
its highlights, and everything a request takes from the book read the same list of words, so it is
mended there, for all of them.

Wrapped once, on KOReader's own classes:

- `PdfDocument:getPageTextBoxes` and `getPageText`, the two that hand out a page's words. A page
  without right-to-left letters is not looked at twice, and a line that needs nothing stays
  KOReader's own table.
- `KoptInterface:getTextFromBoxes`, which marks what lies between two places of a page. KOReader
  marks from the left edge of the first word to the right edge of the last one, which in a line
  that runs from the right is nothing at all, or the wrong half. (Its nightlies since December 2026
  know lines that run from the right, not yet the ones that mix directions.)
- `ReaderHighlight:updateHighlightPaging`, which moves an end of a saved highlight by a word: it finds
  the two ends by the edges of the marks, from the left, and would move the wrong one there.

Not for a scan without text, a PDF whose letter table is wrong, an EPUB, or a DjVu.

@module koassistant.request.right_to_left
]]

local PageLetters = require("koassistant.request.page_letters")
local PrintOrder = require("koassistant.request.print_order")

local RightToLeft = {}

-- A page's letters ----------------------------------------------------------------------------------

-- What KOReader's page text takes for a space, and for the sign of a list at a line's start
local SPACES, BULLETS = {}, {}
for _i, c in ipairs({ 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x20, 0x85, 0xa0, 0x1680, 0x180e, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 }) do
    SPACES[c] = true
end
for c = 0x2000, 0x200a do SPACES[c] = true end
for _i, c in ipairs({ 0x2022, 0x2023, 0x25a0, 0x25cb, 0x25cf, 0x25e6, 0x2043, 0x2219, 149, 0x2a }) do BULLETS[c] = true end

-- MuPDF's FZ_STEXT_SYNTHETIC: not in the file, made up from a gap
local MADE_UP = 4

-- The letters of a shape that has a code of its own ("ﻻ" is lam and alef), or false
local PLAIN = {}
local function plainLetters(c)
    local plain = PLAIN[c]
    if plain == nil then
        plain = false
        -- (what lies between is no letter of any script)
        if (c >= 0xfb1d and c <= 0xfdff or c >= 0xfe70 and c <= 0xfefc) and not (c >= 0xfdd0 and c <= 0xfdef) then
            plain = {}
            local text = require("ffi/utf8proc").lowercase_NFKC_Casefold(require("util").unicodeCodepointToUtf8(c))
            for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
                local a, b, d = ch:byte(1, 3)
                plain[#plain + 1] = a < 0x80 and a or a < 0xe0 and (a - 0xc0) * 64 + b - 0x80
                    or (a - 0xe0) * 4096 + (b - 0x80) * 64 + d - 0x80
            end
        end
        PLAIN[c] = plain
    end
    return plain
end

-- One letter of the engine's as print_order.lua takes it, and what KOReader's own line of words
-- goes by: the box around the letters alone, `own`
local function take(line, ch, rect)
    local c = ch.c
    if not SPACES[c] and (line.own or not BULLETS[c]) then
        local own = line.own
        if not own then
            line.own = { x0 = rect.x0, y0 = rect.y0, x1 = rect.x1, y1 = rect.y1 }
        else
            own.x0, own.y0 = math.min(own.x0, rect.x0), math.min(own.y0, rect.y0)
            own.x1, own.y1 = math.max(own.x1, rect.x1), math.max(own.y1, rect.y1)
        end
    end
    local x0, x1 = ch.quad.ll.x, ch.quad.lr.x
    local back = x0 > x1
    if back then x0, x1 = x1, x0 end
    local letter = { c = c, b = ch.bidi, x0 = x0, x1 = x1, back = back or nil, y0 = rect.y0, y1 = rect.y1,
        y = ch.origin.y - ch.origin.x * (line.slope or 0), size = ch.size,
        made = c == 0x20 and math.floor(ch.flags / MADE_UP) % 2 == 1 or nil }
    local at = #line + 1
    line[at] = letter
    local plain = plainLetters(c)
    if plain then
        letter.c = plain[1]
        for k = 2, #plain do
            local further = { c = plain[k], b = letter.b, x0 = x1, x1 = x1, y0 = letter.y0, y1 = letter.y1,
                y = letter.y, size = letter.size }
            -- (behind it in the order it was drawn: the engine has turned such a run round)
            if letter.b == 1 or letter.b == 3 then table.insert(line, at, further) else line[#line + 1] = further end
        end
    end
end

-- A page's words ------------------------------------------------------------------------------------

local function same(a, b) return math.abs(a - b) < 0.01 end

-- One line in two, each with its own box
local function halvesOf(line)
    local halves, middle = {}, math.floor(#line / 2)
    for n = 1, 2 do
        local half = { right_to_left = line.right_to_left, x0 = math.huge, x1 = -math.huge, y0 = line.y0, y1 = line.y1 }
        for k = n == 1 and 1 or middle + 1, n == 1 and middle or #line do
            local word = line[k]
            half[#half + 1] = word
            half.x0, half.x1 = math.min(half.x0, word.x0), math.max(half.x1, word.x1)
        end
        halves[n] = half
    end
    return halves
end

--- A page's lines of words in the order they are read.
--- @param page table the open page of KOReader's engine
--- @param own table what KOReader has for it (`page:getPageText()`)
--- @return table|nil a list of lines as KOReader's own, `right_to_left = true` on it and on each
---   line that was put right; nil: there is nothing to put right, or nothing that can be
function RightToLeft.read(page, own)
    local said = PageLetters.lines(page, take)
    if not said then return nil end
    -- KOReader's line for each of the engine's. They are the same ones, but for lines without a
    -- letter that can be seen; where they are not, this KOReader goes another way and is left alone.
    local words_of, count = {}, 0
    for _i, line in ipairs(said) do
        local box = line.own
        if box and box.x0 < box.x1 and box.y0 < box.y1 then
            count = count + 1
            local words = own[count]
            if not (words and same(words.x0, box.x0) and same(words.x1, box.x1)
                    and same(words.y0, box.y0) and same(words.y1, box.y1)) then
                return nil
            end
            words_of[line] = words
        end
    end
    if count ~= #own then return nil end
    local doubts, stands = PrintOrder.doubts(said), nil
    if doubts then stands = PageLetters.lines(page, take, true) end
    local told = stands and PrintOrder.settled(doubts, said, stands)
    local lines, any = {}, false
    local size = 0
    for _i, line in ipairs(PrintOrder.page(said, stands, told) or {}) do
        local words = words_of[line]
        if line.read then
            words = PrintOrder.words(line)
            words.right_to_left, any = true, true
        end
        if words and (words[1] or not line.read) then
            lines[#lines + 1] = words
            size = size + 40
            for _k, word in ipairs(words) do size = size + 40 + #word.word end
        end
    end
    -- (KOReader takes a page of one line for one without text: what it has in parts stays two of them)
    if #lines == 1 and #own > 1 and #lines[1] > 1 then lines = halvesOf(lines[1]) end
    if not any or #lines < 2 and #own > 1 then return nil end
    lines.size, lines.right_to_left = size, true
    return lines
end

local function hasRightToLeft(lines)
    for _i, line in ipairs(lines) do
        for _k, word in ipairs(line) do
            if type(word.word) == "string" and PrintOrder.isRightToLeft(word.word) then return true end
        end
    end
    return false
end

-- KOReader's list of a page's words → ours, or false: nothing to put right. For as long as KOReader
-- keeps its own.
local put_right = setmetatable({}, { __mode = "k" })

-- @param document KOReader's, open
-- @param own what KOReader has for the page
-- @return what is to be handed out
local function wordsOf(document, pageno, own)
    if type(own) ~= "table" or document.is_reflowable then return own end
    local lines = put_right[own]
    if lines == nil then
        lines = false
        if hasRightToLeft(own) then
            local ok, got = pcall(function()
                local page = document._document:openPage(pageno)
                local read, result = pcall(RightToLeft.read, page, own)
                page:close()
                if not read then error(result, 0) end
                return result
            end)
            if ok then
                lines = got or false
            else
                require("koassistant.core.logger").warn("KOAssistant: right-to-left page not read:", got)
            end
        end
        put_right[own] = lines
    end
    return lines or own
end

-- The marks of a selection ------------------------------------------------------------------------------

-- The word of a page nearest to a place, as KOReader finds it (koptinterface.lua, getWordBoxIndices)
local function nearest(lines, pos)
    local at_line, at_word, best = 1, 1, nil
    for i, line in ipairs(lines) do
        for j, word in ipairs(line) do
            local far = 0
            if pos.x < word.x0 or pos.x > word.x1 or pos.y < word.y0 or pos.y > word.y1 then
                local dx, dy = pos.x - (word.x0 + word.x1) / 2, pos.y - (word.y0 + word.y1) / 2
                far = dx * dx + dy * dy
            end
            if not best or far < best then at_line, at_word, best = i, j, far end
        end
    end
    return at_line, at_word
end

--- What of a line is marked when the words `first` to `last` are taken, in the order they are read:
--- one rectangle for each stretch of them that stands together in print.
--- @return table { { x, y, w, h }, ... } from the left
function RightToLeft.marks(line, first, last)
    local printed = {}
    for i, word in ipairs(line) do printed[i] = { word = word, taken = i >= first and i <= last } end
    table.sort(printed, function(a, b)
        if a.word.x0 ~= b.word.x0 then return a.word.x0 < b.word.x0 end
        return a.word.x1 < b.word.x1
    end)
    local marks, mark = {}, nil
    for i, item in ipairs(printed) do
        if not item.taken then
            mark = nil
        else
            -- (what stands at the line's two ends without a word of its own goes with the word there)
            local x0 = i == 1 and line.x0 or item.word.x0
            local x1 = i == #printed and line.x1 or item.word.x1
            if mark then
                mark.w = math.max(mark.w, x1 - mark.x)
            else
                mark = { x = x0, y = line.y0, w = x1 - x0, h = line.y1 - line.y0 }
                marks[#marks + 1] = mark
            end
        end
    end
    return marks
end

-- The first and the last word between two places, in the order they are read
local function between(lines, pos0, pos1)
    local i0, j0 = nearest(lines, pos0)
    local i1, j1 = nearest(lines, pos1)
    if i0 > i1 or i0 == i1 and j0 > j1 then return i1, j1, i0, j0 end
    return i0, j0, i1, j1
end

-- KOReader's marks between two places, those of the lines that were put right made anew
local function marksOf(lines, pos0, pos1, own)
    local i0, j0, i1, j1 = between(lines, pos0, pos1)
    -- (KOReader has one for each line)
    if #own ~= i1 - i0 + 1 then return own end
    local Geom = require("ui/geometry")
    local marks = {}
    for i = i0, i1 do
        local line = lines[i]
        if line.right_to_left then
            for _k, mark in ipairs(RightToLeft.marks(line, i == i0 and j0 or 1, i == i1 and j1 or #line)) do
                marks[#marks + 1] = Geom:new(mark)
            end
        else
            marks[#marks + 1] = own[i - i0 + 1]
        end
    end
    return marks
end

-- One end of a saved highlight a word on or back in the order the text is read (KOReader's arrows in
-- its menu).
-- @param side 0: where it begins, 1: where it ends
-- @param direction 1: a word on, else a word back
-- @return true: moved; false: it can go no further; nil: a page that is KOReader's own
local function moveEnd(reader, Kopt, highlight, side, direction)
    local page, part = reader.ui.paging.current_page, highlight
    if highlight.ext then
        -- (over several pages: an end is moved on its own page alone, as KOReader has it)
        if page ~= highlight[side == 0 and "pos0" or "pos1"].page then return nil end
        part = highlight.ext[page]
    end
    local lines = reader.ui.document:getTextBoxes(page)
    if not (lines and lines.right_to_left) then return nil end
    local i0, j0, i1, j1 = between(lines, part.pos0, part.pos1)
    local i, j = side == 0 and i0 or i1, (side == 0 and j0 or j1) + (direction == 1 and 1 or -1)
    if j < 1 then
        i = i - 1
        j = lines[i] and #lines[i]
    elseif j > #lines[i] then
        i, j = i + 1, 1
    end
    if not (lines[i] and lines[i][j]) then return false end
    if side == 0 then i0, j0 = i, j else i1, j1 = i, j end
    if i0 > i1 or i0 == i1 and j0 > j1 then return false end
    local function middle(word) return { x = (word.x0 + word.x1) / 2, y = (word.y0 + word.y1) / 2 } end
    local pos0, pos1 = middle(lines[i0][j0]), middle(lines[i1][j1])
    local got = Kopt:getTextFromBoxes(lines, pos0, pos1)
    local text = got.text
    if highlight.ext then
        local goesOn = require("koassistant.ui.page_selection").goesOn
        text = ""
        for number = highlight.pos0.page, highlight.pos1.page do
            local other = highlight.ext[number]
            local said = number == page and got.text
                or Kopt:getTextFromBoxes(reader.ui.document:getTextBoxes(number), other.pos0, other.pos1).text or ""
            text = text .. (number < highlight.pos1.page and goesOn(said) or said)
        end
    end
    for _i, ends in ipairs({ part, highlight.ext and highlight or nil }) do
        if ends == part or side == 0 then ends.pos0.x, ends.pos0.y = pos0.x, pos0.y end
        if ends == part or side == 1 then ends.pos1.x, ends.pos1.y = pos1.x, pos1.y end
    end
    part.pboxes, highlight.text = got.boxes, text
    return true
end

-- KOReader ---------------------------------------------------------------------------------------------

-- The plugin of the open book
local live
local installed = false

--- Whether such pages are put right (Settings → Advanced), asked at every page.
function RightToLeft.isOn()
    local features = live and live.settings and live.settings:readSetting("features")
    return type(features) ~= "table" or features.repair_right_to_left ~= false
end

--- Is what KOReader hands out for a document's pages looked at here? Whoever keeps what a page says
--- keeps this with it.
function RightToLeft.reads(document)
    return document.provider == "mupdf" and not document.is_reflowable and RightToLeft.isOn()
end

--- @param plugin table the plugin's instance in the open book
function RightToLeft.install(plugin)
    if not (plugin.ui and plugin.ui.paging) then return end
    live = plugin
    if installed then return end
    installed = true
    local ok, Pdf = pcall(require, "document/pdfdocument")
    if not ok or type(Pdf) ~= "table" then return end
    local Document = require("document/document")
    for _i, name in ipairs({ "getPageTextBoxes", "getPageText" }) do
        -- (one that is its parent's is looked up at each call: another plugin may wrap it there)
        local own = rawget(Pdf, name)
        if own or Document[name] then
            Pdf[name] = function(document, pageno, ...)
                local lines = (own or Document[name])(document, pageno, ...)
                if not RightToLeft.isOn() then return lines end
                return wordsOf(document, pageno, lines)
            end
        end
    end
    local found, Kopt = pcall(require, "document/koptinterface")
    local text_from = found and type(Kopt) == "table" and Kopt.getTextFromBoxes
    if not text_from then return end
    Kopt.getTextFromBoxes = function(kopt, lines, pos0, pos1, ...)
        local got = text_from(kopt, lines, pos0, pos1, ...)
        if type(lines) == "table" and lines.right_to_left and type(got) == "table" and got.boxes and pos0 and pos1 then
            local made, marks = pcall(marksOf, lines, pos0, pos1, got.boxes)
            if made then got.boxes = marks end
        end
        return got
    end
    local there, Highlight = pcall(require, "apps/reader/modules/readerhighlight")
    local move = there and type(Highlight) == "table" and Highlight.updateHighlightPaging
    if not move then return end
    Highlight.updateHighlightPaging = function(reader, highlight, side, direction, ...)
        local done, moved = pcall(moveEnd, reader, Kopt, highlight, side, direction)
        if done and moved ~= nil then return moved end
        return move(reader, highlight, side, direction, ...)
    end
end

--- Its book is closed.
function RightToLeft.forget()
    live = nil
end

return RightToLeft
