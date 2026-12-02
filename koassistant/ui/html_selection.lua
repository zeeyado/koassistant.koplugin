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

Pure but for `install`. tests/unit/test_html_selection.lua holds it against
KOReader's own functions, cut from the installed app.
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

-- The word of a line whose own box holds x, else the one nearest to it
local function nearestWord(line, x)
    local best, best_distance
    for i, word in ipairs(line) do
        local distance = 0
        if x < word.x0 then
            distance = word.x0 - x
        elseif x >= word.x1 then
            distance = x - word.x1 + 1
        end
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

--- Whether a point lies on a line that mixes directions: the only place where
--- KOReader's own answer is not kept.
function HtmlSelection.onMixedLine(lines, pos)
    local _index, line = lineAt(lines, pos.y)
    return line ~= nil and #line >= 1 and HtmlSelection.direction(line) == 0
end

--- The word under a point: its line and its place in that line. KOReader's
--- own walk (htmlboxwidget.lua, getWordIndices), but for a line that mixes
--- directions.
function HtmlSelection.wordAt(lines, pos)
    local last_checked
    for line_index, line in ipairs(lines) do
        if pos.y >= line.y0 then
            if pos.y < line.y1 then
                local direction = HtmlSelection.direction(line)
                if direction == 0 and #line >= 1 then
                    return line_index, nearestWord(line, pos.x)
                end
                local rtl_line = direction < 0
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
--- line that mixes directions gets one for each word.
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

    local found_start = false
    local words, rects = {}, {}
    for line_index = start_line, end_line do
        local line = lines[line_index]
        local last_rect
        local direction = HtmlSelection.direction(line)
        for word_index, word in ipairs(line) do
            if type(word) == "table" then
                if line_index == start_line and word_index == start_word then
                    found_start = true
                end
                if found_start then
                    words[#words + 1] = word.word
                    if last_rect == nil or direction == 0 then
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
