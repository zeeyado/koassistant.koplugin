-- A stand-in for a book KOReader's engine lays out (an EPUB), as the X-Ray's names are looked for in it.
--
-- MockFlowing.new(paragraphs, page_starts): text nodes in document order, a paragraph is a string (one
-- node) or a list of { text, rt = true } parts (ruby annotations are their own nodes, under an rt
-- element); a page is where it begins, { paragraph, offset }, or false for one with nothing on it.
-- xpointers are "<node path>.<char offset>". A range's text works like crengine's getRangeText:
-- paragraphs joined with "\n", rt nodes skipped, soft hyphens dropped; a node's own text
-- (getTextFromXPointer) keeps them. Words are runs of non-separator characters within a node, each CJK
-- character a word.
--
-- Page view (`current_page`): the current page's characters are on screen, one pixel each. The
-- continuous view (`pos` = how far the book is scrolled): a paragraph is a line, `line` high and as far
-- below the one before, a letter 5 wide, everything `margin` from the left; a place is told from the top
-- of the screen for any text of the book, as crengine does there.

local MockFlowing = {}

function MockFlowing.new(paragraphs, page_starts)
    local doc = { info = { number_of_pages = #page_starts }, file = "/books/mock.epub", current_page = 1 }
    local nodes = {}
    for pi, para in ipairs(paragraphs) do
        local parts = type(para) == "string" and { { text = para } } or para
        local k, r = 0, 0
        for _i, part in ipairs(parts) do
            local chars = {}
            for ch in part.text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
            local path
            if part.rt then
                r = r + 1
                path = "/body/p[" .. pi .. "]/ruby[1]/rt[" .. r .. "]/text()[1]"
            else
                k = k + 1
                path = "/body/p[" .. pi .. "]/text()[" .. k .. "]"
            end
            nodes[#nodes + 1] = { pi = pi, path = path, chars = chars, rt = part.rt }
        end
    end
    local by_path = {}
    for ni, n in ipairs(nodes) do by_path[n.path] = ni end
    local function xp(ni, off) return nodes[ni].path .. "." .. off end
    local function parse(x)
        local path, off = x:match("^(.*)%.(%d+)$")
        return by_path[path], tonumber(off)
    end
    local function lin(x)
        local ni, off = parse(x)
        return ni * 1000000 + off
    end
    local SEPS = { ["’"] = true, ["“"] = true, ["”"] = true, ["，"] = true, ["。"] = true }
    local SHY = "\194\173"
    local function isSep(ch) return ch:match("^[%s%p]$") ~= nil or SEPS[ch] end
    local function isCJK(ch)
        local b = ch:byte(1)
        return b and b >= 0xE3 and b <= 0xE9
    end
    local starts, ends = {}, {}
    for ni, n in ipairs(nodes) do
        local chars = n.chars
        local i = 1
        while i <= #chars do
            if isSep(chars[i]) then
                i = i + 1
            elseif isCJK(chars[i]) then
                starts[#starts + 1] = { ni, i - 1 }
                ends[#ends + 1] = { ni, i }
                i = i + 1
            else
                local j = i
                while j <= #chars and (chars[j] == SHY or (not isSep(chars[j]) and not isCJK(chars[j]))) do
                    j = j + 1
                end
                starts[#starts + 1] = { ni, i - 1 }
                ends[#ends + 1] = { ni, j - 1 }
                i = j
            end
        end
    end
    local function posLin(p) return p[1] * 1000000 + p[2] end
    doc.calls = 0
    function doc:getPageXPointer(p)
        local s = page_starts[p]
        if s == false then return "" end -- a page with nothing on it (B878, measured)
        return s and xp(by_path["/body/p[" .. s[1] .. "]/text()[1]"], s[2])
    end
    function doc:endXPointer() return xp(#nodes, #nodes[#nodes].chars) end
    function doc:compareXPointers(a, b)
        self.calls = self.calls + 1
        local la, lb = lin(a), lin(b)
        if lb > la then return 1 elseif lb == la then return 0 end
        return -1
    end
    function doc:getNextVisibleWordStart(x)
        self.calls = self.calls + 1
        local l = lin(x)
        for _i, st in ipairs(starts) do
            if posLin(st) > l then return xp(st[1], st[2]) end
        end
    end
    function doc:getPrevVisibleWordStart(x)
        self.calls = self.calls + 1
        local l, best = lin(x), nil
        for _i, st in ipairs(starts) do
            if posLin(st) < l then best = st else break end
        end
        return best and xp(best[1], best[2])
    end
    function doc:getNextVisibleWordEnd(x)
        self.calls = self.calls + 1
        local l = lin(x)
        for _i, e in ipairs(ends) do
            if posLin(e) > l then return xp(e[1], e[2]) end
        end
    end
    function doc:getTextFromXPointer(x)
        local ni = parse(x)
        return table.concat(nodes[ni].chars)
    end
    function doc:getTextFromXPointers(a, b)
        self.calls = self.calls + 1
        local na, oa = parse(a)
        local nb, ob = parse(b)
        local out, last_pi = {}, nil
        for ni = na, nb do
            local n = nodes[ni]
            if last_pi and n.pi ~= last_pi then out[#out + 1] = "\n" end
            last_pi = n.pi
            if not n.rt then
                local from = (ni == na) and oa + 1 or 1
                local to = (ni == nb) and ob or #n.chars
                for i = from, to do
                    if n.chars[i] ~= SHY then out[#out + 1] = n.chars[i] end
                end
            end
        end
        return table.concat(out)
    end
    function doc:getScreenBoxesFromPositions(a, b)
        local la, lb = lin(a), lin(b)
        if self.pos then
            local boxes, na, oa = {}, parse(a)
            local nb, ob = parse(b)
            for ni = na, nb do
                local from, to = ni == na and oa or 0, ni == nb and ob or #nodes[ni].chars
                boxes[#boxes + 1] = { x = self.margin + from * 5, y = (nodes[ni].pi - 1) * self.line - self.pos,
                    w = (to - from) * 5, h = self.line - 4 }
            end
            return boxes
        end
        local ps, pe = page_starts[self.current_page], page_starts[self.current_page + 1]
        local ls = by_path["/body/p[" .. ps[1] .. "]/text()[1]"] * 1000000 + ps[2]
        local le = pe and (by_path["/body/p[" .. pe[1] .. "]/text()[1]"] * 1000000 + pe[2]) or math.huge
        if la >= le or lb <= ls then return { { x = 0, y = 900, w = 10, h = 10 } } end
        return { { x = la % 1000000, y = 20, w = lb - la, h = 10, node = math.floor(la / 1000000) } }
    end
    -- the layout and the continuous view
    doc._document, doc.line, doc.margin, doc.hash = doc, 24, 10, 1
    function doc:getDocumentRenderingHash() return self.hash end
    function doc:getPageMargins() return { left = self.margin } end
    function doc:getCurrentPos() return self.pos or 0 end
    function doc:getPosFromXPointer(x) return (nodes[(parse(x))].pi - 1) * self.line end
    function doc:getPageFromXPointer(x)
        local at = 1
        for p = 1, #page_starts do
            local start = self:getPageXPointer(p)
            if start ~= "" and lin(start) <= lin(x) then at = p end
        end
        return at
    end
    function doc:getCurrentPage()
        if not self.pos then return self.current_page end
        local pi = math.min(#paragraphs, math.floor(self.pos / self.line) + 1)
        return self:getPageFromXPointer("/body/p[" .. pi .. "]/text()[1].0")
    end
    function doc:getXPointer() return self:getPageXPointer(self:getCurrentPage()) end
    return doc
end

return MockFlowing
