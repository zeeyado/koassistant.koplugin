--[[--
Per-book X-Ray name index (docs/xray_marks_freeze_plan.md, round 4): where
every X-Ray name form occurs in the book, page by page, at one layout. One
pass reads every page's text once and finds every form with the one text
matcher (XrayParser.matchNormalize + _collectMatchSpans), in a background
process niced below the reader; Mentions by Chapter, the Mentions view and
the marks' spacing read the result instead of searching the whole book.

Keyed by FORM (a normalized name or alias), not by X-Ray: the main X-Ray,
its checkpoints, section X-Rays, carried and group names share forms, and
versions get archived and swapped. A form nobody asks for any more is simply
not read; new forms are found by one pass for all of them together; a
layout change (font, size, margins, spacing, rotation) renumbers the pages,
so that layout gets its own entry, found again in the background. Four
layouts are kept (portrait and landscape readers flip between them, and a
book read on two devices brings the other device's layouts by sync, B505). A
PDF or a DjVu has one: its pages stay as they are.

File <sidecar>/koassistant_xray_index.lua:
  { version = VERSION, layouts = { { stamp = "<rendering hash>:<pages>:<size>",
    forms = { [form] = "<page delta>:<offset>.<offset>m<caps>us,..." },
    heads = "<page delta>:<line>.<line>,..." }, ... } }
Offsets are byte starts in that page's normalized text, so an entity's
occurrences (union of its forms, minus containment) are exact at query time,
the same rule as XrayParser.occurrencesIn. "m<caps>" after an offset is that
occurrence's XrayParser.capsMask (which of its words start with a capital),
written only when not every word does, so a name set to capitals only
(B533 S2) is counted at query time without a new pass; "u" marks an
occurrence written in capitals and "s" one that starts a sentence, so the
automatic capitals (S3: autoCaps) read how the book writes a name with no
new pass either. "heads" is of a PDF or a DjVu alone: the printed lines of
each page that stand around its text, its title, its number, an address up
the margin (FixedPage.eachBody). They are no part of the text the offsets
count in, so whoever reads such a page again leaves them out too (pageText,
pagePieces).
]]

local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")
local lfs = require("libs/libkoreader-lfs")
local FixedPage = require("koassistant.request.fixed_page")
local RightToLeft = require("koassistant.request.right_to_left")
local XrayParser = require("koassistant.xray.xray_parser")
local _ = require("koassistant.core.gettext")

local XrayIndex = {}

XrayIndex.FILE = "koassistant_xray_index.lua"
-- Bumped whenever the matcher finds different spans for the same form, so
-- a stored index is found again (2: Arabic matches start a word, B339;
-- 3: each occurrence's capitals, B533 S2; 4: written in capitals, a
-- sentence start, B533 S3; 5: typeset apostrophes and hyphens folded to
-- the typed ones, B596; 6: the word boundary applies to Vietnamese, the
-- Indic scripts and Hebrew, the sweep of 2026-11-06; 7: Russian names
-- are found in every case, word_forms.lua)
local VERSION = 7
local MAX_LAYOUTS = 4
-- A background request waits this long (debounced) before its pass starts:
-- the book's own opening work and the first page turns go first
local START_DELAY_S = 5
local POLL_S = 1
-- A section's own span is read in process up to this many pages (a fraction
-- of a second on an e-reader); longer ranges go through a subprocess. A page
-- of a PDF takes some ten times as long
XrayIndex.IN_PROCESS_PAGES = 120
XrayIndex.IN_PROCESS_FIXED_PAGES = 10

-- path -> { data = table|false, stamp } (false = no file). Only this module
-- writes the file on this device, so the memo answers reads once loaded; a
-- store checks the stamp first, since a sync tool can bring another device's
-- layouts meanwhile (B505)
local loaded = {}

-- The file as it is on disk now: time, size and inode (a file a sync tool
-- replaced in the same second at the same size still has another inode)
local function fileStamp(path)
    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then return "none" end
    return tostring(attr.modification) .. ":" .. tostring(attr.size) .. ":" .. tostring(attr.ino)
end
-- The pending request for the open book: { file, ui, forms = set, listeners }
local pending = nil
-- The one background pass: { file, stamp, forms = set, pid, read_fd, cancelled }
local running = nil
-- The book a foreground pass (buildNow) is reading: no background pass
-- starts meanwhile
local foreground = nil

-- A document whose pages are the file's own: a PDF, a DjVu
local function isFixed(document)
    return document.info ~= nil and document.info.has_pages == true
end

--- Whether the words of a document's pages can be read: a book KOReader lays
--- out, a PDF, a DjVu.
function XrayIndex.supported(document)
    return type(document) == "table" and (isFixed(document) or document.getPageXPointer ~= nil)
end

--- How many pages of a document are read in the app itself, before a process
--- of its own reads them.
function XrayIndex.pagesInProcess(document)
    return isFixed(document) and XrayIndex.IN_PROCESS_FIXED_PAGES or XrayIndex.IN_PROCESS_PAGES
end

--- The layout this index entry belongs to, or nil while the layout is still
--- settling (KOReader re-rendering after a font or margin change: page
--- numbers are still moving).
function XrayIndex.stamp(ui)
    local doc = ui and ui.document
    if not XrayIndex.supported(doc) then return nil end
    local hash
    if isFixed(doc) then
        -- What a page says hangs on how it is read, on the switch that puts lines from the right right,
        -- and in a text without pages, which KOReader's PDF engine lays out, on the font size
        hash = "fixed" .. FixedPage.READS .. "/"
            .. tostring(doc.is_reflowable and doc.reflowable_font_size or RightToLeft.reads(doc) and "+" or "")
    else
        if ui.rolling and ui.rolling.rendering_state ~= nil then return nil end
        if doc.isRerenderingDelayed then
            local ok, delayed = pcall(doc.isRerenderingDelayed, doc)
            if ok and delayed then return nil end
        end
        local ok, got = pcall(doc.getDocumentRenderingHash, doc, true)
        if not ok or not got or got == 0 then return nil end
        hash = got
    end
    local pages = doc.info and doc.info.number_of_pages
    if not pages or pages < 1 then return nil end
    local size = doc.file and lfs.attributes(doc.file, "size") or 0
    return string.format("%s:%s:%s", tostring(hash), tostring(pages), tostring(size))
end

function XrayIndex.path(file)
    if type(file) ~= "string" or file == "" or file:match("^__") then return nil end
    local ok, DocSettings = pcall(require, "docsettings")
    if not ok or not DocSettings then return nil end
    local ok_dir, dir = pcall(DocSettings.getSidecarDir, DocSettings, file)
    if not ok_dir or type(dir) ~= "string" or dir == "" then return nil end
    return dir .. "/" .. XrayIndex.FILE
