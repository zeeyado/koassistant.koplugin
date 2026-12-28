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

What a book prints around the text of its pages (over and under it the chapter's title, the author's
name, the page's number; beside it a journal's address, the numbers of the lines: page_heads.lua) is
part of the page and not of the text. One page read by itself has it (FixedPage.text); what a reader's
request takes, one page (body) or a run of them (rangeText), and whatever looks for names (eachBody)
goes without, and so does selecting by hand (notOfText). In a run a page's end is no end of the text
either: where the paragraph goes on in the next page, so does the line, and a word cut in two is whole
again. What a page's text is and how it goes on hangs on the document alone, never on the run that was
asked for.

A long run of pages is read by a child process while the screen goes on (rangeText), where the code
that asks can wait for it.

No settings and no gate: who may read the text is the caller's question.

@module koassistant.request.fixed_page
]]

local ChapterMarks = require("koassistant.request.chapter_marks")
local logger = require("koassistant.core.logger")
local PageHeads = require("koassistant.request.page_heads")
local PageMarks = require("koassistant.request.page_marks")
local PageParagraphs = require("koassistant.request.page_paragraphs")
local RightToLeft = require("koassistant.request.right_to_left")

local FixedPage = {}

-- Raised whenever a page's text comes out another one than before, by a change here or in
-- page_heads.lua, page_paragraphs.lua: the name index keeps places in it (XrayIndex.stamp), and then
-- finds them anew
FixedPage.READS = 3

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

--- Does a text end in such a script? What follows it then follows without a space.
function FixedPage.endsUnspaced(text) return isCJK(codeOf(lastChar(text))) end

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

-- Lines as text, "" where their letters are missing
local function textOf(lines, starts)
    local text = type(lines) == "table" and FixedPage.join(lines, starts) or type(lines) == "string" and lines or ""
    return FixedPage.lettersMissing(text) and "" or text
end

-- What KOReader hands over for a page, as its text
local function asText(got) return textOf(got, type(got) == "table" and PageParagraphs.starts(got) or nil) end

