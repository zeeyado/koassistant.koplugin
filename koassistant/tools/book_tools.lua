local ContextExtractor = require("koassistant.request.context_extractor")
local FixedPage = require("koassistant.request.fixed_page")
local PageMarks = require("koassistant.request.page_marks")
local ScopeResolver = require("koassistant.request.scope_resolver")
local logger = require("koassistant.core.logger")

local BookTools = {}
BookTools.__index = BookTools

local MAX_READ_PAGES = 5
local MAX_READ_CHARS = 8000
local MAX_READ_TARGETS = 4
local MAX_RUN_UP_PAGES = 12        -- readUpTo: pages read back from a passage at the most
local PASSAGE_HEAD_BYTES = 60      -- readUpTo: a passage is found by how it begins
local MAX_SNIPPET_CHARS = 1200
-- A hit is shown as its whole sentence, or, when that is longer than this, with so many
-- words on each side of the match: a piece of a sentence says something else (at five words a
-- vow to pay somebody back read as money owed, B992).
local MAX_SEARCH_EXCERPT_CHARS = 280
local SEARCH_CONTEXT_WORDS = 12
local DEFAULT_TOC_SNIPPET_CHARS = 0
local MAX_TOC_SNIPPET_CHARS = 800
local MAX_TOC_ENTRIES = 120
local MAX_SENTENCE_CHUNK = 700
-- search_text result caps (tools audit 2026-09-10, tool_based_context_plan.md section 9):
-- a hit is ~70 tokens as JSON and every round re-sends earlier results, so the JSON the
-- model sees is capped here, not only in the phase-2 bundle. Exact totals always ride along.
local DEFAULT_MAX_HITS = 12
local MAX_HITS_CEILING = 40
local MAX_HITS_PER_PAGE = 2      -- phrase hits tie on score, so a plain top-N is "the first N pages"
local MAX_PAGE_SUMMARY = 40
local LITERAL_CONTEXT_BYTES = 120
local MAX_TOC_PATH_DEPTH = 16
local PARTIAL_MIN_TOKENS = 3      -- partial coverage needs a query of at least this many words
local PARTIAL_COVERAGE = 0.6      -- ... and this share of them in the sentence (3 -> 2, 5 -> 3)
-- A query that no sentence answers as it is typed is read more loosely (looserHits, B1073)
local LOOSE_SPAN = 3              -- neighbouring sentences that may share its words
local LOOSE_SHARE = 0.6           -- ... and this share of their rarity, of three or more
local LOOSE_MAX_HITS = 6          -- weaker finds: half the usual list
local LOOSE_WALKS = 6             -- native walks it may add per call
local FORM_LETTERS = 4            -- two forms of a word begin alike over so many letters
local FORM_SHARE = 0.55           -- ... and over more than this share of the longer one
local ALONE_MAX_PAGES = 5         -- one word is shown by itself where no more pages have it
local OUTLINE_MAX_ENTRIES = 40    -- contents outline sent with the tool scope on round one
-- Candidate pages for a long readable range come from KOReader's own document search
-- (crengine findAllText, the C++ walk behind the reader's Search dialog): one walk per
-- query word, no text copied into Lua, then the rungs score only those pages. Short ranges
-- and page-based documents (PDF/DjVu: their findAllText extracts every page per walk)
-- keep the page-by-page scan. Plan 9.9.
local SCAN_PAGES = 400            -- readable range up to this many pages: scan, no walks
local NATIVE_MAX_HITS = 5000      -- KOReader's own findall cap; a word that hits it is "everywhere"
local NATIVE_MAX_WALKS = 6        -- new walks per search_text call, longest words first
-- crengine search flags (koassistant_xray_marks explains the set). A plain word needs no
-- fold: the legacy walk (0x0000) is 3.5x faster than the default folds (0x00FF); on a
-- 6,759-page book it missed one page per word, a capitalized heading split across text
-- nodes (0x0001 finds it at 2.5x the cost). A phrase keeps the folds (spaces, hyphens,
-- apostrophes, text-node boundaries). So does a word that a book prints otherwise than it is
-- typed, vowel marks included (0x0100): one with an apostrophe or a hyphen, an Arabic one.
-- What a walk finds is only where to look; the rungs compare it as normalizeText has it.
local NATIVE_WORD_FLAGS = 0x0000
local NATIVE_PHRASE_FLAGS = 0x00FF
local NATIVE_TYPESET_FLAGS = 0x01FF
local TYPESET_WORD = "['%-\216-\219]"
-- Content words vs very common words, decided per book from page counts (no word list, so
-- any language): a query word on at least half the readable pages (floor: 20 pages, so a
-- short book excludes nothing) is not required by the tokens and partial rungs and never
-- counts toward "most of the query words". Partial hits rank by the rarity of the words
-- they hold (log page-frequency weights), not by page order.
local COMMON_MIN_PAGES = 20
local COMMON_SHARE = 0.5
local PARTIAL_MAX_BONUS = 20

-- Notes are the sentences the model actually reads. Every cap, clamp or exclusion a result
-- applies is stated here in prose: a boolean flag gets skipped, a sentence does not. The
-- runner prints them at the top of each bundle section too, so phase 2 inherits them.
local function addNote(result, text)
    result.notes = result.notes or {}
    table.insert(result.notes, text)
end

-- What the names of places in a result are for (citeAs, and the marks in what read_around returns): goes
-- along once in a run, with the first result that has any (tellPlaces), as `how_to_cite`. The rule for the
-- answer is the one that a text sent whole has before it (PageMarks.ABOUT, ChapterMarks.ABOUT). The tools
-- go on in KOReader's own count of pages: their instruction and their descriptions were measured with it
-- (B992, B1073).
local ANSWER_RULE = " after a sentence or more that you quote word for word, and wherever the reader asks "
    .. "where something stands, and nowhere else. Leave the brackets out of quotations."
local HOW_TO_CITE = {
    pages = "cite_as names the page of the document that something stands on, and in a text each page begins "
        .. "with its number in square brackets, such as [p. 12]. The other page numbers here are the tools' "
        .. "own count, for the tools alone. In your answer give the page as (p. 12)" .. ANSWER_RULE,
    chapters = "cite_as names the chapter that something stands in, and so does a name in square brackets in "
        .. "a text, such as [Chapter 3, continued]. The page numbers here are those of this screen, for the "
        .. "tools alone: they change with the size of the type. In your answer name the chapter as "
        .. "(Chapter 3)" .. ANSWER_RULE,
}

-- Routine notes describe a cap the model already worked with (hits shown of a total, a
-- cut passage, a partial match): they belong in the tool result, not in the reader's
-- answer. Every other note names a part of the book the lookup could not reach (the
-- spoiler ceiling, hidden sections, a moved target, occurrences past the search cap, a
-- spent budget); the runner's "[Lookup limits]" block relays only those. Patterns are
-- anchored on the fixed wording below; test_book_tools guards the pairing.
local ROUTINE_NOTE_PATTERNS = {
    "^Showing %d+ of %d+ hits",
    "^page_summary lists the first",
    " of the shown hits contain only some of the query words",
    "^No sentence holds this query as typed",
    "^These words stand nowhere together",
    "^This query has no word tokens",
    " very common word%(s%) of the query",
    " were not searched for on their own",
    "^The passage was cut to",
    "^Read %d+ of %d+ requested targets",
    " could not be resolved %(unknown hit_id",
    "^This text has no table of contents",
    "^No entries match the given",
    "^The contents has %d+ matching entries, more than",
    "^Showing entries 1%-%d+ of %d+ matching entries",
    "^Page %d+ of the document is page %d+ in these tools' count",
}

function BookTools.isRoutineNote(text)
    for _idx, pattern in ipairs(ROUTINE_NOTE_PATTERNS) do
        if tostring(text):find(pattern) then return true end
    end
    return false
end

local function clamp(value, min_value, max_value)
    value = tonumber(value) or min_value
    if value < min_value then return min_value end
    if value > max_value then return max_value end
    return value
end

-- A field that a call leaves empty is one it does not use: some models send every field a tool
-- has (an empty text or list, a zero; JSON's null decodes to a function).
local function given(value)
    if value == "" or value == 0 or type(value) == "function" then return nil end
    if type(value) == "table" and next(value) == nil then return nil end
    return value
end

local function trim(text)
    if type(text) ~= "string" then return "" end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Whitespace to single spaces; the no-break space counts as whitespace so tokens split
-- on it like on a plain space (EPUBs use it inside names and numbers).
local function squeeze(text)
    return trim((text or ""):gsub("\194\160", " "):gsub("%s+", " "))
end

local function excerpt(text, max_chars)
    text = squeeze(text)
    max_chars = max_chars or MAX_SNIPPET_CHARS
    if #text <= max_chars then return text end
    return trim(ScopeResolver.utf8Head(text, max_chars - 3)) .. "..."
end

-- Text as it is compared, the query's, its words' and the book's alike: as THE matcher has it
-- (case, a typeset apostrophe or hyphen as the typed one, no invisible characters, Arabic
-- without its vowel marks). Plain ASCII needs none of it but the case.
local function normalizeText(text, case_sensitive)
    text = squeeze(text)
    if not text:find("[\128-\255]") then return case_sensitive and text or text:lower() end
    -- (loaded by the first search, not with the dialogs)
    local XrayParser = require("koassistant.xray.xray_parser")
    return case_sensitive and XrayParser.matchNormalizeKeepCase(text) or XrayParser.matchNormalize(text)
end
-- (for the scenario that feeds it invalid bytes)
BookTools._normalize = normalizeText

-- The words of a normalized text in their order, whatever marks stand between them, a space on
-- each side of each: what a quotation is found by that runs over a sentence's end.
local function wordRow(text)
    return " " .. trim((text:gsub("\226\128.", " "):gsub("\194[\171\187]", " "):gsub("[^%w\128-\255]+", " "))) .. " "
end

-- Punctuation stripped from token edges: ASCII (%p) plus common non-ASCII marks. Interior
-- punctuation stays (don't, self-knowledge, 1,000), so a token is what a reader would
-- call a word in any space-separated script (Arabic, Cyrillic, Greek, accented Latin get
-- the same rungs as English). CJK text has no spaces, so a clause stays one token and
-- matches by substring; character bigrams are the later step.
local EDGE_PUNCT = {
    "\226\128\156", "\226\128\157", "\226\128\152", "\226\128\153",   -- “ ” ‘ ’
    "\194\171", "\194\187", "\226\128\185", "\226\128\186",           -- « » ‹ ›
    "\226\128\158", "\226\128\154", "\226\128\148", "\226\128\147",   -- „ ‚ — –
    "\226\128\166", "\194\191", "\194\161", "\194\183", "\226\128\162", -- … ¿ ¡ · •
    "\227\128\129", "\227\128\130", "\239\188\140", "\239\188\155",   -- 、 。 ， ；
    "\239\188\154", "\239\188\159", "\239\188\129", "\239\188\136", "\239\188\137", -- ： ？ ！ （ ）
    "\227\128\140", "\227\128\141", "\227\128\142", "\227\128\143",   -- 「 」 『 』
    "\227\128\144", "\227\128\145", "\227\128\138", "\227\128\139",   -- 【 】 《 》
    "\216\140", "\216\155", "\216\159", "\219\148", "\224\165\164",   -- ، ؛ ؟ ۔ ।
}

local EDGE_PUNCT_SET = {}
for _idx, mark in ipairs(EDGE_PUNCT) do EDGE_PUNCT_SET[mark] = true end

local function isWordByte(b)
    return b and ((b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122))
end

-- Strip edge punctuation. Fast path: a chunk that starts and ends with an ASCII letter or
-- digit is already a token (most English chunks); the tokenizer runs over every sentence
-- of a book, so this is the hot loop.
local function stripEdges(token)
    if isWordByte(token:byte(1)) and isWordByte(token:byte(-1)) then return token end
    token = token:match("^%p*(.-)%p*$") or ""
    if token:find("[\128-\255]") then
        local changed = true
        while changed and token ~= "" do
            changed = false
            -- Non-ASCII marks are 2 or 3 bytes: four lookups instead of a scan of the list.
            for n = 2, 3 do
                if #token >= n and EDGE_PUNCT_SET[token:sub(1, n)] then
                    token = token:sub(n + 1)
                    changed = true
                end
                if #token >= n and EDGE_PUNCT_SET[token:sub(-n)] then
                    token = token:sub(1, -n - 1)
                    changed = true
                end
            end
            if changed then
                token = token:match("^%p*(.-)%p*$") or ""
            end
        end
    end
    return token
end

-- The words of a normalized query, each once
local function tokenize(text)
    local tokens = {}
    local seen = {}
    for chunk in text:gmatch("%S+") do
        local token = stripEdges(chunk)
        if token ~= "" and not seen[token] then
            seen[token] = true
            table.insert(tokens, token)
        end
    end
    return tokens
end

local function cleanWord(word, case_sensitive)
    return stripEdges(normalizeText(tostring(word or ""), case_sensitive))
end

local function splitWords(text)
    local words = {}
    for word in tostring(text or ""):gmatch("%S+") do
        table.insert(words, word)
    end
    return words
end

-- Sentence terminators outside ASCII: CJK full stop / exclamation / question marks, the
-- Arabic question mark and the Devanagari danda. Each is tagged with \1 so the ASCII
-- splitter below sees one class; the tag is dropped when the sentence is squeezed.
local SENTENCE_ENDS = {
    "\227\128\130", "\239\188\129", "\239\188\159",   -- 。 ！ ？
    "\216\159", "\224\165\164",                       -- ؟ ।
}

-- Whether the sentence goes on past the mark at byte `at`: past a full stop that ends none
-- (ScopeResolver.stopEnds, "Mr."), of several in a row past the last.
local function goesOn(text, at)
    if text:byte(at) ~= 46 then return false end
    local _s, last = text:find("^[%. ]*%.", at + 1)
    return not ScopeResolver.stopEnds(text, last or at)
end

local function splitSentences(text)
    text = (text or ""):gsub("[\r\n]+", ".\n")   -- (a line's end is a sentence's)
    if text:find("[\128-\255]") then
        for _idx, mark in ipairs(SENTENCE_ENDS) do
            text = text:gsub(mark, mark .. "\1")
        end
    end
    local sentences = {}
    local function add(sentence)
        local current = squeeze((sentence:gsub("\1", "")))
        while #current > MAX_SENTENCE_CHUNK do
            local cut = current:sub(1, MAX_SENTENCE_CHUNK):match("^(.+)%s+%S*$")
                or ScopeResolver.utf8Head(current, MAX_SENTENCE_CHUNK)
            table.insert(sentences, trim(cut))
            current = trim(current:sub(#cut + 1))
        end
        if current ~= "" then
            table.insert(sentences, current)
        end
    end
    local pos, from, to = 1, nil, nil
    while true do
        local s, e = text:find("[^%.%!%?\1]+[%.%!%?\1]?", pos)
        if from and (not s or not goesOn(text, to) or e - from >= MAX_SENTENCE_CHUNK) then
            add(text:sub(from, to))
            from = nil
        end
        if not s then break end
        from, to, pos = from or s, e, e + 1
    end
    return sentences
end

local function isAsciiWordByte(b)
    return b ~= nil and ((b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122))
end

-- First occurrence of needle in haystack that is not glued to an ASCII letter or digit on
-- either side ("anima" inside "animals" does not count). A non-ASCII neighbour counts as a
-- boundary: Arabic clitics and CJK text run words together. nil when every occurrence is
-- inside a longer word.
local function findBounded(haystack, needle)
    local from = 1
    while true do
        local s, e = haystack:find(needle, from, true)
        if not s then return nil end
        if not isAsciiWordByte(haystack:byte(s - 1)) and not isAsciiWordByte(haystack:byte(e + 1)) then
            return s
        end
        from = s + 1
    end
end

-- A query word as it is looked for in another form: the longest of its parts between
-- apostrophes (without a possessive, an elided article), and how every form of it begins.
-- Any language with endings: no list of them, no rule of one.
local function wordForm(token)
    local word = ""
    for piece in token:gmatch("[^']+") do
        if #piece > #word then word = piece end
    end
    local letters = select(2, word:gsub("[^\128-\191]", ""))
    local shared = math.max(FORM_LETTERS, math.floor(letters * FORM_SHARE) + 1)
    return { word = word, head = word:match("^" .. ("[^\128-\191][\128-\191]*"):rep(shared)) or word }
end

-- Whether a word of `text` is a form of that word (a non-ASCII neighbour counts as a word's
-- edge, as in findBounded)
local function holdsForm(text, form)
    local word = form.word
    local from = 1
    while true do
        local s, e = text:find(form.head, from, true)
        if not s then return false end
        if not isAsciiWordByte(text:byte(s - 1)) then
            local to = select(2, text:find("^[%w\128-\255]*", e + 1))
            local alike = #form.head
            while alike < #word and text:byte(s + alike) == word:byte(alike + 1) do alike = alike + 1 end
            if alike > FORM_SHARE * math.max(#word, to - s + 1) then return true end
        end
        from = s + 1
    end
end
BookTools._isFormOf = function(text, token) return holdsForm(text, wordForm(token)) end   -- for the unit test

local function allTokensPresent(tokens, haystack)
    for _, token in ipairs(tokens) do
        if not haystack:find(token, 1, true) then
            return false
        end
    end
    return true
end

-- Count the query tokens present in a sentence as substrings of the normalized text.
-- Stops as soon as the remaining tokens can no longer reach `need`. Returns the count
-- and the tokens not found.
local function countTokenMatches(tokens, haystack, need)
    local matched, missing, held = 0, {}, {}
    for i, query_token in ipairs(tokens) do
        if haystack:find(query_token, 1, true) then
            matched = matched + 1
            table.insert(held, query_token)
        else
            table.insert(missing, query_token)
        end
        if matched + (#tokens - i) < need then break end
    end
    return matched, missing, held
end

-- Partial coverage: a sentence holding most of a longer query's words still counts,
-- below every all-words rung. "family mother kinship" then finds a sentence with two
-- of the three instead of nothing.
local function partialNeed(token_count)
    return math.ceil(token_count * PARTIAL_COVERAGE)
end

local function isCommonWord(pages_with, ceiling)
    return pages_with >= COMMON_MIN_PAGES and pages_with >= ceiling * COMMON_SHARE
end

-- Query word statistics for one query over the readable range: which words are content
-- words, which are very common, and a rarity weight per word. A query of only common
-- words keeps them all (nothing to prefer). `pages_with` = token -> pages holding it; a
-- nil count is a word nothing was measured for (walk budget spent): a content word with
-- the mean weight of the measured ones, listed in `unknown`.
local function wordStats(query_tokens, pages_with, ceiling)
    local stats = { content = {}, common = {}, unknown = {}, weight = {}, pages_with = pages_with }
    local known_sum, known_count = 0, 0
    for _idx, token in ipairs(query_tokens) do
        local n = pages_with[token]
        if n == nil then
            table.insert(stats.content, token)
            table.insert(stats.unknown, token)
        else
            local weight = math.log((ceiling + 1) / (n + 1))
            stats.weight[token] = weight
            if isCommonWord(n, ceiling) then
                table.insert(stats.common, token)
            else
                table.insert(stats.content, token)
                known_sum, known_count = known_sum + weight, known_count + 1
            end
        end
    end
    local mean = known_count > 0 and known_sum / known_count or 1
    for _idx, token in ipairs(stats.unknown) do stats.weight[token] = mean end
    if #stats.content == 0 then
        stats.content, stats.common = stats.common, {}
    end
    return stats
end

-- Share of the query's rarity held by the matched words, 0..1.
local function rarityShare(stats, matched_tokens)
    local total, held = 0, 0
    for _idx, token in ipairs(stats.content) do total = total + stats.weight[token] end
    if total <= 0 then return 1 end
    for _idx, token in ipairs(matched_tokens) do held = held + (stats.weight[token] or 0) end
    return held / total
end

local function safeCall(fn)
    local ok, result = pcall(fn)
    if ok then return result end
    return nil
end

local function wordMatches(word, query_tokens, case_sensitive, forms)
    local cleaned = cleanWord(word, case_sensitive)
    if cleaned == "" then return false end
    for _, form in ipairs(forms or {}) do
        if holdsForm(cleaned, form) then return true end
    end
    for _, token in ipairs(query_tokens or {}) do
        if cleaned == token then
            return true
        end
    end
    return false
end

-- `forms` = the query's words by their forms (wordForm), for a hit found by them
local function concordanceExcerpt(sentence, query_tokens, case_sensitive, forms)
    if #sentence <= MAX_SEARCH_EXCERPT_CHARS then return sentence end
    local words = splitWords(sentence)
    if #words == 0 then return "" end

    local match_index = nil
    for i, word in ipairs(words) do
        if wordMatches(word, query_tokens, case_sensitive, forms) then
            match_index = i
            break
        end
    end
    match_index = match_index or 1

    local start_index = math.max(1, match_index - SEARCH_CONTEXT_WORDS)
    local end_index = math.min(#words, match_index + SEARCH_CONTEXT_WORDS)
    local excerpt_text = table.concat(words, " ", start_index, end_index)
    if start_index > 1 then
        excerpt_text = "..." .. excerpt_text
    end
    if end_index < #words then
        excerpt_text = excerpt_text .. "..."
    end
    return excerpt(excerpt_text, MAX_SEARCH_EXCERPT_CHARS)
end

-- Excerpt around a literal (token-less) match: a byte window either side of the match,
-- trimmed to character boundaries. Used when the query has no word tokens (CJK text).
local function literalExcerpt(sentence, position, match_len)
    local from = math.max(1, position - LITERAL_CONTEXT_BYTES)
    local to = math.min(#sentence, position + match_len - 1 + LITERAL_CONTEXT_BYTES)
    local text = sentence:sub(from, to)
    if from > 1 then text = ScopeResolver.utf8TrimHead(text) end
    if to < #sentence then text = ScopeResolver.utf8TrimTail(text) end
    if from > 1 then text = "..." .. text end
    if to < #sentence then text = text .. "..." end
    return text
end

-- Pick the hits the model sees: best score first, at most MAX_HITS_PER_PAGE per page so a
-- common name does not fill the list with one page's occurrences; skipped hits fill the
-- remainder when there are not enough pages.
local function selectHits(scored, max_hits)
    local selected, per_page, skipped = {}, {}, {}
    for _idx, hit in ipairs(scored) do
        if #selected >= max_hits then break end
        local n = per_page[hit.page] or 0
        if n < MAX_HITS_PER_PAGE then
            per_page[hit.page] = n + 1
            table.insert(selected, hit)
        else
            table.insert(skipped, hit)
        end
    end
    for _idx, hit in ipairs(skipped) do
        if #selected >= max_hits then break end
        table.insert(selected, hit)
    end
    table.sort(selected, function(a, b)
        if a.score == b.score then return a.page < b.page end
        return a.score > b.score
    end)
    return selected
end

function BookTools:new(ui, settings)
    local instance = setmetatable({}, self)
    instance.ui = ui
    instance.settings = settings or {}
    -- "current" = clamp all reads/searches to the current reading position (spoiler-safe);
    -- "full" = the whole document is readable (research/non-fiction/finished books);
    -- "part" = the part the reader picked for this run and nothing else (B148): the pages
    -- settings.read_floor to settings.read_ceiling, a section, a range of sections, or from
    -- a section to the reader's place. settings.read_starts_at and settings.read_ends_at = the
    -- headings it stands between (ScopeResolver.section), settings.read_place = the reader's
    -- page for a run that keeps to it (extract, partEnd).
    -- settings.place_withheld: the reader does not share their place (Reading position on
    -- Never). What can be read still ends there; no page of ours says where that is.
    -- settings.text_places: what the text says of its own place in this run (Actions.textPlaces).
    -- "answer": results say too where something stands, as the answer is to say it (citeAs).
    instance.reading_scope = instance.settings.reading_scope or "current"
    instance.extractor = ContextExtractor:new(ui, instance.settings)
    instance.sentence_cache = {}   -- page -> sentences (split once, reused by every query)
    instance.norm_cache = {}       -- "ci"/"cs" -> page -> sentence index -> normalized text
    instance.word_memo = {}        -- "ci:"/"cs:" .. word -> { pages, capped } from native walks
    instance.walks_this_call = 0
    instance.loose_walks = 0
    -- Test and probe dials (nil = the module constants).
    instance.scan_pages = tonumber(instance.settings.scan_pages) or SCAN_PAGES
    instance.native_max_hits = tonumber(instance.settings.native_max_hits) or NATIVE_MAX_HITS
    instance.native_max_walks = tonumber(instance.settings.native_max_walks) or NATIVE_MAX_WALKS
    instance.last_hits = {}
    return instance
end

function BookTools:getTotalPages()
    local document = self.ui and self.ui.document
    return document and document.info and document.info.number_of_pages or 0
end

function BookTools:getCurrentPage()
    local document = self.ui and self.ui.document
    if not document then return nil end

    local page = tonumber(safeCall(function() return ContextExtractor.currentPage(self.ui) end))

    local total_pages = self:getTotalPages()
    if total_pages <= 0 then return page end
    if not page or page < 1 then return 1 end
    if page > total_pages then return total_pages end
    return page
end

function BookTools:isAvailable()
    return self.ui and self.ui.document and self:getTotalPages() > 0
end

--- Highest page the tools may read/search. Equals the current page under "current" scope
-- (spoiler-safe — the model cannot reach later pages), the last page under "full" scope, or
-- the end of the part the reader picked ("part").
function BookTools:getReadCeiling()
    if self.reading_scope == "full" then
        local total = self:getTotalPages()
        if total > 0 then return total end
    end
    -- settings.read_ceiling: a text that ends elsewhere than the reader's page
    -- (an X-Ray checkpoint's target, B337b; the part the reader picked)
    local fixed = tonumber(self.settings.read_ceiling)
    if fixed and fixed >= 1 then
        return self:partEnd(math.min(math.floor(fixed), math.max(1, self:getTotalPages())))
    end
    return self:getCurrentPage() or self:getTotalPages()
end

--- The page a picked part ends on. Its pages are whole ones, and the next heading can stand in
--- the middle of the page after them: the lines above it there are the part's last ones (not
--- while that page is still ahead of a reader the run keeps to).
--- @param last number the last of its whole pages
function BookTools:partEnd(last)
    local upto = self.settings.read_ends_at
    if self.reading_scope ~= "part" or not upto or upto.page ~= last + 1 then return last end
    if not self.part_end then
        local function read(ends_at)
            return #squeeze(self.extractor:getPageRangeText(last, last,
                { max_chars = 40000, ends_at = ends_at, place = self.settings.read_place }).text)
        end
        local ok, more = pcall(function() return read(upto) > read(nil) end)
        self.part_end = ok and more and upto.page or last
    end
    return self.part_end
end

--- First page the tools may read/search: the book's, or the start of the part the reader
--- picked for this run. Everything that reads pages asks for both ends: a section's search
--- never shows the end of the section before it.
function BookTools:getReadFloor()
    if self.reading_scope ~= "part" then return 1 end
    local floor = math.floor(tonumber(self.settings.read_floor) or 1)
    return clamp(floor, 1, math.max(1, self:getReadCeiling() or 1))
end

--- Whether what can be read ends at the reader's place and they do not share it
--- (settings.place_withheld): no result names the page it ends on.
function BookTools:hidesEnd()
    return self.settings.place_withheld == true and self.reading_scope == "current"
end

--- Note for every result while the readable range hides part of the book.
function BookTools:readableRangeNote()
    local total = self:getTotalPages()
    local ceiling = self:getReadCeiling()
    if self.reading_scope == "part" then
        local floor = self:getReadFloor()
        if floor <= 1 and ceiling >= total then return nil end
        return string.format("This call covers pages %d-%d of %d only, the part the reader chose for this "
            .. "task: a missing hit is not evidence that the rest of the text lacks it.",
            floor, ceiling, total)
    end
    if self.reading_scope ~= "full" and ceiling < total then
        if self:hidesEnd() then
            return "This call covers the text up to the place the reader has reached. The later pages are "
                .. "out of reach while spoiler protection is on: a missing hit is not evidence that the text "
                .. "lacks it, so say so instead of answering from memory."
        end
        return string.format("This call covers pages 1-%d of %d only (the reader's current position). "
            .. "The %d later pages are out of reach while spoiler protection is on: a missing hit is not "
            .. "evidence that the text lacks it, so say so instead of answering from memory.",
            ceiling, total, total - ceiling)
    end
end

--- Note when the reader has hidden sections (KOReader hidden flows): honored, never silent.
function BookTools:hiddenFlowsNote(what)
    local document = self.ui and self.ui.document
    if document and document.hasHiddenFlows and document:hasHiddenFlows() then
        local visible = ContextExtractor.getFlowFingerprint(document)
        local total = self:getTotalPages()
        if self.reading_scope == "part" and visible then
            -- Of the pages of this part: what is hidden elsewhere says nothing here
            local floor, ceiling = self:getReadFloor(), self:getReadCeiling()
            total, visible = ceiling - floor + 1, 0
            for page = floor, ceiling do
                if (safeCall(function() return document:getPageFlow(page) end) or 0) == 0 then
                    visible = visible + 1
                end
            end
        end
        if visible and total > visible then
            return string.format("%d of %d pages are in sections the reader has hidden (KOReader hidden "
                .. "flows) and were not %s.", total - visible, total, what)
        end
    end
end

function BookTools:getSentences(page)
    local cached = self.sentence_cache[page]
    if cached then return cached end
    local sentences = splitSentences(self:getPageText(page))
    self.sentence_cache[page] = sentences
    return sentences
end

--- Pages of what may be read: THE one way to the extractor. A part the reader picked begins at
--- its own heading and ends before the next one, wherever on a page the two stand: what its
--- neighbours have on those pages is neither searched nor read (B1071).
--- @param marks string|nil what it says of its own place (ContextExtractor:_marksFor) in a run whose
---   answer names places; a run that is only to know its chapters has those, any other nothing. Never
---   for a text that is searched or measured
function BookTools:extract(first, last, max_chars, marks)
    local part = self.reading_scope == "part" and self.settings or {}
    marks = marks and (self.settings.text_places == "answer" and marks or self.settings.text_places) or nil
    return self.extractor:getPageRangeText(first, last, {
        max_chars = max_chars,
        starts_at = part.read_starts_at,
        -- (the page before the last one would read on to a heading that stands there)
        ends_at = last >= (self:getReadCeiling() or 0) and part.read_ends_at or nil,
        place = part.read_place,
        marks = marks,
        page_names = marks and self:placeNames().names or nil,
    })
end

--- What the pages of a page-based document are called by the numbers printed on them: all that may be
--- read in one go (where two of them had one number, all go by KOReader's count), which a search has
--- read. For a run of them, that run alone where no search has.
--- @param first number|nil raw page
--- @param last number|nil
--- @return table { [raw page] = "132" or false }
function BookTools:pageNames(first, last)
    local document, floor, ceiling = self.ui.document, self:getReadFloor(), self:getReadCeiling() or 0
    return FixedPage.names(document, floor, ceiling, first ~= nil)
        or FixedPage.names(document, math.max(first, floor), math.min(last, ceiling))
end

--- How an answer names places in this document (ContextExtractor:namedPlaces), and what of it is known for
--- this call: { kind, list, on = { [raw page] = its places }, names = pageNames }, no kind for a run
--- without such names.
function BookTools:placeNames()
    if not self.place_names then
        local known = { on = {} }
        if self.settings.text_places == "answer" then known.kind, known.list = self.extractor:namedPlaces() end
        self.place_names = known
    end
    return self.place_names
end

-- How many letters a text has: line breaks, spaces and the splitter's own stops do not count
local function letterCount(text)
    return select(2, squeeze(text):gsub("[%w\128-\255]", ""))
end

--- How an answer says where a sentence stands: by the page it begins on ("p. 132"), in a reflowable
--- document without page numbers that stay by its chapter. For what a search found: of a page-based
--- document it wants the numbers of all pages, which a search has read.
--- @param page number raw page
--- @param index number which of the page's sentences
--- @return string|nil
function BookTools:citeAs(page, index)
    local known = self:placeNames()
    if not known.kind then return nil end
    if not known.list then
        known.names = known.names or self:pageNames()
        return known.names[page] and "p. " .. known.names[page] or nil
    end
    local places = known.on[page]
    if not places then
        places = self.extractor:placesOn(page, known.list,
            { starts_at = self.reading_scope == "part" and self.settings.read_starts_at or nil })
        for _idx, place in ipairs(places) do place.letters = letterCount(place.before) end
        known.on[page] = places
    end
    local before = letterCount(table.concat(self:getSentences(page), " ", 1, index - 1))
    local name
    for _idx, place in ipairs(places) do
        if place.letters <= before then name = place.name end
    end
    return name
end

--- What a run of pages is called in the reader's own lines: by the document's page numbers where it has any
--- that stay, else by KOReader's count.
--- @return string first
--- @return string last
function BookTools:spanOf(first, last)
    local known, from, to = self:placeNames(), nil, nil
    if known.kind == "pages" and known.list then
        local begin = self.extractor:placesOn(first, known.list)
        local stop = self.extractor:placesOn(last, known.list)
        from = begin[1] and begin[1].name:sub(4)
        to = stop[1] and stop[#stop].name:sub(4)
    elseif known.kind == "pages" then
        local names = self:pageNames(first, last)
        for page = first, last do
            from, to = from or names[page], names[page] or to
        end
    end
    return from or tostring(first), to or tostring(last)
end

--- The page, by the tools' count, of a page number that can be none of theirs and is one of the document's
--- own: a model that reads "[p. 7764]" asks for page 7764.
--- @param number number
--- @return number|nil
function BookTools:pageCalled(number)
    local floor, ceiling = self:getReadFloor(), self:getReadCeiling()
    if not ceiling or number >= floor and number <= ceiling or number % 1 ~= 0 then return nil end
    local known = self:placeNames()
    if known.kind ~= "pages" then return nil end
    local name = string.format("%d", number)
    for _idx, it in ipairs(known.list or {}) do
        if it.name == "p. " .. name then return it.page >= floor and it.page <= ceiling and it.page or nil end
    end
    if known.list then return nil end
    -- (as far from the last page as its number is from that one's)
    local document = self.ui.document
    local last = tonumber(FixedPage.names(document, ceiling, ceiling)[ceiling] or nil)
    local page = last and ceiling - (last - number)
    if page and page >= floor and page <= ceiling and FixedPage.names(document, page, page)[page] == name then
        return page
    end
end

--- Says what the names of places in a result are for, once in a run. (In the app: the child process of a
--- search forgets that it has said it.)
function BookTools:tellPlaces(result)
    if not self.places_told and result.ok and ((result.total_hits or 0) > 0 or result.text or result.results) then
        result.how_to_cite = HOW_TO_CITE[self:placeNames().kind]
        self.places_told = true
    end
    return result
end

--- The text of a run of neighbouring pages as the book has it: read in one piece, since a
--- page may end inside a word.
function BookTools:getPagesText(first, last)
    local ok, result = pcall(function()
        return self:extract(first, last, 20000 * (last - first + 1))
    end)
    return ok and result and result.text or ""
end

--- The sentence the end of a page cuts in two, whole. The search and its readings go by
--- pages, the book does not: half a sentence says something else than the sentence ("... a
--- casket clutched in a frozen hand" was only what somebody pictured, B992).
--- @return string|nil the whole sentence; nil when none goes on past the page, or past what
---   may be read
--- @return number|nil how much of it stands on `page` (bytes)
--- @return number|nil the bytes of the hyphen that stands there after it, where a PDF's page ends
---   inside a word: in the whole sentence that word is one
function BookTools:cutSentence(page)
    if page < self:getReadFloor() or page >= (self:getReadCeiling() or 0) then return nil end
    local here = self:getSentences(page)
    local last = here[#here]
    local whole = last and splitSentences(self:getPagesText(page, page + 1))[#here]
    if not whole then return nil end
    local on_page = #last
    if whole:sub(1, on_page) ~= last then
        last = last:match("^(.+)%-$") or last:match("^(.+)\226\128\144$") or last:match("^(.+)\194\173$")
        if not last or whole:sub(1, #last) ~= last then return nil end
    end
    -- (a mark and no word more is the end of a line or a paragraph: the splitter's full stop)
    if whole:find("[%w\128-\255]", #last + 1) then return whole, #last, on_page - #last end
end

-- The sentence as the rungs compare it (squeezed, case-folded), folded once per session:
-- the fold is the one non-trivial per-sentence cost.
function BookTools:getNormalizedSentence(page, index, sentence, case_sensitive)
    local key = case_sensitive and "cs" or "ci"
    local by_page = self.norm_cache[key]
    if not by_page then by_page = {}; self.norm_cache[key] = by_page end
    local per_page = by_page[page]
    if not per_page then per_page = {}; by_page[page] = per_page end
    local normalized = per_page[index]
    if not normalized then
        normalized = normalizeText(sentence, case_sensitive)
        per_page[index] = normalized
    end
    return normalized
end

--- KOReader's own document search is the candidate finder for a long readable range of a
-- crengine document (EPUB, FB2, MOBI...): the walk costs the whole DOM regardless of
-- position, so a short range scans instead. Page-based documents (PDF/DjVu) scan too:
-- their findAllText has another signature and extracts every page per walk.
-- @param span number how many pages may be read
function BookTools:useNativeSearch(span)
    if self.settings.native_search == false then return false end
    local document = self.ui and self.ui.document
    if not document or type(document.findAllText) ~= "function" then return false end
    if document.provider ~= "crengine" then return false end
    return span > self.scan_pages
end

--- One native walk: the visible-flow pages of the whole document holding `pattern`
-- (substring, KOReader's default folds), sorted. capped = the walk stopped at the hit
-- cap, so the pages are the first occurrences only. nil when the walk failed.
function BookTools:walkPattern(pattern, case_sensitive, flags)
    local document = self.ui.document
    local max_hits = self.native_max_hits
    local ok, hits = pcall(document.findAllText, document, pattern, not case_sensitive, 0,
        max_hits, false, flags or NATIVE_PHRASE_FLAGS)
    if not ok then
        logger.warn("BookTools: native search failed:", tostring(hits))
        return nil
    end
    hits = type(hits) == "table" and hits or {}
    local seen, pages = {}, {}
    for _idx, hit in ipairs(hits) do
        local page = hit.start
        if type(page) == "string" then
            page = safeCall(function() return document:getPageFromXPointer(page) end)
        end
        page = tonumber(page)
        if page and page >= 1 and not seen[page] then
            seen[page] = true
            -- Hidden flows are a Lua overlay the DOM walk knows nothing about; the scan
            -- yields no text for those pages, so they are no candidates either.
            local flow = 0
            if document.getPageFlow then
                flow = safeCall(function() return document:getPageFlow(page) end) or 0
            end
            if flow == 0 then table.insert(pages, page) end
        end
    end
    table.sort(pages)
    return { pages = pages, capped = #hits >= max_hits }
end

--- Memoized walk for one query word. The memo rides back from the search child
-- (searchBookAsync), so the next call walks only new words. Counts against the per-call
-- walk budget: nil, "budget" when it is spent, nil, "failed" when the walk failed.
function BookTools:wordPages(word, case_sensitive)
    local key = (case_sensitive and "cs:" or "ci:") .. word
    local entry = self.word_memo[key]
    if entry then return entry end
    if self.walks_this_call >= self.native_max_walks then return nil, "budget" end
    self.walks_this_call = self.walks_this_call + 1
    entry = self:walkPattern(word, case_sensitive,
        word:find(TYPESET_WORD) and NATIVE_TYPESET_FLAGS or NATIVE_WORD_FLAGS)
    if not entry then return nil, "failed" end
    self.word_memo[key] = entry
    return entry
end

local function pagesWithin(list, floor, ceiling)
    local pages = {}
    for _idx, page in ipairs(list) do
        if page >= floor and page <= ceiling then table.insert(pages, page) end
    end
    return pages
end

--- Candidate pages for one query from native walks: pages (sorted, floor to ceiling) holding
-- at least `need` of the query words, where a word that hit the cap or the walk budget
-- counts as present everywhere but never carries a page on its own. Returns the pages
-- and the notes to attach; nil plus an error sentence when nothing could be walked.
function BookTools:nativeCandidates(query, query_tokens, case_sensitive, floor, ceiling)
    local notes = {}
    local span = ceiling - floor + 1
    -- A walk that stopped at the hit cap knows the book's opening only: enough for a range
    -- that ends there; for a part that goes on further, its first pages are read instead.
    local function capped(entry)
        local covered = entry.pages[#entry.pages] or 0
        if covered >= ceiling then return pagesWithin(entry.pages, floor, ceiling) end
        if floor > 1 then
            local last = math.min(ceiling, floor + self.scan_pages - 1)
            local pages = {}
            for page = floor, last do pages[#pages + 1] = page end
            if last < ceiling then
                table.insert(notes, string.format("This is very common in the text, so only pages %d-%d were checked for it; narrow the query for the rest.", floor, last))
            end
            return pages
        end
        table.insert(notes, string.format("Only the first %d occurrences, from the start of the text, were checked; narrow the query for the rest.", self.native_max_hits))
        return pagesWithin(entry.pages, floor, ceiling)
    end
    -- Literal (token-less) query: one walk for the text itself.
    if #query_tokens == 0 then
        if self.walks_this_call >= self.native_max_walks then
            return nil, "The lookup budget for this call was spent on earlier queries; ask again with fewer queries."
        end
        self.walks_this_call = self.walks_this_call + 1
        local entry = self:walkPattern(query, case_sensitive)
        if not entry then return nil, "The search failed for this query." end
        if entry.capped then return capped(entry), notes end
        return pagesWithin(entry.pages, floor, ceiling), notes
    end

    -- Longest words first: the best rarity guess without a vocabulary, so the walk
    -- budget goes to the words that narrow the most.
    local order = {}
    for i, token in ipairs(query_tokens) do order[i] = token end
    table.sort(order, function(a, b)
        if #a == #b then return a < b end
        return #a > #b
    end)
    -- Page counts within the range decide content vs common (wordStats). A capped walk
    -- covers the book's opening only, so its count is estimated from the density there
    -- (distinct pages over pages covered: "the" 0.98, "man" 0.77, "unconscious" 0.45 on
    -- a 6,759-page book). An unwalked word (budget spent) has no count: unknown, still
    -- required by the rungs, never a candidate source.
    local pages_with = {}
    local entries = {}
    local walked_any = nil
    for _idx, token in ipairs(order) do
        local entry, why = self:wordPages(token, case_sensitive)
        if not entry then
            if why == "failed" then return nil, "The search failed for this query." end
        elseif entry.capped then
            local covered = entry.pages[#entry.pages] or 1
            pages_with[token] = math.floor(span * #entry.pages / covered)
            walked_any = walked_any or entry
        else
            local n = 0
            for _p, page in ipairs(entry.pages) do
                if page >= floor and page <= ceiling then n = n + 1 end
            end
            pages_with[token] = n
            entries[token] = entry
            walked_any = walked_any or entry
        end
    end
    local stats = wordStats(query_tokens, pages_with, span)

    -- Candidates = pages holding enough of the content words that were walked. When no
    -- content word was (all unknown), the walked common words narrow instead; the rungs
    -- still require the content words on those pages.
    local function candidates(tokens)
        local counts, constraining = {}, 0
        for _idx, token in ipairs(tokens) do
            local entry = entries[token]
            if entry then
                constraining = constraining + 1
                for _p, page in ipairs(entry.pages) do
                    if page >= floor and page <= ceiling then counts[page] = (counts[page] or 0) + 1 end
                end
            end
        end
        if constraining == 0 then return nil end
        local need = constraining >= PARTIAL_MIN_TOKENS and partialNeed(constraining) or constraining
        local pages = {}
        for page, n in pairs(counts) do
            if n >= need then table.insert(pages, page) end
        end
        table.sort(pages)
        return pages
    end
    local pages = candidates(stats.content) or candidates(stats.common)
    if pages then return pages, notes, stats end

    if not walked_any then
        return nil, "The lookup budget for this call was spent on earlier queries; ask again with fewer queries."
    end
    -- Every walked word is very common. One word: its first occurrences are all there
    -- is. Several: the exact phrase is the only affordable narrowing.
    local entry = walked_any
    if #query_tokens > 1 then
        if self.walks_this_call >= self.native_max_walks then
            return nil, "Every word of this query is very common and the lookup budget for this call is spent; ask again with a rarer word."
        end
        self.walks_this_call = self.walks_this_call + 1
        entry = self:walkPattern(query, case_sensitive)
        if not entry then return nil, "The search failed for this query." end
        table.insert(notes, "Every word of this query is very common, so only sentences holding the exact phrase were counted (single words and partial matches were not).")
    end
    if entry.capped then return capped(entry), notes, stats end
    return pagesWithin(entry.pages, floor, ceiling), notes, stats
end

--- About how many characters a page holds here, from the last three that may be read: pages
--- are what the model asks for, and how much one is depends on the screen and the font.
function BookTools:pageChars()
    local last = self:getReadCeiling() or 0
    if last < 1 then return nil end
    if not self.page_chars then
        local first, chars = math.max(self:getReadFloor(), last - 2), 0
        for page = first, last do
            chars = chars + select(2, squeeze(self:roughPageText(page)):gsub("[^\128-\191]", ""))
        end
        self.page_chars = math.floor(chars / (last - first + 1) / 100 + 0.5) * 100
    end
    return self.page_chars > 0 and self.page_chars or nil
end

--- A page's text to estimate by: the whole page, where a part the reader picked has a few lines of
--- one. Of a PDF's page it is all that is printed there: which lines stand around the text only the
--- pages before and after it tell, and each of those would have to be read.
--- @param max_chars number|nil
--- @return string "" for a page that cannot be read
function BookTools:roughPageText(page, max_chars)
    local document = self.ui.document
    local ok, text = pcall(function()
        if not document.info.has_pages then
            return self.extractor:getPageRangeText(page, page, { max_chars = max_chars or 20000 }).text
        end
        if document.hasHiddenFlows and document:hasHiddenFlows() and document:getPageFlow(page) ~= 0 then return "" end
        return FixedPage.text(document, page)
    end)
    return ok and text or ""
end

--- @param opts table|nil { no_outline = without the contents, which are words of the text }
function BookTools:getScope(opts)
    local total_pages = self:getTotalPages()
    local current_page = self:getCurrentPage() or total_pages
    return {
        start_page = self:getReadFloor(),
        current_page = current_page,
        end_page = self:getReadCeiling(),
        total_pages = total_pages,
        reading_scope = self.reading_scope,
        place_withheld = self.settings.place_withheld,
        outline = not (opts and opts.no_outline) and self:getOutline() or nil,
    }
end

function BookTools:getPageText(page, max_chars)
    page = tonumber(page)
    if not page then return "" end
    local total_pages = self:getTotalPages()
    if total_pages <= 0 or page < 1 or page > total_pages then return "" end

    -- Not cached: the only caller is getSentences, whose sentence cache holds this text
    -- already (a whole-book session on a large book is memory-bound, plan 9.7).
    local ok, result = pcall(function()
        return self:extract(page, page, max_chars or 20000)
    end)
    local text = ok and result and result.text or ""
    if text == "" then
        self._empty_pages_logged = (self._empty_pages_logged or 0) + 1
        if self._empty_pages_logged <= 4 then
            if self._empty_pages_logged == 1 then self:logDocumentState("first empty page") end
            local document = self.ui.document
            -- raw-place: the engine's own answers, for the debug log
            local okx, xp = pcall(function() return document:getPageXPointer(page) end)
            local okn, xn = pcall(function() return document:getPageXPointer(page + 1) end)
            logger.dbg("BookTools diag empty page", page,
                "extract_ok", tostring(ok), "err", ok and "" or tostring(result),
                "xp", okx and tostring(xp) or ("ERR " .. tostring(xp)),
                "next_xp", okn and tostring(xn) or ("ERR " .. tostring(xn)))
        end
    end
    return text
end

-- @return the text, and whether it was longer than max_chars and lost a part
function BookTools:getRangeText(start_page, end_page, max_chars, marks)
    local current_page = self:getReadCeiling()
    if not current_page then current_page = 1 end
    start_page = clamp(start_page, self:getReadFloor(), current_page)
    end_page = clamp(end_page, start_page, current_page)

    local result = self:extract(start_page, end_page, max_chars or MAX_READ_CHARS, marks)
    if not result then return "", false end
    return result.text or "", result.truncated == true
end

--- What leads up to a passage: max_chars of the text before it, the passage and the rest of
--- its page, in read_around's shape. For a search about that passage (BookToolRunner's
--- gatherForAction): any task about it starts from what stands right before it, and a model
--- that has to ask for it spends its first round on it (B992).
--- @param passage string  its words
--- @param max_chars number
--- @param at_page number|nil  the page of a passage that has no words (a picture of the page,
---   B085): all of that page's text leads up to it
--- @return table|nil nil when the passage does not reach into the page on the screen (words
---   of a window, a saved highlight opened from a list): nothing is known to lead up to it;
---   nor when it stands outside the part the reader picked
function BookTools:readUpTo(passage, max_chars, at_page)
    local needle = squeeze(passage)
    if needle == "" or not self:isAvailable() then return nil end
    local floor = self:getReadFloor()
    local last = math.min(at_page or ContextExtractor.lastPageOnScreen(self.ui) or 0, self:getReadCeiling())
    if last < floor then return nil end
    -- (the reader is past the part they picked: its last pages lead up to nothing)
    if self.reading_scope == "part" and (at_page or self:getCurrentPage() or 0) > last then return nil end
    local screen_top = math.min(last, self:getCurrentPage() or last)
    -- By its first words alone: a passage may run on past the last page read
    local head = ScopeResolver.utf8Head(needle, PASSAGE_HEAD_BYTES)
    local text, first, at, on_screen = "", last, nil, 0
    for page = last, math.max(floor, last - MAX_RUN_UP_PAGES + 1), -1 do
        first = page
        text = squeeze(self:getPagesText(page, last))
        if page >= screen_top then on_screen = #text end
        -- The last place it stands at: a short one may stand on several of these pages
        at = at_page and #text + 1 or nil
        local found = not at_page and text:find(head, 1, true)
        while found do
            at = found
            found = text:find(head, found + 1, true)
        end
        if at and at > max_chars then break end
    end
    if text == "" or not at or not at_page and at + #needle - 1 <= #text - on_screen then return nil end
    if at > max_chars + 1 then
        text = ScopeResolver.utf8Tail(text, #text - (at - max_chars) + 1)
        -- (from a whole word on, in a text that has spaces)
        local gap = text:find(" ", 1, true)
        text = "..." .. ((gap and gap <= PASSAGE_HEAD_BYTES) and text:sub(gap + 1) or text)
    end
    text = excerpt(text, MAX_READ_CHARS)
    return {
        ok = true,
        page = last,
        range = { start_page = first, end_page = last },
        chars = #text,
        text = text,
        heading = string.format("The text that leads up to the passage" .. (at_page and at_page > last and "" or ", and the rest of its page")
            .. " (pp. %d-%d)", first, last),
    }
end

-- Both texts normalized; query_tokens = the query's CONTENT words (wordStats); stats carries the
-- rarity weights.
function BookTools:scoreSentence(normalized_sentence, normalized_query, query_tokens, stats)
    -- Whole-word hits outrank hits inside longer words ("anima" in "animals"): the
    -- substring rungs sit just below their whole-word twins, above partial.
    if normalized_sentence:find(normalized_query, 1, true) then
        if findBounded(normalized_sentence, normalized_query) then
            return 100 + math.min(#normalized_query, 40), "phrase"
        end
        return 90 + math.min(#normalized_query, 40), "substring"
    end
    local count = #query_tokens
    if allTokensPresent(query_tokens, normalized_sentence) then
        for _idx, token in ipairs(query_tokens) do
            if not findBounded(normalized_sentence, token) then
                return 60 + count, "substring"
            end
        end
        return 70 + count, "tokens"
    end
    -- Below the all-words rungs: partial coverage, PARTIAL_COVERAGE of a
    -- PARTIAL_MIN_TOKENS-word query.
    if count < PARTIAL_MIN_TOKENS then
        return 0, nil
    end
    local need = partialNeed(count)
    local matched, missing, held = countTokenMatches(query_tokens, normalized_sentence, need)
    if matched >= need then
        local share = stats and rarityShare(stats, held) or (matched / count)
        return 30 + math.floor(PARTIAL_MAX_BONUS * share + 0.5), "partial", missing
    end
    return 0, nil
end

-- Scan path: pages holding each query word (as a substring of the normalized text),
-- over the pages about to be scored.
-- `span` = how many pages may be read.
function BookTools:scanWordStats(query_tokens, pages, case_sensitive, span)
    local pages_with = {}
    for _idx, token in ipairs(query_tokens) do pages_with[token] = 0 end
    for _page_idx, page in ipairs(pages) do
        local pending = {}
        for _idx, token in ipairs(query_tokens) do pending[token] = true end
        local remaining = #query_tokens
        for index, sentence in ipairs(self:getSentences(page)) do
            local normalized = self:getNormalizedSentence(page, index, sentence, case_sensitive)
            for token in pairs(pending) do
                if normalized:find(token, 1, true) then
                    pending[token] = nil
                    pages_with[token] = pages_with[token] + 1
                    remaining = remaining - 1
                end
            end
            if remaining == 0 then break end
        end
    end
    return wordStats(query_tokens, pages_with, span)
end

--- The places of a query that no sentence answers as it is typed, by looser readings of its
--- words: in any form, and spread over LOOSE_SPAN neighbouring sentences (of three words or
--- more, the ones that tell most); else the rarest of them alone, where few pages have it.
--- What it says of them is for the model: which word stands nowhere tells it what to ask next.
--- @param tokens table the query's content words
--- @param pages_with table on how many pages each stands as typed (wordStats)
--- @param add function(page, first, last, match_type, score, missing, forms, tokens) one hit
--- @return string|nil the note
--- @return string|nil the one word the hits are of, where they are of one alone
function BookTools:looserHits(tokens, pages_with, first_page, last_page, case_sensitive, add)
    local span = last_page - first_page + 1
    local native = self:useNativeSearch(span)
    local function holds(page, index, word)
        local text = self:getNormalizedSentence(page, index, self:getSentences(page)[index], case_sensitive)
        return text:find(word.token, 1, true) ~= nil or holdsForm(text, word.form)
    end

    -- Where each word stands, by page. A native walk asks for its beginning, so it can name a
    -- page too many: the sentences decide.
    local words, on_page = {}, {}
    for _idx, token in ipairs(tokens) do
        local word = { token = token, form = wordForm(token), pages = {} }
        if native then
            local walked = self.walks_this_call
            self.walks_this_call = self.native_max_walks - LOOSE_WALKS + self.loose_walks
            local entry = self:wordPages(word.form.head, case_sensitive)
            self.loose_walks = self.walks_this_call - self.native_max_walks + LOOSE_WALKS
            self.walks_this_call = walked
            word.everywhere = not entry or entry.capped
            word.pages = entry and pagesWithin(entry.pages, first_page, last_page) or {}
        else
            for page = first_page, last_page do
                for index in ipairs(self:getSentences(page)) do
                    if holds(page, index, word) then
                        table.insert(word.pages, page)
                        break
                    end
                end
            end
        end
        if #word.pages > 0 or word.everywhere then
            word.weight = math.log((span + 1) / (#word.pages + 1)) + 0.01
            table.insert(words, word)
            for _p, page in ipairs(word.pages) do on_page[page] = (on_page[page] or 0) + 1 end
        end
    end
    local forms, total = {}, 0
    for i, word in ipairs(words) do forms[i], total = word.form, total + word.weight end

    -- The share of the words' weight that stands in the sentences `first` to `last`, which are
    -- missing there, and the last sentence that added one
    local function heldIn(page, first, last)
        local share, count, missing, to = 0, 0, {}, first
        for _idx, word in ipairs(words) do
            local at
            for index = first, last do
                if holds(page, index, word) then at = index break end
            end
            if at then
                share, count, to = share + word.weight / total, count + 1, math.max(to, at)
            else
                table.insert(missing, word.token)
            end
        end
        return share, count, missing, to
    end
    local need = math.min(2, #tokens)
    local found = false
    if #words >= need then
        for page = first_page, last_page do
            local last_index = (on_page[page] or 0) >= need and #self:getSentences(page) or 0
            local index = 1
            while index <= last_index do
                local share, count, missing, to = heldIn(page, index, math.min(last_index, index + LOOSE_SPAN - 1))
                if count >= need and share >= LOOSE_SHARE then
                    -- (from the last sentence that keeps them together)
                    while index < to and select(2, heldIn(page, index + 1, to)) >= count do index = index + 1 end
                    found = true
                    add(page, index, to, index == to and "forms" or "near",
                        math.floor(PARTIAL_MAX_BONUS * share + 0.5) + LOOSE_SPAN - (to - index), missing, forms)
                    index = to
                end
                index = index + 1
            end
        end
    end

    -- What stands of the query at all, for the model's next one: a word as typed where it
    -- does, else in another form
    local nowhere, counts, rarest = {}, {}, nil
    for _idx, token in ipairs(tokens) do
        local word
        for _w, candidate in ipairs(words) do word = candidate.token == token and candidate or word end
        local typed = pages_with[token] or 0
        if not word and typed == 0 then
            table.insert(nowhere, string.format("%q", token))
        elseif typed > 0 or not word.everywhere then
            local n = typed > 0 and typed or #word.pages
            table.insert(counts, string.format("%q on %d page%s", token, n, n == 1 and "" or "s"))
            if n <= ALONE_MAX_PAGES and (not rarest or n < rarest.n) then
                rarest = { token = token, n = n, form = typed == 0 and word.form or nil, pages = typed == 0 and word.pages or nil }
            end
        end
    end
    local absent = #nowhere > 0 and #tokens > 1
        and " Nowhere in the pages searched: " .. table.concat(nowhere, ", ") .. "." or ""
    if found then
        return string.format("No sentence holds this query as typed. These hits come from a looser search: another "
            .. "form of a word (match_type forms), or the words within %d neighbouring sentences (near).%s", LOOSE_SPAN, absent)
    end
    if #tokens < 2 then return nil end
    if rarest then
        local walked = native and self.word_memo[(case_sensitive and "cs:" or "ci:") .. rarest.token]
        local pages = rarest.pages or walked and pagesWithin(walked.pages, first_page, last_page)
        for i = 1, pages and #pages or span do
            local page = pages and pages[i] or first_page + i - 1
            for index, sentence in ipairs(self:getSentences(page)) do
                local text = self:getNormalizedSentence(page, index, sentence, case_sensitive)
                if text:find(rarest.token, 1, true) or rarest.form and holdsForm(text, rarest.form) then
                    add(page, index, index, "alone", 1, {}, { rarest.form }, { rarest.token })
                end
            end
        end
    end
    return string.format("These words stand nowhere together, not even within %d neighbouring sentences.%s%s%s", LOOSE_SPAN,
        rarest and string.format(" The hits are those of %q alone (match_type alone).", rarest.token) or "",
        #counts > 0 and " By themselves: " .. table.concat(counts, ", ") .. "." or "", absent),
        rarest and rarest.token
end

function BookTools:collectQueries(args)
    local queries = {}
    local seen = {}
    local function push(value)
        local cleaned = squeeze(value)  -- also folds no-break spaces, like the sentences
        if cleaned == "" then return end
        local key = normalizeText(cleaned)
        if seen[key] then return end
        seen[key] = true
        table.insert(queries, cleaned)
    end
    if type(args.queries) == "table" then
        for _, q in ipairs(args.queries) do
            if type(q) == "string" then push(q) end
        end
    end
    if type(args.query) == "string" then
        push(args.query)
    end
    return queries
end

-- Neighbouring sentences as one text (the splitter leaves a closing quote to the sentence
-- after its stop).
local function joinSentences(sentences, first, last)
    return (table.concat(sentences, "\1", first, last):gsub("\1(\226\128[\153\157])", "%1"):gsub("\1", " "))
end

-- `first_page` and `last_page` = the readable range (getReadFloor, getReadCeiling).
function BookTools:runQuery(query, first_page, last_page, case_sensitive, q_index, max_hits)
    local normalized_query = normalizeText(query, case_sensitive)
    local query_tokens = tokenize(normalized_query)
    -- No word tokens (CJK and other scripts outside [%w]): match the text literally instead
    -- of failing, and say so.
    local literal = #query_tokens == 0
    if literal and normalized_query == "" then
        return {
            query = query,
            error = "query must contain searchable text",
            results = {},
            page_summary = {},
            total_hits = 0,
            matching_pages = 0,
        }
    end
    max_hits = max_hits or DEFAULT_MAX_HITS

    local scored = {}
    local page_summary = {}

    -- The pages worth reading: every readable page when the range is short (or the
    -- document has no native search), else the pages the native walks return.
    local pages, page_notes, stats
    local span = last_page - first_page + 1
    if self:useNativeSearch(span) then
        pages, page_notes, stats = self:nativeCandidates(query, query_tokens, case_sensitive, first_page, last_page)
        if not pages then
            return {
                query = query,
                error = page_notes,
                results = {},
                page_summary = {},
                total_hits = 0,
                matching_pages = 0,
            }
        end
    else
        pages = {}
        for page = first_page, last_page do pages[#pages + 1] = page end
    end
    if not literal and not stats then
        stats = self:scanWordStats(query_tokens, pages, case_sensitive, span)
    end
    local content_tokens = stats and stats.content or query_tokens
    local function excerptOf(sentence)
        if not literal then return concordanceExcerpt(sentence, content_tokens, case_sensitive) end
        -- The literal place is in the normalized text (case folding can change byte
        -- lengths), so the literal excerpt comes from that text.
        local text = normalizeText(sentence, case_sensitive)
        local at = text:find(normalized_query, 1, true)
        return at and literalExcerpt(text, at, #normalized_query)
    end

    -- A query that a sentence's end cuts too (a quotation over two sentences, an abbreviation
    -- no list has): its words in their order are looked for over as many neighbouring sentences.
    local run_length = literal and 1 or #splitSentences(query)
    local run_words = run_length > 1 and wordRow(normalized_query)
    local runs = {}                -- hit -> true: its snippet is a run of whole sentences
    local function isRun(page, sentences, index)
        if index + run_length - 1 > #sentences then return false end
        local row = {}
        for i = index, index + run_length - 1 do
            row[#row + 1] = self:getNormalizedSentence(page, i, sentences[i], case_sensitive)
        end
        return wordRow(table.concat(row, " ")):find(run_words, 1, true) ~= nil
    end

    for _page_idx, page in ipairs(pages) do
        local sentences = self:getSentences(page)
        local page_hits = 0
        local first_hit_id = nil
        local last_hit_id = nil
        local in_run = 0           -- the last sentence of the run found before
        for index, sentence in ipairs(sentences) do
            local score, match_type, missing = 0, nil, nil
            local normalized_sentence = self:getNormalizedSentence(page, index, sentence, case_sensitive)
            local run = run_words and index > in_run and isRun(page, sentences, index)
            if run then
                in_run = index + run_length - 1
                sentence = joinSentences(sentences, index, in_run)
            end
            if run or literal then
                if run or normalized_sentence:find(normalized_query, 1, true) then
                    score, match_type = 100 + math.min(#normalized_query, 40), "phrase"
                end
            elseif index > in_run then
                score, match_type, missing = self:scoreSentence(normalized_sentence, normalized_query, content_tokens, stats)
            end
            if score > 0 then
                local hit_id = string.format("q%d:p%d:%d", q_index, page, index)
                local hit = {
                    hit_id = hit_id,
                    page = page,
                    sentence_index = index,
                    score = score,
                    match_type = match_type,
                    missing = match_type == "partial" and missing or nil,
                    snippet = excerptOf(sentence),
                }
                table.insert(scored, hit)
                runs[hit] = run or nil
                self.last_hits[hit_id] = hit
                page_hits = page_hits + 1
                first_hit_id = first_hit_id or hit_id
                last_hit_id = hit_id
            end
        end
        if page_hits > 0 then
            table.insert(page_summary, {
                page = page,
                count = page_hits,
                first_hit_id = first_hit_id,
                last_hit_id = last_hit_id,
            })
        end
    end

    local loose_note, only_word
    if #scored == 0 and not literal then
        max_hits = math.min(max_hits, LOOSE_MAX_HITS)
        loose_note, only_word = self:looserHits(content_tokens, stats.pages_with, first_page, last_page, case_sensitive,
            function(page, first, last, match_type, score, missing, forms, tokens)
                local pieces = {}
                for index = first, last do
                    pieces[#pieces + 1] = concordanceExcerpt(self:getSentences(page)[index], tokens, case_sensitive, forms)
                end
                local hit = {
                    hit_id = string.format("q%d:p%d:%d", q_index, page, first),
                    page = page,
                    sentence_index = first,
                    score = score,
                    match_type = match_type,
                    missing = #missing > 0 and missing or nil,
                    snippet = joinSentences(pieces, 1, #pieces),
                }
                table.insert(scored, hit)
                runs[hit] = true
                self.last_hits[hit.hit_id] = hit
                local summary = page_summary[#page_summary]
                if not summary or summary.page ~= page then
                    summary = { page = page, count = 0, first_hit_id = hit.hit_id }
                    table.insert(page_summary, summary)
                end
                summary.count, summary.last_hit_id = summary.count + 1, hit.hit_id
            end)
    end

    table.sort(scored, function(a, b)
        if a.score == b.score then
            return a.page < b.page
        end
        return a.score > b.score
    end)

    local shown = selectHits(scored, max_hits)
    for _idx, hit in ipairs(shown) do
        local whole
        local page, index = hit.page, hit.sentence_index   -- where it begins
        if not runs[hit] and index == #self:getSentences(page) then whole = self:cutSentence(page) end
        if not runs[hit] and not whole and index == 1 then
            whole = self:cutSentence(page - 1)
            if whole then page, index = page - 1, #self:getSentences(page - 1) end
        end
        hit.snippet = whole and excerptOf(whole) or hit.snippet
        hit.cite_as = self:citeAs(page, index)
    end
    local summary_shown = page_summary
    if #page_summary > MAX_PAGE_SUMMARY then
        summary_shown = {}
        for i = 1, MAX_PAGE_SUMMARY do summary_shown[i] = page_summary[i] end
    end
    for _idx, entry in ipairs(summary_shown) do
        entry.cite_as = self:citeAs(entry.page, self.last_hits[entry.first_hit_id].sentence_index)
    end

    local block = {
        query = query,
        results = shown,
        page_summary = summary_shown,
        total_hits = #scored,
        shown_hits = #shown,
        matching_pages = #page_summary,
        only_word = #scored > 0 and only_word or nil,
    }
    if literal then
        addNote(block, "This query has no word tokens (for example CJK text), so it was matched as a literal substring.")
    end
    if loose_note then addNote(block, loose_note) end
    for _idx, note in ipairs(page_notes or {}) do addNote(block, note) end
    if stats and #stats.common > 0 then
        addNote(block, string.format("%d very common word(s) of the query (%s) occur on most pages and were not required in the matches.",
            #stats.common, table.concat(stats.common, ", ")))
    end
    if stats and #stats.unknown > 0 then
        addNote(block, string.format("%d word(s) of the query (%s) were not searched for on their own (the call's search budget was spent); they were still required on the pages the other words found.",
            #stats.unknown, table.concat(stats.unknown, ", ")))
    end
    local partial_shown = 0
    for _idx, hit in ipairs(shown) do
        if hit.match_type == "partial" then partial_shown = partial_shown + 1 end
    end
    if partial_shown > 0 then
        addNote(block, string.format("%d of the shown hits contain only some of the query words (match_type partial; the missing words are listed). Full matches rank above them.",
            partial_shown))
    end
    if #scored > #shown then
        addNote(block, string.format("Showing %d of %d hits for %q (highest scoring first, at most %d per page); total_hits is the exact count.",
            #shown, #scored, query, MAX_HITS_PER_PAGE))
    end
    if #page_summary > #summary_shown then
        addNote(block, string.format("page_summary lists the first %d of %d pages with hits.", #summary_shown, #page_summary))
    end
    return block
end

function BookTools:searchBook(args)
    args = args or {}
    if not self:isAvailable() then
        return { ok = false, error = "the text is not available" }
    end

    local queries = self:collectQueries(args)
    if #queries == 0 then
        return { ok = false, error = "query or queries is required" }
    end

    local first_page, last_page = self:getReadFloor(), self:getReadCeiling()
    local case_sensitive = args.case_sensitive == true
    local max_hits = clamp(given(args.max_hits) or DEFAULT_MAX_HITS, 1, MAX_HITS_CEILING)
    self.last_hits = {}
    self.walks_this_call = 0
    self.loose_walks = 0
    self.place_names = nil

    local query_blocks = {}
    local total_hits = 0
    for q_index, query in ipairs(queries) do
        local block = self:runQuery(query, first_page, last_page, case_sensitive, q_index, max_hits)
        table.insert(query_blocks, block)
        total_hits = total_hits + (block.total_hits or 0)
    end

    local result = {
        ok = true,
        scope = { start_page = first_page, end_page = not self:hidesEnd() and last_page or nil },
        query_count = #queries,
        total_hits = total_hits,
        result_format = "Per-query blocks in queries[]. Hit IDs are namespaced like q1:p42:3. Pass multiple search terms via queries=[...] to batch lookups; use read_around with hit_ids or pages for surrounding context.",
        queries = query_blocks,
    }
    local range_note = self:readableRangeNote()
    if range_note then addNote(result, range_note) end
    local flows_note = self:hiddenFlowsNote("searched")
    if flows_note then addNote(result, flows_note) end
    return result
end

local function parseHitIdPage(hit_id)
    if type(hit_id) ~= "string" then return nil end
    local page = hit_id:match("^p(%d+):%d+$")
    if page then return tonumber(page) end
    page = hit_id:match("^q%d+:p(%d+):%d+$")
    if page then return tonumber(page) end
    return nil
end

-- The page a call's hit_id or page names.
function BookTools:pageNamed(hit_id, page)
    local hit = hit_id and self.last_hits[hit_id]
    return hit and hit.page or type(hit_id) == "string" and parseHitIdPage(hit_id) or tonumber(page)
end

function BookTools:resolveReadTarget(args)
    local page = self:pageNamed(args.hit_id, args.page)
    if not page then
        return nil, "hit_id or page is required"
    end

    local current_page = self:getReadCeiling()
    local floor = self:getReadFloor()
    local asked, called = page, self:pageCalled(page)
    local requested_page = called or page
    page = clamp(requested_page, floor, current_page)
    local before_pages = clamp(args.before_pages or 1, 0, MAX_READ_PAGES - 1)
    local after_pages = clamp(args.after_pages or 1, 0, MAX_READ_PAGES - 1)
    local start_page = math.max(floor, page - before_pages)
    local end_page = math.min(current_page, page + after_pages)

    while end_page - start_page + 1 > MAX_READ_PAGES do
        if page - start_page > end_page - page then
            start_page = start_page + 1
        else
            end_page = end_page - 1
        end
    end

    local known = self:placeNames()
    if known.kind and not known.list then known.names = self:pageNames(start_page - 1, end_page) end
    -- "Cut" is the extractor's own word. The text's length does not tell: excerpt() also
    -- folds line breaks and runs of spaces, which nearly every real page has.
    local raw, was_cut = self:getRangeText(start_page, end_page, MAX_READ_CHARS, "places")
    local text = excerpt(raw, MAX_READ_CHARS)
    if text ~= "" and not was_cut then
        -- The rest of the sentences its first and last page break cut
        local before, on_page = self:cutSentence(start_page - 1)
        local whole = text
        if before then
            before = before:sub(1, on_page + (before:sub(on_page + 1, on_page + 1) == " " and 1 or 0))
            -- (a chapter that the text says it goes on in is the sentence's too: no heading cuts one)
            local chapter = self.settings.text_places and text:match("^%[[^%]]+, continued%] ") or ""
            if known.kind == "pages" then
                whole = PageMarks.begun(text, before, self:citeAs(start_page - 1, #self:getSentences(start_page - 1)))
            else
                whole = chapter .. before .. text:sub(#chapter + 1)
            end
        end
        local after, up_to, hyphen = self:cutSentence(end_page)
        if after then whole = whole:sub(1, #whole - hyphen) .. after:sub(up_to + 1) end
        if #whole <= MAX_READ_CHARS then text = whole end
    end
    local result = {
        ok = true,
        hit_id = args.hit_id,
        page = page,
        range = { start_page = start_page, end_page = end_page },
        chars = #text,
        text = text,
    }
    if called then
        addNote(result, string.format("Page %d of the document is page %d in these tools' count.", asked, called))
    elseif self.reading_scope == "part" and page ~= requested_page then
        addNote(result, string.format("Page %d is outside the part the reader chose (pages %d-%d); pages %d-%d were read instead.",
            requested_page, floor, current_page, start_page, end_page))
    elseif requested_page > current_page then
        local at = self:hidesEnd() and ""
            or string.format(" (the reader is at page %d of %d)", current_page, self:getTotalPages())
        addNote(result, string.format("Page %d is past the readable range%s; pages %d-%d were read instead.",
            requested_page, at, start_page, end_page))
    end
    if was_cut then
        addNote(result, string.format("The passage was cut to %d characters; ask for fewer pages or a narrower target for the rest.", MAX_READ_CHARS))
    end
    return result
end

function BookTools:readAround(args)
    args = args or {}
    if not self:isAvailable() then
        return { ok = false, error = "the text is not available" }
    end

    -- What it names, each page once, in whichever fields it came
    local targets, named = {}, {}
    local function add(target)
        local hit_id, page = given(target.hit_id), given(target.page)
        local key = self:pageNamed(hit_id, page) or hit_id
        if not key or named[key] then return end
        named[key] = true
        table.insert(targets, { hit_id = hit_id, page = page,
            before_pages = target.before_pages or args.before_pages, after_pages = target.after_pages or args.after_pages })
    end
    local function each(list, field)
        for _, item in ipairs(type(list) == "table" and list or {}) do
            add(type(item) == "table" and item or { [field] = item })
        end
    end
    each(args.targets, "hit_id")
    each(args.hit_ids, "hit_id")
    each(args.pages, "page")
    local several = #targets > 0
    add(args)

    if several then
        local results = {}
        local unresolved = 0
        for i, target in ipairs(targets) do
            if i > MAX_READ_TARGETS then break end
            local result = self:resolveReadTarget(target)
            if result then
                table.insert(results, result)
            else
                unresolved = unresolved + 1
            end
        end
        if #results == 0 then
            return { ok = false, error = "no readable targets" }
        end
        local batch = {
            ok = true,
            target_count = #results,
            truncated = #targets > MAX_READ_TARGETS,
            max_targets = MAX_READ_TARGETS,
            results = results,
        }
        if #targets > MAX_READ_TARGETS then
            addNote(batch, string.format("Read %d of %d requested targets (limit %d per call); ask again for the rest.",
                #results, #targets, MAX_READ_TARGETS))
        end
        if unresolved > 0 then
            addNote(batch, string.format("%d target(s) could not be resolved (unknown hit_id or missing page) and were skipped.", unresolved))
        end
        local range_note = self:readableRangeNote()
        if range_note then addNote(batch, range_note) end
        return batch
    end

    local result, err = self:resolveReadTarget(targets[1] or {})
    if not result then
        return { ok = false, error = err }
    end
    local range_note = self:readableRangeNote()
    if range_note then addNote(result, range_note) end
    return result
end

function BookTools:getEffectiveToc()
    local toc, hidden = require("koassistant.request.context_extractor").headings(self.ui)
    if #toc == 0 and hidden == 0 then return nil end
    return toc, hidden
end

--- Diagnostic dump of the document state the tools see (dbg, Console Debug only):
-- page counts from both sources, TOC size and a few entry pages, rendering state.
function BookTools:logDocumentState(where)
    local document = self.ui and self.ui.document
    if not document then return end
    local function try(name, ...)
        local fn = document[name]
        if type(fn) ~= "function" then return "n/a" end
        local ok, v = pcall(fn, document, ...)
        return ok and tostring(v) or ("ERR " .. tostring(v))
    end
    local toc = self:getEffectiveToc() or {}
    local rolling = self.ui.rolling
    logger.dbg("BookTools diag", where,
        "info.number_of_pages", tostring(document.info and document.info.number_of_pages),
        "getPageCount", try("getPageCount"),
        "current", tostring(self:getCurrentPage()),
        -- view-page: a line for the log, beside the reader's page
        "view.state.page", tostring(self.ui.view and self.ui.view.state and self.ui.view.state.page),
        "toc entries", #toc,
        "rendering_state", tostring(rolling and rolling.rendering_state),
        "partial_rerenderings", try("getPartialRerenderingsCount"),
        "partial_enabled", try("isPartialRerenderingEnabled"),
        "rendering_hash", try("getDocumentRenderingHash"),
        "cache_file", try("hasCacheFile"), "cache_stale", try("isCacheFileStale"),
        "hidden_flows", try("hasHiddenFlows"))
    for _idx, i in ipairs({ 1, 40, 41, 42, 43, 44, 45, 46, 100, 500, #toc }) do
        local e = toc[i]
        if e then
            logger.dbg("BookTools diag toc", i, "page", tostring(e.page), "depth", tostring(e.depth),
                "title_len", #tostring(e.title or ""))
        end
    end
end

-- The book's text language: the document's metadata first, then KOReader's typography
-- language (set from the book or by the reader for hyphenation). nil when unknown.
function BookTools:getBookLanguage()
    return BookTools.languageOf(self.ui)
end

--- The same for the book open in a ReaderUI-like instance, with no BookTools to build
--- (Answer in the Book's Language reads it for every request about the open book).
function BookTools.languageOf(ui)
    local function clean(value)
        if type(value) ~= "string" then return nil end
        value = trim(value)
        if value == "" or value:lower() == "und" then return nil end
        return value
    end
    local lang = clean(ui and ui.doc_props and ui.doc_props.language)
    if not lang and ui and ui.document and ui.document.getProps then
        local ok, props = pcall(ui.document.getProps, ui.document)
        if ok and type(props) == "table" then lang = clean(props.language) end
    end
    if not lang and ui and ui.typography then
        lang = clean(ui.typography.text_lang_tag)
    end
    return lang
end

-- The TOC entries within the readable range, in document order, each with depth, page
-- range, parent path and the marker of one that goes on past the range. Returns the items
-- plus the counts of entries left out: past the reading ceiling, outside the part the reader
-- picked, in hidden flows.
function BookTools:collectTocEntries()
    local current_page = self:getReadCeiling()
    local total_pages = self:getTotalPages()
    local part = self.reading_scope == "part"
    local floor = self:getReadFloor()
    -- A part shares its first and its last page with its neighbours: there an entry's place in
    -- the contents tells whether it belongs to the part
    local from = part and self.settings.read_starts_at
    local upto = part and self.settings.read_ends_at
    local function beside(i)
        return from and from.index and i < from.index or upto and upto.index and i >= upto.index
    end
    local outside = 0
    local toc, hidden_count = self:getEffectiveToc()
    local items = {}
    local past_position = 0
    local ancestors = {}
    local deepest = 0

    if toc and #toc > 0 then
        for i, entry in ipairs(toc) do
            local start_page = tonumber(entry.page)
            local depth = entry.depth or 1
            for d = depth, MAX_TOC_PATH_DEPTH do ancestors[d] = nil end
            ancestors[depth] = entry.title or ""
            if part and start_page and (start_page > current_page or start_page < floor or beside(i)) then
                outside = outside + 1
            elseif start_page and start_page > current_page then
                past_position = past_position + 1
            elseif start_page then
                local end_page, next_page = ScopeResolver.sectionLastPage(toc, i, current_page)
                local path = {}
                for d = 1, depth - 1 do
                    if ancestors[d] then table.insert(path, ancestors[d]) end
                end
                local item = {
                    title = entry.title or "",
                    depth = depth,
                    start_page = start_page,
                    end_page = end_page,
                    next_page = next_page,
                }
                if #path > 0 then item.path = table.concat(path, " > ") end
                if part then
                    -- (what stands beside the part is no secret: an entry that ends with it is whole)
                    item.continues_past_part = (next_page and next_page - 1 or total_pages) > current_page or nil
                elseif current_page < total_pages and (not next_page or next_page > current_page) then
                    item.continues_past_position = true
                end
                if depth > deepest then deepest = depth end
                table.insert(items, item)
            end
        end
    end
    return items, {
        has_toc = toc ~= nil and #toc > 0,
        past_position = past_position,
        outside = outside,
        first_page = floor,
        hidden = hidden_count or 0,
        deepest = deepest,
        current_page = current_page,
        total_pages = total_pages,
    }
end

-- The deepest level whose cumulative entry count fits the cap. Level 1 is always chosen,
-- even when it overflows on its own. A 25-chapter book with deep subsections then lists
-- its chapters instead of chapters one to three with every sub-entry.
local function fitDepth(items, cap)
    local counts = {}
    local deepest = 0
    for _idx, item in ipairs(items) do
        counts[item.depth] = (counts[item.depth] or 0) + 1
        if item.depth > deepest then deepest = item.depth end
    end
    local cumulative, chosen = 0, 1
    for d = 1, deepest do
        cumulative = cumulative + (counts[d] or 0)
        if cumulative <= cap then chosen = d else break end
    end
    return chosen, deepest
end

local function keepUpToDepth(items, depth)
    local kept = {}
    for _idx, item in ipairs(items) do
        if item.depth <= depth then table.insert(kept, item) end
    end
    return kept
end

-- Contents outline for the tool scope message: the levels that fit OUTLINE_MAX_ENTRIES,
-- no snippets. Returned as data; the runner renders it.
function BookTools:getOutline()
    local items, info = self:collectTocEntries()
    if not info.has_toc then
        return { entries = {}, total = 0, has_toc = false, past_position = info.past_position,
            outside = info.outside, hidden = info.hidden }
    end
    local depth_shown, deepest = fitDepth(items, OUTLINE_MAX_ENTRIES)
    local shown = keepUpToDepth(items, depth_shown)
    local omitted = 0
    if #shown > OUTLINE_MAX_ENTRIES then
        omitted = #shown - OUTLINE_MAX_ENTRIES
        local cut = {}
        for i = 1, OUTLINE_MAX_ENTRIES do cut[i] = shown[i] end
        shown = cut
    end
    for _idx, item in ipairs(self:hidesEnd() and shown or {}) do
        if item.continues_past_position then item.end_page = nil end
    end
    return {
        has_toc = true,
        entries = shown,
        total = #items,
        depth_shown = depth_shown,
        deepest = deepest,
        omitted = omitted,
        past_position = info.past_position,
        outside = info.outside,
        hidden = info.hidden,
        reading_scope = self.reading_scope,
    }
end

--- The contents of an X-Ray create's text, for the request (B337b): the table of
--- contents entries up to where that text ends, in order and nested, so the
--- model can tell front matter from the work in a book it does not know (and
--- a checkpoint that is front matter only, B353). Entries in hidden flows are
--- left out, as their pages are; no page numbers (the text carries none).
--- @param ui table ReaderUI
--- @param end_page number|nil last raw page of the text (nil = the reader's page)
--- @param full boolean|nil the text is the whole book
--- @return string|nil nil without a table of contents
function BookTools.xrayOutlineBlock(ui, end_page, full)
    local tools = BookTools:new(ui, { reading_scope = full and "full" or "current",
        read_ceiling = end_page })
    if not tools:isAvailable() then return nil end
    local outline = tools:getOutline()
    if not outline.has_toc or #(outline.entries or {}) == 0 then return nil end
    local lines = { full and "Table of contents of the text above (the whole book):"
        or "Table of contents of the text above (its entries in order; the book's later entries are not listed):" }
    -- A page-based book's text has its last page whole (an EPUB's ends where that page begins), so
    -- an entry whose next one begins on the page after it is whole too
    local after = ui.document.info.has_pages and tools:getReadCeiling() + 1
    for _idx, entry in ipairs(outline.entries) do
        lines[#lines + 1] = string.format("%s- %s%s", string.rep("  ", (entry.depth or 1) - 1),
            entry.title or "", entry.continues_past_position and not (after and entry.next_page == after)
                and " (the text ends inside it)" or "")
    end
    if (outline.omitted or 0) > 0 then
        lines[#lines + 1] = string.format("... and %d more entries at these levels.", outline.omitted)
    end
    return table.concat(lines, "\n")
end

function BookTools:toc(args)
    args = args or {}
    if not self:isAvailable() then
        return { ok = false, error = "the text is not available" }
    end
    self:logDocumentState("toc")

    local max_snippet_chars = clamp(args.max_snippet_chars or DEFAULT_TOC_SNIPPET_CHARS, 0, MAX_TOC_SNIPPET_CHARS)
    local max_entries = clamp(given(args.max_entries) or MAX_TOC_ENTRIES, 1, MAX_TOC_ENTRIES)
    local max_depth = tonumber(given(args.max_depth))
    local title_filter = type(args.title_contains) == "string" and trim(args.title_contains):lower() or nil
    if title_filter == "" then title_filter = nil end

    local all_items, info = self:collectTocEntries()
    local current_page, total_pages = info.current_page, info.total_pages
    local eligible = {}
    for _idx, item in ipairs(all_items) do
        if (not max_depth or item.depth <= max_depth)
            and (not title_filter or item.title:lower():find(title_filter, 1, true) ~= nil) then
            table.insert(eligible, item)
        end
    end

    -- Depth fitting: without an explicit max_depth, an overflowing list drops its deepest
    -- levels until it fits, so the structure survives instead of the first N entries.
    local candidates = eligible
    local depth_shown, deepest = nil, nil
    if not max_depth and #eligible > max_entries then
        depth_shown, deepest = fitDepth(eligible, max_entries)
        if depth_shown < deepest then
            candidates = keepUpToDepth(eligible, depth_shown)
        else
            depth_shown = nil
        end
    end

    local withheld = self:hidesEnd()
    local entries = {}
    for i = 1, math.min(#candidates, max_entries) do
        local item = candidates[i]
        local snippet = ""
        if max_snippet_chars > 0 then
            snippet = excerpt(self:getRangeText(item.start_page, math.min(item.start_page, item.end_page), max_snippet_chars), max_snippet_chars)
        end
        table.insert(entries, {
            title = item.title,
            depth = item.depth,
            start_page = item.start_page,
            -- (nil: the entry the reader is in the middle of, their place not shared)
            end_page = not (withheld and item.continues_past_position) and item.end_page or nil,
            snippet = snippet,
            path = item.path,
            continues_past_position = item.continues_past_position,
            continues_past_part = item.continues_past_part,
        })
    end

    local result = {
        ok = true,
        scope = { start_page = info.first_page, end_page = not withheld and current_page or nil },
        entry_count = #entries,
        total_entries = #eligible,
        truncated = #eligible > #entries,
        depth_shown = depth_shown,
        entries = entries,
    }
    if not info.has_toc then
        addNote(result, withheld and "This text has no table of contents."
            or string.format("This text has no table of contents; pages %d-%d are readable.", info.first_page, current_page))
    elseif #eligible == 0 and (title_filter or max_depth) then
        addNote(result, "No entries match the given title_contains / max_depth filters within the readable range.")
    end
    if depth_shown then
        addNote(result, string.format("The contents has %d matching entries, more than the %d-per-call limit, so only levels 1-%d are listed (%d entries%s); deeper levels exist down to level %d. Call again with max_depth=%d and title_contains=<a section title> to see one section's sub-entries.",
            #eligible, MAX_TOC_ENTRIES, depth_shown, #candidates,
            #candidates > #entries and string.format(", the first %d shown", #entries) or "",
            deepest, depth_shown + 1))
    end
    if #candidates > #entries then
        addNote(result, string.format("Showing entries 1-%d of %d matching entries in document order (limit %d per call). Narrow with max_depth (1 = top level) or title_contains.",
            #entries, #candidates, MAX_TOC_ENTRIES))
    end
    if info.past_position > 0 and self.reading_scope ~= "full" then
        addNote(result, string.format("%d entries start after the reader's current position%s and were not listed; spoiler protection keeps them out of reach, so say so rather than guessing the later structure.",
            info.past_position, withheld and "" or string.format(" (page %d of %d)", current_page, total_pages)))
    end
    if info.outside > 0 then
        addNote(result, string.format("%d entries stand outside the part the reader chose for this task (pages %d-%d of %d) and were not listed.",
            info.outside, info.first_page, current_page, total_pages))
    end
    if info.hidden > 0 then
        addNote(result, string.format("%d entries are in sections the reader has hidden (KOReader hidden flows) and were not listed.", info.hidden))
    end
    return result
end

--- search_text off the UI thread: a forked child (KOReader's runInSubProcess, the loop
-- of BaseHandler.fetchAsync) runs searchBook against its copy of the rendered document
-- and ships the result table back over the pipe; the parent polls on the UI loop. The
-- word memo rides back with the result, so the next call walks only new words, and so do the
-- numbers printed on a PDF's pages; the child's caches die with it. Without a fork (unit tests, headless probes, a failed
-- fork) the search runs in process and on_done is called before this returns.
-- on_done(result) runs once and never after cancel; on_tick(seconds) per poll while the
-- child runs. Returns the cancel function, or nil when the search ran in process.
function BookTools:searchBookAsync(args, on_done, on_tick)
    local ok_util, ffiutil = pcall(require, "ffi/util")
    local ok_buffer, buffer = pcall(require, "string.buffer")
    local ok_ffi, ffi = pcall(require, "ffi")
    local ok_ui, UIManager = pcall(require, "ui/uimanager")
    if not (ok_util and ok_buffer and ok_ffi and ok_ui and type(ffiutil.runInSubProcess) == "function"
        and type(buffer) == "table" and type(UIManager) == "table" and type(UIManager.scheduleIn) == "function") then
        on_done(self:searchBook(args))
        return nil
    end
    pcall(require, "ffi/posix_h")

    local child = function(pid, child_write_fd)
        if not pid or not child_write_fd then return end
        -- (a page the app draws meanwhile: a PDF's file may not be read by two
        -- at once, B1069)
        pcall(function() FixedPage.ownFile(self.ui.document) end)
        local ok, result = pcall(self.searchBook, self, args)
        if not ok then
            result = { ok = false, error = "search failed: " .. tostring(result) }
        end
        result._word_memo = self.word_memo
        if self.settings.text_places and self.ui.document.info.has_pages then
            result._page_numbers = FixedPage.numbers(self.ui.document)
        end
        local encoded_ok, encoded = pcall(buffer.encode, result)
        if encoded_ok then
            -- Loop: a pipe write larger than the pipe buffer returns short.
            local ptr = ffi.cast("const char*", encoded)
            local total, written = #encoded, 0
            while written < total do
                local n = tonumber(ffi.C.write(child_write_fd, ptr + written, total - written))
                if not n or n < 0 then
                    if ffi.errno() ~= 4 then break end -- anything but EINTR
                    n = 0
                end
                written = written + n
            end
        end
        ffi.C.close(child_write_fd)
        pcall(function() ffi.C._exit(0) end)
    end
    local ok_fork, pid, read_fd = pcall(ffiutil.runInSubProcess, child, true)
    if not ok_fork or not pid then
        logger.dbg("BookTools: search fork unavailable, running in process")
        on_done(self:searchBook(args))
        return nil
    end
    -- A minute-long search with no taps must not put the device to standby mid-poll.
    pcall(function() UIManager:preventStandby() end)

    local cancelled = false
    local chunk_size = 65536
    local chunk = ffi.new("char[?]", chunk_size)
    -- The reads below take the buffer itself: a pointer cast from it keeps
    -- nothing alive, and the poll runs long after this function returned,
    -- when the buffer's own variable is gone and LuaJIT may have freed it
    -- (the child's bytes then land in memory that is in use: B769)
    local parts = {}
    local started = os.time()
    local last_tick = 0
    local tools = self

    local function finish()
        ffi.C.close(read_fd)
        pcall(function() UIManager:allowStandby() end)
        if cancelled then return end
        local raw = table.concat(parts)
        local decoded_ok, result = pcall(buffer.decode, raw)
        if not decoded_ok or type(result) ~= "table" then
            result = { ok = false, error = "search failed: no result from the search process" }
        end
        if type(result._word_memo) == "table" then
            for key, entry in pairs(result._word_memo) do tools.word_memo[key] = entry end
        end
        if type(result._page_numbers) == "table" and tools.ui.document then
            FixedPage.keepNumbers(tools.ui.document, result._page_numbers)
        end
        result._word_memo, result._page_numbers = nil, nil
        on_done(result)
    end

    local function poll()
        if cancelled then
            ffi.C.close(read_fd)
            pcall(function() UIManager:allowStandby() end)
            return
        end
        while true do
            local available = ffiutil.getNonBlockingReadSize(read_fd) or 0
            if available > 0 then
                local bytes = tonumber(ffi.C.read(read_fd, chunk, chunk_size))
                if bytes and bytes > 0 then parts[#parts + 1] = ffi.string(chunk, bytes)
                else finish() return end
            elseif ffiutil.isSubProcessDone(pid) then
                while true do
                    local bytes = tonumber(ffi.C.read(read_fd, chunk, chunk_size))
                    if not bytes or bytes <= 0 then break end
                    parts[#parts + 1] = ffi.string(chunk, bytes)
                end
                finish()
                return
            else
                if on_tick then
                    local elapsed = os.time() - started
                    if elapsed ~= last_tick then
                        last_tick = elapsed
                        pcall(on_tick, elapsed)
                    end
                end
                UIManager:scheduleIn(0.25, poll)
                return
            end
        end
    end
    UIManager:scheduleIn(0.25, poll)

    return function()
        if cancelled then return end
        cancelled = true
        pcall(ffiutil.terminateSubProcess, pid)
    end
end

-- What a model calls the search by: its declared name, and the one it had before, which a
-- model that has read an older turn of the same chat may still say.
local SEARCH_NAMES = { search_text = true, search_book = true }

--- execute with search_text off the UI thread. on_done(result) once (synchronously for
-- toc and read_around); returns the cancel function while a search child runs.
-- (A run in the background can outlive its book: the model is told, and answers from what
-- it has.)
function BookTools:executeAsync(name, args, on_done, on_tick)
    if not (self.ui and self.ui.document) then
        on_done({ ok = false, error = "the text is no longer open: nothing more can be looked up in it" })
        return nil
    end
    if SEARCH_NAMES[name] then
        return self:searchBookAsync(args, function(result) on_done(self:tellPlaces(result)) end, on_tick)
    end
    on_done(self:execute(name, args))
    return nil
end

function BookTools:execute(name, args)
    if SEARCH_NAMES[name] then
        return self:tellPlaces(self:searchBook(args))
    elseif name == "read_around" then
        self.place_names = nil
        return self:tellPlaces(self:readAround(args))
    elseif name == "toc" then
        return self:toc(args)
    end
    return { ok = false, error = "unknown tool: " .. tostring(name) }
end

return BookTools
