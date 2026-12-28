--[[--
Which page a long text is on, said in the text itself: "[p. 132]" where each page begins.

An answer can then say where something stands, as anybody does who quotes a paper. The number is one that
stays whatever the size of the type:

  * In a PDF or DjVu the one that is printed on the page. The work's own contents, its index and whoever
    cites it go by that one, and the text that is sent has lost it (page_heads.lua takes it out, since it
    stood in the middle of sentences). A page with none printed on it has the one that follows from the
    pages around it. Where a document prints none, or begins again (several papers in one file), KOReader's
    own count is taken for all of the text: two pages never have one name (name).
  * In a reflowable document KOReader's stable page numbers, where it has them: its publisher's, or
    KOReader's own once the reader turned them on. Never the screen's pages (placed).

For a request whose answer may point to a place, never for a text that is translated, quoted or searched.
Pure.

@module koassistant.request.page_marks
]]

local PageMarks = {}

--- Stands before a text with marks in it. (Untranslated, as every line for the model.) Its rule is one a
--- model can count: told to "answer as you would without these numbers", three of seven models put a page
--- behind every second sentence, and with the numbers alone, nothing said of them, hardly any quotation
--- had its page (measured on 343 answers).
PageMarks.ABOUT = "[Each page of this text begins with its number in square brackets, such as [p. 12]. "
    .. "Give the page as (p. 12) after a sentence or more that you quote word for word, and wherever the "
    .. "reader asks where something stands, and nowhere else. Leave the brackets out of quotations.]"

-- What stands before a page whose number is not known, between pages that have theirs
local NO_NUMBER = "[a page without a number] "

local FIGURES = { { 100, "c" }, { 90, "xc" }, { 50, "l" }, { 40, "xl" }, { 10, "x" }, { 9, "ix" },
    { 5, "v" }, { 4, "iv" }, { 1, "i" } }
