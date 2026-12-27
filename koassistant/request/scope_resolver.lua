--[[--
Scope-resolution helpers (surrounding_context_plan.md §5 — phase 0).

Pure string helpers for the word-walk backend of surrounding context: UTF-8-safe
trims, real paragraph windows, and the mode dispatcher `trimContext`. The full
ScopeResolver contract (anchors + range scopes: pages / chapter-so-far / whole
chapter) lands with the flexible-scope work; keep everything in this module pure —
no UI, no privacy gating, no KOReader requires — so it stays unit-testable.

The raw inputs (`prev`/`next`) come from ReaderHighlight:getSelectedWordContext(),
whose crengine backend inserts "\n" at paragraph/block boundaries — that is what
makes real paragraph windows possible. PDF/kopt backends may provide no newlines;
paragraph mode then degrades to the whole capped window.
]]

local ScopeResolver = {}

-- Hard cap to prevent surrounding context being used as a book-text-extraction
-- bypass. This is context for disambiguation, not document extraction; the
-- word-walk modes are deliberately exempt from the extraction consent gate
-- BECAUSE of this cap (range scopes, when they arrive, will be gated).
ScopeResolver.MAX_CONTEXT_CHARS = 2000

-- string.sub operates on bytes, splitting multibyte UTF-8 chars
local UTF8_CHAR_PATTERN = '[%z\1-\127\194-\253][\128-\191]*'

-- Minimum useful paragraph-window size per side (UTF-8 chars). Books where every
-- line is its own block (dialogue, scripts, poetry) make "n paragraphs" nearly
-- empty — the containing paragraph of a highlighted speech line is just the
-- speaker tag — so paragraphWindow keeps absorbing outward segments until each
-- side reaches this floor (or runs out). Prose is unaffected: one paragraph
-- already clears it. Stays far under MAX_CONTEXT_CHARS, so the consent-exemption
-- rationale above is untouched.
ScopeResolver.PARAGRAPH_MIN_CHARS = 300

local function utf8Len(s)
    local count = 0
    for _ in s:gmatch(UTF8_CHAR_PATTERN) do count = count + 1 end
    return count
end
ScopeResolver.utf8Len = utf8Len -- THE character count for any threshold stated in characters (B431)

--- First n UTF-8 chars of str. @return trimmed, was_truncated
function ScopeResolver.utf8First(str, n)
    local count = 0
    local byte_end = 0
    for uchar in str:gmatch(UTF8_CHAR_PATTERN) do
        count = count + 1
        if count > n then
            return str:sub(1, byte_end), true
        end
        byte_end = byte_end + #uchar
    end
    return str:sub(1, byte_end), false
end

--- Last n UTF-8 chars of str. @return trimmed, was_truncated
function ScopeResolver.utf8Last(str, n)
    local offsets = {}
    local count = 0
    local pos = 1
    for uchar in str:gmatch(UTF8_CHAR_PATTERN) do
        count = count + 1
        offsets[count] = pos
        pos = pos + #uchar
    end
    if count <= n then
        return str, false
    end
    return str:sub(offsets[count - n + 1]), true
end

--- Drop a partial trailing UTF-8 sequence left by a byte cut. Malformed input (no
--- lead byte in reach, stray continuation bytes after ASCII) passes through unchanged
--- rather than triggering unbounded rescans.
function ScopeResolver.utf8TrimTail(s)
    local n = #s
    if n == 0 then return s end
    if s:byte(n) < 0x80 then return s end -- ASCII tail: clean
    local i = n
    while i > 0 and n - i < 4 do
        local b = s:byte(i)
        if b >= 0xC0 then
            -- Found the sequence's lead byte: keep it only if complete
            local need = b >= 0xF0 and 4 or b >= 0xE0 and 3 or 2
            if n - i + 1 >= need then return s end
            return s:sub(1, i - 1)
        elseif b < 0x80 then
            return s -- ASCII followed by stray continuation bytes: malformed, keep
        end
        i = i - 1
    end
    return s -- no lead byte within 4 bytes: malformed, keep
end

--- Drop leading continuation bytes left by a byte cut that started mid-sequence.
function ScopeResolver.utf8TrimHead(s)
    local i = 1
    while i <= #s do
        local b = s:byte(i)
        if b < 0x80 or b >= 0xC0 then break end
        i = i + 1
    end
    return s:sub(i)
end

