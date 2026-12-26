--[[--
The text of a page of a page-based document (PDF, DjVu, comic archive), read one way by every
feature that reads one.

KOReader hands such a page over as its printed lines, each an array of words with their boxes.
Three things stand between that and text:

- KOReader ends a word of a PDF at a space, but also right after a curly quote, a dash, an
  ellipsis, a joiner or a CJK character. "don’t" arrives as "don’" and "t", a Chinese line as its
  single characters. Whether a space stood between two pieces is told by the gap between their
  boxes.
- A word the print broke at a line's end arrives in two halves, the first with its hyphen.
- Nothing says where a paragraph begins. page_paragraphs.lua tells by how the page is set, and a line
  break stands before each, as in the text of an EPUB.

And there are pages whose letters are missing: they look right, and their file does not say which
letters its signs are. They count as pages without text (lettersMissing).

A part of the book that begins or ends at a heading is cut on the heading's page at the line it is
printed on (FixedPage.between).

The line a book prints again at the head or the foot of its pages (the chapter's title, the author's
name) is part of the page's text and not of what is read there: where a name is looked for, such
lines are left out (FixedPage.eachBody).

A long run of pages is read by a child process while the screen goes on (rangeText), where the code
that asks can wait for it.

No settings and no gate: who may read the text is the caller's question.

@module koassistant.request.fixed_page
]]

local logger = require("koassistant.core.logger")
local PageParagraphs = require("koassistant.request.page_paragraphs")
local RightToLeft = require("koassistant.request.right_to_left")

local FixedPage = {}

-- The widest gap inside a word cut by KOReader, in shares of the line's height. Measured on 20
-- PDFs: inside a word the gap is 0, the narrowest space of a tight font 0.10.
local WORD_GAP = 0.05
-- Two characters of a script without spaces between its words run on up to this (KOReader's own
-- figure for its selections); past it they are two cells of a table, or two columns.
local CJK_GAP = 0.8

local CHAR = "[\1-\127\194-\244][\128-\191]*"

--- The code point of a text's first or last character, 0 when it has none.
local function codeOf(ch)
    local a, b, c, d = (ch or ""):byte(1, 4)
    if not a then return 0 end
    if a < 0x80 then return a end
    if a < 0xE0 then return a % 32 * 64 + (b or 0x80) % 64 end
    if a < 0xF0 then return (a % 16 * 64 + (b or 0x80) % 64) * 64 + (c or 0x80) % 64 end
    return ((a % 8 * 64 + (b or 0x80) % 64) * 64 + (c or 0x80) % 64) * 64 + (d or 0x80) % 64
end
local function firstChar(s) return s:match("^" .. CHAR) end
local function lastChar(s) return s:match(CHAR .. "$") end

--- A character of a script written without spaces between its words (Chinese, Japanese, their
--- punctuation and full-width forms). Korean has spaces.
local function isCJK(code)
    return code >= 0x3000 and (code <= 0x30FF
        or code >= 0x31F0 and code <= 0x31FF
        or code >= 0x3400 and code <= 0x4DBF
        or code >= 0x4E00 and code <= 0x9FFF
        or code >= 0xF900 and code <= 0xFAFF
        or code >= 0xFF01 and code <= 0xFF9F
        or code >= 0x20000 and code <= 0x3FFFF)
end

--- A letter, of any script (what is left of a script's own punctuation does no harm here).
local function isLetter(code)
    if code < 0x80 then return code >= 65 and code <= 90 or code >= 97 and code <= 122 end
    return code >= 0xC0 and code ~= 0xD7 and code ~= 0xF7
        and not (code >= 0x2000 and code <= 0x2BFF)
        and not (code >= 0x3000 and code <= 0x303F)
end
local function isDigit(code) return code >= 48 and code <= 57 end

-- The capital of one character: KOReader's table where it loads (Latin with accents, Greek,
-- Cyrillic: two bytes each; broken UTF-8 would end the app there, so nothing else is handed over),
-- ASCII alone otherwise
local upper = string.upper
do
    local ok, Utf8Proc = pcall(require, "ffi/utf8proc")
    if ok and type(Utf8Proc) == "table" and type(Utf8Proc.uppercase_dumb) == "function" then
        upper = function(ch)
            local lead = ch:byte()
            if #ch ~= 2 or lead < 194 or lead > 223 then return ch:upper() end
            local done, out = pcall(Utf8Proc.uppercase_dumb, ch)
            return done and out or ch
        end
    end
