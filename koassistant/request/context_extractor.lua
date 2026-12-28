--[[--
Context extractor for KOAssistant.

This module extracts reading context data from KOReader documents:
- Book text (EPUB via XPointers, PDF via page extraction)
- Highlights and annotations
- Reading progress and statistics
- Chapter information

@module koassistant.request.context_extractor
]]

local Constants = require("koassistant.core.constants")
local logger = require("koassistant.core.logger")
local Gates = require("koassistant.request.privacy_gates")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local ScopeResolver = require("koassistant.request.scope_resolver")
local FixedPage = require("koassistant.request.fixed_page")
local ChapterMarks = require("koassistant.request.chapter_marks")
local PageMarks = require("koassistant.request.page_marks")

local ContextExtractor = {}

-- Text that is only whitespace is no text: a scanned PDF's pages each read
-- as "", and joined by newlines they made N-1 newlines that passed for the
-- book's text, so the empty-extraction ask and the text-fallback nudge never
-- fired (docs/research/2026-08-14/T5_vision.md section 3.2)
local function realText(s)
    if type(s) ~= "string" or not s:find("%S") then return "" end
    return s
end
ContextExtractor.__index = ContextExtractor

--- The page the text of a page-based book is read from when Max Pages is shorter than what was
--- asked for: that many pages back from the last one. Pages the reader hid (Hidden Flows) are
--- never read, so they do not count.
--- @return number the first page to read
--- @return boolean true when pages that would have been read stand before it
local function firstWithinLimit(document, first, last, max_pages)
    if last - first < max_pages then return first, false end
    if not (document.hasHiddenFlows and document:hasHiddenFlows()) then
        return last - max_pages + 1, true
    end
    local room = max_pages
    for page = last, first, -1 do
        if document:getPageFlow(page) == 0 then
            if room == 0 then return page + 1, true end
            room = room - 1
        end
    end
    return first, false
end

