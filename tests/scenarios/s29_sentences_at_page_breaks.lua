--[[
Sentences that a page break cuts in two, in KOReader's own engine (B992).

The AI's search of the book goes by pages, and a page of a reflowable book ends anywhere: inside
a sentence on most pages, inside a word on some. A hit or a reading that ended there said
something else than the book ("... the casket clutched in a frozen hand" was only what somebody
pictured). The unit suite's stand-in is cut the same way (tests/unit/test_book_tools.lua); this
scenario holds the joining to the engine, where the text of a page that ends at a word has a
space there and the text of one that ends inside a word has none.

The book is made here: every sentence has its own number, so that each hit can be held against
the sentence it came from.

Checked:
- pages that end inside a sentence, and pages that end inside a word, are among those searched;
- every hit is one sentence of the book, whole, on every page;
- every reading of one page is the book's own text, from the start of a sentence to the end of one;
- from a page in the middle, up to the reader's place: nothing past the page, in a hit or a reading;
- what leads up to a passage: the book's own text, to the end of the reader's page.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local BookTools = require("koassistant.tools.book_tools")
local ContextExtractor = require("koassistant.request.context_extractor")
local UIManager = S.UIManager

-- ── The book ────────────────────────────────────────────────────────────────
local TAILS = {
    "Ilse Marrow acknowledged the correspondence about the ferry",
    "nobody at the tollhouse remembered an uninterrupted crossing, notwithstanding the advertisements in the window",
    "the lamp went out",
    "Tam Reddick counted the lanterns twice, because the superintendent had misunderstood the arrangement and written it down incorrectly",
    "the river rose, and the congregation walked home along the embankment without conversation",
}
local ENDS = { ".", "!", "?" }
local sentences, chapters = {}, {}
for c = 1, 4 do
    local parts = { "<h2>Chapter " .. c .. "</h2>" }
    for _p = 1, 12 do
        local paragraph = {}
        for _s = 1, 5 do
            local n = #sentences + 1
            sentences[n] = string.format("On evening %d %s%s", n, TAILS[n % #TAILS + 1], ENDS[n % #ENDS + 1])
            paragraph[#paragraph + 1] = sentences[n]
        end
        parts[#parts + 1] = "<p>" .. table.concat(paragraph, " ") .. "</p>"
    end
    chapters[c] = table.concat(parts, "\n")
end
local ui = S.open(S.makeEpub(S.BOOKS .. "/Numbered Evenings", "numbered_evenings", "Numbered Evenings", chapters))
local doc = ui.document
local total = doc.info.number_of_pages

local function squeeze(text) return (tostring(text or ""):gsub("\194\160", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end
local text_of = ContextExtractor.pageTexts(doc)
local pages = {}
for page = 1, total do pages[page] = text_of(page) end
local book = squeeze(ContextExtractor.rangeText(doc, 1, total, total))
local starts, ends = {}, {}  -- by the byte a sentence starts and ends at
for _i, sentence in ipairs(sentences) do
    local a, b = book:find(sentence, 1, true)
    if not a then S.check(false, "the book holds its sentence: " .. sentence); S.finish() end
    starts[a], ends[b] = true, true
end

local function go(page)
    ui.rolling:onGotoPage(page)
    S.settle()
    UIManager:forceRePaint()
end
local function tools(scope)
    return BookTools:new(ui, { enable_book_text_extraction = true, reading_scope = scope })
end

-- ── The pages ───────────────────────────────────────────────────────────────
go(total)
local whole = tools("full")
local in_sentence, in_word, clock = 0, 0, os.clock()
for page = 1, total - 1 do
    local sentence = whole:cutSentence(page)
    if sentence then
        in_sentence = in_sentence + 1
        if pages[page]:find("%a$") and pages[page + 1]:find("^%a") then in_word = in_word + 1 end
    end
end
S.note(string.format("%d pages, %d end inside a sentence, %d of them inside a word; %.1f ms a page; a page holds about %s characters",
    total, in_sentence, in_word, 1000 * (os.clock() - clock) / total, tostring(whole:pageChars())))
S.check(in_sentence >= 5, "pages of this book end inside a sentence (" .. in_sentence .. ")")
S.check(in_word >= 1, "and inside a word (" .. in_word .. ")")

-- ── The hits ────────────────────────────────────────────────────────────────
do
    local is_sentence, wrong, seen = {}, {}, 0
    for _i, sentence in ipairs(sentences) do is_sentence[sentence] = true end
    for _i, query in ipairs({ "correspondence", "notwithstanding", "lamp went out", "superintendent", "conversation" }) do
        for _j, hit in ipairs(whole:searchBook({ query = query, max_hits = 40 }).queries[1].results) do
            seen = seen + 1
            if not is_sentence[hit.snippet] then wrong[#wrong + 1] = "p" .. hit.page .. " " .. hit.snippet end
        end
    end
    S.check(seen > 100 and #wrong == 0, "each of " .. seen .. " hits is a sentence of the book, whole"
        .. (#wrong > 0 and (" (not " .. #wrong .. ": " .. wrong[1] .. ")") or ""))
end

-- ── The readings ────────────────────────────────────────────────────────────
do
    local wrong = {}
    for page = 1, total do
        local text = whole:readAround({ page = page, before_pages = 0, after_pages = 0 }).text
        local at = book:find(text, 1, true)
        local first = at and book:sub(at):match("^Chapter %d+ ()") or 1  -- (a heading before the first sentence)
        if not at or not starts[at + first - 1] or not ends[at + #text - 1] then
            wrong[#wrong + 1] = "p" .. page .. " " .. text:sub(1, 40) .. " ... " .. text:sub(-40)
        end
    end
    S.check(#wrong == 0, "a reading of any page is the book's text, from the start of a sentence to the end of one"
        .. (#wrong > 0 and (" (not " .. #wrong .. ": " .. wrong[1] .. ")") or ""))
end

-- ── Up to the reader's place ────────────────────────────────────────────────
do
    local mid
    for page = math.floor(total / 2), total - 1 do
        if whole:cutSentence(page) then mid = page; break end
    end
    go(mid)
    local upto = tools("current")
    local function readTo(page) return squeeze(ContextExtractor.rangeText(doc, 1, page, total)) end
    local read = readTo(mid)
    local reading = upto:readAround({ page = mid, before_pages = 0, after_pages = 0 }).text
    S.check(read:sub(-#reading) == reading, "page " .. mid .. ", up to the reader: the reading ends where the page does (..."
        .. reading:sub(-30) .. ")")
    local past = {}
    for _i, hit in ipairs(upto:searchBook({ query = "evening", max_hits = 40 }).queries[1].results) do
        if not read:find(hit.snippet, 1, true) then past[#past + 1] = hit.snippet end
    end
    S.check(#past == 0, "and no hit holds a word past it" .. (past[1] and (" (" .. past[1] .. ")") or ""))

    -- a passage of this page: its second whole sentence
    local from, n, passage = #readTo(mid - 1) + 2, 0, nil
    for _i, sentence in ipairs(sentences) do
        local at = read:find(sentence, from, true)
        if at then n = n + 1 end
        if n == 2 then passage = sentence; break end
    end
    local run_up = upto:readUpTo(passage, 1500)
    local text = run_up and run_up.text:gsub("^%.%.%.", "") or ""
    S.check(#text > 1500 and read:sub(-#text) == text and text:find(passage, 1, true),
        "what leads up to a passage is the book's own text, to the end of the reader's page (" .. #text .. " letters)")
end

S.finish()
