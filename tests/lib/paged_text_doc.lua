--[[
A stand-in for a reflowable KOReader document: one text cut into pages.

A place in the text is the pointer "at:<bytes before it>", the same in every layout, as an
xpointer is; a layout is the list of bytes at which its pages start. Two stand-ins made of the
same text with other cuts are the same book at two font sizes.

    local Doc = require("paged_text_doc")
    local doc = Doc.new(text, { 0, 310, 655 })           -- three pages
    local doc = Doc.new(text, cuts, { no_start = { [4] = true }, no_end = true })

  no_start[page]   that page has no start of its own (an empty pointer: measured on a MOBI's
                   last page, which holds nothing, and on a blank page between two chapters);
                   while the reader is on it the document's own position is empty too, and the
                   page of an empty pointer is page 1, as measured
  no_end           the engine cannot tell where the book ends (a last page that is a picture)
  paged            a document with fixed pages (a PDF)
  file             the book's path (doc.file)

doc.page is the page the reader is on. A range from a place to itself is answered with one
letter, as the engine does (measured; tests/scenarios/s23_page_without_start.lua).
]]

local Doc = {}

local function offset(xp)
    return type(xp) == "string" and tonumber(xp:match("^at:(%d+)$")) or nil
end

function Doc.pointer(bytes)
    return "at:" .. bytes
end

function Doc.new(text, cuts, opts)
    opts = opts or {}
    local no_start = opts.no_start or {}
    local total = #cuts
    local doc = {
        info = { number_of_pages = total, has_pages = opts.paged or false },
        file = opts.file,
        page = 1,
        calls = { texts = 0 },
    }
    -- a layout's own number: other cuts, another layout
    function doc:getDocumentRenderingHash()
        local sum = total
        for page = 1, total do sum = (sum * 31 + cuts[page]) % 2147483647 end
        return sum + 1
    end
    function doc:getCurrentPage() return self.page end
    function doc:getPageXPointer(page)
        if page < 1 or page > total or no_start[page] then return "" end
        return Doc.pointer(cuts[page])
    end
    function doc:getTextFromXPointers(a, b)
        self.calls.texts = self.calls.texts + 1
        local from, to = offset(a), offset(b)
        if not from or not to or to < from then return "" end
        if to == from then return text:match("^.[\128-\191]*", from + 1) or "" end
        return text:sub(from + 1, to)
    end
    function doc:compareXPointers(a, b)
        local x, y = offset(a), offset(b)
        if not x or not y then return nil end
        if y > x then return 1 elseif y < x then return -1 end
        return 0
    end
    function doc:isXPointerInDocument(xp)
        local at = offset(xp)
        return at ~= nil and at <= #text
    end
    function doc:getPageFromXPointer(xp)
        local at = offset(xp)
        local found = 1
        if not at then return found end
        for page = 1, total do
            if not no_start[page] and cuts[page] <= at then found = page end
        end
        return found
    end
    -- what the extractor's "end of the book" asks: the reader's place, the last page's own text
    function doc:getXPointer() return self:getPageXPointer(self.page) end
    function doc:gotoXPointer(xp) self.page = self:getPageFromXPointer(xp) end
    function doc:gotoPage(page) self.page = page end
    function doc:gotoPos(pos) if pos == 0 then self.page = 1 end end
    function doc:getTextFromPositions()
        if opts.no_end then return nil end
        local last = total
        while last > 1 and no_start[last] do last = last - 1 end
        return { text = text:sub(cuts[last] + 1), pos0 = Doc.pointer(cuts[last]), pos1 = Doc.pointer(#text) }
    end
    return doc
end

--- Page starts for a text: one at each given byte, and inside a stretch one after about `size`
--- bytes, at a space (never inside a word or a character).
function Doc.cuts(text, at, size)
    local wanted = {}
    for _i, bytes in ipairs(at or { 0 }) do wanted[bytes] = true end
    local out = {}
    local since = 0
    for bytes = 0, #text - 1 do
        local start = wanted[bytes] or (size and since >= size and text:sub(bytes, bytes) == " ")
        if bytes == 0 or start then
            out[#out + 1] = bytes
            since = 0
        end
        since = since + 1
    end
    return out
end

return Doc
