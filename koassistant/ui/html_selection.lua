--[[--
A finger on a word in the Markdown view, in a line that mixes directions (B821).

KOReader's HTML text widget finds the word under a point by walking the line's
words and joining the gaps between them: each word's left edge is taken from
the right edge of the word walked before it. That holds where the words of a
line run one way, and the widget walks a right-to-left line backwards for it.
A line that mixes Arabic and English is walked as a left-to-right one, so most
of its words can never be hit: in an Arabic line with English inside, a finger
on almost any word gives the line's last word, and in an English line a finger
on any word of an Arabic phrase gives the phrase's first word. A selection then
starts or ends somewhere else than the finger did.

The words themselves come from the page in reading order, so only the hit test
is wrong. This module is that hit test with one change (in a line that mixes
directions the word is the one whose own box holds the point, else the nearest
one), the widget's selection built from it, and `install`, which gives ONE
widget the corrected selection for the holds that touch such a line. Every
other hold keeps KOReader's own answer, untouched. KOReader's own windows are
not changed: this is installed on the plugin's widgets alone.

A second fault sits under the first (B828). The page gives each word ONE box,
the box around all of its letters. A bracket or a comma that touches a
right-to-left phrase in a left-to-right sentence is drawn on the far side of
the phrase: in "(مضاف إليه, ..." the bracket stands left of the phrase and مضاف
at its right end, so the box of "(مضاف" spans the whole phrase, and the box of
"إليه," does too. A finger on either word is then inside both boxes, and the
line may not even look mixed: those two boxes start one after the other, as
the words of a left-to-right line do. So on a page that holds a right-to-left
letter the module asks MuPDF for the page's letters (`readChars`, the one
function here that is not pure) and gives each word of a line with such
letters its `parts`, the stretches its letters stand on (`attachParts`). A
line with a word whose letters stand apart is treated as a mixed one, and the
hit test and the marks of every mixed line go by the parts.

Pure but for `install` and `readChars`. tests/unit/test_html_selection.lua
holds it against KOReader's own functions, cut from the installed app.
--]]

local HtmlSelection = {}

--- The direction the words of a line run in, KOReader's own rule:
--- 1 = each word starts right of the one before, -1 = left of it, 0 = mixed.
function HtmlSelection.direction(line)
    local count = #line
    if count <= 1 then return 1 end
    local ltr, rtl = true, true
    for i = 2, count do
        if line[i].x0 > line[i - 1].x0 then
            rtl = false
        elseif line[i].x0 < line[i - 1].x0 then
            ltr = false
        end
    end
    if ltr and not rtl then return 1 end
    if rtl and not ltr then return -1 end
    return 0
end

local function distanceTo(x, x0, x1)
    if x < x0 then return x0 - x end
    if x >= x1 then return x - x1 + 1 end
    return 0
end

-- The word of a line that holds x, else the one nearest to it: by the
-- stretches its letters stand on where they are known (`parts`), else by its box
local function nearestWord(line, x)
    local best, best_distance
    for i, word in ipairs(line) do
        local distance
        if type(word) == "table" and word.parts then
            for _p, part in ipairs(word.parts) do
                local d = distanceTo(x, part.x0, part.x1)
                if distance == nil or d < distance then distance = d end
            end
        end
        if distance == nil then distance = distanceTo(x, word.x0, word.x1) end
        if best_distance == nil or distance < best_distance then
            best, best_distance = i, distance
        end
    end
    return best or 1
end

-- The line whose rows hold y (the first one, as KOReader takes it)
local function lineAt(lines, y)
    for line_index, line in ipairs(lines) do
        if y >= line.y0 and y < line.y1 then return line_index, line end
    end
end

--- Whether a line mixes directions: its words do not run one way, or one of
--- its words has letters that stand apart (`apart`, set by `attachParts`).
function HtmlSelection.isMixed(line)
    return #line >= 1 and (line.apart == true or HtmlSelection.direction(line) == 0)
end

--- Whether a point lies on a line that mixes directions: the only place where
--- KOReader's own answer is not kept.
function HtmlSelection.onMixedLine(lines, pos)
    local _index, line = lineAt(lines, pos.y)
    return line ~= nil and HtmlSelection.isMixed(line)
end