end

--- The book's index table, or nil when it has none (memoized; this module is
--- the only writer).
function XrayIndex.load(file)
    local path = XrayIndex.path(file)
    if not path then return nil end
    local hit = loaded[path]
    if hit then return hit.data or nil end
    local data = false
    if lfs.attributes(path, "mode") == "file"
        or require("koassistant.storage.storage_registry").migrateSidecarFile(file, path, XrayIndex.FILE) then
        local fn = loadfile(path)
        if fn then
            -- Data only: no globals (setfenv is LuaJIT/5.1; the unit tests run 5.4)
            if setfenv then setfenv(fn, {}) end
            local ok, res = pcall(fn)
            if ok and type(res) == "table" and res.version == VERSION
                    and type(res.layouts) == "table" then
                data = res
            elseif ok and type(res) == "table" and type(res.version) == "number" then
                logger.dbg("KOAssistant XrayIndex: index from matcher version", res.version,
                    "- indexing the book again")
            else
                logger.warn("KOAssistant XrayIndex: unreadable index file, starting over")
            end
        end
    end
    loaded[path] = { data = data, stamp = fileStamp(path) }
    return data or nil
end

--- The stored layout for this stamp, or nil.
function XrayIndex.layout(file, stamp)
    if not stamp then return nil end
    local data = XrayIndex.load(file)
    if not data then return nil end
    for _i, l in ipairs(data.layouts) do
        if l.stamp == stamp and type(l.forms) == "table" then return l end
    end
    return nil
end

