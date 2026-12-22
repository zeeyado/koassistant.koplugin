--[[
Pages with nothing on them, in KOReader's own engine (B878).

A blank page between two parts of a book, and the last page of most MOBI files, hold no text.
The engine has no position for such a page: its start is an empty pointer, so is the reader's
own position while they are on it, a range that begins or ends there reads as nothing, the
page of an empty pointer is page 1, and the text between the screen's corners is the last word
of the page before. The unit suite's stand-in document answers the same way
(tests/lib/paged_text_doc.lua); this scenario holds it to the engine, and then reads such a
book with everything of the plugin that asks "where is the reader" or "what stands before".

The book is made here: a blank page, two chapters, two blank pages, two chapters, a blank page.

Checked:
- the engine's answers above, and that every other page is the page of its own start;
- from every page: the page and the share read, the text up to it, the same by a share of the
  book, the whole book, a notebook entry's page, how far the book search reads, what is on the
  screen; and the reader stays on their page through all of it;
- every range of pages that touches a blank page;
- the X-Ray's name index and its marks on the page before a blank one;
- a section that ends before a blank page keeps a position for its end;
- the text up to a few places in the continuous view.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.features({ xray_marking = true, xray_marking_density = "all", xray_marking_families = "all" })

local ContextExtractor = require("koassistant.request.context_extractor")
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayIndex = require("koassistant.xray.xray_index")
local Notebook = require("koassistant.chat.notebook")
local BookTools = require("koassistant.tools.book_tools")
local UIManager = S.UIManager

-- ── The book ────────────────────────────────────────────────────────────────
local PEOPLE = { "Ilse Marrow", "Tam Reddick", "Mira Tolland" }
local function chapter(n, last)
    local parts = { "<h2>Chapter " .. n .. "</h2>" }
    for i = 1, 12 do
        parts[#parts + 1] = "<p>" .. PEOPLE[(n + i) % #PEOPLE + 1] .. " put the toll ledger on the table and looked at "
            .. "the lamp for a long moment. The road below the ferry had flooded again, and nobody in the house wanted "
            .. "to say so first. This is line " .. i .. " of chapter " .. n .. ".</p>"
    end
    parts[#parts + 1] = last
    return table.concat(parts, "\n")
end
local BLANK = "<div><span> </span></div>"
local file = S.makeEpub(S.BOOKS .. "/Blank Pages", "blank_pages", "The Ferry Ledger", {
    BLANK,
    chapter(1), chapter(2, "<p>At the ferry only Hesper Dunn was left to count the lanterns.</p>"),
    BLANK, BLANK,
    chapter(3), chapter(4, "<p>So it ended, and only Quillon Varr walked down to the water.</p>"),
    BLANK,
})

local ui = S.open(file)
local doc = ui.document
local total = doc.info.number_of_pages

-- ── What the engine answers ─────────────────────────────────────────────────
local blank, starts_hold = {}, true
for page = 1, total do
    local xp = doc:getPageXPointer(page)
    if xp == "" then
        blank[#blank + 1] = page
        blank[page .. ""] = true
    elseif doc:getPageFromXPointer(xp) ~= page then
        starts_hold = false
    end
end
S.note(total .. " pages, without a start: " .. table.concat(blank, ", "))
if not S.check(#blank == 4 and blank[1] == 1 and blank[3] == blank[2] + 1 and blank[4] == total,
        "the engine gives the four blank pages no start") then S.finish() end
S.check(doc:getPageFromXPointer("") == 1, "and reads an empty position as page 1")
S.check(starts_hold, "every other page is the page of its own start")
S.check(#doc:getTextFromXPointers(doc:getPageXPointer(2), doc:getPageXPointer(2)) == 1,
    "a range from a place to itself is answered with one letter")

local function squeeze(text) return (tostring(text or ""):gsub("%s+", "")) end
local text_of = ContextExtractor.pageTexts(doc)
local pages, upto = {}, { [0] = "" }
for page = 1, total do
    pages[page] = squeeze(text_of(page))
    upto[page] = upto[page - 1] .. pages[page]
end
local whole = upto[total]
S.check(whole:find("^Chapter1") and whole:find("downtothewater%.$") and #whole > 5000,
    "read page by page, the book has its first and its last words (" .. #whole .. " letters)")

local function go(page)
    ui.rolling:onGotoPage(page)
    S.settle()
    UIManager:forceRePaint()
end
local function extractor() return ContextExtractor:new(ui, { enable_book_text_extraction = true }) end
-- nothing stands before the book's first text: the engine's one letter then, as in every book
local function reads(text, want) return squeeze(text) == want or (want == "" and #squeeze(text) <= 1) end

-- ── From every page ─────────────────────────────────────────────────────────
-- what: the pages at which it was not as it should be
local wrong = {}
local function expect(what, page, ok)
    wrong[what] = wrong[what] or {}
    if not ok then wrong[what][#wrong[what] + 1] = page end
end
for page = 1, total do
    go(page)
    local ex = extractor()
    -- whole words where the page's end cuts one, and nothing at all on a blank page
    local screen = squeeze(ex:getVisiblePageText().text)
    expect("the text on the screen", page, screen:find(pages[page], 1, true)
        and #screen - #pages[page] <= (blank[page .. ""] and 0 or 12))
    local progress = ex:getReadingProgress()
    expect("the reader's page and the share read", page, progress.current_page == page
        and progress.percent == math.floor(page / total * 100 + 0.5))
    expect("the page highlights are kept up to", page, ContextExtractor.lastPageOnScreen(ui) == page)
    expect("the text up to the reader", page, reads(ex:getBookText({}).text, upto[page - 1]))
    expect("the same by a share of the book", page,
        reads(ex:getBookTextRange(0, page / total, {}).text, page == total and whole or upto[page - 1]))
    expect("the whole book", page, squeeze(ex:getFullDocumentText({}).text) == whole)
    expect("a notebook entry's page", page, Notebook.getPageInfo(ui).page == page)
    expect("how far the book search reads", page, BookTools:new(ui, {}):getCurrentPage() == page)
    expect("the reader stays on the page", page, ui:getCurrentPage() == page and doc:getCurrentPage() == page)
end
local whats = {}
for what in pairs(wrong) do whats[#whats + 1] = what end
table.sort(whats)
for _i, what in ipairs(whats) do
    S.check(#wrong[what] == 0, "from every page: " .. what
        .. (#wrong[what] > 0 and (" (not from page " .. table.concat(wrong[what], ", ") .. ")") or ""))
end

-- ── Ranges of pages ─────────────────────────────────────────────────────────
do
    local ex, bad, n = extractor(), {}, 0
    for from = 1, total do
        for to = from, total do
            if blank[from .. ""] or blank[to .. ""] or blank[(to + 1) .. ""] or from == 1 then
                n = n + 1
                if squeeze(ex:getPageRangeText(from, to, {}).text) ~= table.concat(pages, "", from, to) then
                    bad[#bad + 1] = from .. "-" .. to
                end
            end
        end
    end
    S.check(#bad == 0, "the " .. n .. " ranges of pages that touch a blank page"
        .. (#bad > 0 and (": not " .. table.concat(bad, ", ", 1, math.min(#bad, 12))) or ""))
end

-- ── The X-Ray's names ───────────────────────────────────────────────────────
do
    local names = { "hesper dunn", "quillon varr", "ilse marrow" }
    local index = { stamp = "s23", forms = XrayIndex.scan(doc, names, 1, total) }
    local mid, last = blank[2] - 1, total - 1
    S.check(table.concat(XrayIndex.decode(index, "hesper dunn").pages, ",") == tostring(mid)
        and table.concat(XrayIndex.decode(index, "quillon varr").pages, ",") == tostring(last),
        "the name index has the name on page " .. mid .. ", before a blank page, and the one on page " .. last
        .. ", the last with text")
    S.check(#XrayIndex.decode(index, "ilse marrow").pages > 3, "and a name of many pages")

    local function person(name)
        return string.format('{"name": "%s", "role": "Ferry hand", "description": "%s works at the ferry."}', name, name)
    end
    ActionCache.setXrayCache(file, '{"type": "fiction", "characters": [' .. person("Hesper Dunn") .. ", "
        .. person("Quillon Varr") .. ", " .. person("Ilse Marrow") .. '], "locations": [], "themes": [], "lexicon": [],'
        .. ' "timeline": [], "current_state": {"summary": "The ledger is closed."}}', 1.0,
        { model = "none", used_book_text = true, progress_page = total })
    for _i, at in ipairs({ { mid, "Hesper Dunn" }, { last, "Quillon Varr" } }) do
        go(at[1])
        local found = {}
        for _j, mark in ipairs(S.marks()) do found[#found + 1] = tostring(mark.words) end
        local shown = table.concat(found, " | ")
        S.check(shown:find(at[2], 1, true), "page " .. at[1] .. ": " .. at[2] .. " is underlined (" .. shown .. ")")
        S.shot("page_" .. at[1])
    end
end

-- ── A section's end ─────────────────────────────────────────────────────────
do
    -- the chapter before the two blank pages, its end asked for at the first of them
    local scope = S.plugin:_buildSectionScope({ start_page = blank[1], end_page = blank[2] - 1 }, "Two", "Two", "x:")
    S.check(scope.start_xpointer and scope.start_xpointer ~= "" and doc:getPageFromXPointer(scope.start_xpointer) == blank[1] + 1,
        "a section that begins on a blank page has a start: the next page's")
    S.check(scope.end_xpointer and scope.end_xpointer ~= "" and doc:getPageFromXPointer(scope.end_xpointer) == blank[3] + 1,
        "and one that ends before a blank page an end: the next text's")
end

-- ── The continuous view ─────────────────────────────────────────────────────
go(blank[2])
ui:handleEvent(require("ui/event"):new("SetViewMode", "scroll"))
S.settle()
UIManager:forceRePaint()
do
    local bad = {}
    for _i, page in ipairs({ 2, blank[2] - 1, blank[2], blank[3], blank[3] + 1, total - 1, total }) do
        go(page)
        local here = extractor():getReadingProgress().current_page
        local read = squeeze(extractor():getBookText({}).text)
        -- a page with nothing on it takes no room in this view, whose top line may still be the
        -- page before's: the text ends on the page the plugin takes the reader to be on, and
        -- nothing but blank pages lies between that one and the page asked for
        local near = here and here <= page and #table.concat(pages, "", here + 1, page - 1) == 0
        if not (near and whole:sub(1, #read) == read and #read >= #upto[here - 1] and #read <= #upto[here]) then
            bad[#bad + 1] = page .. " (page " .. tostring(here) .. ", " .. #read .. " letters)"
        end
    end
    S.check(#bad == 0, "in the continuous view the text up to the reader is read too"
        .. (#bad > 0 and (": not at " .. table.concat(bad, ", ")) or ""))
end

S.close()
S.finish()
