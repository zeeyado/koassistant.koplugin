-- Page-based books for the scenarios, written from nothing: a PDF with a text layer, a table of
-- contents and, when asked, a last page no reader can load; and a DjVu of one page. Every word in
-- them is the caller's. No tools, no fonts of ours: the PDF names Helvetica, which every reader has.
--
--   PagedBooks.pdf(path, {
--       pages = { { "a printed line", "the next one", { y = 300, "a line at its own height" } }, ... },
--       toc = { { "Part One", 1 }, { "A chapter", 2, 2 } },   -- title, page, depth (1)
--       lost = 1,           -- pages the file counts and does not hold, as a damaged one can
--       -- (a page with `no_letters = true` looks as it should, and its font does not say which
--       -- letters its signs are: KOReader's text of it is "no letter known", sign for sign)
--       -- ({ "an address in the margin", x = 400, y = 180, up = true } runs up the page from there;
--       -- the line after it goes on where the one before it had stopped)
--       title = "...", author = "...", keywords = "one line, as their maker typed it",
--   })
--   PagedBooks.djvu(path, { "a printed line", "the next one" })
--
-- A line is UTF-8 text of Latin-1 and the typeset quotes, dashes and the ellipsis.

local PagedBooks = {}

local WIDTH, HEIGHT = 420, 595
local SIZE, LEADING, LEFT, TOP = 12, 15, 40, 555

-- The typeset signs' places in WinAnsiEncoding
local SIGNS = {
    ["\226\128\152"] = 145, ["\226\128\153"] = 146, ["\226\128\156"] = 147, ["\226\128\157"] = 148,
    ["\226\128\147"] = 150, ["\226\128\148"] = 151, ["\226\128\166"] = 133,
}
local function winAnsi(text)
    text = text:gsub("[\194-\244][\128-\191]+", function(ch)
        if SIGNS[ch] then return string.char(SIGNS[ch]) end
        local a, b = ch:byte(1, 2)
        assert(#ch == 2 and a <= 195, "not a character of this PDF's font: " .. ch)
        return string.char((a - 192) * 64 + b - 128)
    end)
    return (text:gsub("[%(%)\\]", "\\%0"))
end

--- A number in letters, for words that one page alone has: a row that says the same on page after page
--- but for a number that goes on with them is a running title (page_heads.lua), and no request has it.
function PagedBooks.inLetters(n)
    return (tostring(n):gsub("%d", function(d) return ("abdefghjkn"):sub(d + 1, d + 1) end))
end

local function write(path, data)
    local f = assert(io.open(path, "wb"), "cannot write " .. path)
    f:write(data)
    f:close()
    return path
end

-- KOReader's menu font, put into the file whole and without the table that says which letters its
-- signs are, as some programs leave it out. A text in it is written in the font's own numbers.
-- KOReader finds the numbers, so such a page is made inside KOReader alone.
-- @return number the font's object, function text → the text in its numbers
local function namelessFont(add, ref)
    local ffi = require("ffi")
    local face = require("ui/font"):getFace("cfont", 40)
    local where
    for _i, path in ipairs(require("fontlist"):getFontList()) do
        if path:sub(-#face.realname) == face.realname then where = path end
    end
    local f = assert(io.open(assert(where, "the menu font's file"), "rb"))
    local data = f:read("*a")
    f:close()
    local ft2 = ffi.loadlib("freetype", "6")
    local widths, numbers = {}, {}
    for code = 32, 126 do
        local n = tonumber(ft2.FT_Get_Char_Index(face.ftsize.face, code))
        numbers[string.char(code)] = string.format("%04x", n)
        widths[#widths + 1] = n .. " [" .. math.floor(require("ui/rendertext"):getGlyph(face, code).ax / face.size * 1000 + 0.5) .. "]"
    end
    local file = ref(add(string.format("<< /Length %d /Length1 %d >>\nstream\n%s\nendstream", #data, #data, data)))
    local about = ref(add("<< /Type /FontDescriptor /FontName /Nameless /Flags 4 /FontBBox [-500 -300 1500 1000] /ItalicAngle 0 "
        .. "/Ascent 1000 /Descent -300 /CapHeight 700 /StemV 80 /FontFile2 " .. file .. " >>"))
    local letters = ref(add("<< /Type /Font /Subtype /CIDFontType2 /BaseFont /Nameless /CIDSystemInfo << /Registry (Adobe) "
        .. "/Ordering (Identity) /Supplement 0 >> /FontDescriptor " .. about .. " /CIDToGIDMap /Identity /DW 500 /W ["
        .. table.concat(widths, " ") .. "] >>"))
    return add("<< /Type /Font /Subtype /Type0 /BaseFont /Nameless /Encoding /Identity-H /DescendantFonts [" .. letters .. "] >>"),
        function(text) return "<" .. text:gsub(".", function(ch) return assert(numbers[ch], "a letter it does not have") end) .. ">" end
end

--- @return string the path
function PagedBooks.pdf(path, book)
    local objects = {}
    local function add(body) objects[#objects + 1] = body; return #objects end
    local function ref(n) return n .. " 0 R" end
    local catalog, root, info = add(""), add(""), add("")
    local font = add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
    local pages, kids = {}, {}
    local nameless, inNumbers
    for n, lines in ipairs(book.pages) do
        if lines.no_letters and not nameless then nameless, inNumbers = namelessFont(add, ref) end
        local y, out = TOP, { "BT /F1 " .. SIZE .. " Tf" }
        for _i, line in ipairs(lines) do
            local text = type(line) == "table" and line[1] or line
            local up = type(line) == "table" and line.up
            if not up then y = type(line) == "table" and line.y or y end
            out[#out + 1] = string.format("%s %d %d Tm %s Tj", up and "0 1 -1 0" or "1 0 0 1",
                type(line) == "table" and line.x or LEFT, up and line.y or y,
                lines.no_letters and inNumbers(text) or "(" .. winAnsi(text) .. ")")
            if not up then y = y - LEADING end
        end
        out[#out + 1] = "ET"
        local stream = table.concat(out, "\n")
        local content = add(string.format("<< /Length %d >>\nstream\n%s\nendstream", #stream, stream))
        pages[n] = add(string.format(
            "<< /Type /Page /Parent %s /MediaBox [0 0 %d %d] /Resources << /Font << /F1 %s >> >> /Contents %s >>",
            ref(root), WIDTH, HEIGHT, ref(lines.no_letters and nameless or font), ref(content)))
        kids[n] = ref(pages[n])
    end
    objects[root] = string.format("<< /Type /Pages /Count %d /Kids [%s] >>",
        #kids + (book.lost or 0), table.concat(kids, " "))
    -- The contents as a tree: every entry a child of the nearest one above it that is shallower
    local outlines
    if book.toc and #book.toc > 0 then
        outlines = add("")
        local nodes, open = { [0] = { id = outlines, children = {} } }, { [0] = 0 }
        for i, entry in ipairs(book.toc) do
            local depth = entry[3] or 1
            nodes[i] = { id = add(""), children = {}, parent = open[depth - 1] or 0, entry = entry }
            open[depth] = i
            for d in pairs(open) do if d > depth then open[d] = nil end end
            local siblings = nodes[nodes[i].parent].children
            siblings[#siblings + 1] = i
        end
        for i, node in pairs(nodes) do
            local c = node.children
            local family = #c > 0 and string.format(" /First %s /Last %s /Count %d",
                ref(nodes[c[1]].id), ref(nodes[c[#c]].id), #c) or ""
            if i == 0 then
                objects[node.id] = "<< /Type /Outlines" .. family .. " >>"
            else
                local siblings, at = nodes[node.parent].children, nil
                for k, j in ipairs(siblings) do if j == i then at = k end end
                objects[node.id] = string.format("<< /Title (%s) /Parent %s%s%s /Dest [%s /Fit]%s >>",
                    winAnsi(node.entry[1]), ref(nodes[node.parent].id),
                    siblings[at - 1] and " /Prev " .. ref(nodes[siblings[at - 1]].id) or "",
                    siblings[at + 1] and " /Next " .. ref(nodes[siblings[at + 1]].id) or "",
                    ref(assert(pages[node.entry[2]], "a heading on a page that is not there")), family)
            end
        end
    end
    objects[catalog] = "<< /Type /Catalog /Pages " .. ref(root) .. (outlines and " /Outlines " .. ref(outlines) or "") .. " >>"
    objects[info] = string.format("<< /Title (%s) /Author (%s)%s >>", winAnsi(book.title or "A paged book"),
        winAnsi(book.author or "A. Fixture"), book.keywords and " /Keywords (" .. winAnsi(book.keywords) .. ")" or "")
    local out, offsets, size = { "%PDF-1.4\n" }, {}, 9
    for n, body in ipairs(objects) do
        offsets[n] = size
        out[#out + 1] = n .. " 0 obj\n" .. body .. "\nendobj\n"
        size = size + #out[#out]
    end
    out[#out + 1] = string.format("xref\n0 %d\n0000000000 65535 f \n", #objects + 1)
    for n = 1, #objects do out[#out + 1] = string.format("%010d 00000 n \n", offsets[n]) end
    out[#out + 1] = string.format("trailer\n<< /Size %d /Root %s /Info %s >>\nstartxref\n%d\n%%%%EOF\n",
        #objects + 1, ref(catalog), ref(info), size)
    return write(path, table.concat(out))
end

local function be(n, bytes)
    local out = {}
    for i = bytes, 1, -1 do
        out[i] = string.char(n % 256)
        n = math.floor(n / 256)
    end
    return table.concat(out)
end

--- One page: an empty sheet and its text layer (the TXTa chunk of the DjVu specification), a zone
--- for the page, one for each line in it, one for each word in that.
--- @return string the path
function PagedBooks.djvu(path, lines)
    local w, h, char_w, line_h = 1000, 1400, 14, 40
    local text, zones = {}, {}
    local length = 0
    -- type, x, y, width, height, start of the text, its length, the number of zones inside: a
    -- place is told from the zone before it at the same level, else from the one around it
    local function zone(kind, x, y, width, height, start, len, inside)
        zones[#zones + 1] = string.char(kind) .. be(0x8000 + x, 2) .. be(0x8000 + y, 2)
            .. be(0x8000 + width, 2) .. be(0x8000 + height, 2)
            .. be(0x8000 + start, 2) .. be(len, 3) .. be(inside, 3)
    end
    local whole = table.concat(lines, "\n") .. "\n"
    zone(1, 0, 0, w, h, 0, #whole, #lines)
    for i, line in ipairs(lines) do
        local words = {}
        for word in line:gmatch("%S+") do words[#words + 1] = word end
        local width = #line * char_w
        if i == 1 then
            zone(5, 100, 100, width, line_h, 0, #line + 1, #words)
        else
            zone(5, 0, 20, width, line_h, 0, #line + 1, #words)
        end
        local at = 0
        for k, word in ipairs(words) do
            local from = line:find(word, at + 1, true) - 1
            local gap = from - at
            -- (a word is told from the one before it: its right edge, its foot, its text's end)
            zone(6, k == 1 and from * char_w or gap * char_w, 0, #word * char_w, line_h,
                k == 1 and from or gap, #word, 0)
            at = from + #word
        end
        text[i] = line .. "\n"
        length = length + #line + 1
    end
    assert(length == #whole)
    local txta = be(#whole, 3) .. table.concat(text) .. string.char(1) .. table.concat(zones)
    local info = be(w, 2) .. be(h, 2) .. string.char(24, 0, 44, 1, 22, 1)
    local function chunk(name, data)
        return name .. be(#data, 4) .. data .. (#data % 2 == 1 and "\0" or "")
    end
    local body = "DJVU" .. chunk("INFO", info) .. chunk("TXTa", txta)
    return write(path, "AT&TFORM" .. be(#body, 4) .. body)
end

return PagedBooks
