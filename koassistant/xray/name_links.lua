--[[
Names as links: the names of an X-Ray's entries in a text of ours (an X-Ray's
pages, the card a tapped name opens), each over the dotted line that marks a
name in the book (B1047), a tap on one its caller's.

The text is HTML for KOReader's HTML widget, a name in it a link whose
address is a number. What the page engine (MuPDF) says of those links is
where the names stand: the dots are painted over the finished page there, by
the painter the marks in the book use, and a tap is looked up there. The
engine's own underline is not asked for: it is a solid line, and older
releases draw none.
]]

local NameLinks = {}
NameLinks.__index = NameLinks

-- A name's address: a scheme of our own (letters alone, or an older MuPDF
-- takes it for a place in the document), the name's number, and after a point
-- the number of the word in it
local SCHEME = "koaentry://"

-- A link in the text's own black without the engine's line (on the tag: its
-- own rule, blue or on e-ink a dark grey, outranks a style sheet's for `a`)
local LOOK = ' style="color:#000000; text-decoration:none">'

local function escape(s)
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end
NameLinks.escape = escape

--- How thick the line under a name is, in pixels.
function NameLinks.thickness()
    return math.max(2, require("device").screen:scaleBySize(2))
end

--- The dotted line under a name, in the book and in our own texts: a gray
--- strip along the bottom of each box, dashes in place of dots for an entry
--- that is ahead of the reader.
--- @param bb table the buffer that is painted on
--- @param boxes table { { x, y, w, h, ahead }, ... } on the screen
function NameLinks.dots(bb, boxes)
    local Screen = require("device").screen
    local Blitbuffer = require("ffi/blitbuffer")
    local strip = NameLinks.thickness()
    local dot = math.max(3, Screen:scaleBySize(3))
    local dash = math.max(7, Screen:scaleBySize(7))
    local gap = math.max(2, Screen:scaleBySize(2))
    for _idx, box in ipairs(boxes) do
        if box.x and box.y and box.w and box.h and box.w > 0 and box.h > strip then
            local seg = box.ahead and dash or dot
            local y = box.y + box.h - strip
            local x_end = box.x + box.w
            local x = box.x
            while x < x_end do
                bb:paintRect(x, y, math.min(seg, x_end - x), strip, Blitbuffer.COLOR_DARK_GRAY)
                x = x + seg + gap
            end
        end
    end
end

--- Whether a tap on a link in a text does anything: a touch screen, and
--- KOReader's own setting for that not switched off. A name is no link where
--- it does nothing.
function NameLinks.followed()
    return require("device"):isTouchDevice() == true
        and not G_reader_settings:isFalse("tap_to_follow_links")
end

--- The links of one text.
--- @param find function|nil find(line) → the names in a line of it that lead
---   somewhere, { { s, e = its bytes, ... }, ... } in order (the finder of
---   XrayParser.nameFinder); nil when none does
--- @return table
function NameLinks.new(find)
    return setmetatable({ find = find, names = {} }, NameLinks)
end

--- A line of running text as HTML, the names in it as links; to be asked for
--- the text's lines from first to last.
--- @param line string
--- @return string HTML
function NameLinks:html(line)
    local out, at = {}, 1
    for _idx, name in ipairs(self.find and self.find(line) or {}) do
        out[#out + 1] = escape(line:sub(at, name.s - 1))
        out[#out + 1] = self:link(line:sub(name.s, name.e), name)
        at = name.e + 1
    end
    out[#out + 1] = escape(line:sub(at))
    return table.concat(out)
end

--- One name as a link, written word by word (places puts the words together
--- again where they stand). The engine gives a link's place on a line from its
--- first word's left to its last word's right edge: no place at all where the
--- words run from right to left, and where a name goes on in the next line it
--- takes in the space at this one's end.
--- @param text string the name as it is written
--- @param name table what a tap on it hands over
--- @return string HTML
function NameLinks:link(text, name)
    self.names[#self.names + 1] = name
    local open, n = '<a href="' .. SCHEME .. #self.names .. ".", 0
    return (text:gsub("%S+", function(word)
        n = n + 1
        return open .. n .. '"' .. LOOK .. escape(word) .. "</a>"
    end))
end

--- A link that stands alone over the text, in its first line (the way back to
--- the text before this one): link's, and all of the text's window down to the
--- line under it takes its tap (dress). A line of small letters is lower than a
--- finger, and a miss did what a tap on the text does.
--- @param text string
--- @param name table what a tap on it hands over
--- @return string HTML
function NameLinks:head(text, name)
    name.heads = true
    return self:link(text, name)
end

--- Whether the text has any.
function NameLinks:any()
    return #self.names > 0
end

-- The box of a link is as high as the letters' size, a line of text (1.3 of
-- it) reaches this share further down. The dots stand at the line's foot, as
-- in the book, where the engine's box of a word is the whole line: at the
-- link's own foot they touched the letters and read as darker than the book's
-- of the same gray, and Arabic letters reach under it
local LOWER = 0.15

--- Where the names stand on the page an HTML widget shows: a place for each
--- line a name is written on.
--- @param box table KOReader's HtmlBoxWidget
--- @return table { { name, x0, y0, x1, y1 = the link's box, foot = where the
---   dots end, below = for a link over the text (head): where the line after it
---   begins }, ... } in the page's own pixels
function NameLinks:places(box)
    local page = box.document:openPage(box.page_number)
    local links = page:getPageLinks()
    local out, by_line, heads = {}, {}, false
    for _idx, link in ipairs(links or {}) do
        local n = tonumber(tostring(link.uri):match("^" .. SCHEME .. "(%d+)"))
        local name = n and self.names[n]
        if name then
            local x0, x1 = math.min(link.x0, link.x1), math.max(link.x0, link.x1)
            local line = n .. " " .. math.floor(link.y0 + 0.5)
            local place = by_line[line]
            if place then
                place.x0, place.x1 = math.min(place.x0, x0), math.max(place.x1, x1)
            else
                place = { name = name, x0 = x0, y0 = link.y0, x1 = x1, y1 = link.y1,
                    foot = link.y1 + LOWER * (link.y1 - link.y0) }
                by_line[line] = place
                out[#out + 1] = place
                heads = heads or name.heads
            end
        end
    end
    for _idx, line in ipairs(heads and page:getPageText() or {}) do
        for _idx2, p in ipairs(out) do
            if p.name.heads and line.y0 + line.y1 > 2 * p.y1 then
                p.below = math.min(p.below or math.huge, math.max(line.y0, p.y1))
            end
        end
    end
    page:close()
    return out
end

-- How far beside a name a tap is still the name's (a finger is wider than a
-- word): so many of KOReader's density-independent pixels
local REACH = 10
-- and with KOReader's "Allow larger tap area around links", as in a book
local LARGER_REACH = 30

--- Makes the names of a text live in the widget that shows it: the dots under
--- them, and the taps on them or just beside them (the nearest one's where two
--- are in reach; all that is over the text for a link that heads it). Any other
--- link stays the widget's. `box:tapBesideText(pos)` = whether a tap on the
--- screen that the widget was not handed was the heading link's, and done.
--- @param box table KOReader's HtmlBoxWidget, its content set
--- @param on_name function(name, place): a name was tapped; `place` = where it
---   stands on the screen, { x, y, w, h }
--- @param opts table|nil { close = true: never more than the smaller reach, for
---   a small text in which a tap beside the names does something of its own;
---   parts = true: each name heads a part of the text, and a tap anywhere from
---   its line down to the next name's is its own }
function NameLinks:dress(box, on_name, opts)
    local places, of_page
    local function onPage(w)
        if of_page ~= w.page_number then places, of_page = self:places(w), w.page_number end
        return places
    end
    local paint, linkAt, tapped = box.paintTo, box.getLinkByPosition, box.html_link_tapped_callback
    box.paintTo = function(w, bb, x, y)
        paint(w, bb, x, y)
        local boxes = {}
        for i, p in ipairs(onPage(w)) do
            local x0, y0 = math.floor(p.x0), math.floor(p.y0)
            boxes[i] = { x = x + x0, y = y + y0, w = math.ceil(p.x1) - x0, h = math.ceil(p.foot) - y0 }
        end
        NameLinks.dots(bb, boxes)
    end
    -- the link over the text, for a height on the page (or over it)
    local function headAt(w, y)
        for _idx, p in ipairs(onPage(w)) do
            if p.below and y < p.below then return p end
        end
    end
    box.getLinkByPosition = function(w, pos)
        local over = headAt(w, pos.y)
        if over then return over end
        if opts and opts.parts then
            local head
            for _idx, p in ipairs(onPage(w)) do
                if p.y0 <= pos.y and not (head and head.y0 > p.y0) then head = p end
            end
            return head
        end
        local larger = not (opts and opts.close) and G_reader_settings:isTrue("larger_tap_area_to_follow_links")
        local reach = require("device").screen:scaleByDPI(larger and LARGER_REACH or REACH)
        local nearest, least = nil, reach * reach
        for _idx, p in ipairs(onPage(w)) do
            local dx = math.max(p.x0 - pos.x, pos.x - p.x1, 0)
            local dy = math.max(p.y0 - pos.y, pos.y - p.y1, 0)
            local far = dx * dx + dy * dy
            if far < least or (far == least and not nearest) then nearest, least = p, far end
        end
        return nearest or linkAt(w, pos)
    end
    box.html_link_tapped_callback = function(link)
        if not link.name then return tapped and tapped(link) end
        on_name(link.name, { x = box.dimen.x + link.x0, y = box.dimen.y + link.y0,
            w = link.x1 - link.x0, h = math.ceil(link.foot - link.y0) })
    end
    -- KOReader hands its text widget no tap from outside it: the window that
    -- holds the text asks here about one of its own, before it takes it
    box.tapBesideText = function(w, pos)
        local over = headAt(w, pos.y - w.dimen.y)
        if over then w.html_link_tapped_callback(over) end
        return over ~= nil
    end
end

return NameLinks
