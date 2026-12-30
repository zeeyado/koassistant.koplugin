--[[--
Ambient X-Ray marking (A10 slice 2, ref #78): while reading, entities the
book's X-Ray knows are underlined on the page — a passive "this has an entry"
layer with no search session behind it. Tapping a marked word rides the
EXISTING selection intercept (round 9/10) straight to the entity, so this
module paints and nothing else.

Mechanics (donor-verified, xray_marking_plan.md §1/§6; DEFERRED since round 7
— the scan used to run inside the onPageUpdate dispatch and the page turn
WAITED on it, device: "page turns very slow"):
- Paint = ONE `ReaderView:registerViewModule` widget (public API, zero
  patching); dotted DARK_GRAY strip at each box bottom (the maintainer-picked
  ambient default — full invert is an on-demand emphasis style, not this).
- Per page turn: the onPageUpdate handler only CLEARS stale boxes (the fresh
  page must never paint the old page's marks) and schedules the scan for
  SCAN_SETTLE_S after the turn — well after the page's own repaint, and
  rapid flipping never scans at all (each turn invalidates the last
  schedule's token).
- The scan is PAGE-LOCAL (docs/xray_marks_freeze_plan.md round 4): the
  visible page's text is read once and matched with the one text matcher
  (XrayParser.matchTermSet/occurrencesIn — the Mentions view's rules); only
  when a name is on it, the page's words are walked for their xpointers
  (XrayIndex.pageWords, about one crengine call per word, stopping after the
  last name) → `getScreenBoxesFromPositions` → dedupe/merge → ONE partial
  refresh sized to the strips; a mark-free page refreshes nothing. It used to
  search the WHOLE book once per name on first sighting, on the UI thread:
  seconds per name on an e-reader, minutes for an Arabic name, and Android
  closed KOReader as not responding. The scan still stands down during
  KOReader's own search: its range reads re-select in crengine, which
  clears the search's hit highlighting.
- Spacing (10/25 unseen pages, first appearance only) reads the per-book name
  index (koassistant_xray_index.lua), found in the background; until it
  holds an entity's names, that entity marks once per page.
- All that is for an EPUB in page view, where a page has one place on the
  screen. A PDF or a DjVu (B956) in every view, and an EPUB in the continuous
  view (B1118), keep the marks with their page instead (keptByPage): a PDF's
  in the page's own measures, an EPUB's from the top of the book. The paint
  and a tap put them where KOReader shows that page at that moment, so a
  zoom, a pan, a scroll need no event; a page in view that is not known yet
  asks for its scan by being painted, and one that is known has its marks in
  its own first paint. The names are found the same way (a PDF's words come
  with their places, XrayIndex.pagePieces, what is printed around the
  text left out). A text KOReader lays out anew (a PDF's reflow, an EPUB's font)
  has the marks of that layout.
- Reading an EPUB's text takes away what crengine draws of the reader's: the
  hits of KOReader's search, the words they hold, the passage an answer is
  about. The scan stands down while one of these is there (inUse). In a PDF
  none of them is the engine's, and nothing stands down.

Spoiler stance (round 5, per the standing round-7 ruling): the LIVE X-Ray is
the marking truth in every posture — installed content already reveals
through its coverage, and demoting to an at-position checkpoint silently
split the mark set from the lookup set (entities added as the X-Ray grew
existed for lookup/tap yet never marked). All section X-Rays fold in,
range-free, for the same one-truth reason. The entity index rebuilds only
when the cache or user-alias sidecar changes on disk (mtime+size stamps —
stats per turn, parses only on change).

State is module-resident and single-book (reader-scoped, like the
Attachments staging list); a different file swaps it wholesale.
]]

local UIManager = require("ui/uimanager")
local logger = require("koassistant.core.logger")
local lfs = require("libs/libkoreader-lfs")

local XrayMarks = {}

local MODULE_NAME = "koassistant_xray_marks"

-- Marks draw only after the reader SETTLES on a page (round 9, maintainer:
-- rushing through pages shouldn't pay a scan-and-draw per page). Every turn
-- bumps the token; the delayed tick aborts instantly for pages already left,
-- so fast flipping costs nothing — and the page's own repaint always lands
-- well before the marks pass.
local SCAN_SETTLE_S = 0.3

-- st = {
--   file, families (nil = all),
--   spacing,           -- 0 = every occurrence, 1 = once per page, N = only
--                      -- after N pages unseen, math.huge = first appearance
--                      -- only (round 7 "another level of space": the window
--                      -- is measured in reference pages from the entity's
--                      -- nearest PREVIOUS hit, so it is deterministic from
--                      -- book position, not from what the reader viewed)
--   debug,             -- features.debug captured at sync
--   scan_token,        -- bumped per turn; stale deferred ticks abort
--   stamps,            -- cache+aliases disk stamp gating the reloads
--   live,              -- in-memory live entry, reloaded on stamp change
--   sections,          -- { {key, sp, ep, stamp, data} } ranges resolved on
--                      -- stamp change; in-range filter per turn is pure
--                      -- arithmetic (round 3: section-only entities were
--                      -- invisible to marking)
--   artifact_key,      -- identity of the artifacts the entity index came from
--   entities,          -- XrayParser.buildMarkEntities output (main + in-range sections),
--                      -- each with `longer` (indices of entities whose forms
--                      -- contain its own, B266) and `handles` (those forms)
--   index_rev,         -- bumped when a name-index pass lands (spacing reads it)
--   page_memo,         -- last few pages' computed marks, keyed by page + state
--   pages,             -- where they are kept by page instead: [page] = { marks (in the
--                      -- page's or the book's measures), gen, layout }, of the pages
--                      -- around the reader's
--   gen,               -- bumped by forgetPages: marks found before it are out of date
--   tops, tops_layout, -- the continuous view of an EPUB: where each page asked about
--                      -- begins in the book, in that layout
--   owed,              -- the page whose scan stood down for a selection of KOReader's:
--                      -- the next paint asks for it again
--   page_marks,        -- current page: { {x,y,w,h, name, text}, ... } — FULL word
--                      -- boxes, the tap targets (round 2, d2)
--   paint_boxes,       -- same-line-merged union rects the strips paint from
--                      -- (round 3: overlapping strips double-painted each
--                      -- other — only a word's tail stayed marked; still
--                      -- wanted for dotted paint so overlapping dot grids
--                      -- never clash)
-- }
local st = nil

-- An EPUB (or another flowing book) in KOReader's continuous view
local function scrolls(ui)
  return ui.rolling ~= nil and ui.view ~= nil and ui.view.view_mode == "scroll"
end

-- Whether a page can stand anywhere on the screen, and its marks are kept with it
local function keptByPage(ui)
  return ui.paging ~= nil or scrolls(ui)
end

-- The one scan ahead, SCAN_SETTLE_S after the last thing that asked for it
local function scanSoon(plugin, pageno)
  st.scan_token = (st.scan_token or 0) + 1
  local token = st.scan_token
  UIManager:scheduleIn(SCAN_SETTLE_S, function()
    XrayMarks._scanTick(plugin, pageno, token)
  end)
end

-- The paint widget: registerViewModule injects .view/.ui; paintTo runs on
-- every view repaint, so it must only READ prepared state. Style: gray
-- DOTTED underline (maintainer round 7) — quiet enough to live on every
-- page, distinct from KOReader's solid-underline highlight style, and
-- paintRect (unlike the old invertRect) never self-cancels on overlap.
-- AHEAD-ONLY entities (known only to the newest built checkpoint — round
-- 16) paint short DASHES instead: same gray, same weight, visibly "new /
-- identification only", so the reader knows the full entry sits behind the
-- spoiler gate before tapping.
-- The painter itself is name_links.lua's: a name on an X-Ray's own pages and
-- cards has the same line under it.
local pageStrips  -- below: the strips of the pages in view, where they are kept by page
local paint_widget = {
  paintTo = function(w, bb, _x, _y)
    if not st then return end
    local boxes = st.paint_boxes
    if w.ui and keptByPage(w.ui) then
      boxes = pageStrips(w.ui)
    elseif st.owed then
      scanSoon(st.plugin, st.owed)
      st.owed = nil
    end
    if boxes then require("koassistant.xray.name_links").dots(bb, boxes) end
  end,
}

--- Disk stamp over everything the entity index depends on. Stats only.
--- The ladder joins (point-4): the index folds the newest built checkpoint
--- ahead of the live artifact, so a fresh rung must re-index.
local function diskStamps(ActionCache, file)
  local parts = {}
  local cache_path = ActionCache.getPath(file)
  local attr = cache_path and lfs.attributes(cache_path)
  parts[#parts + 1] = attr and (tostring(attr.modification) .. ":" .. tostring(attr.size)) or "-"
  local apath = ActionCache.getUserAliasesPath(file)
  local aattr = apath and lfs.attributes(apath)
  parts[#parts + 1] = aattr and (tostring(aattr.modification) .. ":" .. tostring(aattr.size)) or "-"
  local lpath = ActionCache.getXrayLadderPath and ActionCache.getXrayLadderPath(file)
  local lattr = lpath and lfs.attributes(lpath)
  parts[#parts + 1] = lattr and (tostring(lattr.modification) .. ":" .. tostring(lattr.size)) or "-"
  -- the names the book's usage sets to capitals only (B533 S3), which change
  -- when the name index learns the book
  local _auto, auto_sig = ActionCache.autoCaps(file)
  parts[#parts + 1] = auto_sig
  return table.concat(parts, "|")
end

--- The artifact behind the marks: the LIVE X-Ray, always (round 5). The
--- earlier draft demoted to a ladder checkpoint at-or-below the reading
--- position under spoiler protection — but that contradicts the standing
--- round-7 ruling ("installed content already reveals through its coverage;
--- a complete install reveals everything"), and it silently split the mark
--- set from the lookup set: entities added as the X-Ray grew (the minor
--- ones) existed for lookup/tap yet never marked. Installed = revealed;
--- marked = findable, one truth. ai_knowledge/non-JSON lineages never mark.
local function pickArtifact()
  local XrayParser = require("koassistant.xray.xray_parser")
  local live = st.live
  if not (live and live.result) or live.source_mode == "ai_knowledge"
      or not XrayParser.isJSON(live.result) then
    return nil
  end
  return live
end

-- What the marks of a page are found with has changed (the entries, the name
-- index, a setting): each page is looked at again. Marks that are kept by page
-- stay drawn until then.
local function forgetPages()
  st.page_memo, st.page_memo_order = nil, nil
  st.gen = (st.gen or 0) + 1
end

--- A name-index pass landed: the spacing may read differently now, so the
--- memoized pages go and the current page scans again when it uses spacing
--- (a PDF's always: the index knows what is printed around its text).
local function onNameIndexReady()
  if not st then return end
  st.index_rev = (st.index_rev or 0) + 1
  forgetPages()
  -- The spacing may now hide marks already drawn, and what the index learned
  -- may set names to capitals only (B533 S3), at any spacing: repaint the
  -- whole page
  st.full_refresh = true
  local plugin = st.plugin
  local ui = plugin and plugin.ui
  local _auto, auto_sig = require("koassistant.artifacts.action_cache").autoCaps(st.file)
  local caps_changed = auto_sig ~= st.auto_sig
  if ui and ui.document and (ui.paging or (st.spacing and st.spacing > 1) or caps_changed) then
    XrayMarks.onPageTurn(plugin, require("koassistant.request.context_extractor").currentPage(ui))
  end
end

--- Reload disk state on stamp change, re-pick the artifacts, rebuild the
--- entity index when the pick changed. Cheap when nothing moved.
-- The word runs of a form: every substring from a word's start to a word's
-- end (the matcher's word test, XrayParser._isWordCharAt), shorter than the
-- form; a term equal to one of them sits in the form at word boundaries.
local function wordRuns(form, XrayParser)
  local starts, ends = {}, {}
  local i, n = 1, #form
  local in_word = false
  while i <= n do
    local b = form:byte(i)
    local len = (b < 0x80 and 1) or (b >= 0xF0 and 4) or (b >= 0xE0 and 3) or (b >= 0xC0 and 2) or 1
    if XrayParser._isWordCharAt(form, i, false) then
      if not in_word then
        starts[#starts + 1] = i
        in_word = true
      end
      ends[#starts] = math.min(i + len - 1, n)
    else
      in_word = false
    end
    i = i + len
  end
  local runs = {}
  for a = 1, #starts do
    for e = a, #starts do
      if not (a == 1 and e == #starts) then
        runs[#runs + 1] = form:sub(starts[a], ends[e])
      end
    end
  end
  return runs
end

-- Whether a term starts and ends with a word character (its match in a
-- form then starts at a word's start and ends at a word's end)
local function wordEdged(term, XrayParser)
  if term == "" or not XrayParser._isWordCharAt(term, 1, false) then return false end
  local last = #term
  while last > 1 and term:byte(last) >= 0x80 and term:byte(last) < 0xC0 do last = last - 1 end
  return XrayParser._isWordCharAt(term, last, false)
end

-- Cross-entity containment (B266), hashed (the sweep of 2026-11-06): every
-- word run of every form maps to the entities holding it, so a term looks
-- up its candidates instead of meeting every other entity's every form
-- (2,000 entities: 215 ms became 5 ms on the bench; the pass runs at every
-- rebuild of the index, on the UI thread). A term of a script the matcher
-- reads without word boundaries (CJK, Thai, Arabic) or one not edged by
-- word characters keeps the substring walk over every form; a Russian term
-- meets the forms with a word that begins as its case forms do ("маг" stands
-- in "путь мага огня"); the test of a
-- candidate is the pairwise pass's own. Writes `longer` (the entities whose
-- forms contain one of this entity's minimal terms, ascending) and
-- `handles` (those forms, sorted) on each entity.
local function containment(ents, XrayParser)
  local WordForms = require("koassistant.xray.word_forms")
  local map, starts = {}, {}
  for j, b in ipairs(ents) do
    if b.set then
      for _tb, tb in ipairs(b.set.all) do
        for _r, run in ipairs(wordRuns(tb, XrayParser)) do
          local list = map[run]
          if not list then
            list = {}
            map[run] = list
          end
          list[#list + 1] = { j, tb }
          if run:find("^[\208\209]") then
            local start = run:sub(1, 4)
            starts[start] = starts[start] or {}
            table.insert(starts[start], list[#list])
          end
        end
      end
    end
  end
  for i, a in ipairs(ents) do
    local longer, handles, seen_j, seen_h
    if a.set then
      for _ta, ta in ipairs(a.set.minimal) do
        local candidates
        local anchor = WordForms.anchor(ta)
        local declines = WordForms.compile(ta) and true
        if XrayParser._skipBoundaryCheck(ta) or not wordEdged(ta, XrayParser)
            or declines and not anchor:find("^[\208\209].[\208\209].") then
          candidates = nil  -- every form
        elseif declines then
          candidates = starts[anchor:sub(1, 4)] or {}
        else
          candidates = map[ta] or {}
        end
        local function consider(j, tb)
          if j ~= i and #tb > #ta and tb:find(anchor, 1, true)
              and XrayParser.handleContainsWord(tb, ta) then
            if not (seen_j and seen_j[j]) then
              seen_j = seen_j or {}
              seen_j[j] = true
              longer = longer or {}
              longer[#longer + 1] = j
            end
            if not (seen_h and seen_h[tb]) then
              seen_h = seen_h or {}
              seen_h[tb] = true
              handles = handles or {}
              handles[#handles + 1] = tb
            end
          end
        end
        if candidates then
          for _c, c in ipairs(candidates) do consider(c[1], c[2]) end
        else
          for j, b in ipairs(ents) do
            if j ~= i and b.set then
              for _tb, tb in ipairs(b.set.all) do consider(j, tb) end
            end
          end
        end
      end
    end
    if longer then table.sort(longer) end
    if handles then table.sort(handles) end
    a.longer = longer
    a.handles = handles
  end
end

local function ensureIndex(plugin, pageno)
  local ActionCache = require("koassistant.artifacts.action_cache")
  -- The page count joins the stamps: a font, margin or rotation change moves
  -- the section ranges below without touching a file (B503)
  local layout_doc = plugin.ui and plugin.ui.document
  local stamps = diskStamps(ActionCache, st.file) .. "|"
    .. tostring(layout_doc and layout_doc.info and layout_doc.info.number_of_pages)
  if stamps ~= st.stamps then
    st.stamps = stamps
    st.live = ActionCache.getXrayCache(st.file)
    -- Section X-Rays (round 3): entities that live only in a section were
    -- invisible to marking while every LOOKUP surface searches sections
    -- too. Ranges resolve once per disk change (the real resolver — an
    -- exclusive end xpointer and last-section/hidden-flow handling live
    -- there); the per-turn in-range filter is pure arithmetic.
    st.sections = {}
    local doc = plugin.ui and plugin.ui.document
    for _idx, sec in ipairs(ActionCache.getSectionXrays(st.file)) do
      if sec.data and sec.data.result then
        local okr, sp, ep = pcall(ActionCache.getSectionPageRange, sec.data, doc)
        if okr and sp and ep then
          st.sections[#st.sections + 1] = { key = sec.key, sp = sp, ep = ep,
            stamp = tostring(sec.data.timestamp), data = sec.data }
        end
      end
    end
    -- Point-4 identification peek: the newest built checkpoint AHEAD of the
    -- live artifact joins the index, so entities that first appear past the
    -- installed coverage get marked (and card-identified) when the reader
    -- meets them. Full entries wait behind the card's confirm (the card router).
    -- P5: the Names from Later Pages setting stands the peek down (default on);
    -- with it off the key drops its "|ahead:" part, so a flip rebuilds the
    -- index on the next sync/scan by itself. Round 3: book override > global
    -- via the marking resolver, like the other marking keys.
    -- B269: the ladder is loaded once per disk change; the ONE rung the
    -- peek may read is re-picked below on every call, from the reader's
    -- position (pure arithmetic — the index key carries the pick, so a
    -- page turn into the next checkpoint's stretch rebuilds by itself)
    st.ladder = nil
    local marks_feats = plugin.settings and plugin.settings:readSetting("features") or {}
    if require("koassistant.books.book_settings").resolveXrayMarking(
        plugin.ui and plugin.ui.doc_settings, marks_feats).ahead then
      st.ladder = ActionCache.getXrayLadder(st.file)
    end
  end
  st.ahead = nil
  if st.ladder and #st.ladder > 0 then
    local live_p = st.live and (st.live.full_document and 1.0
      or tonumber(st.live.progress_decimal)) or 0
    -- The flow position, as the card picks its checkpoint (B335: page /
    -- total read a later checkpoint in a book with hidden flows, so dashed
    -- names near the reader opened nothing)
    local doc = plugin.ui and plugin.ui.document
    local total = doc and doc.info and doc.info.number_of_pages
    local position = (pageno and total and total > 0)
      and require("koassistant.request.context_extractor").flowFraction(doc, pageno) or nil
    local rg = require("koassistant.xray.xray_auto").pickAheadRung(st.ladder, live_p, position)
    if rg then
      st.ahead = { result = rg.result, stamp = tostring(rg.timestamp),
        p = rg.full_document and 1.0 or tonumber(rg.progress_decimal) or 0 }
    end
  end
  local art = pickArtifact()
  -- Predecessor tier (S2 Q4, ref #90): the nearest earlier X-Rayed book in
  -- the group marks too — marked = findable, and the lookup/route surfaces
  -- now answer from it. Memoized inside ActionCache (stamp-keyed), so the
  -- steady-state cost here is stats, not parses. A book with NO artifacts
  -- of its own still marks its predecessor's entities (the "never X-Rayed
  -- this volume" case).
  local group_list, group_stamp = ActionCache.groupXrays(st.file)
  -- Round 5: ALL section X-Rays fold in, range-free — the lookup/intercept
  -- surfaces search every section regardless of range (searchAllXrays), so
  -- a section-only entity was findable-but-never-marked outside its span
  -- (device: ents jumped 153→181 across a section boundary while "Danny
  -- Lloyd" matched lookups everywhere and marks nowhere). Marked = findable,
  -- one truth; the spoiler angle is covered by the round-7 ruling (installed
  -- content reveals through its coverage — sections are installed content).
  if not art and #(st.sections or {}) == 0 and #group_list == 0 then
    st.entities = nil
    st.artifact_key = nil
    return
  end
  local key = art and (tostring(art.timestamp) .. "|" .. tostring(art.progress_decimal)) or "-"
  for _idx, s in ipairs(st.sections or {}) do
    key = key .. "|" .. s.key .. ":" .. s.stamp
  end
  if st.ahead then
    key = key .. "|ahead:" .. st.ahead.stamp
  end
  key = key .. "|" .. st.stamps
  key = key .. "|group:" .. group_stamp
  if st.artifact_key == key and st.entities then return end
  local XrayParser = require("koassistant.xray.xray_parser")
  -- the reader's names and the automatic capitals (B533 S3); a group book's
  -- entities keep their own book's (ActionCache.parsedXrayFor)
  local user_aliases = ActionCache.matchOverlay(st.file)
  local ents = {}
  local seen_names, seen_terms = {}, {}
  -- First writer wins by IDENTITY within a family, not by name alone (#90
  -- device round 2026-09-09): one person carried as the short name and live
  -- in a group book under the dotted full name became two index entries
  -- with the same terms, and the B266 containment pass dropped each one's
  -- hit as lying inside the other's, so neither painted. An incoming entity
  -- whose name is an earlier entry's handle, or whose handles include an
  -- earlier entry's name, IS that entry.
  local function claim(e)
    local fam = tostring(e.family or e.category_key or "?") .. "\0"
    local nk = type(e.name) == "string" and (fam .. e.name:lower()) or nil
    if nk and (seen_names[nk] or seen_terms[nk]) then return false end
    for _t, t in ipairs(e.terms or {}) do
      if seen_names[fam .. t.text:lower()] then return false end
    end
    if nk then seen_names[nk] = true end
    for _t, t in ipairs(e.terms or {}) do seen_terms[fam .. t.text:lower()] = true end
    return true
  end
  local included, skipped = {}, {}
  local function addFrom(result, is_ahead)
    local data = XrayParser.parse(result)
    if not data then return end
    XrayParser.mergeUserAliases(data, user_aliases)
    for _idx, e in ipairs(XrayParser.buildMarkEntities(data)) do
      -- First writer wins across sources (main → sections → ahead): the
      -- ahead rung contributes only entities the position truth lacks
      if claim(e) then
        -- Ahead-only entities paint differently (dashes) — the reader can
        -- tell "new, identification only" from an established mark
        if is_ahead then e.ahead = true end
        ents[#ents + 1] = e
        included[e.category_key] = (included[e.category_key] or 0) + 1
      end
    end
    -- Tally what the category gate dropped — the one line that separates
    -- "entity in a non-marking category" from "entity not in this artifact"
    -- on the next logged round
    for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
      if XrayParser.TEXT_MATCH_EXCLUDED[cat.key] and #cat.items > 0 then
        skipped[cat.key] = (skipped[cat.key] or 0) + #cat.items
      end
    end
    return data
  end
  local main_data
  if art then main_data = addFrom(art.result) end
  for _idx, s in ipairs(st.sections or {}) do addFrom(s.data.result) end
  -- Carried tier (S1 D1/Q1, ref #90): the ledger's stubs mark DOTTED like
  -- live entities — the identity is known and spoiler-safe — and OUTRANK the
  -- ahead peek (first-writer-wins keeps an ahead duplicate from re-tagging
  -- a carried name as dashed). Position in this chain: after the position
  -- truth (main + sections), before the peek.
  if main_data then
    for _idx, e in ipairs(XrayParser.buildLedgerMarkEntities(main_data)) do
      if claim(e) then
        ents[#ents + 1] = e
        included[e.category_key] = (included[e.category_key] or 0) + 1
      end
    end
  end
  -- Predecessor tier (S2 Q4, ref #90): the nearest earlier book's entities
  -- and ITS carried list mark DOTTED like live ones (already-read content;
  -- the card carries the "From <title>" provenance). After every local
  -- source, before the peek — a local duplicate keeps its own style.
  -- S4: every group book the direction rule allows (earlier first, later
  -- only while unprotected, every member of a project) — same style
  for _g, g in ipairs(group_list) do
    for _idx, e in ipairs(XrayParser.buildMarkEntities(g.data)) do
      if claim(e) then
        ents[#ents + 1] = e
        included[e.category_key] = (included[e.category_key] or 0) + 1
      end
    end
    for _idx, e in ipairs(XrayParser.buildLedgerMarkEntities(g.data)) do
      if claim(e) then
        ents[#ents + 1] = e
        included[e.category_key] = (included[e.category_key] or 0) + 1
      end
    end
  end
  if st.ahead then addFrom(st.ahead.result, true) end
  -- Cross-entity containment (B266): an entity whose form sits inside
  -- another entity's longer form ("Kubrick" in "Vivian Kubrick") records
  -- that entity (`longer`: the scan drops its occurrences lying inside
  -- theirs) and the containing forms (`handles`: the name index applies the
  -- same rule to the spacing). Index-time only, so the per-turn scan pays
  -- nothing for it.
  containment(ents, XrayParser)
  st.entities = #ents > 0 and ents or nil
  st.artifact_key = key
  -- the automatic capitals these entities were built with (onNameIndexReady)
  local _auto, auto_sig = ActionCache.autoCaps(st.file)
  st.auto_sig = auto_sig
  forgetPages()
  -- The per-book name index behind the spacing (and Mentions by Chapter):
  -- every form of every marked entity, found in the background
  if st.entities and plugin.ui then
    local forms, seen_f = {}, {}
    for _i, e in ipairs(st.entities) do
      for _f, f in ipairs(e.set and e.set.all or {}) do
        if not seen_f[f] then
          seen_f[f] = true
          forms[#forms + 1] = f
        end
      end
    end
    st.index_forms = forms
    st.index_stamp = require("koassistant.xray.xray_index").stamp(plugin.ui)
    require("koassistant.xray.xray_index").request(plugin.ui, forms, onNameIndexReady)
  end
  local function tally(t)
    local parts = {}
    for k, v in pairs(t) do parts[#parts + 1] = k .. "=" .. v end
    table.sort(parts)
    return table.concat(parts, " ")
  end
  local src = "none"
  if art then
    local pct = art.full_document and 100
        or math.floor((tonumber(art.progress_decimal) or 0) * 100 + 0.5)
    src = (art == st.live and "live@" or "checkpoint@") .. pct .. "%"
  end
  logger.dbg("KOAssistant marks: index rebuilt from " .. src
    .. " +" .. tostring(#(st.sections or {})) .. " sections"
    .. (#group_list > 0 and (" +group:" .. #group_list) or "")
    .. (st.ahead and (" +ahead@" .. math.floor(st.ahead.p * 100 + 0.5) .. "%") or "")
    .. ": " .. tally(included)
    .. (next(skipped) and (" | skipped: " .. tally(skipped)) or ""))
end

local function dedupeMarks(marks)
  local seen, out = {}, {}
  for _i, b in ipairs(marks) do
    local k = tostring(b.x) .. "|" .. tostring(b.y) .. "|" .. tostring(b.w)
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = b
    end
  end
  return out
end

-- Union overlapping same-line boxes into single paint rects (round 3):
-- invertRect is self-cancelling, so two entities matching overlapping spans
-- (Arabic article variants, main+section duplicates) XOR each other back to
-- normal — the only-the-word-tail-marked artifact. Tap targets
-- keep the raw per-entity boxes; only the painted strips merge.
local function mergeLineBoxes(marks)
  local rows = {}
  for _i, m in ipairs(marks) do
    local placed = false
    for _j, row in ipairs(rows) do
      if math.abs(row.y - m.y) < math.max(row.h, m.h) / 2 then
        row.boxes[#row.boxes + 1] = m
        placed = true
        break
      end
    end
    if not placed then
      rows[#rows + 1] = { y = m.y, h = m.h, boxes = { m } }
    end
  end
  local out = {}
  for _i, row in ipairs(rows) do
    table.sort(row.boxes, function(a, b) return a.x < b.x end)
    local cur
    for _j, b in ipairs(row.boxes) do
      if cur and b.x <= cur.x + cur.w then
        local right = math.max(cur.x + cur.w, b.x + b.w)
        local bottom = math.max(cur.y + cur.h, b.y + b.h)
        cur.y = math.min(cur.y, b.y)
        cur.w = right - cur.x
        cur.h = bottom - cur.y
        -- A merged strip stays "ahead" (dashed) only when EVERY contributor
        -- is — an established mark makes the whole strip established
        cur.ahead = cur.ahead and b.ahead or nil
      else
        cur = { x = b.x, y = b.y, w = b.w, h = b.h, ahead = b.ahead }
        out[#out + 1] = cur
      end
    end
  end
  return out
end

-- Words walked past the page edge on each side: a name broken across it
-- still matches (its words there fall off the page's boxes)
local MARGIN_WORDS = 4
-- Pages whose computed marks are kept: flipping back costs nothing
local PAGE_MEMO_SIZE = 6
-- ... and of a PDF or a DjVu, whose pages can stand several on a screen
local PAGES_KEPT = 12

--- The marks of a page from its words, in either kind of book: the names in
--- them (their capitals, a longer name of another entity around one), the
--- spacing from the name index, one mark an entity where not every
--- occurrence is marked.
--- @param pieces table the page's words, `norm` their text as the matcher reads it
--- @param candidates table indices of the entities to look for
--- @param layout table|nil the name index of this layout
--- @param boxesOf function boxesOf(first, last) → the rectangles of those words
local function marksOf(state, pieces, norm, candidates, pageno, layout, boxesOf, dbg)
  local XrayParser = require("koassistant.xray.xray_parser")
  local XrayIndex = require("koassistant.xray.xray_index")
  local ranges = {}
  for k, pc in ipairs(pieces) do ranges[k] = pc.range or false end
  -- The run with its capitals, when a name on it is set to capitals only
  -- (B533 S2): the walk's pieces again, through the builder's unfolded twin
  local keep
  for _k, i in ipairs(candidates) do
    if state.entities[i].set.caps then
      local kb = XrayParser.newPieceNormalizer(true)
      for _q, pc in ipairs(pieces) do kb.add(pc.text) end
      keep = kb.result()
      break
    end
  end
  local occ_by = {}
  for _k, i in ipairs(candidates) do
    local occ = XrayParser.occurrencesIn(norm, state.entities[i].set, nil, keep)
    if #occ > 0 then occ_by[i] = occ end
  end
  -- B266: an occurrence strictly inside a longer entity's occurrence is that
  -- entity's mention (an identical span is the same mention: two entries
  -- sharing a name never cancel each other)
  local final = {}
  for i, occ in pairs(occ_by) do
    local longer = state.entities[i].longer
    if longer then
      local kept = {}
      for _k, o in ipairs(occ) do
        local inside = false
        for _l, j in ipairs(longer) do
          for _m, lo in ipairs(occ_by[j] or {}) do
            if lo[1] <= o[1] and o[2] <= lo[2] and (lo[1] < o[1] or o[2] < lo[2]) then
              inside = true
              break
            end
          end
          if inside then break end
        end
        if not inside then kept[#kept + 1] = o end
      end
      if #kept > 0 then final[i] = kept end
    else
      final[i] = occ
    end
  end
  local marks = {}
  for _k, i in ipairs(candidates) do
    local occ = final[i]
    local ent = state.entities[i]
    local on_page = {}
    for _m, o in ipairs(occ or {}) do
      local f, l = XrayParser.piecesForSpan(ranges, o[1], o[2])
      if f then
        for q = f, l do
          if pieces[q].inside then
            on_page[#on_page + 1] = { o = o, f = f, l = l }
            break
          end
        end
      end
    end
    if #on_page > 0 then
      -- Spacing from the name index: quiet when the entity appeared within
      -- the last N pages (math.huge = first appearance only), measured from
      -- book positions so it is deterministic under back-jumps. An entity
      -- the index does not hold yet marks once per page.
      local suppressed = false
      if layout and state.spacing > 1 then
        local prev = XrayIndex.prevPage(layout, ent.set, ent.handles, pageno)
        if prev and (pageno - prev) < state.spacing then suppressed = true end
      end
      if not suppressed then
        local ent_done = false
        for _m, v in ipairs(on_page) do
          -- Runs of words with text: a ruby reading between two characters
          -- of a name has no width, and its box (above the line) stays unmarked
          local segs, seg_f = {}, nil
          for q = v.f, v.l + 1 do
            if q <= v.l and pieces[q].text ~= "" then
              seg_f = seg_f or q
            elseif seg_f then
              segs[#segs + 1] = { seg_f, q - 1 }
              seg_f = nil
            end
          end
          local added = false
          for _r, seg in ipairs(segs) do
            for _b, box in ipairs(boxesOf(seg[1], seg[2])) do
              -- The matched name or alias as the X-Ray writes it rides
              -- with the mark: a tap opens the card on what the reader
              -- tapped, never on the entry name (an alias mark printing
              -- the entry name revealed the alias link on sight)
              marks[#marks + 1] = { x = box.x, y = box.y, w = box.w, h = box.h,
                name = ent.name, text = ent.set.source[v.o.form] or ent.name,
                ahead = ent.ahead }
              added = true
            end
          end
          if added then ent_done = true end
          -- Any spacing except "every occurrence": one mark per entity
          if state.spacing >= 1 and ent_done then break end
        end
        if dbg and ent_done then dbg.marked = dbg.marked + 1 end
      end
    end
  end
  return marks
end

-- Whether the reader has an entity's kind marked
local function wanted(state, ent)
  return ent.set and (not state.families or state.families[ent.family])
end

-- Where the words of a page stand in the text KOReader has laid out anew.
-- KOReader moves a line there in pieces (the whole line where it fits, else
-- some of its words) and answers for a word with its whole piece, whose
-- underline would run under words that are no name. A word keeps its place
-- within its piece. The engine's record of the pieces is read once a page:
-- KOReader's own look-ups walk through all of it for each word (6 ms a word on
-- a computer, this 0.1 ms a page).
--- @return function box (page's measures) → box there | nil (left out there)
local function laidOutAnew(doc, page)
  local kc = doc.koptinterface:getCachedContext(doc, page)
  local pieces = {}
  for i = 0, kc.rectmaps.n - 1 do
    local r = kc.rectmaps.wrectmap[i]
    -- how large a pixel of the new page is on the printed one
    local across, down = kc.dev_dpi * kc.quality / r.srcdpiw / kc.zoom, kc.dev_dpi * kc.quality / r.srcdpih / kc.zoom
    pieces[i + 1] = { x0 = kc.bbox.x0 + r.coords[0].x * across, y0 = kc.bbox.y0 + r.coords[0].y * down,
      across = across, down = down, x = r.coords[1].x, y = r.coords[1].y, w = r.coords[2].x, h = r.coords[2].y }
  end
  return function(box)
    local cx, cy = box.x + box.w / 2, box.y + box.h / 2
    for _i, p in ipairs(pieces) do
      if cx >= p.x0 and cx <= p.x0 + p.w * p.across and cy >= p.y0 and cy <= p.y0 + p.h * p.down then
        local left, right = (box.x - p.x0) / p.across, (box.x + box.w - p.x0) / p.across
        left, right = math.max(left, 0), math.min(right, p.w)
        return { x = p.x + left, y = p.y + (box.y - p.y0) / p.down, w = right - left, h = box.h / p.down }
      end
    end
  end
end

-- KOReader gives a printed word and the marks printed at it ("Edgar?”") one
-- box, and the line belongs under the name alone, as in an EPUB. What the
-- marks take of that box is told by their number: a stop, a comma or a bracket
-- is about half as wide as a letter, another mark as wide as one (measured on
-- the letters' own places in 87 PDFs: nine of ten lines end within a tenth of
-- their height of where the name does).
local NARROW, NARROW_MARKS = 0.55, {}
for mark in (". , : ; ! ' | ( ) [ ] \u{2018} \u{2019} \u{060C} \u{061B}"):gmatch("%S+") do NARROW_MARKS[mark] = true end
local function breadth(text)
  local sum = 0
  for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do sum = sum + (NARROW_MARKS[ch] and NARROW or 1) end
  return sum
end
--- @param first boolean the name begins in this word (what stands before it is none of it)
--- @param last boolean it ends in it
--- @return number, number the shares of the word's box left and right of the name
local function besideName(word, first, last)
  local name = require("koassistant.xray.xray_parser").trimEdgePunctuation(word)
  local from, to = word:find(name, 1, true)
  if name == "" or not from then return 0, 0 end
  local whole = breadth(word)
  local before = first and breadth(word:sub(1, from - 1)) / whole or 0
  local behind = last and breadth(word:sub(to + 1)) / whole or 0
  if require("koassistant.ui.bidi").hasRTL(word) then return behind, before end
  return before, behind
end

-- One page of a PDF or a DjVu, in its own measures (those of its new layout
-- where KOReader lays its text out anew): a rectangle for each line the words
-- of a name stand on.
local function fixedMarks(state, ui, pageno, stamp, dbg)
  local XrayIndex = require("koassistant.xray.xray_index")
  local doc = ui.document
  local layout = XrayIndex.layout(state.file, stamp)
  local pieces, norm = XrayIndex.pagePieces(doc, pageno, layout)
  if #pieces == 0 then return {} end
  local candidates = {}
  for i, ent in ipairs(state.entities) do
    if wanted(state, ent) then candidates[#candidates + 1] = i end
  end
  for _k, pc in ipairs(pieces) do pc.inside = true end
  local placed = doc.configurable and doc.configurable.text_wrap == 1 and laidOutAnew(doc, pageno)
  return marksOf(state, pieces, norm, candidates, pageno, layout, function(first, last)
    local lines = {}
    for q = first, last do
      local w = pieces[q].word
      local before, behind = besideName(w.word, q == first, q == last)
      local wide = w.x1 - w.x0
      local box = { x = w.x0 + before * wide, y = w.y0, w = (1 - before - behind) * wide, h = w.y1 - w.y0 }
      if placed then box = placed(box) end
      local line = lines[#lines]
      if box and line and math.abs(line.y + line.h / 2 - box.y - box.h / 2) < math.max(line.h, box.h) / 2 then
        local right, foot = math.max(line.x + line.w, box.x + box.w), math.max(line.y + line.h, box.y + box.h)
        line.x, line.y = math.min(line.x, box.x), math.min(line.y, box.y)
        line.w, line.h = right - line.x, foot - line.y
      elseif box and box.w > 0 and box.h > 0 then
        lines[#lines + 1] = { x = box.x, y = box.y, w = box.w, h = box.h }
      end
    end
    return lines
  end, dbg)
end

--- The marks of the visible page(s) [pageno, last]: { {x,y,w,h, name, text,
--- ahead}, ... }. Page-local: the run's text through the one matcher, the
--- word walk only when a name is on it, boxes for the occurrences on the
--- page. A PDF's or a DjVu's are one page's, in the page's measures; in an
--- EPUB's continuous view y counts from the top of the book.
local function computeMarks(state, ui, pageno, last, stamp, dbg)
  if ui.paging then return fixedMarks(state, ui, pageno, stamp, dbg) end
  local XrayParser = require("koassistant.xray.xray_parser")
  local XrayIndex = require("koassistant.xray.xray_index")
  local doc = ui.document
  local run = XrayIndex.pageRun(doc, pageno, last, MARGIN_WORDS)
  if not run then return {} end
  -- Which entities are on the page, and where the last one ends (the walk
  -- stops a few words after it). The book's last page has no run text:
  -- every entity is a candidate and the walk decides.
  local hay = run.text ~= "" and XrayParser.matchNormalize(run.text) or nil
  local candidates, stop = {}, 0
  for i, ent in ipairs(state.entities) do
    if wanted(state, ent) then
      if hay then
        local occ = XrayParser.occurrencesIn(hay, ent.set, nil)
        if #occ > 0 then
          candidates[#candidates + 1] = i
          if occ[#occ][2] > stop then stop = occ[#occ][2] end
        end
      else
        candidates[#candidates + 1] = i
      end
    end
  end
  if #candidates == 0 then return {} end
  local pieces, norm = XrayIndex.walkRun(doc, run, hay and stop or nil)
  if not pieces or #pieces == 0 then return {} end
  local screen_h = require("device").screen:getHeight()
  -- (the engine tells a place from the top of the screen, there for any text of the book)
  local screen_y = scrolls(ui) and doc._document:getCurrentPos()
  local layout = state.spacing > 1 and XrayIndex.layout(state.file, stamp) or nil
  return marksOf(state, pieces, norm, candidates, pageno, layout, function(first, last_word)
    local we = XrayIndex.wordEnd(doc, pieces[last_word])
    local bok, bxs = pcall(doc.getScreenBoxesFromPositions, doc, pieces[first].ws, we, true)
    local on_page = {}
    for _b, box in ipairs(bok and bxs or {}) do
      if box.y and box.h and box.h > 0 then
        if screen_y then
          on_page[#on_page + 1] = { x = box.x, y = box.y + screen_y, w = box.w, h = box.h }
        elseif box.y >= 0 and box.y < screen_h then
          -- Margin words beyond the page land off the screen
          on_page[#on_page + 1] = box
        end
      end
    end
    return on_page
  end, dbg)
end

-- Test seam: the headless probes and unit tests drive the page matcher
-- with a hand-built state (entities, spacing, families, file)
XrayMarks._computeMarks = computeMarks
XrayMarks._containment = containment  -- the hashed pass, checked against the pairwise one in tests

-- How KOReader shows a page. A PDF's or a DjVu's: "" as it is printed, else
-- KOReader's own name (its cache's) for the text laid out anew, which every
-- change of its font, margins or the screen changes. An EPUB's: the engine's
-- name for the whole book's layout, with the left margin, which is none of it
local function layoutOf(ui, page)
  local doc = ui.document
  if ui.rolling then
    return doc._document:getDocumentRenderingHash(true) .. "|" .. doc:getPageMargins().left
  end
  if not (doc.configurable and doc.configurable.text_wrap == 1) then return "" end
  local name = {}
  doc.koptinterface:getContextHash(doc, page, doc:getPageBBox(page), name)
  return table.concat(name, "|")
end

-- The pages on the screen. In an EPUB's continuous view the engine names the
-- one at the screen's top; each after it is in view when its text begins above
-- the screen's foot (where it begins is asked for at every paint, so kept).
local MOST_IN_VIEW = 40  -- a page has a line at least
local function pagesInView(ui)
  if ui.paging then return ui.view:getCurrentPageList() end
  local doc, layout = ui.document, layoutOf(ui)
  if st.tops_layout ~= layout then st.tops, st.tops_layout = {}, layout end
  local pages = { doc._document:getCurrentPage() }
  local foot = doc._document:getCurrentPos() + ui.view.dimen.h
  for page = pages[1] + 1, math.min(pages[1] + MOST_IN_VIEW, doc.info.number_of_pages) do
    if not st.tops[page] then
      local start = require("koassistant.request.context_extractor").startFrom(doc, page)
      st.tops[page] = start and doc._document:getPosFromXPointer(start) or math.huge
    end
    if st.tops[page] >= foot then break end
    pages[#pages + 1] = page
  end
  return pages
end

-- The marks of the pages in view, where they are on the screen now, and
-- whether a page is still to be looked at.
local function inViewNow(ui)
  local SelectionMark = require("koassistant.ui.selection_mark")
  local view, out, unknown = ui.view, {}, false
  local screen_y = ui.rolling and ui.document._document:getCurrentPos()
  -- KOReader draws a plugin's marks over the status bar: a line of text the
  -- foot of the screen cuts has its underline below what is seen of it
  local foot = view.dimen.h - (view.footer_visible and view.footer:getHeight() or 0)
  -- The engine's box of a DjVu's word ends at the ink: a line inside it would
  -- cover the feet of the letters, so it stands under the box
  local under = ui.document.is_djvu and require("koassistant.xray.name_links").thickness() or 0
  for _i, page in ipairs(pagesInView(ui)) do
    local known, layout = st.pages[page], layoutOf(ui, page)
    if not (known and known.gen == st.gen and known.layout == layout) then unknown = true end
    for _m, m in ipairs(known and known.layout == layout and known.marks or {}) do
      local at = screen_y and { x = m.x, y = m.y - screen_y, w = m.w, h = m.h } or SelectionMark.onScreen(ui, page, m)
      if at and at.y + at.h > 0 and at.y + at.h + under <= foot then
        out[#out + 1] = { x = at.x, y = at.y, w = at.w, h = at.h + under, name = m.name, text = m.text, ahead = m.ahead }
      end
    end
  end
  return out, unknown
end

-- (asked inside KOReader's own paint, where an error would end the app)
local function marksInView(ui)
  if st.failed then return {}, false end
  local ok, marks, unknown = pcall(inViewNow, ui)
  if ok then return marks, unknown end
  logger.warn("KOAssistant marks: not drawn in this book:", marks)
  st.failed = true
  return {}, false
end

pageStrips = function(ui)
  local marks, unknown = marksInView(ui)
  if unknown then scanSoon(st.plugin) end
  return mergeLineBoxes(marks)
end

-- The marks on the screen now: a tap's targets (the headless scenarios read them too)
function XrayMarks._pageMarks()
  local ui = st and st.plugin and st.plugin.ui
  if ui and keptByPage(ui) then return (marksInView(ui)) end
  return st and st.page_marks
end

-- One partial refresh over the strips; over the whole page after a change
-- (`whole`), when a mark taken away can lie outside the new ones.
local function repaint(ui, boxes, whole)
  if not ui.dialog then return end
  if whole then
    UIManager:setDirty(ui.dialog, "ui")
  elseif boxes and boxes[1] then
    local Geom = require("ui/geometry")
    local first = boxes[1]
    local rx, ry = first.x, first.y
    local rx2, ry2 = first.x + first.w, first.y + first.h
    for _b = 2, #boxes do
      local b = boxes[_b]
      rx = math.min(rx, b.x)
      ry = math.min(ry, b.y)
      rx2 = math.max(rx2, b.x + b.w)
      ry2 = math.max(ry2, b.y + b.h)
    end
    UIManager:setDirty(ui.dialog, "ui", Geom:new{
      x = math.floor(rx), y = math.floor(ry),
      w = math.ceil(rx2 - rx), h = math.ceil(ry2 - ry),
    })
  end
end

-- A new layout (font, margins, rotation) renumbers the pages: its own name
-- index is found in the background, once per layout.
--- @return string|nil the layout's stamp
local function followLayout(ui)
  local XrayIndex = require("koassistant.xray.xray_index")
  local stamp = XrayIndex.stamp(ui)
  if stamp and st.index_forms and st.index_stamp ~= stamp then
    st.index_stamp = stamp
    XrayIndex.request(ui, st.index_forms, onNameIndexReady)
  end
  return stamp
end

-- The scan where the marks are kept by page: the pages in view that are not
-- known yet, or were found with other names, another index, another layout. A
-- page with no mark is remembered too, so that being painted asks once. Once
-- their lines are drawn the page after them is looked at as well (`next_page`):
-- who reads on finds its lines with the page.
local function scanPages(plugin, ui, token, next_page)
  local time = require("ui/time")
  local t0 = time.now()
  local in_view, pages
  local found, replaced = 0, false
  local ok, err = pcall(function()
    in_view = pagesInView(ui)
    pages = next_page and { next_page } or in_view
    ensureIndex(plugin, require("koassistant.request.context_extractor").currentPage(ui))
    local stamp = followLayout(ui)
    for _i, page in ipairs(pages) do
      local old, layout = st.pages[page], layoutOf(ui, page)
      if not (old and old.gen == st.gen and old.layout == layout) then
        local marks = st.entities and dedupeMarks(computeMarks(st, ui, page, page, stamp)) or {}
        st.pages[page] = { marks = marks, gen = st.gen, layout = layout }
        found = found + #marks
        replaced = replaced or (old ~= nil and #old.marks > 0)
      end
    end
  end)
  if not ok then
    logger.warn("KOAssistant marks: scan failed:", err)
    st.failed = true
    return
  end
  -- What is kept: the pages nearest to the reader's (all those in view, with
  -- as many before them, are never too many). A look ahead leaves what stands
  -- on the screen, though the names' index came in between and it is out of
  -- date: it is looked at again when it is next painted, and takes taps till then
  local kept, here, shown = {}, in_view[1] or 1, {}
  for _i, page in ipairs(next_page and in_view or {}) do shown[page] = true end
  for page, known in pairs(st.pages) do
    if known.gen == st.gen then
      kept[#kept + 1] = page
    elseif not shown[page] then
      st.pages[page] = nil
    end
  end
  table.sort(kept, function(a, b) return math.abs(a - here) < math.abs(b - here) end)
  for i = PAGES_KEPT + 2 * #in_view + 1, #kept do st.pages[kept[i]] = nil end
  if st.debug then
    logger.dbg("KOAssistant marks dbg: pages=" .. table.concat(pages, ",") .. " ents=" .. tostring(st.entities and #st.entities)
      .. " new marks=" .. found .. " total=" .. string.format("%.0f", time.to_ms(time.now() - t0)) .. "ms")
  end
  if next_page then return end
  if found > 0 or replaced then repaint(ui, mergeLineBoxes((marksInView(ui))), replaced) end
  -- (not where KOReader lays a PDF's text out anew: it would have to do so for that page first)
  local after = (in_view[#in_view] or 0) + 1
  if st.entities and after <= ui.document.info.number_of_pages and (ui.rolling or layoutOf(ui, after) == "")
      and not (st.pages[after] and st.pages[after].gen == st.gen) then
    UIManager:scheduleIn(0.1, function() XrayMarks._scanTick(plugin, after, token, true) end)
  end
end

-- Whether crengine draws something of the reader's on an EPUB's page that a
-- scan would take away: every range read (getTextFromXPointers) re-selects,
-- and a selection is how it draws the hits of KOReader's search, the words the
-- reader holds and the passage an answer is about (selection_mark.lua). It is
-- missed once the page is drawn anew: KOReader shows its picture of the page
-- until the reader scrolls or turns it. (The text KOReader calls selected can
-- stay behind when the selection is gone; the place of the hold does not.)
local function inUse(ui)
  local search = ui.search
  if search and (search._koassistant_search_session
      or (search.search_dialog and UIManager:isWidgetShown(search.search_dialog))) then
    return true
  end
  -- KOReader's small window that goes through its list of all results is told
  -- by its button: the search module keeps nothing that names it
  local top = UIManager:getTopmostVisibleWidget()
  if top and top.getButtonById and top:getButtonById("result_counter") then return true end
  local kept = require("koassistant.ui.selection_mark").current
  return (ui.highlight ~= nil and ui.highlight.hold_pos ~= nil) or (kept ~= nil and kept.kind == "native")
end

--- One deferred scan step: the visible page's marks (memoized for the last
--- few pages), then ONE partial refresh sized to the strips — a mark-free
--- page schedules nothing and refreshes nothing.
--- @param ahead boolean|nil a page that is not in view yet, where the marks are kept by page
function XrayMarks._scanTick(plugin, pageno, token, ahead)
  if not st or st.scan_token ~= token then return end
  local ui = plugin and plugin.ui
  if not (ui and ui.document and (ui.rolling or ui.paging)) then return end
  if ui.document.file ~= st.file then return end
  -- What stands down asks again when the page is next painted: KOReader paints
  -- it when a selection goes (a search's end scans by itself: syncXrayMarks)
  if ui.rolling and inUse(ui) then
    st.owed = pageno
    return
  end
  if keptByPage(ui) then return scanPages(plugin, ui, token, ahead and pageno or nil) end
  local ok, err = pcall(function()
    local time = require("ui/time")
    local t0 = time.now()
    ensureIndex(plugin, pageno)
    if not st.entities or #st.entities == 0 then
      -- Nothing to mark (an X-Ray deleted under the page, refresh): what
      -- was drawn goes
      if st.paint_boxes and ui.dialog then UIManager:setDirty(ui.dialog, "ui") end
      st.page_marks, st.paint_boxes, st.full_refresh = nil, nil, nil
      return
    end
    local idx_ms = time.to_ms(time.now() - t0)
    local doc = ui.document
    local total = doc.info and doc.info.number_of_pages or pageno
    local okv, visible = pcall(doc.getVisiblePageCount, doc)
    local last = math.min(total, pageno + math.max(1, okv and tonumber(visible) or 1) - 1)
    local stamp = followLayout(ui)
    local key = table.concat({ tostring(stamp), tostring(pageno), tostring(last),
      tostring(st.artifact_key), tostring(st.spacing), tostring(st.families_key),
      tostring(st.index_rev or 0) }, "|")
    st.page_memo = st.page_memo or {}
    st.page_memo_order = st.page_memo_order or {}
    local dbg = st.debug and { marked = 0 } or nil
    local marks = st.page_memo[key]
    local cached = marks ~= nil
    if not cached then
      marks = computeMarks(st, ui, pageno, last, stamp, dbg)
      st.page_memo[key] = marks
      local order = st.page_memo_order
      order[#order + 1] = key
      while #order > PAGE_MEMO_SIZE do
        st.page_memo[table.remove(order, 1)] = nil
      end
    end
    if #marks > 0 then
      st.page_marks = dedupeMarks(marks)
      st.paint_boxes = mergeLineBoxes(st.page_marks)
    else
      -- (a refresh keeps the old marks drawn until here)
      st.page_marks, st.paint_boxes = nil, nil
    end
    -- Timing line (the device-slowness arbiter): dbg level, and COUNTS,
    -- never the entity names (book content stays out of crash.log)
    if dbg then
      logger.dbg("KOAssistant marks dbg: page " .. tostring(pageno)
        .. " ents=" .. tostring(#st.entities)
        .. " marked=" .. (cached and "memo" or tostring(dbg.marked))
        .. " boxes=" .. tostring(st.page_marks and #st.page_marks or 0)
        .. " idx=" .. string.format("%.0f", idx_ms)
        .. "ms total=" .. string.format("%.0f", time.to_ms(time.now() - t0)) .. "ms")
    end
    -- (sync and the like set full_refresh)
    repaint(ui, st.paint_boxes, st.full_refresh)
    st.full_refresh = nil
  end)
  if not ok then
    logger.warn("KOAssistant marks: scan failed:", err)
    st.page_marks = nil
    st.paint_boxes = nil
  end
end

--- Per-page-turn entry. Called from AskGPT:onPageUpdate (inside the
--- dispatch, BEFORE the repaint) and from sync() for the current page.
--- Synchronous work is only what must not wait: clearing stale boxes (the
--- fresh page must never paint the old page's marks); the actual scan runs
--- SCAN_SETTLE_S after the turn (round 7 moved it off the dispatch — the
--- turn waited on searches and boxes; round 9 added the settle so rapid
--- flipping pays nothing per page) — and the search-session state machine.
function XrayMarks.onPageTurn(plugin, pageno)
  if not st then return end
  local ui = plugin and plugin.ui
  if not (ui and ui.document and (ui.rolling or ui.paging) and pageno) then return end
  if ui.document.file ~= st.file then return end
  -- A PDF's marks go with their page. The scan is for the reader's new place:
  -- the upcoming names come from the checkpoint nearest to it
  if ui.paging then return scanSoon(plugin) end
  st.page_marks, st.paint_boxes, st.owed = nil, nil, nil

  -- A live search session owns the page visuals: the scan's range reads
  -- (getTextFromXPointers) re-select in crengine, and that clears the
  -- session's hit highlighting (round 3, device: "hits are no longer
  -- highlighted"). The session flag is set by the onShowSearchDialog wrap
  -- BEFORE the initial jump (do_search runs before UIManager:show, so
  -- isWidgetShown alone misses the first hit); once the dialog has been
  -- seen shown, its close ends the session and marks resume.
  local search = ui.search
  local sd = search and search.search_dialog
  if sd and UIManager:isWidgetShown(sd) then
    search._koassistant_search_session = "shown"
    -- Invalidate any in-flight scan too
    st.scan_token = (st.scan_token or 0) + 1
    return
  end
  local sess = search and search._koassistant_search_session
  if sess == true then
    st.scan_token = (st.scan_token or 0) + 1
    return
  elseif sess then
    -- Was shown, now closed: session over
    search._koassistant_search_session = nil
  end

  scanSoon(plugin, pageno)
end

--- d2 tap layer (round 2): entity name under a tap, or nil. The FULL word
--- box is the target (the painted strip alone would be a sliver); small
--- padding helps e-ink finger accuracy. Gated on the tap setting per call.
--- @param plugin table AskGPT instance
--- @param ges table Tap gesture ({pos = {x, y}})
--- @return string|nil entity name
--- @return table|nil word box {x, y, w, h} (screen coords, fresh copy) —
---   anchors the floating-popup card style
function XrayMarks.tapTarget(plugin, ges)
  local marks = XrayMarks._pageMarks()
  if not (marks and ges and ges.pos) then return nil end
  local features = plugin and plugin.settings
      and plugin.settings:readSetting("features") or {}
  -- Book override > global (2026-08-15: the popup's quick settings write the
  -- book layer; sidecar reads are memory-cached, so this stays a cheap tap)
  local marking = require("koassistant.books.book_settings").resolveXrayMarking(
      plugin and plugin.ui and plugin.ui.doc_settings, features)
  if not marking.tap then return nil end
  local Screen = require("device").screen
  local pad = Screen:scaleBySize(3)
  local tx, ty = ges.pos.x, ges.pos.y
  for _i, m in ipairs(marks) do
    if tx >= m.x - pad and tx <= m.x + m.w + pad
        and ty >= m.y - pad and ty <= m.y + m.h + pad then
      -- The tapped TEXT (name or alias as it stands in the book), so the
      -- card resolves it like a long-press would and shows what was tapped
      return m.text or m.name, { x = m.x, y = m.y, w = m.w, h = m.h }
    end
  end
  return nil
end

--- The X-Ray changed under the open page (a name added, renamed or set to
--- capitals, an entry merged or deleted, a write): the index reloads and the
--- page scans again, the marks drawn staying until the new ones land (one
--- repaint, no blink). Nothing while the marks are off: sync's teardown
--- would stop the name index's background pass, which Mentions and Mentions
--- by Chapter may have queued.
function XrayMarks.refresh(plugin)
  local ui = plugin and plugin.ui
  if not (st and ui and ui.document and (ui.rolling or ui.paging) and ui.document.file == st.file) then return end
  st.stamps = nil
  st.artifact_key = nil
  forgetPages()
  st.full_refresh = true
  local pageno = require("koassistant.request.context_extractor").currentPage(ui)
  if not pageno then return end
  -- (a search session, a selection: the tick stands down itself)
  scanSoon(plugin, pageno)
end

--- Install/refresh/remove per settings + book state. Call on reader ready,
--- setting changes, and whenever a surface wants marks to reflect NOW.
function XrayMarks.sync(plugin)
  local ui = plugin and plugin.ui
  local features = plugin and plugin.settings
      and plugin.settings:readSetting("features") or {}
  -- Opt-out since round 10 (default ON — read pattern must match the schema
  -- default): nil counts as enabled, explicit false is the opt-out.
  -- 2026-08-15: book override > global (the X-Ray popup's quick settings
  -- write the book layer, Settings menu stays the global default)
  local marking = require("koassistant.books.book_settings").resolveXrayMarking(
      ui and ui.doc_settings, features)
  local eligible = marking.enabled
      and ui and ui.document and (ui.rolling or ui.paging) and ui.view
  if not eligible then
    -- the marks stand down (a search, a settings row): the name index's
    -- background pass is the book's and goes on, the Mentions and Mentions
    -- by Chapter views read it (the sweep of 2026-11-06)
    XrayMarks.teardown(plugin, { keep_index = true })
    return
  end

  if not (st and st.file == ui.document.file) then
    st = { file = ui.document.file, pages = {} }
  end
  st.failed = nil
  st.plugin = plugin
  -- Density → spacing (round 7): "all" marks every occurrence, "first" once
  -- per page, "10"/"25" only after that many pages unseen, "once" only the
  -- first appearance in the book. Default flipped to "10" round 9 —
  -- returning names stand out, constant companions stay quiet.
  local density = marking.density
  if density == "all" then
    st.spacing = 0
  elseif density == "once" then
    st.spacing = math.huge
  else
    st.spacing = tonumber(density) or 1
  end
  st.debug = features.debug and true or nil
  -- Settings changed: the next completed scan must repaint the WHOLE page —
  -- its region refresh is sized to the NEW marks, and a mode change that
  -- shrinks the set would leave removed marks visible outside it
  st.full_refresh = true
  local fam = marking.families
  st.families_key = fam or "all"
  forgetPages()
  if fam == "people" then
    st.families = { people = true }
  elseif fam == "people_places" then
    st.families = { people = true, places = true }
  else
    st.families = nil
  end
  -- Settings may have changed what the index feeds on — force a re-pick.
  -- st.stamps too (P5 device round): the sections + ahead-rung snapshot only
  -- refreshes when file stamps change, so a flip of Names from Later Pages
  -- kept the STALE st.ahead until the book was reopened.
  st.artifact_key = nil
  st.stamps = nil

  if not ui.view.view_modules[MODULE_NAME] then
    ui.view:registerViewModule(MODULE_NAME, paint_widget)
  end
  XrayMarks.onPageTurn(plugin, require("koassistant.request.context_extractor").currentPage(ui))
  -- (marks kept by page stay until the scan has the new ones)
  if ui.dialog and not keptByPage(ui) then
    UIManager:setDirty(ui.dialog, "ui")
  end
end

function XrayMarks.teardown(plugin, opts)
  local ui = plugin and plugin.ui
  local was_painting = st and (st.paint_boxes or next(st.pages) ~= nil)
  st = nil
  -- The background name-index pass goes with the book (a close), not with
  -- the marks alone (opts.keep_index: sync's stand-down)
  if not (opts and opts.keep_index) then
    require("koassistant.xray.xray_index").stop(true)
  end
  if ui and ui.view and ui.view.view_modules
      and ui.view.view_modules[MODULE_NAME] then
    ui.view.view_modules[MODULE_NAME] = nil
    if was_painting and ui.dialog then
      UIManager:setDirty(ui.dialog, "ui")
    end
  end
end

return XrayMarks