--- THE byte-budget cuts. Every `text:sub(1, n)` / `text:sub(-n)` on document text that
--- reaches a request goes through these: a cut that lands inside a multi-byte character
--- leaves stray bytes, KOReader's json encoder ships them verbatim, and the provider
--- rejects the whole request as invalid JSON. Budgets stay in BYTES (the caps are byte
--- caps); only the boundary snaps back to a whole character.
function ScopeResolver.utf8Head(str, max_bytes)
    if #str <= max_bytes then return str end
    return ScopeResolver.utf8TrimTail(str:sub(1, max_bytes))
end

function ScopeResolver.utf8Tail(str, max_bytes)
    if #str <= max_bytes then return str end
    return ScopeResolver.utf8TrimHead(str:sub(-max_bytes))
end

--- Byte length of the valid UTF-8 sequence starting at `i`, or nil when the
--- bytes there are not one. Rejects what the standard rejects: continuation
--- bytes with no lead, the overlong C0/C1 heads, surrogates (ED A0..BF) and
--- everything past U+10FFFF (F5..FF).
local function utf8SeqLen(s, i)
    local b = s:byte(i)
    if not b then return nil end
    if b < 0x80 then return 1 end
    if b < 0xC2 then return nil end
    local need, lo, hi
    if b < 0xE0 then
        need, lo, hi = 2, 0x80, 0xBF
    elseif b < 0xF0 then
        need = 3
        lo = (b == 0xE0) and 0xA0 or 0x80
        hi = (b == 0xED) and 0x9F or 0xBF
    elseif b < 0xF5 then
        need = 4
        lo = (b == 0xF0) and 0x90 or 0x80
        hi = (b == 0xF4) and 0x8F or 0xBF
    else
        return nil
    end
    local c = s:byte(i + 1)
    if not c or c < lo or c > hi then return nil end
    for k = 2, need - 1 do
        c = s:byte(i + k)
        if not c or c < 0x80 or c > 0xBF then return nil end
    end
    return need
end

--- Position of the first byte that is not part of a valid UTF-8 sequence, or
--- nil when the string is clean. ASCII runs are jumped in C by the find, so an
--- all-ASCII string costs ONE find and no copy: this runs on every request on
--- e-ink hardware and must not walk the body byte by byte.
function ScopeResolver.utf8FirstBad(s)
    local pos = 1
    while true do
        local i = s:find("[\128-\255]", pos)
        if not i then return nil end
        local len = utf8SeqLen(s, i)
        if not len then return i end
        pos = i + len
    end
end

--- A character outside the Basic Multilingual Plane (an emoji, a rare CJK
--- character, a mathematical letter) that a provider's JSON wrote as an
--- escape pair (\uD83D\uDD0D) comes out of KOReader's JSON decoder as two
--- three-byte halves: the decoder (common/json/decode/strings.lua) turns each
--- \uXXXX into its own sequence and knows no pairs. The result is invalid
--- UTF-8: six replacement characters on screen, saved so in the chat, and
--- dropped at the next send. The two halves are joined into the one
--- four-byte character; a half with no partner stays as it is (the request
--- encoder drops it). One find for a string that holds none.
--- @param s any
--- @return any the string repaired, or the value itself when it is no string
function ScopeResolver.joinSurrogates(s)
    if type(s) ~= "string" or not s:find("\237[\160-\175]") then return s end
    return (s:gsub("\237([\160-\175])([\128-\191])\237([\176-\191])([\128-\191])", function(a, b, c, d)
        local hi = 0xD000 + (a:byte() - 0x80) * 64 + (b:byte() - 0x80)
        local lo = 0xD000 + (c:byte() - 0x80) * 64 + (d:byte() - 0x80)
        local cp = 0x10000 + (hi - 0xD800) * 0x400 + (lo - 0xDC00)
        return string.char(
            0xF0 + math.floor(cp / 0x40000),
            0x80 + math.floor(cp / 0x1000) % 0x40,
            0x80 + math.floor(cp / 0x40) % 0x40,
            0x80 + cp % 0x40)
    end))
end

-- Abbreviations whose full stop ends no sentence before a capital (case-folded): THE list
ScopeResolver.ABBREVIATIONS = {
    mr = true, mrs = true, ms = true, dr = true, prof = true, sr = true, jr = true,
    mme = true, mlle = true, messrs = true, bros = true, fr = true, hr = true, frl = true,
    sra = true, srta = true, dra = true, st = true, mt = true, ft = true, vs = true, etc = true,
    jan = true, feb = true, mar = true, apr = true, jun = true, jul = true, aug = true,
    sep = true, sept = true, oct = true, nov = true, dec = true,
    no = true, vol = true, vols = true, op = true, ch = true, ed = true, eds = true,
    trans = true, fig = true, pl = true,
    gen = true, brig = true, col = true, maj = true, capt = true, cmdr = true, adm = true,
    lt = true, sgt = true, cpl = true, pvt = true, supt = true, insp = true,
    rev = true, hon = true, sen = true, rep = true, gov = true, pres = true,
    inc = true, co = true, ltd = true, univ = true, dept = true, approx = true, cf = true,
    e = true, i = true, ie = true, eg = true, al = true, ph = true,
}