--- The stored layouts of the book file as it is now: a stamp ends with the
--- file's size (XrayIndex.stamp), and every layout of that file reads the
--- same text; one from an earlier version of the file (replaced, generated
--- again) reads another text and is left out.
function XrayIndex.currentLayouts(file)
    local out = {}
    local data = XrayIndex.load(file)
    local size = data and lfs.attributes(file, "size")
    if not size then return out end
    local tail = ":" .. tostring(size)
    for _i, l in ipairs(data.layouts) do
        if type(l.stamp) == "string" and type(l.forms) == "table" and l.stamp:sub(-#tail) == tail then
            out[#out + 1] = l
        end
    end
    return out
end

--- Among `layouts` (one layout, or a list newest first as currentLayouts
--- gives them) the first holding every form of `forms`, or nil. New forms
--- are stored in the layout in use only, so a name indexed after a font or
--- orientation change is held by the newest layout alone: each name is
--- judged on a layout that has it, never on the one with the most forms
--- (B597).
function XrayIndex.layoutHolding(layouts, forms)
    if type(layouts) ~= "table" then return nil end
    if type(layouts.forms) == "table" then layouts = { layouts } end
    for _i, layout in ipairs(layouts) do
        if type(layout) == "table" and type(layout.forms) == "table" and #XrayIndex.missing(layout, forms) == 0 then
            return layout
        end
    end
    return nil
end

--- Forms of `forms` (array or set) the layout does not hold.
function XrayIndex.missing(layout, forms)
    local out = {}
    local held = layout and layout.forms or {}
    if forms[1] ~= nil then
        for _i, f in ipairs(forms) do
            if held[f] == nil then out[#out + 1] = f end
        end
    else
        for f in pairs(forms) do
            if held[f] == nil then out[#out + 1] = f end
        end
    end
    return out
end

local function serialize(data)
    local out = { "return {\n  version = ", tostring(data.version), ",\n  layouts = {\n" }
    for _i, l in ipairs(data.layouts) do
        out[#out + 1] = "    {\n      stamp = " .. string.format("%q", l.stamp) .. ",\n"
        if l.heads then out[#out + 1] = "      heads = " .. string.format("%q", l.heads) .. ",\n" end
        out[#out + 1] = "      forms = {\n"
        local keys = {}
        for k in pairs(l.forms) do keys[#keys + 1] = k end
        table.sort(keys)
        for _j, k in ipairs(keys) do
            out[#out + 1] = "        [" .. string.format("%q", k) .. "] = "
                .. string.format("%q", l.forms[k]) .. ",\n"
        end
        out[#out + 1] = "      },\n    },\n"
    end
    out[#out + 1] = "  },\n}\n"
    return table.concat(out)
end

--- Merge a pass's results into the stored layout for `stamp` (created when
--- new, moved to the front; the oldest beyond MAX_LAYOUTS drops) and write.
--- @param results table scan's forms
--- @param heads string|nil scan's running heads
--- @return table|nil the stored layout
function XrayIndex.store(file, stamp, results, heads)
    local path = XrayIndex.path(file)
    if not (path and stamp and type(results) == "table") then return nil end
    -- Changed on disk since it was read (another device's layouts arrived by
    -- sync): read it again, so this write keeps them
    local hit = loaded[path]
    if hit and hit.stamp ~= fileStamp(path) then loaded[path] = nil end
    local data = XrayIndex.load(file) or { version = VERSION, layouts = {} }
    local target
    for i, l in ipairs(data.layouts) do
        if l.stamp == stamp then
            target = table.remove(data.layouts, i)
            break
        end
    end
    target = target or { stamp = stamp, forms = {} }
    for form, enc in pairs(results) do
        if type(form) == "string" and type(enc) == "string" then target.forms[form] = enc end
    end
    target.heads = heads or target.heads
    target._decoded, target._heads = nil, nil
    table.insert(data.layouts, 1, target)
    while #data.layouts > MAX_LAYOUTS do table.remove(data.layouts) end
    local dir = path:match("(.*)/")
    if dir and lfs.attributes(dir, "mode") ~= "directory" then
        pcall(function() require("util").makePath(dir) end)
    end
    -- The merged data is the truth for this session even when the write
    -- fails (read-only storage): otherwise every pass would find the same
    -- forms missing and start over
    loaded[path] = { data = data, stamp = fileStamp(path) }
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then
        logger.warn("KOAssistant XrayIndex: cannot write", tmp)
        return target
    end
    f:write(serialize(data))
    f:close()
    local ok, err = os.rename(tmp, path)
    if not ok then
        logger.warn("KOAssistant XrayIndex: cannot replace index file:", err)
        os.remove(tmp)
    else
        loaded[path].stamp = fileStamp(path)
    end
    return target
end

-- ── The pass ─────────────────────────────────────────────────────────────

-- ASCII forms get a key word (their longest) so a page is only searched for
-- them when that word is on it: one word set per page instead of one scan
-- per form. Worth it once there are many forms.
local KEYED_MIN_FORMS = 16

local function formKey(form)
    if form:find("[\128-\255]") then return nil end
    local best
    for w in form:gmatch("%w+") do
        if not best or #w > #best then best = w end
    end
    return best
end

--- Where each paragraph of a page starts in its normalized text (B533 S3):
--- crengine separates paragraphs with "\n", which matchNormalize folds into
--- a space, so each line is normalized on its own and the lengths added up
--- the way the whole text folds (a run of spaces across a break is one
--- space). nil when the sum misses the whole: that page's paragraphs are
--- then unknown. Pure.
--- @param text string the page's text
--- @param norm_len number #XrayParser.matchNormalize(text)
--- @return table|nil ascending byte offsets
function XrayIndex.paragraphStarts(text, norm_len)
    local starts, len, space, first = {}, 0, false, true
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        -- the break itself is a space in the folded text
        if not first and not space then
            len = len + 1
            space = true
        end
        first = false
        local n = XrayParser.matchNormalize(line)
        if space and n:sub(1, 1) == " " then n = n:sub(2) end
        if n ~= "" then
            starts[#starts + 1] = len + 1
            len = len + #n
            space = n:sub(-1) == " "
        end
    end
    if len ~= norm_len then return nil end
    return starts
end

-- Every page of [first, last] in turn: fn(page, its text, the printed lines
-- that are no part of it)
local function eachPage(document, first, last, fn)
    if isFixed(document) then return FixedPage.eachBody(document, first, last, fn) end
    local total = document.info and document.info.number_of_pages or 0
    local ContextExtractor = require("koassistant.request.context_extractor")
    local xp = ContextExtractor.pageXPointer(document, first)
    for p = first, last do
        local nxp = ContextExtractor.pageXPointer(document, p + 1)
        -- (none after the last page, and none for a page with nothing on it, B878:
        -- this page then reads on to the next start there is, or to the book's end)
        local to = xp and (nxp or ContextExtractor.rangeEndXPointer(document, p, total))
        fn(p, to and to ~= xp and document:getTextFromXPointers(xp, to) or "")
        xp = nxp
    end
end

--- One pass over pages [first, last]: each page's text, normalized once,
--- every form's occurrences recorded. Pure against the document (runs in the
--- background child, in a Trapper subprocess, or in process for a span).
--- @return table { [form] = encoded } for every requested form ("" = none)
--- @return string|nil of a PDF or a DjVu, the lines printed around the text
function XrayIndex.scan(document, forms, first, last)
    local total = document.info and document.info.number_of_pages or 0
    first = math.max(1, first or 1)
    last = math.min(total, last or total)
    local keyed, unkeyed = {}, {}
    if #forms >= KEYED_MIN_FORMS then
        for _i, f in ipairs(forms) do
            local k = formKey(f)
            if k then keyed[#keyed + 1] = { f, k } else unkeyed[#unkeyed + 1] = f end
        end
    else
        unkeyed = forms
    end
    local enc, lastp = {}, {}
    -- The page's text with its capitals, and where its paragraphs start, read
    -- once a form is found on it
    local text, norm, keep, starts
    local all_caps = {}
    local function initial(s)
        if starts == nil then starts = XrayIndex.paragraphStarts(text, #norm) or false end
        local from = 1
        for _i, st in ipairs(starts or {}) do
            if st > s then break end
            from = st
        end
        -- the words before it in its paragraph (the last few are enough)
        return XrayParser.startsSentence(keep:sub(math.max(from, s - 64), s - 1))
    end
    local function capsSuffix(f, sp)
        keep = keep or XrayParser.alignedKeepCase(text, norm)
        local seg = keep:sub(sp[1], sp[2])
        local out = ""
        -- Bytes the fold changed in length: unreadable, counted capitalized
        if XrayParser.foldCase(seg) == norm:sub(sp[1], sp[2]) then
            local m = XrayParser.capsMask(seg)
            local full = all_caps[f]
            if not full then
                local n = 0
                for _w in f:gmatch("[^ ]+") do n = n + 1 end
                full = 2 ^ n - 1
                all_caps[f] = full
            end
            if m ~= full then out = "m" .. m end
            if XrayParser.allCaps(seg) then out = out .. "u" end
        end
        if initial(sp[1]) then out = out .. "s" end
        return out
    end
    local function record(f, p, spans)
        local offs = {}
        for k, sp in ipairs(spans) do offs[k] = sp[1] .. capsSuffix(f, sp) end
        local list = enc[f]
        if not list then
            list = {}
            enc[f] = list
        end
        list[#list + 1] = (p - (lastp[f] or 0)) .. ":" .. table.concat(offs, ".")
        lastp[f] = p
    end
    local heads, last_head = {}, 0
    eachPage(document, first, last, function(p, page_text, left_out)
        if left_out then
            heads[#heads + 1] = (p - last_head) .. ":" .. table.concat(left_out, ".")
            last_head = p
        end
        if page_text == "" then return end
        text, keep, starts = page_text, nil, nil
        norm = XrayParser.matchNormalize(text)
        if #keyed > 0 then
            local words = {}
            for w in norm:gmatch("%w+") do words[w] = true end
            for _i, kf in ipairs(keyed) do
                if words[kf[2]] then
                    local spans = XrayParser._collectMatchSpans(norm, kf[1])
                    if #spans > 0 then record(kf[1], p, spans) end
                end
            end
        end
        for _i, f in ipairs(unkeyed) do
            local spans = XrayParser._collectMatchSpans(norm, f)
            if #spans > 0 then record(f, p, spans) end
        end
    end)
    local out = {}
    for _i, f in ipairs(forms) do
        out[f] = enc[f] and table.concat(enc[f], ",") or ""
    end
    return out, isFixed(document) and table.concat(heads, ",") or nil
end

-- ── A page read again ────────────────────────────────────────────────────

-- The printed lines of a page the index left out (nil: none, or a book
-- KOReader lays out)
local function leftOut(layout, page)
    if not (layout and layout.heads) then return nil end
    local memo = layout._heads
    if not memo then
        memo = {}
        local p = 0
        for d, list in layout.heads:gmatch("(%d+):([%d%.]+)") do
            p = p + tonumber(d)
            memo[p] = {}
            for n in list:gmatch("%d+") do table.insert(memo[p], tonumber(n)) end
        end
        layout._heads = memo
    end
    return memo[page]
end

--- One page's text, the very text the index counts its offsets in.
--- @param layout table|nil the layout that holds the page
--- @return string
function XrayIndex.pageText(document, page, layout)
    if isFixed(document) then
        local ok, text = pcall(FixedPage.text, document, page, leftOut(layout, page))
        return ok and text or ""
    end
    return require("koassistant.request.context_extractor").rangeText(document, page, page)
end

--- The words of a page of a PDF or a DjVu with their places: pageWords for
--- such a document.
--- @return table pieces { text, word, range } (FixedPage.pieces; range as walkRun sets it)
--- @return string norm the page's text as the matcher reads it
function XrayIndex.pagePieces(document, page, layout)
    local ok, pieces = pcall(FixedPage.pieces, document, page, leftOut(layout, page))
    pieces = ok and pieces or {}
    local norm, ranges = XrayParser.normalizePieces(pieces)
    for i, piece in ipairs(pieces) do piece.range = ranges[i] end
    return pieces, norm
end

-- ── Queries ──────────────────────────────────────────────────────────────

--- A form's stored occurrences: { pages = ascending, offs = { [page] = {...} },
--- caps = { [page] = { [k] = capsMask } } for the occurrences not every word
--- of which starts with a capital, flags = { [page] = { [k] = "u"|"s"|"us" } }
--- (written in capitals, a sentence start) } (memoized on the layout), or
--- nil when the form is not indexed.
function XrayIndex.decode(layout, form)
    local memo = layout._decoded
    if not memo then
        memo = {}
        layout._decoded = memo
    end
    local hit = memo[form]
    if hit then return hit end
    local enc = layout.forms[form]
    if type(enc) ~= "string" then return nil end
    local pages, offs, caps, flags = {}, {}, {}, {}
    local page = 0
    for d, list in enc:gmatch("(%d+):([%d%.msu]+)") do
        page = page + tonumber(d)
        pages[#pages + 1] = page
        local o = {}
        for entry in list:gmatch("[^%.]+") do
            local n, m, f = entry:match("^(%d+)m?(%d*)([us]*)$")
            if n then
                o[#o + 1] = tonumber(n)
                if m ~= "" then
                    caps[page] = caps[page] or {}
                    caps[page][#o] = tonumber(m)
                end
                if f ~= "" then
                    flags[page] = flags[page] or {}
                    flags[page][#o] = f
                end
            end
        end
        offs[page] = o
    end
    hit = { pages = pages, offs = offs, caps = caps, flags = flags }
    memo[form] = hit
    return hit
end

--- Does the layout hold every form of this entity (and its containing forms)?
function XrayIndex.covers(layout, set, handles)
    if not (layout and set) then return false end
    for _i, f in ipairs(set.all) do
        if layout.forms[f] == nil then return false end
    end
    for _i, h in ipairs(handles or {}) do
        if layout.forms[h] == nil then return false end
    end
    return true
end

-- Occurrence count of one entity on one page from stored offsets: the union
-- and containment rule of XrayParser.occurrencesIn, and a form of a name set
-- to capitals only counted where the occurrence has its capitals (B533 S2)
local function countOnPage(layout, set, handles, p)
    local spans = {}
    for _i, f in ipairs(set.all) do
        local d = XrayIndex.decode(layout, f)
        local list = d and d.offs[p]
        if list then
            local req = set.caps and set.caps[f]
            local masks = req and d.caps[p]
            for k, o in ipairs(list) do
                local m = masks and masks[k]
                if not m or XrayParser.capsPass(m, req) then
                    spans[#spans + 1] = { o, o + #f - 1, f }
                end
            end
        end
    end
    if #spans == 0 then return 0 end
    if handles and #handles > 0 then
        local ex = {}
        for _i, h in ipairs(handles) do
            local d = XrayIndex.decode(layout, h)
            local list = d and d.offs[p]
            if list then
                for _k, o in ipairs(list) do ex[#ex + 1] = { o, o + #h - 1 } end
            end
        end
        if #ex > 0 then
            local kept = {}
            for _i, sp in ipairs(spans) do
                local inside = false
                for _k, x in ipairs(ex) do
                    if sp[1] >= x[1] and sp[2] <= x[2] then
                        inside = true
                        break
                    end
                end
                if not inside then kept[#kept + 1] = sp end
            end
            spans = kept
        end
    end
    return #XrayParser.mergeSpans(spans)
end

--- One entity's occurrences per page within [first, last] (both optional).
--- @return table|nil { [page] = count } (nil: a form is not indexed), number total
function XrayIndex.entityPages(layout, set, handles, first, last)
    if not XrayIndex.covers(layout, set, handles) then return nil, 0 end
    local candidates = {}
    for _i, f in ipairs(set.all) do
        for _k, p in ipairs(XrayIndex.decode(layout, f).pages) do
            if (not first or p >= first) and (not last or p <= last) then
                candidates[p] = true
            end
        end
    end
    local counts, total = {}, 0
    for p in pairs(candidates) do
        local n = countOnPage(layout, set, handles, p)
        if n > 0 then
            counts[p] = n
            total = total + n
        end
    end
    return counts, total
end

--- The first and the last page one entity is written on within [first, last]
--- (both optional): what an entry page's "First appears" and "Last seen" read
--- (B748). The candidate pages are walked from both ends, so a name on
--- hundreds of pages costs two page counts, not hundreds.
--- @return number|nil first_page, number|nil last_page, boolean indexed
---   (false: a form is not in this layout; true with nil pages: never written
---   in that range)
function XrayIndex.firstLast(layout, set, handles, first, last)
    if not XrayIndex.covers(layout, set, handles) then return nil, nil, false end
    local seen, pages = {}, {}
    for _i, f in ipairs(set.all) do
        for _k, p in ipairs(XrayIndex.decode(layout, f).pages) do
            if (not first or p >= first) and (not last or p <= last) and not seen[p] then
                seen[p] = true
                pages[#pages + 1] = p
            end
        end
    end
    table.sort(pages)
    local lo, hi
    for i = 1, #pages do
        if countOnPage(layout, set, handles, pages[i]) > 0 then
            lo = pages[i]
            break
        end
    end
    if not lo then return nil, nil, true end
    for i = #pages, 1, -1 do
        if countOnPage(layout, set, handles, pages[i]) > 0 then
            hi = pages[i]
            break
        end
    end
    return lo, hi, true
end

--- The entity's nearest page before `before` with an occurrence: a page
--- number, nil when there is none, false when a form is not indexed.
function XrayIndex.prevPage(layout, set, handles, before)
    if not XrayIndex.covers(layout, set, handles) then return false end
    local lists, ptr = {}, {}
    for i, f in ipairs(set.all) do
        local pages = XrayIndex.decode(layout, f).pages
        lists[i] = pages
        local lo, hi, idx = 1, #pages, 0
        while lo <= hi do
            local mid = math.floor((lo + hi) / 2)
            if pages[mid] < before then
                idx = mid
                lo = mid + 1
            else
                hi = mid - 1
            end
        end
        ptr[i] = idx
    end
    while true do
        local best
        for i, pages in ipairs(lists) do
            local k = ptr[i]
            if k > 0 and (not best or pages[k] > best) then best = pages[k] end
        end
        if not best then return nil end
        if countOnPage(layout, set, handles, best) > 0 then return best end
        for i, pages in ipairs(lists) do
            while ptr[i] > 0 and pages[ptr[i]] >= best do ptr[i] = ptr[i] - 1 end
        end
    end
end

--- How the book writes one name (B533 S3): P, the occurrences mid-sentence
--- with every capital the name requires, and L, those with none of them
--- (XrayParser.capsEvidence: a sentence start and text in capitals prove
--- nothing). Each occurrence once (the name's forms overlapping are one, the
--- widest read), none inside another entry's longer name. nil when a form is
--- not indexed.
--- @param set table XrayParser.matchTermSet of the name, every form with the
---   capitals it requires (set.caps)
--- @param handles table|nil containing forms (XrayParser.containingMatchHandles)
--- @return number|nil P, number L
function XrayIndex.capsEvidence(layout, set, handles)
    if not (set and set.caps) or not XrayIndex.covers(layout, set, handles) then return nil end
    local words = {}
    for _i, f in ipairs(set.all) do
        local n = 0
        for _w in f:gmatch("[^ ]+") do n = n + 1 end
        words[f] = n
    end
    local pages = {}
    for _i, f in ipairs(set.all) do
        for _k, p in ipairs(XrayIndex.decode(layout, f).pages) do pages[p] = true end
    end
    local P, L = 0, 0
    for p in pairs(pages) do
        local spans = {}
        for _i, f in ipairs(set.all) do
            local d = XrayIndex.decode(layout, f)
            local list = d.offs[p]
            if list then
                local masks, flags = d.caps[p], d.flags[p]
                for k, o in ipairs(list) do
                    spans[#spans + 1] = { o, o + #f - 1, f, masks and masks[k], flags and flags[k] or "" }
                end
            end
        end
        if handles and #handles > 0 then
            local ex = {}
            for _i, h in ipairs(handles) do
                local list = XrayIndex.decode(layout, h).offs[p]
                for _k, o in ipairs(list or {}) do ex[#ex + 1] = { o, o + #h - 1 } end
            end
            if #ex > 0 then
                local kept = {}
                for _i, sp in ipairs(spans) do
                    local inside = false
                    for _k, x in ipairs(ex) do
                        if sp[1] >= x[1] and sp[2] <= x[2] then
                            inside = true
                            break
                        end
                    end
                    if not inside then kept[#kept + 1] = sp end
                end
                spans = kept
            end
        end
        -- widest first at each start; a span inside the last one read is that one
        table.sort(spans, function(a, b)
            if a[1] ~= b[1] then return a[1] < b[1] end
            return a[2] > b[2]
        end)
        local reach = 0
        for _i, sp in ipairs(spans) do
            if sp[1] > reach then
                local req = set.caps[sp[3]]
                local mask = sp[4] or (2 ^ words[sp[3]] - 1)
                local ev = req and XrayParser.capsEvidence(req, mask, sp[5]:find("s", 1, true) ~= nil,
                    sp[5]:find("u", 1, true) ~= nil)
                if ev == "P" then P = P + 1 elseif ev == "L" then L = L + 1 end
            end
            if sp[2] > reach then reach = sp[2] end
        end
    end
    return P, L
end

--- The names this book's own usage sets to capitals only (B533 S3, the
--- automatic default): each name and alias of the matchable entries and of
--- the carried rows, judged on its own (its forms requiring its capitals,
--- the containing names of the X-Ray's entries left out, as the counts
--- do) and set when XrayParser.autoCapsSwitch holds. A name of two
--- characters or fewer, one with no capital, one never written without one
--- and one a form of which is not indexed yet are not judged; a main name
--- the reader set to not matched neither. Pure against the layouts.
--- @param layouts table a stored layout ({ forms }), or a list of them newest
---   first (currentLayouts): each name is judged on the first holding all its
---   forms (layoutHolding, B597)
--- @param data table parsed X-Ray, the reader's names merged (mergeUserAliases)
--- @param judged table|nil the names (lowered) judged already, skipped here and
---   added to: one judgement per name across the live X-Ray and the next
---   checkpoint (ActionCache.autoCaps)
--- @return table { [name lowered] = true }
function XrayIndex.autoCaps(layouts, data, judged)
    local out = {}
    judged = judged or {}
    if type(layouts) == "table" and type(layouts.forms) == "table" then layouts = { layouts } end
    if not (type(layouts) == "table" and #layouts > 0 and type(data) == "table") then return out end
    local function judge(name, entry)
        if type(name) ~= "string" or #name <= 2 then return end
        local low = name:lower()
        if judged[low] then return end
        judged[low] = true
        local set = XrayParser.matchTermSet({ name = name, _caps = { [low] = true } })
        if not (set and set.caps) then return end
        -- the layout that holds every form of this name (B597)
        local layout = XrayIndex.layoutHolding(layouts, set.all)
        if not layout then return end
        -- written with every capital everywhere: nothing to learn (most names)
        local lower_seen = false
        for _i, f in ipairs(set.all) do
            if next(XrayIndex.decode(layout, f).caps) then lower_seen = true end
        end
        if not lower_seen then return end
        local p, l = XrayIndex.capsEvidence(layout, set, XrayParser.containingMatchHandles(data, entry))
        if p and XrayParser.autoCapsSwitch(p, l) then out[low] = true end
    end
    for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
        if not XrayParser.TEXT_MATCH_EXCLUDED[cat.key] then
            for _j, item in ipairs(cat.items or {}) do
                if type(item) == "table" then
                    if not item._name_off then judge(XrayParser.getItemName(item, cat.key), item) end
                    for _k, a in ipairs(type(item.aliases) == "table" and item.aliases or {}) do judge(a, item) end
                end
            end
        end
    end
    for _idx, stub in ipairs(type(data[XrayParser.DORMANT_KEY]) == "table" and data[XrayParser.DORMANT_KEY] or {}) do
        if type(stub) == "table" then
            judge(stub.name, stub)
            for _k, a in ipairs(type(stub.aliases) == "table" and stub.aliases or {}) do judge(a, stub) end
        end
    end
    return out
end

-- ── Background and foreground passes ────────────────────────────────────

local function notify(p)
    for _i, fn in ipairs(p and p.listeners or {}) do
        pcall(fn)
    end
end

local startPass -- forward

local function scheduleStart(delay)
    UIManager:unschedule(startPass)
    UIManager:scheduleIn(delay or START_DELAY_S, startPass)
end

--- Stop the background pass (the child is killed and reaped). The request
--- stays queued unless `drop` (book closed: the loaded index and its
--- decoded forms go too, they belong to that book).
function XrayIndex.stop(drop)
    UIManager:unschedule(startPass)
    if drop then
        pending = nil
        loaded = {}
    end
    local run = running
    running = nil
    if run then
        run.cancelled = true
        local ffiutil = require("ffi/util")
        pcall(ffiutil.terminateSubProcess, run.pid)
        local tries = 0
        local function reap()
            tries = tries + 1
            if not ffiutil.isSubProcessDone(run.pid) and tries < 20 then
                UIManager:scheduleIn(1, reap)
            end
        end
        reap()
    end
end

local function writeAll(fd, data)
    local ffi = require("ffi")
    local ptr = ffi.cast("const char*", data)
    local total, written = #data, 0
    while written < total do
        local n = tonumber(ffi.C.write(fd, ptr + written, total - written))
        if not n or n < 0 then
            if ffi.errno() ~= 4 then return end -- anything but EINTR
            n = 0
        end
        written = written + n
    end
end

startPass = function()
    local p = pending
    if not p then return end
    local ui = p.ui
    local doc = ui and ui.document
    if not doc or doc.file ~= p.file then
        pending = nil
        return
    end
    if foreground then
        scheduleStart(START_DELAY_S * 2)
        return
    end
    local stamp = XrayIndex.stamp(ui)
    if not stamp then
        -- KOReader is still re-rendering: try again once it settles
        scheduleStart(START_DELAY_S * 3)
        return
    end
    local missing = XrayIndex.missing(XrayIndex.layout(p.file, stamp), p.forms)
    if #missing == 0 then return end
    if running then
        if running.file == p.file and running.stamp == stamp then
            local covered = true
            for _i, f in ipairs(missing) do
                if not running.forms[f] then
                    covered = false
                    break
                end
            end
            if covered then return end
        end
        XrayIndex.stop()
    end
    local ok_util, ffiutil = pcall(require, "ffi/util")
    local ok_buf, buffer = pcall(require, "string.buffer")
    local ok_ffi, ffi = pcall(require, "ffi")
    if not (ok_util and ok_buf and ok_ffi and type(ffiutil.runInSubProcess) == "function") then
        return
    end
    pcall(require, "ffi/posix_h")
    local total = doc.info.number_of_pages
    local child = function(pid, fd)
        if not pid or not fd then return end
        -- (a file that cannot be opened anew is not read while the reader turns
        -- pages, B1069: Mentions and Mentions by Chapter read it when they are asked for)
        local own = FixedPage.ownFile(doc)
        local ok, res, heads
        if own then ok, res, heads = pcall(XrayIndex.scan, doc, missing, 1, total) end
        local payload = ok and { ok = true, forms = res, heads = heads }
            or { ok = false, shared = not own, err = tostring(res) }
        local enc_ok, encoded = pcall(buffer.encode, payload)
        if enc_ok then writeAll(fd, encoded) end
        ffi.C.close(fd)
        pcall(function() ffi.C._exit(0) end)
    end
    local ok_fork, pid, read_fd = pcall(ffiutil.runInSubProcess, child, true)
    if not ok_fork or not pid or not read_fd then
        logger.warn("KOAssistant XrayIndex: background pass could not start")
        return
    end
    local run = { file = p.file, stamp = stamp, forms = {}, pid = pid, started = os.time() }
    for _i, f in ipairs(missing) do run.forms[f] = true end
    running = run
    logger.dbg("KOAssistant XrayIndex: background pass for", #missing, "forms")
    local chunk_size = 65536
    local chunk = ffi.new("char[?]", chunk_size)
    -- The reads below take the buffer itself: a pointer cast from it keeps
    -- nothing alive, and the poll runs long after this function returned,
    -- when the buffer's own variable is gone and LuaJIT may have freed it
    -- (the child's bytes then land in memory that is in use: B769)
    local parts = {}
    local function finish()
        ffi.C.close(read_fd)
        if run.cancelled then return end
        if running == run then running = nil end
        local ok_dec, payload = pcall(buffer.decode, table.concat(parts))
        if not ok_dec or type(payload) ~= "table" or not payload.ok or type(payload.forms) ~= "table" then
            if ok_dec and type(payload) == "table" and payload.shared then
                logger.dbg("KOAssistant XrayIndex: this file is not read in the background")
            else
                logger.warn("KOAssistant XrayIndex: background pass failed:",
                    type(payload) == "table" and payload.err or "no result")
            end
            return
        end
        -- Only while the book and its layout are still the ones read (a
        -- layout that changed meanwhile gets its own pass)
        local cur = pending and pending.ui and pending.ui.document
        if not (cur and cur.file == run.file) then return end
        if XrayIndex.stamp(pending.ui) ~= run.stamp then
            scheduleStart()
            return
        end
        XrayIndex.store(run.file, run.stamp, payload.forms, payload.heads)
        logger.dbg("KOAssistant XrayIndex: background pass stored", #missing, "forms in",
            os.time() - run.started, "s")
        notify(pending)
        -- Forms asked for while this pass ran
        scheduleStart(1)
    end
    local function poll()
        if run.cancelled then
            pcall(ffi.C.close, read_fd)
            return
        end
        while true do
            local available = ffiutil.getNonBlockingReadSize(read_fd) or 0
            if available > 0 then
                local bytes = tonumber(ffi.C.read(read_fd, chunk, chunk_size))
                if bytes and bytes > 0 then
                    parts[#parts + 1] = ffi.string(chunk, bytes)
                else
                    finish()
                    return
                end
            elseif ffiutil.isSubProcessDone(pid) then
                while true do
                    local bytes = tonumber(ffi.C.read(read_fd, chunk, chunk_size))
                    if not bytes or bytes <= 0 then break end
                    parts[#parts + 1] = ffi.string(chunk, bytes)
                end
                finish()
                return
            else
                -- Once the result is flowing, drain it quickly: the child is
                -- blocked on a full pipe until we read
                UIManager:scheduleIn(#parts > 0 and 0.05 or POLL_S, poll)
                return
            end
        end
    end
    UIManager:scheduleIn(POLL_S, poll)
end

--- Ask for these forms at the open book's layout. The ones not stored yet are
--- found by ONE background pass (a forked child, niced below the reader: page
--- turns keep priority) a few seconds after the last request, every queued
--- form together. on_ready runs after each pass lands.
--- @param ui table ReaderUI
--- @param forms table array of normalized forms
--- @param on_ready function|nil
function XrayIndex.request(ui, forms, on_ready)
    local doc = ui and ui.document
    if not XrayIndex.supported(doc) or not doc.file then return end
    if not (pending and pending.file == doc.file) then
        pending = { file = doc.file, ui = ui, forms = {}, listeners = {} }
    end
    pending.ui = ui
    for _i, f in ipairs(forms or {}) do pending.forms[f] = true end
    if on_ready then
        local known = false
        for _i, fn in ipairs(pending.listeners) do
            if fn == on_ready then known = true end
        end
        if not known then table.insert(pending.listeners, on_ready) end
    end
    scheduleStart()
end

--- Is a background pass for this book running now?
function XrayIndex.busy(file)
    return running ~= nil and running.file == file
end

--- The stored layout when it holds every form, or nil. Also queues any
--- missing form for the background pass.
function XrayIndex.ready(ui, forms)
    local doc = ui and ui.document
    if not (XrayIndex.supported(doc) and doc.file) then return nil end
    local layout = XrayIndex.layout(doc.file, XrayIndex.stamp(ui))
    if layout and #XrayIndex.missing(layout, forms) == 0 then return layout end
    XrayIndex.request(ui, forms)
    return nil
end

--- Find these forms now (Mentions, Mentions by Chapter and their mention
--- lists when the stored index is not ready). A span (a section's own
--- pages) is read on its own and NOT stored (`layout.span` says which
--- pages it covers): in process up to pagesInProcess, else in a
--- subprocess with a tap-to-cancel message; the whole book keeps coming in
--- the background. Without a span the whole book is read in a subprocess
--- with a tap-to-cancel message and stored; a background pass for this
--- book stops first and its forms join this one. Must run inside
--- Trapper:wrap.
--- @param opts table|nil { first, last } span; nil = whole book
--- @return table|nil layout, nil when cancelled or the layout is settling
function XrayIndex.buildNow(ui, forms, opts)
    local doc = ui and ui.document
    if not (XrayIndex.supported(doc) and doc.file) then return nil end
    local stamp = XrayIndex.stamp(ui)
    if not stamp then return nil end
    local file = doc.file
    local total = doc.info.number_of_pages
    local stored = XrayIndex.layout(file, stamp)
    local span = opts and opts.first and opts.last
        and { math.max(1, opts.first), math.min(total, opts.last) } or nil
    local function beside(message, want, first, last)
        return require("koassistant.ui.waiting").runInSubprocess(message, function()
            FixedPage.ownFile(doc)
            local found, heads = XrayIndex.scan(doc, want, first, last)
            return { forms = found, heads = heads }
        end)
    end
    if span then
        -- A section's own pages only (the whole book follows in the
        -- background): in process when short, else a subprocess (tap to cancel)
        if #XrayIndex.missing(stored, forms) == 0 then return stored end
        if span[2] - span[1] + 1 <= XrayIndex.pagesInProcess(doc) then
            local found, heads = XrayIndex.scan(doc, forms, span[1], span[2])
            return { stamp = stamp, forms = found, heads = heads, span = span }
        end
        UIManager:unschedule(startPass)
        foreground = file
        local completed, res = beside(_("Finding the X-Ray's names in this section… (tap to cancel)"),
            forms, span[1], span[2])
        foreground = nil
        -- The whole book keeps coming in the background
        if pending and pending.file == file then scheduleStart() end
        if not completed then return nil end
        if type(res) ~= "table" or type(res.forms) ~= "table" then return nil end
        return { stamp = stamp, forms = res.forms, heads = res.heads, span = span }
    end
    local want = {}
    for _i, f in ipairs(forms) do want[f] = true end
    if pending and pending.file == file then
        for f in pairs(pending.forms) do want[f] = true end
    end
    local missing = XrayIndex.missing(stored, want)
    if #missing == 0 then return stored end
    if running and running.file == file then XrayIndex.stop() end
    UIManager:unschedule(startPass)
    local started = os.time()
    foreground = file
    local completed, res = beside(_("Finding the X-Ray's names in the book… (tap to cancel)"), missing, 1, total)
    foreground = nil
    if not completed then
        -- Cancelled, or nothing ran: the background pass picks the forms up again later
        if pending and pending.file == file then scheduleStart(START_DELAY_S * 6) end
        return nil
    end
    if type(res) ~= "table" or type(res.forms) ~= "table" then
        logger.warn("KOAssistant XrayIndex: name search process returned no result")
        return nil
    end
    local layout = XrayIndex.store(file, stamp, res.forms, res.heads)
    logger.dbg("KOAssistant XrayIndex: foreground pass stored", #missing, "forms in",
        os.time() - started, "s")
    if pending and pending.file == file then notify(pending) end
    return layout
end

-- ── Page words (the marks and the mention jump) ─────────────────────────

-- "<node path>.<char offset>" → path, offset (nil for element xpointers)
local function splitXPointer(xp)
    local path, off = xp:match("^(.*)%.(%d+)$")
    if path then return path, tonumber(off) end
    return nil
end

-- Byte position after `n` characters of UTF-8 `s` from byte `b`, and how
-- many characters were left when the text ran out
local function advanceChars(s, b, n)
    local len = #s
    while n > 0 and b <= len do
        local c = s:byte(b)
        if c < 0x80 then b = b + 1
        elseif c < 0xE0 then b = b + 2
        elseif c < 0xF0 then b = b + 3
        else b = b + 4 end
        n = n - 1
    end
    return b, n
end

--- The words of pages [first, last] with their start xpointers, plus
--- `margin` words either side (a name broken across the page edge still
--- matches; those words' boxes fall off the page), normalized as they come:
--- each piece's text is the word AND the separator after it, as the book
--- has it (none between CJK characters, an apostrophe inside "friend’s"), so
--- `norm` is the run's text through the one matcher and `range` says where
--- each piece sits in it.
--- Cost is about one crengine call per word, and every call re-resolves its
--- xpointer from the document root (tens of microseconds on a desktop late
--- in a book of a thousand files). So the walk steps from word start to word
--- start (from a word's END the next start skips every other CJK character,
--- each is a word there), cuts each piece from ONE read of the run's text by
--- the character offsets the xpointers carry, re-anchors on the run's text
--- where it crosses into another text node (the run's text puts line breaks
--- between blocks), and stops `margin` words after `stop_norm` bytes of
--- normalized text when the caller knows where its last name ends. Word ends
--- are fetched only for the words a name ends on (wordEnd).
--- @return table|nil pieces { ws, text, inside, range }, string norm
function XrayIndex.pageWords(document, first, last, margin, stop_norm)
    return XrayIndex.walkRun(document, XrayIndex.pageRun(document, first, last, margin), stop_norm)
end

--- The run pageWords walks, read once: from `margin` words before page
--- `first` to the start of the page after `last` (`text` is empty on the
--- book's last page, which is read word by word). Callers check the text
--- for names before paying for the walk.
--- @return table|nil { start, range_s, range_e, text, inside_from, margin }
function XrayIndex.pageRun(document, first, last, margin)
    local raw = document._document or document
    local total = document.info and document.info.number_of_pages or 0
    if total < 1 then return nil end
    margin = margin or 0
    local ContextExtractor = require("koassistant.request.context_extractor")
    -- The first of these pages with text on it, and the next text after them (B878:
    -- a page with nothing on it has no start)
    local range_s
    for p = first, last do
        range_s = ContextExtractor.pageXPointer(document, p)
        if range_s then break end
    end
    if not range_s then return nil end
    local range_e = ContextExtractor.startFrom(document, last + 1)
    -- Back up to the page's first word (the walk's next-start from the page
    -- start would skip it), then the margin
    local start = range_s
    for _i = 0, margin do
        local p = raw:getPrevVisibleWordStart(start)
        if not p or p == start then break end
        start = p
    end
    local text, inside_from = "", 1
    if range_e then
        text = raw:getTextFromXPointers(start, range_e, false, false) or ""
        inside_from = #(raw:getTextFromXPointers(start, range_s, false, false) or "") + 1
    end
    return { start = start, range_s = range_s, range_e = range_e, text = text,
        inside_from = inside_from, margin = margin }
end

--- Walk a pageRun (see pageWords).
--- @return table|nil pieces, string norm
function XrayIndex.walkRun(document, run, stop_norm)
    if not run then return nil end
    local raw = document._document or document
    local start, range_s, range_e = run.start, run.range_s, run.range_e
    local text, inside_from, margin = run.text, run.inside_from, run.margin
    local tlen = #text
    local builder = XrayParser.newPieceNormalizer()
    local pieces = {}
    local cursor = 1
    local cur = start
    local cur_path, cur_off = splitXPointer(cur)
    local past, guard = 0, 0
    local function readChunk(a, b)
        return raw:getTextFromXPointers(a, b, false, false) or ""
    end
    -- The current text node's own characters (getTextFromXPointer: the DOM
    -- text, no selection side effect), read once per node and walked with
    -- a byte cursor. The run's text is crengine's RANGE text, which drops
    -- soft hyphens and skips text-selection-skip elements (ruby's rt), so a
    -- word is cut from the node and checked against the run, never cut
    -- from the run by the xpointer offsets alone.
    local node_path, node_text, node_bpos, node_cpos
    local function nodeChunk(xp, path, off, n)
        if node_path ~= path or node_cpos ~= off then
            node_path = path
            node_text = raw:getTextFromXPointer(xp) or ""
            node_bpos, node_cpos = advanceChars(node_text, 1, off), off
        end
        local after = advanceChars(node_text, node_bpos, n)
        local dom = node_text:sub(node_bpos, after - 1)
        node_bpos, node_cpos = after, off + n
        return (dom:gsub("\194\173", ""))
    end
    while cur and guard < 8000 do
        guard = guard + 1
        -- A word never starts with whitespace: a line break the run's text
        -- puts between blocks, or a space a range read trimmed, belongs to
        -- the piece before
        local ws_end = cursor
        while ws_end <= tlen do
            local c = text:byte(ws_end)
            if c ~= 32 and c ~= 10 and c ~= 13 and c ~= 9 then break end
            ws_end = ws_end + 1
        end
        if ws_end > cursor and #pieces > 0 then
            local prev = pieces[#pieces]
            prev.text = prev.text .. text:sub(cursor, ws_end - 1)
            cursor = ws_end
        end
        local nxt = raw:getNextVisibleWordStart(cur)
        if nxt == cur then nxt = nil end
        local nxt_path, nxt_off
        if nxt then nxt_path, nxt_off = splitXPointer(nxt) end
        local chunk
        if cur_path and cur_path:find("/rt[%[/]") then
            -- A ruby annotation: the run's text leaves it out
            chunk = ""
        elseif nxt and cursor <= tlen and cur_path and nxt_path == cur_path and nxt_off >= cur_off then
            -- Same text node: the node's own characters, checked against the run
            local dom = nodeChunk(cur, cur_path, cur_off, nxt_off - cur_off)
            local run_part = text:sub(cursor, cursor + #dom - 1)
            if run_part == dom or (cursor + #dom - 1 > tlen and dom:sub(1, #run_part) == run_part) then
                -- (the second case: a word hyphenated across the page end)
                chunk = dom
            else
                -- Not in the run as it stands (text the run skips): no width
                chunk = ""
            end
        elseif nxt and cursor <= tlen then
            -- Into another text node: re-anchor on the run's text
            local stop = #readChunk(start, nxt)
            if stop > tlen then
                -- The word runs past the page end (hyphenated across it)
                chunk = readChunk(cur, nxt)
            else
                chunk = text:sub(cursor, stop)
            end
        elseif nxt then
            -- Margin words after the page: read one by one
            chunk = readChunk(cur, nxt)
        else
            local we = raw:getNextVisibleWordEnd(cur)
            chunk = we and readChunk(cur, we) or ""
        end
        local inside
        if range_e then
            inside = cursor <= tlen and cursor + #chunk > inside_from
        else
            inside = raw:compareXPointers(range_s, cur) ~= -1
        end
        pieces[#pieces + 1] = { ws = cur, text = chunk, inside = inside }
        cursor = cursor + #chunk
        -- Normalize the piece before this one: its text is final now (the
        -- whitespace hand-back only ever grows the latest piece)
        if #pieces >= 2 then
            local pp = pieces[#pieces - 1]
            pp.range = builder.add(pp.text)
        end
        if (range_e and cursor > tlen) or (stop_norm and builder.len > stop_norm) then
            past = past + 1
            if past > margin then break end
        end
        if not nxt then break end
        cur, cur_path, cur_off = nxt, nxt_path, nxt_off
    end
    if #pieces > 0 then
        local lp = pieces[#pieces]
        lp.range = builder.add(lp.text)
    end
    return pieces, builder.result()
end

--- End xpointer of the word a piece starts (one call; only for the last
--- word of a name being marked or jumped to).
function XrayIndex.wordEnd(document, piece)
    local raw = document._document or document
    return raw:getNextVisibleWordEnd(piece.ws)
end

return XrayIndex
