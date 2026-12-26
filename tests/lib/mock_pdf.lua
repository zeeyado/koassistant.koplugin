-- A stand-in for a PDF KOReader has open (B956): pages of printed lines, each word with its box.
--
-- MockPdf.new({ { "a printed line", "the next one" }, false, {} }, fields): a page is its lines, `false`
-- one that cannot be loaded, `{}` a blank one. A line is cut into words at its spaces, and where a "|"
-- stands KOReader cut the word itself (after a typeset sign, between Chinese characters): no gap is
-- printed there. A letter is 5 wide, a space 3, a line 10 high and 12 below the last one.
-- `koptinterface:findAllMatches` finds words as KOReader's own search does (frontend/document/
-- koptinterface.lua, all_matches): word by word against what is printed, one word also inside a longer
-- one unless a space stands before and after it.

local MockPdf = {}

local function width(word) return 5 * select(2, word:gsub("[^\128-\191]", "")) end

local function printed(texts)
    local lines = {}
    for row, text in ipairs(texts) do
        local line, x = {}, 0
        for word in text:gmatch("%S+") do
            for part in word:gmatch("[^|]+") do
                line[#line + 1] = { word = part, x0 = x, y0 = row * 12, x1 = x + width(part), y1 = row * 12 + 10 }
                x = x + width(part)
            end
            x = x + 3
        end
        lines[row] = line
    end
    return lines
end

local function wordsOf(pattern)
    local words = {}
    for word in pattern:gmatch("%S+") do
        if word:find("[\227-\233][\128-\191][\128-\191]") then
            for ch in word:gmatch("[%z\1-\127\194-\244][\128-\191]*") do words[#words + 1] = ch end
        else
            words[#words + 1] = word:lower()
        end
    end
    return words
end

local function findAll(lines, pattern)
    local boxes, words = {}, {}
    local want, whole = wordsOf(pattern), pattern:sub(1, 1) == " " and pattern:sub(-1) == " "
    for _i, line in ipairs(lines) do
        for _j, w in ipairs(line) do words[#words + 1] = w end
    end
    for first = 1, #words - #want + 1 do
        local all = #want > 0
        for k, part in ipairs(want) do
            local word = words[first + k - 1].word:lower()
            if #want == 1 then
                if whole then
                    all = word:gsub("^%p+", ""):gsub("%p+$", ""):gsub("[\226][\128][\152-\157]", "") == part
                else
                    all = word:find(part, 1, true) ~= nil
                end
            elseif k == 1 then
                all = word:sub(-#part) == part
            elseif k == #want then
                all = word:sub(1, #part) == part
            else
                all = word == part
            end
            if not all then break end
        end
        for k = 1, all and #want or 0 do
            local w = words[first + k - 1]
            boxes[#boxes + 1] = { x = w.x0, y = w.y0, w = w.x1 - w.x0, h = w.y1 - w.y0 }
        end
    end
    return boxes
end

--- A page's text as KOReader hands over its words (getPageTextBoxes), set on two lines; none = a
--- page that is a picture.
function MockPdf.boxes(text)
    local words = {}
    for word in (text or ""):gmatch("%S+") do words[#words + 1] = word end
    if #words == 0 then return {} end
    local half = math.ceil(#words / 2)
    return printed({ table.concat(words, " ", 1, half), table.concat(words, " ", half + 1) })
end

function MockPdf.new(pages, fields)
    local doc = { file = "/books/mock.pdf", provider = "mupdf", reads = 0, configurable = {},
        info = { number_of_pages = #pages, has_pages = true } }
    function doc:getPageText(p)
        self.reads = self.reads + 1
        if not pages[p] then error("cannot open page #" .. tostring(p)) end
        return printed(pages[p])
    end
    doc.koptinterface = {
        findAllMatches = function(_self, document, pattern, _any_case, p)
            return findAll(document:getPageText(p), pattern)
        end,
    }
    for k, v in pairs(fields or {}) do doc[k] = v end
    return doc
end

return MockPdf
