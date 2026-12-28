--[[--
Per-book (per-document) settings.

Shared home for settings that can be overridden per book: what the text is (its
Type), the domain, spoiler protection, book info, the AI's title and author, and
per-action settings (quiz, language). Reachable from the input dialog, the Quick
Settings panel, the Quick Actions panel, and the file browser.
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local DomainLoader = require("koassistant.prompts.domain_loader")
local Languages = require("koassistant.core.languages")
-- Track 37: per-book keys live in the plugin's own sidecar file; every public
-- entry wraps the DocSettings it is handed (a raw ui.doc_settings from any
-- caller becomes a BookStore facade; facades pass through unchanged)
local BookStore = require("koassistant.storage.book_store")
local WorkType = require("koassistant.books.work_type")
local TypeSigns = require("koassistant.books.type_signs")
local DOIResolver = require("koassistant.books.doi_resolver")

local BookSettings = {}

-- Per-book DocSettings sidecar keys.
-- AI title/author are tri-state: nil = use the book's real metadata; "" = send empty
-- (suppress entirely); any other string = that custom value.
BookSettings.KEY_AI_TITLE = "koassistant_book_ai_title"
BookSettings.KEY_AI_AUTHOR = "koassistant_book_ai_author"
BookSettings.KEY_SPOILER_FREE = "koassistant_book_spoiler_free"  -- true | false | nil(=follow global)
-- Book-info level: what the AI is told about the book with every request (the
-- [Context] book line of the freeform Send and the include_book_context actions;
-- B500 moved its rows under privacy). "none" = nothing that names the book: no
-- book line, and the title, author and DOI placeholders in action prompts read
-- "this book" / nothing (message_builder) | "title" | "basic" (title+author) |
-- "full" (+position) | nil(=follow global).
BookSettings.KEY_BOOK_INFO = "koassistant_book_info_level"
-- Per-book quiz overrides. Sparse table; each field nil = follow global:
--   enabled (true|false; suppress-only — can't force-on a globally-disabled chapter quiz),
--   count, difficulty, mc, sa, essay, chapter_depth, min_pages, min_minutes.
BookSettings.KEY_QUIZ = "koassistant_book_quiz"

--- Resolve the effective book-info level for a book: a run option or the
-- dialog's own switch > per-book override > global default ("basic"). The
-- Quick preset has no say (its Leave Book Info Out switch was removed
-- 2026-10-20 before the tag: book info has one home per scope).
-- @return "none" | "title" | "basic" | "full"
function BookSettings.resolveBookInfoLevel(doc_settings, features)
    -- A run option from the hold menu (B345; Without book info / With book
    -- info, 2026-10-19): on the request's config before the bake consumes
    -- _run_variant, as _run_book_info after it. "on" means the level in
    -- effect, and Title & author where that level is None.
    local run = features and (features._run_book_info
        or (type(features._run_variant) == "table" and features._run_variant.book_info)) or nil
    -- The dialog's own switch (the gear menu's Send book info, _session_book_info:
    -- true = on, false = off for this chat), under a run option
    if run == nil and features and features._session_book_info ~= nil then
        run = features._session_book_info and "on" or "none"
    end
    if run == "none" then return "none" end
    doc_settings = BookStore.wrap(doc_settings)
    local per_book = doc_settings and doc_settings:readSetting(BookSettings.KEY_BOOK_INFO)
    local level = per_book
    if level == nil then level = (features and features.book_info_in_chat) or "basic" end
    if run == "on" and level == "none" then return "basic" end
    return level
end

--- THE spoiler-posture resolver (Track 36 / spoiler_posture_plan.md §2): one
-- rule, two layers. Request layer (prompts, tool reading clamps, scope
-- checks): session chip > the text's Type, where somebody picked it > finished
-- book > per-book override > the Type a sign in the file says it has > global.
-- Mechanical layer (X-Ray installs/promotion): the same MINUS the
-- session chip — by design a per-chat toggle must never silently reinstall a
-- different X-Ray version for the book, so opts.session is ignored there.
-- A Type with nothing in it to spoil (a paper, an article, a manual, a
-- textbook, an academic book; Research Mode set before it, which reads as
-- Paper) disables spoiler protection OUTRIGHT for the whole text, even over
-- an explicit per-book spoiler override, where it was PICKED, for the text,
-- its group, its folder or all. A paper or an article that only its file says
-- it is (resolveType: a short one, never whatever has a DOI) starts without
-- protection, and what somebody set for it (KEY_SPOILER_FREE) stands over that.
-- A book marked Finished (KOReader's summary.status == "complete") stands
-- protection down the same way (maintainer 2026-08-11): there is nothing
-- left to protect, so a re-reader can flip around without touching their
-- spoiler settings. The stored settings stay untouched — un-finishing the
-- book restores whatever was set. Like the Type this beats the per-book
-- override (it is a factual signal, not a preference); the session chip
-- still wins in the request layer (an explicit "No spoilers" tap is
-- honored even on a finished book).
-- @param doc_settings table|nil The book's DocSettings (live instance for open books)
-- @param features table|nil
-- @param opts table|nil { layer = "request" (default) | "mechanical",
--   session = true|false|nil — the Spoiler chip's per-chat value, if the
--   call site has one }. (The S5 `ignore_finished` opt is gone: since S6,
--   2026-09-04, Finished counts for the cross-book chain too — main.lua's
--   chain predicate reads this resolver as is.)
-- @return table { protected = boolean, reason = "session"|"type"|
--   "finished"|"book"|"global"|"default", layer = the resolved layer,
--   type = the Type that turned it off (reason "type"), found = the sign it is
--   known by, where nobody picked it }.
--   "default" = nothing set anywhere (the schema default: protection ON
--   since the §4.3 flip) — kept distinct from an explicit global value so
--   the flip lives in exactly one branch.
function BookSettings.resolveSpoilerPosture(doc_settings, features, opts)
    doc_settings = BookStore.wrap(doc_settings)
    opts = opts or {}
    local layer = opts.layer == "mechanical" and "mechanical" or "request"
    if layer == "request" and opts.session ~= nil then
        return { protected = opts.session == true, reason = "session", layer = layer }
    end
    local t = BookSettings.resolveType(doc_settings, features)
    local by_type = t.nothing_to_spoil
        and { protected = false, reason = "type", type = t.type, found = t.found, layer = layer }
    if by_type and not t.found then return by_type end
    local summary = doc_settings and doc_settings:readSetting("summary")
    if summary and summary.status == "complete" then
        return { protected = false, reason = "finished", layer = layer }
    end
    local book = doc_settings and doc_settings:readSetting(BookSettings.KEY_SPOILER_FREE)
    if book ~= nil then
        return { protected = book == true, reason = "book", layer = layer }
    end
    if by_type then return by_type end
    local global = features and features.spoiler_free_chat
    if global ~= nil then
        return { protected = global == true, reason = "global", layer = layer }
    end
    return { protected = true, reason = "default", layer = layer }
end

--- The Type of a text that has nothing in it to spoil (resolveType); nil for any
--- other text.
--- @return string|nil
function BookSettings.typeWithoutSpoilers(doc_settings, features)
    local t = BookSettings.resolveType(doc_settings, features)
    return t.nothing_to_spoil and t.type or nil
end

--- The row "Spoiler protection" of a screen about a book, a group or a folder:
--- what is stored there, in words, and what turns protection off where that says On.
function BookSettings.spoilerRow(stored, doc_settings, features)
    local on = doc_settings:readSetting(BookSettings.KEY_SPOILER_FREE)
    if on == nil then on = features.spoiler_free_chat ~= false end
    local posture = on and BookSettings.resolveSpoilerPosture(doc_settings, features) or {}
    if posture.reason == "type" then
        return T(_("Spoiler protection: %1 (off: Type is %2)"), stored, WorkType.label(posture.type))
    elseif posture.reason == "finished" then
        return T(_("Spoiler protection: %1 (off: book finished)"), stored)
    end
    return T(_("Spoiler protection: %1"), stored)
end

--- That row for a book.
function BookSettings.spoilerRowText(doc_settings, features)
    local value = doc_settings:readSetting(BookSettings.KEY_SPOILER_FREE)
    local label
    if value == nil then
        label = T(_("Follow global (%1)"), features.spoiler_free_chat ~= false and _("On") or _("Off"))
    else
        label = value and _("On") or _("Off")
        label = BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_SPOILER_FREE, label) or label
    end
    return BookSettings.spoilerRow(label, doc_settings, features)
end

--- Effective spoiler protection for a book — the REQUEST layer of
-- resolveSpoilerPosture without a session value (the Spoiler chip stays the
-- caller's concern at sites that carry one).
-- @return boolean
function BookSettings.resolveSpoilerFree(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    return BookSettings.resolveSpoilerPosture(doc_settings, features).protected
end

--- Whether a request's highlights and notes stop at the reader's place: a
-- request that keeps to that place sends nothing marked on later pages (the
-- maintainer, 2026-12-21: "if it doesnt send book text, why should it send
-- notes pertaining to later, un sent book text"). THE one decision: the
-- dispatch's extraction, the question before it and a chat about an X-Ray
-- entry all ask here. True while spoiler protection holds for the run's book
-- (the request layer: the chat's chip, the text's Type, a finished book, the
-- book's row, the global setting). An action's `skip_spoiler` is NOT read:
-- that flag says who words the reminder (Recap and Analyze Notes state the
-- place in their own prompts), and what such a run sends follows the place
-- all the same. False for a run that reaches past the place on the reader's
-- own word: a complete run (Analyze Notes (complete), an update to the end, a
-- whole-book X-Ray), a section or a range confirmed past the place. False
-- for a general or a library run and for a highlight-shaped run of no book.
-- @param doc_settings table|nil the run's book
-- @param features table|nil the request's features (its transient flags)
-- @param opts table|nil { session = the chat's Spoiler chip (nil = none),
--   context = the run's context when the caller knows it }
-- @return boolean
function BookSettings.notesStopAtPlace(doc_settings, features, opts)
    features = features or {}
    opts = opts or {}
    if opts.context == "general" or opts.context == "library"
            or features.is_general_context or features.is_library_context then
        return false
    end
    if features._xray_entry_book == false then return false end
    if features._complete_analysis or features._update_to_full_progress
            or features._full_document_xray or features._spoiler_scope_consent then
        return false
    end
    return BookSettings.resolveSpoilerPosture(doc_settings, features, { session = opts.session }).protected == true
end

--- The X-Ray version machinery's view of the posture (xray_ecosystem_plan.md
-- 50(f)+(g)) — the MECHANICAL layer of resolveSpoilerPosture: session/per-chat
-- toggles are never consulted (posture is a persisted-settings decision that
-- outlives any one request).
-- @param doc_settings table|nil The book's DocSettings (live instance for open books)
-- @param features table|nil
-- @return string posture "track" (promotion follows the reading position) |
--   "full" (the newest built version installs as soon as it is ready)
-- @return string reason "type" | "finished" | "book" | "global" (the
--   resolver's "default" collapses into "global" — callers only label
--   layers, and nothing-set IS the global state)
-- @return string|nil type the Type that turned protection off (reason "type")
function BookSettings.resolveXrayPosture(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local p = BookSettings.resolveSpoilerPosture(doc_settings, features, { layer = "mechanical" })
    local reason = p.reason == "default" and "global" or p.reason
    return p.protected and "track" or "full", reason, p.type
end

--- Effective domain for a book: book override > global selected_domain; the
-- "_none" sentinel is an explicit no-domain override for the book. Pure. The
-- ACTION layer (prompt.domain pins) stays at the call sites that have an
-- action. (Consolidation round P1 — this fold used to be re-derived inline at
-- every consumer.)
-- @param doc_settings table|nil
-- @param features table|nil the features table holding selected_domain
-- @return string|nil effective domain id
-- @return string|nil layer "book" | "global" | nil — nil = no domain anywhere;
--   "book" with a nil id = the explicit no-domain override
function BookSettings.resolveDomain(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local book = doc_settings and doc_settings:readSetting(BookSettings.KEY_DOMAIN) or nil
    if book == "_none" then return nil, "book" end
    if book ~= nil then return book, "book" end
    local global = features and features.selected_domain or nil
    if global ~= nil then return global, "global" end
    return nil, nil
end

-- ── What a text is: its Type (B973; what each one means: koassistant/books/work_type.lua) ──
-- ONE value in place of three switches that did not know each other: the word
-- the model is told, Research Mode, the type of new X-Rays. A text, the group it
-- follows, its folder and all of them together hold it like every per-book value
-- (KEY_TYPE; features.work_type). What a reader set with the two older switches
-- goes on counting until a Type is picked at that place: Research Mode as a Type
-- (On = Paper; Off = Automatic, under which a DOI then says nothing), the type of
-- new X-Rays as that alone (resolveXrayType).

-- A key's value with the place it comes from, in one read (layerOf's answer)
local function valueAt(doc_settings, key)
    if not doc_settings then return nil end
    if type(doc_settings.lookup) == "function" then return doc_settings:lookup(key) end
    local layer, source = BookSettings.layerOf(doc_settings, key)
    if not layer then return nil end
    return doc_settings:readSetting(key), layer, source
end

-- How near to the text a place is: the text itself, its group, then the folders,
-- a deeper one (the longer path) before those above it; -1 = no place at all
local function nearness(layer, source)
    if layer == "own" then return math.huge end
    if layer == "group" then return 1e9 end
    if layer == "folder" then return #source end
    return layer == "global" and 0 or -1
end

-- The Type picked as such, without what the older settings stand for
-- @return string|nil value, string|nil layer, string|nil source
local function typeAt(doc_settings, features)
    local value, layer, source = valueAt(doc_settings, BookSettings.KEY_TYPE)
    value = WorkType.clean(value)
    if value then return value, layer, source end
    value = WorkType.clean(features and features.work_type)
    if value then return value, "global" end
    return nil
end

--- The Type somebody set for a text, and where: the nearest place that says
--- something decides, and in one place a Type stands over Research Mode.
--- @param doc_settings table|nil a book's, a group's or a folder's settings
--- @param features table|nil
--- @return table { value = a value of WorkType (WorkType.AUTO too), nil = nobody
---   set one; layer = layerOf's, or "global"; source = the group's id, or the
---   folder; older = it was set as Research Mode }
function BookSettings.pickedType(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local value, layer, source = typeAt(doc_settings, features)
    local research, r_layer, r_source = valueAt(doc_settings, BookSettings.KEY_RESEARCH)
    if r_layer == nil and features and features.research_mode == true then research, r_layer = true, "global" end
    if nearness(r_layer, r_source) > nearness(layer, source) then
        return { value = research == true and "paper" or WorkType.AUTO, layer = r_layer, source = r_source, older = true }
    end
    return { value = value, layer = layer, source = source }
end

-- Whether a text is as long as a book: 100 pages of a PDF, about 30,000 words of
-- a text that flows (KOReader's page count, by the screen it was opened on)
-- @return boolean|nil nil = it was never opened, so nobody has counted
local function isLong(doc_settings)
    local pages = tonumber(doc_settings and doc_settings:readSetting("doc_pages")) or 0
    if pages < 1 then return nil end
    return pages >= 150 or pages >= 100 and BookSettings.isPageBased(nil, doc_settings:readSetting("doc_path"))
end

-- What a sign in a text's file says it is; the first that says something decides:
-- a DOI (arXiv's number is one), its first page, where it was saved from, a book's
-- number. What is a sign: koassistant/books/type_signs.lua. The open text's first
-- page is read here, the first time anybody asks (DOIResolver.ofText).
-- @param doi string|nil the DOI a request knows
-- @param no_papers boolean|nil nothing is taken for a paper here
-- @return string|nil a listed Type; nil = no sign
-- @return string|nil the sign: "doi" | "page" | "web" | "number"
-- @return boolean|nil whether there is nothing in it to spoil: an article, a paper
--   known to be short or to be arXiv's. Not whatever has a DOI: a novel of a
--   university press has one too
local function signOf(doc_settings, doi, no_papers)
    if not no_papers then
        local long = isLong(doc_settings)
        doi = doi or DOIResolver.ofText(doc_settings)
        if doi then
            local arxiv = TypeSigns.isArxiv(doi)
            if long and not arxiv then return "academic_book", "doi" end
            return "paper", "doi", arxiv or long == false
        end
        if long == false and doc_settings:readSetting("koassistant_first_page") == "paper" then
            return "paper", "page", true
        end
    end
    local props = doc_settings and doc_settings:readSetting("doc_props") -- raw-props: identifiers and series
    if TypeSigns.fromTheWeb(props, doc_settings and doc_settings:readSetting("doc_path")) then
        return "article", "web", true
    end
    if TypeSigns.hasBookNumber(props) then return "book", "number" end
    return nil
end

--- What a text is, as far as anybody knows: the Type that was set for it, else
--- what a sign in its file says. THE one decision, for every request and every
--- screen.
--- @param opts table|nil { doi = the DOI a request knows; else DOIResolver.ofText's }
--- @return table pickedType's answer with `type` = a listed Type or a word of the
---   reader's own, nil = nothing is known; `found` = the sign that says so (signOf's);
---   `nothing_to_spoil`
function BookSettings.resolveType(doc_settings, features, opts)
    doc_settings = BookStore.wrap(doc_settings)
    local out = BookSettings.pickedType(doc_settings, features)
    if out.value and out.value ~= WorkType.AUTO then
        out.type, out.nothing_to_spoil = out.value, WorkType.nothingToSpoil(out.value)
    else
        -- (where Research Mode was turned off before there was a Type, a DOI and a
        -- paper's first page say nothing)
        out.type, out.found, out.nothing_to_spoil = signOf(doc_settings, opts and opts.doi, out.older)
    end
    return out
end

--- The word a request uses for a text ("paper"); nil where nothing is known of it.
function BookSettings.typeWord(doc_settings, features, opts)
    return WorkType.word(BookSettings.resolveType(doc_settings, features, opts).type)
end

--- Whether requests about a text are handled as research (the note in the system
--- text, a paper's own prompt for an action that has one, the web for actions that
--- otherwise never search): a paper, and any text with a DOI whose Type nobody set.
function BookSettings.resolveResearch(doc_settings, features, opts)
    local t = BookSettings.resolveType(doc_settings, features, opts)
    return t.found == "doi" or WorkType.isResearch(t.type)
end

-- Per-book Text Search posture ("off" | "manual" | "auto" | nil = follow global).
BookSettings.KEY_TOOLS = "koassistant_book_tools"

-- Per-book Automatic X-Ray (xray_ecosystem_plan.md §7 P1): "on" | "off" | nil =
-- follow global. "on" = the full bundle for THIS book — auto-create + auto-update
-- (+ promotion, which is unconditional anyway) — standalone, no global master
-- needed. Legacy boolean true (the pre-tri-state double-opt-in) is honored as
-- "on" only when the one-time migration recorded the old master as enabled —
-- with the old master off, stored opt-ins were inert and must not re-activate.
BookSettings.KEY_XRAY_AUTO = "koassistant_book_xray_auto"
-- (KEY_XRAY_COVERAGE_ASKED, the coverage ask's once-per-book stamp, retired
-- 2026-09-04 with first-build automation; a stale value in an old sidecar
-- file is inert.)
-- Round 21 (unified checkpoint engine): per-book coverage GOAL bounding the
-- checkpoint grid — a ratio for section-end targets; nil = whole book. Written
-- by the Create form's "as I read" pick under section-end coverage and by the
-- Extend-coverage chooser; the auto scheduler idles once the goal is reached.
BookSettings.KEY_XRAY_GOAL = "koassistant_book_xray_goal"
-- Device round 2026-08-05 (item 50 round 5): mechanical promotion hold: it
-- pins checkpoint promotion to position-following while the spoiler posture is
-- FULL, for readers who want X-Rays by position without spoiler protection
-- (prompts and build cadence untouched). "position" = the reader's own pick
-- (X-Ray updates, Switch back to your position). "installed" (B1078) = an
-- older version installed by hand: it ends by itself once the reader builds a
-- new version or no further checkpoint is left (AskGPT:_settleXrayInstallHold).
-- Both go with a deliberate newest/complete install and with the X-Ray.
BookSettings.KEY_XRAY_PROMOTION = "koassistant_book_xray_promotion"
-- Spacing slice (2026-08-14): per-book checkpoint spacing (a ratio, e.g. 0.10).
-- nil = the pages-per-rung formula (XrayAuto.ladderSpacingFor). Written by the
-- authoring form's spacing row and the first-spend coverage ask; read through
-- AskGPT:_xrayLadderSpacing at every planning site. A change only affects
-- checkpoints planned from now on — plans always start at the ladder top, so
-- built rungs keep their spans by construction.
BookSettings.KEY_XRAY_SPACING = "koassistant_book_xray_spacing"
-- X-Ray marking overrides (2026-08-15 device round, maintainer: "changing
-- density, visual stuff, from the X-Ray popup should be book settings"): the
-- popup's Marking quick settings write THESE (nil = follow global); the
-- Settings menu rows stay the global defaults.
BookSettings.KEY_XRAY_MARKING = "koassistant_book_xray_marking"                    -- true | false | nil
BookSettings.KEY_XRAY_MARKING_DENSITY = "koassistant_book_xray_marking_density"    -- "all"|"first"|"10"|"25"|"once" | nil
BookSettings.KEY_XRAY_MARKING_FAMILIES = "koassistant_book_xray_marking_families"  -- "all"|"people"|"people_places" | nil
BookSettings.KEY_XRAY_MARKING_TAP = "koassistant_book_xray_marking_tap"            -- true | false | nil
BookSettings.KEY_XRAY_AHEAD = "koassistant_book_xray_ahead"                        -- true | false | nil (Upcoming Entities peek)
-- Round 5 (2026-08-16, maintainer: "yes per book"): the two lookup-side
-- settings join the per-book pattern after all. The card key folds the global
-- landing+style PAIR into one three-way value.
BookSettings.KEY_XRAY_INTERCEPT = "koassistant_book_xray_intercept"                -- true | false | nil (matching selections open entries)
BookSettings.KEY_XRAY_CARD = "koassistant_book_xray_card"                          -- "footnote"|"popup"|"full" | nil (exact hits open)
-- B269 (2026-08-25): what the card SHOWS — non-ahead entries whole or first
-- sentence; ahead (upcoming) entries name-only-tap-to-show or one sentence.
BookSettings.KEY_XRAY_CARD_LENGTH = "koassistant_book_xray_card_length"            -- "full"|"sentence" | nil
BookSettings.KEY_XRAY_AHEAD_CARD = "koassistant_book_xray_ahead_card"              -- "name"|"entry" | nil
-- Presets session (v0.21): categories a NEW X-Ray tracks — csv of group ids
-- ("people,events"; canonical order people,places,ideas,terms,events), nil =
-- full. The preference for future creates/rebuilds only: an existing lineage
-- follows its cache STAMP (xray_categories on the entry), never this key —
-- categories cannot be added incrementally (the text is only read once).
BookSettings.KEY_XRAY_CATEGORIES = "koassistant_book_xray_categories"
-- Depth rung for NEW X-Rays (docs/xray_depth_axis_plan.md): "light" | "standard"
-- | "deep" | nil (follow global). An explicit "standard" pins Standard under a
-- narrowed global, the categories "full" sentinel's role.
BookSettings.KEY_XRAY_DEPTH = "koassistant_book_xray_depth"
-- The type of new X-Rays as it was set before a text had a Type (B337c):
-- "fiction" | "nonfiction" | "academic" | "auto" (the AI decides, whatever the
-- value for all books says). Read by resolveXrayType, never written any more.
BookSettings.KEY_XRAY_TYPE = "koassistant_book_xray_type"
-- The status block of NEW X-Rays (B271): "Where things stand" (current state
-- / current position, or the conclusion of a whole-book build). "on" | "off"
-- | nil (follow global). Shown as a sixth checkbox in the "What to track"
-- picker but stored as its own key, never as a category group, so every
-- stored categories value keeps meaning what it meant. An existing X-Ray
-- follows its own stamp (xray_status on the cache entry).
BookSettings.KEY_XRAY_STATUS = "koassistant_book_xray_status"
-- Where carried entries are listed (#116, B393): "categories" (inside the
-- X-Ray's own categories as well, after this book's entries) | "list" (their
-- own list only) | nil (follow global). Display only: nothing reaches a
-- request and no X-Ray is rebuilt.
BookSettings.KEY_XRAY_CARRIED = "koassistant_book_xray_carried"
--- Effective X-Ray marking & lookup config for a book: book override > global
--- > default. Pure. Read pattern must match the schema defaults (marking ON,
--- tap ON, density "10", families "all", ahead ON, intercept ON, card
--- "footnote"). `card` folds the global xray_card_landing/_style PAIR into one
--- three-way value ("footnote" | "popup" | "full").
--- B269: `card_length` ("full" default | "sentence") and `ahead_card`
--- ("name" default | "entry") ride the same pattern. `card_connections` and
--- `card_names` ("always" | "full" = with the full entry alone | "never") are
--- one value for all books.
--- @return table { enabled, density, families, tap, ahead, intercept, card,
---   card_length, card_connections, card_names, ahead_card, has_override }
function BookSettings.resolveXrayMarking(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    features = features or {}
    -- No and/or chain here: it would fold an explicit book-level FALSE into
    -- nil and let the global leak through (the classic tri-state pitfall)
    local function rd(key)
        if doc_settings and doc_settings.readSetting then
            return doc_settings:readSetting(key)
        end
        return nil
    end
    local b_on = rd(BookSettings.KEY_XRAY_MARKING)
    local b_dens = rd(BookSettings.KEY_XRAY_MARKING_DENSITY)
    local b_fam = rd(BookSettings.KEY_XRAY_MARKING_FAMILIES)
    local b_tap = rd(BookSettings.KEY_XRAY_MARKING_TAP)
    local b_ahead = rd(BookSettings.KEY_XRAY_AHEAD)
    local b_int = rd(BookSettings.KEY_XRAY_INTERCEPT)
    local b_card = rd(BookSettings.KEY_XRAY_CARD)
    local b_len = rd(BookSettings.KEY_XRAY_CARD_LENGTH)
    local b_acard = rd(BookSettings.KEY_XRAY_AHEAD_CARD)
    local enabled
    if b_on ~= nil then
        enabled = b_on ~= false
    else
        enabled = features.xray_marking ~= false
    end
    local tap
    if b_tap ~= nil then
        tap = b_tap ~= false
    else
        tap = features.xray_marking_tap ~= false
    end
    local ahead
    if b_ahead ~= nil then
        ahead = b_ahead ~= false
    else
        ahead = features.xray_show_ahead_entities ~= false
    end
    local intercept
    if b_int ~= nil then
        intercept = b_int ~= false
    else
        intercept = features.xray_selection_intercept ~= false
    end
    local card
    if b_card == "footnote" or b_card == "popup" or b_card == "full" then
        card = b_card
    elseif features.xray_card_landing == false then
        card = "full"
    elseif features.xray_card_style == "popup" then
        card = "popup"
    else
        card = "footnote"
    end
    return {
        enabled = enabled,
        density = b_dens or features.xray_marking_density or "10",
        families = b_fam or features.xray_marking_families or "all",
        tap = tap,
        ahead = ahead,
        intercept = intercept,
        card = card,
        card_length = (b_len == "sentence" or b_len == "full") and b_len
            or (features.xray_card_length == "full" and "full" or "sentence"),
        card_connections = features.xray_card_connections or "always",
        card_names = features.xray_card_names or "full",
        ahead_card = (b_acard == "entry" or b_acard == "name") and b_acard
            or (features.xray_ahead_card == "entry" and "entry" or "name"),
        has_override = b_on ~= nil or b_dens ~= nil or b_fam ~= nil
            or b_tap ~= nil or b_ahead ~= nil or b_int ~= nil or b_card ~= nil
            or b_len ~= nil or b_acard ~= nil,
    }
end

--- X-Ray promotion hold. Pure.
--- @return boolean true = promotion follows the reading position for this book
--- @return boolean true = only since an older version was installed by hand,
---   until the reader builds a new one (KEY_XRAY_PROMOTION)
function BookSettings.xrayPromotionHold(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    local hold = doc_settings and doc_settings:readSetting(BookSettings.KEY_XRAY_PROMOTION)
    return hold == "position" or hold == "installed", hold == "installed"
end

--- The value of a book's "X-Ray updates" in words, for every row that shows
--- it (Book Settings' X-Ray screen, the X-Ray Settings panel): what holds
--- now. Under spoiler protection the X-Ray follows the reader's place
--- whatever the pick, and the row says who decided; the pick itself is kept
--- and shown in its picker (showXrayUpdatesPicker), whose title has the
--- sentence. The words are short on purpose: a row wider than the panel is
--- drawn in a smaller size than its neighbours. Pure.
--- @return string
function BookSettings.xrayUpdatesLabel(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    if (BookSettings.resolveXrayPosture(doc_settings, features)) == "track" then
        return _("Follow my position (protected)")
    end
    return BookSettings.xrayPromotionHold(doc_settings) and _("Follow my position") or _("Newest first")
end

--- What a reader is SHOWN of an X-Ray built in checkpoints (B717): the rows of
--- the creation form build the same versions whatever the protection; the
--- book's spoiler protection decides which one is installed. One short
--- sentence, from the two resolvers the engine's installs read
--- (resolveXrayPosture and the promotion hold), for the form's protection line
--- (xrayProtectionLine; the test holds the length).
--- @return string the sentence
--- @return string "follows" | "newest" | "held" (the case, for tests)
function BookSettings.xrayCheckpointNote(doc_settings, features)
    local posture = BookSettings.resolveXrayPosture(doc_settings, features)
    if posture == "track" then
        return _("Spoiler protection is on: each checkpoint appears when you reach it."), "follows"
    end
    -- (the hold of an install by hand ends with the build this form starts)
    local hold, by_install = BookSettings.xrayPromotionHold(doc_settings)
    if hold and not by_install then
        return _("Spoiler protection is off, but X-Ray updates follow your position: each checkpoint appears when you reach it."), "held"
    end
    return _("Spoiler protection is off: the newest checkpoint is shown as soon as it is built, even ahead of you."), "newest"
end

--- The creation form's protection line: what the book's spoiler protection
--- does with the checkpoints the pick builds, as ONE grey line of its own
--- under the hint that takes a tap (the tap opens the book's Spoiler
--- Protection picker, where it is changed). Shown under a checkpoint row
--- alone, as the fast model's warning is shown only when it applies (the
--- maintainer, 2026-11-21: "the same way that the fast model warning
--- dynamically pops up ... spoiler protection can pop up that way"). It was
--- the last sentence of the hint.
--- @return string the line
--- @return string the case ("follows" | "newest" | "held")
function BookSettings.xrayProtectionLine(doc_settings, features)
    local note, case = BookSettings.xrayCheckpointNote(doc_settings, features)
    return note .. " " .. _("Tap to change."), case
end

--- The grey text under the X-Ray creation form's Build rows: what the picked
--- way to build gives, in two or three short sentences, and the facts that
--- change a decision about money or about the saved X-Ray. Pure. The text had
--- grown to eleven lines and the form scrolled on an e-reader's screen (the
--- maintainer, 2026-11-20: "too much information ... must be more concise");
--- cut to one sentence with the rest behind an info icon, it said too little
--- where the choice is made (2026-11-21: "did we move too much info to the
--- info box? ... we can leave the explanation text under each item when
--- selected like before"). The info icon is gone until its shape is decided
--- for every window (B763); what protection does with checkpoints and a fast
--- model's warning are lines of their own (xrayProtectionLine,
--- xraySmallModelWarning). tests/unit/test_book_settings holds the budget.
--- @param pick table { delivery = "follow" | "checkpoints" | "one_bg" | nil
---   (one request now), coverage = "whole" | "position" | "target",
---   extend = boolean (a plain update of the saved X-Ray), idle = boolean
---   (automatic building on and caught up), target_label = string|nil,
---   rebuild = boolean (the pick makes a new X-Ray in place of the one that
---   is there: one true sentence, and the rebuild's confirm says whether the
---   old one is archived), built_ahead_pct = number|nil (a checkpoint already
---   built past the position) }
--- @return string
function BookSettings.xrayFormHint(pick)
    local hint
    if pick.delivery == "follow" and pick.idle then
        hint = _("Automatic building is on and caught up. The next checkpoint builds by itself as you read on.")
    elseif pick.delivery == "follow" then
        hint = _("Builds each checkpoint in the background as you read, the next one ready ahead of you. Checkpoints missing up to your position are built right away.")
        if pick.coverage == "target" and pick.target_label then
            hint = hint .. " " .. T(_("It stops at the end of \"%1\"."), pick.target_label)
        end
    elseif pick.delivery == "checkpoints" then
        hint = pick.extend
            and _("Continues from where your X-Ray ends, step by step, each a version up to its own position. You can keep reading, cancel any time and resume later.")
            or _("Builds it now, step by step, each a version up to its own position. It finds more of the minor names and hard words than one request, for more requests.")
    elseif pick.delivery == "one_bg" then
        hint = _("The same single request in the background: you are told when it is ready. The book must stay open.")
    elseif pick.extend then
        if pick.coverage == "whole" then
            hint = _("Updates your X-Ray to 100% in one request.")
        elseif pick.coverage == "position" then
            hint = _("Updates your X-Ray to your position in one request.")
        else
            hint = _("Updates your X-Ray up to there in one background request.")
        end
    elseif pick.coverage == "whole" then
        hint = _("The whole book in one request: the cheapest way, and every entry is written with the whole book in view. It covers the ending too.")
    elseif pick.coverage == "position" then
        hint = _("Reads up to your position in one request: the cheapest way. You can update it later as you read on, by hand or automatically.")
    else
        hint = _("Reads up to there in one background request. You can update it later as you read on.")
    end
    if pick.rebuild then
        hint = hint .. " " .. _("The current X-Ray is kept until the new one is saved.")
    end
    if pick.built_ahead_pct then
        hint = hint .. " " .. T(_("This is a new AI request; the checkpoint built to %1% still installs for free as you read on."),
            pick.built_ahead_pct)
    end
    return hint
end

--- Forget the per-book state that described a DELETED X-Ray lineage: the
--- coverage-ask stamp (a future from-nothing build should ask again), the
--- promotion hold (it described the deleted timeline) and the Automatic X-Ray
--- override (2026-08-25: an "as I read" pick left it ON, so a deleted book
--- re-asked how to create on the next page turn; deleted = quiet until the
--- reader creates again, and the form's pick turns it back on). ONE helper
--- for every delete site (popup + both browser hamburgers). Flushes.
--- 2026-09-03/04 (device rounds, B272): clearing alone was quiet ONLY for a
--- book whose automation was its own "on"; the on-open offer and the global
--- auto-create re-asked after a delete because both keyed on an UNSET
--- per-book value plus a missing X-Ray, which every delete arranged. Both
--- are retired now (first-build automation, 2026-09-04), and the override is
--- still written "off" UNCONDITIONALLY: deleted = quiet until the reader
--- creates again, whichever layer would have spoken (the form's "as I read"
--- pick and the per-book picker write "on"). Checkpoint installs never read
--- this key, so a later "Build all checkpoints" run still installs its rungs
--- as the reader passes them.
--- @param _features table|nil kept for the call sites; the pin does not depend on the global layer
function BookSettings.clearXrayLineageState(doc_settings, _features)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return end
    if doc_settings:readSetting(BookSettings.KEY_XRAY_PROMOTION) ~= nil then
        doc_settings:delSetting(BookSettings.KEY_XRAY_PROMOTION)
    end
    doc_settings:saveSetting(BookSettings.KEY_XRAY_AUTO, "off")
    doc_settings:flush()
end

--- Per-book checkpoint spacing override. Pure.
--- @return number|nil ratio in (0, 0.5], or nil = follow the formula
function BookSettings.xraySpacingOverride(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    local v = doc_settings and tonumber(doc_settings:readSetting(BookSettings.KEY_XRAY_SPACING))
    if v and v > 0.005 and v <= 0.5 then return v end
    return nil
end

--- Per-book Automatic X-Ray override. Pure.
--- @return string|nil "on" | "off" | nil (= follow global)
function BookSettings.xrayAutoOverride(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local v = doc_settings and doc_settings:readSetting(BookSettings.KEY_XRAY_AUTO)
    if v == "on" or v == "off" then return v end
    if v == true and features and features._xray_auto_legacy_optin == true then
        return "on"
    end
    return nil
end

--- Effective X-Ray automation for a book. Per-book "on" bundles the first
--- build (the one-switch directive, confirmed at pick time); follow-global
--- books only ever CONTINUE an X-Ray the reader started — the global
--- auto-create sub-toggle is retired (2026-09-04, maintainer: nothing may
--- start an X-Ray without the reader picking it for that book). Pure.
--- @return boolean auto, boolean create_allowed, string|nil override
function BookSettings.resolveXrayAuto(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local ov = BookSettings.xrayAutoOverride(doc_settings, features)
    if ov == "on" then return true, true, ov end
    if ov == "off" then return false, false, ov end
    local f = features or {}
    return f.xray_auto_update == true, false, nil
end

--- Row/chip label for the current per-book Automatic X-Ray state. Pure.
function BookSettings.xrayAutoLabel(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local ov = BookSettings.xrayAutoOverride(doc_settings, features)
    if ov == "on" or ov == "off" then
        local label = ov == "on" and _("On") or _("Off")
        return BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_XRAY_AUTO, label) or label
    end
    local global_on = features and features.xray_auto_update == true
    return T(_("Follow global (%1)"), global_on and _("On") or _("Off"))
end


--- Map a stored tools value — new boolean or legacy posture string — onto the
-- binary model (2026-08-12 collapse, maintainer: "no reason to have separate
-- OFF vs Auto/Manual; function like web search"). Sidecar files are never
-- mass-migrated, so legacy per-book strings live on and MUST keep resolving:
-- "auto"/true = tools default ON; "manual"/"off"/false = default OFF (the old
-- hard-off master switch is gone — the chip can always flip a session on).
-- nil (and anything unrecognized) = no opinion.
local function toolsValueOn(v)
    if v == true or v == "auto" then return true end
    if v == false or v == "manual" or v == "off" then return false end
    return nil
end

--- Text Search as the reader's settings have it for a book: the book's own value (its
-- group's or folder's with it) > `enable_book_tools` for all books > the old
-- `tools_posture` in settings no migration has touched > what it ships as
-- (Constants.TEXT_SEARCH_DEFAULT).
-- Whether a chat with no On or Off of its own searches is BookToolRunner.defaultOn's
-- to say, which reads both values: this one alone is what the settings show.
-- @return boolean on
-- @return boolean chosen  somebody picked it (false: it is what ships)
function BookSettings.resolveBookTools(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local per_book = toolsValueOn(
        doc_settings and doc_settings:readSetting(BookSettings.KEY_TOOLS))
    if per_book ~= nil then return per_book, true end
    if features then
        if features.enable_book_tools ~= nil then
            return features.enable_book_tools ~= false, true
        end
        local legacy = toolsValueOn(features.tools_posture)
        if legacy ~= nil then return legacy, true end
    end
    return require("koassistant.core.constants").TEXT_SEARCH_DEFAULT, false
end

-- Per-book domain ("<domain id>" | "_none" = explicitly no domain | nil = follow global)
-- and what the text is (its Type; nil = follow). Constants only — resolution
-- stays with the callers (the domain chain layers action > book > global and handles
-- the "_none" sentinel in place).
BookSettings.KEY_DOMAIN = "koassistant_book_domain"

-- What a text is (WorkType's values; nil = it follows)
BookSettings.KEY_TYPE = "koassistant_book_type"
-- Research Mode as it was set before the Type: true | false. Read by pickedType,
-- never written any more.
BookSettings.KEY_RESEARCH = "koassistant_book_research_mode"
-- Another key's value that a pick under this one ends at the same place (a
-- group's value applied to its books too)
BookSettings.TAKES_PLACE_OF = {
    [BookSettings.KEY_TYPE] = { BookSettings.KEY_RESEARCH, BookSettings.KEY_XRAY_TYPE },
    [BookSettings.KEY_RESEARCH] = { BookSettings.KEY_TYPE },
}

-- Per-book Background (book_background_plan.md): the reader's standing note about THIS
-- book — why they're reading it, what stance they bring, what the metadata gets wrong.
-- Rides the unified system prompt next to behavior/domain, so it reaches every entry
-- point (direct actions included), unlike the session-scoped Attach note.
BookSettings.KEY_BACKGROUND = "koassistant_book_background"

-- Hard cap: the Background rides EVERY request for this book (cached on Anthropic,
-- uncached elsewhere), so a pasted essay must not silently inflate every call.
BookSettings.BACKGROUND_MAX_CHARS = 2000

--- Read this book's Background, trimmed and capped. Pure.
-- Over-cap text is cut at BACKGROUND_MAX_CHARS characters (a character boundary,
-- B441), with no marker: this is the reader's own standing note, not an attachment,
-- and a "[truncated]" marker in the system prompt would read as instruction text.
-- @return string|nil  nil when unset/blank (never an empty string)
function BookSettings.getBackground(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    local v = doc_settings and doc_settings:readSetting(BookSettings.KEY_BACKGROUND)
    if type(v) ~= "string" then return nil end
    v = v:match("^%s*(.-)%s*$")
    if v == "" then return nil end
    local SR = require("koassistant.request.scope_resolver")
    if SR.utf8Len(v) > BookSettings.BACKGROUND_MAX_CHARS then
        -- characters, not bytes: a non-Latin note was cut about half as early (B441)
        v = SR.utf8First(v, BookSettings.BACKGROUND_MAX_CHARS)
    end
    return v
end

-- Per-book image style (#132): how this book's pictures look, in place of the
-- global Style (the Images settings' Style) for every
-- picture of the book, new or drawn again. One string: a listed style by its
-- value ("woodcut"), or the reader's own words ("a 1970s science-fiction
-- paperback painting"). Unset, the book follows its group's, then the global
-- Style. A group can hold one (GroupSettings).
BookSettings.KEY_IMAGE_STYLE = "koassistant_book_image_style"

-- Per-book image layout (B882): what kind of picture this book's pictures
-- are (PromptWriter.LAYOUTS: one scene, a storyboard, a map or diagram), in
-- place of the global Layout. A listed layout's value. Unset, the book
-- follows its group's, then the global Layout. A group can hold one.
BookSettings.KEY_IMAGE_LAYOUT = "koassistant_book_image_layout"

-- Per-book Read Pages as Images (B1039): whether a long press on this
-- book's pages picks from the picture of the page (koassistant/ui/page_hold.lua), in
-- place of the choice for all books (features.page_hold). The
-- value of one of PageHold.CHOICES. Unset, the book follows its group's, its
-- folder's, then that choice. A group and a folder can hold one.
BookSettings.KEY_PAGE_HOLD = "koassistant_book_page_hold"

-- Until v0.26.0 Storyboard and Map or diagram were two entries of the Style
-- list, so a book's or a group's stored style may be one of them: it is read
-- as that layout with no look of its own (the two getters below), and the
-- next pick in either list writes the new key (writeImageStyle,
-- writeImageLayout). No walk over the books' files.
local function styleThatIsALayout(value)
    local PromptWriter = require("koassistant.images.prompt_writer")
    if type(value) == "string" and value ~= PromptWriter.DEFAULT_LAYOUT
            and PromptWriter.listedLayout(value) then
        return value
    end
    return nil
end

-- The layout a book's or a group's stored style stands for, its own value or
-- the one of the group it follows; nil for a look, typed words or nothing
local function olderLayout(doc_settings)
    return styleThatIsALayout(doc_settings:readSetting(BookSettings.KEY_IMAGE_STYLE))
end

-- Where the look and the layout come from (BookSettings.layerOf), an older
-- stored style counted as the layout it stands for: it leaves the look to what
-- comes after it, and it counts before a folder's layout.
local function imageStyleLayer(doc_settings)
    if olderLayout(doc_settings) then
        local v, folder = BookSettings.folderValue(doc_settings, BookSettings.KEY_IMAGE_STYLE)
        if v ~= nil then return "folder", folder end
        return nil
    end
    return BookSettings.layerOf(doc_settings, BookSettings.KEY_IMAGE_STYLE)
end

local function imageLayoutLayer(doc_settings)
    local layer, source = BookSettings.layerOf(doc_settings, BookSettings.KEY_IMAGE_LAYOUT)
    if (layer == nil or layer == "folder") and olderLayout(doc_settings) then
        return BookSettings.layerOf(doc_settings, BookSettings.KEY_IMAGE_STYLE)
    end
    return layer, source
end

--- This book's image style as stored (its own, or the group's it follows):
--- one line, trimmed and capped as a typed style is (PromptWriter.cleanStyle).
-- @return string|nil nil when unset or blank (never an empty string)
function BookSettings.getImageStyle(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    local stored = doc_settings and doc_settings:readSetting(BookSettings.KEY_IMAGE_STYLE)
    if styleThatIsALayout(stored) then
        stored = BookSettings.folderValue(doc_settings, BookSettings.KEY_IMAGE_STYLE)
    end
    return require("koassistant.images.prompt_writer").cleanStyle(stored)
end

--- This book's image layout as stored (its own, or the group's it follows): a
--- listed layout's value, or the layout an older stored style stood for.
-- @return string|nil nil when the book has none
function BookSettings.getImageLayout(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return nil end
    local older = olderLayout(doc_settings)
    local stored, layer = doc_settings:readSetting(BookSettings.KEY_IMAGE_LAYOUT),
        BookSettings.layerOf(doc_settings, BookSettings.KEY_IMAGE_LAYOUT)
    if require("koassistant.images.prompt_writer").listedLayout(stored)
            and not (older and layer == "folder") then
        return stored
    end
    return older
end

--- The global Layout as a value: a listed layout's, One scene otherwise.
function BookSettings.globalImageLayout(features)
    return require("koassistant.images.prompt_writer").layoutOf(features).value
end

--- A layout value in words, for a row.
function BookSettings.imageLayoutLabel(value)
    local PromptWriter = require("koassistant.images.prompt_writer")
    return (PromptWriter.listedLayout(value) or PromptWriter.layoutOf(nil)).text
end

--- A pick in a book's or a group's style list, written: the style, and first
--- the layout an older stored style stood for (the book's own, or the one of
--- the group it followed), so that the pick changes the look alone. A group
--- is asked once about both.
-- @param val string|table|nil a style, a follow-group marker, nil = follow
function BookSettings.writeImageStyle(doc_settings, val)
    local old = olderLayout(doc_settings)
    if old and BookSettings.held(doc_settings, BookSettings.KEY_IMAGE_LAYOUT) == nil then
        if val ~= nil and type(doc_settings.saveSettings) == "function" then
            doc_settings:saveSettings({ [BookSettings.KEY_IMAGE_LAYOUT] = old,
                [BookSettings.KEY_IMAGE_STYLE] = val }, _("the image style and layout"))
            return
        end
        doc_settings:saveSetting(BookSettings.KEY_IMAGE_LAYOUT, old)
    end
    doc_settings:saveSetting(BookSettings.KEY_IMAGE_STYLE, val)
end

--- A pick in a book's or a group's layout list, written. Follow global (and
--- Follow folder) also clears an older stored style that stood for a layout, or
--- the book would keep that layout.
-- @param val string|table|nil a layout, a follow-group marker, nil = follow
function BookSettings.writeImageLayout(doc_settings, val)
    if (val == nil or BookStore.isGlobalMarker(val)) and olderLayout(doc_settings) then
        doc_settings:saveSetting(BookSettings.KEY_IMAGE_STYLE, nil)
    end
    doc_settings:saveSetting(BookSettings.KEY_IMAGE_LAYOUT, val)
end

--- That style as the two settings a picture's request reads (image_gen_style,
--- image_gen_style_custom): a listed style's value, or "custom" with the
--- reader's words. nil when the book has none.
-- @return string|nil style, string|nil custom
function BookSettings.imageStyleOf(doc_settings)
    local stored = BookSettings.getImageStyle(doc_settings)
    if not stored then return nil end
    if require("koassistant.images.prompt_writer").listedStyle(stored) then return stored end
    return "custom", stored
end

--- The global Style as a value: a listed style's, "custom" while its words
--- are there, the default otherwise (PromptWriter.styleText's own rule).
function BookSettings.globalImageStyle(features)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local pick = type(features) == "table" and features.image_gen_style or nil
    if pick == "custom" and PromptWriter.cleanStyle(features.image_gen_style_custom) then return "custom" end
    if pick ~= "custom" and PromptWriter.listedStyle(pick) then return pick end
    return PromptWriter.DEFAULT_STYLE
end

--- A style value in words, for a row: a listed style's name, the global
--- Custom with its words ("Custom (a poster)"), or a book's or a group's own
--- words, cut short.
-- @param value string|nil a stored book or group value, or the global one
-- @param features table|nil the saved features (the global Custom's words)
function BookSettings.imageStyleLabel(value, features)
    local PromptWriter = require("koassistant.images.prompt_writer")
    -- an older stored style that stands for a layout is no style: the
    -- pictures follow the Style setting
    if styleThatIsALayout(value) then value = BookSettings.globalImageStyle(features) end
    local listed = PromptWriter.listedStyle(value)
    if listed then return listed.text end
    if value == nil or value == "custom" then
        return PromptWriter.styleLabel({ image_gen_style = value,
            image_gen_style_custom = type(features) == "table" and features.image_gen_style_custom or nil })
    end
    local words = PromptWriter.cleanStyle(value) or tostring(value)
    if #words > 28 then
        words = require("koassistant.request.attachments").truncate(words, 28, "head") .. "…"
    end
    return words
end

-- Per-book web-search override (true | false | nil = follow global).
BookSettings.KEY_WEB_SEARCH = "koassistant_book_web_search"

--- Raw per-book web-search override (tri-state). Callers layer this between the
-- per-chat toggle and the global default.
-- @return true | false | nil
function BookSettings.webSearchOverride(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    local v = doc_settings and doc_settings:readSetting(BookSettings.KEY_WEB_SEARCH)
    if v == nil then return nil end
    return v == true
end

--- Resolve effective web-search state for a book: per-book override > global
-- enable_web_search (opt-in, schema default false — check pattern matches) >
-- the provider's NATIVE default (optional 3rd arg: Perplexity searches unless
-- told not to — disable_search probed real 2026-08-14 — so an untouched global
-- resolves ON there, keeping out-of-box behavior and making the Web chip
-- truthful; every other provider stays off). The per-chat toggle is the
-- caller's concern (mirrors resolveSpoilerFree).
-- @return boolean
function BookSettings.resolveWebSearch(doc_settings, features, provider)
    doc_settings = BookStore.wrap(doc_settings)
    local per_book = BookSettings.webSearchOverride(doc_settings)
    if per_book ~= nil then return per_book end
    local global = features and features.enable_web_search
    if global ~= nil then return global == true end
    return provider == "perplexity"
end

-- Per-book overrides for the two "how much work" dials (nil = follow global). Surfaced
-- on the Tools/Web chip holds (showEffortPicker) so cost/latency is tunable per book or
-- globally without diving into Advanced settings — buildUnifiedRequestConfig bakes the
-- resolved value into config.features so BookToolRunner.budgetFor and
-- ModelConstraints.webSearchEffort pick it up unchanged.
BookSettings.KEY_TOOL_EFFORT = "koassistant_book_tool_effort"   -- "quick"|"standard"|"thorough"
BookSettings.KEY_WEB_EFFORT = "koassistant_book_web_effort"     -- "light"|"standard"|"thorough"
-- "Read short texts whole" size, the global row's own values: false = Off, "small",
-- true = Medium, "large" (BookToolRunner.wholeTextLimit reads them; B402)
BookSettings.KEY_TOOL_WHOLE_TEXT = "koassistant_book_tool_whole_text"

--- Resolve effective book-tools lookup effort: per-book override > global
-- features.tool_lookup_effort > "standard" (schema default).
-- @return "quick" | "standard" | "thorough"
function BookSettings.resolveToolEffort(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local valid = { quick = true, standard = true, thorough = true }
    local per_book = doc_settings and doc_settings:readSetting(BookSettings.KEY_TOOL_EFFORT)
    if valid[per_book] then return per_book end
    local global = features and features.tool_lookup_effort
    if valid[global] then return global end
    return "standard"
end

--- Resolve effective web-search depth: per-book override > global
-- features.web_search_effort > "standard". Mirrors resolveToolEffort.
-- @return "light" | "standard" | "thorough"
function BookSettings.resolveWebEffort(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local valid = { light = true, standard = true, thorough = true }
    local per_book = doc_settings and doc_settings:readSetting(BookSettings.KEY_WEB_EFFORT)
    if valid[per_book] then return per_book end
    local global = features and features.web_search_effort
    if valid[global] then return global end
    return "standard"
end

--- Resolve the effective "Read short texts whole" size: per-book override > global
-- features.tool_whole_text > true (Medium, the schema default). false is a real pick
-- (Off), so the layers test for nil.
-- @return false | "small" | true | "large"
function BookSettings.resolveToolWholeText(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local per_book = doc_settings and doc_settings:readSetting(BookSettings.KEY_TOOL_WHOLE_TEXT)
    if per_book ~= nil then return per_book end
    local global = features and features.tool_whole_text
    if global ~= nil then return global end
    return true
end

-- The part of a text that goes along by itself with every request about it (B1072):
-- "none" | "chapter" | "to_position" | "full" | nil = follow.
BookSettings.KEY_TEXT_ALONG = "koassistant_book_text_along"
local TEXT_ALONG = { "none", "chapter", "to_position", "full" }

--- Send with Every Request, as the reader's settings have it for a book: its own
--- value (its group's or folder's with it) > features.text_along > "none". What
--- goes along of it here and now is BookPart.standing's to say.
--- @return "none" | "chapter" | "to_position" | "full"
function BookSettings.resolveTextAlong(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local per_book = doc_settings and doc_settings:readSetting(BookSettings.KEY_TEXT_ALONG)
    local global = features and features.text_along
    for _idx, v in ipairs(TEXT_ALONG) do
        if per_book == v then return v end
    end
    for _idx, v in ipairs(TEXT_ALONG) do
        if global == v then return v end
    end
    return "none"
end

--- (the words of the list the part is picked in: koassistant/ui/book_part.lua)
function BookSettings.textAlongLabel(v)
    if v == "chapter" then return _("Current chapter")
    elseif v == "to_position" then return _("Up to current position")
    elseif v == "full" then return _("Full document") end
    return _("Nothing")
end

--- Translated labels for the effort values (shared by the chip-hold rows + the picker).
function BookSettings.toolEffortLabel(v)
    if v == "quick" then return _("Quick")
    elseif v == "thorough" then return _("Thorough") end
    return _("Standard")
end
function BookSettings.webEffortLabel(v)
    if v == "light" then return _("Light")
    elseif v == "thorough" then return _("Thorough") end
    return _("Standard")
end
function BookSettings.wholeTextLabel(v)
    if v == false or v == "off" then return _("Off")
    elseif v == "small" then return _("Small")
    elseif v == "large" then return _("Large") end
    return _("Medium")
end

-- Per-book ⚡ Quick Answer default (true | false | nil = follow global). Governs
-- the chip's STARTING state on a fresh chat dialog (controls parity §8c.7 —
-- tools-posture-style default, decided 2026-07-20; the session chip wins once
-- touched, exactly like tools "auto") AND direct entries of accept_quick_answer
-- actions (maintainer 2026-08-11: the default touches all receptive requests
-- regardless of entry point — seeded in handlePredefinedPrompt's direct-entry
-- guard).
BookSettings.KEY_QUICK_ANSWER = "koassistant_book_quick_answer"

--- Resolve the ⚡ Quick Answer DEFAULT: per-book override > global
-- quick_answer_default (opt-in, schema default false).
-- @return boolean
function BookSettings.resolveQuickAnswerDefault(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local v = doc_settings and doc_settings:readSetting(BookSettings.KEY_QUICK_ANSWER)
    if v ~= nil then return v == true end
    return (features and features.quick_answer_default) == true
end

--- The book whose Quick Answer default a run follows, as its settings: none
--- for a general or a library request (the global value alone), the run's own
--- book for a highlight-shaped run that names one or says it has none (words
--- selected in a window, an X-Ray entry: highlightRunBook), else the book the
--- request names (a closed book's chat, a Book Hub's), else the open one. THE
--- one rule (B970): the input window's chip, a direct tap's seed and its
--- search decision ask here. The seed read the open book for words selected
--- in another book's window, where the search decision read the window's.
--- @param features table|nil the request's features
--- @param ui table|nil
--- @return table|nil that book's settings, for resolveQuickAnswerDefault
function BookSettings.quickDefaultSettings(features, ui)
    features = features or {}
    if features.is_general_context or features.is_library_context then return nil end
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    if features._xray_entry_book ~= nil then
        local own = BookSettings.highlightRunBook(features, ui)
        return own and SafeDocSettings.resolve(own, ui) or nil
    end
    return SafeDocSettings.resolve((features.book_metadata or {}).file, ui)
        or (ui and ui.doc_settings) or nil
end

-- Per-book surrounding-context overrides (surrounding_context_plan.md §2): a mode
-- string ("none" | "sentence" | "paragraph" | "characters") or nil = follow global.
-- "none" = explicitly off for this book. Sizes (chars/paragraphs) stay global.
-- Two parallel channels: highlight requests (ambient) and dictionary lookups.
BookSettings.KEY_HIGHLIGHT_CONTEXT = "koassistant_book_highlight_context"
BookSettings.KEY_DICTIONARY_CONTEXT = "koassistant_book_dictionary_context"

local VALID_CONTEXT_MODES = { none = true, sentence = true, paragraph = true, characters = true }

--- Resolve the effective ambient surrounding-context mode for highlight requests:
-- per-book override > global highlight_context_mode > the shipped value
-- (Constants.DEFAULT_HIGHLIGHT_CONTEXT_MODE, the schema's default: the sentence
-- since B876, "none" before). Pure. Unknown stored values fall through so a
-- corrupt sidecar value can't wedge the feature.
-- @return "none" | "sentence" | "paragraph" | "characters"
function BookSettings.resolveHighlightContext(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local per_book = doc_settings and doc_settings:readSetting(BookSettings.KEY_HIGHLIGHT_CONTEXT)
    if VALID_CONTEXT_MODES[per_book] then return per_book end
    local global = features and features.highlight_context_mode
    if VALID_CONTEXT_MODES[global] then return global end
    return require("koassistant.core.constants").DEFAULT_HIGHLIGHT_CONTEXT_MODE
end

--- Resolve the effective dictionary-context mode (the {context_section} channel):
-- per-book override > global dictionary_context_mode > "sentence". Pure.
-- The default lives here rather than in the schema (the settings entry is a submenu
-- with no `path`, so applyDefaults drops the key on reset and this literal IS the
-- post-reset default). Three other sites hardcode it for display — main.lua's radio
-- checked_func, the schema submenu's text_func, and the "Follow global" label below;
-- all four must move together or Settings will show a mode it isn't sending.
-- Flipped "none" -> "sentence" by defaults sweep D1 (2026-07-26): the sentence is
-- already extracted on every dictionary path, it was just withheld until the reader
-- pressed Ctx. The Ctx button stays as the per-lookup toggle, now turn-it-OFF.
-- @return "none" | "sentence" | "paragraph" | "characters"
function BookSettings.resolveDictionaryContext(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local per_book = doc_settings and doc_settings:readSetting(BookSettings.KEY_DICTIONARY_CONTEXT)
    if VALID_CONTEXT_MODES[per_book] then return per_book end
    local global = features and features.dictionary_context_mode
    if VALID_CONTEXT_MODES[global] then return global end
    return "sentence"
end

--- Translated label for a context-mode value (Book Settings rows + pickers).
function BookSettings.contextModeLabel(v)
    if v == "none" then return _("None")
    elseif v == "sentence" then return _("Sentence")
    elseif v == "paragraph" then return _("Paragraph(s)")
    elseif v == "characters" then return _("Characters") end
    return _("Follow global")
end

--- Resolve effective quiz settings for a book: per-book field > global > built-in default.
-- Pure (no I/O beyond the one sidecar read). The quiz-instruction builder consumes the
-- count/difficulty/mc/sa/essay/chapter_depth fields; the chapter-end trigger consumes
-- enabled (suppress-only), min_pages, and min_minutes. Booleans collapse the global's "nil = on" rule.
-- @return table { count, difficulty, mc, sa, essay, chapter_depth, enabled, min_pages, min_minutes }
function BookSettings.resolveQuiz(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    features = features or {}
    local bq = (doc_settings and doc_settings:readSetting(BookSettings.KEY_QUIZ)) or {}
    -- For required fields: book value, else global, else built-in default.
    local function pick(book_val, global_val, default)
        if book_val ~= nil then return book_val end
        if global_val ~= nil then return global_val end
        return default
    end
    return {
        count = pick(bq.count, features.quiz_question_count, 8),
        difficulty = pick(bq.difficulty, features.quiz_difficulty, "medium"),
        mc = pick(bq.mc, features.quiz_mc_enabled, true),
        sa = pick(bq.sa, features.quiz_short_answer_enabled, true),
        essay = pick(bq.essay, features.quiz_essay_enabled, true),
        chapter_depth = pick(bq.chapter_depth, features.quiz_chapter_depth, 2),
        -- Trigger-gate fields: enabled is suppress-only (raw per-book value, no global fallback
        -- here — the global enable gate is checked separately, before this is read);
        -- min_pages / min_minutes fall back to the global thresholds, then the schema defaults
        -- (5 pages / 3 min) — NOT 0 — so the gates are active out of the box (schema defaults
        -- aren't persisted to disk). An explicit 0 still means "no minimum" (0 is truthy in Lua,
        -- so it isn't replaced by the default).
        enabled = bq.enabled,
        min_pages = pick(bq.min_pages, features.quiz_min_chapter_pages, 5),
        min_minutes = pick(bq.min_minutes, features.quiz_min_chapter_time, 3),
    }
end

--- Set one field of the sparse per-book quiz table (nil clears it). Shallow-copies so a shared
-- reference isn't mutated, and drops an emptied table so a reset book carries no override.
-- Shared by the Book Settings quiz screen and the chapter-quiz popup's "Not for this book".
function BookSettings.setQuizField(doc_settings, field, value)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return end
    local new = {}
    for k, v in pairs(doc_settings:readSetting(BookSettings.KEY_QUIZ) or {}) do new[k] = v end
    new[field] = value
    if next(new) == nil then new = nil end
    doc_settings:saveSetting(BookSettings.KEY_QUIZ, new)
    doc_settings:flush()
end

-- Per-book target-language overrides (string language id, or nil/"" = follow global).
BookSettings.KEY_TRANSLATION_LANG = "koassistant_book_translation_language"
-- Who translates for this book (B785): "machine" (KOReader's translator, no AI
-- model) | "ai"; nil = follow global (features.translate_engine)
BookSettings.KEY_TRANSLATE_ENGINE = "koassistant_book_translate_engine"

--- Who translates when the plugin's own Translate runs: the run's own pick
--- (a hold menu option; a model picked for the run means a model) > this
--- book > all books (features.translate_engine) > the AI model. THE one
--- resolver: the dispatch, Translate Page's question, the hold menu and the
--- settings rows all ask it.
--- @return "ai" | "machine"
--- The book a highlight-shaped request belongs to (B829). A highlight is a
--- passage of the open book, unless the request names its own book
--- (`features._xray_entry_book`, on the request's own copy): an X-Ray entry's
--- book, or the book of the window its text was selected in, neither of which
--- need be the open one; `false` there = no book at all (text selected in a
--- general or a library chat's window). THE one read of that key: the per-book
--- settings, who translates and the Quick default all ask here.
--- @param features table|nil the request's features
--- @param ui table|nil
--- @return string|nil the book's file, nil for none
function BookSettings.highlightRunBook(features, ui)
    local named = features and features._xray_entry_book
    if named == false then return nil end
    if type(named) == "string" and named ~= "" then return named end
    return ui and ui.document and ui.document.file or nil
end

--- Whether a run is about a passage (or words) that the open book's own text can go
--- with: not one on a book itself, on the library or on nothing, and not words of
--- another book's window or of one of no book.
function BookSettings.passageOfOpenBook(features, ui)
    features = features or {}
    if features.is_book_context or features.is_general_context or features.is_library_context then
        return false
    end
    local open_file = ui and ui.document and ui.document.file
    return open_file ~= nil and BookSettings.highlightRunBook(features, ui) == open_file
end

--- THE book a request's per-book values are read from (its response language,
--- the two effort dials, the Background, the web search value): the book a
--- book request names (the open book when it names none); for a highlight
--- request the open book, unless the request names its own book or none
--- (highlightRunBook); for a general or a library request whatever
--- book_metadata names (a library action keeps its first book's value, as
--- before). One rule, so that every such value is read from the SAME book: a
--- selection entry carries no book_metadata, and a value looked up through it
--- alone was missed there (a book's own web search value, B913).
--- @return string|nil the book's file
function BookSettings.requestBook(features, ui)
    features = features or {}
    local named = features.book_metadata and features.book_metadata.file or nil
    if features.is_general_context or features.is_library_context then return named end
    local open = ui and ui.document and ui.document.file or nil
    if features.is_book_context then return named or open end   -- an explicit target (the file browser) wins
    if features._xray_entry_book ~= nil then return BookSettings.highlightRunBook(features, ui) end
    return open or named   -- a highlight: the open book wins
end

function BookSettings.resolveTranslateEngine(doc_settings, features)
    local run = features and features._run_variant
    if type(run) == "table" then
        if run.engine == "ai" or run.engine == "machine" then return run.engine end
        if run.provider then return "ai" end
    end
    doc_settings = BookStore.wrap(doc_settings)
    local per_book = doc_settings and doc_settings:readSetting(BookSettings.KEY_TRANSLATE_ENGINE)
    if per_book == "ai" or per_book == "machine" then return per_book end
    return (features and features.translate_engine == "machine") and "machine" or "ai"
end

--- An engine's name on a row ("AI model", "Google Translate").
function BookSettings.translateEngineLabel(value)
    if value == "machine" then return require("koassistant.request.machine_translate").LABEL end
    return _("AI model")
end
BookSettings.KEY_DICTIONARY_LANG = "koassistant_book_dictionary_language"
-- Per-book MAIN AI response language (the "Always respond in X" system-prompt directive that
-- applies to every action — distinct from the translate/dictionary target languages above).
BookSettings.KEY_RESPONSE_LANG = "koassistant_book_response_language"
-- The language the BOOK'S TEXT is in, told to the AI in book-tool sessions so its searches
-- use the text's language (an English question about an Arabic novel needs Arabic
-- queries). Values: nil = follow global (features.book_text_language, default "off"),
-- "off", "metadata" (the document's recorded language, when it has one), a Languages id,
-- or free text. Nothing is sent when the resolved value is unknown.
BookSettings.KEY_TEXT_LANG = "koassistant_book_text_language"

--- The book-text language to tell the AI, or nil for none. metadata_language = what the
-- document records (BookTools:getBookLanguage), used by the "metadata" value.
function BookSettings.resolveBookTextLanguage(doc_settings, features, metadata_language)
    doc_settings = BookStore.wrap(doc_settings)
    local v = doc_settings and doc_settings:readSetting(BookSettings.KEY_TEXT_LANG)
    if v == nil or v == "" then
        v = features and features.book_text_language or "off"
    end
    if v == "off" then return nil end
    if v == "metadata" then
        if type(metadata_language) == "string" and metadata_language ~= "" then
            return metadata_language
        end
        return nil
    end
    -- A Languages id IS the English name (the display is the native script, UI only);
    -- typed text rides as typed. English names reach the model, like every language line.
    return v
end

--- Row label for a book-text-language VALUE ("off" / "metadata" / id / text).
function BookSettings.textLanguageLabel(v, metadata_language)
    if v == "off" then return _("Off") end
    if v == "metadata" then
        if type(metadata_language) == "string" and metadata_language ~= "" then
            return T(_("From metadata (%1)"), metadata_language)
        end
        return _("From metadata (not recorded)")
    end
    return require("koassistant.core.languages").getDisplay(v)
end

--- Fold per-book translation/dictionary language overrides into a language-resolver config
-- (the table passed to SystemPrompts.getEffective*Language). Pure: returns the input
-- unchanged when there's no override, else a shallow copy with the fields overridden.
-- A translation override also forces translation_use_primary=false so the resolver actually
-- uses the override instead of the user's primary language.
-- @param config table  the resolver config { translation_language, dictionary_language, ... }
-- @param doc_settings table|nil
-- @return table
function BookSettings.applyLanguageOverride(config, doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return config end
    local t = doc_settings:readSetting(BookSettings.KEY_TRANSLATION_LANG)
    local d = doc_settings:readSetting(BookSettings.KEY_DICTIONARY_LANG)
    local has_t = t ~= nil and t ~= ""
    local has_d = d ~= nil and d ~= ""
    if not has_t and not has_d then return config end
    local c = {}
    for k, v in pairs(config) do c[k] = v end
    if has_t then
        c.translation_use_primary = false
        c.translation_language = t
    end
    if has_d then
        c.dictionary_language = d
    end
    return c
end

-- A language list as the settings hold it (the array, or the old comma string) as an array.
local function languageList(langs)
    if type(langs) == "table" then return langs end
    local list = {}
    if type(langs) == "string" then
        for l in langs:gmatch("([^,]+)") do
            local trimmed = l:match("^%s*(.-)%s*$")
            if trimmed ~= "" then table.insert(list, trimmed) end
        end
    end
    return list
end
BookSettings.languageList = languageList

--- The language a book's requests are answered in when it is not the global primary, or
--- nil for the global primary. The book's (or its group's) AI response language wins; then,
--- with Answer in the Book's Language on, the language the book's text is in, when it is
--- one of Your Languages (the entry as Your Languages spells it, so the instruction's
--- primary is one of the languages it lists). Additional Languages do not count, and a
--- book language that names none of Your Languages, or none at all, keeps the primary.
--- Pure.
-- @param override string|nil the book's AI response language (KEY_RESPONSE_LANG)
-- @param follow_book boolean features.answer_in_book_language
-- @param book_language string|function|nil the book's text language (BookSettings.bookLanguage),
--   or a function returning it, called only when it decides the answer
-- @param own_languages table|string|nil Your Languages (interaction_languages, or the old user_languages)
-- @return string|nil language, boolean from_book (true when the book's language decided it)
function BookSettings.responseLanguageFor(override, follow_book, book_language, own_languages)
    if override ~= nil and override ~= "" then return override, false end
    if follow_book ~= true then return nil, false end
    if type(book_language) == "function" then book_language = book_language() end
    local own = Languages.findBookLanguageIn(book_language, languageList(own_languages))
    if own then return own, true end
    return nil, false
end

--- The language a book's text is in, for Answer in the Book's Language: the book's (or
-- its group's) Book text language when the reader picked or typed one, else what the
-- book records. Book text language's Off and From metadata both mean the record here:
-- they decide what book-tool sessions are told, and this setting does not depend on
-- that. The record is BookTools.languageOf for the open book (its metadata, then
-- KOReader's Typography language). A book that is not open is read the same way from
-- what KOReader keeps for it, so the file browser and the open book agree: its props
-- (the sidecar's doc_props with edits made in Book information applied, or for a book
-- never opened the cover browser's record, never opening the file), then the
-- Typography language KOReader saved for it (text_lang). nil when nothing usable is
-- recorded.
-- @param doc_settings table|nil the book's settings (SafeDocSettings.resolve)
-- @param document_path string|nil the book
-- @param ui table|nil the ReaderUI-like instance the caller has (its open book is read live)
-- @return string|nil
function BookSettings.bookLanguage(doc_settings, document_path, ui)
    local chosen = BookSettings.resolveBookTextLanguage(doc_settings, { book_text_language = "off" }, nil)
    if chosen then return chosen end
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    if ui and ui.document and (document_path == nil
            or SafeDocSettings.samePath(ui.document.file, document_path)) then
        return require("koassistant.tools.book_tools").languageOf(ui)
    end
    if not doc_settings then return nil end
    -- As BookTools.languageOf cleans what it reads: "und" says nothing
    local function clean(value)
        if type(value) ~= "string" then return nil end
        value = value:match("^%s*(.-)%s*$")
        if value == "" or value:lower() == "und" then return nil end
        return value
    end
    local props = SafeDocSettings.effectiveProps(doc_settings:readSetting("doc_props"), document_path, ui, { no_open = true })
    return clean(type(props) == "table" and props.language) or clean(doc_settings:readSetting("text_lang"))
end

--- Fold a per-book MAIN response-language override into a buildUnifiedSystem language config
-- ({ interaction_languages, user_languages, primary_language }). Pure: returns the input
-- unchanged when there's no override, else a shallow copy. parseUserLanguages only honours a
-- primary override that's already in the list, so the override language is prepended (deduped)
-- AND set as primary — the user's other languages stay in the "understands" list, preserving
-- the same switch-on-explicit behaviour as the global multi-language setting.
-- With config.answer_in_book_language on and no override, the book's language takes the
-- override's place when it is one of Your Languages (BookSettings.responseLanguageFor). It
-- is in the list already, so it only becomes the primary; the list keeps its order.
-- @param config table { interaction_languages, user_languages, primary_language, answer_in_book_language }
-- @param doc_settings table|nil
-- @param book_language string|function|nil the book's text language, or a function returning
--   it (called only when the setting is on and the book has no override)
-- @return table
function BookSettings.applyResponseLanguageOverride(config, doc_settings, book_language)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return config end
    local lang, from_book = BookSettings.responseLanguageFor(
        doc_settings:readSetting(BookSettings.KEY_RESPONSE_LANG),
        config.answer_in_book_language, book_language,
        config.interaction_languages or config.user_languages)
    if lang == nil then return config end
    local c = {}
    for k, v in pairs(config) do c[k] = v end
    if from_book then
        c.primary_language = lang
        return c
    end
    local list = { lang }
    local existing = config.interaction_languages or config.user_languages
    if type(existing) == "table" then
        for _i, l in ipairs(existing) do
            if l ~= lang and l ~= "" then table.insert(list, l) end
        end
    elseif type(existing) == "string" and existing ~= "" then
        for l in existing:gmatch("([^,]+)") do
            local trimmed = l:match("^%s*(.-)%s*$")
            if trimmed ~= "" and trimmed ~= lang then table.insert(list, trimmed) end
        end
    end
    c.interaction_languages = list
    c.primary_language = lang
    return c
end

--- The language a request is answered in when its chat picked none: the book's (or its
--- group's) AI response language, the book's own with Answer in the Book's Language, else
--- the global primary. What {response_language} names, and the language the Follow row of
--- a gear's AI response language list names (B893).
-- @param features table the reader's features (Your Languages, the primary, the switch)
-- @param doc_settings table|nil the book's settings; nil = no book (the global primary)
-- @param book_path string|nil the book
-- @param ui table|nil the ReaderUI-like instance the caller has
-- @return string language, boolean from_book (the book decided it, not the global setting)
function BookSettings.followResponseLanguage(features, doc_settings, book_path, ui)
    features = features or {}
    local SystemPrompts = require("koassistant.prompts.system_prompts")
    local fields = BookSettings.applyResponseLanguageOverride({
        interaction_languages = features.interaction_languages,
        user_languages = features.user_languages,
        primary_language = features.primary_language,
        answer_in_book_language = features.answer_in_book_language,
    }, doc_settings, function()
        return BookSettings.bookLanguage(doc_settings, book_path, ui)
    end)
    local language = SystemPrompts.parseUserLanguages(
        fields.interaction_languages or fields.user_languages, fields.primary_language)
    local global = SystemPrompts.parseUserLanguages(
        features.interaction_languages or features.user_languages, features.primary_language)
    return language, language ~= global
end

-- Per-book PRIVACY values (2026-08-02; the eighth kind 2026-10-14): tri-state
-- sidecar keys — true = Allow for this book, false = Never for this book, nil =
-- follow the global value. Enforced by koassistant/request/privacy_gates.lua
-- (ctx.book at every site): a book's Never beats everything, trusted providers
-- and an allowance for one run included (most specific intent — "never share
-- this book's data"); a book's Allow satisfies the global gate only, so the
-- per-action flags still apply (double-gating holds).
BookSettings.KEY_HIGHLIGHTS_SHARING = "koassistant_book_highlights_sharing"
BookSettings.KEY_ANNOTATIONS_SHARING = "koassistant_book_annotations_sharing"
BookSettings.KEY_NOTEBOOK_SHARING = "koassistant_book_notebook_sharing"
BookSettings.KEY_TEXT_EXTRACTION = "koassistant_book_text_extraction"
BookSettings.KEY_NEARBY_TEXT = "koassistant_book_nearby_text"

--- Whether the book's chats and saved results are synced with the reader's other devices
--- (B1129): true | false | nil = as for all books. One answer for all of them
--- (koassistant/storage/sync_choice.lua). Nothing of it is about an AI provider.
BookSettings.KEY_SYNC = require("koassistant.storage.sync_choice").KEY

--- The per-book key of each kind a book can hold a value for (privacy_gates'
--- BOOK_KINDS), for the question's "Allow for this book" and "Not for this book".
BookSettings.PRIVACY_KEY_OF_KIND = {
    highlights = BookSettings.KEY_HIGHLIGHTS_SHARING,
    annotations = BookSettings.KEY_ANNOTATIONS_SHARING,
    notebook = BookSettings.KEY_NOTEBOOK_SHARING,
    book_text = BookSettings.KEY_TEXT_EXTRACTION,
    nearby_text = BookSettings.KEY_NEARBY_TEXT,
}

--- Raw per-book privacy overrides. Pure.
-- @return table { highlights = tri, annotations = tri, notebook = tri, book_text = tri, nearby_text = tri }
function BookSettings.getPrivacyOverrides(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return {} end
    return {
        highlights = doc_settings:readSetting(BookSettings.KEY_HIGHLIGHTS_SHARING),
        annotations = doc_settings:readSetting(BookSettings.KEY_ANNOTATIONS_SHARING),
        notebook = doc_settings:readSetting(BookSettings.KEY_NOTEBOOK_SHARING),
        book_text = doc_settings:readSetting(BookSettings.KEY_TEXT_EXTRACTION),
        nearby_text = doc_settings:readSetting(BookSettings.KEY_NEARBY_TEXT),
    }
end

--- Effective per-book privacy overrides, with the same implication the globals
-- have: allowing annotations implies highlights; denying highlights denies
-- annotations too (the promise is "no highlighted text from this book"). Pure.
-- @return table { highlights = tri, annotations = tri, notebook = tri, book_text = tri, nearby_text = tri }
function BookSettings.effectivePrivacyOverrides(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    local raw = BookSettings.getPrivacyOverrides(doc_settings)
    -- Strict booleans only: a corrupt/hand-edited sidecar value (e.g. the string
    -- "off") must read as "follow global", never as a truthy ALLOW (fail-closed).
    local function tri(v)
        if v == true then return true elseif v == false then return false end
        return nil
    end
    local out = { notebook = tri(raw.notebook), book_text = tri(raw.book_text),
        nearby_text = tri(raw.nearby_text) }
    if raw.highlights == false then out.highlights = false
    elseif raw.highlights == true or raw.annotations == true then out.highlights = true end
    if raw.annotations == false or raw.highlights == false then out.annotations = false
    elseif raw.annotations == true then out.annotations = true end
    return out
end

--- What a tap on a passage's action takes of this book, kept by the reader: one
--- key for each action, this and the action's name (koassistant/ui/kept_source.lua)
BookSettings.SOURCE_PREFIX = "koassistant_book_source_"

-- Every DocSettings sidecar key this module owns. Single source of truth for the
-- "reset book settings" action, the customized-count indicator, and (later) Track 33's
-- storage registry. Keep in sync when adding a per-book setting. (The SOURCE_PREFIX
-- keys are as many as the reader made: perBookKeys adds the ones a book holds.)
BookSettings.SIDECAR_KEYS = {
    BookSettings.KEY_TYPE,
    BookSettings.KEY_DOMAIN,
    BookSettings.KEY_RESEARCH,
    BookSettings.KEY_BACKGROUND,
    BookSettings.KEY_IMAGE_STYLE,
    BookSettings.KEY_IMAGE_LAYOUT,
    BookSettings.KEY_PAGE_HOLD,
    BookSettings.KEY_SPOILER_FREE,
    BookSettings.KEY_BOOK_INFO,
    BookSettings.KEY_AI_TITLE,
    BookSettings.KEY_AI_AUTHOR,
    BookSettings.KEY_QUIZ,
    BookSettings.KEY_TRANSLATION_LANG,
    BookSettings.KEY_DICTIONARY_LANG,
    BookSettings.KEY_RESPONSE_LANG,
    BookSettings.KEY_TEXT_LANG,
    BookSettings.KEY_TRANSLATE_ENGINE,
    BookSettings.KEY_TOOLS,
    BookSettings.KEY_WEB_SEARCH,
    BookSettings.KEY_HIGHLIGHT_CONTEXT,
    BookSettings.KEY_DICTIONARY_CONTEXT,
    BookSettings.KEY_XRAY_AUTO,
    BookSettings.KEY_XRAY_GOAL,
    BookSettings.KEY_XRAY_PROMOTION,
    BookSettings.KEY_XRAY_SPACING,
    BookSettings.KEY_XRAY_MARKING,
    BookSettings.KEY_XRAY_MARKING_DENSITY,
    BookSettings.KEY_XRAY_MARKING_FAMILIES,
    BookSettings.KEY_XRAY_MARKING_TAP,
    BookSettings.KEY_XRAY_AHEAD,
    BookSettings.KEY_XRAY_INTERCEPT,
    BookSettings.KEY_XRAY_CARD,
    BookSettings.KEY_XRAY_CARD_LENGTH,
    BookSettings.KEY_XRAY_AHEAD_CARD,
    BookSettings.KEY_XRAY_CATEGORIES,
    BookSettings.KEY_XRAY_DEPTH,
    BookSettings.KEY_XRAY_TYPE,
    BookSettings.KEY_XRAY_CARRIED,
    BookSettings.KEY_XRAY_STATUS,
    BookSettings.KEY_QUICK_ANSWER,
    BookSettings.KEY_TOOL_EFFORT,
    BookSettings.KEY_WEB_EFFORT,
    BookSettings.KEY_TOOL_WHOLE_TEXT,
    BookSettings.KEY_TEXT_ALONG,
    BookSettings.KEY_HIGHLIGHTS_SHARING,
    BookSettings.KEY_ANNOTATIONS_SHARING,
    BookSettings.KEY_NOTEBOOK_SHARING,
    BookSettings.KEY_TEXT_EXTRACTION,
    BookSettings.KEY_NEARBY_TEXT,
    BookSettings.KEY_SYNC,
}

--- Every per-book key a book can hold a value under: the fixed ones, and those
--- of the actions it keeps a source for (SOURCE_PREFIX).
--- @param store table|nil a book's settings
--- @param fixed table|nil the fixed keys of one screen (default: all of them)
function BookSettings.perBookKeys(store, fixed)
    local keys = {}
    for _i, key in ipairs(fixed or BookSettings.SIDECAR_KEYS) do keys[#keys + 1] = key end
    if store and type(store.heldKeys) == "function" then
        for _i, key in ipairs(store:heldKeys(BookSettings.SOURCE_PREFIX)) do keys[#keys + 1] = key end
    end
    return keys
end

--- Count how many per-book settings deviate from the global defaults: what the
-- book holds itself, a group it follows included. What its folder gives is not
-- the book's; passing the folder by ("Follow global") is.
-- @param keys table|nil the keys to count (default: every per-book key)
-- @return number
function BookSettings.countCustomized(doc_settings, keys)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return 0 end
    local n = 0
    for _i, key in ipairs(keys or BookSettings.perBookKeys(doc_settings)) do
        local layer = BookSettings.layerOf(doc_settings, key)
        if layer == "own" or layer == "group" or (layer == nil
                and BookStore.isGlobalMarker(BookSettings.held(doc_settings, key))
                and BookSettings.folderValue(doc_settings, key) ~= nil) then
            n = n + 1
        end
    end
    return n
end

--- Clear every per-book override so this book follows the global defaults again.
function BookSettings.resetBook(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return end
    local keys = BookSettings.perBookKeys(doc_settings)
    require("koassistant.core.logger").dbg("KOAssistant BookSettings: clearing all",
        #keys, "per-book overrides")
    local synced = BookSettings.held(doc_settings, BookSettings.KEY_SYNC)
    -- G1: markers go too (the reset IS the reader's pick); one reset, no toast per marker
    BookStore.suppress_marker_hook = true
    for _i, key in ipairs(keys) do
        if doc_settings:readSetting(key) ~= nil
            or (type(doc_settings.has) == "function" and doc_settings:has(key)) then
            doc_settings:saveSetting(key, nil)  -- nil = delete (facade + DocSettings alike)
        end
    end
    BookStore.suppress_marker_hook = false
    doc_settings:flush()
    if synced ~= nil then require("koassistant.storage.sync_choice").changed({ doc_settings._path }) end
end

--- Read the per-book AI title/author overrides (what the AI sees for this book).
-- @return title, author  -- each: nil (use metadata) | "" (send empty) | string (custom)
function BookSettings.getMetadataOverride(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return nil, nil end
    return doc_settings:readSetting(BookSettings.KEY_AI_TITLE),
           doc_settings:readSetting(BookSettings.KEY_AI_AUTHOR)
end

--- Apply the per-book AI title/author override to a book_metadata table.
-- Returns a NEW table when an override exists (never mutates the input, which may
-- be a shared config table); returns the input unchanged when no override is set.
-- A nil override leaves the field as-is; "" sends an empty value; a string replaces it.
-- Affects only what KOAssistant sends to the AI — never KOReader's library metadata.
-- @param metadata table|nil  book_metadata { title, author, author_clause, ... }
-- @param doc_settings table|nil
-- @return table|nil
function BookSettings.applyMetadataOverride(metadata, doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    local t, a = BookSettings.getMetadataOverride(doc_settings)
    if t == nil and a == nil then return metadata end
    local m = {}
    if metadata then for k, v in pairs(metadata) do m[k] = v end end
    -- An AI title is a title: the file-name mark comes off with it
    if t ~= nil then m.title = t; m.title_from_filename = nil end
    if a ~= nil then
        m.author = a
        m.author_clause = (a ~= "") and (" by " .. a) or ""
    end
    return m
end

--- Resolve the DocSettings instance for a per-book target.
-- Delegates to SafeDocSettings: always the live in-memory instance when the
-- target book is the open one (avoids a stale-read/whole-file-flush clobber,
-- issue #72); a fresh disk instance only when the book is not open.
-- @return doc_settings|nil
local function resolveDocSettings(ui, document_path)
    return (require("koassistant.storage.doc_settings").resolve(document_path, ui))
end

--- Row label for the Background setting: a one-line preview, or "not set".
-- @return string
function BookSettings.backgroundRowLabel(doc_settings)
    doc_settings = BookStore.wrap(doc_settings)
    local v = BookSettings.getBackground(doc_settings)
    if not v then return _("not set") end
    local layer, source = BookSettings.layerOf(doc_settings, BookSettings.KEY_BACKGROUND)
    if layer == "group" then
        local g = require("koassistant.books.book_groups").byId(source)
        return T(_("Follow group %1"), g and require("koassistant.books.book_groups_ui").displayName(g) or source)
    elseif layer == "folder" then
        return T(_("Follow folder %1"), require("koassistant.books.folder_settings").nameOf(source))
    end
    v = v:gsub("%s+", " ")
    if #v > 28 then
        v = require("koassistant.request.attachments").truncate(v, 28, "head") .. "…"
    end
    return v
end

--- Background editor (book_background_plan.md §4) — the reader's standing note about
-- this book. Module-level because two surfaces open it: the Book Settings screen and
-- the Domain & Type picker (book target only).
-- The explanation lives in `description` (always visible) rather than `input_hint`
-- alone: this field reopens POPULATED, and a hint only shows on an empty field.
-- Saving an empty field clears the setting — no separate "Clear" row needed.
-- @param opts table: { plugin, ui, document_path, doc_settings, on_close }
--   doc_settings: pass an already-resolved instance (callers inside the input dialog
--   have one; avoids new upvalues there — 60-upvalue cap)
function BookSettings.showBackgroundEditor(opts)
    opts = opts or {}
    local doc_settings = opts.doc_settings or resolveDocSettings(opts.ui, opts.document_path)
    if not doc_settings then return end
    local InputDialog = require("ui/widget/inputdialog")
    local input
    local function finish()
        UIManager:close(input)
        if opts.on_close then opts.on_close() end
    end
    local current = doc_settings:readSetting(BookSettings.KEY_BACKGROUND)
    if type(current) ~= "string" then current = "" end
    local own = BookSettings.layerOf(doc_settings, BookSettings.KEY_BACKGROUND) == "own"
    local function write(val)
        doc_settings:saveSetting(BookSettings.KEY_BACKGROUND, val)
        doc_settings:flush()
        if opts.plugin and opts.plugin.updateConfigFromSettings then
            opts.plugin:updateConfigFromSettings()
        end
    end
    local buttons = {{
        { text = _("Cancel"), id = "close", callback = function() finish() end },
        {
            text = _("Save"),
            is_enter_default = true,
            callback = function()
                local text = input:getInputText() or ""
                -- (a group's or a folder's text left as it is goes on being followed)
                if own or text ~= current then
                    if text:match("^%s*$") then
                        text = BookSettings.globalPick(doc_settings, BookSettings.KEY_BACKGROUND)
                    end
                    write(text)
                end
                finish()
            end,
        },
    }}
    -- G1: a book in a group that sets a Background can follow it from here, and
    -- so can one whose folder gives one (B108)
    local path = nil
    if opts.scope ~= "group" and opts.scope ~= "folder" then
        path = opts.document_path or doc_settings._path
            or (type(doc_settings.data) == "table" and doc_settings.data.doc_path) or nil
    end
    for _idx, r in ipairs(BookSettings.groupFollowRows(doc_settings, path, BookSettings.KEY_BACKGROUND,
            function(v)
                v = (tostring(v):gsub("%s+", " "))
                if #v > 24 then v = require("koassistant.request.attachments").truncate(v, 24, "head") .. "…" end
                return v
            end,
            function(val) write(val); finish() end,
            function(active) return active and "● " or "○ " end)) do
        buttons[#buttons + 1] = r
    end
    input = InputDialog:new{
        title = BookSettings.byPlace(opts.scope,
            _("Background (this book)"), _("Background (this group)"), _("Background (this folder)")),
        description = T(BookSettings.byPlace(opts.scope,
            _("Standing context for this book: why you're reading it, the stance you bring, anything the book's own description gets wrong. It is kept with this book and sent with every request about it, alongside your domain and behavior settings. Only the first %1 characters are sent. Leave empty to remove."),
            _("Standing context for every book in this group: why you're reading them, the stance you bring. Books that follow the group send it with every request about them, alongside your domain and behavior settings. Only the first %1 characters are sent. Leave empty to remove."),
            _("Standing context for every book in this folder and its subfolders: why you're reading them, the stance you bring. It is sent with every request about them, alongside your domain and behavior settings, unless a book or its group has its own. Only the first %1 characters are sent. Leave empty to remove.")),
            BookSettings.BACKGROUND_MAX_CHARS),
        input = current,
        input_hint = _("e.g. \"I'm reading this biography critically; I admire its subject and I think the author has an axe to grind\"\ne.g. \"for a seminar on X\" · \"this is the Arberry translation\""),
        allow_newline = true,
        -- Multi-line by default; only text_height works for InputDialog sizing
        text_height = require("device").screen:scaleBySize(200),
        buttons = buttons,
    }
    UIManager:show(input)
    input:onShowKeyboard()
end

--- Build the Domain & Type picker button rows (pure — no I/O).
-- The caller supplies the current state and callbacks; each callback fully
-- performs its write + close/refresh.
--
-- @param state table:
--   domains         array of {id, display_name|name, ...} (already sorted)
--   has_book        bool   -- a book/doc_settings is in scope (show target toggle + book rows)
--   scope           nil | "group" | "folder" -- whose values these are (nil: a book's)
--   is_book_target  bool   -- currently editing the per-book layer (vs global)
--   book_domain     id | "_none" | nil -- the place's OWN pick (nil: it follows)
--   domain_rows     rows of what it can follow (BookSettings.followRows; book target only)
--   global_domain   id | nil
--   type_label      the Type at the edited layer, in words
--   background_label string|nil -- preview for the Background row (book target only)
-- @param cb table (each fully performs write + close/refresh):
--   set_target(new_target)               "book" | "global"
--   pick_book_domain(id | "_none" | nil | a marker)
--   pick_global_domain(id | nil)
--   edit_type()                          the Type's own picker, on the same layer
--   edit_background()                    optional -- omit to hide the Background row
--   close()
-- @param opts table|nil: { omit_close = bool }  -- caller appends its own rows + Close
-- @return table buttons (ButtonDialog rows)
function BookSettings.buildDomainResearchButtons(state, cb, opts)
    local buttons = {}
    local function dot(active) return active and "● " or "○ " end

    -- (tabs only when a book is in scope)
    if state.has_book then
        table.insert(buttons, BookSettings.tabsRow(state.scope, state.is_book_target, cb.set_target))
    end

    if state.is_book_target then
        -- Book target: "Follow global (<value>)" + "None" + each domain (Q3
        -- invariant: the follow row always names the current global value)
        for _idx, row in ipairs(state.domain_rows) do table.insert(buttons, row) end
        table.insert(buttons, {{
            text = dot(state.book_domain == "_none") .. _("None"),
            callback = function() cb.pick_book_domain("_none") end,
        }})
        for _idx, domain in ipairs(state.domains) do
            local id = domain.id
            table.insert(buttons, {{
                text = dot(state.book_domain == id) .. (domain.display_name or domain.name or id),
                callback = function() cb.pick_book_domain(id) end,
            }})
        end
    else
        -- Global target (or no book open): "None" + each domain
        table.insert(buttons, {{
            text = dot(state.global_domain == nil) .. _("None"),
            callback = function() cb.pick_global_domain(nil) end,
        }})
        for _idx, domain in ipairs(state.domains) do
            local id = domain.id
            table.insert(buttons, {{
                text = dot(state.global_domain == id) .. (domain.display_name or domain.name or id),
                callback = function() cb.pick_global_domain(id) end,
            }})
        end
    end

    -- What the text is (B973), a picker of its own: with it goes the handling as
    -- research, whose sign the button that opened this may carry
    table.insert(buttons, {{
        text = T(_("Type: %1 ▾"), state.type_label),
        callback = function() cb.edit_type() end,
    }})

    -- Background (book_background_plan.md §4): book target only — a standing note
    -- about THIS book has no global equivalent. Callers that don't supply
    -- cb.edit_background simply don't get the row.
    if state.is_book_target and cb.edit_background then
        table.insert(buttons, {{
            text = T(_("Background: %1"), state.background_label or _("not set")),
            callback = function() cb.edit_background() end,
        }})
    end

    if not (opts and opts.omit_close) then
        table.insert(buttons, {{
            text = _("Close"),
            id = "close",
            callback = function() cb.close() end,
        }})
    end

    return buttons
end

-- Look up a domain's display name by id (nil id → nil). Bare name, no provenance
-- suffix — used for current-state labels ("Domain: X", "Follow global (X)"); picker
-- option lists keep display_name with its "(file)"/"(custom)" suffix.
local function domainDisplayName(id, features)
    if not id then return nil end
    for _i, d in ipairs(DomainLoader.getSortedDomains(features.custom_domains or {})) do
        if d.id == id then return d.name or d.display_name or id end
    end
    return id
end

--- Domain & Type quick-picker (scope-aware: For this book / Global toggle).
-- A fast domain switch with the door to the Type — used by the Quick Settings panel
-- domain chip and the input-dialog domain button. This is NOT the per-book Book
-- Settings screen (see BookSettings.show); it is the place to set the GLOBAL domain.
-- @param opts table:
--   plugin          AskGPT instance (for plugin.settings + updateConfigFromSettings)
--   ui              KOReader UI (to find the open book's live doc_settings)
--   document_path   string|nil  -- explicit target book; nil = the open book
--   on_close        function|nil -- called after the dialog closes (e.g. reopen QS panel)
--   target_override "book" | "global" | nil  -- forces the editing layer (used by the toggle)
--   note            string|nil  -- a line under the title (showLayeredPicker's)
function BookSettings.showDomainResearch(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local ui = opts.ui
    local on_close = opts.on_close
    local document_path = opts.document_path

    -- opts.global_only: the global values alone (a general or library chat's
    -- Domain chip beside an open book, B586)
    local doc_settings = nil
    if not opts.global_only then doc_settings = opts.doc_settings or resolveDocSettings(ui, document_path) end
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    local all_domains = DomainLoader.getSortedDomains(features.custom_domains or {})

    -- Default to "book" whenever a book is in hand (2026-09-07: it used to
    -- need an existing override, so the normal first visit opened on Global).
    local domain_target = opts.target_override
        or (doc_settings and "book")
        or "global"

    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    -- After a write: close, re-sync in-memory config from disk, notify caller.
    local function commit()
        closeDialog()
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        if on_close then on_close() end
    end
    local function setGlobalFeature(key, value)
        local f = plugin.settings:readSetting("features") or {}
        f[key] = value
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
    end

    local on_book = (doc_settings and domain_target == "book") or false
    local state = {
        domains = all_domains,
        has_book = doc_settings ~= nil,
        is_book_target = on_book,
        scope = opts.scope,
        global_domain = features.selected_domain,
        type_label = on_book and BookSettings.typeLabel(doc_settings, features)
            or WorkType.label(BookSettings.pickedType(nil, features).value),
        background_label = doc_settings and BookSettings.backgroundRowLabel(doc_settings) or nil,
    }

    -- This picker again, on one of its tabs
    local function again(target)
        BookSettings.showDomainResearch({
            plugin = plugin, ui = ui, document_path = document_path,
            doc_settings = opts.doc_settings, scope = opts.scope, global_only = opts.global_only,
            on_close = on_close, target_override = target, note = opts.note,
        })
    end
    local cb = {
        set_target = function(new_target)
            closeDialog()
            again(new_target)
        end,
        pick_book_domain = function(val)
            doc_settings:saveSetting(BookSettings.KEY_DOMAIN, val)
            doc_settings:flush()
            commit()
        end,
        pick_global_domain = function(id)
            setGlobalFeature("selected_domain", id)
            commit()
        end,
        edit_type = function()
            closeDialog()
            BookSettings.showTypePicker({
                plugin = plugin, ui = ui, document_path = document_path,
                doc_settings = doc_settings, scope = opts.scope, global_only = opts.global_only,
                target_override = on_book and "book" or "global",
                on_close = function() again(on_book and "book" or "global") end,
            })
        end,
        edit_background = function()
            closeDialog()
            BookSettings.showBackgroundEditor({
                plugin = plugin, doc_settings = doc_settings, scope = opts.scope,
                document_path = document_path,
                -- Reopen this picker on the same (book) target so the row's
                -- preview refreshes in place
                on_close = function() again("book") end,
            })
        end,
        close = function()
            closeDialog()
            if on_close then on_close() end
        end,
    }

    if state.is_book_target then
        -- What the place follows, and its own pick (nothing while it follows)
        local function follow(key, global_label, value_label, pick)
            local rows, layer = BookSettings.followRows{
                ds = doc_settings, path = document_path or (ui and ui.document and ui.document.file),
                scope = opts.scope, key = key, global = global_label, value_label = value_label, pick = pick,
                dot = function(active) return active and "● " or "○ " end,
            }
            if layer ~= "own" then return rows, nil end
            return rows, doc_settings:readSetting(key)
        end
        state.domain_rows, state.book_domain = follow(BookSettings.KEY_DOMAIN,
            domainDisplayName(features.selected_domain, features) or features.selected_domain or _("None"),
            function(v) return v == "_none" and _("None") or (domainDisplayName(v, features) or v) end,
            cb.pick_book_domain)
    end
    dialog = ButtonDialog:new{
        title = opts.note and _("Domain & Type") .. "\n" .. opts.note or _("Domain & Type"),
        buttons = BookSettings.buildDomainResearchButtons(state, cb),
        -- Tap-outside behaves like Close (plugin tenet, applied across every
        -- picker in this file): the caller's surface must come back
        tap_close_callback = function() dialog = nil; if on_close then on_close() end end,
    }
    require("koassistant.ui.tabs").dress(dialog)
    UIManager:show(dialog)
end

--- Page-based (PDF/DJVU) detection that works with or without an open document.
--- The open document answers for itself alone: a screen about another book (the
--- Book Hub's, a list's) is answered by that book's own format.
local function isPageBased(ui, document_path)
    local doc = ui and ui.document
    if doc and doc.info and (not document_path
            or require("koassistant.storage.doc_settings").samePath(doc.file, document_path)) then
        return doc.info.has_pages or false
    end
    if document_path then
        local ok, DocumentRegistry = pcall(require, "document/documentregistry")
        local prov = ok and DocumentRegistry and DocumentRegistry:getProvider(document_path)
        return (prov and prov.provider or "crengine") ~= "crengine"
    end
    return false
end
BookSettings.isPageBased = isPageBased

--- Tri-state Automatic X-Ray picker (§7 P1) — shared by the Book Settings row
--- and both X-Ray popup rows. Defined AFTER resolveDocSettings (file-local
--- upvalue scope). opts = { plugin, ui, document_path, on_change (called after
--- a pick; refresh state + reopen your surface), on_cancel }.
function BookSettings.showXrayAutoPicker(opts)
    opts = opts or {}
    -- a book's own setting, not a group's or a folder's for its books
    local for_book = opts.scope ~= "group" and opts.scope ~= "folder"
    local doc_settings = opts.doc_settings or resolveDocSettings(opts.ui, opts.document_path)
    if not doc_settings then return end
    local features = opts.plugin and opts.plugin.settings
        and opts.plugin.settings:readSetting("features") or {}
    local cur = BookSettings.xrayAutoOverride(doc_settings, features)
    local was = BookSettings.held(doc_settings, BookSettings.KEY_XRAY_AUTO)
    local global_on = features.xray_auto_update == true
    local function dot(on) return on and "● " or "○ " end
    local picker
    local function pick(val)
        doc_settings:saveSetting(BookSettings.KEY_XRAY_AUTO, val)
        doc_settings:flush()
        UIManager:close(picker)
        -- Round 19: picking On gets the same catch-up flow as the Create
        -- form's follow pick. 2026-09-04: that flow confirms first (Cancel
        -- restores what the book held: `was`), so the surface reopen (on_change)
        -- is DEFERRED to the confirm's outcome — reopening first and again after
        -- would stack two copies of the popup. Only when the picker's book IS the
        -- open book: the engine and the revert both act on the open book's
        -- settings, and Book Settings can target any book from hub surfaces
        local open_here = for_book and (not opts.document_path
            or (opts.ui and opts.ui.document and opts.ui.document.file
                and require("koassistant.storage.doc_settings").samePath(opts.ui.document.file, opts.document_path)))
        if val == "on" and open_here and opts.plugin and opts.plugin._onXrayAutoTurnedOn
                and opts.plugin:_onXrayAutoTurnedOn(cur, opts.on_change, was) then
            return
        end
        if opts.on_change then opts.on_change() end
    end
    local rows, layer = BookSettings.followRows{
        ds = doc_settings, path = opts.document_path or (opts.ui and opts.ui.document and opts.ui.document.file),
        scope = opts.scope, key = BookSettings.KEY_XRAY_AUTO, global = global_on and _("On") or _("Off"),
        value_label = function(v) return v == "on" and _("On") or _("Off") end, pick = pick, dot = dot,
        -- (a value of an older version that says nothing any more is no pick)
        layer_of = function(ds, key)
            if cur == nil then return nil end
            return BookSettings.layerOf(ds, key)
        end,
    }
    rows[#rows + 1] = {{ text = dot(layer == "own" and cur == "on") .. _("On: fully automatic"),
        callback = function() pick("on") end }}
    rows[#rows + 1] = {{ text = dot(layer == "own" and cur == "off") .. _("Off: never automatic"),
        callback = function() pick("off") end }}
    rows[#rows + 1] = {{ text = _("Cancel"), id = "close",
        callback = function()
            UIManager:close(picker)
            if opts.on_cancel then opts.on_cancel() end
        end }}
    picker = ButtonDialog:new{
        title = BookSettings.byPlace(opts.scope, _("Automatic X-Ray (this book)"),
                _("Automatic X-Ray (this group)"), _("Automatic X-Ray (this folder)")) .. "\n"
            .. (for_book
                and _("On: build this book's X-Ray automatically as you read, in checkpoints, always keeping the next one ready ahead of you (background API calls; WiFi + text-extraction consent required).")
                or _("On: every book here builds its X-Ray as you read it, in checkpoints (background API calls; WiFi + text-extraction consent required). A book without an X-Ray asks before the first one is built; one that has an X-Ray goes on with it.")),
        buttons = rows,
        tap_close_callback = function() if opts.on_cancel then opts.on_cancel() end end,
    }
    UIManager:show(picker)
end

-- ── Where a value comes from (a group G1, docs/group_hub_plan.md §2.1; a folder
-- B108, docs/folder_groups_plan.md section 3) ───────────────────────────────────

--- The words for the place whose values a screen shows.
--- @param scope string|nil "group" | "folder"; anything else = a book
function BookSettings.byPlace(scope, book_text, group_text, folder_text)
    if scope == "group" then return group_text end
    if scope == "folder" then return folder_text end
    return book_text
end

--- The name of a two-layer picker's first tab.
function BookSettings.forThisPlace(scope)
    return BookSettings.byPlace(scope, _("For this book"), _("For this group"), _("For this folder"))
end

--- The tabs of a window that shows a value of a book's (a group's, a folder's) and the
--- one for all books: a row for its buttons, drawn as tabs by Tabs.dress.
-- @param on_place boolean the book's own tab is the one that is shown
-- @param show function("book" | "global") the window with that tab
function BookSettings.tabsRow(scope, on_place, show)
    return require("koassistant.ui.tabs").row{
        { text = BookSettings.forThisPlace(scope), active = on_place, callback = function() show("book") end },
        { text = _("Global"), active = not on_place, callback = function() show("global") end },
    }
end

--- What a book holds under a key itself: a value, a marker (BookStore.marker,
--- globalMarker), or nothing.
function BookSettings.held(doc_settings, key)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return nil end
    if type(doc_settings.readRaw) == "function" then return doc_settings:readRaw(key) end
    return doc_settings:readSetting(key)
end

--- What the folder a book (or a folder) lies in gives for a key, whatever it
--- holds itself.
--- @param key string|table one key, or the several that one pick sets
--- @return any value, string|nil folder
function BookSettings.folderValue(doc_settings, key)
    if type(key) == "table" then
        for _idx, k in ipairs(key) do
            local v, folder = BookSettings.folderValue(doc_settings, k)
            if v ~= nil then return v, folder end
        end
        return nil
    end
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings or type(doc_settings.folderValue) ~= "function" then return nil end
    return doc_settings:folderValue(key)
end

local LAYERS = { "own", "group", "folder" }

--- Which layer gives a value: the place itself, the group a book follows for it,
--- the folder it lies in (BookStore's Store:lookup); nil = the value for all
--- books counts. Several keys that one pick sets: the nearest layer any has.
--- @param key string|table
--- @return string|nil layer "own" | "group" | "folder"
--- @return string|nil source the group's id, or the folder
function BookSettings.layerOf(doc_settings, key)
    doc_settings = BookStore.wrap(doc_settings)
    if not doc_settings then return nil end
    if type(key) == "table" then
        local sources = {}
        for _idx, k in ipairs(key) do
            local layer, source = BookSettings.layerOf(doc_settings, k)
            if layer and sources[layer] == nil then sources[layer] = source or false end
        end
        for _idx, layer in ipairs(LAYERS) do
            if sources[layer] ~= nil then return layer, sources[layer] or nil end
        end
        return nil
    end
    if type(doc_settings.lookup) == "function" then
        local _value, layer, source = doc_settings:lookup(key)
        return layer, source
    end
    -- (settings without layers: KOReader's own, a test's table)
    local group_id = BookSettings.followingGroup(doc_settings, key)
    if group_id then return "group", group_id end
    if doc_settings:readSetting(key) ~= nil then return "own" end
    return nil
end

--- A value in words, for a button or a row that is not a picker of it: with the place
--- it comes from beside it ("On (book)", "On (group)", "On (folder)"), and alone where
--- it is the one for all books.
--- @param label string
--- @param key string|table
function BookSettings.withPlace(label, doc_settings, key)
    local layer = BookSettings.layerOf(doc_settings, key)
    if not layer then return label end
    return T(BookSettings.byPlace(layer, _("%1 (book)"), _("%1 (group)"), _("%1 (folder)")), label)
end

--- What a pick of "Follow global" writes: nothing, or, where the folder gives a
--- value, the mark that passes it by (BookStore.globalMarker).
function BookSettings.globalPick(doc_settings, key)
    if BookSettings.folderValue(doc_settings, key) ~= nil then return BookStore.globalMarker() end
    return nil
end

--- A pick that follows, written for several keys that belong together: each gets
--- the group's marker where the group sets it, and none otherwise; "Follow
--- global" passes the folder by where it gives a value; nil takes them all away.
--- @param val table|nil a marker (BookStore.marker, globalMarker)
local function writeFollow(doc_settings, keys, val)
    for _idx, key in ipairs(keys) do
        local marker = nil
        if BookStore.isGlobalMarker(val) then
            marker = BookSettings.globalPick(doc_settings, key)
        elseif val and require("koassistant.books.book_groups").getSetting(val[BookStore.MARKER_FIELD], key) ~= nil then
            marker = val
        end
        if marker then doc_settings:saveSetting(key, marker) else doc_settings:delSetting(key) end
    end
end

-- "Follow group X (value)", "Follow folder X (value)"; nil for a value of its own
local function layerLabel(layer, source, value_label)
    if layer == "group" then
        local g = require("koassistant.books.book_groups").byId(source)
        return T(_("Follow group %1 (%2)"),
            g and require("koassistant.books.book_groups_ui").displayName(g) or source, value_label)
    elseif layer == "folder" then
        return T(_("Follow folder %1 (%2)"),
            require("koassistant.books.folder_settings").nameOf(source), value_label)
    end
    return nil
end

--- The group a book FOLLOWS for a key: the marker its raw value holds (nil = an
--- own value / follow global / no raw read available, e.g. the group facade
--- itself).
function BookSettings.followingGroup(doc_settings, key)
    if not doc_settings or type(doc_settings.readRaw) ~= "function" then return nil end
    local raw = doc_settings:readRaw(key)
    if not BookStore.isMarker(raw) then return nil end
    -- A marker for a group that no longer exists (a groups file restored from
    -- an older backup) reads as follow-global; never show a bare id
    local gid = raw[BookStore.MARKER_FIELD]
    if not require("koassistant.books.book_groups").byId(gid) then return nil end
    return gid
end

--- Row label when a value comes from a group or a folder: "Follow group X
--- (<value>)", "Follow folder X (<value>)"; nil otherwise (callers keep their own
--- label then).
--- @param key string|table
function BookSettings.followGroupLabel(doc_settings, key, value_label)
    local layer, source = BookSettings.layerOf(doc_settings, key)
    return layerLabel(layer, source, value_label)
end

--- The pickers' "Follow group X (<value>)" rows, one per group the book is in that
--- sets the key, then "Follow folder X (<value>)" where the folder gives one.
--- @param path string|nil the book (nil for a group's or a folder's own values: no
---   group rows)
--- @param key string|table one key, or the several that one pick sets (a group is
---   asked for the first)
--- @param pick function(value) the picker's own write: a group's marker, or nil =
---   nothing of its own, so that the folder counts
--- @param dot function(active) the picker's marker glyph
--- @param from table|nil { layer, source = layerOf's answer, when the caller has it;
---   for a value that is read another way than by one key: group_value = fn(group
---   id) -> what the group sets, folder_gives = fn() -> what the folder gives, in
---   words (nil = nothing), and which folder }
function BookSettings.groupFollowRows(doc_settings, path, key, value_label, pick, dot, from)
    local rows = {}
    if not doc_settings then return rows end
    if not from then
        from = {}
        from.layer, from.source = BookSettings.layerOf(doc_settings, key)
    end
    if path and type(doc_settings.readRaw) == "function" then
        local BookGroups = require("koassistant.books.book_groups")
        for _idx, g in ipairs(BookGroups.groupsFor(path)) do
            local gid = g.id
            local gv
            if from.group_value then
                gv = from.group_value(gid)
            else
                gv = BookGroups.getSetting(gid, type(key) == "table" and key[1] or key)
            end
            if gv ~= nil then
                rows[#rows + 1] = {{
                    text = dot(from.layer == "group" and from.source == gid)
                        .. layerLabel("group", gid, value_label(gv)),
                    callback = function() pick(BookStore.marker(gid)) end,
                }}
            end
        end
    end
    local fv, folder = BookSettings.folderValue(doc_settings, key)
    local gives
    if fv ~= nil and from.folder_gives then
        local which
        gives, which = from.folder_gives()
        folder = which or folder
    elseif fv ~= nil then
        gives = value_label(fv)
    end
    if gives then
        rows[#rows + 1] = {{
            text = dot(from.layer == "folder") .. layerLabel("folder", folder, gives),
            callback = function() pick(nil) end,
        }}
    end
    return rows
end

-- The words of the row for the value for all books. A group has no value itself
-- when nothing is set, and neither has a folder with none above it that sets one:
-- its books follow the value for all books.
local function globalRowText(scope, from_folder, global_label)
    if scope == "group" or (scope == "folder" and not from_folder) then
        return T(_("Not set (books follow global: %1)"), global_label)
    end
    return T(_("Follow global (%1)"), global_label)
end

--- The rows above a picker's own values, built one way for a book, a group and a
--- folder: the value for all books, then what the place can follow instead
--- (groupFollowRows, whose parameters most of these are).
--- @param o table { ds, path, scope = nil | "group" | "folder", key, value_label,
---   pick, dot, global = the value for all books in words, layer_of = layerOf's
---   stand-in for a value that is read another way, group_value, folder_gives }
--- @return table rows
--- @return string|nil layer where the value comes from: only an "own" one is
---   marked among the picker's options
function BookSettings.followRows(o)
    local layer, source = (o.layer_of or BookSettings.layerOf)(o.ds, o.key)
    local global_pick = BookSettings.globalPick(o.ds, o.key)
    local rows = { {{
        text = o.dot(layer == nil) .. globalRowText(o.scope, global_pick ~= nil, o.global),
        callback = function() o.pick(global_pick) end,
    }} }
    local path = nil
    if o.scope ~= "group" and o.scope ~= "folder" then path = o.path end
    for _idx, row in ipairs(BookSettings.groupFollowRows(o.ds, path, o.key, o.value_label, o.pick, o.dot,
            { layer = layer, source = source, group_value = o.group_value, folder_gives = o.folder_gives })) do
        rows[#rows + 1] = row
    end
    return rows, layer
end

-- The words for one of a setting's values
local function specWord(spec, v)
    if spec.value_label then return spec.value_label(v) end
    for _idx, o in ipairs(spec.options or {}) do
        if o.value == v then return o.label end
    end
    return tostring(v)
end

-- What a book, a group or a folder has for a setting (its own, or what it
-- follows), or nil. An explicit if: read_book may return false.
local function specHeld(spec, doc_settings)
    if not doc_settings then return nil end
    if spec.read_book then return spec.read_book(doc_settings) end
    return doc_settings:readSetting(spec.key)
end

--- A two-layer setting in words, for the row that opens its picker: the value
--- for all books; for one place its own one, "Follow group X (On)" or "Follow
--- global (On)".
--- @param spec table see showLayeredPicker
--- @param of_place boolean|nil the place's (doc_settings), not all books'
function BookSettings.specValue(spec, doc_settings, features, of_place)
    local global = specWord(spec, spec.global(features))
    if not (of_place and doc_settings) then return global end
    local held = specHeld(spec, doc_settings)
    if held == nil then return T(_("Follow global (%1)"), global) end
    local label = specWord(spec, held)
    return BookSettings.followGroupLabel(doc_settings, spec.keys or spec.key, label) or label
end

-- A setting as a row of a page with tabs ("Name: value ▾"): its own picker,
-- on the tab the page is on. text = its words, where the value alone says too little
local function specRow(ctx, name, spec, text)
    return {{
        text = (text or T(_("%1: %2"), name,
            BookSettings.specValue(spec, ctx.doc_settings, ctx.features, ctx.is_book_target))) .. " ▾",
        callback = function()
            ctx.closeDialog()
            BookSettings.showLayeredPicker(spec, {
                plugin = ctx.plugin, ui = ctx.ui, document_path = ctx.document_path,
                doc_settings = ctx.place, scope = ctx.scope, on_close = ctx.on_close,
                target_override = ctx.is_book_target and "book" or "global",
            })
        end,
    }}
end

-- A picker's last row before Close: the feature's whole Settings screen. What
-- the picker was opened from (the input window, the Reply box) shows its
-- values as they are once the settings close.
local function allSettingsRow(ctx, screen_id)
    return {{
        text = _("All Settings…"),
        callback = function()
            ctx.closeDialog()
            ctx.plugin:onKOAssistantSettings(screen_id, ctx.on_close)
        end,
    }}
end

--- The rows of a two-layer setting, for whichever window shows them: the picker
--- of its own below, or a long press's window (koassistant/ui/hold_window.lua).
--- @param spec table see showLayeredPicker
--- @param opts table likewise
--- @param host table the window:
---   target     "book" | "global" | nil: the tab (nil = the one that holds what counts:
---              the book's where it has or follows a value, or something else of the
---              book's decides; else Global)
---   setTarget  function(target): the other tab was tapped
---   close      function: off the screen, for what opens in its place
---   leave      function|nil: at a pick, before anything else (a window that a pick closes)
---   done       function|nil: at the end of a pick
---   on_close   function|nil: what a picker opened from here comes back to
---   beside     true: the window has more under these rows (a long press's): up to three
---              values stand side by side, and a black line ends what the tabs hold
--- @return table rows
--- @return table ctx what the spec's own functions are handed
function BookSettings.layeredRows(spec, opts, host)
    local plugin = opts.plugin
    local ui = opts.ui
    local document_path = opts.document_path

    -- G1: opts.doc_settings = the group facade (scope "group") — the same
    -- picker edits a GROUP's value; the book tab then reads "For this group".
    -- A folder's (scope "folder", B108) likewise.
    local doc_settings = opts.doc_settings or resolveDocSettings(ui, document_path)
    -- A spec with no key and no rows has no per-book value (the position,
    -- library and habits privacy pickers): no book layer, no For this book
    -- tab, whatever book is in scope (a tap there saved under a nil key and
    -- crashed KOReader; sweep 2026-11-06)
    if spec.key == nil and spec.rows == nil then
        doc_settings = nil
    end
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    -- (a list screen, spec.rows, has no value of its own to read)
    local book_val = nil
    if not spec.rows then book_val = specHeld(spec, doc_settings) end
    local global_val = spec.global and spec.global(features)

    -- The tab that holds what counts (a list screen: the book's whenever there is one)
    local target = spec.book_only and "book" or host.target
        or (doc_settings and (spec.rows or book_val ~= nil
            or spec.decided and spec.decided(doc_settings, features)) and "book")
        or "global"
    local is_book_target = doc_settings ~= nil and target == "book"
    local ctx

    local function commit(val)
        if host.leave then host.leave() end
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        if spec.on_commit then spec.on_commit(plugin, is_book_target) end
        if opts.on_pick then opts.on_pick(val) end
        if host.done then host.done() end
    end
    local function writeBook(val)
        require("koassistant.core.logger").dbg("KOAssistant BookSettings: book override",
            spec.key, "=", tostring(val))
        if spec.set_book then
            spec.set_book(doc_settings, val)
        else
            doc_settings:saveSetting(spec.key, val)
        end
        doc_settings:flush()
        commit(val)
    end
    local function pickBook(val)
        if spec.ask then return spec.ask(ctx, val, function() writeBook(val) end) end
        writeBook(val)
    end
    local function pickGlobal(val)
        require("koassistant.core.logger").dbg("KOAssistant BookSettings: global",
            spec.field or spec.key, "=", tostring(val))
        local f = plugin.settings:readSetting("features") or {}
        if spec.set_global then
            spec.set_global(f, val)
        else
            f[spec.field] = val
        end
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        commit(val)
    end
    local function dot(active) return active and "● " or "○ " end
    local function valueLabel(v) return specWord(spec, v) end

    ctx = {
        doc_settings = doc_settings, features = features,
        is_book_target = is_book_target, plugin = plugin, ui = ui,
        document_path = document_path, place = opts.doc_settings, scope = opts.scope,
        on_close = host.on_close, closeDialog = host.close,
        reopen = function() host.setTarget(is_book_target and "book" or "global") end,
        pick = is_book_target and pickBook or pickGlobal,
    }

    local buttons = {}
    if spec.top_rows then
        for _idx, row in ipairs(spec.top_rows(ctx)) do table.insert(buttons, row) end
    end
    -- (tabs only when a book is in scope)
    if doc_settings and not spec.book_only then
        table.insert(buttons, BookSettings.tabsRow(opts.scope, is_book_target, host.setTarget))
    end

    -- The values, one to a row, the picked one marked (or two to a row where the
    -- spec says so, or side by side, where the window asks for it and there are few).
    -- Optional per-option companion button (spec.option_extra(ctx, value,
    -- selected) -> button|nil), appended to that option's row — the inline
    -- amount dial's seat (round 6, maintainer design: the number sits next to
    -- the picked mode, not on its own row)
    local function valueRows(options, isPicked, pick_fn)
        local beside = host.beside and #options <= 3 and not spec.option_extra and {}
        local half = nil  -- a row of two with room for one more
        for _idx, o in ipairs(options) do
            local selected = isPicked(o.value)
            local button = {
                text = dot(selected) .. o.label,
                callback = function() pick_fn(o.value) end,
                hold_callback = o.hold and function() o.hold(ctx) end or nil,
            }
            local pairs_up = spec.columns == 2 and not o.full
            if beside then
                beside[#beside + 1] = button
            elseif half and pairs_up then
                half[2] = button
                half = nil
            else
                local row = { button, spec.option_extra and spec.option_extra(ctx, o.value, selected) or nil }
                table.insert(buttons, row)
                half = pairs_up and row or nil
            end
        end
        if beside then table.insert(buttons, beside) end
    end
    if spec.rows then
        for _idx, row in ipairs(spec.rows(ctx)) do table.insert(buttons, row) end
    elseif is_book_target then
        -- What the place can follow; a followed value never marks an option too
        local rows, layer = BookSettings.followRows{
            ds = doc_settings, path = document_path or (ui and ui.document and ui.document.file),
            scope = opts.scope, key = spec.keys or spec.key, layer_of = spec.layer_of,
            global = valueLabel(global_val), value_label = valueLabel, group_value = spec.group_value,
            folder_gives = spec.folder_gives and function() return spec.folder_gives(doc_settings, features) end,
            pick = pickBook, dot = dot,
        }
        for _idx, r in ipairs(rows) do table.insert(buttons, r) end
        valueRows(spec.book_options or spec.options, function(v) return layer == "own" and book_val == v end, pickBook)
    else
        valueRows(spec.options, function(v) return global_val == v end, pickGlobal)
    end
    if spec.bottom_rows then
        for _idx, row in ipairs(spec.bottom_rows(ctx)) do table.insert(buttons, row) end
    end
    if host.beside and doc_settings and not spec.book_only then buttons[#buttons].tabs_end = true end
    return buttons, ctx
end

--- A tap on a switch a book can have its own value of (a panel's tile, the highlight
--- menu's Quick Answer): what the button shows is turned over where it is kept, in the
--- open book where that has its own, else for all books. A value the book has from its
--- group or its folder, or that follows from something else about it, is not a tap's to
--- change: nothing is written then, and the button opens the window of its long press,
--- which says where the value comes from.
--- @param spec table see showLayeredPicker
--- @param doc_settings table|nil the open book's settings
--- @param on boolean what the button shows now
--- @return boolean whether it was turned over
function BookSettings.turnOver(spec, plugin, doc_settings, on)
    local layer = nil
    if specHeld(spec, doc_settings) ~= nil then
        layer = (spec.layer_of or BookSettings.layerOf)(doc_settings, spec.key)
    end
    if layer == "group" or layer == "folder"
            or spec.decided and spec.decided(doc_settings, plugin.settings:readSetting("features") or {}) then
        return false
    end
    -- (the write is the one of a pick on that tab)
    local ctx = select(2, BookSettings.layeredRows(spec, { plugin = plugin, doc_settings = doc_settings },
        { target = layer and "book" or "global" }))
    ctx.pick(not on)
    return true
end

--- Canonical two-layer picker engine (book_global_consolidation_plan.md P1,
-- 2026-08-16). ONE implementation of the For-this-book ↔ Global picker shape
-- every book-overridable setting shares (the showWebSearch shape): target
-- toggle header row with dot marks, book tab led by the explicit
-- "Follow global (<current value>)" reset row, then one radio row per value —
-- binaries and value ladders alike. The showX entry points below are thin
-- spec wrappers; a NEW two-layer picker adds a spec, never a clone.
-- spec fields:
--   title        string, or fn(ctx) -> string
--   about        optional: one sentence on what it is, under the title
--   note         optional fn(ctx) -> string|nil: a line on how things stand (why
--                spoiler protection is off here)
--   settings     optional: the id of its page in Settings (the row All Settings…)
--   key          sidecar key (book layer; picking nil = nothing of its own)
--   keys         the several keys one pick sets together (the X-Ray presets),
--                `key` among them
--   options      { { value=..., label=... }, ... } radio rows, in order; hold =
--                fn(ctx) what a long press on one does, full = true a row of
--                its own where they stand in columns
--   columns      2 = two options to a row (short names)
--   book_options optional radio rows for the book (and group) tab when its
--                values differ from the global ones (privacy: a book holds
--                Allow or Never, all books Ask, Allow or Never)
--   global       fn(features) -> current global value (the check pattern lives
--                there so it always matches the schema default)
--   field        features key for the plain global write, OR:
--   set_global   fn(features_tbl, val) custom global write (mutate only;
--                the engine saves + flushes)
--   read_book    optional fn(doc_settings) -> value (legacy normalization)
--   layer_of     optional fn(doc_settings) -> layer, source: BookSettings.layerOf
--                as the spec reads the value, where an older stored value
--                changed its meaning
--   group_value  optional fn(group id) -> what a group sets (default: its value
--                for the first key)
--   folder_gives optional fn(doc_settings, features) -> what the folder gives, in
--                words, and which folder (default: value_label of its value)
--   set_book     optional fn(doc_settings, val) custom book write for a pick
--                that sets several keys (the X-Ray presets); val nil = nothing
--                of its own, a marker = follow that group, or the value for all
--                books where a folder gives another (BookStore.globalMarker).
--                The engine flushes. Default: saveSetting(spec.key, val)
--   ask          optional fn(ctx, value, go): before a pick for the book is written
--                (value as for set_book): a question where it needs one, then go()
--   value_label  optional fn(value) -> short label for the Follow-global row
--                (default: the matching option's label)
--   top_rows     optional fn(ctx) -> button rows ABOVE the target toggle
--   bottom_rows  optional fn(ctx) -> button rows between values and Close
--   option_extra optional fn(ctx, value, selected) -> button|nil appended to
--                that option's row (inline dials, e.g. the context amount)
--   on_commit    optional fn(plugin, is_book_target) extra hook after any write
--   decided      optional fn(doc_settings, features) -> true while the value in effect
--                follows from something else about the book (spoiler protection: its
--                Type, its being finished)
--   rows         optional fn(ctx) -> button rows: a LIST screen under the same
--                tabs (several settings at the tab's layer, each row opening
--                its own picker and coming back through ctx.reopen; the
--                Privacy & Data screen). key, options, global and the value
--                rows are not used then.
--   book_only    true: for the book alone, without the tabs (such a list, or a value
--                whose choice for all books has a page of its own)
-- ctx handed to title/note/top_rows/bottom_rows/rows/hold: { doc_settings,
-- features, is_book_target, plugin, ui, document_path, place + scope (a group's or
-- a folder's values: opts.doc_settings, opts.scope), on_close, closeDialog, reopen
-- (the same screen on the same tab), pick = fn(value) (a value picked on this tab,
-- as a tap on its option does) }. A row that opens another setting's picker is
-- specRow(ctx, name, spec).
-- opts (every wrapper's public contract, unchanged):
-- { plugin, ui, document_path, on_close, target_override }
-- on_pick(val) optional: a value was picked here (called before on_close; the
-- pickers opened from this one do not carry it)
function BookSettings.showLayeredPicker(spec, opts)
    opts = opts or {}
    local on_close = opts.on_close
    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    local buttons, ctx = BookSettings.layeredRows(spec, opts, {
        target = opts.target_override,
        setTarget = function(target)
            closeDialog()
            local again = {}
            for k, v in pairs(opts) do again[k] = v end
            again.target_override = target
            BookSettings.showLayeredPicker(spec, again)
        end,
        close = closeDialog, leave = closeDialog,
        on_close = on_close, done = on_close,
    })
    if spec.settings then table.insert(buttons, allSettingsRow(ctx, spec.settings)) end
    table.insert(buttons, {{
        text = _("Close"), id = "close",
        callback = function()
            closeDialog()
            if on_close then on_close() end
        end,
    }})

    local title = spec.title
    if type(title) == "function" then title = title(ctx) end
    local note = spec.note and spec.note(ctx)
    if note then title = title .. "\n" .. note end
    -- opts.note: a line of the button that opened this (what the asterisk on it
    -- means: QuickPreset.note), in the place of what the setting is
    local line = opts.note or spec.about
    if line then title = title .. "\n" .. line end
    dialog = ButtonDialog:new{ title = title, buttons = buttons,
        tap_close_callback = function() dialog = nil; if on_close then on_close() end end }
    require("koassistant.ui.tabs").dress(dialog)
    UIManager:show(dialog)
end

--- Label grammar for rows/tiles that DISPLAY a two-layer value (the P4 sweep
-- consumer): "<Setting>: <value> (book|global)". The layer tag mirrors
-- override PRESENCE (Q3: same-as-global picks are real pins); a row following
-- global still names the value — bare "(global)" with no value is the C1
-- defect this round retires.
function BookSettings.layeredLabel(setting_label, value_label, layer)
    if layer == "book" then
        return T(_("%1: %2 (book)"), setting_label, value_label)
    elseif layer == "global" then
        return T(_("%1: %2 (global)"), setting_label, value_label)
    end
    return T(_("%1: %2"), setting_label, value_label)
end

--- Row label for the Image style setting: the book's own style, the group's
--- it follows, or the global Style it follows.
-- @param features table|nil the saved features (the global Style)
-- @return string
function BookSettings.imageStyleRowLabel(doc_settings, features)
    local own = BookSettings.getImageStyle(doc_settings)
    if not own then
        return T(_("Follow global (%1)"),
            BookSettings.imageStyleLabel(BookSettings.globalImageStyle(features), features))
    end
    local label = BookSettings.imageStyleLabel(own, features)
    local layer, source = imageStyleLayer(doc_settings)
    return layerLabel(layer, source, label) or label
end

--- Image style picker (For this book ↔ Global): the picture popup's Style
-- button for a book's picture, the Book Settings row and a group's. Book (and
-- group): Follow global / each listed style / Custom… (the reader's own
-- words). Global: the Style setting's own choices (features.image_gen_style,
-- with image_gen_style_custom for Custom). The Custom… row is this spec's:
-- it asks for the words in a box and saves them at the tab's layer.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showImageStylePicker(opts)
    opts = opts or {}
    local PromptWriter = require("koassistant.images.prompt_writer")
    local plugin = opts.plugin
    local function saved()
        return plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    end
    local options = {}
    for _idx, s in ipairs(PromptWriter.STYLES) do
        options[#options + 1] = { value = s.value, label = s.row or s.text }
    end
    BookSettings.showLayeredPicker({
        title = _("Image style"),
        key = BookSettings.KEY_IMAGE_STYLE,
        options = options,
        global = BookSettings.globalImageStyle,
        set_global = function(f, val) f.image_gen_style = val end,
        read_book = BookSettings.getImageStyle,
        layer_of = imageStyleLayer,
        set_book = BookSettings.writeImageStyle,
        value_label = function(v) return BookSettings.imageStyleLabel(v, saved()) end,
        bottom_rows = function(ctx)
            -- The typed words in effect at this tab's layer, if any
            local words
            if ctx.is_book_target then
                local style, custom = BookSettings.imageStyleOf(ctx.doc_settings)
                if style == "custom" and imageStyleLayer(ctx.doc_settings) == "own" then words = custom end
            elseif BookSettings.globalImageStyle(ctx.features) == "custom" then
                words = PromptWriter.cleanStyle(ctx.features.image_gen_style_custom)
            end
            local function done()
                if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
                if ctx.on_close then ctx.on_close() end
            end
            return { { {
                text = (words and "● " or "○ ")
                    .. (words and T(_("Custom (%1)"), BookSettings.imageStyleLabel(words)) or _("Custom…")),
                callback = function()
                    local to_book = ctx.is_book_target
                    ctx.closeDialog()
                    require("koassistant.images.image_options").askStyle({
                        scope = to_book and (opts.scope or "book") or nil,
                        current = words,
                        on_cancel = ctx.reopen,
                        on_save = function(text)
                            if to_book then
                                BookSettings.writeImageStyle(ctx.doc_settings, text)
                                ctx.doc_settings:flush()
                            else
                                local f = saved()
                                f.image_gen_style = "custom"
                                f.image_gen_style_custom = text
                                plugin.settings:saveSetting("features", f)
                                plugin.settings:flush()
                            end
                            done()
                        end,
                    })
                end,
            } } }
        end,
    }, opts)
end

--- Row label for the Image layout setting: the book's own layout, the
--- group's it follows, or the global Layout it follows.
-- @param features table|nil the saved features (the global Layout)
-- @return string
function BookSettings.imageLayoutRowLabel(doc_settings, features)
    local own = BookSettings.getImageLayout(doc_settings)
    if not own then
        return T(_("Follow global (%1)"),
            BookSettings.imageLayoutLabel(BookSettings.globalImageLayout(features)))
    end
    local label = BookSettings.imageLayoutLabel(own)
    local layer, source = imageLayoutLayer(doc_settings)
    return layerLabel(layer, source, label) or label
end

--- Image layout picker (For this book ↔ Global): the picture popup's Layout
-- button for a book's picture, the Book Settings row and a group's. Book (and
-- group): Follow global / each layout. Global: the Layout setting's choices.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showImageLayoutPicker(opts)
    local options = {}
    for _idx, l in ipairs(require("koassistant.images.prompt_writer").LAYOUTS) do
        options[#options + 1] = { value = l.value, label = l.text }
    end
    BookSettings.showLayeredPicker({
        title = _("Image layout"),
        key = BookSettings.KEY_IMAGE_LAYOUT,
        options = options,
        global = BookSettings.globalImageLayout,
        field = "image_gen_layout",
        read_book = BookSettings.getImageLayout,
        layer_of = imageLayoutLayer,
        set_book = BookSettings.writeImageLayout,
    }, opts)
end

-- One of the choices of Read Pages as Images, by its value
local function pageHoldChoice(value)
    for _idx, choice in ipairs(require("koassistant.ui.page_hold").CHOICES) do
        if choice.value == value then return choice end
    end
    return nil
end

local function globalPageHold(features)
    return (pageHoldChoice(features and features.page_hold) or pageHoldChoice("off")).value
end

--- Whether a long press on a book's pages picks from the picture of the page, and
--- Translate Page sends it: what somebody chose for the book, its group or its
--- folder, else the one for all books.
-- @return string the value of one of PageHold.CHOICES
-- @return string whose it is: "book" | "group" | "folder" | "global"
-- @return string|nil the group's id, or the folder
function BookSettings.resolvePageHold(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local choice = doc_settings and pageHoldChoice(doc_settings:readSetting(BookSettings.KEY_PAGE_HOLD))
    if not choice then return globalPageHold(features), "global" end
    local layer, source = BookSettings.layerOf(doc_settings, BookSettings.KEY_PAGE_HOLD)
    return choice.value, layer == "own" and "book" or layer, source
end

--- A choice of Read Pages as Images in words.
function BookSettings.pageHoldLabel(value)
    return (pageHoldChoice(value) or pageHoldChoice("off")).label
end

--- Row label for Read Pages as Images: the book's own choice, or the one it follows.
-- @return string
function BookSettings.pageHoldRowLabel(doc_settings, features)
    local value, layer, source = BookSettings.resolvePageHold(doc_settings, features)
    local label = BookSettings.pageHoldLabel(value)
    if layer == "global" then return T(_("Follow global (%1)"), label) end
    return layerLabel(layer, source, label) or label
end

--- Read Pages as Images picker (For this book ↔ Global), Book Settings' row and a
--- group's or a folder's. Turned on while KOReader's Long-press on text is on "Do
--- nothing", it says so.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showPageHoldPicker(opts)
    local plugin, on_close = opts.plugin, opts.on_close
    local through, picked = {}, nil
    for k, v in pairs(opts) do through[k] = v end
    through.on_pick = function(value) picked = value end
    through.on_close = function()
        if picked and picked ~= "off" then
            plugin:warnIfLongPressBlocks("page", on_close)
        elseif on_close then
            on_close()
        end
    end
    BookSettings.showLayeredPicker({
        title = _("Read Pages as Images") .. "\n"
            .. _("For a scan, or a book whose text comes out wrong: a long-press picks from the image of the page, and Translate Page sends it."),
        key = BookSettings.KEY_PAGE_HOLD,
        options = require("koassistant.ui.page_hold").CHOICES,
        global = globalPageHold,
        field = "page_hold",
    }, through)
end

-- How much is looked up for one question: Text Search's and the web's own.
-- @param kind "tool" | "web"
local function depthSpec(kind)
    if kind == "web" then
        return {
            title = _("Web Search Depth"),
            key = BookSettings.KEY_WEB_EFFORT,
            field = "web_search_effort",
            global = function(f) return f.web_search_effort or "standard" end,
            value_label = BookSettings.webEffortLabel,
            options = {
                { value = "light", label = _("Light (fewest searches)") },
                { value = "standard", label = _("Standard") },
                { value = "thorough", label = _("Thorough (most searches)") },
            },
        }
    end
    return {
        title = _("Text Search Depth"),
        key = BookSettings.KEY_TOOL_EFFORT,
        field = "tool_lookup_effort",
        global = function(f) return f.tool_lookup_effort or "standard" end,
        value_label = BookSettings.toolEffortLabel,
        options = {
            { value = "quick", label = _("Quick (up to 4 lookups)") },
            { value = "standard", label = _("Standard (up to 8 lookups)") },
            { value = "thorough", label = _("Thorough (up to 16 lookups)") },
        },
    }
end

-- "Read short texts whole": the size (B402). The options are the settings row's
-- own (koassistant/ui/settings_schema.lua tool_whole_text).
local function wholeTextSpec()
    return {
        title = _("Read Short Texts Whole"),
        about = _("A readable text up to this size goes to the AI in one piece instead of being searched."),
        key = BookSettings.KEY_TOOL_WHOLE_TEXT,
        field = "tool_whole_text",
        global = function(f) return BookSettings.resolveToolWholeText(nil, f) end,
        value_label = BookSettings.wholeTextLabel,
        options = {
            { value = false, label = _("Off") },
            { value = "small", label = _("Small (16,000 characters)") },
            { value = true, label = _("Medium (64,000 characters)") },
            { value = "large", label = _("Large (128,000 characters)") },
        },
    }
end

local ON_OFF = {
    { value = true, label = _("On") },
    { value = false, label = _("Off") },
}

--- Text Search as a two-layer setting. Book: Follow global / On / Off
--- (KEY_TOOLS). Global: On / Off (features.enable_book_tools; legacy
--- tools_posture cleared). What the search is, is its one sentence (or, opened
--- from a button Quick has changed, what that is: opts.note).
function BookSettings.textSearchSpec()
    return {
        title = _("Text Search"),
        about = require("koassistant.core.constants").textSearchLine(),
        settings = "text_search_submenu",
        key = BookSettings.KEY_TOOLS,
        -- Legacy per-book strings ("auto"/"manual"/"off") read as their binary
        -- equivalent; new writes store true/false/nil only
        read_book = function(ds) return toolsValueOn(ds:readSetting(BookSettings.KEY_TOOLS)) end,
        global = function(f) return (BookSettings.resolveBookTools(nil, f)) end,
        set_global = function(f, val)
            f.enable_book_tools = val
            f.tools_posture = nil
        end,
        options = ON_OFF,
        bottom_rows = function(ctx)
            return {
                specRow(ctx, _("Search Depth"), depthSpec("tool")),
                specRow(ctx, _("Read Short Texts Whole"), wholeTextSpec()),
            }
        end,
    }
end

--- The Text Search picker (For this book ↔ Global): the long press of the
-- toolbar's and the Reply box's button, and a row of Book Settings.
-- @param opts table: { plugin, ui, document_path, on_close, target_override, note }
function BookSettings.showToolsPosture(opts)
    BookSettings.showLayeredPicker(BookSettings.textSearchSpec(), opts)
end

--- Send with Every Request as a two-layer setting (B1072). Book: Follow global /
--- a part of the text (KEY_TEXT_ALONG). Global: features.text_along.
function BookSettings.textAlongSpec()
    local options = {}
    for _idx, v in ipairs(TEXT_ALONG) do
        options[#options + 1] = { value = v, label = BookSettings.textAlongLabel(v) }
    end
    return {
        title = _("Send with Every Request"),
        about = _("This part of the text goes along with every message and every action on a passage. Not with the dictionary, Translate, or actions that pick their own source (Explain in Context)."),
        -- What the open text makes of the pick (a group's or a folder's value is
        -- many texts')
        note = function(ctx)
            local ui = ctx.ui
            if ctx.scope or not (ctx.doc_settings and ui and ui.document)
                    or ctx.document_path and ctx.document_path ~= ui.document.file then
                return nil
            end
            local value = BookSettings.resolveTextAlong(ctx.doc_settings, ctx.features)
            if value == "chapter" and #require("koassistant.request.context_extractor").contents(ui) == 0 then
                return _("This text has no table of contents: there is no chapter to send.")
            end
            if (value == "chapter" or value == "full")
                    and BookSettings.resolveSpoilerPosture(ctx.doc_settings, ctx.features).protected then
                if value == "chapter" then
                    return _("Spoiler protection is on: the chapter goes along only up to your position.")
                end
                return _("Spoiler protection is on: the text goes along only up to your position.")
            end
        end,
        settings = "text_search_submenu",
        key = BookSettings.KEY_TEXT_ALONG,
        field = "text_along",
        global = function(f) return BookSettings.resolveTextAlong(nil, f) end,
        value_label = BookSettings.textAlongLabel,
        options = options,
    }
end

--- The Send with Every Request picker (For this book ↔ Global): the long press of
-- the toolbar's Scope button, and a row of a book's, a group's and a folder's settings.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showTextAlong(opts)
    BookSettings.showLayeredPicker(BookSettings.textAlongSpec(), opts)
end

--- Web search as a two-layer setting. Book: Follow global / On / Off
--- (KEY_WEB_SEARCH). Global: On / Off (features.enable_web_search).
function BookSettings.webSearchSpec()
    return {
        title = _("Web Search"),
        settings = "web_search_submenu",
        key = BookSettings.KEY_WEB_SEARCH,
        field = "enable_web_search",
        global = function(f) return f.enable_web_search == true end,
        options = ON_OFF,
        bottom_rows = function(ctx) return { specRow(ctx, _("Search Depth"), depthSpec("web")) } end,
    }
end

--- Quick web-search picker (For this book ↔ Global): the Web chip's long press.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showWebSearch(opts)
    BookSettings.showLayeredPicker(BookSettings.webSearchSpec(), opts)
end

--- The depth of a search as a picker of its own (a row of Book Settings).
-- @param opts table: { plugin, ui, document_path, on_close, target_override, kind="tool"|"web" }
function BookSettings.showEffortPicker(opts)
    BookSettings.showLayeredPicker(depthSpec(opts and opts.kind), opts)
end

--- Who translates (For this book ↔ Global): the AI model, or KOReader's
-- translator with no AI (B785). Reached from Book Settings ▸ Language.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showTranslateEnginePicker(opts)
    BookSettings.showLayeredPicker({
        title = _("Translate With") .. "\n"
            .. _("Google Translate needs no AI model and no key: the text you translate goes to Google, nothing else."),
        key = BookSettings.KEY_TRANSLATE_ENGINE,
        field = "translate_engine",
        global = function(f) return f.translate_engine == "machine" and "machine" or "ai" end,
        value_label = BookSettings.translateEngineLabel,
        options = {
            { value = "ai", label = _("AI model") },
            { value = "machine", label = _("Google Translate (no AI)") },
        },
    }, opts)
end

--- "Read short texts whole" as a picker of its own (Book Settings ▸ Chat behavior).
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showWholeTextPicker(opts)
    BookSettings.showLayeredPicker(wholeTextSpec(), opts)
end

--- Quick Answer's DEFAULT as a two-layer setting: the ⚡ chip's starting state
--- on fresh chat dialogs only; open chats and the session chip are untouched.
--- Book: Follow global / On / Off (KEY_QUICK_ANSWER). Global: On / Off
--- (features.quick_answer_default).
function BookSettings.quickAnswerSpec()
    return {
        title = _("Quick Answer Default"),
        key = BookSettings.KEY_QUICK_ANSWER,
        field = "quick_answer_default",
        global = function(f) return f.quick_answer_default == true end,
        options = ON_OFF,
    }
end

--- Quick Answer DEFAULT picker (For this book ↔ Global): a row of Book Settings.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showQuickAnswerDefault(opts)
    BookSettings.showLayeredPicker(BookSettings.quickAnswerSpec(), opts)
end

--- The Quick Answer switch as a button, one way for the panels' tile and the
-- highlight menu's button (B1051): the value in effect, and whose it is.
-- @param doc_settings table|nil the open book's settings
-- @return string
function BookSettings.quickAnswerValue(doc_settings, features)
    return BookSettings.withPlace(
        BookSettings.resolveQuickAnswerDefault(doc_settings, features) and _("On") or _("Off"),
        doc_settings, BookSettings.KEY_QUICK_ANSWER)
end

--- The button's words. The ⚡ before them is the caller's (the panels and the
-- highlight menu have their own emoji switches).
function BookSettings.quickAnswerLabel(doc_settings, features)
    return T(_("Quick Answer: %1"), BookSettings.quickAnswerValue(doc_settings, features))
end

--- A tap on it (turnOver).
-- @param plugin table the plugin's instance
-- @param doc_settings table|nil the open book's settings
-- @return boolean false: the button opens its window
function BookSettings.toggleQuickAnswer(plugin, doc_settings)
    return BookSettings.turnOver(BookSettings.quickAnswerSpec(), plugin, doc_settings,
        BookSettings.resolveQuickAnswerDefault(doc_settings, plugin.settings:readSetting("features") or {}))
end

--- Spoiler protection as a two-layer setting. Book: Follow global / On / Off
--- (KEY_SPOILER_FREE). Global: On / Off (features.spoiler_free_chat, default ON).
function BookSettings.spoilerSpec()
    return {
        title = _("Spoiler Protection"),
        -- §5, never graying: the Type (and, since 2026-08-11, the Finished
        -- status) disables protection outright — say so while still showing
        -- the stored state the rows edit.
        note = function(ctx)
            local posture = BookSettings.resolveSpoilerPosture(ctx.doc_settings, ctx.features)
            if posture.reason == "type" and posture.found then
                return T(_("Off here by itself: the Type is %1, and there is nothing in one to spoil. Pick On for this book to keep it on."),
                    WorkType.label(posture.type))
            elseif posture.reason == "type" then
                return T(_("Off here, whatever is picked below: the Type is %1, and there is nothing in one to spoil."),
                    WorkType.label(posture.type))
            elseif posture.reason == "finished" then
                return _("This book is marked finished: protection is off while it stays finished.")
            end
        end,
        key = BookSettings.KEY_SPOILER_FREE,
        field = "spoiler_free_chat",
        global = function(f) return f.spoiler_free_chat ~= false end,
        decided = function(ds, f)
            local reason = BookSettings.resolveSpoilerPosture(ds, f).reason
            return reason == "type" or reason == "finished"
        end,
        options = ON_OFF,
        on_commit = function(plugin)
            -- 50(f): spoiler posture may have flipped — let X-Ray promotion
            -- re-evaluate now instead of waiting for a page turn (safe no-op
            -- when nothing applies; rung-completion granularity while a chain
            -- runs)
            if plugin and plugin._scheduleXrayLadderPromotion then
                plugin:_scheduleXrayLadderPromotion()
            end
        end,
    }
end

--- Quick spoiler-protection picker (For this book ↔ Global): a row of Book Settings.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showSpoilerFree(opts)
    BookSettings.showLayeredPicker(BookSettings.spoilerSpec(), opts)
end

-- The domain a request answers from, a value a book can have its own of (Domain & Type
-- has it with the door to the Type). A book's "_none" = none, whatever all books have.
local function domainSpec(features)
    local for_all, for_book = { { value = nil, label = _("None") } }, { { value = "_none", label = _("None") } }
    for _idx, domain in ipairs(DomainLoader.getSortedDomains(features.custom_domains or {})) do
        local option = { value = domain.id, label = domain.display_name or domain.name or domain.id }
        for_all[#for_all + 1], for_book[#for_book + 1] = option, option
    end
    return {
        title = _("Domain"),
        key = BookSettings.KEY_DOMAIN,
        field = "selected_domain",
        global = function(f) return f.selected_domain end,
        value_label = function(v) return v ~= "_none" and domainDisplayName(v, features) or _("None") end,
        options = for_all,
        book_options = for_book,
    }
end

--- Domain picker (For this book ↔ Global): a tap on the panels' tile. With a book open it
-- comes up on the book's own tab, also where the book follows the one for all books: a
-- domain is what a text is about.
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showDomainPicker(opts)
    local through = {}
    for k, v in pairs(opts) do through[k] = v end
    through.target_override = opts.target_override or "book"
    BookSettings.showLayeredPicker(domainSpec(opts.plugin.settings:readSetting("features") or {}), through)
end

-- What the text is, as a row
local function typeRow(ctx)
    return {{
        text = T(_("Type: %1"), ctx.is_book_target and BookSettings.typeLabel(ctx.doc_settings, ctx.features)
            or WorkType.label(BookSettings.pickedType(nil, ctx.features).value)) .. " ▾",
        callback = function()
            ctx.closeDialog()
            BookSettings.showTypePicker({
                plugin = ctx.plugin, ui = ctx.ui, document_path = ctx.document_path,
                doc_settings = ctx.place, scope = ctx.scope, on_close = ctx.on_close,
                target_override = ctx.is_book_target and "book" or "global",
            })
        end,
    }}
end

-- A book's Background, as a row
local function backgroundRow(ctx)
    return {{
        text = T(_("Background: %1"), BookSettings.backgroundRowLabel(ctx.doc_settings)) .. " ▾",
        callback = function()
            ctx.closeDialog()
            BookSettings.showBackgroundEditor({
                plugin = ctx.plugin, ui = ctx.ui, document_path = ctx.document_path,
                doc_settings = ctx.place, scope = ctx.scope, on_close = ctx.on_close,
            })
        end,
    }}
end

--- The domain, the Type and a book's Background as one page of rows (the Domain
--- tile's long press).
function BookSettings.domainSpecs()
    return {
        title = _("Domain"),
        rows = function(ctx)
            return {
                specRow(ctx, _("Domain"), domainSpec(ctx.features)),
                typeRow(ctx),
                ctx.is_book_target and backgroundRow(ctx) or nil,
            }
        end,
    }
end

--- What is changed most of a book's settings, as one page of rows (the Book
--- Settings tile's long press).
function BookSettings.bookSpecs()
    return {
        title = _("Book Settings"),
        book_only = true,
        rows = function(ctx)
            return {
                typeRow(ctx),
                specRow(ctx, _("Domain"), domainSpec(ctx.features)),
                backgroundRow(ctx),
                specRow(ctx, _("Spoiler Protection"), BookSettings.spoilerSpec(),
                    ctx.doc_settings and BookSettings.spoilerRowText(ctx.doc_settings, ctx.features)),
                {{ text = _("Language for This Book…"), callback = function()
                    ctx.closeDialog()
                    BookSettings.showLanguageConfig({
                        plugin = ctx.plugin, ui = ctx.ui, document_path = ctx.document_path,
                        on_close = ctx.on_close,
                    })
                end }},
            }
        end,
    }
end

-- What goes along with a message, behind the toolbar's Scope button: asked about the
-- whole text, a part of it by itself; beside a passage (the button reads Ctx) how much
-- of the text around the passage, and that part too. No tile stands for either.
local function scopeTile()
    return {
        name = _("Scope"),
        about = _("What of the text goes along with every message."),
        layered = function()
            local spec = BookSettings.textAlongSpec()
            spec.columns = 2
            return spec
        end,
        settings = "text_search_submenu",
    }
end
local function contextTile()
    return {
        name = _("Context"),
        about = _("How much text around the passage goes along."),
        layered = function() return BookSettings.highlightContextSpec() end,
        settings = "surrounding_context",
    }
end

-- The buttons of a chat's toolbar, by what each stands for:
--   chip   its id on the toolbar
--   tile   the tile whose window its long press has (koassistant/ui/panel_tiles.lua),
--          or a function that makes one
--   tap    what a tap on it does, for that window
--   on     its default here, for the book the chat is about
--   dials  the settings beside it that a chat keeps a copy of
local THIS_CHAT = _("A tap on the button changes this chat alone.")
local CHAT_DEFAULTS = {
    web = {
        chip = "web_search", tile = "web_search", tap = THIS_CHAT,
        on = function(ds, f, provider) return BookSettings.resolveWebSearch(ds, f, provider) end,
        dials = function(ds, f)
            return { web_search_effort = BookSettings.resolveWebEffort(ds, f) }
        end,
    },
    text = {
        chip = "book_tools", tile = "book_tools", tap = THIS_CHAT,
        on = function(ds, f) return (BookSettings.resolveBookTools(ds, f)) end,
        dials = function(ds, f)
            return {
                -- (a chat with no On or Off of its own follows the setting, and reads it
                -- on its copy)
                enable_book_tools = f.enable_book_tools,
                tools_posture = f.tools_posture,
                tool_lookup_effort = BookSettings.resolveToolEffort(ds, f),
                tool_whole_text = BookSettings.resolveToolWholeText(ds, f),
            }
        end,
    },
    quick = {
        chip = "quick", tile = "quick_answer", tap = THIS_CHAT,
        on = function(ds, f) return BookSettings.resolveQuickAnswerDefault(ds, f) end,
        dials = function(_ds, f)
            local preset = {}
            for k, v in pairs(f) do
                if type(k) == "string" and k:find("^quick_preset_") then preset[k] = v end
            end
            return preset
        end,
    },
    spoiler = {
        chip = "spoiler", tile = "spoiler", tap = THIS_CHAT,
        on = function(ds, f) return BookSettings.resolveSpoilerFree(ds, f) end,
    },
    scope = {
        chip = "scope", tile = scopeTile, tap = _("A tap on the button picks it for this chat."),
        on = function(ds, f) return BookSettings.resolveTextAlong(ds, f) end,
    },
    context = {
        chip = "scope", tile = contextTile, tap = _("A tap on the button picks it for this chat."),
        on = function(ds, f) return BookSettings.resolveHighlightContext(ds, f) end,
        dials = function(ds, f) return { text_along = BookSettings.resolveTextAlong(ds, f) } end,
    },
    -- (a tap opens the same setting: it has no value for one chat)
    domain = { chip = "domain", tile = "domain" },
}

--- The long press of a chat's own button, in the input window and in the Reply box:
--- the window of what the button stands for, with its default, and what comes of that
--- for the chat the reader is in (B964). A look changes nothing; neither does a default
--- picked for all books while this one has its own.
-- @param kind string "domain" | "web" | "text" | "quick" | "spoiler" | "scope" | "context"
-- @param opts table: plugin, ui, document_path, and:
--     provider: who answers this chat (web: Perplexity searches as shipped)
--     note: a line under the sentence in the place of what a tap does (QuickPreset.note,
--       for a button that Quick has changed)
--     fixed: true in the Reply box, whose buttons are not taken off the toolbar there
--     on_close(change): runs once the window, or what it led to, is left; change = nil
--       when nothing here concerns the chat, else { on = the default as it is now, or
--       nil when only the settings beside it changed (how much is looked up, the Quick
--       preset), keys = { [setting] = true }: which of those did,
--         onto = fn(features): writes them on the chat's copy }
function BookSettings.showChatDefault(kind, opts)
    local of, plugin = CHAT_DEFAULTS[kind], opts.plugin
    local function read()
        local f = plugin.settings:readSetting("features") or {}
        local ds = resolveDocSettings(opts.ui, opts.document_path)
        return of.on and of.on(ds, f, opts.provider), of.dials and of.dials(ds, f) or {}
    end
    local was_on, was = read()
    local picked, value = false, nil
    local function finish()
        local on, now = read()
        local changed = {}
        for k in pairs(was) do changed[k] = was[k] ~= now[k] or nil end
        for k in pairs(now) do changed[k] = was[k] ~= now[k] or nil end
        -- (a pick that names another value than the one that holds here was
        -- made for all books, and this one has its own)
        local follows = value == nil or type(value) == "table"
        local meant = on ~= was_on or (picked and (follows or value == on))
        local change
        if meant or next(changed) then
            change = {
                keys = changed,
                onto = function(features)
                    for k in pairs(changed) do features[k] = now[k] end
                end,
            }
            if meant then change.on = on end
        end
        if opts.on_close then opts.on_close(change) end
    end
    require("koassistant.ui.panel_tiles").window(plugin, type(of.tile) == "function" and of.tile() or of.tile, {
        line = opts.note or of.tap,
        values = {
            plugin = plugin, ui = opts.ui, document_path = opts.document_path,
            on_pick = function(val) picked, value = true, val end,
        },
        place = function(win)
            return require("koassistant.ui.action_hold").place(plugin, win,
                { surface = "toolbar", id = of.chip, fixed = opts.fixed, on_change = finish })
        end,
        on_close = finish, back = finish,
    })
end

-- P5 (granularity round 2, maintainer): the spoiler clamp's user-facing pieces,
-- shared by BOTH context pickers. Note = the title line while protection is on
-- (says exactly what the configured limit does; nil when the limit is "off").
local function spoilerContextNote(features)
    local lim = features.spoiler_context_limit or "paragraph"
    if lim == "off" then return nil end
    if lim == "selection" then
        return _("Spoiler protection is on: context is taken only from before the selection.")
    elseif lim == "sentence" then
        return _("Spoiler protection is on: context after the selection stops at the end of its sentence.")
    end
    return _("Spoiler protection is on: context after the selection stops at the end of its paragraph.")
end
-- Global feature write + live push, shared by the pickers' global dial rows
local function writeGlobalFeature(plugin, k, v)
    if plugin and plugin.settings then
        local f = plugin.settings:readSetting("features") or {}
        f[k] = v
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end
end

--- Short label for a spoiler-clamp VALUE — exported for the Ctx chip's tap
-- popup, where the clamp is a per-request dial (round 7; replaced the
-- round-6 title-note export there).
function BookSettings.spoilerLimitLabel(lim)
    lim = lim or "paragraph"
    if lim == "off" then return _("No limit") end
    if lim == "selection" then return _("Nothing after") end
    if lim == "sentence" then return _("To sentence end") end
    return _("To paragraph end")
end
local function spoilerContextLimitLabel(features)
    return BookSettings.spoilerLimitLabel(features.spoiler_context_limit)
end

-- The GLOBAL context dials both pickers carry as bottom rows: direction
-- (both sides / before only) and the spoiler clamp granularity (tap-cycles
-- selection → sentence → paragraph → off). The AMOUNT moved off its own row
-- in round 6 — it rides the picked mode row as an inline companion button
-- (spec.option_extra; the highlight picker only, maintainer: the dictionary
-- picker stays as it is). show_fn = the calling picker, so a tap re-shows it
-- with fresh labels on the same tab.
local function contextGlobalRows(ctx, show_fn)
    local function reopen()
        show_fn({
            plugin = ctx.plugin, ui = ctx.ui, document_path = ctx.document_path,
            on_close = ctx.on_close,
            target_override = ctx.is_book_target and "book" or "global",
        })
    end
    local before_only = ctx.features.highlight_context_direction == "before"
    return {
        {{
            text = T(_("Direction: %1 (global)"),
                before_only and _("Before only") or _("Both sides")),
            callback = function()
                writeGlobalFeature(ctx.plugin, "highlight_context_direction",
                    (not before_only) and "before" or nil)
                ctx.closeDialog()
                reopen()
            end,
        }},
        {{
            text = T(_("Under spoiler protection: %1 (global)"),
                spoilerContextLimitLabel(ctx.features)),
            callback = function()
                local cur = ctx.features.spoiler_context_limit or "paragraph"
                local next_v = ({ selection = "sentence", sentence = "paragraph",
                    paragraph = "off", off = "selection" })[cur] or "paragraph"
                writeGlobalFeature(ctx.plugin, "spoiler_context_limit", next_v)
                ctx.closeDialog()
                reopen()
            end,
        }},
    }
end

-- The inline amount companion for a context-mode picker row (round 6): the
-- number next to the picked mode, tap cycles. GLOBAL amounts — the only
-- amount keys that exist; the per-request override lives on the Ctx chip's
-- tap popup. paragraph 1→5, characters 100/250/500/1000.
local function contextAmountExtra(ctx, show_fn, value, selected)
    if not selected then return nil end
    local key, next_map, cur
    if value == "paragraph" then
        key = "highlight_context_paragraphs"
        cur = tonumber(ctx.features[key]) or 1
    elseif value == "characters" then
        key = "highlight_context_chars"
        cur = tonumber(ctx.features[key]) or 100
        next_map = { [100] = 250, [250] = 500, [500] = 1000, [1000] = 100 }
    else
        return nil
    end
    return {
        text = tostring(cur),
        callback = function()
            local next_v
            if next_map then next_v = next_map[cur] or 100
            else next_v = cur >= 5 and 1 or cur + 1 end
            writeGlobalFeature(ctx.plugin, key, next_v)
            ctx.closeDialog()
            show_fn({
                plugin = ctx.plugin, ui = ctx.ui, document_path = ctx.document_path,
                on_close = ctx.on_close,
                target_override = ctx.is_book_target and "book" or "global",
            })
        end,
    }
end

--- How much of the text around a passage goes along, as a two-layer setting: the default,
--- which the toolbar's Ctx button changes for one chat. Book: Follow global / modes
--- (KEY_HIGHLIGHT_CONTEXT). Global: features.highlight_context_mode. The amounts stand two
--- to a row, and under them what else goes with every request, which beside a passage is
--- picked behind that button too.
function BookSettings.highlightContextSpec()
    local options = {}
    for _idx, m in ipairs({ "none", "sentence", "paragraph", "characters" }) do
        options[#options + 1] = { value = m, label = BookSettings.contextModeLabel(m) }
    end
    return {
        title = _("Context Around Highlights"),
        -- P5: the spoiler clamp is invisible mechanics — say what it does where
        -- the mode is picked (label, never gray: the stored pick stays editable) and
        -- is one it cuts: a sentence ends before the clamp does, unless that leaves out
        -- all that comes after the selection.
        note = function(ctx)
            local mode = BookSettings.resolveHighlightContext(ctx.doc_settings, ctx.features)
            if mode == "none" or mode == "sentence" and ctx.features.spoiler_context_limit ~= "selection" then return nil end
            return BookSettings.resolveSpoilerFree(ctx.doc_settings, ctx.features)
                and spoilerContextNote(ctx.features) or nil
        end,
        key = BookSettings.KEY_HIGHLIGHT_CONTEXT,
        field = "highlight_context_mode",
        global = function(f) return f.highlight_context_mode or require("koassistant.core.constants").DEFAULT_HIGHLIGHT_CONTEXT_MODE end,
        value_label = BookSettings.contextModeLabel,
        options = options,
        columns = 2,
        bottom_rows = function(ctx)
            return { specRow(ctx, _("Send with Every Request"), BookSettings.textAlongSpec()) }
        end,
    }
end

--- The same as a picker of its own, with how many paragraphs or characters, the direction
--- and what spoiler protection leaves (a row of Book Settings).
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showHighlightContext(opts)
    local spec = BookSettings.highlightContextSpec()
    spec.columns = nil
    spec.option_extra = function(ctx, value, selected)
        return contextAmountExtra(ctx, BookSettings.showHighlightContext, value, selected)
    end
    local along = spec.bottom_rows
    spec.bottom_rows = function(ctx)
        local rows = contextGlobalRows(ctx, BookSettings.showHighlightContext)
        for _idx, row in ipairs(along(ctx)) do rows[#rows + 1] = row end
        return rows
    end
    BookSettings.showLayeredPicker(spec, opts)
end

--- Scope-aware dictionary-context mode picker (For this book / Global) — the
-- Chat behavior row's target (consolidation P2, 2026-08-16; was a book-only
-- local picker with no global reach). Sets the PERSISTENT defaults for the
-- dictionary {context_section} channel; the dictionary popup's Ctx button
-- stays the per-lookup toggle. Book: Follow global / modes
-- (KEY_DICTIONARY_CONTEXT). Global: features.dictionary_context_mode
-- (default "sentence" — the resolver owns it, see resolveDictionaryContext).
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showDictionaryContext(opts)
    local options = {}
    for _idx, m in ipairs({ "none", "sentence", "paragraph", "characters" }) do
        table.insert(options, { value = m, label = BookSettings.contextModeLabel(m) })
    end
    BookSettings.showLayeredPicker({
        -- P5: the spoiler clamp covers the dictionary channel too — same note
        -- and the same two global dials.
        title = function(ctx)
            local title = _("Context Around Dictionary Lookups")
            local note = BookSettings.resolveSpoilerFree(ctx.doc_settings, ctx.features)
                and spoilerContextNote(ctx.features) or nil
            if note then title = title .. "\n" .. note end
            return title
        end,
        -- No option_extra: the dictionary picker keeps its shape (round 6,
        -- maintainer: "this we dont want to mess with")
        bottom_rows = function(ctx)
            return contextGlobalRows(ctx, BookSettings.showDictionaryContext)
        end,
        key = BookSettings.KEY_DICTIONARY_CONTEXT,
        field = "dictionary_context_mode",
        global = function(f) return f.dictionary_context_mode or "sentence" end,
        value_label = BookSettings.contextModeLabel,
        options = options,
    }, opts)
end

--- Short labels for the X-Ray marking values — shared by the Marking & lookup
-- popup rows and the pickers below (P3's X-Ray sub-screen reuses both).
function BookSettings.xrayMarkingDensityLabel(v)
    if v == "all" then return _("All occurrences")
    elseif v == "first" then return _("Once per page")
    elseif v == "10" then return _("After 10 unseen pages")
    elseif v == "25" then return _("After 25 unseen pages")
    elseif v == "once" then return _("First appearance only") end
    return tostring(v)
end

function BookSettings.xrayMarkingFamiliesLabel(v)
    if v == "people" then return _("People only")
    elseif v == "people_places" then return _("People & places")
    elseif v == "all" then return _("All entities") end
    return tostring(v)
end

function BookSettings.xrayCardModeLabel(v)
    if v == "popup" then return _("Floating popup")
    elseif v == "full" then return _("Full entry") end
    return _("Footnote panel")
end

function BookSettings.xrayCardLengthLabel(v)
    if v == "full" then return _("Full entry") end
    return _("First sentence")
end

--- When a line stands on the card that the reader can have always, with the
--- full entry alone, or never (its connections, its other names).
function BookSettings.xrayCardLineLabel(v)
    if v == "always" then return _("Always")
    elseif v == "full" then return _("With the full entry") end
    return _("Never")
end

function BookSettings.xrayAheadCardLabel(v)
    if v == "entry" then return _("First sentence") end
    return _("Name only, tap to show")
end

-- Category groups for the X-Ray category picker (presets v0.21). Ids and
-- per-type key mapping live in koassistant/prompts/actions.lua (XRAY_CATEGORY_ORDER);
-- the user-facing labels live here with the picker.
local XRAY_CATEGORY_LABELS = {
    people = _("People & characters"),
    places = _("Places"),
    ideas = _("Themes & ideas"),
    terms = _("Terms & vocabulary"),
    events = _("Timeline & development"),
}

--- Effective category selection for NEW X-Rays: book pick > global default >
--- Reference (Actions.XRAY_DEFAULT_CATEGORIES, since 2026-09-07; was Full).
--- Sidecar value "full" is the explicit-full sentinel (this book stays Full
--- even under a narrowed global — the domain `_none` precedent); any other
--- sidecar value is a csv of group ids; nil follows the global
--- (`features.xray_default_categories`: csv, or the "full" sentinel for an
--- explicit All; nil = the shipped default).
--- @param doc_settings table|nil the book's DocSettings (nil = no book layer)
--- @param features table|nil global features table
--- @return string|nil normalized csv (nil = full), string|nil deciding layer ("book"/"global"; nil = shipped default)
function BookSettings.resolveXrayCategories(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local Actions = require("koassistant.prompts.actions")
    local raw = doc_settings and doc_settings:readSetting(BookSettings.KEY_XRAY_CATEGORIES)
    if raw == "full" then return nil, "book" end
    local sel = Actions.normalizeXrayCategories(raw)
    if sel then return sel, "book" end
    local graw = features and features.xray_default_categories
    if Actions.isFullXrayCategories(graw) then return nil, "global" end
    local gsel = Actions.normalizeXrayCategories(graw)
    if gsel then return gsel, "global" end
    return Actions.XRAY_DEFAULT_CATEGORIES, nil
end

--- Label for a checkpoint spacing value ("every 5%"; 2.5 keeps its half).
function BookSettings.xraySpacingLabel(v)
    local pct = (tonumber(v) or 0) * 100
    return T(_("every %1%"), pct % 1 == 0 and tostring(math.floor(pct)) or string.format("%.1f", pct))
end

--- The status block of NEW X-Rays (B271): book pick > global default > on.
--- Returned in the prompt assembly's form: "off", or nil for on (nil = the
--- shipped wording), like the depth resolver's nil for Standard.
--- @param doc_settings table|nil
--- @param features table|nil
--- @return string|nil status ("off"; nil = on), string|nil layer ("book"/"global")
function BookSettings.resolveXrayStatus(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local raw = doc_settings and doc_settings:readSetting(BookSettings.KEY_XRAY_STATUS)
    if raw == "off" then return "off", "book" end
    if raw == "on" then return nil, "book" end
    local g = features and features.xray_default_status
    if g == "off" then return "off", "global" end
    if g == "on" then return nil, "global" end
    return nil, nil
end

--- Label for what a new X-Ray tracks: the categories, and the status section
--- when it is off ("People, no Current State"). The reader's name for that
--- section is Current State, the browser's own row (B757: "status block" was
--- no word a reader knows, and the picker called it by a third name).
--- @param short boolean|nil the short form of the categories (a button's)
--- @param categories string|nil stored or resolved category value
--- @param status string|nil "off" | anything else = on
function BookSettings.xrayTrackLabel(categories, status, short)
    local label = BookSettings.xrayCategoriesLabel(categories, short)
    if status == "off" then
        return T(_("%1, no Current State"), label)
    end
    return label
end

--- Depth rung for NEW X-Rays: book pick > global default > standard.
--- Values are the prompt assembly's ids; "standard" is returned as nil for the
--- prompt (nil = the shipped wording) but the LAYER still says who decided.
--- @param doc_settings table|nil
--- @param features table|nil
--- @return string|nil depth ("light"/"deep"; nil = standard), string|nil layer ("book"/"global")
function BookSettings.resolveXrayDepth(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local Actions = require("koassistant.prompts.actions")
    local raw = doc_settings and doc_settings:readSetting(BookSettings.KEY_XRAY_DEPTH)
    if raw == "standard" then return nil, "book" end
    local d = Actions.normalizeXrayDepth(raw)
    if d then return d, "book" end
    local g = Actions.normalizeXrayDepth(features and features.xray_default_depth)
    if g then return g, "global" end
    return nil, nil
end

--- Label for a depth value (nil/"standard" = Standard).
function BookSettings.xrayDepthLabel(v)
    if v == "light" then return _("Light")
    elseif v == "deep" then return _("Deep") end
    return _("Standard")
end

--- Depth picker for new X-Rays: the canonical two-layer spec (For this book /
--- Global). Book: Follow global (X) / Light / Standard / Deep (KEY_XRAY_DEPTH);
--- Global: features.xray_default_depth. Option descriptions stay one line so
--- the popup never scrolls (the categories picker's lesson).
--- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showXrayDepthPicker(opts)
    BookSettings.showLayeredPicker({
        title = _("Depth of new X-Rays") .. "\n"
            .. _("How much each entry carries. Applies to new builds and rebuilds; checkpoints and updates keep the depth the X-Ray was started with."),
        key = BookSettings.KEY_XRAY_DEPTH,
        field = "xray_default_depth",
        global = function(f)
            return require("koassistant.prompts.actions").normalizeXrayDepth(f.xray_default_depth) or "standard"
        end,
        read_book = function(ds)
            local raw = ds:readSetting(BookSettings.KEY_XRAY_DEPTH)
            if raw == "standard" then return "standard" end
            return require("koassistant.prompts.actions").normalizeXrayDepth(raw)
        end,
        options = {
            { value = "light", label = _("Light (one line per entry, recurring figures and turning points only)") },
            { value = "standard", label = _("Standard (a few sentences per entry, everything the reader meets)") },
            { value = "deep", label = _("Deep (longer entries, every figure and development, richer connections)") },
        },
        value_label = BookSettings.xrayDepthLabel,
    }, opts)
end

-- ============== X-Ray presets (B383) ==============
-- A preset is a MACRO over the dials: picking one writes what is tracked, the
-- status block and the depth, and nothing else is stored. There is no preset
-- id on disk and no resolver of its own: a row names the preset whose values
-- the dials hold, and reads "Custom" once any of them differs. Checkpoint
-- spacing is left alone (it has no global or group layer to set).
-- categories: canonical csv, or "full" for all five groups.
BookSettings.XRAY_PRESETS = {
    { id = "whoswho", categories = "people", status = "off", depth = "light",
      label = _("Who's who"),
      desc = _("the cast alone, one line each, no Current State: the shortest and cheapest") },
    { id = "characters", categories = "people", status = "off", depth = "standard",
      label = _("Characters only"),
      desc = _("the cast alone, a few sentences each, no Current State") },
    { id = "story", categories = "people,events", status = "on", depth = "standard",
      label = _("Characters and story"),
      desc = _("the cast and the story arc") },
    { id = "reference", categories = "people,places,ideas,terms", status = "on", depth = "standard",
      label = _("Reference"),
      desc = _("people, places, ideas and terms, no story arc: the default") },
    { id = "everything", categories = "full", status = "on", depth = "standard",
      label = _("Everything"),
      desc = _("all five categories, the story arc included: the largest") },
    { id = "light", categories = "people,places", status = "off", depth = "light",
      label = _("Light companion"),
      desc = _("who and where, one line each, no Current State") },
    { id = "deep", categories = "full", status = "on", depth = "deep",
      label = _("Deep study"),
      desc = _("everything, longer entries, richer connections") },
}

--- The preset whose values these dials hold, or nil (= Custom). Pure.
--- @param categories string|nil resolved selection (nil = all five)
--- @param status string|nil "off" | nil (= on)
--- @param depth string|nil "light" | "deep" | nil (= standard)
--- @return table|nil preset
function BookSettings.xrayPresetFor(categories, status, depth)
    local Actions = require("koassistant.prompts.actions")
    local sel = Actions.normalizeXrayCategories(categories)
    local st = Actions.normalizeXrayStatus(status) and "off" or "on"
    local dp = Actions.normalizeXrayDepth(depth) or "standard"
    for _idx, p in ipairs(BookSettings.XRAY_PRESETS) do
        local p_sel = p.categories ~= "full" and p.categories or nil
        if p_sel == sel and p.status == st and p.depth == dp then return p end
    end
    return nil
end

--- What the X-Ray creation form says when a fast model gets a big ask (B747).
--- Pure. Measured on a provider's cheapest model (xray_knowledge_picture.md
--- 13.15): a checkpoint chain mixes up people who share a name at every size
--- of X-Ray, one request keeps them apart, and a smaller X-Ray is cheaper,
--- not more accurate. So the sentence is about the model and the way of
--- building, never about the preset.
--- @param tier string the model's tier (ModelLists.getTierForModel)
--- @param delivery string|nil the form's pick: "follow" | "checkpoints" | other
--- @param depth string|nil "light" | "deep" | nil (= standard)
--- @param model string the model, as the form names it
--- @return string|nil sentence, string|nil case "checkpoints" | "deep"
function BookSettings.xraySmallModelNote(tier, delivery, depth, model)
    if tier ~= "fast" and tier ~= "ultrafast" then return nil end
    if delivery == "follow" or delivery == "checkpoints" then
        return T(_("%1 is a fast model. Built in checkpoints, such a model tends to mix up people who share a name. A single request keeps them apart better, and a stronger model is the safer pick for checkpoints."), model),
            "checkpoints"
    end
    if depth == "deep" then
        return T(_("%1 is a fast model, and Deep depth asks a lot of it: a stronger model writes fuller and more exact entries."), model),
            "deep"
    end
    return nil
end

--- That note as the form's warning, or nil: one grey line under the hint, the
--- sentence a tap away (the form's text budget, xrayFormHint; a warning is
--- no choice, so it is no button among the dials: the maintainer,
--- 2026-11-20). The model is the one the X-Ray action runs on (its own pin or
--- tier, else the main model: the run options' own resolver), the depth the
--- one the build will use (a continued X-Ray's own stamp, else the standing
--- pick).
--- @param plugin table the plugin instance
--- @param action table|nil the X-Ray action
--- @param delivery string|nil the form's pick
--- @param lineage_entry table|nil the saved X-Ray a plain update continues
--- @return table|nil { line = string, text = string, case = string }
function BookSettings.xraySmallModelWarning(plugin, action, delivery, lineage_entry)
    if not (plugin and plugin.getCurrentProvider and plugin.getCurrentModel and plugin.settings) then return nil end
    local base = require("koassistant.request.run_options").stateFor(plugin, action or {}, {}).base
    if not (base and base.provider and base.model) then return nil end
    local depth
    if lineage_entry then
        depth = require("koassistant.prompts.actions").normalizeXrayDepth(lineage_entry.xray_depth)
    else
        depth = BookSettings.resolveXrayDepth(plugin._openBookDS and plugin:_openBookDS() or nil,
            plugin.settings:readSetting("features") or {})
    end
    local tier = require("koassistant.request.model_lists").getTierForModel(base.provider, base.model)
    local note, case = BookSettings.xraySmallModelNote(tier, delivery, depth, base.model)
    if not note then return nil end
    return { text = note, case = case,
        line = case == "deep" and _("⚠ Fast model and Deep depth. Tap for more.")
            or _("⚠ Fast model and checkpoints. Tap for more.") }
end

local function xrayPresetById(id)
    for _idx, p in ipairs(BookSettings.XRAY_PRESETS) do
        if p.id == id then return p end
    end
    return nil
end

-- The dials one pick of a preset sets, and those one pick of "What to track" does
local PRESET_KEYS = { BookSettings.KEY_XRAY_CATEGORIES, BookSettings.KEY_XRAY_STATUS, BookSettings.KEY_XRAY_DEPTH }
BookSettings.XRAY_PRESET_KEYS = PRESET_KEYS
local TRACK_KEYS = { BookSettings.KEY_XRAY_CATEGORIES, BookSettings.KEY_XRAY_STATUS }

-- A book's settings as its folders alone would have them (for the words of a
-- "Follow folder" row that stands for several keys)
local function foldersOnly(doc_settings)
    return {
        readSetting = function(_self, key, default)
            local v = BookSettings.folderValue(doc_settings, key)
            if v == nil then return default end
            return v
        end,
        lookup = function(_self, key)
            local v, folder = BookSettings.folderValue(doc_settings, key)
            if v ~= nil then return v, "folder", folder end
        end,
    }
end

--- The preset a book's (or a group's, a folder's, or the global) dials amount to.
--- @return table|nil preset (nil = Custom), boolean own True when the book
---   sets at least one of the three dials itself, or follows a group or its folder
---   for it
function BookSettings.resolveXrayPreset(doc_settings, features)
    local preset = BookSettings.xrayPresetFor(
        (BookSettings.resolveXrayCategories(doc_settings, features)),
        (BookSettings.resolveXrayStatus(doc_settings, features)),
        (BookSettings.resolveXrayDepth(doc_settings, features)))
    return preset, BookSettings.layerOf(doc_settings, PRESET_KEYS) ~= nil
end

--- Row label for a preset state: its name, or "Custom".
function BookSettings.xrayPresetLabel(preset)
    return preset and preset.label or _("Custom")
end

--- Preset picker for new X-Rays (B383): the canonical two-layer spec (For
--- this book / Global; a group edits its own values through the facade). A
--- pick writes the three dials of the edited layer.
--- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showXrayPresetPicker(opts)
    local options = {}
    for _idx, p in ipairs(BookSettings.XRAY_PRESETS) do
        options[#options + 1] = { value = p.id, label = T(_("%1 (%2)"), p.label, p.desc) }
    end
    BookSettings.showLayeredPicker({
        title = function(ctx)
            local now = BookSettings.resolveXrayPreset(ctx.is_book_target and ctx.doc_settings or nil,
                ctx.features)
            return _("Preset for new X-Rays") .. "\n"
                .. _("One tap sets the categories, Current State and the depth. Each can still be changed on its own afterwards; the preset then reads Custom. Applies to new builds and rebuilds.")
                .. (now and "" or ("\n" .. _("Now: Custom (the dials match no preset).")))
        end,
        key = BookSettings.KEY_XRAY_CATEGORIES,
        keys = PRESET_KEYS,
        folder_gives = function(ds, f)
            return BookSettings.xrayPresetLabel((BookSettings.resolveXrayPreset(foldersOnly(ds), f)))
        end,
        options = options,
        global = function(f)
            local p = BookSettings.resolveXrayPreset(nil, f)
            return p and p.id or "custom"
        end,
        read_book = function(ds)
            local p, own = BookSettings.resolveXrayPreset(ds,
                opts.plugin and opts.plugin.settings and opts.plugin.settings:readSetting("features") or {})
            if not own then return nil end
            return p and p.id or "custom"
        end,
        set_global = function(f, id)
            local p = xrayPresetById(id)
            if not p then return end
            f.xray_default_categories = p.categories
            f.xray_default_status = p.status
            f.xray_default_depth = p.depth
        end,
        set_book = function(ds, val)
            if val == nil or BookStore.isMarker(val) then
                writeFollow(ds, PRESET_KEYS, val)
                return
            end
            local p = xrayPresetById(val)
            if not p then return end
            local values = {
                [BookSettings.KEY_XRAY_CATEGORIES] = p.categories,
                [BookSettings.KEY_XRAY_STATUS] = p.status,
                [BookSettings.KEY_XRAY_DEPTH] = p.depth,
            }
            if type(ds.saveSettings) == "function" then
                -- The group facade: one confirm for the three keys
                ds:saveSettings(values, T(_("the X-Ray preset \"%1\""), p.label))
            else
                for _idx, key in ipairs(PRESET_KEYS) do ds:saveSetting(key, values[key]) end
            end
        end,
        value_label = function(v)
            local p = xrayPresetById(v)
            if p then return p.label end
            if v == "custom" or v == nil then return _("Custom") end
            -- A group's follow row hands in its categories value
            return BookSettings.xrayCategoriesLabel(v ~= "full" and v or nil)
        end,
    }, opts)
end

--- Where carried entries are listed (#116, B393): book pick > global > in
--- their categories. The carried list is there either way. "categories" =
--- inside the X-Ray's own categories as well (after this book's entries),
--- the default since 2026-10-03: they sit under their own header, so nothing
--- is mixed, and a series reader gets what #116 asked for without finding a
--- setting first. "list" = the carried list only. A follow-group marker is
--- dereferenced by the store, so a group value arrives as "book".
--- @param doc_settings table|nil
--- @param features table|nil
--- @return string value ("categories"|"list"), string|nil layer ("book"/"global")
function BookSettings.resolveXrayCarried(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local raw = doc_settings and doc_settings:readSetting(BookSettings.KEY_XRAY_CARRIED)
    if raw == "categories" or raw == "list" then return raw, "book" end
    local g = features and features.xray_carried_entries
    if g == "categories" or g == "list" then return g, "global" end
    return "categories", nil
end

--- Label for a carried-entries value (nil = the default, in their categories
--- too). Both names say that the carried list itself always stays.
function BookSettings.xrayCarriedLabel(v)
    if v == "list" then return _("Separate list only") end
    return _("In their categories too")
end

--- Carried-entries picker: the canonical two-layer spec (For this book /
--- Global; a group edits its own value through the facade).
--- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showXrayCarriedPicker(opts)
    BookSettings.showLayeredPicker({
        title = _("Carried entries") .. "\n"
            .. _("Entries carried from a group's other books (in a series: the earlier books) that have not appeared in this book yet. They always have their own list. They can also be listed inside the X-Ray's own categories, after this book's entries (the default). This changes the lists only: nothing is sent and no X-Ray is rebuilt."),
        key = BookSettings.KEY_XRAY_CARRIED,
        field = "xray_carried_entries",
        global = function(f)
            return f.xray_carried_entries == "list" and "list" or "categories"
        end,
        read_book = function(ds)
            local raw = ds:readSetting(BookSettings.KEY_XRAY_CARRIED)
            if raw == "categories" or raw == "list" then return raw end
            return nil
        end,
        options = {
            { value = "categories", label = _("In their categories too (after this book's entries)") },
            { value = "list", label = _("Separate list only") },
        },
        value_label = BookSettings.xrayCarriedLabel,
    }, opts)
end

--- The shape of a new X-Ray (B337c): what the text's Type gives. nil = the AI
--- tells fiction from nonfiction itself; the one for papers comes only where
--- somebody set it, never from a sign in the file (the maintainer, 2026-12-25).
--- A type set for new X-Rays before texts had a Type goes on deciding where no
--- Type was picked as near to the text.
--- @param doc_settings table|nil
--- @param features table|nil
--- @return string|nil type ("fiction"/"nonfiction"/"academic"; nil = the AI decides)
--- @return string|nil layer ("book"/"global"; nil = nobody set anything)
--- @return boolean older The older setting decides
function BookSettings.resolveXrayType(doc_settings, features)
    doc_settings = BookStore.wrap(doc_settings)
    local normalize = require("koassistant.prompts.actions").normalizeXrayType
    local function layerWord(layer) return layer and (layer == "global" and "global" or "book") end
    local picked = BookSettings.pickedType(doc_settings, features)
    local older, layer, source = valueAt(doc_settings, BookSettings.KEY_XRAY_TYPE)
    if older ~= "auto" then older = normalize(older) end
    if older == nil then
        older = normalize(features and features.xray_default_type)
        layer, source = older and "global" or nil, nil
    end
    local _value, t_layer, t_source = typeAt(doc_settings, features)
    if older and nearness(layer, source) > nearness(t_layer, t_source) then
        -- ("auto" there left the choice to the AI, and to Research Mode)
        if older == "auto" then older = picked.older and WorkType.xrayShape(picked.value) or nil end
        return older, layerWord(layer), true
    end
    return WorkType.xrayShape(picked.value), layerWord(picked.layer), false
end

--- Label for a type value (nil/"auto" = Automatic, the word the Type has for it).
function BookSettings.xrayTypeLabel(v)
    if v == "fiction" then return _("Fiction")
    elseif v == "nonfiction" then return _("Nonfiction")
    elseif v == "academic" then return _("Academic") end
    return WorkType.label(WorkType.AUTO)
end

--- The type a book's X-Ray was built as: its own JSON names it. nil without an
--- X-Ray, and for an imported story guide, which nothing rebuilds.
--- @param file string the book
--- @return string|nil "fiction" | "nonfiction" | "academic"
function BookSettings.builtXrayType(file)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local parsed = ActionCache.parsedXrayFor(file)
    if not parsed or ActionCache.isStoryGuide(parsed.entry) then return nil end
    return require("koassistant.prompts.actions").normalizeXrayType(parsed.data.type)
end

--- After a type pick (B337c): when the open book's X-Ray has another type,
--- offer the rebuild (a type applies from a new build on; updates keep the
--- X-Ray's own). Shown on the next tick, above the screen the picker
--- returns to. Only a pick made for the open book asks: one for another book,
--- for a group, for a folder or for all texts says nothing about this X-Ray (B442).
--- @param plugin table the plugin instance (its ui is the reader)
--- @param opts table|nil the picker's own (document_path, scope)
local function offerXrayTypeRebuild(plugin, opts)
    local ui = plugin and plugin.ui
    local file = ui and ui.document and ui.document.file
    if not file then return end
    local for_book = opts and opts.document_path
    if opts and opts.scope or for_book
            and not require("koassistant.storage.doc_settings").samePath(file, for_book) then return end
    local features = plugin.settings and plugin.settings:readSetting("features") or {}
    local want = BookSettings.resolveXrayType(ui.doc_settings, features)
    if not want then return end
    local have = BookSettings.builtXrayType(file)
    if not have or have == want then return end
    UIManager:nextTick(function()
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = T(_("This book's X-Ray was built as %1. Rebuild it as %2? The current X-Ray stays until the new one is ready."),
                BookSettings.xrayTypeLabel(have), BookSettings.xrayTypeLabel(want)),
            ok_text = _("Rebuild…"),
            cancel_text = _("Not now"),
            ok_callback = function()
                local action = plugin.action_service and plugin.action_service:getAction("book", "xray")
                if action and plugin._showXrayCreationChooser then
                    plugin:_showXrayCreationChooser(action, "xray", nil, nil, true)
                end
            end,
        })
    end)
end

-- What a text is, under its key and the two older ones that say it in part
local TYPE_KEYS = { BookSettings.KEY_TYPE, BookSettings.KEY_RESEARCH, BookSettings.KEY_XRAY_TYPE }
BookSettings.TYPE_KEYS = TYPE_KEYS

--- The Type the folder of a book gives, whatever the book holds itself.
--- @return string|nil value, string|nil folder
function BookSettings.folderType(doc_settings)
    local at = BookSettings.pickedType(foldersOnly(doc_settings))
    return at.value, at.source
end

-- A pick of the Type for a book, a group or a folder: it ends what the two older
-- settings say there. val as showLayeredPicker's set_book has it.
local function writeType(doc_settings, val)
    local key, older = BookSettings.KEY_TYPE, BookSettings.TAKES_PLACE_OF[BookSettings.KEY_TYPE]
    if val == nil or BookStore.isMarker(val) then
        -- ("Follow global" passes by a Type the folder gets later too)
        local passes_folder = BookStore.isGlobalMarker(val) and BookSettings.folderValue(doc_settings, TYPE_KEYS) ~= nil
        writeFollow(doc_settings, TYPE_KEYS, val)
        if passes_folder and BookSettings.held(doc_settings, key) == nil then doc_settings:saveSetting(key, val) end
    elseif type(doc_settings.saveSettings) == "function" then
        -- (a group: one question, and its books come along; a folder)
        doc_settings:saveSettings({ [key] = val }, T(_("Type: %1"), WorkType.label(val)), older)
    else
        -- A book that followed its group for one of the older two followed it for
        -- this: the notice that it no longer does names the Type
        for _idx, k in ipairs(older) do
            local group_id = BookSettings.followingGroup(doc_settings, k)
            if group_id and BookSettings.held(doc_settings, key) == nil then
                BookStore.suppress_marker_hook = true
                doc_settings:saveSetting(key, BookStore.marker(group_id))
                BookStore.suppress_marker_hook = false
            end
        end
        doc_settings:saveSetting(key, val)
        BookStore.suppress_marker_hook = true
        for _idx, k in ipairs(older) do doc_settings:delSetting(k) end
        BookStore.suppress_marker_hook = false
    end
end

--- The Type of a text for a row of a screen, with who decides: "Article",
--- "Automatic (Paper)" (a sign in its file), "Follow group X (Article)", "Follow
--- folder X (Article)", "Follow global (Article)".
function BookSettings.typeLabel(doc_settings, features)
    local t = BookSettings.resolveType(doc_settings, features)
    local label = WorkType.label(t.value)
    if t.found then label = T(_("Automatic (%1)"), WorkType.label(t.type)) end
    if t.layer == "global" and t.value ~= WorkType.AUTO then return T(_("Follow global (%1)"), label) end
    return layerLabel(t.layer, t.source, label) or label
end

--- A row of a list that names a text: with the icons on, the emoji of its Type goes
--- before the name. KOReader asks for the words when it draws the row, so of a list
--- of hundreds the files of the page on the screen are read, no others; what it
--- measures every row by, `text`, has a book's emoji.
--- @param row table the list item, the name alone in its `text`
--- @param file string the text
--- @param ctx table { ui, features, enable_emoji }
--- @return table row
function BookSettings.withTypeEmoji(row, file, ctx)
    if not ctx.enable_emoji then return row end
    local getEmojiText = require("koassistant.core.constants").getEmojiText
    local name = row.text
    row.text = getEmojiText(WorkType.emoji(), name, true)
    row.text_func = function()
        local ok, t = pcall(function()
            return BookSettings.resolveType(resolveDocSettings(ctx.ui, file), ctx.features)
        end)
        return getEmojiText(WorkType.emoji(ok and t.type or nil), name, true)
    end
    return row
end

--- The shape of new X-Rays for the row in an X-Ray's settings: the one set there
--- before texts had a Type, or what the Type gives ("Nonfiction (Type: Article)").
function BookSettings.xrayTypeRowLabel(doc_settings, features)
    local shape, layer, older = BookSettings.resolveXrayType(doc_settings, features)
    local label = BookSettings.xrayTypeLabel(shape)
    if older then
        if layer == "global" then return T(_("Follow global (%1)"), label) end
        return BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_XRAY_TYPE, label) or label
    end
    if not shape then return label end
    return T(_("%1 (Type: %2)"), label, WorkType.label(BookSettings.pickedType(doc_settings, features).value))
end

--- The Type for the button of a form that builds an X-Ray: an older setting for
--- new X-Rays where that decides, else what was picked for the text.
function BookSettings.xrayFormTypeLabel(doc_settings, features)
    local shape, _layer, older = BookSettings.resolveXrayType(doc_settings, features)
    if older then return BookSettings.xrayTypeLabel(shape) end
    return WorkType.label(BookSettings.pickedType(doc_settings, features).value)
end

-- A word of the reader's own as the Type: typed once, it stays in the list.
-- ctx = showLayeredPicker's
local function askOwnType(ctx)
    local plugin = ctx.plugin
    local box
    box = require("ui/widget/inputdialog"):new{
        title = _("Type: your own word"),
        input_hint = _("Sermon, lecture notes, comic…"),
        description = _("What this text is, in a word or two: the AI is told that word. It stays in the list for other texts; a long press on it there takes it out."),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function()
                UIManager:close(box)
                ctx.reopen()
            end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local value = WorkType.fromWord(box:getInputText())
                if not value then return end
                UIManager:close(box)
                if WorkType.isOwn(value) then
                    local f = plugin.settings:readSetting("features") or {}
                    f.own_work_types = WorkType.withOwn(f, value)
                    plugin.settings:saveSetting("features", f)
                    plugin.settings:flush()
                end
                ctx.pick(value)
            end },
        }},
    }
    UIManager:show(box)
    box:onShowKeyboard()
end

--- What a text is (B973): Automatic, a listed Type, or a word of the reader's own,
--- for the text itself, its group, its folder or all of them. The two-layer spec;
--- under the title stands what the value in effect does.
--- @param opts table: { plugin, ui, document_path, doc_settings, scope, on_close,
---   target_override, no_rebuild_offer }
function BookSettings.showTypePicker(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    local ds = opts.doc_settings or resolveDocSettings(opts.ui, opts.document_path)
    local AUTO = WorkType.AUTO
    local by_sign = ds and signOf(BookStore.wrap(ds))

    -- The options of one tab. A word in use there that is not in the reader's list
    -- (typed on another device, or taken out since) stands in it all the same.
    local function options(in_use, sign)
        local out = { { value = AUTO, label = sign and T(_("Automatic (%1)"), WorkType.label(sign)) or WorkType.label(AUTO), full = true } }
        for _idx, t in ipairs(WorkType.LIST) do out[#out + 1] = { value = t.id, label = WorkType.label(t.id) } end
        local own = WorkType.ownValues(features)
        local listed = false
        for _idx, value in ipairs(own) do listed = listed or value == in_use end
        if WorkType.isOwn(in_use) and not listed then table.insert(own, 1, in_use) end
        for _idx, value in ipairs(own) do
            out[#out + 1] = { value = value, label = WorkType.label(value), hold = function(ctx)
                UIManager:show(require("ui/widget/confirmbox"):new{
                    text = T(_("Take \"%1\" out of the list? A text that has this Type keeps it."), WorkType.label(value)),
                    ok_text = _("Take out"),
                    ok_callback = function()
                        local f = plugin.settings:readSetting("features") or {}
                        f.own_work_types = WorkType.withOwn(f, value, true)
                        plugin.settings:saveSetting("features", f)
                        plugin.settings:flush()
                        ctx.closeDialog()
                        local again = {}
                        for k, v in pairs(opts) do again[k] = v end
                        again.target_override = ctx.is_book_target and "book" or "global"
                        BookSettings.showTypePicker(again)
                    end,
                })
            end }
        end
        return out
    end
    local held_here = ds and BookSettings.pickedType(ds).value

    BookSettings.showLayeredPicker({
        title = function(ctx)
            local here = ctx.is_book_target and ctx.doc_settings or nil
            local t = BookSettings.resolveType(here, ctx.features)
            local lines = { _("Type"), WorkType.about(t.value, t) }
            if t.older and t.value == AUTO and here and by_sign ~= t.type then
                lines[2] = _("By its file this is a paper or an academic book, but Research Mode was turned off before, so that does not count. Pick Automatic to have it count again.")
            end
            local shape, _layer, older = BookSettings.resolveXrayType(here, ctx.features)
            if older then
                lines[#lines + 1] = T(_("New X-Rays: %1, set before. What you pick here takes its place."),
                    BookSettings.xrayTypeLabel(shape))
            end
            return table.concat(lines, "\n")
        end,
        key = BookSettings.KEY_TYPE,
        keys = TYPE_KEYS,
        columns = 2,
        options = options(WorkType.clean(features.work_type)),
        book_options = options(held_here, by_sign),
        global = function(f) return BookSettings.pickedType(nil, f).value or AUTO end,
        set_global = function(f, val)
            f.work_type = val
            -- (a key taken out of the settings stays in the running configuration)
            if f.research_mode ~= nil then f.research_mode = false end
            if f.xray_default_type ~= nil then f.xray_default_type = "auto" end
        end,
        read_book = function(book) return BookSettings.pickedType(book).value end,
        set_book = writeType,
        layer_of = function(book)
            local at = BookSettings.pickedType(book)
            return at.layer, at.source
        end,
        group_value = function(group_id)
            local BookGroups = require("koassistant.books.book_groups")
            return BookSettings.pickedType({
                readSetting = function(_self, key) return BookGroups.getSetting(group_id, key) end,
            }).value
        end,
        folder_gives = function(book)
            local value, folder = BookSettings.folderType(book)
            return value and WorkType.label(value), folder
        end,
        value_label = WorkType.label,
        bottom_rows = function(ctx)
            return { {{ text = _("Your own word…"), callback = function()
                ctx.closeDialog()
                askOwnType(ctx)
            end }} }
        end,
        on_commit = function(p, for_this_text)
            -- What there is to spoil may have changed with it, and so which version of an X-Ray shows
            if p and p._scheduleXrayLadderPromotion then p:_scheduleXrayLadderPromotion() end
            if for_this_text and not opts.no_rebuild_offer then offerXrayTypeRebuild(p, opts) end
        end,
    }, opts)
end

-- The categories by one word each, for a label that lists a selection
local XRAY_CATEGORY_WORDS = {
    people = _("People"),
    places = _("Places"),
    ideas = _("Ideas"),
    terms = _("Terms"),
    events = _("Timeline"),
}

--- Label for a stored category selection (row/button text): the categories
--- that are ticked, by one word each ("People, Places, Ideas, Terms"), or
--- "All categories". Never a preset's name (B757): the form read "Preset:
--- Reference" above "Categories: Reference", two dials under one word, and
--- which of them a tap changes was a guess. Timeline is the heaviest block of
--- an X-Ray (bench: 25-32 events at Standard depth); cost lives on the depth
--- dial.
--- @param value string|nil raw stored value (normalized internally)
--- @param short boolean|nil a button's label: three categories or more are
---   counted ("4 of 5"), all five are "All"
--- @return string
function BookSettings.xrayCategoriesLabel(value, short)
    local Actions = require("koassistant.prompts.actions")
    local sel = Actions.normalizeXrayCategories(value)
    if not sel then return short and _("All") or _("All categories") end
    local names = {}
    for id in sel:gmatch("[^,]+") do names[#names + 1] = XRAY_CATEGORY_WORDS[id] or id end
    if short and #names > 2 then
        return T(_("%1 of %2"), #names, #Actions.XRAY_CATEGORY_ORDER)
    end
    return table.concat(names, ", ")
end

--- implicitly. Book mode (default) writes KEY_XRAY_CATEGORIES on the spot
--- (sticky, per-book): the "Follow global" row deletes the key, and explicit
--- Full writes the "full" sentinel so the book resists a narrowed global (the
--- domain `_none` precedent). Global mode (opts.target = "global", needs
--- opts.plugin for the write) edits features.xray_default_categories — the
--- default every book without its own pick follows. Callers get on_close to
--- refresh their surface. At least one group must stay checked (an X-Ray with
--- zero entity categories is rejected by the create gate). Self-rebuilding
--- dialog (marking-popup precedent); the checkboxes show the EFFECTIVE
--- working set.
--- @param opts table { ui, document_path, on_close, target, plugin }
function BookSettings.showXrayCategoriesPicker(opts)
    opts = opts or {}
    local Actions = require("koassistant.prompts.actions")
    local is_global = opts.target == "global"
    local features = opts.plugin and opts.plugin.settings
        and opts.plugin.settings:readSetting("features") or {}
    local doc_settings
    if not is_global then
        doc_settings = opts.doc_settings or resolveDocSettings(opts.ui, opts.document_path)
        if not doc_settings then
            if opts.on_close then opts.on_close() end
            return
        end
    end
    -- Working checkbox set seeds from the EFFECTIVE selection (book mode
    -- follows the global while unset) so a toggle starts from what a build
    -- would actually use.
    local sel
    if is_global then
        sel = BookSettings.resolveXrayCategories(nil, features)
    else
        sel = BookSettings.resolveXrayCategories(doc_settings, features)
    end
    local set = {}
    if sel then
        for id in sel:gmatch("[^,]+") do set[id] = true end
    else
        for _idx, id in ipairs(Actions.XRAY_CATEGORY_ORDER) do set[id] = true end
    end

    local dialog
    local function save()
        local ids = {}
        for _idx, id in ipairs(Actions.XRAY_CATEGORY_ORDER) do
            if set[id] then ids[#ids + 1] = id end
        end
        local value = Actions.normalizeXrayCategories(table.concat(ids, ","))
        if is_global then
            -- All five checked = the explicit-full sentinel (the shipped
            -- default is Reference, so a deleted key no longer means All)
            writeGlobalFeature(opts.plugin, "xray_default_categories", value or "full")
        elseif value then
            doc_settings:saveSetting(BookSettings.KEY_XRAY_CATEGORIES, value)
            doc_settings:flush()
        else
            -- All five checked in book mode = the explicit-full sentinel, not
            -- a key delete: checking every box is a deliberate pick and must
            -- survive a narrowed global. "Follow global" is the way back.
            doc_settings:saveSetting(BookSettings.KEY_XRAY_CATEGORIES, "full")
            doc_settings:flush()
        end
    end
    local function reshow()
        if dialog then UIManager:close(dialog); dialog = nil end
        BookSettings.showXrayCategoriesPicker(opts)
    end
    local function closeAll()
        if dialog then UIManager:close(dialog); dialog = nil end
        if opts.on_close then opts.on_close() end
    end
    local function countChecked()
        local n = 0
        for _id, on in pairs(set) do if on then n = n + 1 end end
        return n
    end
    local function dot(active) return active and "● " or "○ " end
    -- Category toggles are ✓ / ✗ (maintainer 2026-08-25): the rows above them
    -- (what the book follows) are a radio group (● / ○), and a shared hollow
    -- circle made the two unrelated row kinds read as one list.
    local function mark(active) return active and "✓ " or "✗ " end
    local buttons = {}
    -- The tabs every two-layer picker has (maintainer 2026-08-25), only when a
    -- book is in scope; the Settings entry has none and shows no row
    local book_in_scope = doc_settings ~= nil
        or (is_global and (opts.doc_settings or resolveDocSettings(opts.ui, opts.document_path)) ~= nil)
    if book_in_scope then
        buttons[#buttons + 1] = BookSettings.tabsRow(opts.scope, not is_global, function(target)
            if dialog then UIManager:close(dialog); dialog = nil end
            local reopen = {}
            for k, v in pairs(opts) do reopen[k] = v end
            reopen.target = target
            BookSettings.showXrayCategoriesPicker(reopen)
        end)
    end
    if not is_global then
        local from_folders = foldersOnly(doc_settings)
        for _idx, r in ipairs((BookSettings.followRows{
            ds = doc_settings,
            path = opts.document_path or (opts.ui and opts.ui.document and opts.ui.document.file),
            scope = opts.scope, key = TRACK_KEYS,
            global = BookSettings.xrayCategoriesLabel((BookSettings.resolveXrayCategories(nil, features))),
            value_label = function(v) return BookSettings.xrayCategoriesLabel(v ~= "full" and v or nil) end,
            folder_gives = function()
                return BookSettings.xrayTrackLabel(
                    (BookSettings.resolveXrayCategories(from_folders, features)),
                    (BookSettings.resolveXrayStatus(from_folders, features)))
            end,
            -- "What to track" is one pick: the status block follows the same
            -- way where a group or the folder sets it
            pick = function(val)
                writeFollow(doc_settings, TRACK_KEYS, val)
                doc_settings:flush()
                reshow()
            end,
            dot = dot,
        })) do
            buttons[#buttons + 1] = r
        end
    end
    -- B404: the four category sets that sat here (All categories, Characters
    -- and story, Reference, Characters only) are gone. The presets set the
    -- same picks from their own row, and two lists of near-identical names
    -- made this picker twice as long (desktop round 2026-10-03).
    for _idx, id in ipairs(Actions.XRAY_CATEGORY_ORDER) do
        buttons[#buttons + 1] = {{ text = mark(set[id]) .. XRAY_CATEGORY_LABELS[id],
            callback = function()
                if set[id] and countChecked() == 1 then
                    UIManager:show(require("ui/widget/notification"):new{
                        text = _("At least one category must stay selected."),
                    })
                    return
                end
                set[id] = not set[id] or nil
                save()
                reshow()
            end }}
    end
    -- B271: the status block as a sixth checkbox. Its own key (never a
    -- category group): an explicit On or Off for the edited layer, so a book
    -- can keep it under a global Off and the other way round.
    local status_on
    if is_global then
        status_on = features.xray_default_status ~= "off"
    else
        status_on = BookSettings.resolveXrayStatus(doc_settings, features) ~= "off"
    end
    buttons[#buttons + 1] = {{ text = mark(status_on) .. _("Current State (Current Position, Conclusion)"),
        callback = function()
            local value = status_on and "off" or "on"
            if is_global then
                writeGlobalFeature(opts.plugin, "xray_default_status", value)
            else
                doc_settings:saveSetting(BookSettings.KEY_XRAY_STATUS, value)
                doc_settings:flush()
            end
            reshow()
        end }}
    buttons[#buttons + 1] = {{ text = _("Done"), id = "close", callback = closeAll }}

    -- Kept SHORT (maintainer 2026-08-18): the explanatory paragraph pushed the
    -- category rows off the screen, so the picker had to be scrolled to reach
    -- the thing it exists for.
    local title = (is_global and _("What new X-Rays track (global)")
            or BookSettings.byPlace(opts.scope, _("What new X-Rays track (this book)"),
                _("What new X-Rays track (this group)"), _("What new X-Rays track (this folder)"))) .. "\n"
        .. _("Applies to new builds and rebuilds. Fewer categories are faster and cheaper; without Current State every update is shorter.")
    dialog = ButtonDialog:new{
        title = title,
        buttons = buttons,
        tap_close_callback = function()
            dialog = nil
            if opts.on_close then opts.on_close() end
        end,
    }
    require("koassistant.ui.tabs").dress(dialog)
    UIManager:show(dialog)
end

--- Scope-aware X-Ray marking & lookup pickers (For this book / Global) —
-- consolidation P2 flagship (2026-08-16): the Marking & lookup popup's
-- tap-cycles became these canonical pickers. One wrapper serves the
-- keys via opts.kind: "enabled" | "density" | "families" | "tap" | "ahead" |
-- "intercept" | "card" | "card_length" | "ahead_card" (B269), and the two
-- that are one value for all books, "card_connections" | "card_names".
-- Defaults mirror resolveXrayMarking (marking ON, tap
-- ON, density "10", families "all", ahead ON, intercept ON, card "footnote").
-- @param opts table: { plugin, ui, document_path, on_close, target_override, kind }
function BookSettings.showXrayMarkingPicker(opts)
    opts = opts or {}
    -- Any write re-syncs the ambient marks so the change shows this page
    local function commit(plugin)
        if plugin and plugin.syncXrayMarks then plugin:syncXrayMarks() end
    end
    local on_off = {
        { value = true, label = _("On") },
        { value = false, label = _("Off") },
    }
    local spec
    if opts.kind == "density" then
        local options = {}
        for _idx, v in ipairs({ "all", "first", "10", "25", "once" }) do
            table.insert(options, { value = v, label = BookSettings.xrayMarkingDensityLabel(v) })
        end
        spec = {
            title = _("Marking Density"),
            key = BookSettings.KEY_XRAY_MARKING_DENSITY,
            field = "xray_marking_density",
            global = function(f) return f.xray_marking_density or "10" end,
            value_label = BookSettings.xrayMarkingDensityLabel,
            options = options,
            on_commit = commit,
        }
    elseif opts.kind == "families" then
        local options = {}
        for _idx, v in ipairs({ "all", "people", "people_places" }) do
            table.insert(options, { value = v, label = BookSettings.xrayMarkingFamiliesLabel(v) })
        end
        spec = {
            title = _("Entities to Mark"),
            key = BookSettings.KEY_XRAY_MARKING_FAMILIES,
            field = "xray_marking_families",
            global = function(f) return f.xray_marking_families or "all" end,
            value_label = BookSettings.xrayMarkingFamiliesLabel,
            options = options,
            on_commit = commit,
        }
    elseif opts.kind == "tap" then
        spec = {
            title = _("Tap Marked Words"),
            key = BookSettings.KEY_XRAY_MARKING_TAP,
            field = "xray_marking_tap",
            global = function(f) return f.xray_marking_tap ~= false end,
            value_label = function(v) return v and _("On") or _("Off") end,
            options = on_off,
            on_commit = commit,
        }
    elseif opts.kind == "ahead" then
        -- Upcoming Entities (device round 3: same pattern as the other marking
        -- keys, not a global-only tap-cycle) — the ahead-checkpoint peek in
        -- marking, lookup and cards. The intercept/card sites read the resolver
        -- per call; commit re-syncs the marks index.
        spec = {
            title = _("Upcoming Entities"),
            key = BookSettings.KEY_XRAY_AHEAD,
            field = "xray_show_ahead_entities",
            global = function(f) return f.xray_show_ahead_entities ~= false end,
            value_label = function(v) return v and _("On") or _("Off") end,
            options = on_off,
            on_commit = commit,
        }
    elseif opts.kind == "intercept" then
        -- Matching selections open entries (round 5, per book): the gate is
        -- resolved per call at both intercept sites; commit re-gates the
        -- wrapper installs for the open book.
        spec = {
            title = _("Matching Selections Open Entries"),
            key = BookSettings.KEY_XRAY_INTERCEPT,
            field = "xray_selection_intercept",
            global = function(f) return f.xray_selection_intercept ~= false end,
            value_label = function(v) return v and _("On") or _("Off") end,
            options = on_off,
            on_commit = function(plugin)
                if plugin and plugin.syncDictionaryBypass then plugin:syncDictionaryBypass() end
                if plugin and plugin.syncHighlightBypass then plugin:syncHighlightBypass() end
            end,
        }
    elseif opts.kind == "card" then
        -- Exact hits open (round 5, per book): one three-way value; the global
        -- side is the landing+style PAIR, written together.
        spec = {
            title = _("Exact Hits Open"),
            key = BookSettings.KEY_XRAY_CARD,
            global = function(f)
                if f.xray_card_landing == false then return "full" end
                if f.xray_card_style == "popup" then return "popup" end
                return "footnote"
            end,
            set_global = function(f, v)
                if v == "full" then
                    f.xray_card_landing = false
                else
                    f.xray_card_landing = true
                    f.xray_card_style = v
                end
            end,
            value_label = BookSettings.xrayCardModeLabel,
            options = {
                { value = "footnote", label = _("Footnote panel") },
                { value = "popup", label = _("Floating popup") },
                { value = "full", label = _("Full entry") },
            },
        }
    elseif opts.kind == "card_length" then
        -- B269: what the card shows for entries at or behind the position
        spec = {
            title = _("Card Shows"),
            key = BookSettings.KEY_XRAY_CARD_LENGTH,
            field = "xray_card_length",
            global = function(f) return f.xray_card_length == "full" and "full" or "sentence" end,
            value_label = BookSettings.xrayCardLengthLabel,
            options = {
                { value = "sentence", label = _("First sentence") },
                { value = "full", label = _("Full entry") },
            },
        }
    elseif opts.kind == "card_connections" or opts.kind == "card_names" then
        -- No key: one value for all books
        local names = opts.kind == "card_names"
        local field, shipped = names and "xray_card_names" or "xray_card_connections", names and "full" or "always"
        local options = {}
        for _idx, v in ipairs({ "always", "full", "never" }) do
            table.insert(options, { value = v, label = BookSettings.xrayCardLineLabel(v) })
        end
        spec = {
            title = names and _("Other Names on the Card") or _("Connections on the Card"),
            field = field,
            global = function(f) return f[field] or shipped end,
            value_label = BookSettings.xrayCardLineLabel,
            options = options,
        }
    elseif opts.kind == "ahead_card" then
        -- B269: the card for UPCOMING entities (the ahead peek); name-only by
        -- default so an alias-folded identity never reveals on sight
        spec = {
            title = _("Upcoming Entity Cards"),
            key = BookSettings.KEY_XRAY_AHEAD_CARD,
            field = "xray_ahead_card",
            global = function(f) return f.xray_ahead_card == "entry" and "entry" or "name" end,
            value_label = BookSettings.xrayAheadCardLabel,
            options = {
                { value = "name", label = _("Name only, tap to show") },
                { value = "entry", label = _("First sentence right away") },
            },
        }
    else -- "enabled"
        spec = {
            title = _("Passive Marking"),
            key = BookSettings.KEY_XRAY_MARKING,
            field = "xray_marking",
            global = function(f) return f.xray_marking ~= false end,
            value_label = function(v) return v and _("On") or _("Off") end,
            options = on_off,
            on_commit = commit,
        }
    end
    BookSettings.showLayeredPicker(spec, opts)
end

--- Per-book "Book Settings" — a dedicated per-book configuration screen. Every row is
-- about THIS book; the pickers it opens have a For-this-book/Global toggle and open on
-- the book's tab, and most settings offer "Follow global" plus per-book overrides. Compact rows that open small sub-pickers, so the screen scales
-- as more per-book settings are added. For the Quick Actions panel, file browser, and the
-- input-dialog button. (Reader/file-browser only — a book must be in scope.)
-- @param opts table: { plugin, ui, document_path, on_close }
function BookSettings.show(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local ui = opts.ui
    local on_close = opts.on_close

    local doc_settings = resolveDocSettings(ui, opts.document_path)
    if not doc_settings then return end  -- per-book screen; nothing to configure without a book
    -- A followed folder's new book joins its group, and takes the group's
    -- settings, before the rows are read (B105)
    require("koassistant.books.group_sync").bookSeen(
        opts.document_path or (ui and ui.document and ui.document.file), { plugin = plugin, ui = ui })

    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}

    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    local function reopen()
        closeDialog()
        BookSettings.show(opts)
    end
    local function syncConfig()
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end

    -- Seam 2 (2026-08-12) + consolidation P2 (2026-08-16): rows open the SHARED
    -- scope-aware pickers on the book tab (Global one tap away) instead of
    -- hand-rolled book-only locals — the same dialogs as the chip holds and QS
    -- tiles. The Domain's window has the Type's row (showDomainResearch). The
    -- Chat behavior sub-screen keeps its own copy of this helper for the
    -- tools/web/quick/highlight-context rows.
    local function sharedPicker(show_fn)
        closeDialog()
        show_fn({
            plugin = plugin, ui = ui, document_path = opts.document_path,
            target_override = "book",
            on_close = function() BookSettings.show(opts) end,
        })
    end

    -- Current per-book values → row labels. Consolidation P4 (2026-08-16,
    -- maintainer ask): follow-global rows carry the effective global value —
    -- "Follow global (On)" — matching the pickers' reset rows.
    local function boolLabel(v, global_on)
        if v == true then return _("On")
        elseif v == false then return _("Off")
        else return T(_("Follow global (%1)"), global_on and _("On") or _("Off")) end
    end

    local book_domain = doc_settings:readSetting(BookSettings.KEY_DOMAIN)
    local domain_label
    if book_domain == "_none" then domain_label = _("None")
    elseif book_domain == nil then
        local g = features.selected_domain
        domain_label = T(_("Follow global (%1)"),
            g and (domainDisplayName(g, features) or g) or _("None"))
    else domain_label = domainDisplayName(book_domain, features) or book_domain end
    -- G1: a value the book follows from a group reads "Follow group X (value)"
    domain_label = BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_DOMAIN, domain_label) or domain_label

    -- Regrouped 2026-08-12 (release prep A7 — the flat screen ran 13 "AI behavior"
    -- rows; consolidation P3 2026-08-16 moved the X-Ray rows into their own
    -- sub-screen): headline rows carry the identity of the reading (what the text is,
    -- domain, background, spoiler protection, X-Ray, group); the dial-shaped rows moved to
    -- the Chat behavior / Privacy / Identity sub-screens below. Setting buttons
    -- stay paired two per row (maintainer 2026-07-12 — the screen got long); an
    -- odd leftover before a group break or full-width row takes the whole row.
    local buttons = {}
    local pending  -- unpaired setting button waiting for a row partner
    local function flushPair()
        if pending then
            table.insert(buttons, { pending })
            pending = nil
        end
    end
    local function addButton(btn)
        if pending then
            table.insert(buttons, { pending, btn })
            pending = nil
        else
            pending = btn
        end
    end
    local function addFullRow(btn)
        flushPair()
        table.insert(buttons, { btn })
    end

    addButton({ text = T(_("Type: %1"), BookSettings.typeLabel(doc_settings, features)),
        callback = function() sharedPicker(BookSettings.showTypePicker) end })
    addButton({ text = T(_("Domain: %1"), domain_label),
        callback = function() sharedPicker(BookSettings.showDomainResearch) end })
    -- Background: the reader's standing note about this book (book_background_plan.md)
    addButton({ text = T(_("Background: %1"), BookSettings.backgroundRowLabel(doc_settings)),
        callback = function()
            closeDialog()
            BookSettings.showBackgroundEditor({
                plugin = plugin, doc_settings = doc_settings,
                on_close = function() BookSettings.show(opts) end,
            })
        end })
    -- §5, never graying: when the Type or the Finished status disables
    -- protection the row says so but keeps showing (and editing) the stored
    -- state — graying would hide a value the user set.
    -- The spoiler picker carries the same note lines itself.
    addButton({ text = BookSettings.spoilerRowText(doc_settings, features),
        callback = function() sharedPicker(BookSettings.showSpoilerFree) end })
    -- (Automatic X-Ray + X-Ray updates moved to the X-Ray sub-screen —
    -- consolidation P3 / Q1b, 2026-08-16.)
    -- Book groups (item 46): membership lives in the groups store, not a
    -- sidecar key — never counts toward "(N customized)"
    local groups_file = opts.document_path or (ui and ui.document and ui.document.file)
    if groups_file then
        -- G0 round 2: tap = the book's Group Hub (chooser when in several,
        -- memberships popup when in none), hold = memberships (join / create)
        addButton({ text = T(_("Group: %1"),
                require("koassistant.books.book_groups_ui").rowLabel(groups_file)),
            callback = function()
                closeDialog()
                plugin:openGroupHubFor(groups_file, {
                    on_close = function() BookSettings.show(opts) end,
                })
            end,
            hold_callback = function()
                closeDialog()
                require("koassistant.books.book_groups_ui").showBookRow(groups_file, {
                    plugin = plugin, ui = ui,
                    on_close = function() BookSettings.show(opts) end,
                })
            end })
        -- The settings of the folder it lies in (B108)
        local FolderUI = require("koassistant.books.folder_settings_ui")
        addButton({ text = T(_("Folder: %1"), FolderUI.bookRowLabel(groups_file)),
            callback = function()
                closeDialog()
                FolderUI.showForBook(groups_file, { plugin = plugin, ui = ui,
                    on_close = function() BookSettings.show(opts) end })
            end })
    end
    -- Image style (#132): the book's own look for its pictures, in place of
    -- the global Style; the same picker as the picture popup's Style button.
    -- Image layout (B882) beside it: one scene, a storyboard or a map
    flushPair()
    addButton({ text = T(_("Image style: %1"), BookSettings.imageStyleRowLabel(doc_settings, features)),
        callback = function() sharedPicker(BookSettings.showImageStylePicker) end })
    addButton({ text = T(_("Image layout: %1"), BookSettings.imageLayoutRowLabel(doc_settings, features)),
        callback = function() sharedPicker(BookSettings.showImageLayoutPicker) end })
    flushPair()
    -- Read Pages as Images (B1039), where pages can be without text: a book
    -- whose text flows has KOReader's own selection everywhere
    if isPageBased(ui, opts.document_path) then
        addFullRow({ text = T(_("Read pages as images: %1"),
                BookSettings.pageHoldRowLabel(doc_settings, features)),
            callback = function() sharedPicker(BookSettings.showPageHoldPicker) end })
    end

    -- Sub-screen rows, each with that group's customized count (as the title's
    -- "(N customized)" is counted) so moved values stay findable from the top
    -- screen.
    local function groupCount(keys)
        return BookSettings.countCustomized(doc_settings, keys)
    end
    local function subScreenRow(label, n, show_fn)
        return {
            text = (n > 0) and T(_("%1 (%2) ▸"), label, n) or T(_("%1 ▸"), label),
            callback = function()
                closeDialog()
                show_fn({
                    plugin = plugin, ui = ui, document_path = opts.document_path,
                    on_close = function() BookSettings.show(opts) end,
                })
            end,
        }
    end
    addButton(subScreenRow(_("X-Ray"), groupCount({
        BookSettings.KEY_XRAY_AUTO, BookSettings.KEY_XRAY_GOAL,
        BookSettings.KEY_XRAY_PROMOTION, BookSettings.KEY_XRAY_SPACING,
        BookSettings.KEY_XRAY_MARKING, BookSettings.KEY_XRAY_MARKING_DENSITY,
        BookSettings.KEY_XRAY_MARKING_FAMILIES, BookSettings.KEY_XRAY_MARKING_TAP,
        BookSettings.KEY_XRAY_AHEAD, BookSettings.KEY_XRAY_INTERCEPT,
        BookSettings.KEY_XRAY_CARD, BookSettings.KEY_XRAY_CARD_LENGTH,
        BookSettings.KEY_XRAY_AHEAD_CARD, BookSettings.KEY_XRAY_CATEGORIES,
        BookSettings.KEY_XRAY_DEPTH, BookSettings.KEY_XRAY_TYPE,
        BookSettings.KEY_XRAY_CARRIED, BookSettings.KEY_XRAY_STATUS,
    }), BookSettings.showXrayConfig))
    addButton(subScreenRow(_("Chat behavior"), groupCount(BookSettings.perBookKeys(doc_settings, {
        BookSettings.KEY_TOOLS, BookSettings.KEY_WEB_SEARCH,
        BookSettings.KEY_QUICK_ANSWER,
        BookSettings.KEY_HIGHLIGHT_CONTEXT, BookSettings.KEY_DICTIONARY_CONTEXT,
        BookSettings.KEY_TOOL_EFFORT, BookSettings.KEY_WEB_EFFORT,
        BookSettings.KEY_TOOL_WHOLE_TEXT, BookSettings.KEY_TEXT_ALONG,
    })), BookSettings.showChatBehaviorConfig))
    addButton(subScreenRow(_("Privacy & Data"), groupCount({
        BookSettings.KEY_HIGHLIGHTS_SHARING, BookSettings.KEY_ANNOTATIONS_SHARING,
        BookSettings.KEY_NOTEBOOK_SHARING, BookSettings.KEY_TEXT_EXTRACTION,
        BookSettings.KEY_NEARBY_TEXT, BookSettings.KEY_BOOK_INFO, BookSettings.KEY_SYNC,
    }), BookSettings.showPrivacyConfig))
    addButton(subScreenRow(_("Identity"), groupCount({
        BookSettings.KEY_AI_TITLE, BookSettings.KEY_AI_AUTHOR,
    }), BookSettings.showIdentityConfig))
    addButton(subScreenRow(_("Quiz settings"), groupCount({ BookSettings.KEY_QUIZ }),
        BookSettings.showQuizConfig))
    addButton(subScreenRow(_("Language"), groupCount({
        BookSettings.KEY_RESPONSE_LANG, BookSettings.KEY_TRANSLATION_LANG,
        BookSettings.KEY_DICTIONARY_LANG, BookSettings.KEY_TEXT_LANG,
        BookSettings.KEY_TRANSLATE_ENGINE,
    }), BookSettings.showLanguageConfig))
    flushPair()

    -- Surface customizations: count deviations from global, offer a one-tap reset.
    -- Without this, sticky per-book overrides are easy to forget (and then global changes
    -- appear not to take effect for this book).
    local n_custom = BookSettings.countCustomized(doc_settings)
    if n_custom > 0 then
        addFullRow({ text = _("Reset book settings"), callback = function()
            local ConfirmBox = require("ui/widget/confirmbox")
            local text = _("Reset all KOAssistant settings for this book to follow the global defaults?")
            local _value, folder = BookSettings.folderValue(doc_settings, BookSettings.perBookKeys(doc_settings))
            if folder then
                text = text .. "\n" .. T(_("What its folder %1 sets then counts for it."),
                    require("koassistant.books.folder_settings").nameOf(folder))
            end
            if BookSettings.held(doc_settings, BookSettings.KEY_SYNC) ~= nil then
                text = text .. "\n" .. _("This includes the choice whether the book is synced with your other devices.")
            end
            UIManager:show(ConfirmBox:new{
                text = text,
                ok_text = _("Reset"),
                ok_callback = function()
                    BookSettings.resetBook(doc_settings)
                    syncConfig()
                    reopen()
                end,
            })
        end })
    end
    addFullRow({ text = _("Close"), id = "close", callback = function()
        closeDialog()
        if on_close then on_close() end
    end })

    local title = (n_custom > 0) and T(_("Book Settings (%1 customized)"), n_custom) or _("Book Settings")
    dialog = ButtonDialog:new{ title = title, buttons = buttons,
        tap_close_callback = function() dialog = nil; if on_close then on_close() end end }
    UIManager:show(dialog)
end

--- Per-book CHAT BEHAVIOR dials — a sub-screen of Book Settings (2026-08-12 regrouping;
-- the flat screen ran 13 "AI behavior" rows). Every row but Book info opens a SHARED
-- scope-aware picker on the book tab (seam 2 / consolidation P2) — the same dialogs
-- as the chip holds and QS tiles. The effort dials have first-class rows since P3
-- (deviation 12). Book info moved to the Privacy sub-screen (B500).
-- @param opts table: { plugin, ui, document_path, on_close }
function BookSettings.showChatBehaviorConfig(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local ui = opts.ui
    local on_close = opts.on_close

    local doc_settings = resolveDocSettings(ui, opts.document_path)
    if not doc_settings then return end

    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}

    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    local function syncConfig()
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end
    local function dot(active) return active and "● " or "○ " end
    -- P4: follow-global rows carry the effective global value
    local function boolLabel(v, global_on)
        if v == true then return _("On")
        elseif v == false then return _("Off") end
        return T(_("Follow global (%1)"), global_on and _("On") or _("Off"))
    end

    -- Shared scope-aware pickers (seam 2), opened on the book tab; back here on
    -- close. `extra` merges picker-specific opts (showEffortPicker's kind).
    local function sharedPicker(show_fn, extra)
        closeDialog()
        local picker_opts = {
            plugin = plugin, ui = ui, document_path = opts.document_path,
            target_override = "book",
            on_close = function() BookSettings.showChatBehaviorConfig(opts) end,
        }
        if extra then
            for k, v in pairs(extra) do picker_opts[k] = v end
        end
        show_fn(picker_opts)
    end

    local function contextRowLabel(v, global_mode)
        if v == nil then
            return T(_("Follow global (%1)"), BookSettings.contextModeLabel(global_mode))
        end
        return BookSettings.contextModeLabel(v)
    end
    -- Text search: On/Off label (legacy posture strings read through)
    local function toolsRowLabel(v)
        local on = toolsValueOn(v)
        if on == nil then
            return T(_("Follow global (%1)"),
                BookSettings.resolveBookTools(nil, features) and _("On") or _("Off"))
        end
        return on and _("On") or _("Off")
    end

    -- Effort dials as first-class rows (consolidation P3, deviation 12 — they
    -- were only reachable through the Tools/Web pickers' inner rows, yet their
    -- keys already counted toward this group's badge)
    local tool_effort = doc_settings:readSetting(BookSettings.KEY_TOOL_EFFORT)
    local web_effort = doc_settings:readSetting(BookSettings.KEY_WEB_EFFORT)
    local whole_text = doc_settings:readSetting(BookSettings.KEY_TOOL_WHOLE_TEXT)
    local whole_text_label = BookSettings.wholeTextLabel(whole_text)
    if whole_text == nil then
        whole_text_label = T(_("Follow global (%1)"),
            BookSettings.wholeTextLabel(BookSettings.resolveToolWholeText(nil, features)))
    end

    local buttons = {
        {{ text = T(_("Text search: %1"), toolsRowLabel(doc_settings:readSetting(BookSettings.KEY_TOOLS))),
            callback = function() sharedPicker(BookSettings.showToolsPosture) end }},
        {{ text = T(_("Text search depth: %1"),
                tool_effort and BookSettings.toolEffortLabel(tool_effort)
                    or T(_("Follow global (%1)"),
                        BookSettings.toolEffortLabel(features.tool_lookup_effort or "standard"))),
            callback = function() sharedPicker(BookSettings.showEffortPicker, { kind = "tool" }) end }},
        {{ text = T(_("Read short texts whole: %1"), whole_text_label),
            callback = function() sharedPicker(BookSettings.showWholeTextPicker) end }},
        {{ text = T(_("Web search: %1"), boolLabel(doc_settings:readSetting(BookSettings.KEY_WEB_SEARCH),
                features.enable_web_search == true)),
            callback = function() sharedPicker(BookSettings.showWebSearch) end }},
        {{ text = T(_("Web search depth: %1"),
                web_effort and BookSettings.webEffortLabel(web_effort)
                    or T(_("Follow global (%1)"),
                        BookSettings.webEffortLabel(features.web_search_effort or "standard"))),
            callback = function() sharedPicker(BookSettings.showEffortPicker, { kind = "web" }) end }},
        {{ text = T(_("Quick answer default: %1"), boolLabel(doc_settings:readSetting(BookSettings.KEY_QUICK_ANSWER),
                features.quick_answer_default == true)),
            callback = function() sharedPicker(BookSettings.showQuickAnswerDefault) end }},
        {{ text = T(_("Highlight context: %1"), contextRowLabel(doc_settings:readSetting(BookSettings.KEY_HIGHLIGHT_CONTEXT),
                features.highlight_context_mode or require("koassistant.core.constants").DEFAULT_HIGHLIGHT_CONTEXT_MODE)),
            callback = function() sharedPicker(BookSettings.showHighlightContext) end }},
        {{ text = T(_("Dictionary context: %1"), contextRowLabel(doc_settings:readSetting(BookSettings.KEY_DICTIONARY_CONTEXT),
                features.dictionary_context_mode or "sentence")),
            callback = function() sharedPicker(BookSettings.showDictionaryContext) end }},
    }
    -- The part of the text that goes along by itself (B1072), and what a tap on
    -- Explain in Context and its like takes of it (B202)
    table.insert(buttons, {{ text = T(_("Send with every request: %1"),
            BookSettings.specValue(BookSettings.textAlongSpec(), doc_settings, features, true)),
        callback = function() sharedPicker(BookSettings.showTextAlong) end }})
    local KeptSource = require("koassistant.ui.kept_source")
    if plugin and plugin.action_service then
        table.insert(buttons, {{ text = KeptSource.listRowLabel(doc_settings, plugin.action_service),
            callback = function() sharedPicker(KeptSource.showList) end }})
    end
    table.insert(buttons, {{ text = _("Close"), id = "close", callback = function()
        closeDialog()
        if on_close then on_close() end
    end }})

    dialog = ButtonDialog:new{ title = _("Chat behavior (this book)"), buttons = buttons,
        tap_close_callback = function() dialog = nil; if on_close then on_close() end end }
    UIManager:show(dialog)
end

--- The picker of a book's "X-Ray updates": which built version the X-Ray
--- shows as checkpoints are built, the newest or the one at the reader's
--- place (the promotion hold as a first-class pick: mechanical only, prompts
--- and build cadence untouched; book-only by design, the "default" row is its
--- reset). ONE picker for Book Settings' X-Ray screen and the X-Ray Settings
--- panel.
--- @param opts table { plugin, ui, document_path (or doc_settings),
---   on_close = after a pick, Cancel or a tap outside }
function BookSettings.showXrayUpdatesPicker(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local doc_settings = opts.doc_settings or resolveDocSettings(opts.ui, opts.document_path)
    if not doc_settings then return end
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    local function done()
        if opts.on_close then opts.on_close() end
    end
    local function dot(active) return active and "● " or "○ " end
    local hold, by_install = BookSettings.xrayPromotionHold(doc_settings)
    local picker
    local function pickHold(on)
        if on then
            doc_settings:saveSetting(BookSettings.KEY_XRAY_PROMOTION, "position")
        else
            doc_settings:delSetting(BookSettings.KEY_XRAY_PROMOTION)
        end
        doc_settings:flush()
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        -- Let an open book's promotion re-evaluate now (safe no-op otherwise)
        if plugin and plugin._scheduleXrayLadderPromotion then
            plugin:_scheduleXrayLadderPromotion()
        end
        UIManager:close(picker)
        done()
    end
    -- ONE line under the title: under spoiler protection, that updates follow
    -- the position regardless (the research labelling rule applied here too;
    -- the stored pick stays editable); otherwise what Newest first does. The
    -- rows stay short: KOReader draws a row wider than the popup in a
    -- smaller font than its neighbours.
    local xr_title = _("X-Ray updates (this book)") .. "\n"
    if (BookSettings.resolveXrayPosture(doc_settings, features)) == "track" then
        xr_title = xr_title
            .. _("Spoiler protection is on: updates follow your position regardless of this pick.")
    elseif by_install then
        xr_title = xr_title .. _("They follow your position since you installed an older version, until you build a new one.")
    else
        xr_title = xr_title .. _("Newest first shows each checkpoint as soon as it is built.")
    end
    picker = ButtonDialog:new{
        title = xr_title,
        buttons = {
            {{ text = dot(not hold) .. _("Newest first (default)"),
                callback = function() pickHold(false) end }},
            {{ text = dot(hold) .. _("Follow my reading position"),
                callback = function() pickHold(true) end }},
            {{ text = _("Cancel"), id = "close",
                callback = function()
                    UIManager:close(picker)
                    done()
                end }},
        },
        tap_close_callback = done,
    }
    UIManager:show(picker)
    return picker
end

--- Per-book X-RAY dials — a sub-screen of Book Settings (consolidation P3,
-- 2026-08-16): the Automatic X-Ray tri-state and the promotion hold move here
-- from the root screen (Q1b), and the previously popup-only keys (coverage
-- goal, checkpoint spacing, the 4 marking overrides) get first-class rows — no
-- per-book X-Ray key is reachable only through an X-Ray popup anymore. Marking
-- rows open the canonical two-layer pickers (P2); goal and promotion are
-- book-only by design (no global sibling exists). Spacing/goal edits only
-- shape rungs planned from now on — plans start at the ladder top.
-- @param opts table: { plugin, ui, document_path, on_close }
function BookSettings.showXrayConfig(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local ui = opts.ui
    local on_close = opts.on_close

    local doc_settings = resolveDocSettings(ui, opts.document_path)
    if not doc_settings then return end

    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}

    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    local function reopen()
        closeDialog()
        BookSettings.showXrayConfig(opts)
    end
    local function syncConfig()
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end
    local function dot(active) return active and "● " or "○ " end
    -- P4: follow-global rows carry the effective global value
    local function boolLabel(v, global_on)
        if v == true then return _("On")
        elseif v == false then return _("Off") end
        return T(_("Follow global (%1)"), global_on and _("On") or _("Off"))
    end
    local function pctLabel(s)
        if plugin and plugin._xraySpacingPctLabel then return plugin:_xraySpacingPctLabel(s) end
        local pct = (tonumber(s) or 0) * 100
        return pct % 1 == 0 and tostring(math.floor(pct)) or string.format("%.1f", pct)
    end

    -- The reader instance's document, ONLY when it is this book — the section
    -- picker and the page-count-derived spacing recommendation must never read
    -- another open book (Book Settings can target any book from hub surfaces).
    local book_file = opts.document_path or (ui and ui.document and ui.document.file)
    local open_here = (ui and ui.document and ui.document.file and book_file
        and require("koassistant.storage.doc_settings").samePath(ui.document.file, book_file)) or false

    -- Canonical marking pickers (P2), opened on the book tab; back here on close.
    local function markingPicker(kind)
        closeDialog()
        BookSettings.showXrayMarkingPicker({
            plugin = plugin, ui = ui, document_path = opts.document_path,
            kind = kind, target_override = "book",
            on_close = function() BookSettings.showXrayConfig(opts) end,
        })
    end

    local buttons = {}

    -- Tri-state Automatic X-Ray (§7 P1): On = create + update + promotion for
    -- this book, standalone — no global master required.
    table.insert(buttons, {{ text = T(_("Automatic X-Ray: %1"),
            BookSettings.xrayAutoLabel(doc_settings, features)),
        callback = function()
            closeDialog()
            BookSettings.showXrayAutoPicker({
                plugin = plugin, ui = ui, document_path = opts.document_path,
                on_change = function()
                    syncConfig()
                    -- Refresh the page-turn pre-filter so the change takes effect this session
                    if plugin and plugin._refreshXrayAutoState then plugin:_refreshXrayAutoState() end
                    reopen()
                end,
                on_cancel = reopen,
            })
        end }})

    -- §5 (51g): the promotion hold as a first-class pick — before this row it
    -- was only ever set as a side effect of an install choice, which the device
    -- round found mysterious. The value's words and the picker are the ones the
    -- X-Ray Settings panel shows (xrayUpdatesLabel, showXrayUpdatesPicker).
    table.insert(buttons, {{ text = T(_("X-Ray updates: %1"),
            BookSettings.xrayUpdatesLabel(doc_settings, features)),
        callback = function()
            closeDialog()
            BookSettings.showXrayUpdatesPicker({
                plugin = plugin, ui = ui, document_path = opts.document_path,
                on_close = function() BookSettings.showXrayConfig(opts) end,
            })
        end }})

    -- Coverage goal (creation-chooser rounds 21/23: a BOOK property bounding
    -- the auto scheduler; target picks in the create/extend form store it,
    -- whole-book picks clear it). First-class row so the bound is visible and
    -- clearable without opening the form; picking a NEW section target needs
    -- this book open (TOC).
    local goal = tonumber(doc_settings:readSetting(BookSettings.KEY_XRAY_GOAL))
    if goal and (goal <= 0.01 or goal >= 0.995) then goal = nil end
    -- "Build up to" (P5 rename, maintainer found "Coverage goal" opaque): the
    -- row is the bound on automatic building, so say exactly that.
    table.insert(buttons, {{ text = T(_("Build up to: %1"),
            goal and T(_("%1%"), math.floor(goal * 100 + 0.5)) or _("Whole book")),
        callback = function()
            closeDialog()
            local picker
            local function setGoal(val)
                doc_settings:saveSetting(BookSettings.KEY_XRAY_GOAL, val)
                doc_settings:flush()
                syncConfig()
                if picker then UIManager:close(picker) end
                BookSettings.showXrayConfig(opts)
            end
            local rows = {
                {{ text = dot(goal == nil) .. _("Whole book (default)"),
                    callback = function() setGoal(nil) end }},
            }
            if open_here and plugin and plugin._showSectionPicker then
                local by_heading = #require("koassistant.request.context_extractor").contents(ui) > 0
                local now = goal and math.floor(goal * 100 + 0.5)
                rows[#rows + 1] = {{ text = dot(goal ~= nil)
                        .. (by_heading
                            and (now and T(_("To the end of a section… (now %1%)"), now) or _("To the end of a section…"))
                            or (now and T(_("Up to a page… (now %1%)"), now) or _("Up to a page…"))),
                    callback = function()
                        UIManager:close(picker); picker = nil
                        plugin:_showSectionPicker(nil, {
                            title = _("Build the X-Ray up to the end of…"),
                            end_only = true,
                            on_cancel = function() BookSettings.showXrayConfig(opts) end,
                            on_select = function(entry)
                                -- Same ratio math as the create/extend form's target pick
                                -- (a flow position: hidden pages do not count, B335)
                                local ratio = require("koassistant.request.context_extractor").flowFraction(
                                    ui.document, entry.end_page or 0)
                                if ratio >= 1.0 - 0.005 then
                                    setGoal(nil)  -- end of the book = whole book
                                elseif ratio > 0.01 then
                                    setGoal(ratio)
                                else
                                    BookSettings.showXrayConfig(opts)
                                end
                            end,
                        })
                    end }}
            end
            rows[#rows + 1] = {{ text = _("Cancel"), id = "close",
                callback = function() UIManager:close(picker); BookSettings.showXrayConfig(opts) end }}
            local title = _("Build the X-Ray up to (this book)") .. "\n"
                .. _("The limit for automatic building: checkpoints stop here until you raise it. It exists so a section target picked in the create/extend form keeps bounding automatic building afterwards. Whole book = no limit.")
            if not open_here then
                title = title .. "\n" .. _("Open the book to pick a section target.")
            end
            picker = ButtonDialog:new{ title = title, buttons = rows,
                tap_close_callback = function() BookSettings.showXrayConfig(opts) end }
            UIManager:show(picker)
        end }})

    -- Preset for NEW X-Rays (B383): one tap for the three dials below it
    local preset_now, preset_own = BookSettings.resolveXrayPreset(doc_settings, features)
    table.insert(buttons, {{ text = T(_("New X-Ray preset: %1"),
            preset_own
                and (BookSettings.followGroupLabel(doc_settings, PRESET_KEYS,
                        BookSettings.xrayPresetLabel(preset_now)) or BookSettings.xrayPresetLabel(preset_now))
                or T(_("Follow global (%1)"), BookSettings.xrayPresetLabel(preset_now))),
        callback = function()
            closeDialog()
            BookSettings.showXrayPresetPicker({
                ui = ui, document_path = opts.document_path, plugin = plugin,
                target_override = "book",
                on_close = function()
                    syncConfig()
                    BookSettings.showXrayConfig(opts)
                end,
            })
        end }})

    -- The shape of NEW X-Rays (B337c) follows the text's Type: a second door to it
    table.insert(buttons, {{ text = T(_("New X-Ray type: %1"),
            BookSettings.xrayTypeRowLabel(doc_settings, features)),
        callback = function()
            closeDialog()
            BookSettings.showTypePicker({
                ui = ui, document_path = opts.document_path, plugin = plugin,
                target_override = "book",
                on_close = function()
                    syncConfig()
                    BookSettings.showXrayConfig(opts)
                end,
            })
        end }})

    -- Depth for NEW X-Rays (depth axis 2026-08-25): same shape as categories.
    local depth_val, depth_layer = BookSettings.resolveXrayDepth(doc_settings, features)
    table.insert(buttons, {{ text = T(_("New X-Ray depth: %1"),
            depth_layer == "book"
                and (BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_XRAY_DEPTH,
                        BookSettings.xrayDepthLabel(depth_val)) or BookSettings.xrayDepthLabel(depth_val))
                or T(_("Follow global (%1)"), BookSettings.xrayDepthLabel(depth_val))),
        callback = function()
            closeDialog()
            BookSettings.showXrayDepthPicker({
                ui = ui, document_path = opts.document_path, plugin = plugin,
                target_override = "book",
                on_close = function()
                    syncConfig()
                    BookSettings.showXrayConfig(opts)
                end,
            })
        end }})

    -- Categories for NEW X-Rays (presets v0.21): the sticky per-book pick the
    -- create/rebuild paths read (book > global default > full). First-class
    -- here so closed books can set it before their first build (the creation
    -- chooser's button needs the form).
    local cat_sel, cat_layer = BookSettings.resolveXrayCategories(doc_settings, features)
    -- A button's label: three categories or more are counted, so the row
    -- stays one line (the picker it opens lists them)
    local track_label = BookSettings.xrayTrackLabel(cat_sel,
        (BookSettings.resolveXrayStatus(doc_settings, features)), true)
    table.insert(buttons, {{ text = T(_("New X-Ray categories: %1"),
            cat_layer == "book"
                and (BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_XRAY_CATEGORIES,
                        track_label) or track_label)
                or T(_("Follow global (%1)"), track_label)),
        callback = function()
            closeDialog()
            BookSettings.showXrayCategoriesPicker({
                ui = ui, document_path = opts.document_path, plugin = plugin,
                on_close = function()
                    syncConfig()
                    BookSettings.showXrayConfig(opts)
                end,
            })
        end }})

    -- Carried entries (#116, B393): where the entries carried from the
    -- group's other books are listed. Same shape as depth.
    local carried_val, carried_layer = BookSettings.resolveXrayCarried(doc_settings, features)
    table.insert(buttons, {{ text = T(_("Carried entries: %1"),
            carried_layer == "book"
                and (BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_XRAY_CARRIED,
                        BookSettings.xrayCarriedLabel(carried_val)) or BookSettings.xrayCarriedLabel(carried_val))
                or T(_("Follow global (%1)"), BookSettings.xrayCarriedLabel(carried_val))),
        callback = function()
            closeDialog()
            BookSettings.showXrayCarriedPicker({
                ui = ui, document_path = opts.document_path, plugin = plugin,
                target_override = "book",
                on_close = function()
                    syncConfig()
                    BookSettings.showXrayConfig(opts)
                end,
            })
        end }})

    -- Checkpoint spacing (spacing slice): the sticky per-book override, edited
    -- through the shared picker. The recommendation falls back to the formula
    -- default when this book isn't the open one (the picker has no page count to
    -- size from).
    local sp_override = BookSettings.xraySpacingOverride(doc_settings)
    table.insert(buttons, {{ text = T(_("Checkpoint spacing: %1"),
            sp_override and (BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_XRAY_SPACING,
                    T(_("every %1%"), pctLabel(sp_override))) or T(_("every %1%"), pctLabel(sp_override)))
                or _("Recommended")),
        callback = function()
            if not (plugin and plugin._showXraySpacingPicker) then return end
            closeDialog()
            plugin:_showXraySpacingPicker{
                ds = doc_settings,
                path = opts.document_path or (ui and ui.document and ui.document.file),
                title = _("Checkpoint spacing for this book:"),
                on_pick = function(val)
                    doc_settings:saveSetting(BookSettings.KEY_XRAY_SPACING, val)
                    doc_settings:flush()
                    syncConfig()
                    BookSettings.showXrayConfig(opts)
                end,
                on_back = function() BookSettings.showXrayConfig(opts) end,
            }
        end }})

    -- Marking overrides (P2 canonical pickers — the same four the X-Ray
    -- popup's "Marking & lookup" shortcut opens, homed here)
    local b_marking = doc_settings:readSetting(BookSettings.KEY_XRAY_MARKING)
    local b_density = doc_settings:readSetting(BookSettings.KEY_XRAY_MARKING_DENSITY)
    local b_families = doc_settings:readSetting(BookSettings.KEY_XRAY_MARKING_FAMILIES)
    local b_tap = doc_settings:readSetting(BookSettings.KEY_XRAY_MARKING_TAP)
    table.insert(buttons, {{ text = T(_("Passive marking: %1"),
            boolLabel(b_marking, features.xray_marking ~= false)),
        callback = function() markingPicker("enabled") end }})
    table.insert(buttons, {{ text = T(_("Marking density: %1"),
            b_density and BookSettings.xrayMarkingDensityLabel(b_density)
                or T(_("Follow global (%1)"),
                    BookSettings.xrayMarkingDensityLabel(features.xray_marking_density or "10"))),
        callback = function() markingPicker("density") end }})
    table.insert(buttons, {{ text = T(_("Entities to mark: %1"),
            b_families and BookSettings.xrayMarkingFamiliesLabel(b_families)
                or T(_("Follow global (%1)"),
                    BookSettings.xrayMarkingFamiliesLabel(features.xray_marking_families or "all"))),
        callback = function() markingPicker("families") end }})
    table.insert(buttons, {{ text = T(_("Tap marked words: %1"),
            boolLabel(b_tap, features.xray_marking_tap ~= false)),
        callback = function() markingPicker("tap") end }})
    -- Round 3 (maintainer: "why are they not the same pattern"): Upcoming
    -- Entities rides the canonical two-layer picker like its marking siblings
    local b_ahead = doc_settings:readSetting(BookSettings.KEY_XRAY_AHEAD)
    table.insert(buttons, {{ text = T(_("Upcoming entities: %1"),
            boolLabel(b_ahead, features.xray_show_ahead_entities ~= false)),
        callback = function() markingPicker("ahead") end }})
    -- B269: the two card-content dials
    local b_acard = doc_settings:readSetting(BookSettings.KEY_XRAY_AHEAD_CARD)
    table.insert(buttons, {{ text = T(_("Upcoming entity cards: %1"),
            b_acard and BookSettings.xrayAheadCardLabel(b_acard)
                or T(_("Follow global (%1)"),
                    BookSettings.xrayAheadCardLabel(features.xray_ahead_card))),
        callback = function() markingPicker("ahead_card") end }})
    local b_len = doc_settings:readSetting(BookSettings.KEY_XRAY_CARD_LENGTH)
    table.insert(buttons, {{ text = T(_("Card shows: %1"),
            b_len and BookSettings.xrayCardLengthLabel(b_len)
                or T(_("Follow global (%1)"),
                    BookSettings.xrayCardLengthLabel(features.xray_card_length))),
        callback = function() markingPicker("card_length") end }})
    -- Round 5 (maintainer: "yes per book"): the two lookup-side settings too
    local b_int = doc_settings:readSetting(BookSettings.KEY_XRAY_INTERCEPT)
    table.insert(buttons, {{ text = T(_("Matching selections open entries: %1"),
            boolLabel(b_int, features.xray_selection_intercept ~= false)),
        callback = function() markingPicker("intercept") end }})
    local b_card = doc_settings:readSetting(BookSettings.KEY_XRAY_CARD)
    local g_card = BookSettings.xrayCardModeLabel(
        features.xray_card_landing == false and "full"
        or features.xray_card_style == "popup" and "popup" or "footnote")
    table.insert(buttons, {{ text = T(_("Exact hits open: %1"),
            b_card and BookSettings.xrayCardModeLabel(b_card)
                or T(_("Follow global (%1)"), g_card)),
        callback = function() markingPicker("card") end }})

    table.insert(buttons, {{ text = _("Close"), id = "close", callback = function()
        closeDialog()
        if on_close then on_close() end
    end }})

    dialog = ButtonDialog:new{ title = _("X-Ray (this book)"), buttons = buttons,
        tap_close_callback = function() dialog = nil; if on_close then on_close() end end }
    UIManager:show(dialog)
end

--- The word for a gates state ("allow" | "ask" | "never"), one copy for every
--- surface that names one.
function BookSettings.privacyStateLabel(state)
    if state == "allow" then return _("Allow") end
    if state == "never" then return _("Never") end
    return _("Ask")
end

-- One line about each kind, under its name in the picker (the Privacy & Data
-- screen's rows open it).
local function privacyNote(kind)
    if kind == "book_text" then return _("The book's own text: up to your position, a part of it, or all of it.") end
    if kind == "highlights" then return _("Your highlighted passages, without the notes.") end
    if kind == "annotations" then return _("Your notes on highlights. Allowing them allows the highlights too.") end
    if kind == "notebook" then return _("Your notebook for the book.") end
    if kind == "nearby_text" then return _("The few sentences around what you select or look up, and your current page.") end
    if kind == "position" then return _("Your reading progress, the chapter and the time since you last read. Spoiler protection relies on it.") end
    if kind == "book_list" then return _("The titles, authors and reading status of the books in your scan folders.") end
    if kind == "habits" then return _("Lists made from your reading statistics: books read a lot, stalled, barely started.") end
    return nil
end

--- The shared picker's spec for one kind of data (B395 slice 3): the book
-- (or group) tab holds Allow or Never, below Follow global and the Follow
-- group rows; the global tab holds Ask, Allow or Never for all books.
-- Reading position is On or Off for all books. One spec serves a book, a
-- group facade and all books (a picker opened without a book shows the
-- global values alone).
function BookSettings.privacySpec(kind)
    local Gates = require("koassistant.request.privacy_gates")
    local gkey = Gates.GLOBAL_KEY[kind]
    local name = require("koassistant.ui.data_access").kindName(kind)
    local note = privacyNote(kind)
    local spec = {
        title = note and (name .. "\n" .. note) or name,
        key = BookSettings.PRIVACY_KEY_OF_KIND[kind],
    }
    if kind == "position" then
        spec.options = {
            { value = true, label = _("On: sent with the requests that use it") },
            { value = false, label = _("Off: not sent") },
        }
        spec.global = function(f) return f[gkey] ~= false end
        spec.field = gkey
        spec.value_label = function(v) return v and _("On") or _("Off") end
        return spec
    end
    spec.options = {
        { value = "ask", label = _("Ask: asked the first time an action wants it") },
        { value = "allow", label = _("Allow: sent without asking") },
        { value = "never", label = _("Never: not sent") },
    }
    spec.book_options = {
        { value = true, label = _("Allow: sent without asking") },
        { value = false, label = _("Never: not sent, whatever else says") },
    }
    spec.global = function(f) return Gates.globalState(f, kind) end
    spec.set_global = function(f, v)
        if kind == "nearby_text" then
            f[gkey] = v
        elseif v == "allow" then
            f[gkey] = true
        elseif v == "never" then
            f[gkey] = "never"
        else
            f[gkey] = false
        end
        -- Allowing notes allows highlights (the Privacy & Data row's own rule)
        if kind == "annotations" and v == "allow" then
            f[Gates.GLOBAL_KEY.highlights] = true
        end
    end
    spec.value_label = function(v)
        if v == true or v == "allow" then return _("Allow") end
        if v == false or v == "never" then return _("Never") end
        return _("Ask")
    end
    return spec
end

--- One kind's picker (opts.kind) on the shared engine.
-- @param opts table: { kind, plugin, ui, document_path, doc_settings, scope, on_close, target_override }
function BookSettings.showPrivacyPicker(opts)
    BookSettings.showLayeredPicker(BookSettings.privacySpec(opts.kind), opts)
end

--- Whether a book, a group or a folder is synced between devices, and whether it is once
--- something else is picked for it.
--- @param val see spec.set_book
--- @return boolean, boolean
function BookSettings.syncChange(doc_settings, val)
    local all = require("koassistant.storage.sync_choice").picked("mode") ~= "chosen"
    local was, will = doc_settings:readSetting(BookSettings.KEY_SYNC), nil
    if type(val) == "boolean" then
        will = val
    elseif val == nil then
        will = BookSettings.folderValue(doc_settings, BookSettings.KEY_SYNC)
    elseif not BookStore.isGlobalMarker(val) then
        will = require("koassistant.books.book_groups").getSetting(val[BookStore.MARKER_FIELD], BookSettings.KEY_SYNC)
    end
    if was == nil then was = all end
    if will == nil then will = all end
    return was, will
end

-- Sync between devices, on the shared picker: for a book, a group, a folder. What counts for
-- all books is picked on a page of its own (koassistant/ui/sync_page.lua)
-- @param opts table see showSyncPicker
local function syncSpec(opts)
    local SyncChoice = require("koassistant.storage.sync_choice")
    return {
        title = _("Sync between devices"),
        about = _("Whether chats and saved results are uploaded to your cloud folder for your other devices. The choice applies to all your devices."),
        note = function()
            local off = {}
            if not SyncChoice.goesOfKind("chats") then off[1] = _("Chats") end
            if not SyncChoice.goesOfKind("results") then off[#off + 1] = _("Saved Results") end
            return #off > 0 and T(_("Turned off for all books under What to Sync: %1"), table.concat(off, ", ")) or nil
        end,
        key = BookSettings.KEY_SYNC,
        book_only = true,
        options = { { value = true, label = _("On") }, { value = false, label = _("Off") } },
        global = function() return SyncChoice.picked("mode") ~= "chosen" end,
        ask = function(ctx, val, go)
            -- (On and Off of a group have their one question where they are written)
            if ctx.scope == "group" and val ~= nil then return go() end
            local was, will = BookSettings.syncChange(ctx.doc_settings, val)
            if will or not was then return go() end
            local CloudSync = require("koassistant.storage.cloud_sync")
            CloudSync.askOff(BookSettings.byPlace(ctx.scope, _("Stop syncing this book?"),
                _("Stop syncing the books in this group?"), _("Stop syncing the books in this folder?")), go,
                { more = ctx.scope == "folder" and CloudSync.staysOnNote(ctx.doc_settings.folder) or nil })
        end,
        -- (of a group's and a folder's GroupSettings tells the sync)
        on_commit = function()
            local open_file = opts.ui and opts.ui.document and opts.ui.document.file
            if not opts.scope then SyncChoice.changed({ opts.document_path or open_file }) end
        end,
        bottom_rows = not opts.on_sync_page and function(ctx)
            return { {{ text = _("What to Sync…"), callback = function()
                ctx.closeDialog()
                require("koassistant.ui.sync_page").show(ctx.plugin, ctx.on_close)
            end }} }
        end or nil,
    }
end

--- Its picker.
--- @param opts table: { plugin, ui, document_path, doc_settings, scope, on_close,
---   on_sync_page = opened from the page What to Sync }
function BookSettings.showSyncPicker(opts)
    BookSettings.showLayeredPicker(syncSpec(opts), opts)
end

--- What a book, a group or a folder has there, for the rows that open it: "Follow global (On)".
function BookSettings.syncValue(doc_settings)
    return BookSettings.specValue(syncSpec({}), doc_settings, nil, true)
end

--- Whether a screen shows it: where this device syncs, and where it was picked.
--- @param doc_settings table|nil the book's, the group's, the folder's
function BookSettings.showsSync(doc_settings)
    return require("koassistant.storage.cloud_sync").folder() ~= nil
        or doc_settings ~= nil and BookSettings.held(doc_settings, BookSettings.KEY_SYNC) ~= nil
end

--- The Book info levels, in picker order.
BookSettings.BOOK_INFO_OPTIONS = {
    { value = "none", label = _("None") },
    { value = "title", label = _("Title only") },
    { value = "basic", label = _("Title & author") },
    { value = "full", label = _("Title, author & position") },
}

--- A Book info level's label.
function BookSettings.bookInfoLabel(v)
    for _idx, o in ipairs(BookSettings.BOOK_INFO_OPTIONS) do
        if o.value == v then return o.label end
    end
    return _("Title & author")
end

--- Book info on the shared picker (B500): For this book / Global. Never
-- asked and never a kind: what the AI is told about the book with every
-- request; None sends nothing that names it. No group value (ruled
-- 2026-10-16).
-- @param opts table: { plugin, ui, document_path, on_close, target_override }
function BookSettings.showBookInfoPicker(opts)
    BookSettings.showLayeredPicker({
        title = _("Book info") .. "\n"
            .. _("What the AI is told about the book with every request. None sends nothing that names it: no line with its title, and actions say \"this text\" instead."),
        key = BookSettings.KEY_BOOK_INFO,
        options = BookSettings.BOOK_INFO_OPTIONS,
        global = function(f) return f.book_info_in_chat or "basic" end,
        field = "book_info_in_chat",
    }, opts)
end

--- The Privacy & Data screen (B395 slice 3, named by B502; Book Settings →
-- Privacy & Data, the Quick Settings tile's tap and hold, the refusal's
-- door): the two-layer shape every book-overridable setting
-- shares, on the picker engine's list mode (spec.rows). With a book in scope
-- the For this book tab lists the five kinds a book can hold a value for and
-- Book info, each row reading "Follow global (Ask)", "Follow group X (Never)",
-- "Allow" or "Never"; the Global tab (and the screen without a book) lists
-- the eight kinds and Book info with their values for all books. A row opens
-- that setting's own picker on the same tab and comes back here. A book's
-- Allow or Never beats the value for all books for THIS book (Never also
-- beats trusted providers and an allowance for one run); per-action flags
-- still apply on top (double-gating). The pairing rides the resolver:
-- allowing notes allows highlights, Never for highlights is Never for notes.
-- @param opts table: { plugin, ui, document_path, on_close, all_books (the
-- global rows alone), target_override ("book" | "global"; a book's tab by
-- default when there is a book) }
function BookSettings.showPrivacyConfig(opts)
    opts = opts or {}
    local plugin = opts.plugin
    if not plugin then return end
    local Gates = require("koassistant.request.privacy_gates")
    local DataAccess = require("koassistant.ui.data_access")
    local all_books = opts.all_books or resolveDocSettings(opts.ui, opts.document_path) == nil
    local ui = not all_books and opts.ui or nil
    local document_path = not all_books and opts.document_path or nil

    local function rows(ctx)
        local features = ctx.features
        local ds = ctx.doc_settings
        local book_tab = ctx.is_book_target
        local out = {}
        local function row(text, fn) out[#out + 1] = {{ text = text, callback = fn }} end
        -- a setting's own picker, on this tab, back here when it closes
        local function picker(show_fn, extra)
            return function()
                ctx.closeDialog()
                local popts = { plugin = plugin, ui = ui, document_path = document_path,
                    on_close = ctx.reopen, target_override = book_tab and "book" or "global" }
                for k, v in pairs(extra or {}) do popts[k] = v end
                show_fn(popts)
            end
        end
        local kinds = book_tab and { "book_text", "highlights", "annotations", "notebook", "nearby_text" } or Gates.KINDS
        for _idx, kind in ipairs(kinds) do
            local global_label
            if kind == "position" then
                global_label = features.enable_basic_stats ~= false and _("On") or _("Off")  -- raw-gate: the row shows the switch it opens
            else
                global_label = BookSettings.privacyStateLabel(Gates.globalState(features, kind))
            end
            local label = global_label
            if book_tab then
                local key = BookSettings.PRIVACY_KEY_OF_KIND[kind]
                local v = ds:readSetting(key)
                if type(v) == "boolean" then
                    label = v and _("Allow") or _("Never")
                    label = BookSettings.followGroupLabel(ds, key, label) or label
                else
                    label = T(_("Follow global (%1)"), global_label)
                end
            end
            row(T(_("%1: %2"), DataAccess.kindName(kind), label),
                picker(BookSettings.showPrivacyPicker, { kind = kind }))
        end
        -- Book info: never asked, sent with every request at its level (B500)
        local global_info = BookSettings.bookInfoLabel(features.book_info_in_chat or "basic")
        local info_label = global_info
        if book_tab then
            local v = ds:readSetting(BookSettings.KEY_BOOK_INFO)
            info_label = v ~= nil and BookSettings.bookInfoLabel(v) or T(_("Follow global (%1)"), global_info)
        end
        row(T(_("Book info: %1"), info_label), picker(BookSettings.showBookInfoPicker))
        -- What goes to the reader's own cloud folder, and to no AI provider (B1129)
        local shows_sync = BookSettings.showsSync(ds)
        if shows_sync and book_tab then
            row(T(_("%1: %2"), _("Sync between devices"), BookSettings.syncValue(ds)), picker(BookSettings.showSyncPicker))
        elseif shows_sync then
            row(_("What to Sync…"), function()
                ctx.closeDialog()
                require("koassistant.ui.sync_page").show(plugin, ctx.reopen)
            end)
        end
        -- The rules, spelled out (device note 2026-08-13; the model of 2026-10-14)
        row(_("How this works…"), function()
            UIManager:show(require("ui/widget/infomessage"):new{
                text = _("Each kind of data has a value for all books (the Global tab, also Settings → Privacy & Data), and a book can have its own (For this book), or follow a group's (Group Settings → Privacy & Data) or its folder's (Folder Settings → Privacy & Data). Ask means KOAssistant asks the first time an action wants it, and \"Allow for this book\" in that question sets Allow here. Never wins over everything, trusted providers included. Allow lets the data go without a question; actions still take only the kinds they declare. Allowing annotation notes allows highlights; Never for highlights is Never for notes.\n\nBook info is not asked: it is what the AI is told about the book with every request (the title, the author, your position). None sends nothing that names the book.")
                    .. (shows_sync and "\n\n" .. _("Sync between devices is about your own cloud folder, not about the AI. Neither changes the other.") or ""),
            })
        end)
        return out
    end

    BookSettings.showLayeredPicker({ title = _("Privacy & Data"), rows = rows }, {
        plugin = plugin, ui = ui, document_path = document_path,
        on_close = opts.on_close, target_override = opts.target_override,
    })
end

--- Per-book AI IDENTITY overrides — a sub-screen of Book Settings: what the AI sees
-- as this book's title/author. nil = use the book's real metadata; "" = send empty
-- (suppress entirely); any other string = that custom value.
-- @param opts table: { plugin, ui, document_path, on_close }
function BookSettings.showIdentityConfig(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local ui = opts.ui
    local on_close = opts.on_close

    local doc_settings = resolveDocSettings(ui, opts.document_path)
    if not doc_settings then return end

    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    local function reopen()
        closeDialog()
        BookSettings.showIdentityConfig(opts)
    end
    local function syncConfig()
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end
    local function dot(active) return active and "● " or "○ " end

    -- Custom-value text input for an AI title/author override (stored as-is; "" = send empty,
    -- but that state is normally reached via the "Send empty" sub-picker option).
    local function editOverride(key, dialog_title)
        local InputDialog = require("ui/widget/inputdialog")
        local input
        input = InputDialog:new{
            title = dialog_title,
            input = doc_settings:readSetting(key) or "",
            input_hint = _("What the AI should see for this book"),
            buttons = {{
                { text = _("Cancel"), id = "close", callback = function() UIManager:close(input) end },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        doc_settings:saveSetting(key, input:getInputText())
                        doc_settings:flush()
                        syncConfig()
                        UIManager:close(input)
                        reopen()
                    end,
                },
            }},
        }
        UIManager:show(input)
        input:onShowKeyboard()
    end

    -- Sub-picker for a tri-state metadata override: Use real metadata / Custom… / Send empty.
    local function showOverrideSubPicker(key, dialog_title, custom_input_title)
        closeDialog()
        local cur = doc_settings:readSetting(key)  -- nil | "" | string
        local picker
        local function setVal(val)
            doc_settings:saveSetting(key, val)
            doc_settings:flush()
            syncConfig()
            UIManager:close(picker)
            BookSettings.showIdentityConfig(opts)
        end
        local custom_text = (cur ~= nil and cur ~= "") and T(_("Custom: %1"), cur) or _("Custom…")
        local rows = {
            {{ text = dot(cur == nil) .. _("Use the book's real metadata"),
                callback = function() setVal(nil) end }},
            {{ text = dot(cur ~= nil and cur ~= "") .. custom_text,
                callback = function() UIManager:close(picker); editOverride(key, custom_input_title) end }},
            {{ text = dot(cur == "") .. _("Send empty"),
                callback = function() setVal("") end }},
            {{ text = _("Cancel"), id = "close",
                callback = function() UIManager:close(picker); BookSettings.showIdentityConfig(opts) end }},
        }
        picker = ButtonDialog:new{ title = dialog_title, buttons = rows,
            tap_close_callback = function() BookSettings.showIdentityConfig(opts) end }
        UIManager:show(picker)
    end

    -- nil = real metadata, "" = empty/suppressed, string = custom
    local function overrideLabel(v)
        if v == nil then return _("using metadata")
        elseif v == "" then return _("empty") end
        return v
    end
    local title_ov, author_ov = BookSettings.getMetadataOverride(doc_settings)

    local buttons = {
        {{ text = T(_("AI title: %1"), overrideLabel(title_ov)),
            callback = function()
                showOverrideSubPicker(BookSettings.KEY_AI_TITLE,
                    _("AI title (this book)"), _("Custom AI title"))
            end }},
        {{ text = T(_("AI author: %1"), overrideLabel(author_ov)),
            callback = function()
                showOverrideSubPicker(BookSettings.KEY_AI_AUTHOR,
                    _("AI author (this book)"), _("Custom AI author"))
            end }},
        {{ text = _("Close"), id = "close", callback = function()
            closeDialog()
            if on_close then on_close() end
        end }},
    }

    dialog = ButtonDialog:new{ title = _("Identity (this book)"), buttons = buttons,
        tap_close_callback = function() dialog = nil; if on_close then on_close() end end }
    UIManager:show(dialog)
end

-- Human labels for the quiz "Follow global (X)" rows.
local function quizDifficultyLabel(v)
    if v == "easy" then return _("Easy")
    elseif v == "hard" then return _("Hard") end
    return _("Medium")
end
local function quizLevelLabel(v)
    if v == "auto" then return _("Auto-detect")
    elseif v == 1 then return _("Top level (Level 1)")
    elseif v == 2 then return _("Level 2")
    elseif v == 3 then return _("Level 3")
    elseif v == "toc_filter" or v == "all" then return _("All TOC headings") end
    return _("Level 2")
end

--- Per-book QUIZ overrides — a sub-screen of Book Settings. Each row shows the per-book
-- value (or "Follow global (X)") and opens a small picker; "Follow global" clears that
-- field from the sparse KEY_QUIZ table. `enabled` is suppress-only (it can only turn the
-- chapter-end auto-quiz OFF for this book, never force it on past the global gate).
-- @param opts table: { plugin, ui, document_path, on_close }
function BookSettings.showQuizConfig(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local ui = opts.ui
    local on_close = opts.on_close

    local doc_settings = resolveDocSettings(ui, opts.document_path)
    if not doc_settings then return end

    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}

    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    local function reopen()
        closeDialog()
        BookSettings.showQuizConfig(opts)
    end
    local function dot(active) return active and "● " or "○ " end

    -- Fresh read of the sparse per-book quiz table.
    local function bq() return doc_settings:readSetting(BookSettings.KEY_QUIZ) or {} end
    -- Set one field (nil clears it → follow global), then re-sync in-memory config.
    local function setField(field, value)
        BookSettings.setQuizField(doc_settings, field, value)
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end

    -- Tri-state picker (Follow global / On / Off) for a boolean field.
    local function showTriState(field, dialog_title, global_on)
        closeDialog()
        local cur = bq()[field]
        local picker
        local function setVal(v)
            UIManager:close(picker)
            setField(field, v)
            BookSettings.showQuizConfig(opts)
        end
        picker = ButtonDialog:new{ title = dialog_title, buttons = {
            {{ text = dot(cur == nil) .. T(_("Follow global (%1)"), global_on and _("On") or _("Off")),
                callback = function() setVal(nil) end }},
            {{ text = dot(cur == true) .. _("On"), callback = function() setVal(true) end }},
            {{ text = dot(cur == false) .. _("Off"), callback = function() setVal(false) end }},
            {{ text = _("Cancel"), id = "close",
                callback = function() UIManager:close(picker); BookSettings.showQuizConfig(opts) end }},
        },
        tap_close_callback = function() BookSettings.showQuizConfig(opts) end }
        UIManager:show(picker)
    end

    -- Option-list picker: "Follow global (X)" + each { value, label }.
    local function showOptions(field, dialog_title, global_label, options)
        closeDialog()
        local cur = bq()[field]
        local picker
        local function setVal(v)
            UIManager:close(picker)
            setField(field, v)
            BookSettings.showQuizConfig(opts)
        end
        local rows = {
            {{ text = dot(cur == nil) .. T(_("Follow global (%1)"), global_label),
                callback = function() setVal(nil) end }},
        }
        for _i, opt in ipairs(options) do
            local v = opt.value
            table.insert(rows, {{ text = dot(cur == v) .. opt.label, callback = function() setVal(v) end }})
        end
        table.insert(rows, {{ text = _("Cancel"), id = "close",
            callback = function() UIManager:close(picker); BookSettings.showQuizConfig(opts) end }})
        picker = ButtonDialog:new{ title = dialog_title, buttons = rows,
            tap_close_callback = function() BookSettings.showQuizConfig(opts) end }
        UIManager:show(picker)
    end

    -- Numeric spinner with a "Follow global" escape (clears the field on the extra button).
    local function showSpinner(field, dialog_title, vmin, vmax, default_val)
        closeDialog()
        local SpinWidget = require("ui/widget/spinwidget")
        UIManager:show(SpinWidget:new{
            title_text = dialog_title,
            value = bq()[field] or default_val,
            value_min = vmin,
            value_max = vmax,
            value_step = 1,
            ok_always_enabled = true,
            extra_text = _("Follow global"),
            extra_callback = function() setField(field, nil) end,
            callback = function(spin) setField(field, spin.value) end,
            -- Every way out (the buttons, a tap outside) comes back here:
            -- SpinWidget runs close_callback on each close, after the
            -- button's own callback (B360)
            close_callback = function() reopen() end,
        })
    end

    local cur = bq()
    -- P4: follow-global labels carry the effective global value
    local function follow(global_label)
        return T(_("Follow global (%1)"), global_label)
    end
    local function triLabel(v, global_on)
        if v == true then return _("On")
        elseif v == false then return _("Off") end
        return follow(global_on and _("On") or _("Off"))
    end
    local function numLabel(v, global_num)
        return (v == nil) and follow(tostring(global_num)) or tostring(v)
    end
    local function minPagesLabel(v)
        if v == 0 then return _("No minimum") end
        return T(_("%1 pages"), v)
    end
    local function minTimeLabel(v)
        if v == 0 then return _("No minimum") end
        return T(_("%1 min"), v)
    end
    local global_min_pages = features.quiz_min_chapter_pages or 5
    local global_min_time = features.quiz_min_chapter_time or 3

    -- `enabled` is suppress-only (the global gate runs before the per-book read in the
    -- page-turn hot path), so it's an honest two-state: Follow global / Off-for-this-book.
    -- It can silence the chapter-end auto-quiz for one book, never force it on past a
    -- globally-disabled quiz.
    local function enabledLabel(v)
        if v == false then return _("Off (this book)") end
        return follow(features.enable_chapter_quiz == true and _("On") or _("Off"))
    end

    local buttons = {
        {{ text = T(_("Chapter-end quiz: %1"), enabledLabel(cur.enabled)),
            callback = function()
                showOptions("enabled", _("Chapter-end quiz (this book)"),
                    features.enable_chapter_quiz == true and _("On") or _("Off"),
                    { { value = false, label = _("Off: never quiz this book") } })
            end }},
        {{ text = T(_("Question count: %1"), numLabel(cur.count, features.quiz_question_count or 8)),
            callback = function()
                showSpinner("count", _("Question count (this book)"), 3, 15,
                    features.quiz_question_count or 8)
            end }},
        {{ text = T(_("Difficulty: %1"), (cur.difficulty == nil)
                and follow(quizDifficultyLabel(features.quiz_difficulty or "medium"))
                or quizDifficultyLabel(cur.difficulty)),
            callback = function()
                showOptions("difficulty", _("Difficulty (this book)"),
                    quizDifficultyLabel(features.quiz_difficulty or "medium"), {
                        { value = "easy", label = _("Easy") },
                        { value = "medium", label = _("Medium") },
                        { value = "hard", label = _("Hard") },
                    })
            end }},
        {{ text = T(_("Multiple choice: %1"), triLabel(cur.mc, features.quiz_mc_enabled ~= false)),
            callback = function()
                showTriState("mc", _("Multiple choice (this book)"), features.quiz_mc_enabled ~= false)
            end }},
        {{ text = T(_("Short answer: %1"), triLabel(cur.sa, features.quiz_short_answer_enabled ~= false)),
            callback = function()
                showTriState("sa", _("Short answer (this book)"), features.quiz_short_answer_enabled ~= false)
            end }},
        {{ text = T(_("Discussion: %1"), triLabel(cur.essay, features.quiz_essay_enabled ~= false)),
            callback = function()
                showTriState("essay", _("Discussion (this book)"), features.quiz_essay_enabled ~= false)
            end }},
        {{ text = T(_("Chapter level: %1"), (cur.chapter_depth == nil)
                and follow(quizLevelLabel(features.quiz_chapter_depth or 2))
                or quizLevelLabel(cur.chapter_depth)),
            callback = function()
                showOptions("chapter_depth", _("Quiz chapter level (this book)"),
                    quizLevelLabel(features.quiz_chapter_depth or 2), {
                        { value = "auto", label = _("Auto-detect") },
                        { value = 1, label = _("Top level (Level 1)") },
                        { value = 2, label = _("Level 2") },
                        { value = 3, label = _("Level 3") },
                        { value = "toc_filter", label = _("All TOC headings") },
                    })
            end }},
        {{ text = T(_("Min chapter length: %1"), (cur.min_pages == nil)
                and follow(minPagesLabel(global_min_pages)) or minPagesLabel(cur.min_pages)),
            callback = function()
                showSpinner("min_pages", _("Min chapter length, pages (this book)"), 0, 30,
                    global_min_pages)
            end }},
        {{ text = T(_("Min reading time: %1"), (cur.min_minutes == nil)
                and follow(minTimeLabel(global_min_time)) or minTimeLabel(cur.min_minutes)),
            callback = function()
                showSpinner("min_minutes", _("Min reading time, minutes (this book)"), 0, 60,
                    global_min_time)
            end }},
        {{ text = _("Close"), id = "close", callback = function()
            closeDialog()
            if on_close then on_close() end
        end }},
    }

    dialog = ButtonDialog:new{ title = _("Quiz settings (this book)"), buttons = buttons,
        tap_close_callback = function() dialog = nil; if on_close then on_close() end end }
    UIManager:show(dialog)
end

--- Per-book TRANSLATION / DICTIONARY target-language overrides — a sub-screen of Book
-- Settings. Each row shows the per-book value (or "Follow global (X)") and opens a language
-- picker (Follow global / a language from the list / Custom… / Cancel). Stored values are
-- language ids (same as the global pickers), so the request pipeline treats them identically.
-- @param opts table: { plugin, ui, document_path, on_close, only }
--   only: the list of one of the three alone, by its key (KEY_RESPONSE_LANG,
--   KEY_TRANSLATION_LANG, KEY_DICTIONARY_LANG); on_close runs once that is closed
function BookSettings.showLanguageConfig(opts)
    opts = opts or {}
    local plugin = opts.plugin
    local ui = opts.ui
    local on_close = opts.on_close

    -- a book's own screen, not a group's or a folder's for its books
    local for_book = opts.scope ~= "group" and opts.scope ~= "folder"
    local doc_settings = opts.doc_settings or resolveDocSettings(ui, opts.document_path)
    if not doc_settings then return end
    local book_path = opts.document_path or (ui and ui.document and ui.document.file)

    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}

    local dialog
    local function closeDialog()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    local function syncConfig()
        if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    end
    local function dot(active) return active and "● " or "○ " end
    -- What a list goes back to: this screen, or what it was opened from alone
    local function back()
        if not opts.only then
            BookSettings.showLanguageConfig(opts)
        elseif on_close then
            on_close()
        end
    end

    -- Free-text custom language (matches the global picker's "Custom language…" input).
    local function editCustom(key, dialog_title)
        local InputDialog = require("ui/widget/inputdialog")
        local input
        input = InputDialog:new{
            title = dialog_title,
            input = doc_settings:readSetting(key) or "",
            input_hint = _("Language name (e.g. Spanish)"),
            buttons = {{
                { text = _("Cancel"), id = "close", callback = function() UIManager:close(input); back() end },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local v = input:getInputText()
                        if v == "" then v = BookSettings.globalPick(doc_settings, key) end
                        doc_settings:saveSetting(key, v)
                        doc_settings:flush()
                        syncConfig()
                        UIManager:close(input)
                        back()
                    end,
                },
            }},
        }
        UIManager:show(input)
        input:onShowKeyboard()
    end

    -- (an empty value of an older version is no pick)
    local function layerOf(ds, key)
        if ds:readSetting(key) == "" then return nil end
        return BookSettings.layerOf(ds, key)
    end
    local function followRows(key, global_display, value_label, pick)
        return BookSettings.followRows{ ds = doc_settings, path = book_path, scope = opts.scope, key = key,
            global = global_display, value_label = value_label, pick = pick, dot = dot, layer_of = layerOf }
    end

    -- Language picker for one key: Follow global / each language / Custom… / Cancel.
    local function showLangPicker(key, dialog_title, global_display)
        closeDialog()
        local cur = doc_settings:readSetting(key)
        local picker
        local function setVal(v)
            doc_settings:saveSetting(key, v)
            doc_settings:flush()
            syncConfig()
            UIManager:close(picker)
            back()
        end
        local rows, layer = followRows(key, global_display, Languages.getDisplay, setVal)
        for _i, id in ipairs(Languages.getAllIds()) do
            table.insert(rows, {{ text = dot(layer == "own" and cur == id) .. Languages.getDisplay(id),
                callback = function() setVal(id) end }})
        end
        table.insert(rows, {{ text = _("Custom…"),
            callback = function() UIManager:close(picker); editCustom(key, dialog_title) end }})
        table.insert(rows, {{ text = _("Cancel"), id = "close",
            callback = function() UIManager:close(picker); back() end }})
        picker = ButtonDialog:new{ title = dialog_title, buttons = rows, tap_close_callback = back }
        UIManager:show(picker)
    end

    -- Book text language: Follow global / Off / From metadata / each language / Custom…
    -- (the value the AI's book searches are told the text is in).
    local metadata_language = ui and ui.doc_props and ui.doc_props.language
    if metadata_language == "" then metadata_language = nil end
    local global_text = features.book_text_language or "off"
    local global_text_label = BookSettings.textLanguageLabel(global_text, metadata_language)
    local function showTextLangPicker()
        closeDialog()
        local key = BookSettings.KEY_TEXT_LANG
        local dialog_title = BookSettings.byPlace(opts.scope, _("Book text language (this book)"),
            _("Book text language (this group)"), _("Book text language (this folder)"))
        local cur = doc_settings:readSetting(key)
        local picker
        local function setVal(v)
            doc_settings:saveSetting(key, v)
            doc_settings:flush()
            syncConfig()
            UIManager:close(picker)
            BookSettings.showLanguageConfig(opts)
        end
        local function valueLabel(v) return BookSettings.textLanguageLabel(v, metadata_language) end
        local rows, layer = followRows(key, global_text_label, valueLabel, setVal)
        local own = layer == "own"
        table.insert(rows, {{ text = dot(own and cur == "off") .. _("Off (say nothing about the language)"),
            callback = function() setVal("off") end }})
        table.insert(rows, {{ text = dot(own and cur == "metadata") .. valueLabel("metadata"),
            callback = function() setVal("metadata") end }})
        for _i, id in ipairs(Languages.getAllIds()) do
            table.insert(rows, {{ text = dot(own and cur == id) .. Languages.getDisplay(id),
                callback = function() setVal(id) end }})
        end
        table.insert(rows, {{ text = _("Custom…"),
            callback = function() UIManager:close(picker); editCustom(key, dialog_title) end }})
        table.insert(rows, {{ text = _("Cancel"), id = "close",
            callback = function() UIManager:close(picker); BookSettings.showLanguageConfig(opts) end }})
        picker = ButtonDialog:new{ title = dialog_title, buttons = rows,
            tap_close_callback = function() BookSettings.showLanguageConfig(opts) end }
        UIManager:show(picker)
    end

    local function gdisp(v)
        if v == nil or v == "" then return _("primary language") end
        return Languages.getDisplay(v)
    end
    -- P4: follow-global rows carry the effective global value
    local function langLabel(key, v, global_display)
        if v == nil or v == "" then
            return globalRowText(opts.scope, BookSettings.folderValue(doc_settings, key) ~= nil, global_display)
        end
        return BookSettings.followGroupLabel(doc_settings, key, Languages.getDisplay(v))
            or Languages.getDisplay(v)
    end

    -- Effective global target languages (for the "Follow global (X)" hints).
    local SystemPrompts = require("koassistant.prompts.system_prompts")
    local global_trans = SystemPrompts.getEffectiveTranslationLanguage({
        translation_use_primary = features.translation_use_primary,
        interaction_languages = features.interaction_languages,
        user_languages = features.user_languages,
        primary_language = features.primary_language,
        translation_language = features.translation_language,
    })
    local global_dict = SystemPrompts.getEffectiveDictionaryLanguage({
        dictionary_language = features.dictionary_language,
        translation_use_primary = features.translation_use_primary,
        interaction_languages = features.interaction_languages,
        user_languages = features.user_languages,
        primary_language = features.primary_language,
        translation_language = features.translation_language,
    })

    -- Global main response language (the "Always respond in X" directive's primary).
    local global_response = SystemPrompts.parseUserLanguages(
        features.interaction_languages or features.user_languages, features.primary_language)
    local response_display = gdisp(global_response)
    -- With Answer in the Book's Language on, following global answers a book in its own
    -- language when that is one of Your Languages: the row names what this book gets and
    -- says where it comes from ("Follow global (Arabic)" read as if the global language
    -- were Arabic). A group has no one language, and neither has a folder, so
    -- their row keeps the primary.
    if for_book and features.answer_in_book_language == true then
        local book_response = BookSettings.responseLanguageFor(nil, true, function()
                return BookSettings.bookLanguage(doc_settings, book_path, ui)
            end, features.interaction_languages or features.user_languages)
        if book_response then
            response_display = T(_("book's language: %1"), Languages.getDisplay(book_response))
        end
    end

    -- The three languages the AI writes in: a row each
    local buttons = {}
    for _idx, lang in ipairs({
        { key = BookSettings.KEY_RESPONSE_LANG, row = _("AI response language: %1"), for_all = response_display,
            title = BookSettings.byPlace(opts.scope, _("AI response language (this book)"),
                _("AI response language (this group)"), _("AI response language (this folder)")) },
        { key = BookSettings.KEY_TRANSLATION_LANG, row = _("Translation language: %1"), for_all = gdisp(global_trans),
            title = BookSettings.byPlace(opts.scope, _("Translation language (this book)"),
                _("Translation language (this group)"), _("Translation language (this folder)")) },
        { key = BookSettings.KEY_DICTIONARY_LANG, row = _("Dictionary language: %1"), for_all = gdisp(global_dict),
            title = BookSettings.byPlace(opts.scope, _("Dictionary language (this book)"),
                _("Dictionary language (this group)"), _("Dictionary language (this folder)")) },
    }) do
        if opts.only == lang.key then return showLangPicker(lang.key, lang.title, lang.for_all) end
        buttons[#buttons + 1] = {{
            text = T(lang.row, langLabel(lang.key, doc_settings:readSetting(lang.key), lang.for_all)),
            callback = function() showLangPicker(lang.key, lang.title, lang.for_all) end,
        }}
    end
    buttons[#buttons + 1] =
        {{ text = T(_("Book text language: %1"), (function()
                local cur_x = doc_settings:readSetting(BookSettings.KEY_TEXT_LANG)
                if cur_x == nil or cur_x == "" then
                    return globalRowText(opts.scope,
                        BookSettings.folderValue(doc_settings, BookSettings.KEY_TEXT_LANG) ~= nil, global_text_label)
                end
                local own = BookSettings.textLanguageLabel(cur_x, metadata_language)
                return BookSettings.followGroupLabel(doc_settings, BookSettings.KEY_TEXT_LANG, own) or own
            end)()),
            callback = showTextLangPicker }}
    buttons[#buttons + 1] = {{ text = _("Close"), id = "close", callback = function()
        closeDialog()
        if on_close then on_close() end
    end }}

    -- Who translates, for this book (a group and a folder hold no such value):
    -- right under the translation language it goes with
    if for_book then
        local own_engine = doc_settings:readSetting(BookSettings.KEY_TRANSLATE_ENGINE)
        local engine_label
        if own_engine == "ai" or own_engine == "machine" then
            engine_label = BookSettings.translateEngineLabel(own_engine)
        else
            engine_label = T(_("Follow global (%1)"), BookSettings.translateEngineLabel(
                features.translate_engine == "machine" and "machine" or "ai"))
        end
        table.insert(buttons, 3, {{ text = T(_("Translate with: %1"), engine_label),
            callback = function()
                closeDialog()
                BookSettings.showTranslateEnginePicker({
                    plugin = plugin, ui = ui, document_path = book_path,
                    on_close = function() BookSettings.showLanguageConfig(opts) end,
                })
            end }})
    end

    dialog = ButtonDialog:new{ title = BookSettings.byPlace(opts.scope, _("Language (this book)"),
            _("Language (this group)"), _("Language (this folder)")), buttons = buttons,
        tap_close_callback = function() dialog = nil; if on_close then on_close() end end }
    UIManager:show(dialog)
end

return BookSettings