--- Whether the next letter from byte `from` on, past white space, is a lowercase one (Latin with
--- its accents, Greek, Cyrillic).
function ScopeResolver.lowerNext(s, from)
    local at = s:match("^%s*()", from)
    return (s:find("^%l", at) or s:find("^\195[\159-\191]", at)
        or s:find("^\206[\172-\191]", at) or s:find("^\207[\128-\142]", at)
        or s:find("^\208[\176-\191]", at) or s:find("^\209[\128-\159]", at)) ~= nil
end

--- Whether the full stop at byte `at` of `s` ends a sentence: THE rule, for every text that is cut
--- into sentences. At a line's end it always does. Else it ends none
--- - inside a number or an address ("3.5", "site.com"), nor before another stop: of several in a
---   row the last one decides, and it ends one unless a lowercase letter follows ("the man ... who");
--- - after an initial or a chain of them ("J.", "U.S."), or a listed abbreviation ("Mr.");
--- - after a word of up to four letters with a lowercase letter or a number after it ("vs. them",
---   "pp. 12"; "60%: ..." is the start of a piece of an X-Ray entry). A longer word may end a
---   sentence there ("built in 1892. van Gogh").
function ScopeResolver.stopEnds(s, at)
    if s:find("^[ \t\r]*\n", at + 1) then return true end
    if s:find("^%s*%.", at + 1) or s:find("^%l", at + 1) or s:find("^%d%.%d", at - 1) then return false end
    local lower_next = ScopeResolver.lowerNext(s, at + 1)
    local before = s:sub(math.max(1, at - 24), at - 1):gsub("\226\128\153", "'")
    if before:find("%.%s*$") then return not lower_next end
    -- The word before it, inner stops and apostrophes and all ("U.S", "else's"); a quote or a dash
    -- is none of it
    local word = before:match("[%w%.'\128-\255]*$"):gsub("^.*\226\128.", ""):gsub("^.*\194[\128-\191]", "")
        :gsub("^'+", "")
    local letters = word:gsub("[%.']", "")
    local _s, count = letters:gsub("[^\128-\191]", "")
    if word:find(".", 1, true) or ScopeResolver.ABBREVIATIONS[letters:lower()] then return false end
    if count == 0 or count > 4 or letters:find("%d") then return true end
    return count > 1 and not lower_next
        and not (s:find("^%s*%d+[^%d%%]", at + 1) or s:find("^%s*%d+$", at + 1))
end

-- Where a sentence ends: the ASCII marks followed by a space (or at the end
-- of the text unless `need_space`), a full stop only where it ends one
-- (stopEnds), and the marks of scripts that write no space after them,
-- 。！？ (CJK), । (Devanagari) and ؟ (Arabic), anywhere
-- (the sweep of 2026-11-06: a sentence cut kept a whole CJK paragraph).
-- Returns the position of the mark's last byte, or nil.
local SENTENCE_MARKS = { "。", "！", "？", "।", "؟" }
local function sentenceEndPos(text, from, need_space)
    from = from or 1
    local start, stop
    local s = from - 1
    repeat
        s = text:find("[%.!%?]%s", s + 1) or not need_space and text:find("[%.!%?]$", s + 1) or nil
    until not s or text:sub(s, s) ~= "." or ScopeResolver.stopEnds(text, s)
    if s then start, stop = s, s end
    for _idx, mark in ipairs(SENTENCE_MARKS) do
        local m = text:find(mark, from, true)
        if m and (not start or m < start) then start, stop = m, m + #mark - 1 end
    end
    return stop
end
ScopeResolver.sentenceEndPos = sentenceEndPos

