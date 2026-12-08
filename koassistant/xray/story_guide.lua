--[[--
A story guide file (BookOrbit's `.storyguide`: the people, places and terms of a book, each
line dated by a place in the book) read, lined up with a copy of its book, and turned into the
X-Ray a reader may see at a point of that copy (B840).

Written from the format's published description alone. A file holds no text of the book: it
holds names, the sentences a model wrote, and places counted in LETTERS (the book's letters and
digits, lower case, without accents), with fingerprints of the text around some of them.

Pure but for two guarded lookups of the app's own libraries: zlib for a packed file, utf8proc
for letters beyond ASCII. Where either is missing (the unit suite's plain Lua) a packed file is
refused and other scripts' letters are left out, which the callers are told.

  read(bytes)            the file, checked and unpacked: a guide table, or nil and a reason
  describe(guide)        what the import message says about it
  newScan(guide)         the copy's text fed in order: scan:feed(text) returns the letters so far
  scan:finish()          how the guide's landmarks lie in the copy: anchors, the share found, the fit
  mapPosition(fit, pos)  a place of the guide's book as a place of the copy
  pageOf(before, pos)    the first page that starts at or after a place of the copy
  chapterEnds(guide)     the places where the guide's dates change
  lineUp(guide, pages, text_of)   the scan over a copy read page by page, with the letters before every page
  chapterPages(guide, fit)        each chapter's end as a place and a page of the copy
  viewAt(guide, limit)   the X-Ray data for a reader who has passed `limit` (a place of the guide's book)
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local logger = require("koassistant.core.logger")

local StoryGuide = {}

StoryGuide.FORMAT = "bookorbit-story-guide"
StoryGuide.READER = 1 -- the newest `minReader` this code understands
StoryGuide.FOLD = 1 -- the version of the letter rule and the hashes
StoryGuide.MAX_PACKED = 2 * 1024 * 1024
StoryGuide.MAX_UNPACKED = 16 * 1024 * 1024
StoryGuide.MAX_MARKS = 100000
StoryGuide.MAX_SPOTS = 200000
StoryGuide.WINDOW = 60 -- letters under a landmark's fingerprint
StoryGuide.STRETCH = 5 -- landmarks judged together: a stretch is found when one of them is
StoryGuide.FITS = 0.95 -- the share of stretches found from which the text is the copy's
StoryGuide.PARTLY = 0.20 -- under this the copy is another text and nothing is lined up

local floor = math.floor
local TWO32 = 4294967296
local WINDOW = StoryGuide.WINDOW

-- ------------------------------------------------------------------ 32-bit arithmetic
-- LuaJIT has the bit library; a plain Lua 5.3 or later has operators, which LuaJIT cannot parse.
local band, bxor, rshift
do
    local ok, bit = pcall(require, "bit")
    if ok and type(bit) == "table" and bit.bxor then
        band, bxor, rshift = bit.band, bit.bxor, bit.rshift
    else
        local make = loadstring or load -- luacheck: ignore 113
        band = make("return function(a, b) return a & b end")()
        bxor = make("return function(a, b) return a ~ b end")()
        rshift = make("return function(a, n) return (a & 0xffffffff) >> n end")()
    end
end

local function mul32(a, b)
    local a_hi = floor(a / 65536)
    local a_lo = a - a_hi * 65536
    return ((a_hi * b) % 65536 * 65536 + a_lo * b) % TWO32
end

local function mix(h)
    h = bxor(h, rshift(h, 16)) % TWO32
    h = mul32(h, 0x85ebca6b)
    h = bxor(h, rshift(h, 13)) % TWO32
    h = mul32(h, 0xc2b2ae35)
    return bxor(h, rshift(h, 16)) % TWO32
end

local PA, PB = 0x01000193, 0x2c1b3c6d
local mix_a, mix_b = {}, {}
local function letterA(l)
    local v = mix_a[l]
    if not v then
        v = mix((l + 0x9e3779b9) % TWO32)
        mix_a[l] = v
    end
    return v
end
local function letterB(l)
    local v = mix_b[l]
    if not v then
        v = mix((l + 0x7f4a7c15) % TWO32)
        mix_b[l] = v
    end
    return v
end
local function power(p, n)
    local v = 1
    for _i = 1, n do v = mul32(v, p) end
    return v
end
local PA_OUT, PB_OUT = power(PA, WINDOW - 1), power(PB, WINDOW - 1)

-- ------------------------------------------------------------------ letters beyond ASCII
-- The format's rule: a code point that is a letter or a number, decomposed (NFKD), lower case,
-- its letters and numbers kept without combining marks, the low 16 bits of each.
local unicode_ready
local U, parts_buf, bound_buf
local DECOMPOSE_COMPAT = 0x14 -- utf8proc's DECOMPOSE and COMPAT

local function unicodeReady()
    if unicode_ready ~= nil then return unicode_ready end
    unicode_ready = pcall(function()
        local ffi = require("ffi")
        require("ffi/utf8proc_h")
        -- the app's header declares neither of these two
        pcall(ffi.cdef, [[
int utf8proc_category(utf8proc_int32_t);
utf8proc_ssize_t utf8proc_decompose_char(utf8proc_int32_t, utf8proc_int32_t *, utf8proc_ssize_t, int, int *);
]])
        U = ffi.loadlib("utf8proc", "3")
        parts_buf = ffi.new("utf8proc_int32_t[64]")
        bound_buf = ffi.new("int[1]")
        if U.utf8proc_category(65) ~= 1 then error("the category call does not answer") end
    end)
    if not unicode_ready then
        logger.dbg("KOAssistant story guide: no utf8proc here, letters beyond ASCII are left out")
    end
    return unicode_ready
end

--- Whether letters beyond ASCII are folded here (false in a plain Lua: a copy in another script
--- then lines up badly, and a caller says so instead of calling the text another one).
function StoryGuide.foldsUnicode()
    return unicodeReady()
end

local function isLetterOrNumber(category)
    return (category >= 1 and category <= 5) or (category >= 9 and category <= 11)
end

local folded = {} -- code point -> its letters, or false
local function foldCodePoint(cp)
    local known = folded[cp]
    if known ~= nil then return known end
    local out = false
    if unicodeReady() and isLetterOrNumber(U.utf8proc_category(cp)) then
        bound_buf[0] = 0
        local n = tonumber(U.utf8proc_decompose_char(cp, parts_buf, 64, DECOMPOSE_COMPAT, bound_buf))
        out = {}
        for i = 0, (n or 0) - 1 do
            local low = U.utf8proc_tolower(parts_buf[i])
            if isLetterOrNumber(U.utf8proc_category(low)) then
                out[#out + 1] = band(low, 0xffff)
            end
        end
    end
    folded[cp] = out
    return out
end

--- A text's letters, as a list (for tests and small texts; a book goes through a scan).
function StoryGuide.letters(text)
    local out = {}
    local scan = StoryGuide.newScan(nil)
    scan.each = function(l) out[#out + 1] = l end
    scan:feed(text)
    return out
end

-- ------------------------------------------------------------------ the packed lists
local B64 = {}
do
    local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for i = 1, #alphabet do B64[alphabet:byte(i)] = i - 1 end
    B64[45], B64[95] = 62, 63 -- the URL alphabet's two
end
local POW2 = { [0] = 1, 2, 4, 8, 16, 32, 64, 128 }

local function unbase64(text)
    if type(text) ~= "string" then return nil end
    local out, n = {}, 0
    local acc, bits = 0, 0
    for i = 1, #text do
        local v = B64[text:byte(i)]
        if v then
            acc = acc * 64 + v
            bits = bits + 6
            if bits >= 8 then
                bits = bits - 8
                local byte = floor(acc / POW2[bits])
                acc = acc - byte * POW2[bits]
                n = n + 1
                out[n] = byte
            end
        end
    end
    return out, n
end

-- 7 bits a byte, the lowest first, the highest bit set on every byte but the last
local function varint(bytes, i)
    local value, scale = 0, 1
    while true do
        local b = bytes[i]
        if not b then return nil end
        i = i + 1
        if b >= 128 then
            value = value + (b - 128) * scale
            scale = scale * 128
        else
            return value + b * scale, i
        end
    end
end

local function unpackMarks(text)
    local bytes, n = unbase64(text)
    if not bytes then return nil end
    local marks, by_hash = {}, {}
    local i, pos = 1, 0
    while i <= n do
        local delta
        delta, i = varint(bytes, i)
        if not delta or i + 5 > n then return nil end
        pos = pos + delta
        local hash = ((((bytes[i] * 256 + bytes[i + 1]) * 256 + bytes[i + 2]) * 256 + bytes[i + 3]) * 256
            + bytes[i + 4]) * 256 + bytes[i + 5]
        i = i + 6
        local at = #marks + 1
        if at > StoryGuide.MAX_MARKS then return nil end
        marks[at] = { pos = pos, hash = hash }
        -- a fingerprint listed twice can place nothing
        if by_hash[hash] == nil then by_hash[hash] = at else by_hash[hash] = false end
    end
    return marks, by_hash
end

local function unpackSpots(text)
    local bytes, n = unbase64(text)
    if not bytes then return nil end
    local spot_pos, count = {}, 0
    local i, pos = 1, 0
    while i <= n do
        local delta, length
        delta, i = varint(bytes, i)
        if not delta then return nil end
        length, i = varint(bytes, i)
        if not length or i + 6 > n then return nil end
        i = i + 7 -- two hashes of three bytes and the flags: a place is found through the landmarks here
        pos = pos + delta
        if count >= StoryGuide.MAX_SPOTS then return nil end
        spot_pos[count] = pos -- the format counts places from 0
        count = count + 1
    end
    return spot_pos, count
end

-- ------------------------------------------------------------------ a packed file
local zlib_ready
local Z, zffi

local function zlibReady()
    if zlib_ready ~= nil then return zlib_ready end
    zlib_ready = pcall(function()
        zffi = require("ffi")
        pcall(zffi.cdef, [[
typedef struct koa_guide_z_stream {
    const unsigned char *next_in;
    unsigned int avail_in;
    unsigned long total_in;
    unsigned char *next_out;
    unsigned int avail_out;
    unsigned long total_out;
    const char *msg;
    void *state;
    void *zalloc;
    void *zfree;
    void *opaque;
    int data_type;
    unsigned long adler;
    unsigned long reserved;
} koa_guide_z_stream;
const char *zlibVersion(void);
int inflateInit2_(koa_guide_z_stream *, int, const char *, int);
int inflate(koa_guide_z_stream *, int);
int inflateEnd(koa_guide_z_stream *);
]])
        Z = zffi.loadlib("z", 1)
        if Z.zlibVersion() == nil then error("no zlib") end
    end)
    return zlib_ready
end

--- A gzip file's content, never more than `limit` bytes of it.
--- @return string|nil, string|nil reason "no_zlib" | "too_large" | "damaged"
function StoryGuide.gunzip(data, limit)
    if not zlibReady() then return nil, "no_zlib" end
    limit = limit or StoryGuide.MAX_UNPACKED
    local strm = zffi.new("koa_guide_z_stream")
    -- a pointer into the string: `data` is this function's own argument for as long as zlib reads it
    strm.next_in = zffi.cast("const unsigned char *", data)
    strm.avail_in = #data
    -- 15 + 16: a gzip container, whose own check of the content zlib runs at the end
    if Z.inflateInit2_(strm, 31, Z.zlibVersion(), zffi.sizeof("koa_guide_z_stream")) ~= 0 then
        return nil, "damaged"
    end
    local CHUNK = 262144
    local out = zffi.new("unsigned char[?]", CHUNK)
    local parts, total = {}, 0
    local reason
    while true do
        strm.next_out = out
        strm.avail_out = CHUNK
        local rc = Z.inflate(strm, 0)
        local got = CHUNK - strm.avail_out
        if got > 0 then
            total = total + got
            if total > limit then
                reason = "too_large"
                break
            end
            parts[#parts + 1] = zffi.string(out, got)
        end
        if rc == 1 then break end -- the end of the stream, its check passed
        if rc ~= 0 or got == 0 then -- an error, or nothing more to read and no end reached
            reason = "damaged"
            break
        end
    end
    Z.inflateEnd(strm)
    if reason then return nil, reason end
    return table.concat(parts)
end

-- ------------------------------------------------------------------ reading a file
local function text(value)
    if type(value) == "string" then return value end
    return nil
end

local function list(value)
    if type(value) == "table" then return value end
    return {}
end

--- A guide file's bytes as a checked guide.
--- @param bytes string the file as it is on disk (gzip, or plain JSON)
--- @param opts table|nil { decode = a JSON decoder, gunzip = an unpacker } for tests
--- @return table|nil guide
--- @return string|nil reason "unreadable" | "too_large" | "damaged" | "not_a_guide" | "newer" | "no_zlib"
function StoryGuide.read(bytes, opts)
    opts = opts or {}
    if type(bytes) ~= "string" or #bytes < 2 then return nil, "unreadable" end
    local content = bytes
    if bytes:byte(1) == 0x1f and bytes:byte(2) == 0x8b then
        if #bytes > StoryGuide.MAX_PACKED then return nil, "too_large" end
        local unpacked, why = (opts.gunzip or StoryGuide.gunzip)(bytes, StoryGuide.MAX_UNPACKED)
        if not unpacked then return nil, why or "damaged" end
        content = unpacked
    elseif #bytes > StoryGuide.MAX_UNPACKED then
        return nil, "too_large"
    end
    local ok, g = pcall(opts.decode or require("json").decode, content)
    if not ok or type(g) ~= "table" then return nil, "damaged" end
    if g.format ~= StoryGuide.FORMAT then return nil, "not_a_guide" end
    if (tonumber(g.minReader) or 1) > StoryGuide.READER then return nil, "newer" end
    local body, txt, book = g.guide, g.text, g.book
    if type(body) ~= "table" or type(txt) ~= "table" or type(book) ~= "table"
        or type(body.entities) ~= "table" then
        return nil, "damaged"
    end
    if (tonumber(txt.fold) or 1) ~= StoryGuide.FOLD then return nil, "newer" end
    local letters = tonumber(book.letters)
    if not letters or letters < 1 then return nil, "damaged" end
    local marks, mark_of = unpackMarks(txt.marks or "")
    local spot_pos, spots = unpackSpots(txt.spots or "")
    if not marks or not spot_pos then return nil, "damaged" end

    local chapters = {}
    for _i, c in ipairs(list(txt.chapters)) do
        local from, to = type(c) == "table" and tonumber(c.from), type(c) == "table" and tonumber(c.to)
        if from and to and to > from then
            chapters[#chapters + 1] = { title = text(c.title) or "", from = from, to = to }
        end
    end
    table.sort(chapters, function(x, y) return x.from < y.from end)

    local authors = {}
    for _i, a in ipairs(list(book.authors)) do
        if text(a) then authors[#authors + 1] = a end
    end
    local app, models = list(g.app), list(body.models)
    return {
        book = {
            title = text(book.title) or "", authors = authors, language = text(book.language),
            letters = letters, words = tonumber(book.words),
        },
        made = {
            app = text(app.name), app_version = text(app.version),
            careful = text(models.careful), fast = text(models.fast),
            built_on = text(body.builtOn), exported_on = text(g.exportedOn),
            coverage = tonumber(body.coverage),
        },
        entities = body.entities, ties = list(body.ties), summaries = list(body.summaries),
        chapters = chapters,
        marks = marks, mark_of = mark_of, spot_pos = spot_pos, spots = spots,
        fixes = #list(g.fixes),
    }
end

-- ------------------------------------------------------------------ the copy's text
local Scan = {}
Scan.__index = Scan

--- A walk of the copy's text in reading order. Each `feed` takes the next piece (a page, a
--- document) and returns how many letters the copy has had so far, so the caller knows the
--- letters before every page. Nothing of the text is kept: the last sixty letters, and where a
--- landmark of the guide was seen.
function StoryGuide.newScan(guide)
    return setmetatable({
        guide = guide, count = 0, a = 0, b = 0, filled = 0, head = 0, ring = {}, hits = {},
    }, Scan)
end

function Scan:feed(piece)
    if type(piece) ~= "string" or piece == "" then return self.count end
    local mark_of = self.guide and self.guide.mark_of
    local ring, hits, each = self.ring, self.hits, self.each
    local a, b, filled, head, count = self.a, self.b, self.filled, self.head, self.count

    local function push(l)
        count = count + 1
        if each then each(l) end
        if not mark_of then return end
        if filled < WINDOW then
            a = (mul32(a, PA) + letterA(l)) % TWO32
            b = (mul32(b, PB) + letterB(l)) % TWO32
            ring[filled] = l
            filled = filled + 1
            if filled < WINDOW then return end
        else
            local out = ring[head]
            a = (mul32((a - mul32(letterA(out), PA_OUT)) % TWO32, PA) + letterA(l)) % TWO32
            b = (mul32((b - mul32(letterB(out), PB_OUT)) % TWO32, PB) + letterB(l)) % TWO32
            ring[head] = l
            head = head + 1
            if head == WINDOW then head = 0 end
        end
        local mark = mark_of[mix(a) * 65536 + band(mix(b), 0xffff)]
        if mark then
            -- seen twice in the copy, a landmark says nothing about where the copy is
            if hits[mark] == nil then hits[mark] = count - WINDOW else hits[mark] = false end
        end
    end

    local byte = string.byte
    local n = #piece
    local i = 1
    while i <= n do
        local c = byte(piece, i)
        if c < 0x80 then
            if (c >= 97 and c <= 122) or (c >= 48 and c <= 57) then
                push(c)
            elseif c >= 65 and c <= 90 then
                push(c + 32)
            end
            i = i + 1
        else
            local cp, len
            if c >= 0xF0 and i + 3 <= n then
                cp = (c - 0xF0) * 262144 + (byte(piece, i + 1) - 0x80) * 4096
                    + (byte(piece, i + 2) - 0x80) * 64 + (byte(piece, i + 3) - 0x80)
                len = 4
            elseif c >= 0xE0 and c < 0xF0 and i + 2 <= n then
                cp = (c - 0xE0) * 4096 + (byte(piece, i + 1) - 0x80) * 64 + (byte(piece, i + 2) - 0x80)
                len = 3
            elseif c >= 0xC0 and c < 0xE0 and i + 1 <= n then
                cp = (c - 0xC0) * 64 + (byte(piece, i + 1) - 0x80)
                len = 2
            else
                len = 1 -- a stray byte counts for nothing
            end
            if cp and cp >= 0x80 and cp <= 0x10FFFF then
                local f = foldCodePoint(cp)
                if f then
                    for k = 1, #f do push(f[k]) end
                end
            end
            i = i + len
        end
    end

    self.a, self.b, self.filled, self.head, self.count = a, b, filled, head, count
    return count
end

-- The longest run of anchors whose places in the copy rise with their places in the guide: a
-- passage the copy has elsewhere (moved notes, a quoted line) must not bend the map.
local function rising(anchors)
    local n = #anchors
    if n < 2 then return anchors end
    local tails, tail_at, prev = {}, {}, {}
    local len = 0
    for i = 1, n do
        local v = anchors[i].copy
        local lo, hi = 1, len
        while lo <= hi do
            local mid = floor((lo + hi) / 2)
            if tails[mid] < v then lo = mid + 1 else hi = mid - 1 end
        end
        tails[lo], tail_at[lo] = v, i
        prev[i] = lo > 1 and tail_at[lo - 1] or false
        if lo > len then len = lo end
    end
    if len == n then return anchors end
    local out, k = {}, tail_at[len]
    for j = len, 1, -1 do
        out[j] = anchors[k]
        k = prev[k]
    end
    return out
end

--- How the guide lies in the copy that was fed.
--- @return table { letters, guide_letters, anchors = { { guide, copy }, ... }, marks, found,
---   stretches, located, share, fit = "fits" | "partly" | "apart" }
function Scan:finish()
    local guide = self.guide
    local anchors = {}
    for mark, pos in pairs(self.hits) do
        if pos then anchors[#anchors + 1] = { guide = guide.marks[mark].pos, copy = pos, mark = mark } end
    end
    table.sort(anchors, function(x, y) return x.guide < y.guide end)
    anchors = rising(anchors)
    local kept = {}
    for _i, anchor in ipairs(anchors) do kept[anchor.mark] = true end
    local stretches, located = 0, 0
    for first = 1, #guide.marks, StoryGuide.STRETCH do
        stretches = stretches + 1
        for k = first, math.min(first + StoryGuide.STRETCH - 1, #guide.marks) do
            if kept[k] then
                located = located + 1
                break
            end
        end
    end
    local share = stretches > 0 and located / stretches or 0
    -- a chapter none of whose landmarks is in the copy is missing from it, whatever the share
    local chapters, chapters_found = 0, 0
    local at = 1
    for _i, chapter in ipairs(guide.chapters) do
        while guide.marks[at] and guide.marks[at].pos < chapter.from do at = at + 1 end
        local has, hit = false, false
        while guide.marks[at] and guide.marks[at].pos + WINDOW <= chapter.to do
            has = true
            if kept[at] then hit = true end
            at = at + 1
        end
        if has then
            chapters = chapters + 1
            if hit then chapters_found = chapters_found + 1 end
        end
    end
    local fit = "apart"
    if share >= StoryGuide.FITS and chapters_found == chapters then
        fit = "fits"
    elseif share >= StoryGuide.PARTLY then
        fit = "partly"
    end
    return {
        letters = self.count, guide_letters = guide.book.letters, anchors = anchors,
        marks = #guide.marks, found = #anchors, stretches = stretches, located = located,
        share = share, chapters = chapters, chapters_found = chapters_found, fit = fit,
    }
end

--- A place of the guide's book as a place of the copy: through the anchors on both sides of it,
--- the two texts' ends as the outermost points. A copy that is another text has no anchors that
--- count, and the place is its share of the book.
function StoryGuide.mapPosition(fit, pos)
    local total, copy_total = fit.guide_letters, fit.letters
    if total <= 0 then return 0 end
    if pos <= 0 then return 0 end
    if pos >= total then return copy_total end
    local anchors = fit.fit == "apart" and {} or fit.anchors
    local lo, hi = 1, #anchors
    while lo <= hi do -- the last anchor at or before the place
        local mid = floor((lo + hi) / 2)
        if anchors[mid].guide <= pos then lo = mid + 1 else hi = mid - 1 end
    end
    local g0, c0, g1, c1 = 0, 0, total, copy_total
    if hi >= 1 then g0, c0 = anchors[hi].guide, anchors[hi].copy end
    if hi + 1 <= #anchors then g1, c1 = anchors[hi + 1].guide, anchors[hi + 1].copy end
    if g1 <= g0 or c1 < c0 then return c0 end
    return floor(c0 + (pos - g0) * (c1 - c0) / (g1 - g0))
end

--- The first page that starts at or after a place of the copy: from that page on, a reader has
--- passed the place. `before[p]` = the copy's letters before page p (what `feed` returned when
--- page p - 1 had been fed; 0 for page 1). nil when no page starts that late (the place is on
--- the last page).
function StoryGuide.pageOf(before, pos)
    local lo, hi = 1, #before
    local found
    while lo <= hi do
        local mid = floor((lo + hi) / 2)
        if before[mid] >= pos then
            found = mid
            hi = mid - 1
        else
            lo = mid + 1
        end
    end
    return found
end

--- The places where what a guide may show changes: its chapters' ends, in order.
--- @return table { { index, title, to (a place of the guide's book), share }, ... }
function StoryGuide.chapterEnds(guide)
    local out = {}
    for i, c in ipairs(guide.chapters) do
        out[i] = { index = i, title = c.title, to = c.to, share = c.to / guide.book.letters }
    end
    return out
end

--- A guide lined up with a copy that is read page by page.
--- @param guide table from `read`
--- @param pages number the copy's pages
--- @param text_of function(page) → the text from that page's start to the next page's start
--- @return table what `scan:finish()` gives, with `pages` and `before` (before[p] = the copy's
---   letters before page p, for p = 1 .. pages + 1: the last one is the whole copy)
function StoryGuide.lineUp(guide, pages, text_of)
    local scan = StoryGuide.newScan(guide)
    local before = { 0 }
    for page = 1, pages do before[page + 1] = scan:feed(text_of(page)) end
    local fit = scan:finish()
    fit.pages, fit.before = pages, before
    return fit
end

--- Where each chapter of the guide ends in the copy, and the first page from which a reader has
--- passed it. A chapter that ends inside a page is passed from the NEXT page on (never early: a
--- book whose chapters run on without a page break shows a chapter's lines one page turn after
--- its last sentence).
--- @param fit table from `lineUp`
--- @return table { { index, title, to, share, pos (a place of the copy), page (nil: no page
---   starts that late, the chapter ends with the book), exact (the page starts right there) }, ... }
function StoryGuide.chapterPages(guide, fit)
    local out = StoryGuide.chapterEnds(guide)
    for _i, chapter in ipairs(out) do
        local pos = StoryGuide.mapPosition(fit, chapter.to)
        local page = StoryGuide.pageOf(fit.before, pos)
        if page and page > fit.pages then page = nil end
        chapter.pos, chapter.page = pos, page
        chapter.exact = page ~= nil and fit.before[page] == pos
    end
    return out
end

-- ------------------------------------------------------------------ the view at a place
local function chapterTitle(guide, pos)
    for i, c in ipairs(guide.chapters) do
        if pos > c.from and pos <= c.to then
            if c.title ~= "" then return c.title, i end
            return T(_("Chapter %1"), i), i
        end
    end
    return nil
end

--- What a reader who has passed `limit` may see, as X-Ray data (the fiction shape). The
--- format's own rules: an entity once one of its names is passed, under the names passed, with
--- its last line and its last longer description; an entry that turns out to be another one is
--- its own entry until the place where the book says so; a tie from the first passage that
--- states it; the summaries of what was read.
--- Entries with nothing written about them yet are left out (most of a guide's entities are a
--- bare name).
--- @param guide table from `read`
--- @param limit number|nil a place of the guide's book (a chapter's end); nil = the whole guide
--- @return table data, table counts { people, places, terms, summaries, listed, named }
function StoryGuide.viewAt(guide, limit)
    limit = limit or math.huge
    local spot_pos = guide.spot_pos
    local function passed(spot)
        local pos = type(spot) == "number" and spot_pos[spot]
        return pos ~= nil and pos ~= false and pos <= limit
    end
    local function lastPassed(items)
        local best, best_pos = "", -1
        for _i, item in ipairs(list(items)) do
            if type(item) == "table" and text(item.text) and passed(item.through) then
                local pos = spot_pos[item.through]
                if pos >= best_pos then best, best_pos = item.text, pos end
            end
        end
        return best
    end
    -- how much a guide has written about something up to here (its lines and profiles)
    local function passedCount(items)
        local n = 0
        for _i, item in ipairs(list(items)) do
            if type(item) == "table" and text(item.text) and passed(item.through) then n = n + 1 end
        end
        return n
    end
    -- the names of an entity or of an entry joined to one, in the order the book uses them
    local function facts(e)
        local names, seen = {}, {}
        for _i, name in ipairs(list(e.names)) do
            if type(name) == "table" and text(name.text) and name.text ~= "" and passed(name.at)
                and not seen[name.text] then
                seen[name.text] = true
                names[#names + 1] = { text = name.text, pos = spot_pos[name.at] }
            end
        end
        if #names == 0 then return nil end
        return { names = names, line = lastPassed(e.lines), profile = lastPassed(e.profiles),
            said = passedCount(e.lines) + passedCount(e.profiles) }
    end

    local entries, by_key = {}, {}
    local named = 0
    for _i, e in ipairs(guide.entities) do
        if type(e) == "table" then
            local own = facts(e)
            local entry = own and { kind = e.kind, wanted = text(e.name), names = own.names,
                line = own.line, profile = own.profile, said = own.said, ties = {} }
            local apart = {}
            for _j, join in ipairs(list(e.joins)) do
                if type(join) == "table" then
                    local jf = facts(join)
                    if jf and passed(join.at) then
                        entry = entry or { kind = e.kind, wanted = text(e.name), names = {},
                            line = "", profile = "", said = 0, ties = {} }
                        entry.said = entry.said + jf.said
                        for _k, name in ipairs(jf.names) do entry.names[#entry.names + 1] = name end
                        if entry.line == "" then entry.line = jf.line end
                        if entry.profile == "" then entry.profile = jf.profile end
                        if text(join.key) then by_key[join.key] = entry end
                    elseif jf then
                        local alone = { kind = e.kind, wanted = text(join.name), names = jf.names,
                            line = jf.line, profile = jf.profile, said = jf.said, ties = {} }
                        apart[#apart + 1] = alone
                        if text(join.key) then by_key[join.key] = alone end
                    end
                end
            end
            if entry then
                entries[#entries + 1] = entry
                if text(e.key) then by_key[e.key] = entry end
            end
            for _j, alone in ipairs(apart) do entries[#entries + 1] = alone end
        end
    end

    -- the name an entry goes by: its own once the book has used it, till then the first one used
    for _i, entry in ipairs(entries) do
        named = named + 1
        -- by where the book first uses them; names of one place keep the file's order
        for at, name in ipairs(entry.names) do name.order = at end
        table.sort(entry.names, function(x, y)
            if x.pos ~= y.pos then return x.pos < y.pos end
            return x.order < y.order
        end)
        local seen = {}
        local unique = {}
        for _j, name in ipairs(entry.names) do
            if not seen[name.text] then
                seen[name.text] = true
                unique[#unique + 1] = name.text
            end
        end
        entry.name = (entry.wanted and seen[entry.wanted]) and entry.wanted or unique[1]
        entry.aliases = {}
        for _j, name in ipairs(unique) do
            if name ~= entry.name then entry.aliases[#entry.aliases + 1] = name end
        end
    end

    for _i, tie in ipairs(guide.ties) do
        if type(tie) == "table" and type(tie.quotes) == "table" and passed(tie.quotes[1]) then
            local a, b = by_key[tie.a], by_key[tie.b]
            local label = text(tie.label)
            if (not label or label == "") and text(tie.type) then label = tie.type:gsub("_", " ") end
            if a and b and a ~= b and label and label ~= "" then
                local on_a = a.ties
                local for_a = b.name .. " (" .. label .. ")"
                local for_b = a.name .. " (" .. label .. " " .. b.name .. ")"
                if not on_a[for_a] then
                    on_a[for_a] = true
                    on_a[#on_a + 1] = for_a
                end
                if not b.ties[for_b] then
                    b.ties[for_b] = true
                    b.ties[#b.ties + 1] = for_b
                end
            end
        end
    end

    local characters, locations, lexicon = {}, {}, {}
    for _i, entry in ipairs(entries) do
        local description = entry.line
        if entry.profile ~= "" then
            description = description ~= "" and (description .. "\n\n" .. entry.profile) or entry.profile
        end
        if description ~= "" then
            local ties = {}
            for k = 1, #entry.ties do ties[k] = entry.ties[k] end
            local aliases = #entry.aliases > 0 and entry.aliases or nil
            local weight = (entry.said or 0) + #ties
            if entry.kind == "character" or entry.kind == "group" then
                characters[#characters + 1] = { name = entry.name, aliases = aliases, role = "",
                    description = description, connections = #ties > 0 and ties or nil, _weight = weight }
            elseif entry.kind == "place" then
                locations[#locations + 1] = { name = entry.name, aliases = aliases,
                    description = description, references = #ties > 0 and ties or nil, _weight = weight }
            else -- an object, an idea, an event, a kind this code does not know: a term
                lexicon[#lexicon + 1] = { term = entry.name, aliases = aliases, definition = description,
                    _weight = weight }
            end
        end
    end
    -- Whoever the guide says most about so far comes first: the lines and profiles written up
    -- to here and the ties known by here, counted from what this reader may see alone. A guide
    -- lists its entries as the book first names them, which puts the people of an edition's
    -- opening pages (an editor, an illustrator) before everybody. Among equals, the book's order.
    local function mostSaidFirst(listed)
        for at, item in ipairs(listed) do item._at = at end
        table.sort(listed, function(x, y)
            if x._weight ~= y._weight then return x._weight > y._weight end
            return x._at < y._at
        end)
        for _i, item in ipairs(listed) do item._at, item._weight = nil, nil end
    end
    mostSaidFirst(characters)
    mostSaidFirst(locations)
    mostSaidFirst(lexicon)

    local timeline, parts = {}, {}
    for _i, summary in ipairs(guide.summaries) do
        if type(summary) == "table" and text(summary.text) and passed(summary.through) then
            local title, chapter = chapterTitle(guide, spot_pos[summary.through])
            title = title or T(_("Part %1"), #timeline + 1)
            if chapter then
                parts[chapter] = (parts[chapter] or 0) + 1
                if parts[chapter] > 1 then title = T(_("%1 (part %2)"), title, parts[chapter]) end
            end
            timeline[#timeline + 1] = { event = title, significance = summary.text }
        end
    end

    local data = { type = "fiction" }
    if #characters > 0 then data.characters = characters end
    if #locations > 0 then data.locations = locations end
    if #lexicon > 0 then data.lexicon = lexicon end
    if #timeline > 0 then data.timeline = timeline end
    return data, {
        people = #characters, places = #locations, terms = #lexicon, summaries = #timeline,
        listed = #characters + #locations + #lexicon, named = named,
    }
end

--- What the import message says about a file: whose book, who built the guide, how much it holds.
function StoryGuide.describe(guide)
    local _data, counts = StoryGuide.viewAt(guide, nil)
    return {
        title = guide.book.title, authors = guide.book.authors, language = guide.book.language,
        app = guide.made.app, app_version = guide.made.app_version,
        careful = guide.made.careful, fast = guide.made.fast, built_on = guide.made.built_on,
        coverage = guide.made.coverage, chapters = #guide.chapters, fixes = guide.fixes,
        people = counts.people, places = counts.places, terms = counts.terms,
        summaries = counts.summaries, named = counts.named,
    }
end

-- for tests
StoryGuide._mix = mix
StoryGuide._unbase64 = unbase64

return StoryGuide