--- THE one way a text that is not whole says so. The AI gets a line before the text; the result
--- records what the reader is told (cutWords): `truncated`, `coverage_start` and `coverage_end`
--- (percent of the document) and `cut_by`, the limits that cut it.
--- @param result table the extraction's result
--- @param text string what was read
--- @param part table { from, to = what was asked for, in shares of the document,
---   read_from = where the reading began when Max Pages cut it (nil = at `from`),
---   max_pages, max_chars = the two limits,
---   notice = the line for the AI, with room for the two percentages,
---   marks = what the text says of its own place (_marksFor): the line about it stands before it too }
--- @return string the text as it goes out
function ContextExtractor.tellCut(result, text, part)
    text = realText(text)
    if text == "" then return text end
    local marks = part.marks or {}
    local about = marks.answer and (marks.numbered and PageMarks.ABOUT or marks.named and ChapterMarks.ABOUT)
    about = about and about .. "\n\n" or ""
    local from = part.read_from or part.from
    local by_chars = #text > part.max_chars
    if not (part.read_from or by_chars) then return about .. text end
    if by_chars then
        from = from + (part.to - from) * (1 - part.max_chars / #text)
        local rest = ScopeResolver.utf8Tail(text, part.max_chars)
        text = marks.numbered and PageMarks.tail(text, rest) or rest
    end
    result.truncated = true
    result.cut_by = { pages = part.read_from and part.max_pages or nil, chars = by_chars and part.max_chars or nil }
    -- (a start at 0.4% is past the beginning: never "from 0%")
    result.coverage_start = math.max(1, math.ceil(from * 100 - 1e-9))
    result.coverage_end = math.max(result.coverage_start, math.ceil(part.to * 100 - 1e-9))
    return string.format(part.notice, result.coverage_start, result.coverage_end) .. "\n\n" .. about .. text
end

--- The reader's words for it: what would go out, and which of their limits leaves out the rest,
--- by its name in Settings → Privacy & Data → Text Extraction.
--- @param from number|nil percent, @param to number|nil percent, @param cut_by table|nil (tellCut)
--- @return string
function ContextExtractor.cutWords(from, to, cut_by)
    local size = require("util").getFormattedSize
    local limits = {}
    if cut_by and cut_by.pages then
        limits[#limits + 1] = T(_("Max Pages (%1)"), size(cut_by.pages))
    end
    if cut_by and cut_by.chars then
        limits[#limits + 1] = T(_("Max Text Characters (%1)"), size(cut_by.chars))
    end
    return T(_("Only part of the text would be sent: from %1% to %2% of this document. The rest is over your limit: %3."),
        from or 0, to or 0, table.concat(limits, ", "))
end

-- The reader's place around an extraction that walks the document (B646).
-- KOReader caches some engine answers per view (credocument.lua's call cache,
-- on by default): the cache's tag follows gotoPage and gotoPos and never
-- gotoXPointer, and getXPointer is one of the cached answers. An extraction
-- that jumped to a page and came back with gotoXPointer alone left the engine
-- on the reader's page and the cache answering for the page it had jumped to,
-- until KOReader painted the page again: the reading position read in between
-- was the extraction's end (a checkpoint ahead of the reader installed with
-- spoiler protection on) or the book's start. The tag is saved with the
-- position and put back with it.
-- A page with nothing on it has no position (an empty pointer, B878), and going
-- to an empty pointer is going to page 1: there the page itself is the place.
local function savePlace(document)
    local place = {}
    pcall(function() place.xp = document:getXPointer() end)
    if place.xp == "" then pcall(function() place.page = document:getCurrentPage() end) end
    if type(document._callCacheGetCurrentTag) == "function" then
        place.cached = true
        pcall(function() place.tag = document._callCacheGetCurrentTag() end)
    end
    return place
end
local function restorePlace(document, place)
    if not (place and place.xp) then return end
    pcall(function()
        if place.page then document:gotoPage(place.page) else document:gotoXPointer(place.xp) end
    end)
    if not place.cached then return end
    pcall(function()
        if place.tag ~= nil and type(document._callCacheSetCurrentTag) == "function" then
            document._callCacheSetCurrentTag(place.tag)
        else
            -- no view was tagged yet: back to answering from the engine
            document._tag_call_cache = nil
            document._current_call_cache_tag = nil
        end
    end)
end
ContextExtractor._savePlace, ContextExtractor._restorePlace = savePlace, restorePlace

--- The open document's table of contents as its reader sees it. KOReader builds it on first use and
--- forgets it when the pages are laid out anew, so its field is empty in a book nobody has asked for
--- its contents yet. A heading on a page of a hidden flow is left out.
--- @param ui table|nil KOReader UI instance (ReaderUI)
--- @return table entries KOReader's own { title, page, depth }
--- @return number hidden how many headings were left out
function ContextExtractor.headings(ui)
    local reader_toc = ui and ui.toc
    if not reader_toc then return {}, 0 end
    if reader_toc.toc == nil and type(reader_toc.fillToc) == "function" then
        pcall(reader_toc.fillToc, reader_toc)
    end
    local toc, document = reader_toc.toc or {}, ui.document
    if not (document and document.hasHiddenFlows and document:hasHiddenFlows()) then return toc, 0 end
    local shown = {}
    for _idx, entry in ipairs(toc) do
        if entry.page and document:getPageFlow(entry.page) == 0 then shown[#shown + 1] = entry end
    end
    return shown, #toc - #shown
end

--- THE answer to whether the open document has a table of contents to pick a part from: its
--- headings, or {} where none begins after the first page. Such a list puts the whole document into
--- one part (KOReader's own entry for an EPUB of one file without contents, a PDF whose one entry is
--- the name of the file it was made from).
--- @param ui table|nil KOReader UI instance (ReaderUI)
--- @return table entries as `headings` has them
function ContextExtractor.contents(ui)
    local entries, document, first_page = ContextExtractor.headings(ui), ui and ui.document, 1
    if #entries > 0 and document and document.hasHiddenFlows and document:hasHiddenFlows() then
        local total = document.info and document.info.number_of_pages or 0
        while first_page < total and document:getPageFlow(first_page) ~= 0 do first_page = first_page + 1 end
    end
    for _idx, entry in ipairs(entries) do
        if (entry.page or 1) > first_page then return entries end
    end
    return {}
end

--- Whether a part of the open document can be picked at all: from its table of contents, or by its
--- page numbers, of which a letter or a poster has one.
--- @param ui table|nil KOReader UI instance (ReaderUI)
function ContextExtractor.hasParts(ui)
    local info = ui and ui.document and ui.document.info
    return info ~= nil and ((info.number_of_pages or 0) > 1 or #ContextExtractor.contents(ui) > 0)
end

--- Get contiguous ranges of visible (flow 0) pages within a page range.
--- Short-circuits when no hidden flows active.
--- @param document table KOReader document object
--- @param from_page number Start page (inclusive, actual page number)
--- @param to_page number End page (inclusive, actual page number)
--- @return table ranges Array of {start_page, end_page}
function ContextExtractor.getVisiblePageRanges(document, from_page, to_page)
    if not document.hasHiddenFlows or not document:hasHiddenFlows() then
        return {{ start_page = from_page, end_page = to_page }}
    end
    local ranges = {}
    local range_start = nil
    for page = from_page, to_page do
        if document:getPageFlow(page) == 0 then
            if not range_start then range_start = page end
        else
            if range_start then
                table.insert(ranges, { start_page = range_start, end_page = page - 1 })
                range_start = nil
            end
        end
    end
    if range_start then
        table.insert(ranges, { start_page = range_start, end_page = to_page })
    end
    return ranges
end

--- Compute flow fingerprint: count of visible (flow 0) pages.
--- Returns nil when no hidden flows active (no fingerprint needed).
--- @param document table KOReader document object
--- @return number|nil visible_page_count
function ContextExtractor.getFlowFingerprint(document)
    if not document.hasHiddenFlows or not document:hasHiddenFlows() then
        return nil
    end
    local total_pages = document.info and document.info.number_of_pages or 0
    local visible = 0
    for page = 1, total_pages do
        if document:getPageFlow(page) == 0 then
            visible = visible + 1
        end
    end
    return visible
end

--- Flow position of a raw page (B335). With hidden flows the reader's percent
--- counts only the visible (flow 0) pages, and so do checkpoint targets,
--- installs and the card; raw page numbers count every page. KOReader's flow
--- cache numbers a visible page by its place in flow 0, which is the count of
--- visible pages up to it; a hidden page counts the visible pages before it
--- (the same number getReadingProgress computes). Without hidden flows:
--- page / total.
--- @param document table KOReader document object
--- @param page number Raw page number
--- @return number fraction 0..1
function ContextExtractor.flowFraction(document, page)
    local total = document and document.info and document.info.number_of_pages or 0
    if not page or total <= 0 then return 0 end
    local visible = document.hasHiddenFlows and document:hasHiddenFlows()
        and document:getTotalPagesInFlow(0) or 0
    if visible <= 0 then
        return math.max(0, math.min(1, page / total))
    end
    local p = math.min(page, total)
    while p >= 1 and document:getPageFlow(p) ~= 0 do p = p - 1 end
    if p < 1 then return 0 end
    return math.min(1, document:getPageNumberInFlow(p) / visible)
end

--- The raw page at a flow position (B335): the k-th visible page, k = the
--- fraction of the visible pages rounded down (round_up: up, for an extraction
--- bound that must include the page the position falls on), at least 1.
--- Without hidden flows: the page at fraction x total. A page-based document's
--- text holds its last page whole: there it is the last page inside the
--- fraction, whatever round_up says, so that one checkpoint ends where the next
--- begins.
--- @param document table KOReader document object
--- @param fraction number Flow position 0..1
--- @param round_up boolean|nil Round the page count up
--- @return number|nil raw page, nil without a page count
function ContextExtractor.rawPageAt(document, fraction, round_up)
    local total = document and document.info and document.info.number_of_pages or 0
    if total <= 0 or type(fraction) ~= "number" then return nil end
    local visible = document.hasHiddenFlows and document:hasHiddenFlows()
        and document:getTotalPagesInFlow(0) or 0
    local count = visible > 0 and visible or total
    -- A fraction made from a page count (k / count) must map back to k
    local x, near = fraction * count, 1e-9
    if document.info.has_pages then
        -- ... kept to three decimals too, as a checkpoint's is (0.133 of 60 pages is page 8)
        round_up, near = false, math.min(0.5, 0.0005 * count + near)
    end
    local k = round_up and math.ceil(x - near) or math.floor(x + near)
    k = math.max(1, math.min(count, k))
    if visible <= 0 then return k end
    local seen = 0
    for page = 1, total do
        if document:getPageFlow(page) == 0 then
            seen = seen + 1
            if seen == k then return page end
        end
    end
    return total
end

--- The text position a saved page starts at (B503). A page number belongs to
--- one layout (screen, font, margins, rotation); the position is the same
--- text in every layout of the same file. Reflowable documents only: nil for
--- page-based ones (their pages are the same everywhere) and for page 0.
--- @param document table KOReader document object
--- @param page number|nil Raw page
--- @return string|nil xpointer
function ContextExtractor.pageXPointer(document, page)
    page = tonumber(page)
    local info = document and document.info
    if not (page and page >= 1 and info and not info.has_pages and document.getPageXPointer) then
        return nil
    end
    if page > (tonumber(info.number_of_pages) or 0) then return nil end
    local ok, xp = pcall(document.getPageXPointer, document, page)
    if ok and type(xp) == "string" and xp ~= "" then return xp end
    return nil
end

--- The first text from the top of a page on (B878): the page's own start, or,
--- for a page with nothing on it (a blank one between two parts, the last page of
--- most MOBI files: crengine gives it no start, an empty pointer), the start of the
--- next page that has one. A range that begins or ends on an empty pointer reads
--- as nothing at all. nil when no page from there on has a start.
--- @param document table KOReader document object
--- @param page number raw page
--- @return string|nil xpointer
function ContextExtractor.startFrom(document, page)
    local total = document and document.info and tonumber(document.info.number_of_pages) or 0
    for p = math.max(1, page), total do
        local xp = ContextExtractor.pageXPointer(document, p)
        if xp then return xp end
    end
    return nil
end

--- The page a reflowable document is on: the page of the position at the top of
--- the view, and, on a page with nothing on it, the engine's own page (B878: the
--- position is an empty pointer there, and the page of an empty pointer is
--- page 1). nil without an answer.
--- @param document table KOReader document object (CRE)
--- @return number|nil raw page
function ContextExtractor.readerPage(document)
    local xp = document:getXPointer()
    local page
    if xp and xp ~= "" then page = document:getPageFromXPointer(xp) end
    if not page and document.getCurrentPage then page = document:getCurrentPage() end
    return page
end

--- The raw page the reader is on, in any open book: THE answer to that question
--- (never the page of the document's position by hand, see readerPage; a
--- reflowable book's view keeps no page while it scrolls).
--- @param ui table|nil KOReader UI instance (ReaderUI)
--- @return number|nil raw page
function ContextExtractor.currentPage(ui)
    local document = ui and ui.document
    if not document then return nil end
    local on_view = ui.view and ui.view.state and ui.view.state.page
    if (document.info and document.info.has_pages) or not document.getXPointer then return on_view end
    return ContextExtractor.readerPage(document) or on_view
end

--- A saved entry's page in this document's current layout (B503). The saved
--- position finds it when there is one. A whole-book claim without one is the
--- last page of any layout. An entry saved before positions were kept holds
--- its page while the page sits at or before its saved share of the book (the
--- same layout; one with more pages; a share an AI merge of sections raised
--- past its page): the update starts there or earlier, so text may be read
--- twice, never skipped. A page past its share (fewer pages now) moves back to
--- the share of the saved page's start, 1% early. Page-based documents keep
--- their pages.
--- @param document table KOReader document object
--- @param entry table A cache entry, ladder rung or archived version
--- @return number|nil page, boolean moved (the saved page was another layout's), boolean by_position
function ContextExtractor.savedPageNow(document, entry)
    local saved = tonumber(type(entry) == "table" and entry.progress_page)
    local info = document and document.info
    if not saved or not info or info.has_pages then return saved, false, false end
    local total = tonumber(info.number_of_pages) or 0
    if total <= 0 or saved <= 0 then return saved, false, false end
    local xp = entry.progress_xpointer
    if type(xp) == "string" and xp ~= "" and document.getPageFromXPointer then
        local ok, page = pcall(function()
            if document.isXPointerInDocument and not document:isXPointerInDocument(xp) then
                return nil
            end
            return document:getPageFromXPointer(xp)
        end)
        page = ok and tonumber(page)
        if page and page >= 1 and page <= total then return page, page ~= saved, true end
    end
    local decimal = tonumber(entry.progress_decimal)
    if not decimal then return saved, false, false end
    if decimal >= 1 then return total, saved ~= total, false end
    if saved <= total and ContextExtractor.flowFraction(document, saved) <= decimal + 1e-9 then
        return saved, false, false
    end
    -- The share ends with the saved page (a checkpoint's runs up to a page
    -- further); the text ended where that page starts
    local from = decimal * (saved - 1) / (saved + 1) - 0.01
    local page = ContextExtractor.rawPageAt(document, math.max(0, from)) or saved
    return page, page ~= saved, false
end

--- A saved entry with its pages in this layout (B503): the entry itself when
--- they already are, else a shallow copy with progress_page moved to where its
--- text is now, the position of the moved page when the entry had none, and
--- its coverage spans scaled by the same move (not a whole-book claim's: its
--- page says "the end", not where a span ends). Read a base this way before
--- new work builds on it (an update, a merge into it).
--- @param document table KOReader document object
--- @param entry table|nil A cache entry, ladder rung or archived version
--- @return table|nil entry
function ContextExtractor.entryInLayout(document, entry)
    if type(entry) ~= "table" then return entry end
    local page, moved, by_position = ContextExtractor.savedPageNow(document, entry)
    if not moved then return entry end
    local copy = {}
    for k, v in pairs(entry) do copy[k] = v end
    local saved = tonumber(entry.progress_page)
    copy.progress_page = page
    if not by_position then
        copy.progress_xpointer = ContextExtractor.pageXPointer(document, page)
    end
    local whole = (tonumber(entry.progress_decimal) or 0) >= 1
    if entry.coverage_spans and saved and saved > 0 and page and page > 0
            and (by_position or not whole) then
        copy.coverage_spans = require("koassistant.xray.artifact_writeback")
            .scaleSpans(entry.coverage_spans, page / saved)
    end
    logger.dbg("KOAssistant: saved page", saved, "is page", page, "in this layout")
    return copy
end

--- End-of-document xpointer for reflowable documents (parity audit F242, 2026-09-04).
--- getPageXPointer(N) is the START of page N, so a range that ended on the last
--- page silently lost that page's text: every whole-document extraction dropped the
--- book's final page. crengine has no "end of page N" call and getPageXPointer(N+1)
--- is an empty string, but the screen-selection call returns exactly that bound:
--- the logical end of the last glyph on the current page. Navigates to the last
--- page and restores the position itself; every probe is pcall-guarded.
--- @param document table KOReader document object (CRE)
--- @param total_pages number|nil Page count (defaults to document.info.number_of_pages)
--- @return string|nil xpointer, nil when the engine cannot tell (callers then keep
---   the old start-of-last-page bound rather than risk a wrong range)
function ContextExtractor.documentEndXPointer(document, total_pages)
    if not (document and document.getTextFromPositions and document.gotoPage) then
        return nil
    end
    total_pages = total_pages or (document.info and document.info.number_of_pages) or 0
    if total_pages < 1 then return nil end
    local Screen = require("device").screen
    local place = savePlace(document)
    local ok, end_xp = pcall(function()
        document:gotoPage(total_pages)
        local range = document:getTextFromPositions({ x = 0, y = 0 },
            { x = Screen:getWidth(), y = Screen:getHeight() }, true)
        return range and range.pos1
    end)
    restorePlace(document, place)
    if not ok or type(end_xp) ~= "string" or end_xp == "" then
        return nil
    end
    -- Trust it only when the engine orders it after the last page's start.
    local last_start
    pcall(function() last_start = document:getPageXPointer(total_pages) end)
    if last_start and last_start ~= "" and document.compareXPointers then
        local ordered
        pcall(function() ordered = document:compareXPointers(last_start, end_xp) end)
        if ordered ~= 1 then return nil end
    end
    return end_xp
end

--- Where a range of pages that ends with `end_page` ends: at the next start there
--- is (startFrom: the page after it may have none), or at the document's end.
--- Where the engine cannot tell that end: at the last start there is, so that the
--- last page's text alone is missing.
--- @param document table KOReader document object (CRE)
--- @param end_page number the range's last raw page
--- @param total_pages number|nil Page count (defaults to document.info.number_of_pages)
--- @return string|nil xpointer
function ContextExtractor.rangeEndXPointer(document, end_page, total_pages)
    local xp = ContextExtractor.startFrom(document, end_page + 1)
        or ContextExtractor.documentEndXPointer(document, total_pages)
    if xp then return xp end
    for page = end_page, 1, -1 do
        xp = ContextExtractor.pageXPointer(document, page)
        if xp then return xp end
    end
    return nil
end

-- Can a text begin or end at this place of a reflowable document?
local function placeKnown(document, xp)
    return type(xp) == "string" and xp ~= ""
        and not (document.isXPointerInDocument and not document:isXPointerInDocument(xp))
end

-- The text between two places, chapter by chapter, and where in it each of its chapters begins, for
-- ChapterMarks.apply
local function byChapter(document, from, to, chapters)
    -- 1 = the first is earlier, 0 = one place, nil = a place this document does not have
    local function order(a, b) return document:compareXPointers(a, b) end
    -- The chapter the text begins in, and those that begin in it, each after the one before. The page of
    -- a heading tells for most of them without the engine's word: in a book of a thousand chapters each
    -- question costs
    local first, last = document:getPageFromXPointer(from), document:getPageFromXPointer(to)
    local parts, heading = { { from = from } }, nil
    for _i, chapter in ipairs(chapters) do
        local page, xp = chapter.page or first, chapter.xpointer
        if page > last then break end
        if page < first then
            parts[1].title, parts[1].inside, heading = chapter.title, true, nil
        elseif xp and xp ~= "" then
            local comes = order(parts[#parts].from, xp)
            if comes == 1 then
                parts[#parts + 1] = { from = xp, title = chapter.title }
            elseif comes and (#parts == 1 or order(from, xp) ~= 1) then
                parts[1].title, heading = chapter.title, xp
            end
        end
    end
    while #parts > 1 and order(parts[#parts].from, to) ~= 1 do parts[#parts] = nil end
    -- A heading at the very top of the page the text begins with is before it by the engine's order (the
    -- element before its first letter), with nothing between the two: the text has it
    if heading then
        parts[1].inside = order(heading, from) == 1
            and (document:getTextFromXPointers(heading, from) or ""):find("%S") ~= nil
    end
    local out, size = {}, 0
    for i, part in ipairs(parts) do
        local text = document:getTextFromXPointers(part.from, parts[i + 1] and parts[i + 1].from or to) or ""
        if text ~= "" and size > 0 and not out[#out]:find("\n$") then
            out[#out + 1], size = "\n", size + 1
        end
        part.at = size + 1
        out[#out + 1], size = text, size + #text
    end
    return table.concat(out), parts
end

-- The pages with a stable number that a text goes through, each with what stands on it, for
-- PageMarks.placed: first the one the text begins in, or what stands before the first number
local function byPage(document, from, to, pages)
    local first, last = document:getPageFromXPointer(from), document:getPageFromXPointer(to)
    local out, reached = { { from = from } }, 0
    for _i, page in ipairs(pages) do
        -- (a list that is out of order, or a place this document does not have, costs that page its number)
        if page.page >= reached and page.page <= last then
            local before = page.page < first and -1 or page.page > first and 1
                or document:compareXPointers(from, page.xpointer)
            if before == 1 then
                if page.page < last or document:compareXPointers(page.xpointer, to) == 1 then
                    out[#out + 1], reached = { name = page.name, from = page.xpointer }, page.page
                end
            elseif before then
                out[1].name, reached = page.name, page.page
            end
        end
    end
    for i, page in ipairs(out) do
        page.text = document:getTextFromXPointers(page.from, out[i + 1] and out[i + 1].from or to) or ""
    end
    return out
end

-- The text between two places of a reflowable document. From a place to itself there is
-- none, where crengine answers with one letter: "the book up to here" on its first page,
-- or a page with nothing on it (B1000).
-- `marks` = what it is to say of its own place (_marksFor).
local function textBetween(document, from, to, marks)
    if not from or not to or from == to then return "" end
    local text, chapters
    if marks and marks.chapters then
        text, chapters = byChapter(document, from, to, marks.chapters)
    else
        text = document:getTextFromXPointers(from, to) or ""
    end
    if marks and marks.pages then
        -- (whatever a file says of its pages, its text is not lost over it)
        local ok, begin = pcall(function() return PageMarks.placed(text, byPage(document, from, to, marks.pages)) end)
        if not ok then
            logger.warn("ContextExtractor: no page numbers in the text:", begin)
        elseif begin[1] then
            text, marks.numbered = PageMarks.apply(text, begin, chapters, marks), true
        end
    end
    if not chapters then return text end
    local named
    text, named = ChapterMarks.apply(text, chapters, marks.answer)
    marks.named = marks.named or named
    return text
end

--- The text of the raw pages first_page..last_page of a reflowable document, ""
--- when they hold none.
--- @param document table KOReader document object (CRE)
--- @param first_page number raw page
--- @param last_page number raw page
--- @param total_pages number|nil Page count (defaults to document.info.number_of_pages)
--- @param from_xp string|nil the text begins here, not at the first page's top
--- @param upto_xp string|nil the text ends here, not at the last page's end
--- @param marks table|nil what the text says of its place (_marksFor)
--- @return string text
function ContextExtractor.rangeText(document, first_page, last_page, total_pages, from_xp, upto_xp, marks)
    local from = from_xp or ContextExtractor.startFrom(document, first_page)
    return textBetween(document, from,
        from and (upto_xp or ContextExtractor.rangeEndXPointer(document, last_page, total_pages)), marks)
end

-- The two headings a part's text stands between (ScopeResolver.section), as far as they fit these
-- pages: the first one on the first page, the one it ends before on the last page or on the page
-- after it. In a reflowable document they are places, and the first must stand before the second
-- (two entries of the contents can point to one place).
-- `options.place` = the reader's page, for a run that keeps to it: the lines above the next heading
-- are left out while that heading's page is still ahead of the reader.
local function partEnds(document, start_page, end_page, options)
    local from, upto, place = options.starts_at, options.ends_at, options.place
    if from and from.page ~= start_page then from = nil end
    if upto and (upto.page < start_page or upto.page > end_page + 1
            or place and end_page <= place and upto.page > place) then
        upto = nil
    end
    if document.info.has_pages then return from, upto end
    if from and not placeKnown(document, from.xpointer) then from = nil end
    if upto and not placeKnown(document, upto.xpointer) then upto = nil end
    if from and upto and document:compareXPointers(from.xpointer, upto.xpointer) ~= 1 then upto = nil end
    return from, upto
end

--- A reflowable book read page by page: each page's text runs from its start to
--- the next page's start, so the pages together are the whole text, nothing
--- twice and nothing left out (a caller that counts across pages relies on it:
--- the story guide import counts the book's letters before every page).
--- Two things the engine does at a book's end, both measured:
---  - a page may have NO start (an empty pointer; the last "page" of a MOBI).
---    Its text is nothing, and the page before it reads on to the next page
---    that has a start, or to the book's end;
---  - where the engine cannot tell the book's end (documentEndXPointer: a last
---    page that is a picture) the last page's text is nothing.
--- Local reading only: nothing here is sent anywhere and no gate is asked.
--- @param document table KOReader document object (CRE)
--- @return function|nil text_of(page) → string, for a page of 1..total
--- @return table|nil starts (starts[p] = page p's start pointer, false without one)
--- @return number|nil total pages
function ContextExtractor.pageTexts(document)
    local info = document and document.info
    local total = info and tonumber(info.number_of_pages) or 0
    if total < 1 or info.has_pages or not (document.getPageXPointer and document.getTextFromXPointers) then
        return nil
    end
    local starts = {}
    for page = 1, total do
        local ok, xp = pcall(document.getPageXPointer, document, page)
        starts[page] = (ok and type(xp) == "string" and xp ~= "") and xp or false
    end
    local end_xp, end_asked
    local function textOf(page)
        local from = starts[page]
        if not from then return "" end
        local to
        for later = page + 1, total do
            if starts[later] then
                to = starts[later]
                break
            end
        end
        if not to then
            if not end_asked then
                end_asked = true
                end_xp = ContextExtractor.documentEndXPointer(document, total)
            end
            to = end_xp
        end
        if not to then return "" end
        local ok, text = pcall(textBetween, document, from, to)
        return (ok and type(text) == "string") and text or ""
    end
    return textOf, starts, total
end

--- Extract text from visible page ranges using XPointers.
--- @param document table KOReader document object
--- @param ranges table Array of {start_page, end_page} from getVisiblePageRanges
--- @param total_pages number Total pages in document
--- @param from table|nil the heading the first range begins with (partEnds)
--- @param upto table|nil the heading the last range ends before
--- @param marks table|nil what the text says of its place (_marksFor)
--- @return string text
local function extractVisibleText(document, ranges, total_pages, from, upto, marks)
    local parts = {}
    for _idx, r in ipairs(ranges) do
        local text = ContextExtractor.rangeText(document, r.start_page, r.end_page, total_pages,
            from and r.start_page == from.page and from.xpointer or nil,
            upto and r.end_page == upto.page and upto.xpointer or nil, marks)
        if text ~= "" then table.insert(parts, text) end
    end
    return table.concat(parts, "\n")
end
ContextExtractor.visibleText = extractVisibleText

--- Create a new ContextExtractor instance.
-- @param ui KOReader UI instance (ReaderUI)
-- @param settings Settings table with extraction limits
-- @return ContextExtractor instance
function ContextExtractor:new(ui, settings)
    local instance = setmetatable({}, self)
    instance.ui = ui
    instance.settings = settings or {}
    -- document_path: explicit path for sidecar access when ui.document is nil (file browser)
    instance.document_path = settings and settings.document_path or nil
    return instance
end

--- Check if extraction is available (document is open).
-- @return boolean
function ContextExtractor:isAvailable()
    return self.ui and self.ui.document ~= nil
end

--- Check if sidecar data is available (document_path set, for file browser context).
-- @return boolean
function ContextExtractor:hasSidecarAccess()
    return self.document_path ~= nil
end

--- Get the effective document path (open book or explicit path).
-- @return string|nil
function ContextExtractor:getDocumentPath()
    if self.ui and self.ui.document and self.ui.document.file then
        return self.ui.document.file
    end
    return self.document_path
end

-- =============================================================================
-- Sidecar Readers (static) — read per-book data from DocSettings on disk
-- =============================================================================

--- Read annotations array from a book's sidecar file on disk.
-- Works for any book, open or not. Returns the raw annotations array.
-- @param document_path string Full path to the document file
-- @return table Array of annotation tables (may be empty)
function ContextExtractor.readSidecarAnnotations(document_path)
    if not document_path then return {} end
    local DocSettings = require("docsettings")
    local ok, doc_settings = pcall(DocSettings.open, DocSettings, document_path)
    if not ok or not doc_settings then return {} end
    return doc_settings:readSetting("annotations") or {}
end

--- Read notebook content from a book's sidecar file on disk.
-- @param document_path string Full path to the document file
-- @return string Notebook markdown content (may be empty)
function ContextExtractor.readSidecarNotebook(document_path)
    if not document_path then return "" end
    local Notebook = require("koassistant.chat.notebook")
    return Notebook.readForRequest(document_path) or ""
end

--- Read reading progress from a book's sidecar file on disk.
-- @param document_path string Full path to the document file
-- @return table { decimal = number, formatted = string }
function ContextExtractor.readSidecarProgress(document_path)
    if not document_path then return { decimal = 0, formatted = "" } end
    local DocSettings = require("docsettings")
    local ok, doc_settings = pcall(DocSettings.open, DocSettings, document_path)
    if not ok or not doc_settings then return { decimal = 0, formatted = "" } end
    local percent = doc_settings:readSetting("percent_finished") or 0
    local pct = math.floor(percent * 100 + 0.5)
    return {
        decimal = percent,
        formatted = pct .. "%",
    }
end

--- Check if current provider is trusted (bypasses privacy settings).
-- @return boolean
function ContextExtractor:isProviderTrusted()
    return Gates.isTrusted(self.settings, self.settings.provider)
end

--- What the gates need to judge this request: the settings it runs under, the
--- provider it goes to, the book's own values (koassistant/request/privacy_gates.lua).
--- The gate context every read of this extractor is judged by: its settings
--- (the request's own privacy keys, Gates.copyPrivacy), the provider the
--- request goes to, the book's own values and the run's allowance (Allow
--- once, _data_once on those settings) for this extractor's book.
function ContextExtractor:gateContext()
    return { features = self.settings, provider = self.settings.provider,
        book = self:getBookPrivacyOverrides(),
        once = Gates.onceFor(self.settings, self:getDocumentPath()) }
end

--- Get reading progress as percentage.
-- Always calculates fresh from current position for accuracy.
-- @return table { percent = 42, formatted = "42%", decimal = 0.42 }
function ContextExtractor:getReadingProgress()
    local result = {
        percent = 0,
        formatted = "0%",
        decimal = 0,
    }

    if not self:isAvailable() then
        -- Sidecar fallback: read stored progress from disk
        local doc_path = self:getDocumentPath()
        if doc_path then
            local sidecar = ContextExtractor.readSidecarProgress(doc_path)
            result.decimal = sidecar.decimal
            result.percent = math.floor(sidecar.decimal * 100 + 0.5)
            result.formatted = sidecar.formatted
        end
        return result
    end

    local percent_finished = 0

    -- Always calculate fresh from current position when document is open
    -- (doc_settings:readSetting("percent_finished") can be stale until autosave)
    if self.ui.document then
        local total_pages = self.ui.document.info and self.ui.document.info.number_of_pages
        if total_pages and total_pages > 0 then
            local current_page = ContextExtractor.currentPage(self.ui) or 1
            -- Flow-aware progress: count only visible pages when hidden flows active
            if self.ui.document.hasHiddenFlows
                    and self.ui.document:hasHiddenFlows() then
                local visible_at_or_before = 0
                local total_visible = 0
                for page = 1, total_pages do
                    if self.ui.document:getPageFlow(page) == 0 then
                        total_visible = total_visible + 1
                        if page <= current_page then
                            visible_at_or_before = visible_at_or_before + 1
                        end
                    end
                end
                if total_visible > 0 then
                    percent_finished = visible_at_or_before / total_visible
                else
                    percent_finished = current_page / total_pages
                end
            else
                percent_finished = current_page / total_pages
            end

            result.current_page = current_page
            result.total_pages = total_pages
        end
    end

    -- Fallback to saved setting only if live calculation failed
    if percent_finished == 0 and self.ui.doc_settings then
        percent_finished = self.ui.doc_settings:readSetting("percent_finished") or 0
    end

    result.decimal = percent_finished
    result.percent = math.floor(percent_finished * 100 + 0.5)
    result.formatted = tostring(result.percent) .. "%"

    return result
end

--- Per-book privacy overrides (Book Settings ▸ Privacy & Data). Resolved fresh per call
-- via SafeDocSettings (live instance for the open book, disk otherwise).
-- Semantics: a per-book DENY beats everything including trusted providers (most
-- specific intent — "never share this book's data"); a per-book ALLOW satisfies
-- the GLOBAL gate only, so per-action flags still apply (double-gating holds).
-- @return table { highlights = tri, annotations = tri, notebook = tri, book_text = tri }
function ContextExtractor:getBookPrivacyOverrides()
    local doc_path = self:getDocumentPath()
    if not doc_path then return {} end
    -- Memoized per extractor instance (extractors are per-request): in sidecar
    -- mode every uncached call is a DocSettings:open() from disk, and this runs
    -- several times per request (extractForAction + isBookTextExtractionEnabled).
    if self._book_priv_cache and self._book_priv_cache_path == doc_path then
        return self._book_priv_cache
    end
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local ok, ds = pcall(SafeDocSettings.resolve, doc_path, self.ui)
    if not ok or not ds then return {} end
    local out = require("koassistant.books.book_settings").effectivePrivacyOverrides(ds)
    self._book_priv_cache, self._book_priv_cache_path = out, doc_path
    return out
end

--- Check if book text extraction is enabled globally.
-- Trusted providers bypass the toggle (documented contract: trust bypasses ALL
-- data-sharing controls AND text extraction). Every pre-flight/UI gate already
-- honors the bypass — before this did too, extraction silently returned empty
-- under trust while the UI claimed full text was read, and caches recorded
-- used_book_text=false for text the user believed was extracted
-- (injection_gating_audit).
-- @return boolean
function ContextExtractor:isBookTextExtractionEnabled()
    return Gates.allows("book_text", self:gateContext())
end

-- The numbers a document's pages have whatever the size of the type. A PDF's or DjVu's own: true, unless
-- it is one page, or a text MuPDF lays out itself. Of a reflowable one KOReader's stable page numbers, its
-- publisher's or KOReader's own: { { name, page, xpointer }, ... }. nil for none, and where two pages have
-- one number (several books in one file): a page named by it could be either
local function stablePages(document)
    local info = document.info or {}
    if info.has_pages then
        return (info.number_of_pages or 0) > 1 and not document.is_reflowable or nil
    end
    if not (document.hasPageMap and document:hasPageMap()) then return nil end
    local out, taken = {}, {}
    for _i, page in ipairs(document:getPageMap() or {}) do
        -- ("Page 12" is shown as "12": ReaderPageMap:cleanPageLabel)
        local name = tostring(page.label or ""):gsub("[Pp][Aa][Gg][Ee]%s*", ""):gsub("[%s%[%]]+", " ")
            :match("^ ?(.-) ?$")
        if name ~= "" and page.page and page.xpointer and not (out[1] and out[#out].name == name) then
            if taken[name] then return nil end
            taken[name] = true
            out[#out + 1] = { name = name, page = page.page, xpointer = page.xpointer }
        end
    end
    return out[1] and out or nil
end

--- What a text says of its own place, by who asks for it (`options.marks`, Actions.textPlaces):
---   "answer"   = read for an answer that may point to a place: the number of each page where the document
---                has numbers that stay (stablePages), and now and then the chapter (ChapterMarks), with a
---                line before the text that asks for the place of what is quoted;
---   "chapters" = the chapter alone and no such line: the model is to know where it is, not to say it;
---   "places"   = what an answer names (namedPlaces), the pages or else the chapters, and no such line: for
---                what the AI looks up piece by piece, BookTools says once what they are.
--- Nothing for whoever asks for neither: what is translated, quoted, searched or counted is the text as it
--- stands. (The chapters on pages the reader has hidden count too: the text after such pages may be the
--- middle of theirs.)
--- @param options table|nil { marks, page_names = what a page-based document's pages are called, where that
---   is known already (FixedPage.names) }
--- @return table|nil { chapters, pages, names, answer }; what the text then has is noted in it by
---   whoever reads it: `numbered`, `named`
function ContextExtractor:_marksFor(options)
    local kind = options and options.marks
    if not kind then return nil end
    local ok, pages = pcall(stablePages, self.ui.document)
    pages = kind ~= "chapters" and ok and pages or nil
    local chapters = (kind ~= "places" or self:namedPlaces() == "chapters")
        and #ContextExtractor.contents(self.ui) > 0 and ChapterMarks.titles(self.ui.toc.toc) or nil
    return (chapters or pages) and { chapters = chapters, pages = pages, names = options.page_names,
        answer = kind == "answer" } or nil
end

--- How an answer names a place in the open document: by its page where it has page numbers that stay
--- (stablePages), else by its chapter. For whoever says where something stands and sends no text with
--- marks in it: a sentence that the AI's search has found.
--- @return string|nil "pages" or "chapters"; nil for neither
--- @return table|nil where each of them begins in a reflowable document, in its order: { { name = "p. 132"
---   or the chapter's title, nil without one, page, xpointer, in_word = true where that can be inside a
---   word }, ... }; nil for a page-based one (FixedPage.names)
function ContextExtractor:namedPlaces()
    local document, list = self.ui.document, {}
    local ok, pages = pcall(stablePages, document)
    if ok and pages then
        if pages == true then return "pages" end
        for i, it in ipairs(pages) do
            list[i] = { name = "p. " .. it.name, page = it.page, xpointer = it.xpointer, in_word = true }
        end
        return "pages", list
    end
    if (document.info or {}).has_pages or #ContextExtractor.contents(self.ui) == 0 then return nil end
    local several = false
    for i, it in ipairs(ChapterMarks.titles(self.ui.toc.toc) or {}) do
        list[i] = { name = it.title ~= "" and it.title or nil, page = it.page, xpointer = it.xpointer }
        several = several or list[i].name ~= list[1].name
    end
    if several then return "chapters", list end
end

--- Which of these places a page of a reflowable document has, for whoever knows how much of its text
--- stands before a sentence.
--- @param page number raw page
--- @param list table namedPlaces'
--- @param options table|nil { starts_at = the heading that what is read of this page begins with
---   (getPageRangeText) }
--- @return table { { name, before = what of the page's text stands before it }, ... }: first the one the
---   page begins in, `before` = "", where there is one
function ContextExtractor:placesOn(page, list, options)
    local document, out, reached = self.ui.document, {}, 0
    local from = partEnds(document, page, page, options or {})
    local begin = from and from.xpointer or ContextExtractor.startFrom(document, page)
    for _i, it in ipairs(begin and list or {}) do
        local on = it.page or 0
        -- (as in byPage: one that is out of order names nothing)
        if on >= reached and on <= page then
            local comes = on == page and placeKnown(document, it.xpointer)
                and document:compareXPointers(begin, it.xpointer)
            if comes == 1 then
                local before = textBetween(document, begin, it.xpointer)
                out[#out + 1] = { name = it.name, before = it.in_word and PageMarks.before(before) or before }
                reached = on
            elseif on < page or comes then
                out, reached = { { name = it.name, before = "" } }, on
            end
        end
    end
    return out
end

--- Get book text up to current reading position.
-- @param options table { max_chars = 1000000, max_pages = 500, marks = what the text says of its own
--   place (_marksFor) }
-- @return table { text, truncated, char_count, disabled, coverage_start, coverage_end }
--   coverage_start/coverage_end are percentages (0-100) when truncated, nil otherwise (tellCut)
function ContextExtractor:getBookText(options)
    options = options or {}
    local max_chars = options.max_chars or self.settings.max_book_text_chars or Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS
    local max_pages = options.max_pages or self.settings.max_pdf_pages or Constants.EXTRACTION_DEFAULTS.MAX_PDF_PAGES

    logger.dbg("ContextExtractor:getBookText called, enable_book_text_extraction=",
               self.settings.enable_book_text_extraction and "true" or "false/nil")

    local result = {
        text = "",
        truncated = false,
        char_count = 0,
        disabled = false,
        coverage_start = nil,  -- Percentage where extracted text starts (when truncated)
        coverage_end = nil,    -- Percentage where extracted text ends (current progress)
    }

    -- Check global gate - if disabled, return empty
    if not self:isBookTextExtractionEnabled() then
        logger.dbg("ContextExtractor:getBookText - extraction disabled by setting, returning empty")
        result.disabled = true
        return result
    end

    if not self:isAvailable() then
        return result
    end

    local book_text, marks = "", self:_marksFor(options)
    local read_from -- where the reading began, when Max Pages cut it

    -- Get progress BEFORE navigation (EPUB extraction temporarily moves position)
    local saved_progress = self:getReadingProgress()

    if not self.ui.document.info.has_pages then
        -- EPUB/flowing document: use XPointers
        local document = self.ui.document
        local total_pages = document.info.number_of_pages or 0

        if document.hasHiddenFlows and document:hasHiddenFlows() and total_pages > 0 then
            -- Flow-aware path: extract only visible (flow 0) pages
            local success, text = pcall(function()
                local current_page = ContextExtractor.readerPage(document)
                if not current_page then return "" end
                local ranges = ContextExtractor.getVisiblePageRanges(document, 1, current_page)
                return extractVisibleText(document, ranges, total_pages, nil, nil, marks)
            end)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract flow-aware EPUB text:", text)
            end
        else
            -- Standard path: extract from beginning to current position. Position captured
            -- BEFORE the pcall and restored unconditionally after — an error right after
            -- gotoPos(0) would otherwise strand the reader at the book START (same
            -- position-safety rule as getBookTextRange; background fires depend on it).
            local place = savePlace(self.ui.document)
            local success, text = pcall(function()
                local here = place.xp
                -- On a page with nothing on it what is read ends with the page before (B878)
                if place.page then
                    here = ContextExtractor.rangeEndXPointer(document, place.page - 1, total_pages)
                end
                if not here then
                    return ""
                end
                -- Jump to beginning to get start position
                document:gotoPos(0)
                local start_xp = document:getXPointer()
                if start_xp == "" then start_xp = ContextExtractor.startFrom(document, 1) end
                -- Return to current position
                document:gotoXPointer(here)
                -- Extract text between start and current
                return textBetween(document, start_xp, here, marks)
            end)
            restorePlace(self.ui.document, place)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract EPUB text:", text)
            end
        end
    else
        -- PDF/page-based document: extract page by page
        local document = self.ui.document
        local current_page = ContextExtractor.currentPage(self.ui) or 1
        local start_page, cut = firstWithinLimit(document, 1, current_page, max_pages)
        if cut then read_from = ContextExtractor.flowFraction(document, start_page - 1) end
        book_text = FixedPage.rangeText(document, start_page, current_page, nil, nil, nil, marks)
    end

    -- (saved_progress: captured before the EPUB's navigation, which moves the position)
    result.text = ContextExtractor.tellCut(result, book_text, {
        from = 0, to = saved_progress.decimal, read_from = read_from,
        max_pages = max_pages, max_chars = max_chars,
        notice = "[The text covers ~%d%%-%d%%. Earlier content truncated due to extraction limit.]",
        marks = marks,
    })
    result.char_count = #result.text

    return result
end

--- Get book text between two progress positions (for incremental cache updates).
-- Used to extract only the "delta" of new content since a cached position.
-- @param from_progress number Start position as decimal (0.0-1.0)
-- @param to_progress number End position as decimal (0.0-1.0)
-- @param options table { max_chars = 1000000, max_pages = 500, marks = what the text says of its own
--   place (_marksFor) }
-- @return table { text, truncated, char_count, disabled, coverage_start, coverage_end }
--   coverage_start/coverage_end are percentages (0-100) when truncated, nil otherwise (tellCut)
function ContextExtractor:getBookTextRange(from_progress, to_progress, options)
    options = options or {}
    local max_chars = options.max_chars or self.settings.max_book_text_chars or Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS
    local max_pages = options.max_pages or self.settings.max_pdf_pages or Constants.EXTRACTION_DEFAULTS.MAX_PDF_PAGES

    logger.dbg("ContextExtractor:getBookTextRange called, from=", from_progress, "to=", to_progress)

    local result = {
        text = "",
        truncated = false,
        char_count = 0,
        disabled = false,
        coverage_start = nil,  -- Percentage where extracted text starts (when truncated)
        coverage_end = nil,    -- Percentage where extracted text ends
    }

    -- Validate inputs
    if not from_progress or not to_progress or from_progress >= to_progress then
        logger.warn("ContextExtractor:getBookTextRange - invalid range:", from_progress, "to", to_progress)
        return result
    end

    -- Check global gate
    if not self:isBookTextExtractionEnabled() then
        logger.dbg("ContextExtractor:getBookTextRange - extraction disabled by setting")
        result.disabled = true
        return result
    end

    if not self:isAvailable() then
        return result
    end

    local total_pages = self.ui.document.info and self.ui.document.info.number_of_pages
    if not total_pages or total_pages <= 0 then
        logger.warn("ContextExtractor:getBookTextRange - cannot determine total pages")
        return result
    end

    local book_text, marks = "", self:_marksFor(options)
    local read_from -- where the reading began, when Max Pages cut it

    if not self.ui.document.info.has_pages then
        -- EPUB/flowing document: use XPointers
        local document = self.ui.document
        -- Callers pass raw page fractions (page / total); 1e-9 maps them back
        -- to exactly that page, where float rounding could add or drop one
        local from_page = math.max(1, math.floor(from_progress * total_pages + 1e-9))
        local to_page = math.min(total_pages, math.ceil(to_progress * total_pages - 1e-9))

        if document.hasHiddenFlows and document:hasHiddenFlows() then
            -- Flow-aware path: extract only visible (flow 0) pages in range
            local success, text = pcall(function()
                local ranges = ContextExtractor.getVisiblePageRanges(document, from_page, to_page)
                return extractVisibleText(document, ranges, total_pages, nil, nil, marks)
            end)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract flow-aware EPUB range text:", text)
            end
        else
            -- Standard path: navigate to get XPointers. The reader's position is captured
            -- BEFORE the pcall and restored unconditionally after — a mid-navigation error
            -- must never strand the position pages back (KOReader's progress autosave would
            -- silently persist it; background auto-update fires depend on this).
            local place = savePlace(document)
            local success, text = pcall(function()
                -- The top of a page; one with nothing on it begins where the next text does (B878)
                local function topOf(page)
                    document:gotoPage(page)
                    local xp = document:getXPointer()
                    if xp == "" then xp = ContextExtractor.rangeEndXPointer(document, page - 1, total_pages) end
                    return xp
                end
                local start_xp = topOf(from_page)

                -- The last page has no "next page start" to bound on
                local end_xp = to_page >= total_pages
                    and ContextExtractor.documentEndXPointer(document, total_pages)
                if not end_xp then end_xp = topOf(to_page) end

                return textBetween(document, start_xp, end_xp, marks)
            end)
            restorePlace(document, place)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract EPUB range text:", text)
            end
        end
    else
        -- PDF/page-based document: extract page by page. A text that ended on a page had that
        -- page whole (an EPUB's ends where its last page begins), so what follows it begins on
        -- the next one
        local document = self.ui.document
        local from_page = math.floor(from_progress * total_pages + 1e-9) + 1
        local to_page = math.min(total_pages, math.ceil(to_progress * total_pages - 1e-9))

        local cut
        from_page, cut = firstWithinLimit(document, from_page, to_page, max_pages)
        if cut then read_from = (from_page - 1) / total_pages end
        book_text = FixedPage.rangeText(document, from_page, to_page, nil, nil, nil, marks)
    end

    result.text = ContextExtractor.tellCut(result, book_text, {
        from = from_progress, to = to_progress, read_from = read_from,
        max_pages = max_pages, max_chars = max_chars,
        notice = "[New content covers ~%d%%-%d%%. Earlier portion truncated due to extraction limit.]",
        marks = marks,
    })
    result.char_count = #result.text

    logger.dbg("ContextExtractor:getBookTextRange - extracted", result.char_count, "chars")
    return result
end

--- Get full document text (entire document, ignores reading position).
-- Used for short content analysis (papers, articles) where AI should see everything.
-- @param options table { max_chars = 1000000, max_pages = 500, marks = what the text says of its own
--   place (_marksFor) }
-- @return table { text, truncated, char_count, disabled, coverage_start, coverage_end }
function ContextExtractor:getFullDocumentText(options)
    options = options or {}
    local max_chars = options.max_chars or self.settings.max_book_text_chars or Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS
    local max_pages = options.max_pages or self.settings.max_pdf_pages or Constants.EXTRACTION_DEFAULTS.MAX_PDF_PAGES

    logger.dbg("ContextExtractor:getFullDocumentText called")

    local result = {
        text = "",
        truncated = false,
        char_count = 0,
        disabled = false,
        coverage_start = nil,
        coverage_end = nil,
    }

    -- Check global gate
    if not self:isBookTextExtractionEnabled() then
        logger.dbg("ContextExtractor:getFullDocumentText - extraction disabled")
        result.disabled = true
        return result
    end

    if not self:isAvailable() then
        return result
    end

    local total_pages = self.ui.document.info and self.ui.document.info.number_of_pages
    if not total_pages or total_pages <= 0 then
        return result
    end

    local book_text, marks = "", self:_marksFor(options)
    local read_from -- where the reading began, when Max Pages cut it

    if not self.ui.document.info.has_pages then
        -- EPUB: extract from start to END (not current position)
        local document = self.ui.document

        if document.hasHiddenFlows and document:hasHiddenFlows() and total_pages > 0 then
            -- Flow-aware path: extract only visible (flow 0) pages
            local success, text = pcall(function()
                local ranges = ContextExtractor.getVisiblePageRanges(document, 1, total_pages)
                return extractVisibleText(document, ranges, total_pages, nil, nil, marks)
            end)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract flow-aware full EPUB text:", text)
            end
        else
            -- Standard path: navigate to get start/end XPointers. The reader's
            -- place is put back whether or not the walk fails midway
            local place = savePlace(document)
            local success, text = pcall(function()
                -- gotoPage(total_pages) + getXPointer() is the TOP of the last page,
                -- which dropped the book's final page from every full extraction
                local end_xp = ContextExtractor.rangeEndXPointer(document, total_pages, total_pages)

                document:gotoPos(0)
                local start_xp = document:getXPointer()
                if start_xp == "" then start_xp = ContextExtractor.startFrom(document, 1) end

                return textBetween(document, start_xp, end_xp, marks)
            end)
            restorePlace(document, place)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract full EPUB text:", text)
            end
        end
    else
        -- PDF: extract ALL pages
        local document = self.ui.document
        local start_page, cut = firstWithinLimit(document, 1, total_pages, max_pages)
        if cut then read_from = ContextExtractor.flowFraction(document, start_page - 1) end
        book_text = FixedPage.rangeText(document, start_page, total_pages, nil, nil, nil, marks)
    end

    result.text = ContextExtractor.tellCut(result, book_text, {
        from = 0, to = 1, read_from = read_from,
        max_pages = max_pages, max_chars = max_chars,
        notice = "[Document text covers ~%d%%-%d%%. Earlier content truncated due to extraction limit.]",
        marks = marks,
    })
    result.char_count = #result.text

    logger.dbg("ContextExtractor:getFullDocumentText - extracted", result.char_count, "chars")
    return result
end

--- Get text for a specific page range (used for Section X-Ray extraction).
-- Extracts text bounded to [start_page, end_page], respecting hidden flows. A part that begins
-- or ends at a heading (ScopeResolver.section) is cut there, in the middle of a page too: its text
-- begins with its own heading, and what stands above the next heading belongs to it.
-- @param start_page number Start page (inclusive)
-- @param end_page number End page (inclusive)
-- @param options table { max_chars = 1000000, starts_at, ends_at = the two headings,
--   place = the reader's page for a run that keeps to it (partEnds), marks = what the text says of its
--   own place (_marksFor) }
-- @return table { text, truncated, char_count, disabled }
function ContextExtractor:getPageRangeText(start_page, end_page, options)
    options = options or {}
    local max_chars = options.max_chars or self.settings.max_book_text_chars or Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS

    -- dbg, not info: the book-tools search scans page-by-page, so this fires once per page
    -- of the book per search (~1500 log lines on a 750-page book at info level)
    logger.dbg("ContextExtractor:getPageRangeText called, pages", start_page, "-", end_page)

    local result = {
        text = "",
        truncated = false,
        char_count = 0,
        disabled = false,
    }

    if not self:isBookTextExtractionEnabled() then
        result.disabled = true
        return result
    end

    if not self:isAvailable() then
        return result
    end

    local total_pages = self.ui.document.info and self.ui.document.info.number_of_pages
    if not total_pages or total_pages <= 0 then
        return result
    end

    -- Clamp to valid range
    start_page = math.max(1, math.min(start_page, total_pages))
    end_page = math.max(start_page, math.min(end_page, total_pages))

    local book_text, marks = "", self:_marksFor(options)
    local document = self.ui.document
    local from, upto = partEnds(document, start_page, end_page, options)

    if not document.info.has_pages then
        -- EPUB: extract using XPointers for the page range
        if document.hasHiddenFlows and document:hasHiddenFlows() then
            -- Flow-aware: only visible pages within range
            local success, text = pcall(function()
                local ranges = ContextExtractor.getVisiblePageRanges(document, start_page, upto and upto.page or end_page)
                return extractVisibleText(document, ranges, total_pages, from, upto, marks)
            end)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed flow-aware page range extraction:", text)
            end
        else
            -- Standard: XPointer-based range extraction
            local success, text = pcall(ContextExtractor.rangeText, document, start_page, end_page, total_pages,
                from and from.xpointer, upto and upto.xpointer, marks)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed page range EPUB extraction:", text)
            end
        end
    else
        -- PDF: extract specified page range
        book_text = FixedPage.rangeText(document, start_page, end_page, nil, from, upto, marks)
    end

    -- (no page limit here: the pages were picked)
    result.text = ContextExtractor.tellCut(result, book_text, {
        from = (start_page - 1) / total_pages, to = end_page / total_pages, max_chars = max_chars,
        notice = string.format("[Section text truncated due to extraction limit. Showing last %d characters.]", max_chars),
        marks = marks,
    })
    result.char_count = #result.text
    -- (the first and the last page's own number, where the text names its pages)
    if marks and marks.numbered then result.first_number, result.last_number = marks.first, marks.last end

    logger.dbg("ContextExtractor:getPageRangeText - extracted", result.char_count, "chars from pages", start_page, "-", end_page)
    return result
end

--- How far a text goes that was read from the document's first page on, for the chat it goes
--- into (MessageHistory:bringsText): a chat that holds all there is to read searches nothing
--- by itself (BookToolRunner.defaultOn).
--- @param document table  the open document
--- @param read table  what was read ({ text, truncated })
--- @param range table|nil  { start_page, end_page, starts_at, ends_at }; nil = the whole document
--- @return table|nil { file, page = the last one, pages = how many there are: with another
---   layout the number says nothing }; nil for a part from further on, and for a text a limit cut
function ContextExtractor.reachOf(document, read, range)
    local pages = document.info and document.info.number_of_pages
    if not pages or read.truncated or (read.text or "") == "" then return nil end
    if range and (range.start_page ~= 1 or range.starts_at or range.ends_at) then return nil end
    return { file = document.file, page = range and range.end_page or pages, pages = pages }
end

--- A read up to the reader's place that came back empty: does nothing stand before it yet
--- (the cover, the first page with text), or does the file hold no text at all (a scan)?
--- The pages from the reader's own on tell; the share of the book read does not, page 2 of
--- 60 is 3% (B1000). Local reading: nothing of it goes into the request.
--- @return boolean true when text follows
function ContextExtractor:textFollows()
    local page = ContextExtractor.currentPage(self.ui)
    return page ~= nil and self:getPageRangeText(page, page + 20).char_count > 0
end

--- Get text of the current visible page.
-- Uses same extraction approach as translateCurrentPage():
--   EPUB/CRE: screen coordinates (getTextFromPositions) for exact visible content
--   PDF/DjVu: the page's text as every run of pages has it, without what is printed around it
--   (FixedPage.body)
-- Exempt from text extraction gating (single page is minimal data).
-- @return table { text, char_count }
function ContextExtractor:getVisiblePageText()
    local result = {
        text = "",
        char_count = 0,
    }

    if not self:isAvailable() then
        return result
    end

    local document = self.ui.document
    local page_text = nil

    -- Detect document type: CRE (EPUB) vs PDF/DjVu
    local is_cre_document = document.getXPointer ~= nil

    if is_cre_document then
        -- EPUB/CRE: use screen positions for exact visible content
        local view_dimen = self.ui.view and self.ui.view.dimen
        local here = document:getXPointer()
        if here == "" then
            -- Nothing on the page (B878). Asked by the screen's corners the engine
            -- answers with the nearest word, the last one of the page before.
            view_dimen = nil
            page_text = ContextExtractor.rangeText(document, ContextExtractor.readerPage(document),
                ContextExtractor.lastPageOnScreen(self.ui))
        end
        if view_dimen then
            local pos0 = { x = 0, y = 0 }
            local pos1 = { x = view_dimen.w, y = view_dimen.h }
            local success, pos_result = pcall(document.getTextFromPositions, document, pos0, pos1, true)
            if success and pos_result and pos_result.text and pos_result.text ~= "" then
                page_text = pos_result.text
            end
        end

        -- Fallback: try getTextFromXPointer
        if (not page_text or page_text == "") and document.getTextFromXPointer then
            if here and here ~= "" then
                local success, text = pcall(document.getTextFromXPointer, document, here)
                if success and text and text ~= "" then
                    page_text = text
                end
            end
        end
    else
        -- PDF/DjVu, where KOReader takes the page's words from the file (never with its Forced OCR on)
        local current_page = self.ui.view and self.ui.view.state and self.ui.view.state.page or 1
        if FixedPage.hasWords(document, current_page) then
            local success, text = pcall(FixedPage.body, document, current_page)
            if success then page_text = text end
        end
    end

    page_text = page_text or ""
    result.text = page_text
    result.char_count = #page_text

    logger.dbg("ContextExtractor:getVisiblePageText - extracted", result.char_count, "chars")
    return result
end

--- Whether an entry of KOReader's annotations list is a highlight. The list
--- holds the page bookmarks too (no drawer, the page's first words as text),
--- which are not the reader's highlights: every reader of the list that means
--- highlights asks this (the sweep of 2026-11-06).
function ContextExtractor.isHighlight(a)
    return type(a) == "table" and a.drawer ~= nil and type(a.text) == "string" and a.text ~= ""
end

--- The page a highlight starts on, as a raw page of the layout it is compared
--- in. With the open document it is read from the highlight's own place:
--- KOReader brings the number it stores up to date only when it saves, so
--- after a font change that number is the old layout's. Without a document:
--- the number KOReader stored at the book's last close. nil = not known.
function ContextExtractor.annotationPage(annotation, document)
    local at = annotation.page
    if type(at) == "number" then return at end
    if type(at) == "string" and document and document.getPageFromXPointer then
        local ok, page = pcall(document.getPageFromXPointer, document, at)
        if ok and type(page) == "number" and page > 0 then return page end
    end
    return tonumber(annotation.pageno)
end

--- The last page the reader has in front of them, a raw page of the open
--- document: the page on screen, the second one when two are shown side by
--- side, and in the continuous view the next one, which the lower part of
--- the screen can show. A highlight up to it is one the reader is looking at
--- or has passed. nil with no document.
function ContextExtractor.lastPageOnScreen(ui)
    local doc = ui and ui.document
    if not doc then return nil end
    local page
    if doc.info and doc.info.has_pages then
        page = ui.view and ui.view.state and ui.view.state.page
        if page and ui.view.page_scroll then page = page + 1 end
    else
        local ok, found = pcall(ContextExtractor.readerPage, doc)
        page = ok and found or nil
        if page then
            if ui.view and ui.view.view_mode == "scroll" then
                page = page + 1
            else
                local okv, visible = pcall(doc.getVisiblePageCount, doc)
                page = page + math.max(1, okv and tonumber(visible) or 1) - 1
            end
        end
    end
    return tonumber(page)
end

--- The same for a book that is not open, from what KOReader stored at its
--- last close: the page of a PDF, or the share read of a reflowable book
--- times the page count of that layout (the numbers its highlights carry are
--- of the same layout). nil = not known, and then nothing is left out.
function ContextExtractor.readSidecarPlacePage(document_path)
    if not document_path then return nil end
    local DocSettings = require("docsettings")
    local ok, doc_settings = pcall(DocSettings.open, DocSettings, document_path)
    if not ok or not doc_settings then return nil end
    local last_page = tonumber(doc_settings:readSetting("last_page"))
    if last_page and last_page > 0 then return last_page end
    local percent = tonumber(doc_settings:readSetting("percent_finished"))
    local pages = tonumber(doc_settings:readSetting("doc_pages"))
    if not (percent and pages) or percent <= 0 or pages <= 0 then return nil end
    return math.max(1, math.ceil(percent * pages - 1e-6))
end

--- Whether a highlight lies past the reader's place: it starts on a page
--- after `up_to_page`. A request that keeps to the reader's place leaves such
--- a highlight and its note out (the maintainer, 2026-12-21: a request that
--- sends no later book text sends no notes on it either). One whose page is
--- not known stays.
function ContextExtractor.isAfterPlace(annotation, up_to_page, document)
    if not up_to_page then return false end
    local page = ContextExtractor.annotationPage(annotation, document)
    return page ~= nil and page > up_to_page
end

--- The line a request carries in place of the highlights it leaves out, so
--- the answer does not take the list for the whole of the reader's marks.
function ContextExtractor.leftOutLine(count, with_notes)
    if not count or count <= 0 then return nil end
    local what = count == 1 and "1 highlight" or (count .. " highlights")
    if with_notes then what = what .. (count == 1 and " (with its note)" or " (with their notes)") end
    return "(Not included: " .. what .. " from pages after the reader's current place.)"
end

--- Format a raw annotations array into highlights (text only, no notes).
-- @param annotations table Array of annotation tables from ui.annotation or sidecar
-- @param options table { max_count = 100, include_chapter = true,
--   up_to_page = the reader's place (a highlight after it is left out and counted),
--   document = the open document, for a highlight's page in this layout }
-- @return table { formatted = "...", count = number, items = array, left_out = number }
function ContextExtractor.formatHighlights(annotations, options)
    options = options or {}
    local max_count = options.max_count or 100
    local include_chapter = options.include_chapter ~= false

    local result = { formatted = "", count = 0, items = {}, left_out = 0 }
    local lines = {}
    local count = 0

    for _idx, annotation in ipairs(annotations) do
        if ContextExtractor.isHighlight(annotation)
                and ContextExtractor.isAfterPlace(annotation, options.up_to_page, options.document) then
            result.left_out = result.left_out + 1
        elseif count >= max_count then
            if not options.up_to_page then break end
        elseif ContextExtractor.isHighlight(annotation) then
            count = count + 1
            table.insert(result.items, {
                text = annotation.text,
                chapter = annotation.chapter,
                pageno = annotation.pageno,
            })
            local line = '- "' .. annotation.text .. '"'
            if include_chapter and annotation.chapter then
                line = line .. " (Chapter: " .. annotation.chapter .. ")"
            elseif annotation.pageno then
                line = line .. " (Page " .. annotation.pageno .. ")"
            end
            table.insert(lines, line)
        end
    end

    -- (with nothing kept the block stays empty: its section leaves the prompt)
    if count > 0 and result.left_out > 0 then
        table.insert(lines, ContextExtractor.leftOutLine(result.left_out))
    end
    result.formatted = table.concat(lines, "\n")
    result.count = count
    return result
end

--- Get highlights from the document (text only, no notes).
-- Falls back to sidecar when no open book but document_path is set.
-- @param options table { max_count = 100, include_chapter = true }
-- @return table { formatted = "...", count = number, items = array }
function ContextExtractor:getHighlights(options)
    logger.dbg("ContextExtractor:getHighlights called")

    -- Open book: read from annotation module
    if self:isAvailable() and self.ui.annotation and self.ui.annotation.annotations then
        logger.dbg("ContextExtractor:getHighlights - found", #self.ui.annotation.annotations, "annotations")
        return ContextExtractor.formatHighlights(self.ui.annotation.annotations, options)
    end

    -- Sidecar fallback: read from DocSettings on disk
    local doc_path = self:getDocumentPath()
    if doc_path then
        logger.dbg("ContextExtractor:getHighlights - sidecar fallback for", doc_path)
        local annotations = ContextExtractor.readSidecarAnnotations(doc_path)
        return ContextExtractor.formatHighlights(annotations, options)
    end

    logger.dbg("ContextExtractor:getHighlights - not available (no document or path)")
    return { formatted = "", count = 0, items = {}, left_out = 0 }
end

--- The book's record of the notes the plugin wrote on the reader's tap
--- (koassistant/chat/highlight_note.lua), for formatAnnotations. nil when
--- there is no book or its settings cannot be read: every note then goes as
--- the reader's own, as before the record existed.
function ContextExtractor.noteRecord(document_path, ui)
    if not document_path then return nil end
    local ok, ds = pcall(function()
        return require("koassistant.storage.doc_settings").resolve(document_path, ui)
    end)
    return ok and ds or nil
end

-- What a saved answer is called in a request, by the kind of window it was
-- saved from; any other kind is an answer of the action that wrote it
local SAVED_ANSWER = {
    translate = "Saved translation",
    dictionary = "Saved dictionary answer",
}

--- A highlight's note as the lines a request carries (B756 c). The reader's
--- own words are "[Note: ...]". An answer the plugin saved there is marked as
--- a saved answer, piece by piece from the record, so a model does not take
--- an AI's words for the reader's own thoughts; a piece is sent without the
--- line that names its action or its headword (the mark says it). Words the reader wrote
--- around the pieces stay notes, in the note's order. A note with no record,
--- or whose pieces the reader has rewritten, is the reader's. Pure but for
--- the record's read.
-- @param annotation table { note, datetime, ... }
-- @param record the book's settings object (noteRecord), nil = none
-- @return table the lines, each one bracketed
function ContextExtractor.noteLines(annotation, record)
    local note = annotation.note
    local parts
    if record then
        local ok, _state, found = pcall(require("koassistant.chat.highlight_note").recordOf, record, annotation)
        if ok then parts = found end
    end
    if type(parts) ~= "table" or #parts == 0 then
        return { "[Note: " .. note .. "]" }
    end
    local lines = {}
    local function own(text)
        text = text:gsub("^%s+", ""):gsub("%s+$", "")
        if text ~= "" then lines[#lines + 1] = "[Note: " .. text .. "]" end
    end
    local at = 1
    for _idx, part in ipairs(parts) do
        own(note:sub(at, part.from - 1))
        local label = SAVED_ANSWER[part.kind]
        if not label then
            label = part.action_name and ("Saved AI answer (" .. part.action_name .. ")") or "Saved AI answer"
        end
        -- a definition kept from the dictionary: its entry word, which the
        -- line above it in the note (cut below, as an action's line is) shows
        if part.kind == "dictionary" and type(part.headword) == "string" and part.headword ~= "" then
            label = label .. " (" .. part.headword .. ")"
        end
        local answer = part.lead and part.text:sub(part.lead + 1) or part.text
        lines[#lines + 1] = "[" .. label .. ": " .. answer .. "]"
        at = part.from + part.len
    end
    own(note:sub(at))
    return lines
end

--- Format a raw annotations array into annotations (highlights with user notes).
-- @param annotations table Array of annotation tables from ui.annotation or sidecar
-- @param options table { max_count = 100, include_chapter = true,
--   record = the book's record of the notes the plugin wrote (noteRecord): every caller passes it,
--   up_to_page, document = as formatHighlights takes them }
-- @return table { formatted = "...", count = number, items = array, left_out = number }
function ContextExtractor.formatAnnotations(annotations, options)
    options = options or {}
    local max_count = options.max_count or 100
    local include_chapter = options.include_chapter ~= false

    local result = { formatted = "", count = 0, items = {}, left_out = 0 }
    local lines = {}
    local count = 0

    for _idx, annotation in ipairs(annotations) do
        if ContextExtractor.isHighlight(annotation)
                and ContextExtractor.isAfterPlace(annotation, options.up_to_page, options.document) then
            result.left_out = result.left_out + 1
        elseif count >= max_count then
            if not options.up_to_page then break end
        elseif ContextExtractor.isHighlight(annotation) then
            count = count + 1
            table.insert(result.items, {
                text = annotation.text,
                note = annotation.note,
                chapter = annotation.chapter,
                pageno = annotation.pageno,
            })
            local line = '- "' .. annotation.text .. '"'
            if annotation.note and annotation.note ~= "" then
                line = line .. "\n  " .. table.concat(ContextExtractor.noteLines(annotation, options.record), "\n  ")
            end
            if include_chapter and annotation.chapter then
                line = line .. "\n  (Chapter: " .. annotation.chapter .. ")"
            elseif annotation.pageno then
                line = line .. "\n  (Page " .. annotation.pageno .. ")"
            end
            table.insert(lines, line)
        end
    end

    if count > 0 and result.left_out > 0 then
        table.insert(lines, ContextExtractor.leftOutLine(result.left_out, true))
    end
    result.formatted = table.concat(lines, "\n")
    result.count = count
    return result
end

--- Get annotations (highlights with user notes attached).
-- Falls back to sidecar when no open book but document_path is set.
-- @param options table { max_count = 100, include_chapter = true }
-- @return table { formatted = "...", count = number, items = array }
function ContextExtractor:getAnnotations(options)
    local doc_path = self:getDocumentPath()
    -- the caller's options and the book's record of the notes the plugin wrote
    local with_record = { record = ContextExtractor.noteRecord(doc_path, self.ui) }
    for k, v in pairs(options or {}) do with_record[k] = v end

    -- Open book: read from annotation module
    if self:isAvailable() and self.ui.annotation and self.ui.annotation.annotations then
        return ContextExtractor.formatAnnotations(self.ui.annotation.annotations, with_record)
    end

    -- Sidecar fallback: read from DocSettings on disk
    if doc_path then
        local annotations = ContextExtractor.readSidecarAnnotations(doc_path)
        return ContextExtractor.formatAnnotations(annotations, with_record)
    end

    return { formatted = "", count = 0, items = {}, left_out = 0 }
end

--- Elapsed time worded for {time_since_last_read}: "Just now", "5 minutes ago",
-- "1 hour ago", "3 days ago". Pure; a time ahead of now (a clock set back) is "Just now".
-- @param seconds number  seconds since the book was last read
-- @return string
function ContextExtractor.timeSinceText(seconds)
    if seconds < 60 then
        return "Just now"
    elseif seconds < 3600 then
        local minutes = math.floor(seconds / 60)
        return minutes == 1 and "1 minute ago" or (minutes .. " minutes ago")
    elseif seconds < 86400 then
        local hours = math.floor(seconds / 3600)
        return hours == 1 and "1 hour ago" or (hours .. " hours ago")
    end
    local days = math.floor(seconds / 86400)
    return days == 1 and "1 day ago" or (days .. " days ago")
end

--- How long ago KOReader's statistics database last recorded this book being read,
-- worded for {time_since_last_read} (B466). The book file's access time said "Just now"
-- at every open, reading the file being what opening does. Works for the open book and
-- for a closed one (the md5 comes from its sidecar).
-- @return string|nil  nil when the database holds no record of the book
function ContextExtractor:getTimeSinceLastRead()
    local doc_path = self:getDocumentPath()
    if not doc_path then return nil end
    local ok, ds = pcall(require("koassistant.storage.doc_settings").resolve, doc_path, self.ui)
    if not ok or not ds then return nil end
    local last_read = require("koassistant.books.stats_reader").getLastReadTime(
        ds:readSetting("partial_md5_checksum"))
    if not last_read then return nil end
    return ContextExtractor.timeSinceText(os.time() - last_read)
end

--- Get reading statistics.
-- @return table { chapters_read, chapter_title, page_number }
function ContextExtractor:getReadingStats()
    local result = {
        chapters_read = "0",
        chapter_title = "(Chapter unavailable)",
        page_number = "",
    }

    if not self:isAvailable() then
        return result
    end

    -- Get current chapter title from TOC
    local success_chapter, chapter_info = pcall(function()
        if self.ui.toc then
            local current_page = ContextExtractor.currentPage(self.ui)
            if current_page then
                local title = self.ui.toc:getTocTitleByPage(current_page)
                if title and title ~= "" then
                    return { title = title }
                end
            end
        end
        return nil
    end)

    if success_chapter and chapter_info then
        result.chapter_title = chapter_info.title
    end

    -- Get the EPUB reference page label from the document's page map
    -- (the print-edition page number embedded in <nav epub:type="page-list">).
    -- This is stable across font size / screen, unlike KOReader's reflow page
    -- index, which makes it meaningful to the AI. Empty when the book ships no
    -- page map (most EPUBs) or for page-based formats (PDF).
    local success_page, page_label = pcall(function()
        if self.ui.pagemap and self.ui.pagemap.has_pagemap then
            return self.ui.pagemap:getCurrentPageLabel(true)
        end
        return nil
    end)
    if success_page and page_label and page_label ~= "" then
        result.page_number = tostring(page_label)
    end

    -- Calculate chapters read (approximate from TOC)
    local success_count, chapters = pcall(function()
        local current_page = ContextExtractor.currentPage(self.ui) or 1
        local count = 0
        for _idx, entry in ipairs((ContextExtractor.headings(self.ui))) do
            if entry.page and entry.page <= current_page then
                count = count + 1
            end
        end
        return count
    end)

    if success_count then
        result.chapters_read = tostring(chapters)
    end

    return result
end

--- Extract all context data for an action.
-- =============================================================================
-- Document Cache Extraction
-- Read cached content from previous X-Ray or Summary runs
-- =============================================================================

--- Get cached X-Ray (partial document analysis to reading position).
-- @return table { text, progress, progress_formatted, used_annotations }
--   used_annotations: Whether annotations were included when building this cache.
--   Use this to determine if annotation permission is required to read the cache.
function ContextExtractor:getXrayCache()
    local result = { text = "", progress = nil, progress_formatted = nil, used_highlights = nil, used_annotations = nil, used_book_text = nil }

    local doc_path = self:getDocumentPath()
    if not doc_path then return result end

    local ActionCache = require("koassistant.artifacts.action_cache")
    local entry = ActionCache.getXrayCache(doc_path)

    if entry then
        result.text = entry.result or ""
        result.progress = entry.progress_decimal
        result.used_highlights = entry.used_highlights
        result.used_annotations = entry.used_annotations
        result.used_book_text = entry.used_book_text
        if entry.progress_decimal then
            result.progress_formatted = tostring(math.floor(entry.progress_decimal * 100 + 0.5)) .. "%"
        end
    end

    return result
end

--- A stored X-Ray's JSON as this request may read it: without the plugin's own
--- parts, and without the lines that a book of the group on Never gave to its
--- entries, the others unnamed where the request names no book (B1027).
function ContextExtractor:_xrayForRequest(text)
    local XrayParser = require("koassistant.xray.xray_parser")
    return XrayParser.stripDormantJSON(text, function(data)
        local held = Gates.heldBack(XrayParser.allLineBooks(data), self.settings, self.settings.provider, self.ui)
        return XrayParser.withoutBooks(data, held, Gates.unnamedBook(self.settings._book_info_level))
    end)
end

--- Get cached document analysis (full document deep analysis).
-- @return table { text, used_book_text }
function ContextExtractor:getAnalyzeCache()
    local result = { text = "", used_book_text = nil }

    local doc_path = self:getDocumentPath()
    if not doc_path then return result end

    local ActionCache = require("koassistant.artifacts.action_cache")
    local entry = ActionCache.getAnalyzeCache(doc_path)

    if entry then
        result.text = entry.result or ""
        result.used_book_text = entry.used_book_text
    end

    return result
end

--- Get cached document summary (full document summary).
-- @return table { text, used_book_text }
function ContextExtractor:getSummaryCache()
    local result = { text = "", used_book_text = nil }

    local doc_path = self:getDocumentPath()
    if not doc_path then return result end

    local ActionCache = require("koassistant.artifacts.action_cache")
    local entry = ActionCache.getSummaryCache(doc_path)

    if entry then
        result.text = entry.result or ""
        result.used_book_text = entry.used_book_text
    end

    return result
end

--- Get notebook content for the current document.
-- Falls back to sidecar when no open book but document_path is set.
-- @return table with notebook content { content = string }
function ContextExtractor:getNotebookContent()
    local result = { content = "" }

    local doc_path = self:getDocumentPath()
    if not doc_path then return result end

    local Notebook = require("koassistant.chat.notebook")
    local content = Notebook.readForRequest(doc_path)
    if content and content ~= "" then
        result.content = content
    end

    return result
end

-- =============================================================================
-- Unified Extraction for Actions
-- =============================================================================

-- Data extraction respects privacy settings (enable_*_sharing).
-- Trusted providers bypass privacy settings entirely.
-- When a data type is disabled, returns empty string (section placeholders handle gracefully).
-- Book text extraction also requires the use_book_text flag (because it's slow/expensive).
-- @param action table with optional use_book_text flag
-- @return table with all available data
--- The label a section-scoped request's text carries in the prompt, where a whole
-- document reads "Full document:" (B391): the section's name and pages when the scope
-- has them (section X-Rays, section runs of an action, chapter quizzes), plain words for
-- a page range without a name (a highlight action's section scope), and the book up to
-- the reader's page for the range that starts at the book's start and ends at the
-- reader's place (scope.to_place: a highlight action's read-so-far scope, and the
-- default of a passage's run that names no source, B935).
-- `places` = the text says itself which page or chapter it is on (_marksFor, "answer"): KOReader's count of
-- the section's pages would be a second one beside it.
-- MessageBuilder reads it as data.full_document_label.
function ContextExtractor.sectionTextLabel(scope, places)
    local label = type(scope) == "table" and scope.label
    if type(label) ~= "string" or label == "" then
        if type(scope) == "table" and scope.to_place then
            return "Text from the beginning up to the reader's current page:"
        end
        return "Text of the selected pages:"
    end
    if not places and type(scope.page_summary) == "string" and scope.page_summary ~= "" then
        return string.format('Text of section "%s" (%s):', label, scope.page_summary)
    end
    return string.format('Text of section "%s":', label)
end

function ContextExtractor:extractForAction(action)
    action = action or {}
    local data = {}

    -- Every "may this kind go out" below is the gates module's answer for this
    -- request (its settings, its provider, the book's own values: a book's deny
    -- beats trust, its allow satisfies the global gate only); the per-action
    -- flags still apply on top (the double gate).
    local gate = self:gateContext()

    -- Reading progress - check basic stats privacy setting (default: enabled)
    if Gates.allows("position", gate) then
        local progress = self:getReadingProgress()
        data.reading_progress = progress.formatted
        data.progress_decimal = tostring(progress.decimal)
        data.progress_page = progress.current_page
    else
        data.reading_progress = ""
        data.progress_decimal = ""
    end

    -- Highlights - check both global setting AND per-action flag (default: disabled)
    -- Double-gate: user must enable sharing globally AND action must request it
    -- Annotations implies highlights: enable_annotations_sharing grants highlight access too
    local highlights_allowed = Gates.allows("highlights", gate)
    -- A request that keeps to the reader's place (spoiler protection; the
    -- dispatch decides, BookSettings.notesStopAtPlace) leaves out what was
    -- marked on later pages: the place is the last page on screen, or for a
    -- book that is not open what KOReader stored at its close
    local to_place
    if self.settings._notes_stop_at_place then
        local page
        if self:isAvailable() then
            page = ContextExtractor.lastPageOnScreen(self.ui)
        else
            page = ContextExtractor.readSidecarPlacePage(self:getDocumentPath())
        end
        if page then
            to_place = { up_to_page = page, document = self:isAvailable() and self.ui.document or nil }
        end
    end
    local kept, left_out = 0, 0
    local function took(result)
        kept = math.max(kept, result.count or 0)
        left_out = math.max(left_out, result.left_out or 0)
        return result.formatted or ""
    end
    if highlights_allowed and action.use_highlights then
        data.highlights = took(self:getHighlights(to_place))
    else
        data.highlights = ""
    end

    -- Annotations: full annotations preferred, degrade to highlights-only when either gate
    -- blocks annotations. Two fallback paths:
    --   1. Per-action gate: use_annotations OFF but use_highlights ON → degrade to highlights
    --   2. Global gate: enable_annotations_sharing OFF but enable_highlights_sharing ON → degrade
    -- Tracks degradation state for adaptive labels in {annotations_section}.
    local annotations_allowed = Gates.allows("annotations", gate)
    if action.use_annotations and annotations_allowed then
        -- Both gates pass: full annotations (highlighted text + user notes)
        data.annotations = took(self:getAnnotations(to_place))
        data._annotations_degraded = false
    elseif highlights_allowed and (action.use_highlights or action.use_annotations) then
        -- Annotations blocked at either gate, but highlights available: degrade
        data.annotations = took(self:getHighlights(to_place))
        data._annotations_degraded = true
    else
        data.annotations = ""
    end
    -- What the place rule did, for the dispatch (its notice, its question
    -- when nothing is left to send): only when something was left out
    if left_out > 0 then
        data._notes_left_out = left_out
        data._notes_kept = kept
    end

    -- Reading stats (chapter info) - check basic stats privacy setting (default: enabled)
    if Gates.allows("position", gate) then
        local stats = self:getReadingStats()
        data.chapter_title = stats.chapter_title
        data.chapters_read = stats.chapters_read
        -- The statistics database is opened only for a prompt that carries the
        -- placeholder, either form (the update prompt included: it replaces the
        -- prompt on an incremental run), and nothing is sent when it holds no
        -- record of the book (B466)
        data.time_since_last_read = ""
        for _idx, template in ipairs({ action.prompt, action.update_prompt }) do
            if type(template) == "string" and template:find("{time_since_last_read", 1, true) then
                data.time_since_last_read = self:getTimeSinceLastRead() or ""
                break
            end
        end
        data.page_number = stats.page_number
    else
        data.chapter_title = ""
        data.chapters_read = ""
        data.time_since_last_read = ""
        data.page_number = ""
    end

    -- Page text extraction: not book text (a single page) but the text around
    -- what you tap, the eighth kind (ruled 2026-10-14): only where it may go
    -- (the funnel asked on Ask). Triggered by {page_text} / {page_text_section}
    local prompt = action.prompt or ""
    if prompt:find("{page_text", 1, true) then
        if Gates.allows("nearby_text", gate) then
            local page_result = self:getVisiblePageText()
            data.page_text = page_result.text
        else
            data.page_text = ""
        end
    end

    -- Text extraction: flag is permission gate, placeholders trigger extraction
    -- Flag "use_book_text" renamed to "Allow text extraction" in UI
    -- Also gated by enable_book_text_extraction setting (checked in extraction methods)
    if action.use_book_text then
        local options = { marks = require("koassistant.prompts.actions").textPlaces(action) }
        if action.max_book_text_chars then
            options.max_chars = action.max_book_text_chars
        end

        -- {book_text} / {book_text_section} → extract to current position.
        -- Ladder rung 1 (create from nothing, xray_ecosystem_plan.md §6 slice 1):
        -- bound the extraction at the rung boundary instead of the reader's
        -- position — the rung must only ever see text up to its own progress mark.
        -- A goal-1.0 rung (one-shot "complete in background", 2026-08-15) is
        -- bounded too: falling through to getBookText() extracted only to the
        -- READER'S position while the request claimed 100% — a reader at 20%
        -- got a 20% artifact stamped complete.
        if prompt:find("{book_text", 1, true) then
            local ladder_to = tonumber(self.settings._ladder_target_ratio)
            local book_text_result
            if ladder_to and ladder_to > 0 and ladder_to <= 1 then
                -- The target is a flow position, like the reader's percent;
                -- the range reads raw pages (B335: read raw, a book with its
                -- front matter hidden sent the first checkpoints no text)
                local doc = self:isAvailable() and self.ui.document
                local total = doc and doc.info and doc.info.number_of_pages
                local to_page = doc and ContextExtractor.rawPageAt(doc, ladder_to, true)
                book_text_result = self:getBookTextRange(0,
                    (to_page and total) and to_page / total or ladder_to, options)
            else
                book_text_result = self:getBookText(options)
            end
            data.book_text = book_text_result.text
            -- Pass truncation metadata for UI notifications
            if book_text_result.truncated then
                data.book_text_truncated = true
                data.book_text_coverage_start = book_text_result.coverage_start
                data.book_text_coverage_end = book_text_result.coverage_end
                data.book_text_cut_by = book_text_result.cut_by
            end
            -- Extraction ATTEMPTED (consent given, document present) yet
            -- produced nothing — a scanned/image-only file. The pre-send
            -- chain turns this into an honest ask instead of silently paying
            -- for an answer that never saw the book.
            if not book_text_result.disabled and self:isAvailable()
                    and (book_text_result.char_count or 0) == 0 then
                data.book_text_extraction_empty = true
                -- At the START of a book that is expected (nothing read yet),
                -- not evidence of a scanned file — the pre-send ask words the
                -- two cases differently.
                if self:textFollows() then
                    data.extraction_empty_at_start = true
                end
            end
        end

        -- {full_document} / {full_document_section} / {document_context_section} → extract entire document (or section scope)
        -- {document_context_section} resolves to full_document when source_mode is "full_text"
        if prompt:find("{full_document", 1, true) or prompt:find("{document_context_section}", 1, true) then
            local full_doc_result
            if action._section_scope then
                -- Section scope: extract only the scoped page range
                local scope = action._section_scope
                full_doc_result = self:getPageRangeText(scope.start_page, scope.end_page, {
                    max_chars = options.max_chars, marks = options.marks,
                    starts_at = scope.starts_at, ends_at = scope.ends_at,
                    place = self.settings._notes_stop_at_place
                        and ContextExtractor.lastPageOnScreen(self.ui) or nil,
                })
                -- Labelled as the part it is, not "Full document:" (B391)
                data.full_document_label = ContextExtractor.sectionTextLabel(scope, options.marks == "answer")
            else
                full_doc_result = self:getFullDocumentText(options)
            end
            data.full_document = full_doc_result.text
            local document = self.ui and self.ui.document
            data.full_document_reach = document
                and ContextExtractor.reachOf(document, full_doc_result, action._section_scope) or nil
            -- Pass truncation metadata for UI notifications
            if full_doc_result.truncated then
                data.full_document_truncated = true
                data.full_document_coverage_start = full_doc_result.coverage_start
                data.full_document_coverage_end = full_doc_result.coverage_end
                data.full_document_cut_by = full_doc_result.cut_by
            end
            -- Same scanned/image-only guard as the book_text block above
            if not full_doc_result.disabled and self:isAvailable()
                    and (full_doc_result.char_count or 0) == 0 then
                data.full_document_extraction_empty = true
                -- The text up to the reader's place at the book's start:
                -- nothing read yet, as in that block (a run with no source
                -- pick that keeps to the place, Dialogs.defaultSource)
                if action._section_scope and action._section_scope.to_place
                        and self:textFollows() then
                    data.extraction_empty_at_start = true
                end
            end
        end
    end

    -- Document cache extraction: dynamic permission based on what each cache actually contains
    -- If cache was built without text extraction (used_book_text=false), no text extraction permission needed
    -- If cache was built with text extraction (used_book_text=true or nil/legacy), require text extraction permission
    -- Trusted providers bypass the text extraction setting (consistent with book text extraction)
    -- (isBookTextExtractionEnabled already folds in trusted providers AND the
    -- per-book override — no extra trust check here, it would let trust
    -- bypass a per-book deny)
    local text_extraction_allowed = self:isBookTextExtractionEnabled()

    -- An artifact built from stored material inherits its stamps (B395
    -- slice 5): what a cache read carries into the request is recorded on the
    -- new entry and on the chat
    local function inherit(kinds)
        data._inherited_stamps = data._inherited_stamps or {}
        for kind, used in pairs(kinds) do
            if used then data._inherited_stamps[kind] = true end
        end
    end

    -- {xray_cache} / {xray_cache_section} → cached X-Ray
    if action.use_xray_cache then
        local xray = self:getXrayCache()
        local xray_kinds = Gates.stampedKinds(xray)
        -- Dynamic text extraction gate: only require if cache used text (nil/legacy = requires)
        local requires_text = xray_kinds.book_text
        local text_ok = not requires_text or text_extraction_allowed
        -- Dynamic highlight gate: only require if cache used highlights
        -- Legacy compat: old caches have used_annotations but no used_highlights field
        local requires_highlights = xray_kinds.highlights
        local highlights_ok = not requires_highlights
            or (highlights_allowed and action.use_highlights)
        -- Dynamic annotation gate: only for NEW caches that explicitly tracked annotations
        -- (old caches used used_annotations to mean highlights, handled above)
        local requires_annotations = xray_kinds.annotations
        local annotations_ok = not requires_annotations
            or (annotations_allowed and action.use_annotations)
        if text_ok and highlights_ok and annotations_ok then
            -- The dormant carry ledger never rides a prompt (item 49), nor
            -- does what a book on Never gave to an entry (B1027)
            data.xray_cache = self:_xrayForRequest(xray.text)
            if data.xray_cache ~= "" then inherit(xray_kinds) end
            data.xray_cache_progress = xray.progress_formatted
        end
    end

    -- {analyze_cache} / {analyze_cache_section} → cached document analysis
    if action.use_analyze_cache then
        local analyze = self:getAnalyzeCache()
        local requires_text = Gates.stampedKinds(analyze).book_text
        if not requires_text or text_extraction_allowed then
            data.analyze_cache = analyze.text
            if data.analyze_cache and data.analyze_cache ~= "" then inherit(Gates.stampedKinds(analyze)) end
        end
    end

    -- {summary_cache} / {summary_cache_section} → cached document summary
    -- When executing a section action with source=summary, find matching section summary
    -- by position (not name) with fallback: exact match > containing match > main summary
    if action.use_summary_cache then
        local summary
        if action._section_scope and self.ui and self.ui.document then
            local ActionCache = require("koassistant.artifacts.action_cache")
            local file = self.ui.document.file
            local scope = action._section_scope
            local match = ActionCache.findBestSectionForScope(
                file, self.ui.document, ActionCache.SECTION_PREFIXES.summary,
                scope, { contents = ContextExtractor.contents(self.ui) })
            if match then
                summary = { text = match.data.result or "", used_book_text = match.data.used_book_text }
            end
        end
        if not summary then
            summary = self:getSummaryCache()
        end
        local requires_text = Gates.stampedKinds(summary).book_text
        if not requires_text or text_extraction_allowed then
            data.summary_cache = summary.text
            if data.summary_cache and data.summary_cache ~= "" then inherit(Gates.stampedKinds(summary)) end
        end
    end

    -- Notebook content extraction: double-gated like other sensitive data
    -- Requires both use_notebook flag AND enable_notebook_sharing global setting
    -- Trusted providers bypass the global setting; per-book override wins over both
    local notebook_allowed = Gates.allows("notebook", gate)
    if action.use_notebook and notebook_allowed then
        local notebook = self:getNotebookContent()
        data.notebook_content = notebook.content
    elseif action.use_notebook and not notebook_allowed then
        -- Explicitly set empty when gated off (for section placeholder to disappear)
        data.notebook_content = ""
    end

    -- Library data extraction: triple-gated
    -- Requires: (1) use_library action flag, (2) enable_library_scanning global setting,
    --           (3) library_scan_folders configured (non-empty)
    -- Trusted providers bypass gate 2 only (NOT gate 3 — folders must always be explicit)
    -- Session scan folders (_session_scan_folders, the library dialog's pick for
    -- a run started there) replace the permanent folders; an empty pick is no
    -- list, never all the permanent folders (2026-10-20). The gate still applies.
    local session_scan = self.settings._session_scan_folders
    local session_pick = type(session_scan) == "table"
    local has_session_scan = session_pick and #session_scan > 0
    local library_setting_allowed = Gates.allows("book_list", gate)
    local library_folders = self.settings.library_scan_folders
    local library_folders_configured = (has_session_scan or (not session_pick and library_folders and #library_folders > 0)) and true or false
    -- Global toggle is absolute gate; the folders in effect must not be empty
    local library_allowed = library_setting_allowed and library_folders_configured
    if action.use_library and library_allowed then
        local LibraryScanner = require("koassistant.books.library_scanner")
        -- Use session scan folders if available (already computed as effective set)
        local scan_result
        if has_session_scan then
            local scan_settings = { library_scan_folders = session_scan }
            scan_result = LibraryScanner.scan(scan_settings, self.document_path)
        else
            scan_result = LibraryScanner.scan(self.settings, self.document_path)
        end
        -- Stats enrichment: engagement labels + group placeholders
        -- Gated: enable_advanced_stats (opt-in) + use_advanced_stats per-action (double-gated)
        local stats_gated = action.use_advanced_stats and Gates.allows("habits", gate)
        local format_options = {}
        if stats_gated and scan_result and scan_result.books and #scan_result.books > 0 then
            local stats_ok, StatsReader = pcall(require, "koassistant.books.stats_reader")
            if stats_ok and StatsReader then
                local enriched = StatsReader.enrichBooks(scan_result.books)
                if enriched then
                    for _idx, book in ipairs(scan_result.books) do
                        book.engagement_label = StatsReader.getEngagementLabel(book)
                    end
                    data.stats_groups = StatsReader.buildAllGroups(scan_result.books)
                    format_options.include_engagement = true
                end
            end
        end
        data.library_content = LibraryScanner.format(scan_result, format_options)
    elseif action.use_library and not library_allowed then
        -- Explicitly set empty when gated off (for section placeholder to disappear)
        data.library_content = ""
    end

    -- Track unavailable data: when action requested data but it wasn't provided
    -- This helps users understand when AI relied on training data vs actual book content
    -- Two cases: not allowed (the gates said no, with the true cause) OR data
    -- empty (no highlights, etc.). Shown above the answer, in the reader's
    -- language (B395).
    local unavailable = {}
    local function withheld(kind, what)
        local state, layer = Gates.resolve(kind, gate)
        local why
        if state == "never" and layer == "once" then
            -- left out for this run at the question (Continue without)
            why = _("not allowed for this request")
        elseif state == "never" then
            if layer == "book" then
                why = _("set to Never for this book")
            elseif layer == "trusted" then
                why = _("set to Never for trusted providers")
            else
                why = _("set to Never")
            end
        else
            why = _("not allowed for this request")
        end
        return T(_("%1 (%2)"), what, why)
    end

    -- Book text: check if requested but not available
    if action.use_book_text then
        local book_text_enabled = self:isBookTextExtractionEnabled()
        if not book_text_enabled then
            -- Permission denied
            table.insert(unavailable, withheld("book_text", _("book text")))
        elseif (not data.book_text or data.book_text == "") and
               (not data.full_document or data.full_document == "") then
            -- Permission granted but no text extracted (could be PDF without text layer, etc.)
            -- Only flag if action likely expected text (has placeholder in prompt)
            if prompt:find("{book_text", 1, true) or prompt:find("{full_document", 1, true) then
                table.insert(unavailable, _("book text (none extracted)"))
            end
        end
    end

    -- Highlights: check if requested but not available (the place rule's
    -- case says so: the reader has highlights, all of them on later pages)
    local all_later = left_out > 0 and kept == 0
    if action.use_highlights then
        if not highlights_allowed then
            table.insert(unavailable, withheld("highlights", _("highlights")))
        elseif not data.highlights or data.highlights == "" then
            table.insert(unavailable, all_later and _("highlights (all on later pages)") or _("highlights (none found)"))
        end
    end

    -- Annotations: check if requested but degraded or unavailable. An action
    -- that asks for highlights alone (Recap) goes without no notes: every
    -- recap said it did (B984).
    if action.use_annotations or prompt:find("{annotations", 1, true) then
        if data._annotations_degraded then
            -- Using highlights instead of full annotations (either gate blocked)
            if data.annotations and data.annotations ~= "" then
                table.insert(unavailable, _("annotations (using highlights only)"))
            else
                table.insert(unavailable, all_later and _("highlights (all on later pages)") or _("highlights (none found)"))
            end
        elseif action.use_annotations then
            -- Full annotations were requested
            if not highlights_allowed and not annotations_allowed then
                table.insert(unavailable, withheld("annotations", _("annotations")))
            elseif not data.annotations or data.annotations == "" then
                table.insert(unavailable, all_later and _("annotations (all on later pages)") or _("annotations (none found)"))
            end
        end
    end

    -- Notebook: check if requested but not available
    if action.use_notebook then
        if not notebook_allowed then
            -- Permission denied
            table.insert(unavailable, withheld("notebook", _("notebook")))
        elseif not data.notebook_content or data.notebook_content == "" then
            -- Permission granted but notebook is empty
            table.insert(unavailable, _("notebook (empty)"))
        end
    end

    -- Library: check if requested but not available
    if action.use_library then
        if not library_setting_allowed then
            table.insert(unavailable, withheld("book_list", _("library scan")))
        elseif not library_folders_configured then
            table.insert(unavailable, _("library scan (no folder picked)"))
        elseif not data.library_content or data.library_content == "" then
            table.insert(unavailable, _("library scan (no books found)"))
        end
    end

    -- The current page ({page_text}): the text around what you tap
    if prompt:find("{page_text", 1, true) and not Gates.allows("nearby_text", gate) then
        table.insert(unavailable, withheld("nearby_text", _("current page")))
    end

    -- Summary cache: check if requested but not available
    if action.use_summary_cache then
        if not data.summary_cache or data.summary_cache == "" then
            table.insert(unavailable, _("summary (not generated yet)"))
        end
    end

    -- Store unavailable data list for display in chat. The same words once:
    -- an action that reads highlights met "none found" for them in the
    -- highlights block and again in the notes block, and the notice named
    -- them twice
    if #unavailable > 0 then
        local said, once = {}, {}
        for _idx, what in ipairs(unavailable) do
            if not said[what] then
                said[what] = true
                once[#once + 1] = what
            end
        end
        data._unavailable_data = once
    end

    return data
end

return ContextExtractor
