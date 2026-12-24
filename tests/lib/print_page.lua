--[[
An invented page of print, for tests that read one (koassistant/ui/page_words.lua):
strokes the size of letters, set as words and lines, and where each word stands.

    local page = require("print_page").new(420, 300)
    local row = page:line(20, 40, { 3, 5, 2 })       -- words of so many letters
    row[2]                                           -- { l, t, r, b } of the second one
    page:equals(60, 40)                              -- an "=" (page:equals(60, 40, 85): a grey one)
    page:atMost(60, 40)                              -- the sign for "at most"
    page:arabic(400, 40, { { 26, 14 }, { 30 } })     -- from the right: words of joined
                                                     -- groups so many pixels wide
    page.at(x, y)                                    -- how dark a pixel is, 0 to 200

A letter is 6 pixels wide and 12 high at `size` 1, with 2 pixels between two of them
and 8 between two words. `y` is the row the small letters begin at.
]]

local PrintPage = {}
PrintPage.__index = PrintPage

PrintPage.HEIGHT, PrintPage.LETTER, PrintPage.SPACE = 12, 8, 8

function PrintPage.new(w, h)
    local page = setmetatable({ w = w, h = h, px = {} }, PrintPage)
    page.at = function(x, y) return page.px[y * w + x] or 0 end
    return page
end

function PrintPage:fill(x0, y0, x1, y1, dark)
    for y = math.max(0, y0), math.min(self.h - 1, y1) do
        for x = math.max(0, x0), math.min(self.w - 1, x1) do self.px[y * self.w + x] = dark or 200 end
    end
    return self
end

function PrintPage:border(x0, y0, x1, y1)
    return self:fill(x0, y0, x1, y0 + 1):fill(x0, y1 - 1, x1, y1):fill(x0, y0, x0 + 1, y1):fill(x1 - 1, y0, x1, y1)
end

-- Letters by turns: an n, an o, an h (it reaches up), a p (it reaches down), an i
local SHAPES = {
    function(f) f(0, 0, 5, 1) f(0, 0, 1, 11) f(4, 0, 5, 11) return 0, 11 end,
    function(f) f(0, 0, 5, 1) f(0, 10, 5, 11) f(0, 0, 1, 11) f(4, 0, 5, 11) return 0, 11 end,
    function(f) f(0, -6, 1, 11) f(0, 0, 5, 1) f(4, 0, 5, 11) return -6, 11 end,
    function(f) f(0, 0, 1, 16) f(0, 0, 5, 1) f(4, 0, 5, 11) f(0, 10, 5, 11) return 0, 16 end,
}

--- One word of `n` letters at x; `first` = which letter it begins with.
--- @return table { l, t, r, b }
function PrintPage:word(x, y, n, size, first)
    size = size or 1
    local box = { l = x, t = y, r = x, b = y }
    for i = 0, n - 1 do
        local left = x + i * PrintPage.LETTER * size
        local top, bottom = SHAPES[((first or 1) + i - 1) % #SHAPES + 1](function(x0, y0, x1, y1)
            self:fill(left + x0 * size, y + y0 * size, left + (x1 + 1) * size - 1, y + (y1 + 1) * size - 1)
        end)
        box.t, box.b = math.min(box.t, y + top * size), math.max(box.b, y + (bottom + 1) * size - 1)
        box.r = left + 6 * size - 1
    end
    return box
end

--- An "=" at x, its strokes about the middle of the small letters.
--- @param dark number|nil  how dark they are (thin strokes in small print are grey)
function PrintPage:equals(x, y, dark)
    self:fill(x, y + 3, x + 9, y + 4, dark):fill(x, y + 7, x + 9, y + 8, dark)
    return { l = x, t = y + 3, r = x + 9, b = y + 8 }
end

--- The sign for "at most" at x: two arms that meet at the left, over a stroke.
function PrintPage:atMost(x, y)
    for i = 0, 4 do
        self:fill(x + i * 2, y + 4 - i, x + i * 2 + 1, y + 4 - i):fill(x + i * 2, y + 4 + i, x + i * 2 + 1, y + 4 + i)
    end
    self:fill(x, y + 11, x + 9, y + 12)
    return { l = x, t = y, r = x + 9, b = y + 12 }
end

--- A line of words from the left.
--- @param opts table|nil  { size = 1, space = pixels between two words }
--- @return table  the words' boxes
function PrintPage:line(x, y, words, opts)
    opts = opts or {}
    local size, row = opts.size or 1, {}
    for i, n in ipairs(words) do
        row[i] = self:word(x, y, n, size, i)
        x = row[i].r + 1 + (opts.space or PrintPage.SPACE * size)
    end
    return row
end

--- A paragraph: its lines, one under the other.
--- @param lines table  a list of words for each line
--- @param opts table|nil  { indent = how far in its first line begins, pitch = 28,
---   the pixels from one line to the next }
--- @return table  the lines' boxes
function PrintPage:paragraph(x, y, lines, opts)
    opts = opts or {}
    local rows = {}
    for i, words in ipairs(lines) do
        rows[i] = self:line(x + (i == 1 and opts.indent or 0), y + (i - 1) * (opts.pitch or 28), words, opts)
    end
    return rows
end

--- A line of Arabic from the right: a word is a list of joined groups, each so many
--- pixels wide; one of 2 is an alef standing alone.
--- @param opts table|nil  { inside = pixels between two groups (3), space = between words (10) }
--- @return table  the words' boxes, the first one read first
function PrintPage:arabic(x, y, words, opts)
    opts = opts or {}
    local row = {}
    for i, groups in ipairs(words) do
        local box = { r = x, t = y, b = y + 13 }
        for k, wide in ipairs(groups) do
            local left = x - wide + 1
            if wide <= 2 then
                self:fill(left, y - 4, x, y + 11)
                box.t = math.min(box.t, y - 4)
            else
                -- the row the letters stand on, a tooth every few pixels, a dot under it
                self:fill(left, y + 9, x, y + 11)
                for at = left, x - 1, 7 do self:fill(at, y + (at - left) % 2 * 3, at + 1, y + 11) end
                self:fill(left + 3, y + 14, left + 4, y + 15)
                box.b = y + 15
            end
            box.l = left
            x = left - 1 - (k < #groups and (opts.inside or 3) or 0)
        end
        row[i] = box
        x = x - (opts.space or 10)
    end
    return row
end

return PrintPage