--- The word under a point: its line and its place in that line. KOReader's
--- own walk (htmlboxwidget.lua, getWordIndices), but for a line that mixes
--- directions.
function HtmlSelection.wordAt(lines, pos)
    local last_checked
    for line_index, line in ipairs(lines) do
        if pos.y >= line.y0 then
            if pos.y < line.y1 then
                if HtmlSelection.isMixed(line) then
                    return line_index, nearestWord(line, pos.x)
                end
                local rtl_line = HtmlSelection.direction(line) < 0
                if pos.x >= line.x0 and pos.x < line.x1 then
                    if #line >= 1 then
                        local first, last, step = 1, #line, 1
                        if rtl_line then first, last, step = #line, 1, -1 end
                        local word_x0 = line[first].x0
                        for word_index = first, last, step do
                            local word = line[word_index]
                            if pos.x >= word_x0 and pos.x < word.x1 then
                                return line_index, word_index
                            end
                            -- the gap after a word belongs to the next one
                            word_x0 = word.x1
                        end
                    end
                elseif pos.x < line.x0 then
                    return line_index, rtl_line and #line or 1
                elseif pos.x >= line.x1 then
                    return line_index, #line
                end
            end
            last_checked = line_index
        end
    end
    if last_checked == nil then return 1, 1 end
    return last_checked, #lines[last_checked]
end

--- The words between two points, in reading order, and the rectangles that
--- mark them (KOReader's own build, htmlboxwidget.lua getSelectedText, on the
--- hit test above): the words of a line of one direction share a rectangle, a
--- line that mixes directions gets one for each word, or one for each stretch
--- of a word whose letters stand apart.
--- @return string|nil the text, table|nil rectangles { x, y, w, h } in the widget's own coordinates
function HtmlSelection.select(lines, start_pos, end_pos)
    if type(lines) ~= "table" or #lines == 0 then return nil, nil end
    local start_line, start_word = HtmlSelection.wordAt(lines, start_pos)
    local end_line, end_word = HtmlSelection.wordAt(lines, end_pos)
    if start_line > end_line then
        start_line, end_line = end_line, start_line
        start_word, end_word = end_word, start_word
    elseif start_line == end_line and start_word > end_word then
        start_word, end_word = end_word, start_word
    end
    return HtmlSelection.between(lines, start_line, start_word, end_line, end_word)
end