end
local function startsSmall(word)
    local ch = firstChar(word)
    return ch ~= nil and upper(ch) ~= ch
end

local function hasBox(w) return w.x0 and w.x1 and w.y0 and w.y1 end

--- Did a space stand between two neighbouring words of one printed line?
local function spaceBetween(a, b)
    local last = a.word:byte(-1)
    if last <= 32 or b.word:byte(1) <= 32 then return false end  -- (a DjVu's word can hold one)
    if last < 0x80 then return true end
    local code = codeOf(lastChar(a.word))
    local cjk = isCJK(code)
    if not (cjk or code >= 0x2000 and code <= 0x206F) or not (hasBox(a) and hasBox(b)) then return true end
    -- (the second piece stands to the left where the line runs from the right)
    local gap = math.max(b.x0 - a.x1, a.x0 - b.x1) / math.max(b.y1 - b.y0, 0.01)
    if gap < WORD_GAP then return false end
    return not (cjk and gap < CJK_GAP and isCJK(codeOf(firstChar(b.word))))
end

--- How a printed line's last word goes on in the next line's first: the last word as it is kept,
--- and what stands between the two.
--- @return string, string
local function acrossLines(word, next_word)
    local head = word:match("^(.+)%-$") or word:match("^(.+)\226\128\144$") or word:match("^(.+)\194\173$")
    if head then
        local before, after = codeOf(lastChar(head)), codeOf(firstChar(next_word))
        -- a word the print broke
        if isLetter(before) and startsSmall(next_word) then return head, "" end
        -- a hyphen of the word's own: a double name, a year, a number
        if (isLetter(before) or isDigit(before)) and (isLetter(after) or isDigit(after)) then
            return head .. "-", ""
        end
        return word, " "
    end
    if isCJK(codeOf(lastChar(word))) and isCJK(codeOf(firstChar(next_word))) then return word, "" end
    return word, " "
end

--- Do two words stand side by side? KOReader can cut one printed row into several lines (a
--- table's cells, a wide gap).
local function sameRow(a, b)
    if not (hasBox(a) and hasBox(b)) then return false end
    return math.min(a.y1, b.y1) - math.max(a.y0, b.y0) > 0.5 * math.min(a.y1 - a.y0, b.y1 - b.y0)
end

local function eachWord(line, fn)
    if type(line) ~= "table" then return end
    for i = 1, #line do
        local w = line[i]
        if type(w) == "table" and type(w.word) == "string" and w.word ~= "" then fn(w) end
    end
end

--- One printed line as text.
--- @param line table array of { word, x0, y0, x1, y1 }
--- @return string "" for a line without words
function FixedPage.lineText(line)
    local out, last = {}, nil
    eachWord(line, function(w)
        if last and spaceBetween(last, w) then out[#out + 1] = " " end
        out[#out + 1] = w.word
        last = w
    end)
    return table.concat(out)
end

-- The words of a page's printed lines in turn, as running text has them: fn(the word as it is kept,
-- what stands between it and the next one, the printed word). `starts` = the lines that begin a
-- paragraph (PageParagraphs.starts)
local function eachRunning(lines, starts, fn)
    local last, line_of_last
    for i, line in ipairs(lines) do
        eachWord(line, function(w)
            if last then
                local kept, between = last.word, ""
                if line_of_last == i or sameRow(last, w) then
                    if spaceBetween(last, w) then between = " " end
                elseif starts and starts[line] then
                    between = "\n"
                else
                    kept, between = acrossLines(last.word, w.word)
                end
                fn(kept, between, last)
            end
            last, line_of_last = w, i
        end)
    end
    if last then fn(last.word, "", last) end
end

--- A page's printed lines as running text.
--- @param lines table array of lines (see lineText)
--- @param starts table|nil those that begin a paragraph (PageParagraphs.starts): a line break
---   stands before each
--- @return string
function FixedPage.join(lines, starts)
    local out = {}
    eachRunning(lines, starts, function(kept, between)
        out[#out + 1] = kept
        if between ~= "" then out[#out + 1] = between end
    end)
    return table.concat(out)
end

-- A heading on its page ------------------------------------------------------------------------
-- KOReader's contents of such a document name a heading's page, not its place there. The heading
-- is looked for by its words among the page's printed lines (measured on 20 PDFs: 96% are found,
-- the others are not printed on the page: a cover, a title the file's maker typed).

-- Letters and digits alone: what a title in the contents and the printed one share, whatever
-- signs, spaces and joined letters (one character for "fi") either of them is set with
local JOINED = { ["\239\172\128"] = "ff", ["\239\172\129"] = "fi", ["\239\172\130"] = "fl",
    ["\239\172\131"] = "ffi", ["\239\172\132"] = "ffl" }
local function bare(text)
    text = text:gsub("\239\172[\128-\132]", JOINED):gsub("\226[\128\129][\128-\191]", "")
        :gsub("\194[\160-\191]", ""):gsub("\227\128\128", ""):gsub("[%s%p%c]", "")
    return text
end
local function capitals(text) return (text:gsub(CHAR, upper)) end

-- "3.1 Results", "IV. Results", "Chapter 3: Results" without what counts them
local function withoutNumber(title)
    return title:match("^%s*%d[%d%.]*[%s%)%:%-]+(%S.*)$")
        or title:match("^%s*[IVXLC]+[%.%)%:]%s*(%S.*)$")
        or title:match("^%s*%a+%s+%d+[%.%:%s%-]+(%S.*)$")
end
-- Is what a printed heading has in front of its title a number ("31", "CHAPTER3", "IV", "B")?
local function isNumber(prefix)
    return #prefix <= 14 and prefix:match("^%D*%d+%a?$") ~= nil
        or prefix:match("^[IVXLC]+$") ~= nil or prefix:match("^%u$") ~= nil
end

local function lineBox(line)
    local box, heights, n = nil, 0, 0
    eachWord(line, function(w)
        if not hasBox(w) then return end
        box = box or { x0 = w.x0, y0 = w.y0, x1 = w.x1, y1 = w.y1 }
        box.x0, box.y0 = math.min(box.x0, w.x0), math.min(box.y0, w.y0)
        box.x1, box.y1 = math.max(box.x1, w.x1), math.max(box.y1, w.y1)
        heights, n = heights + w.y1 - w.y0, n + 1
    end)
    if box then box.height = heights / n end
    return box or false
end

--- The lines a heading is printed on: up to five in a row that hold its words and nothing else;
--- else its words without their number, or with one the contents leave out; else the line that
--- begins with them (a heading set at the head of its paragraph). Among equals the tallest line:
--- the page's running head repeats the title in a smaller type, or in the same one above it. A
--- number alone in the page's last line is the page's, never the heading of chapter 7.
--- @param boxes table the lines' boxes (lineBox)
--- @return table|nil { first, last, x0, x1, y0 }
local function headingOn(lines, boxes, title)
    local as_printed = bare(title)
    local whole = capitals(as_printed)
    if whole == "" then return nil end
    local short = withoutNumber(title)
    short = short and capitals(bare(short)) or ""
    local plain, texts = {}, {}
    for i, line in ipairs(lines) do
        plain[i] = bare(FixedPage.lineText(line))
        texts[i] = capitals(plain[i])
    end
    local best
    local function offer(rank, first, last)
        local height = boxes[first] and boxes[first].height or 0
        if not best or rank < best.rank or rank == best.rank and (height > best.height * 1.05
                or best.first <= 2 and height > best.height * 0.95) then
            best = { rank = rank, height = height, first = first, last = last }
        end
    end
    for first = 1, #lines do
        local joined = ""
        for last = first, texts[first] ~= "" and math.min(first + 4, #lines) or 0 do
            joined = joined .. texts[last]
            local more = #joined - #whole
            if joined == whole then
                if last < #lines or not whole:match("^%d+$") then offer(1, first, last) end
                break
            elseif #short >= 3 and joined == short or #whole >= 3 and more > 0
                    and joined:sub(-#whole) == whole and isNumber(joined:sub(1, more)) then
                offer(2, first, last)
                break
            elseif last == first and #whole >= 8 and plain[first]:sub(1, #as_printed) == as_printed then
                offer(3, first, last)
                break
            elseif more > 14 then
                break
            end
        end
    end
    if not best then return nil end
    -- (its number in a line of its own, where the print sets it far from the words)
    local beside = best.first - 1
    if boxes[beside] and boxes[best.first] and isNumber(texts[beside]) and sameRow(boxes[beside], boxes[best.first]) then
        best.first = beside
    end
    for i = best.first, best.last do
        local box = boxes[i]
        if box then
            best.x0, best.x1 = math.min(best.x0 or box.x0, box.x0), math.max(best.x1 or box.x1, box.x1)
            best.y0 = math.min(best.y0 or box.y0, box.y0)
        end
    end
    return best
end

--- Does a line stand before a heading? In the heading's own column its height on the page tells
--- (a file can hold its lines in another order than the page shows them), beside that column its
--- place in the file, which goes column by column.
local function standsBefore(boxes, i, heading)
    if i >= heading.first and i <= heading.last then return false end
    local box = boxes[i]
    if box and heading.y0 and box.x0 < heading.x1 and heading.x0 < box.x1 then
        return (box.y0 + box.y1) / 2 < heading.y0
    end
    return i < heading.first
end

--- What of a page's printed lines stands between two of its headings.
--- @param lines table array of lines (see lineText)
--- @param from string|nil the title it begins with
--- @param upto string|nil the title it ends before
--- @return table lines
--- @return boolean, boolean whether each was found: one that was not cuts nothing
function FixedPage.between(lines, from, upto)
    local boxes = {}
    for i, line in ipairs(lines) do boxes[i] = lineBox(line) end
    local first = from and headingOn(lines, boxes, from)
    local last = upto and headingOn(lines, boxes, upto)
    if first and last and not standsBefore(boxes, first.first, last) then last = nil end
    local kept = {}
    for i, line in ipairs(lines) do
        if not (first and standsBefore(boxes, i, first)) and (not last or standsBefore(boxes, i, last)) then
            kept[#kept + 1] = line
        end
    end
    return kept, first ~= nil, last ~= nil
end

-- A running head or foot ----------------------------------------------------------------------
-- What a book prints again on page after page is known by its place: the same letters at the same
-- height, among the outermost lines, on at least two of the four nearest pages of the same side of
-- the sheet (left and right pages have their own). Measured on 22 PDFs and DjVus with text: 13 have
-- one on most of their pages, and next to nothing else answers to this.

-- Lines from either end of a page that can be one
local OUTER = 3
local SAME_SIDE = { -4, -2, 2, 4 }
local AROUND = 4

local function outerLines(lines)
    local rows, outer = {}, {}
    for i, line in ipairs(lines) do
        local box = lineBox(line)
        if box then rows[#rows + 1] = { line = i, y = (box.y0 + box.y1) / 2, height = box.y1 - box.y0 } end
    end
    table.sort(rows, function(a, b)
        if a.y ~= b.y then return a.y < b.y end
        return a.line < b.line
    end)
    for i, row in ipairs(rows) do
        if i <= OUTER or i > #rows - OUTER then
            -- (without its digits: the page's number is another one each time)
            row.letters = capitals(bare(FixedPage.lineText(lines[row.line]))):gsub("%d", "")
            if #row.letters >= 3 then outer[#outer + 1] = row end
        end
    end
    return outer
end

-- The numbers of a page's lines that are its running head and foot, ascending; nil without any
local function runningLines(outer, page)
    local found
    for _i, row in ipairs(outer[page]) do
        local times = 0
        for _j, off in ipairs(SAME_SIDE) do
            for _k, other in ipairs(outer[page + off] or {}) do
                if other.letters == row.letters
                        and math.abs(other.y - row.y) <= math.max(other.height, row.height) then
                    times = times + 1
                    break
                end
            end
        end
        if times >= 2 then
            found = found or {}
            found[#found + 1] = row.line
        end
    end
    if found then table.sort(found) end
    return found
end

local function without(lines, left_out)
    if not left_out or type(lines) ~= "table" then return lines end
    local out, kept_lines = {}, {}
    for _i, n in ipairs(left_out) do out[n] = true end
    for i, line in ipairs(lines) do
        if not out[i] then kept_lines[#kept_lines + 1] = line end
    end
    return kept_lines
end

-- What stands where a letter should: the sign for "no letter known" (KOReader's PDF engine puts it
-- for every letter of a font that comes without its table of letters), the ranges a font may use
-- as it likes, and codes that are no signs at all
local NO_LETTERS = { "\239\191\189", "\238[\128-\191][\128-\191]", "\239[\128-\163][\128-\191]",
    "\243[\176-\191][\128-\191][\128-\191]", "\194[\128-\159]", "[\1-\8\14-\31\127]" }

--- Are the letters of a text missing? True where more than half of its signs are none. What such a
--- page looks like on the screen says nothing about it.
--- @param text string|nil
--- @return boolean
function FixedPage.lettersMissing(text)
    local missing = 0
    for _i, signs in ipairs(NO_LETTERS) do
        if text and text:find(signs) then missing = missing + select(2, text:gsub(signs, "")) end
    end
    return missing > 0 and missing * 2 > select(2, text:gsub("[^%s\128-\191]", ""))
end

-- A page's printed lines, or its text where a document answers with that
local function pageLines(document, page)
    -- KOReader's general function asks the PAGE for its words, which a DjVu's page does not know:
    -- there the document answers
    if document.provider == "djvulibre" then return document:getPageTextBoxes(page) end
    return document:getPageText(page)
end

--- What KOReader hands over for a page, as its text.
--- @param got table|string|nil the page's printed lines, or its text where a document answers so
--- @param part table|nil the lines that are asked for, when not all are: where a paragraph begins is
---   told by the whole page
--- @return string "" for a page without text, or one whose letters are missing
function FixedPage.asText(got, part)
    local text = type(got) == "table" and FixedPage.join(part or got, PageParagraphs.starts(got))
        or type(got) == "string" and got or ""
    return FixedPage.lettersMissing(text) and "" or text
end

--- The text of one page. Raises an error where the page cannot be read.
--- @param document table KOReader's document
--- @param page number raw page
--- @param left_out table|nil the numbers of the lines that are not to be in it (eachBody)
--- @return string "" for a page without text (a scan, a picture, a blank page, one whose letters
---   are missing)
function FixedPage.text(document, page, left_out)
    local got = pageLines(document, page)
    return FixedPage.asText(got, without(got, left_out))
end

--- That text, and its printed lines one by one: for what is told by how a page is set (a heading
--- that stands alone in its line).
--- @return string, table the lines as strings, those without words left out
function FixedPage.textAndLines(document, page)
    local got = pageLines(document, page)
    local text, printed = FixedPage.asText(got), {}
    if type(got) ~= "table" then
        for line in text:gmatch("[^\r\n]+") do printed[#printed + 1] = line end
    elseif text ~= "" then
        for _i, line in ipairs(got) do
            local words = FixedPage.lineText(line)
            if words ~= "" then printed[#printed + 1] = words end
        end
    end
    return text, printed
end

--- That text word by word, each with the place it is printed at: put together, the pieces are the
--- text.
--- @return table { { text = the word as it is kept and what stands after it, word = the printed
---   word: { word, x0, y0, x1, y1 } on the page }, ... }; a word the print broke is two of them
function FixedPage.pieces(document, page, left_out)
    local got, pieces = pageLines(document, page), {}
    local lines = without(got, left_out)
    if type(lines) ~= "table" or FixedPage.lettersMissing(FixedPage.join(lines)) then return pieces end
    eachRunning(lines, PageParagraphs.starts(got), function(kept, between, word)
        pieces[#pieces + 1] = { text = kept .. between, word = word }
    end)
    return pieces
end

--- Every page of a run in turn: its text without its running head and foot, for whoever looks for
--- names in it. A page that cannot be read has no text. It reads a few pages around the run too.
--- @param document table KOReader's document
--- @param first number
--- @param last number
--- @param fn function fn(page, text, left_out): the numbers of the lines left out, nil for none
function FixedPage.eachBody(document, first, last, fn)
    local total = document.info and document.info.number_of_pages or last
    local lines, outer, unread, why = {}, {}, 0, nil
    for page = first, last do
        for near = math.max(1, page - AROUND), math.min(total, page + AROUND) do
            if not outer[near] then
                local ok, got = pcall(pageLines, document, near)
                local inside = near >= first and near <= last
                if not ok then
                    if inside then unread, why = unread + 1, got end
                    got = nil
                end
                outer[near] = type(got) == "table" and outerLines(got) or {}
                if inside then lines[near] = got or {} end
            end
        end
        local left_out = runningLines(outer, page)
        fn(page, FixedPage.asText(lines[page], without(lines[page], left_out)), left_out)
        lines[page], outer[page - AROUND] = nil, nil
    end
    if unread > 0 then
        logger.warn("FixedPage: pages that could not be read:", unread, "of", last - first + 1, why)
    end
end

--- Whether KOReader finds text on a page: its own test for what a long press there selects from
--- (KoptInterface:getTextBoxes; one line, a scanner's stamp, is none), which it keeps for the
--- pages last asked about. A page whose letters are missing has none.
--- @param document table KOReader's document
--- @param page number raw page
--- @return boolean
function FixedPage.hasText(document, page)
    local lines = FixedPage.hasWords(document, page)
    return lines and not FixedPage.lettersMissing(FixedPage.join(lines))
end

--- Whether KOReader takes a page's words from the file, whatever they are worth: else it
--- looks for them in the page's picture.
--- @return table|boolean  them, or false
function FixedPage.hasWords(document, page)
    local ok, lines = pcall(document.getPageTextBoxes, document, page)
    return ok and type(lines) == "table" and #lines > 1 and document.configurable.forced_ocr ~= 1 and lines or false
end

-- KOReader's running clock, in milliseconds
local function clock()
    local ok, time = pcall(require, "ui/time")
    return ok and type(time) == "table" and time.now and time.to_ms and time.to_ms(time.now()) or 0
end

--- For a child process, before it reads its first page: the file opened anew, for the child alone.
--- A child shares the app's place in every file the app holds open, and MuPDF reads a PDF from its
--- file all the time: when the app draws a page meanwhile, each gets the other's bytes, and what the
--- app then takes for a damaged file it "repairs" for good (every page wrong until the book is
--- opened again, B1069). KOReader's other engines keep what they read to themselves.
--- @param document table KOReader's document, the child's own copy
--- @return boolean false where it cannot be done: a PDF opened with a password, a text MuPDF lays
---   out itself. The child then reads the app's file, which is safe only while nobody turns a page
function FixedPage.ownFile(document)
    if document.provider ~= "mupdf" then return true end
    if document.is_reflowable then return false end
    local ok, fresh = pcall(function() return require("ffi/mupdf").openDocument(document.file) end)
    if not ok or not fresh or fresh:needsPassword() then return false end
    -- (never let go of the shared one: closing it moves the app's place in the file)
    FixedPage.shared_file = document._document
    document._document = fresh
    return true
end

-- The pages read last, per open document: a run can need the same ones twice (an update reads to
-- the reader's place, then what is new), and the next run on the book most of them again
local KEEP_BYTES = 2 * 1024 * 1024
local kept = setmetatable({}, { __mode = "k" })
local function keptOf(document)
    local of, repaired = kept[document], RightToLeft.reads(document)
    -- (its switch, flipped in between, changes what the pages say)
    if not of or of.repaired ~= repaired then
        of = { texts = {}, size = 0, repaired = repaired }
        kept[document] = of
    end
    return of
end
local function keptText(document, page) return keptOf(document).texts[page] end
local function keepText(document, page, text)
    -- (MuPDF lays such a text out anew with every font size)
    if document.is_reflowable then return end
    local of = keptOf(document)
    if of.texts[page] or of.size + #text > KEEP_BYTES then return end
    of.texts[page], of.size = text, of.size + #text
end

-- When the rest of a run goes to a child process, in milliseconds: once the app has read for SOON
-- and the rest would take it LONG, or in a run nobody watches as much again
local SOON, LONG = 300, 1000

--- The text of a run of raw pages, a line break between two. The pages the reader has hidden are
--- left out, and a page that cannot be read costs its own text alone. In a run that can wait
--- (Waiting.run) a long one is read by a child process, and the screen goes on.
--- @param document table KOReader's document
--- @param from_page number
--- @param to_page number
--- @param max_bytes number|nil no further page once the text is this long
--- @param from table|nil the heading the text begins with, { title, page } (ScopeResolver.section)
--- @param upto table|nil the heading it ends before. Where that one stands on the page after
---   `to_page`, the lines above it there belong to the text; none of that page where it is not found
--- @return string
function FixedPage.rangeText(document, from_page, to_page, max_bytes, from, upto)
    local has_hidden = document.hasHiddenFlows and document:hasHiddenFlows()
    local function hidden(page) return has_hidden and document:getPageFlow(page) ~= 0 end
    -- the headings on a page that the text begins with or ends before
    local function headings(page)
        return from and from.page == page and from.title, upto and upto.page == page and upto.title
    end
    local pages, size, unread, why = {}, 0, 0, nil
    local by_child, read_here = {}, 0
    local function visibleText(page)
        if hidden(page) then return nil end
        local begin, stop = headings(page)
        if begin or stop then
            local got, part, ends_here = pageLines(document, page), nil, page <= to_page
            if type(got) == "table" then
                local lines, _found, stopped = FixedPage.between(got, begin, stop)
                part, ends_here = lines, ends_here or stopped and #lines > 0
            end
            return ends_here and FixedPage.asText(got, part) or nil
        end
        if page > to_page then return nil end
        local text = by_child[page] or keptText(document, page)
        if not text then
            text = FixedPage.text(document, page)
            read_here = read_here + 1
            keepText(document, page, text)
        end
        return text
    end
    -- The whole pages from here on, read by a child process
    local Waiting = package.loaded["koassistant.ui.waiting"]
    local function readBeside(first)
        local rest = {}
        for page = first, to_page do
            local begin, stop = headings(page)
            if not (begin or stop or hidden(page) or keptText(document, page)) then rest[#rest + 1] = page end
        end
        local _ = require("koassistant.core.gettext")
        local message = require("ffi/util").template(_("Reading pages %1–%2… (tap to cancel)"), from_page, to_page)
        local done, texts = Waiting.beside(message, function()
            if not FixedPage.ownFile(document) then return nil end
            local read, bytes = {}, size
            for _i, page in ipairs(rest) do
                local ok, text = pcall(FixedPage.text, document, page)
                if ok then
                    read[page], bytes = text, bytes + #text
                    if max_bytes and bytes >= max_bytes then break end
                end
            end
            return read
        end)
        if not done or type(texts) ~= "table" then return end
        by_child = texts
        for page, text in pairs(texts) do keepText(document, page, text) end
    end
    local wait = Waiting and Waiting.canWait()
    local started = clock()
    local last_page = upto and upto.page == to_page + 1 and upto.page or to_page
    for page = from_page, last_page do
        if wait and read_here > 0 then
            local spent = clock() - started
            if spent >= SOON and spent / read_here * (last_page - page + 1) >= (wait == "quiet" and SOON or LONG) then
                wait = nil
                readBeside(page)
            end
        end
        local ok, text = pcall(visibleText, page)
        if not ok then
            unread, why = unread + 1, text
        elseif text then
            pages[#pages + 1] = text
            size = size + #text
            if max_bytes and size >= max_bytes then break end
        end
    end
    if unread > 0 then
        logger.warn("FixedPage: pages that could not be read:", unread, "of", last_page - from_page + 1, why)
    end
    if #pages > 20 then
        logger.dbg("FixedPage: read", #pages, "pages,", size, "bytes, in", clock() - started, "ms,", read_here, "by the app")
    end
    return table.concat(pages, "\n")
end

return FixedPage