--- The string with every byte that is not part of a valid UTF-8 sequence
--- replaced by "?": the SAME length, so a position found in the result
--- holds in the original; the string itself when it is clean. For text
--- handed to KOReader's utf8proc wrapper (ffi/utf8proc.lua): its fold and
--- its NFC return NULL on invalid UTF-8 and the wrapper passes that to
--- ffi.string, which ends the app with a segfault no pcall catches. A held
--- word of a PDF or DjVu text layer, a name in an old X-Ray, a tool's query
--- can carry such bytes (audit 2026-11-12).
function ScopeResolver.utf8Mask(s)
    local first = ScopeResolver.utf8FirstBad(s)
    if not first then return s end
    local out, pos, keep_from = {}, first, 1
    while true do
        local i = s:find("[\128-\255]", pos)
        if not i then break end
        local len = utf8SeqLen(s, i)
        if len then
            pos = i + len
        else
            out[#out + 1] = s:sub(keep_from, i - 1)
            out[#out + 1] = "?"
            pos = i + 1
            keep_from = pos
        end
    end
    out[#out + 1] = s:sub(keep_from)
    return table.concat(out)
end

--- Drop every byte that is not part of a valid UTF-8 sequence.
function ScopeResolver.utf8Repair(s)
    local out, pos, keep_from = {}, 1, 1
    while true do
        local i = s:find("[\128-\255]", pos)
        if not i then break end
        local len = utf8SeqLen(s, i)
        if len then
            pos = i + len
        else
            if i > keep_from then out[#out + 1] = s:sub(keep_from, i - 1) end
            pos = i + 1
            keep_from = pos
        end
    end
    if keep_from == 1 then return s end
    out[#out + 1] = s:sub(keep_from)
    return table.concat(out)
end


--- Real paragraph window: take the last/first n newline-separated segments around
-- the selection. The segment adjacent to the selection is the remainder of the
-- paragraph containing it, so n=1 means "just the containing paragraph". Sides
-- shorter than PARAGRAPH_MIN_CHARS keep absorbing outward segments (single-line-
-- paragraph books would otherwise yield almost nothing). Text with no newlines
-- (PDF/kopt word windows) degrades to the whole capped window.
-- @param prev string text before the selection ("" ok)
-- @param next_text string text after the selection ("" ok)
-- @param n number paragraphs per side (>= 1)
-- @param max_per_side number UTF-8 char cap applied per side
-- @return before, after, before_bounded, after_bounded  (strings, possibly
--         empty; a flag = that side hit a boundary — the char cap or the raw
--         window's edge — so the caller can ellipsize honestly)
function ScopeResolver.paragraphWindow(prev, next_text, n, max_per_side)
    n = (type(n) == "number" and n >= 1) and math.floor(n) or 1
    local floor_chars = ScopeResolver.PARAGRAPH_MIN_CHARS
    if floor_chars > max_per_side then floor_chars = max_per_side end
    local function segments(text)
        local segs = {}
        for seg in text:gmatch("[^\n]+") do
            if seg:match("%S") then table.insert(segs, seg) end
        end
        return segs
    end
    -- Sentence snaps for the CAP cut (device 2026-08-17: the blind utf8 trim
    -- opened the window mid-sentence). Only the cap cut snaps — a raw-window
    -- edge was cut at word granularity upstream and a document edge is already
    -- clean, so snapping those would drop a whole leading sentence. Degrades
    -- to the raw cut when the capped window holds no boundary at all.
    local function snapStartToSentence(text)
        local e = sentenceEndPos(text, 1, true)
        if e then
            local _, ws = text:find("^%s*", e + 1)
            e = ws or e
        end
        if e and e < #text then return text:sub(e + 1) end
        return text
    end
    local function snapEndToSentence(text)
        local last
        local pos = 1
        while true do
            local e = sentenceEndPos(text, pos)
            if not e then break end
            last = e
            pos = e + 1
        end
        if last and last < #text then return text:sub(1, last) end
        return text
    end
    local before, after = "", ""
    local before_bounded, after_bounded = false, false
    local prev_segs = segments(prev or "")
    if #prev_segs > 0 then
        local count = math.min(n, #prev_segs)
        before = table.concat(prev_segs, "\n", #prev_segs - count + 1, #prev_segs)
        while utf8Len(before) < floor_chars and count < #prev_segs do
            count = count + 1
            before = table.concat(prev_segs, "\n", #prev_segs - count + 1, #prev_segs)
        end
        -- All segments absorbed = the raw fetch window (or the document) is
        -- the boundary, so the outermost paragraph may be partial
        before_bounded = count >= #prev_segs
    end
    local next_segs = segments(next_text or "")
    if #next_segs > 0 then
        local count = math.min(n, #next_segs)
        after = table.concat(next_segs, "\n", 1, count)
        while utf8Len(after) < floor_chars and count < #next_segs do
            count = count + 1
            after = table.concat(next_segs, "\n", 1, count)
        end
        after_bounded = count >= #next_segs
    end
    local cut
    before, cut = ScopeResolver.utf8Last(before, max_per_side)
    if cut then
        before = snapStartToSentence(before)
        before_bounded = true
    end
    after, cut = ScopeResolver.utf8First(after, max_per_side)
    if cut then
        after = snapEndToSentence(after)
        after_bounded = true
    end
    return before, after, before_bounded, after_bounded
end

--- Chapter-preset availability for the unified scope popup (flexible_scope_plan.md
-- phase 1). Pure decision logic: takes resolved facts, returns which presets to show
-- and their effective page ranges. WHICH actions get chapter presets is the caller's
-- product decision (quiz-only, maintainer 2026-07-16 — other actions state their scope
-- explicitly via Pick section… / From section…); UI labels, chapter resolution,
-- extraction, and gating all stay in main.lua.
-- @param p table {
--   chapter = { start_page = N, end_page = N, starts_at, ends_at } | nil,  -- current chapter (as
--     `section` has it; nil = no TOC / front matter)
--   current_page = number,
--   spoiler_free = boolean,  -- resolved per-book/global posture (session chip never applies here)
-- }
-- @return table {
--   chapter = { start_page, end_page } | nil,         -- "Current chapter" row (nil = hidden)
--   chapter_so_far = { start_page, end_page } | nil,  -- "Current chapter so far" row (nil = hidden)
-- }
function ScopeResolver.chapterPresets(p)
    local ch = p.chapter
    if not ch or not ch.start_page or not ch.end_page then return {} end
    local cur = p.current_page or 1
    local out = {}
    -- "Current chapter so far": strictly mid-chapter — at the chapter start nothing has
    -- been read yet, and at/after the chapter end it equals the full chapter.
    -- include_first_page (round 7, the Scope chip's rule): the row also shows ON the
    -- chapter's first page — the page being read is extractable text, and readers often
    -- sit exactly there after a chapter break ("there is no current chapter to current
    -- position" on device). The quiz presets keep the strict rule.
    local past_start
    if p.include_first_page then
        past_start = cur >= ch.start_page
    else
        past_start = cur > ch.start_page
    end
    if past_start and cur < ch.end_page then
        out.chapter_so_far = { start_page = ch.start_page, end_page = cur, starts_at = ch.starts_at }
    end
    -- "Current chapter": spoiler posture clamps any scope's end to the current position
    -- (plan §2) — mid-chapter the clamped range IS the so-far row, so hide this one
    -- instead of double-listing it.
    if not (p.spoiler_free and cur < ch.end_page) then
        out.chapter = { start_page = ch.start_page, end_page = ch.end_page,
            starts_at = ch.starts_at, ends_at = ch.ends_at }
    end
    return out
end

-- Where in the contents a heading's section ends: at the next heading of its own level or of one
-- above it. nil where none follows.
local function headingAfter(toc, index)
    local depth = toc[index].depth or 1
    for i = index + 1, #toc do
        if toc[i].page and (toc[i].depth or 1) <= depth then return i end
    end
end

--- The last page of a heading's section: the page before the heading that ends it, `last_page`
-- where none follows. Never before the heading's own page: two headings can stand on one page, and
-- the first one's section is then that page.
-- @param toc table KOReader's contents ({ page, depth }, in the book's order)
-- @param index number the heading's place in it
-- @param last_page number the last page of what is looked at (the book's, or the reader's)
-- @return number, number|nil the page the next such heading stands on
function ScopeResolver.sectionLastPage(toc, index, last_page)
    local after = toc[headingAfter(toc, index)]
    if not after then return last_page end
    return math.max(toc[index].page or 1, math.min(last_page, after.page - 1)), after.page
end

--- A heading's section as a part to read. Its pages are whole pages; its text begins at its own
-- heading and ends before the next one, wherever on a page the two stand: `starts_at` and `ends_at`
-- tell the reader of the text (ContextExtractor:getPageRangeText). Whoever makes a part of a book
-- out of this one hands the two on: a range takes the first one's `starts_at` and the last one's
-- `ends_at`, a part that stops at the reader's page has no `ends_at`.
-- @param toc table KOReader's contents ({ title, page, depth, xpointer }, in the book's order)
-- @return table { start_page, end_page, depth, starts_at, ends_at (nil at the end of the book) };
--   a heading = { title, page, index = its place in the contents, xpointer = its place in the text
--   (nil in a page-based book) }
function ScopeResolver.section(toc, index, last_page)
    local function heading(i)
        local entry = i and toc[i]
        if not entry then return nil end
        return { title = entry.title or "", page = entry.page, index = i,
            -- (contents whose pages do not go up: KOReader moves such a heading to another page and
            -- leaves its place where it was, far from there; its page is all there is to go by)
            xpointer = not entry.orig_page and entry.xpointer or nil }
    end
    return {
        start_page = toc[index].page,
        end_page = (ScopeResolver.sectionLastPage(toc, index, last_page)),
        depth = toc[index].depth or 1,
        starts_at = heading(index),
        ends_at = heading(headingAfter(toc, index)),
    }
end

--- From one section to another, both picked from the contents, as one part: from the first one's
-- heading to where the second one ends. nil where the second begins before the first; on one page
-- the contents' order tells.
-- @param first table a section, as `section` has it
-- @param last table
-- @param whole boolean|nil the first one is in it to its own end, where the second is a part of it
function ScopeResolver.span(first, last, whole)
    local a, b = first.starts_at, last.starts_at
    if last.start_page < first.start_page
            or last.start_page == first.start_page and a and b and b.index < a.index then
        return nil
    end
    local ends = last
    if whole then
        -- (one without a heading after it runs to the end of the book)
        local own, other = first.ends_at, last.ends_at
        if first.end_page > last.end_page or first.end_page == last.end_page and other
                and (not own or own.index > other.index) then
            ends = first
        end
    end
    return { start_page = first.start_page, end_page = ends.end_page, starts_at = a, ends_at = ends.ends_at }
end

--- How a saved part of the book stands to a picked one: "same", "holds" (the picked one lies in it)
-- or nil. Their pages tell, and where both know the headings they stand between, those too: several
-- sections of a paper can stand on one page, and none of them speaks for another.
-- @param saved table { start_page, end_page (in this layout), heading, next_heading = the titles it
--   was saved with, if any }
-- @param picked table a part as `section` has it; without `starts_at` its pages tell alone
-- @param toc table|nil the contents
function ScopeResolver.holds(saved, picked, toc)
    if saved.start_page > picked.start_page or saved.end_page < picked.end_page then return nil end
    local same = saved.start_page == picked.start_page and saved.end_page == picked.end_page
    -- a heading's place in the contents, known by its words and its page
    local function place(title, page)
        for i, entry in ipairs(title and toc or {}) do
            if entry.page == page and (entry.title or "") == title then return i end
        end
    end
    -- (no heading after a part, or one the contents do not have any more: its pages told already)
    local function between(part, title, next_title)
        return place(title, part.start_page), place(next_title, part.end_page + 1)
            or place(next_title, part.end_page) or math.huge
    end
    local saved_from, saved_upto = between(saved, saved.heading, saved.next_heading)
    local from, upto = between(picked, picked.starts_at and picked.starts_at.title,
        picked.ends_at and picked.ends_at.title)
    if saved_from and from then
        if saved_from > from or saved_upto < upto then return nil end
        same = same and saved_from == from and saved_upto == upto
    end
    return same and "same" or "holds"
end

--- Resolve a freeform Scope-chip pick into an extractable page range (flexible_scope_plan.md
-- phase 3). Pure decision logic: the session pick + resolved facts in, the effective range
-- out — or nil + a reason the caller turns into UI. Spoiler posture clamps a section's end
-- to the current position (plan §2); picks lying entirely beyond the position are invalid
-- rather than silently empty. The "page" kind never reaches here (no range — the caller
-- extracts the visible page directly).
-- @param pick table { kind = "full"|"to_position"|"from_section"|"section"|"range",
--   start_page = N|nil, end_page = N|nil, starts_at, ends_at }  -- only used by the section/range kinds
-- @param p table { current_page = number, spoiler_free = boolean,
--   total_pages = number (only the kind "full" asks for it) }
-- @return table|nil { start_page, end_page, starts_at, ends_at, clamped = true|nil },
--         string|nil reason when nil: "nothing_read"|"beyond_position"|"bad_pick"
function ScopeResolver.chipScope(pick, p)
    local cur = (p and p.current_page) or 1
    local kind = pick and pick.kind
    if kind == "to_position" then
        if cur <= 1 then return nil, "nothing_read" end
        return { start_page = 1, end_page = cur }
    elseif kind == "full" then
        local last = p and p.total_pages
        if not last then return nil, "bad_pick" end
        if p.spoiler_free and last > cur then
            if cur <= 1 then return nil, "nothing_read" end
            return { start_page = 1, end_page = cur, clamped = true }
        end
        return { start_page = 1, end_page = last }
    elseif kind == "from_section" then
        -- End = current position by construction (spoiler-safe); a start beyond the
        -- position is rejected regardless of spoiler posture (mirrors the popup's
        -- pick-time rule).
        if not (pick.start_page) then return nil, "bad_pick" end
        if pick.start_page > cur then return nil, "beyond_position" end
        return { start_page = pick.start_page, end_page = cur, starts_at = pick.starts_at }
    elseif kind == "section" or kind == "range" then
        if not (pick.start_page and pick.end_page) then return nil, "bad_pick" end
        if p and p.spoiler_free then
            if pick.start_page > cur then return nil, "beyond_position" end
            if pick.end_page > cur then
                return { start_page = pick.start_page, end_page = cur, starts_at = pick.starts_at, clamped = true }
            end
        end
        return { start_page = pick.start_page, end_page = pick.end_page,
            starts_at = pick.starts_at, ends_at = pick.ends_at }
    end
    return nil, "bad_pick"
end

--- Whether an action's prompt takes the whole of the work's text, so that its run can be
--- told to stop at the reader's place instead. (One with {book_text_section} or
--- {incremental_book_text_section} stops there by itself.) Read from the placeholders, so an
--- action the reader made counts too.
--- @param prompt string|nil
--- @return boolean
function ScopeResolver.takesWholeText(prompt)
    local function has(name) return prompt:find("{" .. name .. "}", 1, true) ~= nil end
    return type(prompt) == "string"
        and (has("full_document_section") or has("document_context_section"))
        and not (has("book_text_section") or has("incremental_book_text_section"))
end

--- The text after a selection, cut by an after-side limit: "none" drops it,
-- "sentence" keeps the rest of the selection's sentence, "paragraph" the rest
-- of its paragraph, nil keeps it all. THE rule (B436); trimContext and the
-- image prompt's frame (B461) both cut with it.
function ScopeResolver.limitAfter(next_text, after_limit)
    next_text = next_text or ""
    if after_limit == "none" then return "" end
    if after_limit == "sentence" and next_text ~= "" then
        -- Keep only to the end of the sentence the selection sits in
        local e = sentenceEndPos(next_text, 1)
        if e then next_text = next_text:sub(1, e) end
    elseif after_limit == "paragraph" and next_text ~= "" then
        -- Keep only the remainder of the selection's own paragraph
        local e = next_text:find("\n")
        if e then next_text = next_text:sub(1, e - 1) end
    end
    return next_text
end

--- Trim a raw context window to the requested mode and mark the selection.
-- Modes: "sentence" (default; falls back to characters when boundaries yield too
-- little), "paragraph" (opts.paragraphs per side), "characters" (opts.char_count
-- per side), "none" (returns ""). All output respects MAX_CONTEXT_CHARS.
-- @param prev string|nil text before the selection
-- @param next_text string|nil text after the selection
-- @param highlighted_text string|nil the selection (embedded as >>>text<<<)
-- @param mode string|nil
-- @param opts table|nil { char_count = N, paragraphs = N }
-- @return string marked context, or "" when nothing usable
function ScopeResolver.trimContext(prev, next_text, highlighted_text, mode, opts)
    mode = mode or "sentence"
    if mode == "none" then return "" end
    opts = opts or {}
    prev = prev or ""
    next_text = next_text or ""
    -- Consolidation P5 (2026-08-16, granularity round 2 per maintainer):
    -- after-side limiting — opts.after_limit "none" | "sentence" | "paragraph"
    -- (nil = unlimited). Callers pass it for the global "before only" direction
    -- pick ("none") and for the spoiler clamp (the configured granularity —
    -- the after window can reach up to MAX_CONTEXT_CHARS/2 past the selection
    -- into unread text, but the sentence/paragraph the selection sits in is on
    -- the visible page). Truncating next_text up front covers every mode,
    -- including the sentence→characters starve fallback.
    next_text = ScopeResolver.limitAfter(next_text, opts.after_limit)
    if prev == "" and next_text == "" then return "" end

    local max_per_side = math.floor(ScopeResolver.MAX_CONTEXT_CHARS / 2)
    local char_count = opts.char_count or 100
    if char_count > max_per_side then char_count = max_per_side end

    local word_marker = ">>>" .. (highlighted_text or "") .. "<<<"

    if mode == "characters" then
        local before, before_truncated = ScopeResolver.utf8Last(prev, char_count)
        local after, after_truncated = ScopeResolver.utf8First(next_text, char_count)
        if before_truncated then
            before = "..." .. before
        end
        if after_truncated then
            after = after .. "..."
        end
        return before .. " " .. word_marker .. " " .. after

    elseif mode == "paragraph" then
        local before, after, before_bounded, after_bounded =
            ScopeResolver.paragraphWindow(prev, next_text, opts.paragraphs, max_per_side)
        -- Ellipses only when the side actually hit a boundary (the char cap,
        -- sentence-snapped in paragraphWindow, or the raw window's edge). The
        -- old unconditional "..." read as "starts mid-sentence" even on
        -- whole-paragraph windows (device 2026-08-17).
        if #before > 0 and before_bounded then
            before = "..." .. before
        end
        if #after > 0 and after_bounded then
            after = after .. "..."
        end
        return before .. " " .. word_marker .. " " .. after

    else  -- "sentence" mode (default)
        local function findSentenceStart(text)
            -- Granularity round 3 (device 2026-08-16): one FULL sentence before
            -- the selection's own. The old walk took only the text after the
            -- LAST terminator — the start of the selection's own sentence — so
            -- a selection that began its sentence got an EMPTY before side
            -- (device: before blank while the after clause rode along). Collect
            -- sentence-start positions (after each terminator+space run); the
            -- last is the selection's own sentence, the one before it is the
            -- previous full sentence.
            local starts = {}
            local pos = 1
            while true do
                local e = sentenceEndPos(text, pos, true)
                if not e then break end
                local _, ws = text:find("^%s*", e + 1)
                starts[#starts + 1] = (ws or e) + 1
                pos = (ws or e) + 1
            end
            local from = starts[#starts - 1] or 1
            return text:sub(from)
        end
        local function findSentenceEnd(text)
            -- Search forwards for the sentence's end
            local end_pos = sentenceEndPos(text, 1)
            if end_pos then
                return text:sub(1, end_pos)
            end
            return text
        end

        local sentence_before = findSentenceStart(prev)
        local sentence_after = findSentenceEnd(next_text)

        -- If sentence parsing finds very little actual context, fall back to
        -- characters mode. Measure the found context alone: the old check measured
        -- the whole result including the >>>highlight<<< marker, so any highlight
        -- longer than ~30 bytes defeated the fallback — dialogue books (one line =
        -- one sentence = one block) then got a starved window.
        if #sentence_before + #sentence_after < 40 then
            return ScopeResolver.trimContext(prev, next_text, highlighted_text, "characters", opts)
        end
        local result = sentence_before .. " " .. word_marker .. " " .. sentence_after

        if #sentence_before < #prev then
            result = "..." .. result
        end
        if #sentence_after < #next_text then
            result = result .. "..."
        end

        local _truncated
        result, _truncated = ScopeResolver.utf8First(result, ScopeResolver.MAX_CONTEXT_CHARS)
        if _truncated then
            result = result .. "..."
        end

        return result
    end
end

--- A short display excerpt around the selection, cut from a trimContext
--- result (its ">>>word<<<" marker). Each side stays inside the word's own
--- paragraph, takes up to `side_bytes` bytes (a byte budget keeps CJK and
--- Latin lines comparable), snaps to whole characters and, where the script
--- has spaces, to whole words; whitespace collapses to single spaces. A side
--- that was cut here or already by trimContext ("...") gets "…". Display
--- only: the dictionary views show it above the answer.
--- @param context string|nil a trimContext result
--- @param side_bytes number|nil per-side budget (default 100)
--- @return string|nil before, string|nil word, string|nil after (nil = no marker)
function ScopeResolver.contextExcerpt(context, side_bytes)
    if type(context) ~= "string" then return nil end
    local s = context:find(">>>", 1, true)
    local e = s and context:find("<<<", s + 3, true)
    if not e then return nil end
    side_bytes = side_bytes or 100
    local function squash(t)
        return (t:gsub("%s+", " "):match("^ ?(.-) ?$"))
    end
    local word = squash(context:sub(s + 3, e - 1))
    if word == "" then return nil end
    local raw_before, raw_after = context:sub(1, s - 1), context:sub(e + 3)
    local before_cut = raw_before:find("^%s*%.%.%.") ~= nil
    local after_cut = raw_after:find("%.%.%.%s*$") ~= nil
    -- Paragraph boundaries (crengine's "\n"): an excerpt never reaches into
    -- the neighbouring paragraph
    local nl_before = raw_before:match("^.*\n(.*)$")
    if nl_before then raw_before, before_cut = nl_before, false end
    local nl_after = raw_after:match("^(.-)\n")
    if nl_after then raw_after, after_cut = nl_after, false end
    local before = squash((raw_before:gsub("^%s*%.%.%.", "")))
    local after = squash((raw_after:gsub("%.%.%.%s*$", "")))
    if #before > side_bytes then
        -- Start on a word boundary (unchanged where the script has no spaces)
        before = squash((ScopeResolver.utf8Tail(before, side_bytes):gsub("^%S*%s", "", 1)))
        before_cut = true
    end
    if #after > side_bytes then
        after = squash((ScopeResolver.utf8Head(after, side_bytes):gsub("%s%S*$", "", 1)))
        after_cut = true
    end
    if before_cut and before ~= "" then before = "…" .. before end
    if after_cut and after ~= "" then after = after .. "…" end
    return before, word, after
end

return ScopeResolver