local function without(lines, left_out)
    if not left_out or type(lines) ~= "table" then return lines end
    local out, rest = {}, {}
    for _i, n in ipairs(left_out) do out[n] = true end
    for i, line in ipairs(lines) do
        if not out[i] then rest[#rest + 1] = line end
    end
    return rest
end

--- The text of one page, all that is printed on it. Raises an error where the page cannot be read.
--- @param document table KOReader's document
--- @param page number raw page
--- @param left_out table|nil the numbers of the lines that are not to be in it (eachBody)
--- @return string "" for a page without text (a scan, a picture, a blank page, one whose letters
---   are missing)
function FixedPage.text(document, page, left_out)
    return asText(without(pageLines(document, page), left_out))
end

--- That text, and its printed lines one by one: for what is told by how a page is set (a heading
--- that stands alone in its line).
--- @return string, table the lines as strings, those without words left out
function FixedPage.textAndLines(document, page)
    local got = pageLines(document, page)
    local text, printed = asText(got), {}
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
    local lines, pieces = without(pageLines(document, page), left_out), {}
    if type(lines) ~= "table" or FixedPage.lettersMissing(FixedPage.join(lines)) then return pieces end
    eachRunning(lines, (PageParagraphs.starts(lines)), function(kept, between, word)
        pieces[#pieces + 1] = { text = kept .. between, word = word }
    end)
    return pieces
end

-- A page among its neighbours ------------------------------------------------------------------
-- What is printed around a page's text, and whether its last paragraph goes on, the pages around it
-- tell. Those around the one asked about last are held, so that page after page is read
-- from the file once.

-- Pages on either side that are held: PageHeads asks for the four on either side, where a title is
-- seen once for those around them too, and the paragraph's end for the next page's. Of those further
-- behind than this only their outermost rows are still needed
local HELD, BEHIND = 9, 4

-- Pages as a run has them, per open document: a run can need the same ones twice (an update reads to
-- the reader's place, then what is new), and the next run on the book most of them again
local KEEP_BYTES = 2 * 1024 * 1024
local kept = setmetatable({}, { __mode = "k" })

-- What the reading of a page is handed: the document, `kept` = its pages' texts and their size, the number
-- printed on each page that was read (false for none) and what was told of their lines (notOfText),
-- `sheets` = the pages held (sheetOf), `reads` = how many pages this run has read from the file. The pages
-- held (some megabytes) outlive a run for the next one, until Lua clears its memory
local function startRun(document)
    -- (what a page says changes with the plugin's switch for lines from the right, and in a text that
    -- MuPDF lays out itself with the size of the type)
    local as = tostring(RightToLeft.reads(document)) .. tostring(document.reflowable_font_size)
    local of = kept[document]
    if not of or of.as ~= as then
        of = { as = as, texts = {}, size = 0, numbers = {}, told = {}, around = setmetatable({}, { __mode = "v" }) }
        kept[document] = of
    end
    local sheets = of.around.sheets or {}
    of.around.sheets = sheets
    return { document = document, kept = of, sheets = sheets, reads = 0 }
end

-- Lets go of what is far from the page that is asked about now
local function moveTo(run, page)
    for p, sheet in pairs(run.sheets) do
        if math.abs(p - page) > HELD then run.sheets[p] = nil
        elseif page - p > BEHIND then run.sheets[p] = { outer = sheet.outer } end
    end
end

-- A page as it was read: { lines = its printed lines (or its text where a document answers with that),
-- outer = its outermost rows (PageHeads.look), why = the error of one that cannot be read }. nil
-- before the first page and after the last
local function sheetOf(run, page, with_lines)
    local sheet = run.sheets[page]
    if sheet and (sheet.lines or not with_lines) then return sheet end
    local total = run.document.info and run.document.info.number_of_pages
    if page < 1 or total and page > total then return nil end
    local ok, got = pcall(pageLines, run.document, page)
    run.reads = run.reads + 1
    sheet = { lines = ok and got or {}, why = not ok and tostring(got) or nil, outer = sheet and sheet.outer }
    sheet.outer = sheet.outer or PageHeads.look(type(sheet.lines) == "table" and sheet.lines or {})
    run.sheets[page] = sheet
    return sheet
end

-- Wider than high, as a slide is?
local function isWide(document, page)
    -- (a DjVu's page would be decoded to say so)
    if document.provider == "djvulibre" then return false end
    local ok, size = pcall(document.getNativePageDimensions, document, page)
    return ok and type(size) == "table" and (tonumber(size.w) or 0) > (tonumber(size.h) or 0)
end

-- The page without what is printed around its text. Added to it: out = { [number of a line] = true } for
-- those, first = the same for a row this page is the first to have (PageHeads.find), number = the page's as
-- it is printed, { n, roman }, core = the lines without either, starts and rows = how these are set
-- (PageParagraphs.starts)
local function coreOf(run, page)
    local sheet = sheetOf(run, page, true)
    if not sheet or sheet.core or type(sheet.lines) ~= "table" then return sheet end
    local number, _beside
    sheet.out, sheet.first, _beside, number = PageHeads.find(function(p)
        local other = sheetOf(run, p)
        return other and other.outer
    end, page, function(p) return isWide(run.document, p) end)
    sheet.number = number and { n = number.n, roman = number.roman or nil }
    run.kept.numbers[page] = sheet.number or false
    sheet.core = {}
    for i, line in ipairs(sheet.lines) do
        if not sheet.out[i] and not sheet.first[i] then sheet.core[#sheet.core + 1] = line end
    end
    sheet.starts, sheet.rows = PageParagraphs.starts(sheet.core)
    return sheet
end

-- The words at the two ends of some lines
local function lastWord(lines)
    local last
    for i = #lines, 1, -1 do
        eachWord(lines[i], function(w) last = w.word end)
        if last then return last end
    end
end
local function firstWord(lines)
    local first
    for i = 1, #lines do
        eachWord(lines[i], function(w) first = first or w.word end)
        if first then return first end
    end
end

-- Type of another size at a page's end is a note's or a heading's; up to this much, a line of a formula
-- or one with a sign from another font can seem to be
local SAME_SIZE = 0.13

-- Do the words say that a sentence goes on from one line to the next, whatever the print looks like?
-- The one stops in the middle of it, and the other begins as no paragraph does
local function inMidSentence(last, first)
    local head = last:gsub("[\"')%]]+$", ""):gsub("\226\128[\153\157]$", ""):gsub("\194\187$", "")   -- ’ ” »
    if head:find("[%.!%?:;]$") or head:find("\226\128\166$") or head:find("\216\159$") then return false end   -- … ؟
    if first:find("^%(?%w[%.%)]") then return false end   -- (a list's "a)")
    return startsSmall(first) or first:find("^[,;:%.%)%]]") ~= nil
        or first:find("^\194\187") ~= nil or first:find("^\226\128\157") ~= nil   -- » ”
        or first:find("^\216[\140\155]") ~= nil                                   -- ، ؛
end

-- Does the paragraph at this page's end go on in the next page?
local function goesOn(run, page)
    local here, after = coreOf(run, page), coreOf(run, page + 1)
    if not (here and here.core and after and after.core) then return false end
    if here.goes_on == nil then
        here.goes_on = false
        local last, first = lastWord(here.core), firstWord(after.core)
        if last and first then
            local sign, size = PageParagraphs.seam(here.rows, after.rows)
            here.goes_on = (not sign or sign ~= "direction" and sign ~= "empty" and inMidSentence(last, first)
                    and (sign ~= "size" or math.abs(size - 1) <= SAME_SIZE))
                -- (a slide's text ends with the slide)
                and not isWide(run.document, page) and not isWide(run.document, page + 1)
        end
    end
    return here.goes_on
end

-- The page as it is read among others: body = its lines with a row it is the first to have, unless the
-- paragraph goes on across that row, which is then printed over the text like the others
local function bodyOf(run, page)
    local sheet = coreOf(run, page)
    if not sheet or not sheet.core or sheet.body then return sheet end
    sheet.body = sheet.core
    if next(sheet.first) then
        local over, under = goesOn(run, page - 1), goesOn(run, page)
        local stays = false
        for i, end_ in pairs(sheet.first) do
            if end_ == "top" and over or end_ == "foot" and under then sheet.out[i] = true else stays = true end
        end
        if stays then
            sheet.body = {}
            for i, line in ipairs(sheet.lines) do
                if not sheet.out[i] then sheet.body[#sheet.body + 1] = line end
            end
            sheet.starts = PageParagraphs.starts(sheet.body)
        end
    end
    return sheet
end

--- Every page of a run in turn: its text without what is printed around it, for whoever looks for names
--- in it. A page that cannot be read has no text. It reads a few pages around the run too.
--- @param document table KOReader's document
--- @param first number
--- @param last number
--- @param fn function fn(page, text, left_out): the numbers of the lines left out, nil for none
function FixedPage.eachBody(document, first, last, fn)
    local run, unread, why = startRun(document), 0, nil
    for page = first, last do
        moveTo(run, page)
        local sheet = bodyOf(run, page) or {}
        if sheet.why then unread, why = unread + 1, sheet.why end
        local left_out = {}
        for i in pairs(sheet.out or {}) do left_out[#left_out + 1] = i end
        table.sort(left_out)
        fn(page, textOf(sheet.body or sheet.lines, sheet.starts), left_out[1] and left_out or nil)
    end
    if unread > 0 then
        logger.warn("FixedPage: pages that could not be read:", unread, "of", last - first + 1, why)
    end
end

--- The lines of a page that whoever selects on it by hand does not mean (page_selection.lua): those
--- beside its text, and `over_and_under` it too where a selection runs over the page's end. The pages
--- around it are read only where they are needed to tell.
--- @param document table KOReader's document
--- @param page number raw page
--- @param lines table KOReader's list of the page's lines
--- @param over_and_under boolean|nil
--- @return table|false { [number of a line] = true }, false where there is none
function FixedPage.notOfText(document, page, lines, over_and_under)
    local run = startRun(document)
    local told, sheet = run.kept.told, run.sheets[page]
    local key = over_and_under and -page or page
    if told[key] ~= nil then return told[key] end
    moveTo(run, page)
    if not (sheet and sheet.lines and #sheet.lines == #lines) then
        run.sheets[page] = { lines = lines, outer = PageHeads.look(lines) }
    end
    local out = {}
    if over_and_under then
        sheet = coreOf(run, page)
        for _i, numbers in ipairs({ sheet.out, sheet.first }) do
            for i in pairs(numbers) do out[i] = true end
        end
    else
        out = PageHeads.beside(function(p)
            local other = sheetOf(run, p)
            return other and other.outer
        end, page)
    end
    told[key] = next(out) and out or false
    return told[key]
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

-- Keeps a page as a run has it. `key` = its number, or what cutText makes of one that a heading cuts;
-- `got` = false for none of it
local function keepText(run, key, got)
    local of, size = run.kept, got and #got.text or 0
    if got and type(key) == "number" then of.numbers[key] = got.number or false end
    if of.texts[key] ~= nil or of.size + size > KEEP_BYTES then return end
    of.texts[key], of.size = got, of.size + size
end

-- A page as a run of pages has it. Raises an error where it cannot be read.
-- @return table { text, cut, link, joined, number }: where the next page's text follows, `cut` bytes of this
--   one's end go (its last word's hyphen with the word) and `link` stands between the two; joined = so many
--   bytes at its end belong to a word that goes on there; number = the page's, as it is printed
local function runningText(run, page)
    local got = run.kept.texts[page]
    if got then return got end
    moveTo(run, page)
    local sheet = bodyOf(run, page)
    if not sheet then return { text = "", cut = 0, link = "\n" } end
    if sheet.why then error(sheet.why, 0) end
    got = { text = textOf(sheet.body or sheet.lines, sheet.starts), cut = 0, link = "\n", number = sheet.number }
    if got.text ~= "" and goesOn(run, page) then
        local last = lastWord(sheet.core)
        local word, between = acrossLines(last, firstWord(coreOf(run, page + 1).core))
        if word == last then
            got.link = between
            -- (a name with a hyphen of its own, "Anglo-" and "Saxon")
            got.joined = between == "" and last:find("%-$") and #last or nil
        else
            got.cut, got.link = #last, word .. between
        end
    end
    keepText(run, page, got)
    return got
end

--- The text of one page as a run of pages has it: without what is printed around it, which the pages
--- around it tell. Raises an error where the page cannot be read.
--- @param document table KOReader's document
--- @param page number raw page
--- @return string "" for a page without text
function FixedPage.body(document, page)
    return runningText(startRun(document), page).text
end

-- What of it stands between two headings: false where the one it ends before is not on the page, and
-- `unless_found` it is no page of the run. `apart` = it does not begin with the page's first line, so
-- the page before does not go on in it
local function cutText(run, page, begin, stop, unless_found)
    local key = table.concat({ page, begin or "", stop or "", unless_found and "?" or "" }, "\n")
    local got = run.kept.texts[key]
    if got ~= nil then return got end
    got = runningText(run, page)
    moveTo(run, page)
    local sheet = bodyOf(run, page)
    if sheet and sheet.body then
        local lines, _found, stopped = FixedPage.between(sheet.body, begin, stop)
        if unless_found and not (stopped and #lines > 0) then
            got = false
        else
            local ends = lines[#lines] == sheet.body[#sheet.body]
            got = { text = textOf(lines, sheet.starts), cut = ends and got.cut or 0, link = ends and got.link or "\n",
                joined = ends and got.joined or nil, apart = lines[1] ~= sheet.body[1], number = got.number }
        end
    elseif unless_found then
        got = false
    end
    keepText(run, key, got)
    return got
end

-- The number printed on a page, nil for none
local function numberOn(run, page)
    if run.kept.numbers[page] == nil then
        moveTo(run, page)
        pcall(coreOf, run, page)
    end
    return run.kept.numbers[page] or nil
end

-- The pages of a run that has no printed number at all (a chapter's first one alone, two of pictures) go
-- by those beside it: the nearest one on either side with a number, up to so many pages away
local BESIDE = 4
local function withThoseBeside(run, numbered)
    for _i, it in ipairs(numbered) do
        if it.number then return end
    end
    local first, last = numbered[1].page, numbered[#numbered].page
    local function nearest(from, step)
        for page = from + step, from + BESIDE * step, step do
            local number = numberOn(run, page)
            if number then return { page = page, number = number } end
        end
    end
    local before, after = nearest(first, -1), nearest(last, 1)
    if before then table.insert(numbered, 1, before) end
    if after then numbered[#numbered + 1] = after end
end

--- What pages are called by the numbers printed on them (PageMarks.name), for whoever names a place and
--- sends no text of the page. It reads the pages whose number is not known yet.
--- @param first number raw page
--- @param last number
--- @param known_only boolean|nil reads none: nil where one of them is not known
--- @return table|nil { [raw page] = "132", or false where the numbers go on without it }
function FixedPage.names(document, first, last, known_only)
    local run, pages, names = startRun(document), {}, {}
    for page = first, last do
        if known_only and run.kept.numbers[page] == nil then return nil end
        pages[#pages + 1] = { page = page, number = numberOn(run, page) }
    end
    if not pages[1] then return names end
    withThoseBeside(run, pages)
    PageMarks.name(pages)
    for _i, it in ipairs(pages) do names[it.page] = it.name end
    return names
end

--- The numbers printed on the pages that were read, and back again: a child process that has read many of
--- them for the app (BookTools:searchBookAsync) hands them over at its end.
--- @return table { [raw page] = { n, roman }, or false }
function FixedPage.numbers(document)
    return startRun(document).kept.numbers
end
function FixedPage.keepNumbers(document, numbers)
    local kept_numbers = startRun(document).kept.numbers
    for page, number in pairs(numbers) do kept_numbers[page] = number end
end

-- When the rest of a run goes to a child process, in milliseconds: once the app has read for SOON
-- and the rest would take it LONG, or in a run nobody watches as much again
local SOON, LONG = 300, 1000

--- The text of a run of raw pages, without what is printed around each: where a paragraph goes on in the
--- next page the text runs on, else a line break stands between two. The pages the
--- reader has hidden are left out, and a page that cannot be read costs its own text alone. In a run
--- that can wait (Waiting.run) a long one is read by a child process, and the screen goes on.
--- @param document table KOReader's document
--- @param from_page number
--- @param to_page number
--- @param max_bytes number|nil no further page once the text is this long
--- @param from table|nil the heading the text begins with, { title, page } (ScopeResolver.section)
--- @param upto table|nil the heading it ends before. Where that one stands on the page after
---   `to_page`, the lines above it there belong to the text; none of that page where it is not found
--- @param marks table|nil what the text says of its own place: chapters = now and then which of these it is
---   in (ChapterMarks.titles), answer = as an answer needs that (ChapterMarks.apply), pages = true for the
---   number of each page where it begins (PageMarks), names = what the pages are called, where that is known
---   already (FixedPage.names). What it then has is noted there: `numbered`, `named`, and `first` and `last`,
---   the names of its first and its last page
--- @return string
function FixedPage.rangeText(document, from_page, to_page, max_bytes, from, upto, marks)
    local chapters, numbered = marks and marks.chapters, marks and marks.pages and {}
    local run = startRun(document)
    local has_hidden = document.hasHiddenFlows and document:hasHiddenFlows()
    local function hidden(page) return has_hidden and document:getPageFlow(page) ~= 0 end
    -- the headings on a page that the text begins with or ends before
    local function headings(page)
        return from and from.page == page and from.title, upto and upto.page == page and upto.title
    end
    local size, unread, why = 0, 0, nil
    local by_child = {}
    -- nil or false for a page that is not in the text
    local function visibleText(page)
        if by_child[page] ~= nil then return by_child[page] end
        local begin, stop = headings(page)
        if hidden(page) or page > to_page and not stop then return nil end
        if not (begin or stop) then return runningText(run, page) end
        return cutText(run, page, begin, stop, page > to_page)
    end
    -- The pages from here on, read by a child process
    local Waiting = package.loaded["koassistant.ui.waiting"]
    local last_page = upto and upto.page == to_page + 1 and upto.page or to_page
    local function readBeside(first)
        local _ = require("koassistant.core.gettext")
        local message = require("ffi/util").template(_("Reading pages %1–%2… (tap to cancel)"), from_page, to_page)
        local done, texts = Waiting.beside(message, function()
            if not FixedPage.ownFile(document) then return nil end
            local read, bytes = {}, size
            for page = first, last_page do
                local ok, got = pcall(visibleText, page)
                if ok then
                    read[page], bytes = got or false, bytes + #(got and got.text or "")
                    if max_bytes and bytes >= max_bytes then break end
                end
            end
            return read
        end)
        if not done or type(texts) ~= "table" then return end
        by_child = texts
        for page, got in pairs(texts) do
            local begin, stop = headings(page)
            if got and not (begin or stop) then keepText(run, page, got) end
        end
    end
    local wait = Waiting and Waiting.canWait()
    local started = clock()
    local pages, out, before, page_before = 0, {}, nil, nil
    -- Where in the text its chapters begin: on the page the heading is on, wherever on it (`sure` = by
    -- that page's end), or in the middle of the chapter where that page is not in the text. Of two at one
    -- place the later one counts, but a text that begins with a chapter's last lines has both
    local starts, length, coming = {}, 0, 1
    local function chapterAt(page, text)
        while chapters and chapters[coming] and (chapters[coming].page or 0) <= page do
            local chapter, last = chapters[coming], starts[#starts]
            local here, own_heading = chapter.page == page, from and from.page == page
            if last and last.at > length then
                local above = last.inside and here and cutText(run, page, nil, chapter.own, true)
                if not (above and above.text:find("%S")) then starts[#starts] = nil end
            end
            starts[#starts + 1] = { at = length + 1, title = chapter.title, inside = not here and not own_heading,
                sure = here and length + #text or nil }
            coming = coming + 1
        end
    end
    for page = from_page, last_page do
        if wait and run.reads > 0 then
            local spent = clock() - started
            if spent >= SOON and spent / run.reads * (last_page - page + 1) >= (wait == "quiet" and SOON or LONG) then
                wait = nil
                readBeside(page)
            end
        end
        local ok, got = pcall(visibleText, page)
        if not ok then
            unread, why = unread + 1, got
        elseif got and got.text ~= "" then
            pages = pages + 1
            local begun = 0   -- (so many bytes of the page's first word stand on the page before)
            if before then
                local link = page_before == page - 1 and not got.apart and before.link or "\n"
                if link ~= "\n" and before.cut > 0 then
                    out[#out], length = out[#out]:sub(1, #out[#out] - before.cut), length - before.cut
                    begun = #link
                elseif link == "" then
                    begun = before.joined or 0
                end
                out[#out + 1], length = link, length + #link
            end
            if numbered and got.text:find("%S") then
                numbered[#numbered + 1] = { at = length + 1 - begun, page = page, number = got.number }
            end
            chapterAt(page, got.text)
            out[#out + 1], length = got.text, length + #got.text
            before, page_before = got, page
            size = size + #got.text
            if max_bytes and size >= max_bytes then break end
        end
    end
    if unread > 0 then
        logger.warn("FixedPage: pages that could not be read:", unread, "of", last_page - from_page + 1, why)
    end
    if pages > 20 then
        logger.dbg("FixedPage: read", pages, "pages,", size, "bytes, in", clock() - started, "ms,", run.reads, "by the app")
    end
    local text = table.concat(out)
    if numbered and numbered[1] then
        if marks.names then
            for _i, it in ipairs(numbered) do it.name = marks.names[it.page] or false end
        else
            withThoseBeside(run, numbered)
            PageMarks.name(numbered)
        end
        text, marks.numbered = PageMarks.apply(text, numbered, starts, marks), true
    end
    if not chapters then return text end
    local named
    text, named = ChapterMarks.apply(text, starts, marks.answer)
    marks.named = marks.named or named
    return text
end

return FixedPage