local function inFigures(n)
    local out = {}
    for _i, f in ipairs(FIGURES) do
        while n >= f[1] do out[#out + 1], n = f[2], n - f[1] end
    end
    return table.concat(out)
end

--- What the pages of a PDF's text are called: `name` in each, "132" or "iv", or false for a page between
--- two whose numbers go on without it.
--- @param pages table in their order: { { page = raw page, number = { n, roman } as printed, or nil }, ... }
function PageMarks.name(pages)
    local before, after, last = {}, {}, nil
    for i = 1, #pages do
        if pages[i].number then last = pages[i] end
        before[i] = last
    end
    last = nil
    for i = #pages, 1, -1 do
        if pages[i].number then last = pages[i] end
        after[i] = last
    end
    local taken, twice = {}, last == nil
    for i, it in ipairs(pages) do
        local a, b = before[i], after[i]
        local on = a and { n = a.number.n + it.page - a.page, roman = a.number.roman }
        local back = b and { n = b.number.n - (b.page - it.page), roman = b.number.roman }
        if back and back.n < 1 then back = nil end
        -- (between two that are numbered alike both sides must say the same; the pages before a "2" are the
        -- book's first ones after a preface in Roman figures)
        local alike = a and b and a.number.roman == b.number.roman
        local number = it.number
            or alike and (back and on.n == back.n and on or nil)
            or not alike and (back or on)
            or nil
        it.name = number and (number.roman and inFigures(number.n) or tostring(number.n)) or false
        if it.name then
            twice = twice or taken[it.name] ~= nil
            taken[it.name] = true
        end
    end
    if not twice then return end
    for _i, it in ipairs(pages) do it.name = tostring(it.page) end
end

-- So many bytes further on than expected a page is looked for in the text, and so many for each one that was
-- read as nothing
local FAR, LOST = 200, 10000
-- So many bytes of a page's beginning and of its end tell it, and so many line breaks may be missing between
local SOME, FEW = 60, 8
-- A place inside a word goes to where the word begins, if it does so within this many bytes
local LONGEST_WORD = 40

-- How many bytes of a word stand at a text's end, where the next letter goes on with it. Chinese and
-- Japanese have no words to a line; a space may be a wide one, or the one of no width that stands after a
-- verse's number in Arabic print
local function begunWord(before)
    if before:find("[\227-\233][\128-\191][\128-\191]$") then return 0 end
    before = before:gsub("\226\128[\128-\139]", "   "):gsub("\194\160", "  ")
    local begun = #before:match("%S*$")
    return begun < #before and begun or #before < LONGEST_WORD and begun or 0
end

--- What stands before a page's mark, of the text up to where the page begins: the mark goes before the word
--- that the page's end breaks (placed).
--- @param text string
--- @param goes_on boolean|nil the next page goes on with this one's last word, or with the space after it:
---   told by the text's last letter otherwise
--- @return string
function PageMarks.before(text, goes_on)
    if not goes_on and not text:find("[%w\128-\255]$") then return text end
    return text:sub(1, #text - begunWord(text:sub(-LONGEST_WORD)))
end

-- The place of a page's words in the text, at most `reach` bytes after `from`, and how long they are there.
-- All of the page has to be there, never a few words of it alone: a refrain or a table says the same on
-- several pages. Where a chapter begins on it the text may have one line break less (it was read chapter by
-- chapter): the page's first words and its last ones are then that much nearer to each other.
local function placeOf(text, words, from, reach)
    local at = text:find("%S", from)
    if not at or text:sub(at, at + #words - 1) == words then return at, #words end
    local around = text:sub(from, from + reach + #words + FEW)
    at = around:find(words, 1, true)
    if at then return from + at - 1, #words end
    if #words < 3 * SOME then return nil end
    local first, last = words:sub(1, SOME), words:sub(-SOME)
    at = around:find(first, 1, true)
    while at and at <= reach do
        local should = at + #words - SOME
        local stop = around:find(last, should - FEW, true)
        if stop and stop <= should + FEW then return from + at - 1, stop + SOME - at end
        at = around:find(first, at + 1, true)
    end
    return nil
end

--- Where in a reflowable document's text its pages begin: before their first word, the whole of it (the
--- pages KOReader counts itself are so many letters long, and most of them begin inside one). The pages
--- were read one by one, and put together they are not quite the text: the engine leaves out the line
--- break where a page ends with its paragraph. A page that is not found in the text has no place.
--- @param text string
--- @param pages table in the text's order: { name, text = what stands on it }, ...; one without a name is
---   what stands before the first number
--- @return table { { name, at = a byte of the text }, ... }
function PageMarks.placed(text, pages)
    local out, from, reach = {}, 1, FAR
    for _i, page in ipairs(pages) do
        local begins = page.text:find("%S")
        -- (from its first letter to its last one)
        local words = begins and page.text:match(".*%S", begins)
        local at, long
        if words then at, long = placeOf(text, words, from, reach) end
        if at then
            from, reach = at + long, FAR
            if page.name then
                at = at - begunWord(text:sub(math.max(1, at - LONGEST_WORD), at - 1))
                if out[1] and out[#out].at >= at then out[#out] = nil end
                out[#out + 1] = { name = page.name, at = at }
            end
        else
            -- (a page whose place the document does not know reads as nothing, and so does the one before it)
            reach = reach + (words and #words or page.name and LOST or 0)
        end
    end
    return out
end

--- A text with its marks.
--- @param text string
--- @param pages table where each page begins in it, in the text's order: { at = its first byte, name =
---   its number, false for a page without one }, ...; one that is not in the text has no `at`
--- @param places table|nil other places in the text, moved on with it: { at, sure }, ... (ChapterMarks)
--- @param noted table|nil gets the names of the text's first and last page: `first`, `last`
--- @return string
function PageMarks.apply(text, pages, places, noted)
    local out, from, marks = {}, 1, {}
    for _i, page in ipairs(pages) do
        if page.at then
            local mark = page.name and "[p. " .. page.name .. "] " or NO_NUMBER
            if noted and page.name then noted.first, noted.last = noted.first or page.name, page.name end
            out[#out + 1] = text:sub(from, page.at - 1)
            out[#out + 1] = mark
            from, marks[#marks + 1] = page.at, { at = page.at, long = #mark }
        end
    end
    out[#out + 1] = text:sub(from)
    for _i, place in ipairs(places or {}) do
        local at, sure = place.at, place.sure
        for _j, mark in ipairs(marks) do
            if mark.at < at then place.at = place.at + mark.long end
            if sure and mark.at <= sure then place.sure = place.sure + mark.long end
        end
    end
    return table.concat(out)
end

--- Such a text with the beginning of its first sentence, which stands on the page before.
--- @param text string
--- @param beginning string up to where the text goes on with it
--- @param page string|nil the page it begins on, "p. 131"
--- @return string
function PageMarks.begun(text, beginning, page)
    local own = page and "[" .. page .. "] " or ""
    local mark = text:match("^%[p%. [^%]]*%] ") or text:sub(1, #NO_NUMBER) == NO_NUMBER and NO_NUMBER or ""
    text = text:sub(#mark + 1)
    if mark == own then return own .. beginning .. text end
    local before = PageMarks.before(beginning, true)
    return own .. before .. mark .. beginning:sub(#before + 1) .. text
end

--- The end of such a text, all that a limit leaves of it: with the mark of the page it begins on before it,
--- which that one's beginning had, or whole where the limit cuts through a mark.
--- @param text string
--- @param rest string its end
--- @return string
function PageMarks.tail(text, rest)
    local cut = #text - #rest
    local at, mark = 0, nil
    for _i, shape in ipairs({ "%[p%. ", "%[a page without a number%] " }) do
        -- (as far on as one that begins before the cut goes)
        local from = text:sub(1, cut + #NO_NUMBER - 1):match(".*()" .. shape)
        while from and from > cut do from = text:sub(1, from - 1):match(".*()" .. shape) end
        if from and from > at then at, mark = from, text:match("^%[[^%]]*%] ", from) end
    end
    if not mark then return rest end
    return at + #mark > cut + 1 and text:sub(at) or mark .. rest
end

return PageMarks