--- The words from one word of the page to another, both named by their line
--- and their place in it, in reading order, and the rectangles that mark
--- them: `select`'s own build, for a caller that knows the two words (a
--- selection made longer over the window's pages, B841).
--- @return string|nil the text, table|nil rectangles
function HtmlSelection.between(lines, start_line, start_word, end_line, end_word)
    if type(lines) ~= "table" or #lines == 0 then return nil, nil end
    local found_start = false
    local words, rects = {}, {}
    for line_index = start_line, end_line do
        local line = lines[line_index]
        local last_rect
        local direction = HtmlSelection.direction(line)
        local mixed = HtmlSelection.isMixed(line)
        for word_index, word in ipairs(line) do
            if type(word) == "table" then
                if line_index == start_line and word_index == start_word then
                    found_start = true
                end
                if found_start then
                    words[#words + 1] = word.word
                    if mixed and word.parts and #word.parts > 0 then
                        for _p, part in ipairs(word.parts) do
                            last_rect = { x = part.x0, y = line.y0, w = part.x1 - part.x0, h = line.y1 - line.y0 }
                            rects[#rects + 1] = last_rect
                        end
                    elseif last_rect == nil or mixed then
                        last_rect = { x = word.x0, y = line.y0, w = word.x1 - word.x0, h = line.y1 - line.y0 }
                        rects[#rects + 1] = last_rect
                    elseif direction > 0 then
                        last_rect.w = word.x1 - last_rect.x
                    else
                        last_rect.w = last_rect.w + (last_rect.x - word.x0)
                        last_rect.x = word.x0
                    end
                    if line_index == end_line and word_index == end_word then break end
                end
            end
        end
    end
    if not found_start then return nil, nil end
    return table.concat(words, " "), rects
end

local function utf8char(c)
    if type(c) ~= "number" or c < 0 or c > 0x10FFFF or (c >= 0xD800 and c <= 0xDFFF) then c = 0xFFFD end
    if c < 0x80 then return string.char(c) end
    if c < 0x800 then return string.char(0xC0 + math.floor(c / 0x40), 0x80 + c % 0x40) end
    if c < 0x10000 then
        return string.char(0xE0 + math.floor(c / 0x1000), 0x80 + math.floor(c / 0x40) % 0x40, 0x80 + c % 0x40)
    end
    return string.char(0xF0 + math.floor(c / 0x40000), 0x80 + math.floor(c / 0x1000) % 0x40,
        0x80 + math.floor(c / 0x40) % 0x40, 0x80 + c % 0x40)
end

-- Letters closer than this (in the page's pixels) stand in one stretch. A
-- stretch of a word that was drawn apart is at least a space and a letter away.
local JOIN = 1

-- The stretches a word's letters stand on, left to right
local function partsOf(chars)
    local boxes = {}
    for _i, ch in ipairs(chars) do
        if ch.x1 > ch.x0 then boxes[#boxes + 1] = { x0 = ch.x0, x1 = ch.x1 } end
    end
    table.sort(boxes, function(a, b) return a.x0 < b.x0 end)
    local parts = {}
    for _i, box in ipairs(boxes) do
        local last = parts[#parts]
        if last and box.x0 <= last.x1 + JOIN then
            if box.x1 > last.x1 then last.x1 = box.x1 end
        else
            parts[#parts + 1] = box
        end
    end
    return parts
end

-- The letters of one word of the page: the stretch of a run that spells the
-- word and whose letters' box is the word's box (so the same word on another
-- line, or twice in a line, is never taken for it)
local function charsOf(word, runs)
    local want = {}
    for ch in tostring(word.word or ""):gmatch("[\1-\127\194-\244][\128-\191]*") do
        want[#want + 1] = ch
    end
    if #want == 0 then return nil end
    for _r, run in ipairs(runs) do
        for first = 1, #run - #want + 1 do
            if run[first].s == want[1] then
                local same = true
                local x0, y0, x1, y1
                for offset = 1, #want do
                    local ch = run[first + offset - 1]
                    if ch.s ~= want[offset] then
                        same = false
                        break
                    end
                    -- a letter with no width or height is not part of a box (MuPDF's own rule)
                    if ch.x1 > ch.x0 and ch.y1 > ch.y0 then
                        if x0 == nil or ch.x0 < x0 then x0 = ch.x0 end
                        if y0 == nil or ch.y0 < y0 then y0 = ch.y0 end
                        if x1 == nil or ch.x1 > x1 then x1 = ch.x1 end
                        if y1 == nil or ch.y1 > y1 then y1 = ch.y1 end
                    end
                end
                if same and x0 and math.abs(x0 - word.x0) < 0.5 and math.abs(x1 - word.x1) < 0.5
                        and math.abs(y0 - word.y0) < 0.5 and math.abs(y1 - word.y1) < 0.5 then
                    local chars = {}
                    for offset = 1, #want do chars[offset] = run[first + offset - 1] end
                    return chars
                end
            end
        end
    end
    return nil
end

--- Whether any word of these lines holds a right-to-left letter: only then
--- can a word's letters stand apart, and only then are the letters read.
function HtmlSelection.hasRightToLeft(lines)
    local Bidi = require("koassistant.ui.bidi")
    for _i, line in ipairs(lines) do
        for _j, word in ipairs(line) do
            if type(word) == "table" and Bidi.hasRTL(word.word) then return true end
        end
    end
    return false
end

--- Give each word of the lines that hold a right-to-left letter its `parts`:
--- the stretches its letters stand on, { { x0, x1 }, ... } left to right, and
--- mark a line `apart` when one of its words stands on more than one stretch.
--- `char_lines` is the page's letters as `readChars` returns them. A word
--- whose letters are not found keeps its box alone. Pure.
--- @return number how many words got their parts
function HtmlSelection.attachParts(lines, char_lines)
    if type(lines) ~= "table" or type(char_lines) ~= "table" then return 0 end
    -- the stretches between spaces: a word is never longer than one
    local runs = {}
    for _i, chars in ipairs(char_lines) do
        local run
        for _j, ch in ipairs(chars) do
            if type(ch.c) ~= "number" or ch.c <= 0x20 then
                run = nil
            else
                if not run then
                    run = {}
                    runs[#runs + 1] = run
                end
                ch.s = ch.s or utf8char(ch.c)
                run[#run + 1] = ch
            end
        end
    end
    local Bidi = require("koassistant.ui.bidi")
    local count = 0
    for _i, line in ipairs(lines) do
        local wanted = false
        for _j, word in ipairs(line) do
            if type(word) == "table" and Bidi.hasRTL(word.word) then
                wanted = true
                break
            end
        end
        if wanted then
            for _j, word in ipairs(line) do
                if type(word) == "table" and word.parts == nil then
                    local chars = charsOf(word, runs)
                    if chars then
                        word.parts = partsOf(chars)
                        count = count + 1
                    end
                end
                if type(word) == "table" and word.parts and #word.parts > 1 then line.apart = true end
            end
        end
    end
    return count
end

--- Take the direction marks out of the page's words. The window puts them
--- beside a bracket for MuPDF's sake (Bidi.holdBrackets, B981), and a held
--- "(ML)" was handed to the dictionary with one behind it. After attachParts,
--- which finds a word's letters by its whole spelling. Pure.
--- @return boolean whether a word had one
function HtmlSelection.dropMarks(lines)
    local found = false
    for _i, line in ipairs(lines) do
        for _j, word in ipairs(line) do
            if type(word) == "table" and type(word.word) == "string" then
                local clean, count = word.word:gsub("\226\128[\142\143]", "")
                if count > 0 then word.word, found = clean, true end
            end
        end
    end
    return found
end

--- The letters of the page a widget shows, straight from MuPDF: a list of
--- lines, each a list of { c = code point, x0, y0, x1, y1 } in the order MuPDF
--- holds them, in the coordinates of the page's words. The same calls
--- KOReader's own page text makes (ffi/mupdf.lua, getPageText), which keeps a
--- word's box and drops its letters'. nil where this KOReader has no such door
--- or anything fails: the caller then goes by the words' boxes. NOT pure.
function HtmlSelection.readChars(box)
    local ok, result = pcall(function()
        local ffi = require("ffi")
        if type(ffi.loadlib) ~= "function" then return nil end
        local W = ffi.loadlib("wrap-mupdf")
        -- every name is looked up before anything is made, so a KOReader that
        -- lacks one fails here with nothing to free
        local new_text_page, rect_from_quad, drop_text_page, TEXT =
            W.mupdf_new_stext_page_from_page, W.mupdf_fz_rect_from_quad, W.fz_drop_stext_page, W.FZ_STEXT_BLOCK_TEXT
        local rect = ffi.new("fz_rect")
        local page = box.document:openPage(box.page_number)
        if not (page and page.ctx and page.page) then
            if page and page.close then page:close() end
            return nil
        end
        local text_page = new_text_page(page.ctx, page.page, nil)
        if text_page == nil then
            page:close()
            return nil
        end
        local lines = {}
        local walked, problem = pcall(function()
            local block = text_page.first_block
            while block ~= nil do
                if block.type == TEXT then
                    local line = block.u.t.first_line
                    while line ~= nil do
                        local chars = {}
                        local ch = line.first_char
                        while ch ~= nil do
                            rect_from_quad(rect, ch.quad)
                            chars[#chars + 1] = { c = ch.c, x0 = rect.x0, y0 = rect.y0, x1 = rect.x1, y1 = rect.y1 }
                            ch = ch.next
                        end
                        lines[#lines + 1] = chars
                        line = line.next
                    end
                end
                block = block.next
            end
        end)
        drop_text_page(page.ctx, text_page)
        page:close()
        if not walked then error(problem, 0) end
        return lines
    end)
    if ok then return result end
    return nil
end

local function sameSelection(text_a, rects_a, text_b, rects_b)
    if text_a ~= text_b then return false end
    if rects_a == nil or rects_b == nil then return rects_a == rects_b end
    if #rects_a ~= #rects_b then return false end
    for i = 1, #rects_a do
        local a, b = rects_a[i], rects_b[i]
        if a.x ~= b.x or a.y ~= b.y or a.w ~= b.w or a.h ~= b.h then return false end
    end
    return true
end

--- Give one HTML text widget the corrected selection. `box` is KOReader's
--- HtmlBoxWidget (a ScrollHtmlWidget's `htmlbox_widget`); a KOReader whose
--- widget has no `updateHighlight` (before 2025.04) is left as it is. Every
--- hold of that widget goes through the function wrapped here (the start, each
--- move and the release), which returns whether the selection changed.
function HtmlSelection.install(box)
    if type(box) ~= "table" or type(box.updateHighlight) ~= "function" then return false end
    if box._koassistant_selection_fixed then return true end
    box._koassistant_selection_fixed = true
    local own = box.updateHighlight
    box.updateHighlight = function(self)
        local before_text, before_rects = self.highlight_text, self.highlight_rects
        -- KOReader's own first: it reads the page's lines and keeps them
        local changed = own(self)
        local a, b, lines = self.hold_start_pos, self.hold_end_pos, self.page_boxes
        if not (a and b and type(lines) == "table") then return changed end
        if lines._koassistant_parts == nil then
            -- once for a page that holds a right-to-left letter: where the
            -- letters of its words stand (which also says which lines are mixed)
            local rtl = HtmlSelection.hasRightToLeft(lines)
            local chars = rtl and HtmlSelection.readChars(self) or nil
            lines._koassistant_parts = chars ~= nil and HtmlSelection.attachParts(lines, chars) or false
            -- (KOReader's answer once more where this hold's word had one)
            if rtl and HtmlSelection.dropMarks(lines) then own(self) end
        end
        if not (HtmlSelection.onMixedLine(lines, a) or HtmlSelection.onMixedLine(lines, b)) then
            return changed
        end
        local text, rects = HtmlSelection.select(lines, a, b)
        if not text then return changed end
        local Geom = require("ui/geometry")
        for i, r in ipairs(rects) do rects[i] = Geom:new(r) end
        self.highlight_text, self.highlight_rects = text, rects
        return not sameSelection(before_text, before_rects, text, rects)
    end
    return true
end

return HtmlSelection
