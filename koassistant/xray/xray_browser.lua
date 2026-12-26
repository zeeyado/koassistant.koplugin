--[[--
X-Ray Browser for KOAssistant

Browsable menu UI for structured X-Ray data.
Presents categories (Cast, World, Ideas, etc.) with item counts,
drill-down into category items, detail views, chapter character tracking,
and search.

Uses a single Menu instance with switchItemTable() for navigation,
maintaining a stack for back-arrow support.

@module koassistant.xray.xray_browser
]]

local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local FullPage = require("koassistant.ui.full_page")
local Notification = require("ui/widget/notification")
local Screen = Device.screen
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local Constants = require("koassistant.core.constants")
local XrayParser = require("koassistant.xray.xray_parser")
local XrayEntry = require("koassistant.xray.xray_entry")
local XrayPage = require("koassistant.xray.xray_page")

local XrayBrowser = {}

-- Forward declaration for mutual reference
local dismissSearchReturnButton

-- ============== Right-column (mandatory) fitting ==============
-- KOReader's MenuItem lays the mandatory column out FIRST and gives the name
-- whatever is left, so a long right-hand label starves the row's actual
-- subject. Round 28 (#90 device report on the carried list: "you barely have
-- any space for the main item"): one shared fitter for every X-Ray list.
--   * MEASURED, not counted — the old per-list math divided by the width of a
--     latin "a", which is ~half a CJK glyph, and compared it against a BYTE
--     length (3 bytes per CJK char), so both sides were wrong in opposite
--     directions and the byte-slice could cut mid-codepoint (mojibake).
--   * A hard share cap keeps the subject readable even when the name is short
--     — without it a two-character name still yields the row to a long title.
local MANDATORY_MAX_SHARE = 0.45   -- right column never claims more than this
local ELLIPSIS = "…"

-- How many connection NAME buttons an entity page draws before the rest move
-- behind an overflow box (schema key features.xray_connection_buttons
-- overrides), for a reader who asked for name buttons
-- (Constants.xrayConnectionNames: as shipped the connections are one button
-- that opens their list).
-- ButtonTable takes whatever height it needs and TextViewer gives the text
-- whatever is left, with no floor — so an entity with dozens of connections
-- squeezed its own description down to a couple of lines (issue #90).
local CONNECTION_BUTTONS_DEFAULT = 9
-- A row of an entry page's own buttons holds this many at most
local ENTRY_BUTTONS_PER_ROW = 4

--- Truncate `secondary` (UTF-8 safe) so it fits beside `name` in a menu row.
--- @param name string The row's subject (measured, never truncated here —
---   the Menu widget elides it if the remainder is still too small)
--- @param secondary string Candidate right-column text
--- @param opts table { content_width, text_face, mandatory_face, padding,
---   min_chars = floor below which truncation stops, max_share = override }
--- @return string fitted (possibly ellipsized; "" when nothing fits)
local function fitMandatory(name, secondary, opts)
    if type(secondary) ~= "string" or secondary == "" then return "" end
    local TextWidget = require("ui/widget/textwidget")
    local util = require("util")
    local function widthOf(text, face)
        local w = TextWidget:new{ text = text, face = face }
        local size = w:getSize().w
        w:free()
        return size
    end
    local budget = (opts.content_width * (opts.max_share or MANDATORY_MAX_SHARE))
    local name_w = widthOf(name or "", opts.text_face)
    local leftover = opts.content_width - name_w - opts.padding
    -- The right column gets the smaller of "what the name left over" and its
    -- share cap, but never less than the caller's declared minimum
    local avail = math.min(budget, math.max(leftover, 0))
    local chars = util.splitToChars(secondary)
    local min_chars = math.min(opts.min_chars or 5, #chars)
    local min_w = widthOf(table.concat(chars, "", 1, min_chars), opts.mandatory_face)
    if avail < min_w then avail = min_w end
    if widthOf(secondary, opts.mandatory_face) <= avail then return secondary end
    -- Largest prefix that fits with an ellipsis (binary search over CHARS, so
    -- a multi-byte glyph is never split)
    local lo, hi, best = min_chars, #chars, nil
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local candidate = table.concat(chars, "", 1, mid) .. ELLIPSIS
        if widthOf(candidate, opts.mandatory_face) <= avail then
            best = candidate
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    return best or (table.concat(chars, "", 1, min_chars) .. ELLIPSIS)
end

--- Fit a carried row's SOURCE TITLE beside its name with the carried list's
--- measured options. Every list that puts a source title in the right column
--- goes through this: a raw title longer than the row (long CJK book titles
--- are the norm, #90) drove the Menu's text width negative and crashed
--- TextWidget:makeLine, so the title is never passed through unfitted.
--- @param name string The row's subject
--- @param source string|nil The source title (empty or nil → "")
--- @param reserved string|nil Right-column text kept whole next to the title
---   (category tag, "(alias)"); it is charged against the name's side
--- @return string fitted source title, "" when there is none
function XrayBrowser.fitSourceTitle(name, source, reserved)
    if type(source) ~= "string" or source == "" then return "" end
    local Font = require("ui/font")
    local Size = require("ui/size")
    return fitMandatory((name or "") .. (reserved or ""), source, {
        content_width = Screen:getWidth() - 2 * (Size.padding.fullscreen or 0),
        text_face = Font:getFace("smallinfofont", 18),
        mandatory_face = Font:getFace("infont", 14),
        padding = Screen:scaleBySize(10),
        min_chars = 4,
    })
end

--- Show a floating "Back to X-Ray" button overlay.
--- Appears after a mention row / fallback launch closes the browser and
--- enters the native search session (launchSearchSession).
--- Tap: reopens the X-Ray browser at the distribution view.
--- Hold: dismisses the button without navigating.
--- Uses toast=true so events propagate to widgets below (search dialog stays interactive).
local function showSearchReturnButton(return_state)
    dismissSearchReturnButton()

    -- Lazy requires (avoid top-level to prevent init-order issues)
    local Button = require("ui/widget/button")
    local Size = require("ui/size")

    local margin = Screen:scaleBySize(12)
    local btn = Button:new{
        text = _("← X-Ray"),
        radius = Size.radius.button,
        callback = function()
            -- Dismiss overlay synchronously (safe: just removes current toast from stack)
            dismissSearchReturnButton()
            -- Schedule heavy work for next event loop to avoid modifying
            -- the window stack during UIManager's toast event dispatch phase
            UIManager:nextTick(function()
                -- Close KOReader's search dialog(s) if still open
                local ui = return_state.ui
                if ui and ui.search then
                    if ui.search.input_dialog and UIManager:isWidgetShown(ui.search.input_dialog) then
                        UIManager:close(ui.search.input_dialog)
                    end
                    if ui.search.search_dialog then
                        ui.search.search_dialog:onClose()
                    end
                end
                -- Reopen X-Ray browser via plugin reference
                local plugin = return_state.plugin_ref
                if plugin then
                    local ActionCache = require("koassistant.artifacts.action_cache")
                    local book_file = ui and ui.document and ui.document.file
                    if book_file then
                        local scope = return_state.scope
                        local cache_key = (scope and scope.cache_key) or "_xray_cache"
                        local cached = ActionCache.get(book_file, cache_key)
                        if cached then
                            -- Set navigate_to so show() auto-navigates to the distribution view
                            XrayBrowser._pending_navigate_to = {
                                category_key = return_state.category_key,
                                item_name = return_state.item_name,
                                item_id = return_state.mentions_state and return_state.mentions_state.item_id,
                                open_distribution = true,
                            }
                            -- Chain one level further: reopen the MENTION
                            -- page the user came from (round 4) once the
                            -- distribution is up. Copy — book_file stamping
                            -- must not mutate the shared descriptor
                            if return_state.mentions_state then
                                local pm = {}
                                for k, v in pairs(return_state.mentions_state) do
                                    pm[k] = v
                                end
                                pm.book_file = book_file
                                XrayBrowser._pending_mentions = pm
                            end
                            local name = "X-Ray"
                            if scope and scope.label then
                                name = T(_("Section X-Ray: %1"), scope.label)
                            end
                            plugin:showCacheViewer({
                                name = name,
                                key = cache_key,
                                data = cached,
                            })
                        end
                    end
                end
                -- Restore the reading position captured at jump time (round
                -- 4): returning must never leave the reader at the search
                -- hit — tapping outside to read on is how you KEEP the spot.
                -- AFTER the browser reopen, so the fullscreen menu covers the
                -- book repaint (round 5: no flash of the page underneath);
                -- no marker arg — the target-line marker belongs to jumps TO
                -- a hit, not to going back
                local origin = return_state.origin
                if ui and origin then
                    if origin.xp then
                        ui:handleEvent(Event:new("GotoXPointer", origin.xp))
                    elseif origin.page then
                        ui:handleEvent(Event:new("GotoPage", origin.page))
                    end
                end
            end)
        end,
        hold_callback = function()
            -- Long-press dismisses the button without navigating back
            dismissSearchReturnButton()
        end,
    }

    -- toast = true: UIManager dispatches events to toasts in a separate phase and
    -- always propagates them to widgets below, so this overlay won't block the search dialog.
    btn.toast = true

    -- At the top (the search window's keyboard takes the bottom), in the
    -- corner where a line ends: in the middle it stood on a chapter's heading
    local btn_width = btn:getSize().w
    local pos_x = Screen:getWidth() - btn_width - margin
    if require("ui/bidi").mirroredUILayout() then pos_x = margin end
    local pos_y = margin

    XrayBrowser._search_return_overlay = btn
    UIManager:show(btn, "partial", nil, pos_x, pos_y)

    -- Auto-dismiss when the search dialog is closed.
    -- Polls UIManager's widget stack: stays alive while either the search results
    -- dialog (search_dialog) or expanded input dialog (input_dialog) is showing.
    local function pollSearchActive()
        if not XrayBrowser._search_return_overlay then return end -- already dismissed
        local search = return_state.ui and return_state.ui.search
        if not search then
            dismissSearchReturnButton()
            return
        end
        if (search.search_dialog and UIManager:isWidgetShown(search.search_dialog))
                or (search.input_dialog and UIManager:isWidgetShown(search.input_dialog)) then
            UIManager:scheduleIn(0.5, pollSearchActive)
        else
            dismissSearchReturnButton()
        end
    end
    UIManager:scheduleIn(0.5, pollSearchActive)
end

--- Dismiss the floating "Back to X-Ray" button if visible
dismissSearchReturnButton = function()
    if XrayBrowser._search_return_overlay then
        UIManager:close(XrayBrowser._search_return_overlay)
        XrayBrowser._search_return_overlay = nil
    end
end

--- Entity name + aliases as search terms: array of { text, regex } — regex =
--- the Arabic diacritics-tolerant pattern where applicable (EPUB engine
--- only). Shared by the mention list and the native-search launches. The
--- implementation moved to XrayParser (slice 2) so ambient marking shares
--- the exact same term rules.
local collectSearchTerms = XrayParser.collectSearchTerms

-- A case-sensitive pattern longer than this falls back to the any-case one
local CASED_PATTERN_MAX = 2000

--- EPUB regex-OR of every term (so the native search session walks name AND
--- aliases with its own prev/next). nil when a single plain term suffices.
--- With a name set to capitals only (B533 S2) the pattern is for a
--- case-sensitive session (second return true): each term in letters of
--- either case except the capitals it requires, so prev/next stops where
--- the counts do.
local function buildSearchPattern(terms)
    for _idx, t in ipairs(terms) do
        if t.caps then
            local parts = {}
            for _j, u in ipairs(terms) do
                parts[#parts + 1] = u.regex or XrayParser.caseSearchRegex(u.text, u.caps)
            end
            local pattern = table.concat(parts, "|")
            if #pattern <= CASED_PATTERN_MAX then return pattern, true end
            break
        end
    end
    if #terms == 1 and not terms[1].regex then return nil end
    local function one(term)
        return term.regex
            or term.text:gsub("([%.%+%*%?%[%]%^%$%(%)%{%}%|\\])", "\\%1")
    end
    local pattern = one(terms[1])
    for i = 2, #terms do
        pattern = pattern .. "|" .. one(terms[i])
    end
    return pattern
end

--- Gather every exact-text hit for an entity across the WHOLE document —
--- the one native pass that powers the distribution counts AND the mention
--- lists (slice 4, ref #78): findAllText per term (Arabic regex on EPUB),
--- position-dedup, doc-order sort, PTF bold-match snippet per hit. Spoiler
--- gating is applied at DISPLAY time by the consumers (data in memory is
--- not data shown). Cap: 5000 hits per term (very common terms clip there).
--- Context: 10 words per side (round 9 — the 3-line snippet rows can afford
--- more than the search dialog's default).
--- exclude = XrayParser.containingHandles output (B266): a hit whose context
--- spells another entity's longer handle around it is that entity's mention
--- and is dropped here, so counts, tree and lists agree by construction.
--- KOReader's PDF search matches a single word inside a longer one
--- (koptinterface's word:find: "Christ" in "Christian", "Ann" in "Hannah"),
--- and hands back the whole words it matched: a hit counts only when the
--- term is those words as a whole (B600). The EPUB engine and the name
--- index match whole words already.
local function pdfWholeWord(matched_text, term_text)
    local needle = (XrayParser.matchNormalize(term_text or ""):match("^%s*(.-)%s*$")) or ""
    if needle == "" or type(matched_text) ~= "string" then return true end
    -- A script written without spaces (Chinese, Japanese, Thai): the PDF
    -- engine hands each character back as a word box of its own and KOReader
    -- joins the boxes with spaces ("林 黛 玉" for 林黛玉), so the whole-word
    -- test never held and every mention of such a name was dropped (audit
    -- 2026-11-12). There is no word boundary to check there, as in a
    -- reflowable book.
    if XrayParser._skipBoundaryCheck(needle) then return true end
    return #XrayParser._collectMatchSpans(XrayParser.matchNormalize(matched_text), needle) > 0
end
XrayBrowser._pdfWholeWord = pdfWholeWord

--- @return table hits Array of {page?, xp?, display_page, row_text, term, order}
local function gatherMentionHits(ui, terms, exclude)
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local is_pages = ui.document.info and ui.document.info.has_pages
    local hits, seen = {}, {}
    for _idx, term in ipairs(terms) do
        local res
        if term.regex and not is_pages then
            -- Arabic terms: diacritics-tolerant regex (EPUB engine only;
            -- 0x0001 = MATCH_ACROSS_TEXT_NODES, stock's regex-type flags)
            res = ui.document:findAllText(term.regex, true, 10, 5000, true, 0x0001)
        else
            -- 0x00FF = stock's default-search flag set — without it crengine
            -- matches nothing across DOM node boundaries and folds no
            -- NBSP/soft-hyphen (the marks round-4 styled-name miss; the
            -- same latent gap sat here under counts + mention lists). The
            -- PDF engine takes 5 args and ignores the extra.
            res = ui.document:findAllText(term.text, true, 10, 5000, false, 0x00FF)
        end
        if res then
            for _idx2, r in ipairs(res) do
                local page, key
                if is_pages then
                    -- Paginated: r.start IS the page number
                    page = r.start
                    local b = r.boxes and r.boxes[1]
                    key = tostring(page) .. "|" .. tostring(b and b.x) .. "|" .. tostring(b and b.y)
                    -- the term inside a longer word is no mention (B600)
                    if not pdfWholeWord(r.matched_text, term.text) then page = nil end
                else
                    page = ui.document:getPageFromXPointer(r.start)
                    key = tostring(r.start)
                end
                -- A name set to capitals only counts a hit with its
                -- capitals (B533 S2); another term may still claim the spot
                if term.caps and not XrayParser.textCapsOk(r.matched_text or term.text,
                        term.caps, term.words) then
                    page = nil
                end
                if page and not seen[key] and exclude
                    and XrayParser.hitInsideHandle(r.prev_text,
                        (r.matched_word_prefix or "") .. (r.matched_text or term.text)
                            .. (r.matched_word_suffix or ""),
                        r.next_text, exclude) then
                    seen[key] = true -- inside a longer entity's name: not this entity
                elseif page and not seen[key] then
                    seen[key] = true
                    -- Bold-match snippet (readersearch.lua idiom);
                    -- ellipsized both ends — rows are mid-text fragments
                    local text = { TextBoxWidget.PTF_HEADER, "… " }
                    if r.prev_text then
                        table.insert(text, r.prev_text)
                        if not r.prev_text:find("%s$") then
                            table.insert(text, " ")
                        end
                    end
                    table.insert(text, TextBoxWidget.PTF_BOLD_START)
                    table.insert(text, r.matched_word_prefix or "")
                    table.insert(text, r.matched_text or term.text)
                    table.insert(text, r.matched_word_suffix or "")
                    table.insert(text, TextBoxWidget.PTF_BOLD_END)
                    if r.next_text then
                        if not r.next_text:find("^[%s%p]") then
                            table.insert(text, " ")
                        end
                        table.insert(text, r.next_text)
                    end
                    table.insert(text, " …")
                    table.insert(hits, {
                        page = is_pages and page or nil,
                        xp = (not is_pages) and r.start or nil,
                        display_page = page,
                        row_text = table.concat(text),
                        term = term,
                        order = #hits + 1,
                    })
                end
            end
        end
    end
    -- Document order: by page, insertion order breaking ties (table.sort
    -- is not stable; same-page hits from different terms must not shuffle)
    table.sort(hits, function(a, b)
        if a.display_page ~= b.display_page then
            return a.display_page < b.display_page
        end
        return a.order < b.order
    end)
    return hits
end

--- gatherMentionHits off the UI thread, the way KOReader runs its own
--- full-text search (ReaderSearch:findAllText): Trapper forks, the child
--- searches its copy of the document, the UI loop keeps running, and a tap
--- on the message kills the child. One whole-book search takes tens of
--- seconds on an e-reader for a very large book; run in process it froze the
--- reader until Android killed it (docs/xray_marks_freeze_plan.md). Must run
--- inside Trapper:wrap (outside one, Trapper falls back to a blocking run).
--- @return table|nil hits, nil when the reader cancelled
local function gatherMentionHitsInSubprocess(ui, terms, exclude)
    local completed, hits = require("koassistant.ui.waiting").runInSubprocess(
        _("Searching the book… (tap to cancel)"),
        function()
            require("koassistant.request.fixed_page").ownFile(ui.document)
            return gatherMentionHits(ui, terms, exclude)
        end)
    if not completed then return nil end
    if type(hits) ~= "table" then
        require("koassistant.core.logger").warn("KOAssistant XrayBrowser: mention search process returned no result")
        return {}
    end
    return hits
end

--- Open KOReader's native search session for the term at the CURRENT
--- position, then float the "Back to X-Ray" button. The built-in search owns
--- highlighting and prev/next — no custom overlay (maintainer 2026-08-13).
--- case_sensitive: the pattern spells out its own case (buildSearchPattern).
--- name: the entry's name as typed, for the search window's own input.
local function launchSearchSession(ui, term, use_regex, return_info, case_sensitive, name)
    UIManager:scheduleIn(0.2, function()
        if use_regex then
            -- The session runs ENTIRELY on onShowSearchDialog's args (its
            -- prev/next closures capture them). Setting last_search_text to
            -- the pattern leaked our pipes into the user's regular
            -- search-input prefill, and a synthesized current_search_type
            -- table read as "no type selected" there (the type checkboxes
            -- compare by TABLE IDENTITY), so a later manual search ran the
            -- pattern literally and found nothing (device 2026-08-13).
            -- What the search window's magnifier opens on is the entry's
            -- name, plain, as KOReader's own Search from a selection leaves
            -- it (in memory; its find-all list dropped, as that search
            -- does); never the pattern or a search type (device 2026-10-22:
            -- the box showed the reader's own last search).
            if name then
                ui.search.last_search_text = name
                ui.search.last_search_hash = nil
            end
            -- KOReader master changed onShowSearchDialog's 3rd arg from a
            -- boolean `regex` to a `search_type` table ({flags, regex}); the
            -- master handler does `search_type.regex`, so a bare boolean
            -- crashes ("attempt to index a boolean"). Detect the new API via
            -- default_search_type and pass KOReader's OWN regex entry (0x0001
            -- fallback matches its stock flags).
            local regex_arg = true
            if type(ui.search.default_search_type) == "table" then
                regex_arg = nil
                for _idx, st in ipairs(ui.search.search_types or {}) do
                    if st.regex then
                        regex_arg = st
                        break
                    end
                end
                regex_arg = regex_arg or { flags = 0x0001, regex = true }
            else
                -- Legacy boolean API read the module field, not the arg
                ui.search.use_regex = true
            end
            ui.search:onShowSearchDialog(term, 0, regex_arg, not case_sensitive)
        else
            ui.search:searchCallback(0, term)
        end
        -- Show floating "Back to X-Ray" button after search starts
        UIManager:scheduleIn(0.3, function()
            showSearchReturnButton(return_info)
        end)
    end)
end

--- Get current page number from KOReader UI
--- @param ui table KOReader UI instance
--- @return number current_page
local function getCurrentPage(ui)
    return require("koassistant.request.context_extractor").currentPage(ui) or 1
end

--- Get chapter boundaries from KOReader's TOC
--- @param ui table KOReader UI instance
--- @param target_depth number|nil TOC depth filter (nil = deepest match)
--- @return table|nil chapter {title, start_page, end_page, depth}
--- @return table toc_info {max_depth, has_toc, entry_count, depth_counts}
local function getChapterBoundaries(ui, target_depth)
    local effective_toc = require("koassistant.request.context_extractor").contents(ui)
    if #effective_toc == 0 then
        return nil, { has_toc = false, max_depth = 0, entry_count = 0 }
    end

    local total_pages = ui.document.info.number_of_pages or 0
    local current_page = getCurrentPage(ui)

    -- First pass: collect depth stats and current entry at each depth
    local max_depth = 0
    local depth_counts = {}
    local depth_titles = {}  -- current entry title at each depth level
    for _idx, entry in ipairs(effective_toc) do
        local d = entry.depth or 1
        if d > max_depth then max_depth = d end
        depth_counts[d] = (depth_counts[d] or 0) + 1
        -- Track the last entry at each depth that's before current page
        if entry.page and entry.page <= current_page then
            depth_titles[d] = entry.title or ""
        end
    end

    local toc_info = {
        has_toc = true,
        max_depth = max_depth,
        entry_count = #effective_toc,
        depth_counts = depth_counts,
        depth_titles = depth_titles,
    }

    -- Filter entries to target_depth (or use all if nil)
    local filtered = {}
    for _idx, entry in ipairs(effective_toc) do
        local d = entry.depth or 1
        if not target_depth or d == target_depth then
            table.insert(filtered, entry)
        end
    end

    if #filtered == 0 then return nil, toc_info end

    -- Find last filtered entry where entry.page <= current_page
    local match_idx
    for i, entry in ipairs(filtered) do
        if entry.page and entry.page <= current_page then
            match_idx = i
        end
    end

    if not match_idx then return nil, toc_info end

    local matched = filtered[match_idx]
    local end_page
    if filtered[match_idx + 1] and filtered[match_idx + 1].page then
        end_page = filtered[match_idx + 1].page - 1
    else
        end_page = total_pages
    end

    return {
        title = matched.title or "",
        start_page = matched.page,
        end_page = end_page,
        depth = matched.depth or 1,
    }, toc_info
end

--- Get ALL page-range chunks for books without usable TOC
--- Chunks past the spoiler gate are marked unread. A section X-Ray's own pages
--- begin and end a chunk, and the chunks beside them are out of its scope, as
--- the chapters of a table of contents are.
--- @param ui table KOReader UI instance
--- @param gate_page number|nil Spoiler gate (from _spoilerGate; nil = no gating)
--- @param scope table|nil The section (start_page, end_page)
--- @return table chapters Array of {title, start_page, end_page, depth, is_current, unread, out_of_scope}
--- @return table toc_info {has_toc = false, max_depth = 0}
local function getAllPageRangeChapters(ui, gate_page, scope)
    local total_pages = ui.document.info.number_of_pages or 0
    local current_page = getCurrentPage(ui)
    local chunk = math.max(20, math.floor(total_pages * 0.05))
    local chapters = {}
    local start = 1
    while start <= total_pages do
        local end_page = math.min(start + chunk - 1, total_pages)
        local outside = false
        if scope then
            outside = start < scope.start_page or start > scope.end_page
            if start < scope.start_page then
                end_page = math.min(end_page, scope.start_page - 1)
            elseif not outside then
                end_page = math.min(end_page, scope.end_page)
            end
        end
        local is_unread = (gate_page and start > gate_page) or false
        local is_current = not is_unread and not outside
            and current_page >= start and current_page <= end_page
        table.insert(chapters, {
            title = T(_("Pages %1–%2"), start, end_page),
            start_page = start,
            end_page = end_page,
            depth = 0,
            is_current = is_current,
            unread = is_unread,
            out_of_scope = outside,
        })
        start = end_page + 1
    end
    return chapters, { has_toc = false, max_depth = 0 }
end

--- Get ALL TOC entries hierarchically (all depths) with page ranges and spoiler gating.
--- Returns every entry for use in the hierarchical chapter picker and the
--- Chapter Appearances tree (slice 4).
--- @param ui table KOReader UI instance
--- @param gate_page number|nil Spoiler gate (from _spoilerGate; nil = no gating)
--- @return table|nil entries Array of {title, start_page, end_page, depth, is_current, unread}
--- @return number max_depth Maximum TOC depth found
local function getHierarchicalChapters(ui, gate_page, scope)
    local effective_toc = require("koassistant.request.context_extractor").contents(ui)
    if #effective_toc == 0 then return nil, 0 end

    local total_pages = ui.document.info.number_of_pages or 0
    local current_page = getCurrentPage(ui)

    local max_depth = 0
    for _idx, entry in ipairs(effective_toc) do
        local d = entry.depth or 1
        if d > max_depth then max_depth = d end
    end

    -- Build entries with end_page scoped to same-or-shallower next sibling
    local entries = {}
    for i, entry in ipairs(effective_toc) do
        if not entry.page then goto continue end
        local d = entry.depth or 1
        -- end_page = page before next entry at same or shallower depth
        local end_page = require("koassistant.request.scope_resolver")
            .sectionLastPage(effective_toc, i, total_pages)
        local is_unread = (not scope and gate_page and entry.page > gate_page) or false
        -- Section scope: a chapter is out_of_scope if it doesn't overlap with the scope
        -- Overlap check: parent chapters that contain the scope stay in-scope (start before, end after)
        local is_out_of_scope = false
        if scope then
            is_out_of_scope = entry.page > scope.end_page or end_page < scope.start_page
        end
        local is_current = false
        if scope then
            is_current = current_page >= entry.page and current_page <= end_page
                and current_page >= scope.start_page and current_page <= scope.end_page
        else
            is_current = not is_unread and current_page >= entry.page and current_page <= end_page
        end
        table.insert(entries, {
            title = entry.title or "",
            start_page = entry.page,
            end_page = end_page,
            depth = d,
            is_current = is_current,
            unread = is_unread,
            out_of_scope = is_out_of_scope,
        })
        ::continue::
    end

    return entries, max_depth
end

--- Get page-range chapter for books without usable TOC
--- @param ui table KOReader UI instance
--- @return table chapter {title, start_page, end_page, depth}
--- @return table toc_info {has_toc = false, max_depth = 0}
local function getPageRangeChapter(ui)
    local total_pages = ui.document.info.number_of_pages or 0
    local current_page = getCurrentPage(ui)
    local chunk = math.max(20, math.floor(total_pages * 0.05))
    local start_page = math.floor((current_page - 1) / chunk) * chunk + 1
    local end_page = math.min(start_page + chunk - 1, total_pages)
    return {
        title = T(_("Pages %1–%2"), start_page, end_page),
        start_page = start_page,
        end_page = end_page,
        depth = 0,
    }, { has_toc = false, max_depth = 0 }
end

--- Extract text between page boundaries
--- @param ui table KOReader UI instance
--- @param chapter table {start_page, end_page}
--- @param max_chars number Optional cap (default 5000000)
--- @return string text
local function extractChapterText(ui, chapter, max_chars)
    max_chars = max_chars or 5000000
    local text = ""

    if ui.document.info.has_pages then
        -- PDF: page by page. No page cap: the char budget is the sole bound. A
        -- silent +50-page cap made "no mentions" a lie on long monograph chapters.
        text = require("koassistant.request.fixed_page").rangeText(ui.document,
            chapter.start_page, chapter.end_page, max_chars)
    else
        -- EPUB/reflowable: use xpointers for page range
        local document = ui.document
        local total_pages = document.info.number_of_pages or 0
        local ok, result = pcall(function()
            local ContextExtractor = require("koassistant.request.context_extractor")
            if document.hasHiddenFlows and document:hasHiddenFlows() then
                -- Flow-aware: extract only visible pages within chapter range
                local ranges = ContextExtractor.getVisiblePageRanges(document,
                    chapter.start_page, math.min(chapter.end_page, total_pages))
                return ContextExtractor.visibleText(document, ranges, total_pages)
            else
                return ContextExtractor.rangeText(document, chapter.start_page, chapter.end_page, total_pages)
            end
        end)
        if ok and result then
            text = result
        end
    end

    -- Cap length. utf8Head, not a raw byte cut: a cut landing inside a character
    -- ships stray bytes into the request and the provider rejects it whole.
    if #text > max_chars then
        text = require("koassistant.request.scope_resolver").utf8Head(text, max_chars)
    end

    return text
end

--- Extract text for the current chapter from the open document
--- @param ui table KOReader UI instance
--- @param target_depth number|nil TOC depth filter (nil = deepest match)
--- @param browser table|nil XrayBrowser instance (uses _text_cache when provided)
--- @return string chapter_text The extracted text, or empty string
--- @return string chapter_title The chapter title, or empty string
--- @return table|nil toc_info TOC metadata for depth selector
local function getCurrentChapterText(ui, target_depth, browser)
    if not ui or not ui.document then return "", "", nil end

    local total_pages = ui.document.info and ui.document.info.number_of_pages or 0
    if total_pages == 0 then return "", "", nil end

    local chapter, toc_info = getChapterBoundaries(ui, target_depth)
    if not chapter then
        chapter, toc_info = getPageRangeChapter(ui)
    end
    if not chapter then return "", "", nil end

    local text
    if browser then
        text = browser:_getChapterText(chapter)
    else
        text = extractChapterText(ui, chapter)
    end
    return text, chapter.title or "", toc_info
end

--- Find user highlights that mention an X-Ray item (by name, term, event, or aliases)
--- @param item table X-Ray item entry
--- @param ui table KOReader UI instance
--- @param up_to_page number|nil the reader's place while the browser keeps to
---   it (spoiler protection): a highlight on a later page is the reader's to
---   see on the page, and stays out of what a chat sends (B917)
--- @return table matches Array of highlight text strings (every one, to show)
--- @return table sendable the ones a chat about the entry may carry
local function findItemHighlights(item, ui, up_to_page)
    if not ui or not ui.annotation or not ui.annotation.annotations then
        return {}, {}
    end

    -- Build list of names to search for
    local names = {}
    local primary_name = item.name or item.term or item.event
    if primary_name and #primary_name > 2 then
        table.insert(names, primary_name:lower())
    end
    if type(item.aliases) == "table" then
        for _idx, alias in ipairs(item.aliases) do
            if #alias > 2 then
                table.insert(names, alias:lower())
            end
        end
    end
    if #names == 0 then return {}, {} end

    local matches, sendable = {}, {}
    local ContextExtractor = require("koassistant.request.context_extractor")
    for _idx, annotation in ipairs(ui.annotation.annotations) do
        local ann_text = annotation.text
        if ContextExtractor.isHighlight(annotation) then
            local text_lower = ann_text:lower()
            for _idx2, name in ipairs(names) do
                if text_lower:find(name, 1, true) then
                    table.insert(matches, ann_text)
                    if not ContextExtractor.isAfterPlace(annotation, up_to_page, ui.document) then
                        table.insert(sendable, ann_text)
                    end
                    break
                end
            end
        end
    end
    return matches, sendable
end

-- Emoji mappings for category keys (used when enable_emoji_icons is on)
-- Short category labels for chapter analysis display
-- The Chapter Appearances tree renders denser than the rest of the browser
-- (round 10, maintainer: "way too much" line height): more rows per page,
-- with the row font following KOReader's own perpage→font mapping — the
-- stock-TOC pairing. Rides the nav-stack display protocol, so every other
-- level keeps the browser's constructed metrics.
local TREE_PERPAGE = 20

local CHAPTER_CATEGORY_SHORT = {
    characters = _("Cast"),
    key_figures = _("Figures"),
    locations = _("World"),
    themes = _("Ideas"),
    core_concepts = _("Concepts"),
    arguments = _("Points"),
    lexicon = _("Lexicon"),
    terminology = _("Terms"),
    timeline = _("Arc"),
    argument_development = _("Dev"),
    -- Round 27: the carried list labels every stub's category, and full
    -- inclusion means these keys reach it too (they were already missing here
    -- for chapter analysis)
    key_concepts = _("Concepts"),
    technical_terms = _("Terms"),
    foundations = _("Basis"),
    methodology = _("Method"),
    findings = _("Findings"),
    referenced_works = _("Works"),
    figures_data = _("Data"),
}

local CATEGORY_EMOJIS = {
    characters = "👥", key_figures = "👥",
    locations = "🌍", core_concepts = "💡",
    themes = "💭", arguments = "⚖️",
    lexicon = "📖", terminology = "📖",
    timeline = "📅", argument_development = "📅",
    key_concepts = "💡", foundations = "📐",
    methodology = "🔬", findings = "📊",
    referenced_works = "📚", technical_terms = "📖",
    figures_data = "📈",
    reader_engagement = "📌",
    current_state = "📍", current_position = "📍",
    conclusion = "🏁",
}

--- The sign before a category's name, on every page that lists categories.
function XrayBrowser.categorySign(category_key) return CATEGORY_EMOJIS[category_key] or "" end

-- Categories excluded from per-item distribution and highlight matching
-- Mirrors TEXT_MATCH_EXCLUDED in parser: singletons + event-based categories
-- whose "names" are descriptive phrases, not searchable entity names
local DISTRIBUTION_EXCLUDED = {
    current_state = true,
    current_position = true,
    reader_engagement = true,
    conclusion = true,
    arguments = true,
    argument_development = true,
    timeline = true,
    findings = true,
    figures_data = true,
}

-- Where things stand (and, in the last version of a work, how it ended): one
-- block a version, with no name, and no entry among entries (no connections,
-- no highlights, no pictures)
local function isStatus(category_key)
    return XrayParser.kindOf(category_key) == "status"
end

-- What a page goes by: its entry's name, and for where things stand its own
-- title
local function pageName(item, category_key, title)
    if isStatus(category_key) and title then return title end
    return XrayParser.getItemName(item, category_key)
end

--- Show the top-level X-Ray category menu
--- @param xray_data table Parsed JSON structure
--- @param metadata table { title, progress, model, timestamp, book_file, enable_emoji }
--- @param ui table|nil KOReader UI instance (nil when book not open)
--- @param on_delete function|nil Callback to delete this cache
function XrayBrowser:show(xray_data, metadata, ui, on_delete)
    require("koassistant.core.logger").dbg("KOAssistant XrayBrowser: open",
        (metadata and metadata.book_file) or "?",
        "scope=", tostring((metadata and metadata.scope and metadata.scope.label) or "main"),
        "checkpoint=", tostring(metadata and metadata.checkpoint or false))
    self.xray_data = xray_data
    self.metadata = metadata
    self.ui = ui
    self.on_delete = on_delete
    self.nav_stack = {}
    self._lines_page = nil
    self._mentions_spoiler_warned = nil
    -- Singleton hygiene (round 26): self IS the module table, so every per-view
    -- field must die with the previous view or it leaks into the NEXT book —
    -- a stale location sent group jumps to the wrong book's entity, and a stale
    -- _dormant_archived skipped the next book's first pre-op ring archive.
    self.location = nil
    self._detail_viewer = nil
    self._dist_cache = nil
    self._text_cache = nil
    self._scope_reveal_warned = nil
    self._dormant_archived = nil
    self._reload_token = nil
    self.page = nil
    self._ledger_gen = 0
    -- Q6: browsing sessions default to parent-reveal on the entity X; the
    -- direct-entry openers (lookup exact-match, card tap-through) set this
    -- AFTER show, and the entity close_callback consumes it
    self._direct_entry_exit = nil
    -- Widgets to close when launching book text search (e.g., dictionary popup, cross-section results)
    self._cleanup_widgets = metadata._cleanup_widgets

    -- Spoiler gating for text-matching features (Mentions, Chapter
    -- Appearances, the pickers) is resolved per view by _spoilerGate()
    -- (F2, slice 4): posture-routed (research/finished/book/global), and
    -- under protection strictly the READING POSITION — X-Ray coverage no
    -- longer reveals beyond what the reader has read.

    -- Section X-Ray scope: replaces spoiler gating (the scope is consent)
    self.scope = metadata.scope  -- nil for main X-Ray
    if self.scope then
        self.scope_start = self.scope.start_page
        self.scope_end = self.scope.end_page
    end

    -- Build update callback from plugin reference (works from all call sites)
    self.on_update = nil
    self.on_extend_rebuild = nil
    -- Section X-Rays: no update/redo callbacks (complete-only)
    -- Archived-version views (metadata.checkpoint): read-only, no update either
    if self.scope or metadata.checkpoint then
        -- No-op
    elseif metadata.plugin and ui and ui.document then
        local plugin_ref = metadata.plugin
        self.on_update = function()
            local action = plugin_ref.action_service:getAction("book", "xray")
            if action then
                if plugin_ref:_checkRequirements(action) then return end
                plugin_ref:_executeBookLevelActionDirect(action, "xray")
            end
        end
        -- Device round 2026-08-05 parity: every redo/whole-book path routes
        -- through the SAME dual-mode form as the popup (extend /
        -- rebuild-from-scratch / checkpoints / background delivery) instead of
        -- firing a raw foreground update
        self.on_extend_rebuild = function(force_rebuild)
            local action = plugin_ref.action_service:getAction("book", "xray")
            if action then
                if plugin_ref:_checkRequirements(action) then return end
                plugin_ref:_showXrayCreationChooser(action, "xray", function()
                    plugin_ref:_executeBookLevelActionDirect(action, "xray")
                end, nil, force_rebuild)
            end
        end
    end

    -- Merge user-defined search terms into item aliases
    if metadata.book_file then
        local ActionCache = require("koassistant.artifacts.action_cache")
        local user_aliases = ActionCache.matchOverlay(metadata.book_file)
        if next(user_aliases) then
            XrayParser.mergeUserAliases(self.xray_data, user_aliases)
        end
    end

    -- Warn if reading position is outside active hidden flow
    if ui and ui.document and ui.document.hasHiddenFlows
            and ui.document:hasHiddenFlows() then
        local current_page = getCurrentPage(ui)
        if ui.document:getPageFlow(current_page) ~= 0 then
            UIManager:show(Notification:new{
                text = _("Position is outside the active hidden flow"),
            })
        end
    end

    local items = self:buildCategoryItems()
    local title = self:buildMainTitle()
    self.current_title = title

    -- Gray one-liner naming the book (item 46 follow-up): vital orientation
    -- when hopping between group volumes' X-Rays
    local menu_subtitle = self.metadata.title
    if menu_subtitle and menu_subtitle ~= ""
        and self.metadata.book_author and self.metadata.book_author ~= "" then
        menu_subtitle = menu_subtitle .. " · " .. self.metadata.book_author
    end

    local self_ref = self
    self.menu = Menu:new{
        title = title,
        subtitle = menu_subtitle,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:showOptions()
        end,
        onReturn = function()
            self_ref:navigateBack()
        end,
        -- NOTE: Do NOT use close_callback here. KOReader's Menu:onMenuSelect()
        -- calls close_callback after every item tap, not just on widget close.
        -- Cleanup is done via onCloseWidget instead.
    }
    -- Row metrics the menu was constructed with: a display-passing level
    -- that doesn't state its own drops back to THESE (not the Menu class
    -- defaults — items_per_page nil means the user's global setting, which
    -- is not the browser's constructed look). Only the compact appearances
    -- tree overrides them.
    self._base_metrics = {
        items_per_page = self.menu.items_per_page,
        items_font_size = self.menu.items_font_size,
        items_mandatory_font_size = self.menu.items_mandatory_font_size,
    }
    -- A row that carries a second line (item.list_row: the lists of entries)
    -- is drawn inside the row this list builds for it, and a page of them
    -- counts its rows again when the screen gets another shape
    require("koassistant.ui.list_rows").install(self.menu)
    self.menu.rows_for_height = function()
        return self_ref._lines_page and self_ref:_linesPerPage() or nil
    end
    -- TOC-style expand/collapse for the appearances tree (readertoc idiom):
    -- a tap on the state-arrow side of a row with a state button toggles the
    -- node instead of selecting it; everything else keeps Menu's default
    -- dispatch (item callbacks).
    local orig_onMenuSelect = self.menu.onMenuSelect
    self.menu.onMenuSelect = function(menu_self, sel_item, pos)
        if sel_item and sel_item.state and pos and pos.x then
            local BD = require("ui/bidi")
            local toggle
            if BD.mirroredUILayout() then
                toggle = pos.x > 0.7
            else
                toggle = pos.x < 0.3
            end
            if toggle and sel_item.state.callback then
                sel_item.state.callback(sel_item.index)
                return true
            end
        end
        return orig_onMenuSelect(menu_self, sel_item, pos)
    end
    -- A long press on an entry's row opens that entry's menu (the rows
    -- entryRow built; every other row takes no hold)
    self.menu.onMenuHold = function(_menu, held)
        if held and held.entry_ref then
            self_ref:_showEntryMenu(held)
        end
        return true
    end
    -- The browser is its X-Ray's own book's: whatever KOReader window is
    -- opened over it belongs with it (ChatGPTViewer.ownerUnder, B829)
    self.menu._koassistant_owner = self.metadata.book_file
    -- Hook into onCloseWidget for cleanup (only fires when widget is actually removed)
    local orig_onCloseWidget = self.menu.onCloseWidget
    self.menu.onCloseWidget = function(menu_self)
        self_ref.menu = nil
        self_ref.nav_stack = {}
        self_ref._dist_cache = nil
        self_ref._text_cache = nil
        self_ref.on_update = nil
        dismissSearchReturnButton()
        if orig_onCloseWidget then
            return orig_onCloseWidget(menu_self)
        end
    end
    -- Book page level-up (book page round, 2026-08-09): live views sit one
    -- level BELOW the book page, so the ◀ arrow stays active at root — seeding
    -- paths is what enables it (Menu: #paths > 0) — and navigateBack at root
    -- opens the page instead of closing. Archived-version views keep plain
    -- close (read-only inspection reached from a versions list).
    if not metadata.checkpoint and metadata.book_file and metadata.plugin then
        self._level_up = true
        table.insert(self.menu.paths, true)
        -- Menu:init already evaluated the arrow with empty paths — re-evaluate,
        -- or the arrow stays dead until the first forward/back navigation
        self.menu:updatePageInfo()
    else
        self._level_up = nil
    end
    -- Cross-book jump way back (S4 Q16, device round 4): a browser opened
    -- from ANOTHER book's X-Ray (→ Group, "Open in <title>'s X-Ray") returns
    -- there on the up-arrow at root — the Book Hub convention, one level up
    -- = where you came from; X just closes. Consumed once; `target` guards
    -- a stale descriptor (a jump whose browser never opened) from attaching
    -- to an unrelated browser later.
    local rt = XrayBrowser._pending_return_to
    XrayBrowser._pending_return_to = nil
    if rt and rt.book_file and rt.target == metadata.book_file
            and rt.book_file ~= metadata.book_file
            and self._level_up then
        self._return_to = rt
    else
        self._return_to = nil
    end
    UIManager:show(self.menu)

    -- Auto-navigate to saved position (from file browser reopen or search return flow)
    -- Run synchronously (no scheduleIn) so all switchItemTable calls batch into one repaint.
    if XrayBrowser._pending_navigate_to then
        local navigate_to = XrayBrowser._pending_navigate_to
        XrayBrowser._pending_navigate_to = nil
        -- Book guard (round 25): the descriptor is a module-level static and is
        -- only consumed by a browser that actually opens — an unparseable cache
        -- leaves it stranded, where the NEXT book's browser would consume it.
        -- Producers that stamp book_file opt into the check.
        if navigate_to.book_file and navigate_to.book_file ~= self.metadata.book_file then
            navigate_to = nil
        end
        if navigate_to and navigate_to.fallback then
            -- Group jump: land as close to the reader's previous position as
            -- this book allows, then fall back one level at a time
            self:_applyPendingLocation(navigate_to)
            navigate_to = nil
        end
        if navigate_to and navigate_to.carried_list then
            -- The X-Ray popup's carried row (B401): land on the list
            self:showDormantList()
            navigate_to = nil
        end
        local target_items = navigate_to and self.xray_data[navigate_to.category_key]
        if target_items then
            -- (two entries of one name: the one the reader left, by its id)
            local at = navigate_to.item_id and XrayParser.placeOf(self.xray_data,
                navigate_to.category_key, navigate_to.item_name,
                { id = navigate_to.item_id, line = XrayEntry.lineOf(self.xray_data) })
            for idx, target_item in ipairs(target_items) do
                if (not at or idx == at)
                        and XrayParser.getItemName(target_item, navigate_to.category_key) == navigate_to.item_name then
                    if navigate_to.open_distribution then
                        -- Push category items onto nav stack first (search return flow)
                        -- so back from distribution goes to category items, not main categories
                        local categories = XrayParser.getCategories(self_ref.xray_data)
                        for _idx2, cat in ipairs(categories) do
                            if cat.key == navigate_to.category_key then
                                self_ref:showCategoryItems(cat)
                                break
                            end
                        end
                        self_ref:showItemDistribution(target_item, navigate_to.category_key, navigate_to.item_name)
                    else
                        -- Go to item detail (file browser reopen flow)
                        self_ref:showItemDetail(target_item, navigate_to.category_key, navigate_to.item_name)
                    end
                    break
                end
            end
        end
    end
end

--- Get chapter text with per-session caching (raw + lowered).
--- First call extracts via extractChapterText(); subsequent calls return cached.
--- @param chapter table {start_page, end_page}
--- @return string raw Raw extracted text
--- @return string lower Lowercased text (for countItemOccurrences)
function XrayBrowser:_getChapterText(chapter)
    self._text_cache = self._text_cache or {}
    local key = chapter.start_page .. ":" .. chapter.end_page
    local cached = self._text_cache[key]
    if cached then
        return cached.raw, cached.lower
    end
    local raw = extractChapterText(self.ui, chapter)
    local lower = raw ~= "" and raw:lower() or ""
    if lower ~= "" then
        -- Normalize Unicode characters that break plain text matching.
        -- Use string.char() for Lua 5.1 compatibility (no \xNN escapes).
        local SOFT_HYPHEN = string.char(0xC2, 0xAD)   -- U+00AD: invisible hyphenation hints
        local NBSP        = string.char(0xC2, 0xA0)   -- U+00A0: non-breaking space
        local ZWSP        = string.char(0xE2, 0x80, 0x8B) -- U+200B: zero-width space
        lower = lower:gsub(SOFT_HYPHEN, ""):gsub(NBSP, " "):gsub(ZWSP, "")
        -- Normalize Arabic diacritics for fuzzy matching (no-op on non-Arabic text)
        lower = XrayParser.normalizeArabic(lower)
    end
    self._text_cache[key] = { raw = raw, lower = lower }
    return raw, lower
end

--- The book's imported story guide, when THIS view is its live view (B840):
--- nil for a section's view, an archived version and an X-Ray a model built.
--- One read of the book's cache per view, kept for the view's own entry.
--- @return table|nil the guide's record (story_guide_import.lua)
function XrayBrowser:_storyGuide()
    local file = self.metadata and self.metadata.book_file
    if self.scope or not file or self.metadata.checkpoint then return nil end
    local memo = self._story_guide_memo
    local stamp = tostring(file) .. ":" .. tostring(self.metadata.timestamp)
    if not memo or memo.stamp ~= stamp then
        local live = require("koassistant.artifacts.action_cache").getXrayCache(file)
        memo = { stamp = stamp, is_guide = require("koassistant.artifacts.action_cache").isStoryGuide(live)
            and live.timestamp == self.metadata.timestamp }
        self._story_guide_memo = memo
    end
    if not memo.is_guide then return nil end
    return require("koassistant.xray.story_guide_import").record(file, self.ui) or nil
end

--- The book whose live X-Ray this view is, when a reader's edit may write
--- it (a rename, a merge of two entries, a link): not a section's view, not
--- an archived version, and not an imported story guide's view (B840: a
--- guide's views are made from its file, and an edit would be gone at the
--- next chapter's end). Which names are matched is kept beside the X-Ray and
--- is not an edit of it: that stays for a guide too.
--- @return string|nil the book's file
function XrayBrowser:_editableMain()
    if self.scope or self.metadata.checkpoint or not self.metadata.book_file then return nil end
    if self:_storyGuide() then return nil end
    return self.metadata.book_file
end

--- Build the main title for the browser
--- @return string title
function XrayBrowser:buildMainTitle()
    local guide = self:_storyGuide()
    if guide then return require("koassistant.xray.story_guide_ui").titleFor(guide) end
    if self.scope then
        local scope_title = T(_("X-Ray § %1"), self.scope.label)
        if self.metadata.timestamp then
            local rel = Constants.formatRelativeTime(self.metadata.timestamp)
            if rel ~= "" then
                scope_title = scope_title .. " · " .. rel
            end
        end
        return scope_title
    end
    local title = self.metadata.checkpoint and _("X-Ray Version") or "X-Ray"
    if self.metadata.progress then
        title = title .. " (" .. self.metadata.progress .. ")"
    end
    if self.metadata.timestamp then
        local rel = Constants.formatRelativeTime(self.metadata.timestamp)
        if rel ~= "" then
            title = title .. " · " .. rel
        end
    end
    return title
end

--- Build item table for the top-level category menu
--- @return table items Menu item table
--- Whom a book's carried entries are from, for the words over them: "earlier"
--- implies a reading order, which only a series has (2026-08-09). A book of a
--- series that is also in a project has them from both (B419).
--- @param book_file string|nil
--- @return string "earlier" | "other" | "group"
local function carriedFrom(book_file)
    local BookGroups = require("koassistant.books.book_groups")
    local series, project
    for _idx, g in ipairs(BookGroups.groupsFor(book_file or "") or {}) do
        series = series or BookGroups.kindOf(g) == BookGroups.KIND_SERIES
        project = project or BookGroups.kindOf(g) == BookGroups.KIND_PROJECT
    end
    return series and (project and "other" or "earlier") or "group"
end

--- @param n number|nil Count for the titled form; nil = bare row label
local function dormantListTitle(book_file, n)
    local from = carriedFrom(book_file)
    if n then
        return T(from == "earlier" and _("Carried from earlier books (%1)")
            or from == "other" and _("Carried from other books (%1)")
            or _("Carried from group (%1)"), n)
    end
    return from == "earlier" and _("Carried from earlier books")
        or from == "other" and _("Carried from other books")
        or _("Carried from group")
end

--- The carried list's title for a count the caller holds (the shared
--- "Link and merge…" rows, koassistant/xray/xray_rows.lua; the lookup's
--- lists), or without one.
function XrayBrowser.carriedListTitle(book_file, n)
    return dormantListTitle(book_file, n)
end

--- The carried list's title with its count, for a row outside the browser
--- (the X-Ray popup's "Link and merge…" group, B401), or nil when the book's
--- live X-Ray carries nothing. Counts what _dormantRows lists.
--- @param book_file string
--- @param raw string|nil The X-Ray's text when the caller holds it: a text
---   with no carried list is not parsed (this runs when the popup opens, and
---   a long series' X-Ray is large)
--- @return string|nil
--- What an X-Ray was built with, as lines for its Info (B568): the preset its
--- three dials match, or "Custom" with the dials themselves. The values are
--- the saved entry's own stamps (an entry from before a dial existed carries
--- none, which is that dial's widest value: all categories, standard depth,
--- the status block on). The research track takes no dials. Pure.
--- @param entry table|nil the saved X-Ray entry (xray_categories, xray_depth, xray_status)
--- @param academic boolean the X-Ray is on the research track
--- @return table lines
function XrayBrowser.buildLines(entry, academic)
    if type(entry) ~= "table" or academic then return {} end
    local BookSettings = require("koassistant.books.book_settings")
    local preset = BookSettings.xrayPresetFor(entry.xray_categories, entry.xray_status, entry.xray_depth)
    local lines = { _("Preset:") .. " " .. BookSettings.xrayPresetLabel(preset) }
    if not preset then
        lines[#lines + 1] = _("Categories:") .. " " .. BookSettings.xrayCategoriesLabel(entry.xray_categories)
        lines[#lines + 1] = _("Depth:") .. " " .. BookSettings.xrayDepthLabel(entry.xray_depth)
        lines[#lines + 1] = _("Current State:") .. " " .. (entry.xray_status == "off" and _("Off") or _("On"))
    end
    return lines
end

function XrayBrowser.carriedListLabel(book_file, raw)
    if type(raw) == "string"
            and not raw:find('"' .. XrayParser.DORMANT_KEY .. '"', 1, true) then
        return nil
    end
    local res = require("koassistant.artifacts.action_cache").parsedXrayFor(book_file)
    local ledger = res and res.data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return nil end
    local n = 0
    for _idx, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            n = n + 1
        end
    end
    if n == 0 then return nil end
    return dormantListTitle(book_file, n)
end

--- The header over the carried entries inside a category page and in
--- Mentions (#116, B393): same kind rule as the carried list's own title.
local function carriedSectionTitle(book_file, n)
    local from = carriedFrom(book_file)
    return T(from == "earlier" and _("From earlier books (%1)")
        or from == "other" and _("From other books (%1)")
        or _("From the group (%1)"), n)
end

--- Whether this view lists carried entries at all: main live views only (a
--- section or an archived version holds no ledger of its own, and the manual
--- actions write the live main).
function XrayBrowser:_carriedView()
    return (not self.scope and not self.metadata.checkpoint
        and self.metadata.plugin and self.metadata.book_file) and true or false
end

--- Whether a list of entries shows a line of description under each name
--- (the default) or the names alone (Settings: X-Ray, Entry Lists; B906).
--- @param features table|nil The reader's settings
function XrayBrowser.describedRows(features)
    return not (type(features) == "table" and features.xray_entry_lists == "names")
end

function XrayBrowser:_describedRows()
    return XrayBrowser.describedRows(self.metadata and self.metadata.configuration
        and self.metadata.configuration.features)
end

--- The look of a list of entries that shows descriptions, as the list's row
--- engine names it (koassistant/ui/list_rows.lua LOOKS): "roomy" (the
--- default: a larger name, white around the lines), "compact" or
--- "two_lines"; nil for names alone (Settings: X-Ray, Entry Lists; B908).
--- Every list of X-Ray entries asks here, so they change together.
--- @param features table|nil The reader's settings
--- @return string|nil
function XrayBrowser.listLook(features)
    local picked = type(features) == "table" and features.xray_entry_lists or nil
    if picked == "names" then return nil end
    if picked == "compact" or picked == "two_lines" then return picked end
    return "roomy"
end

--- One row of a list of search results, built once for every such list (the
--- browser's results page and its other X-Rays' results, the lookup's lists
--- in dialogs.lua), so they read alike. With a line of description under
--- each name: the name, a person's or a work's role beside it, `label` at
--- the row's end, and under them the start of the entry's text or, for an
--- entry found by its text, the text from the sentence that holds the match
--- (XrayCard.listLine, matchLine: as far as the row shows). With names alone:
--- the row of before, `label` in the right column and the name indented
--- under a group's heading.
--- @param r table { name, item, category_key, label, names_label,
---   match_field, holds, indent }: item = the entry or a carried entry;
---   label = what the row's end says; names_label = the same, fitted for the
---   right column (default: label); holds = XrayParser.searchMatcher(query);
---   indent = the row stands under a group's heading
--- @param described boolean XrayBrowser.describedRows(features)
--- @return table row The caller adds its callback
function XrayBrowser.resultRow(r, described)
    if not described then
        return {
            text = (r.indent and "  " or "") .. r.name,
            mandatory = r.names_label or r.label,
            mandatory_dim = true,
        }
    end
    local item, key = r.item, r.category_key
    local role = ""
    if type(item) == "table" and key ~= "timeline" and key ~= "argument_development" then
        role = XrayParser.getItemSecondary(item, key) or ""
    end
    return {
        text = r.name,
        list_row = {
            beside = role ~= "" and role or nil,
            right = type(r.label) == "string" and r.label ~= "" and r.label or nil,
            -- Worded when the row is drawn: only the page on screen is paid
            -- for, and the row says how many lines it shows
            detail = function(lines)
                local XrayCard = require("koassistant.xray.xray_card")
                if r.match_field == "description" then
                    return XrayCard.matchLine(item, r.name, r.holds, lines)
                end
                return XrayCard.listLine(item, r.name, lines)
            end,
        },
    }
end

--- The heading over a group of rows in a list of entries (a book's results,
--- the carried entries), built once for every such list. Among names alone
--- it is the bold row of before. Where a line of description stands under
--- each name the names are bold, so the heading is set in regular weight low
--- on the line that opens its group (the list's row engine draws it).
--- @param text string
--- @param described boolean XrayBrowser.describedRows(features)
--- @return table row
function XrayBrowser.headingRow(text, described)
    return {
        text = text,
        bold = true,
        separator = true,
        list_row = described and { heading = true } or nil,
        callback = function() end,
    }
end

--- How a page is shown whose rows carry a second line (item.list_row), nil
--- for a page of plain rows: one row height for the whole page, and as many
--- rows as the lists' look allows (never more than a page of names holds).
--- @param items table The page's rows
--- @return table|nil display For navigateForward
function XrayBrowser:_displayFor(items)
    local has_lines = false
    for _idx, item in ipairs(items or {}) do
        if item.list_row then has_lines = true break end
    end
    if not has_lines then return nil end
    -- Read at every page: a look picked in Settings shows on the next one
    self.menu.list_rows_look = XrayBrowser.listLook(self.metadata and self.metadata.configuration
        and self.metadata.configuration.features)
    return {
        single_line = true,
        items_per_page = self:_linesPerPage(),
        lines_page = true,
    }
end

--- How many rows with a second line a page holds on the screen as it is now.
function XrayBrowser:_linesPerPage()
    local plain = (self._base_metrics and self._base_metrics.items_per_page)
        or G_reader_settings:readSetting("items_per_page") or Menu.items_per_page_default or 14
    return require("koassistant.ui.list_rows").perPage(self.menu, plain)
end

--- Give the list its own row count back after a page of described rows:
--- that page holds fewer, taller rows, and the count is that page's alone
--- (a page that states no display would keep it, and so would the first
--- page when the browser is rebuilt from it after an edit).
function XrayBrowser:_plainRows()
    if not (self.menu and self._lines_page) then return end
    self._lines_page = nil
    self.menu.items_per_page = (self._base_metrics or {}).items_per_page
    if self.menu._recalculateDimen then self.menu:_recalculateDimen() end
end

--- Whether carried entries are listed inside the categories (#116, B393): the
--- per-book dial (book, then the group it follows, then global).
function XrayBrowser:_carriedInCategories()
    if not self:_carriedView() then return false end
    local ok, value = pcall(function()
        local ds = require("koassistant.storage.doc_settings").resolve(self.metadata.book_file, self.ui)
        local features = self.metadata.configuration and self.metadata.configuration.features
        return (require("koassistant.books.book_settings").resolveXrayCarried(ds, features))
    end)
    return ok and value == "categories"
end

function XrayBrowser:buildCategoryItems()
    local categories = XrayParser.getCategories(self.xray_data)
    local enable_emoji = self.metadata.enable_emoji
    local self_ref = self

    local items = {}

    -- #116 (B393): with the carried-entries dial on, a category row counts
    -- its carried entries too ("85 + 900"), and a category this book has not
    -- filled yet still shows when earlier books carry entries for it
    local carried_by_key = self:_carriedInCategories()
        and XrayParser.ledgerByCategory(self.xray_data) or {}

    -- Category items with counts
    for _idx, cat in ipairs(categories) do
        local count = #cat.items
        local carried_n = #(carried_by_key[cat.key] or {})
        if count > 0 or carried_n > 0 then
            local mandatory_text = ""
            -- Don't show count for singleton categories (always 1)
            if cat.key ~= "current_state" and cat.key ~= "current_position"
                and cat.key ~= "reader_engagement" and cat.key ~= "conclusion" then
                mandatory_text = carried_n > 0 and T(_("%1 + %2"), count, carried_n)
                    or tostring(count)
            end

            local label = Constants.getEmojiText(CATEGORY_EMOJIS[cat.key] or "", cat.label, enable_emoji)
            local captured_cat = cat
            table.insert(items, {
                text = label,
                mandatory = mandatory_text,
                callback = function()
                    if captured_cat.key == "current_state" or captured_cat.key == "current_position"
                        or captured_cat.key == "reader_engagement" or captured_cat.key == "conclusion" then
                        self_ref:showItemDetail(captured_cat.items[1], captured_cat.key, captured_cat.label)
                    else
                        self_ref:showCategoryItems(captured_cat)
                    end
                end,
            })
        end
    end

    -- A story guide before its first chapter's end has nobody in it: the
    -- page says why instead of standing empty (B840)
    if #items == 0 then
        local guide = self:_storyGuide()
        if guide then
            -- one line of a list holds no sentence: the row says it short and a
            -- tap shows the sentence
            table.insert(items, {
                text = _("Nothing to show yet (tap to see why)"),
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = require("koassistant.xray.story_guide_ui").statusLine(guide),
                    })
                end,
            })
        end
    end

    -- The root lists what this X-Ray has. A category it was built without
    -- gets no row: the dim "Story Arc: not tracked" row (B312, unreleased)
    -- was the only one of its kind and read as standing in for Current
    -- State; the creation form's Preset button names what each preset tracks.

    -- Carried from earlier books (series-identity round, 2026-08-06): the
    -- dormant ledger made visible — entities carried from the group's earlier
    -- volumes that have not appeared in this book yet. Main live views only,
    -- same rationale as the dedup row: the manual actions write the live main.
    -- Count what the list will actually SHOW (round 27) — a restored older
    -- version's theme stubs are filtered out of both
    local dormant_n = (not self.scope and not self.metadata.checkpoint
        and self.metadata.plugin and self.metadata.book_file)
        and #self:_dormantRows() or 0
    if dormant_n > 0 then
        table.insert(items, {
            -- 📥 not 📚 (2026-08-09): 📚 is Library Chat's icon; the ledger is
            -- an inbox of entities brought IN from other books
            text = Constants.getEmojiText("📥", dormantListTitle(self.metadata.book_file), enable_emoji),
            mandatory = tostring(dormant_n),
            callback = function()
                self_ref:showDormantList()
            end,
        })
    end

    -- Separator before utility items
    if #items > 0 then
        items[#items].separator = true
    end

    -- Mentions: unified chapter-navigable text matching
    table.insert(items, {
        text = Constants.getEmojiText("📑", _("Mentions"), enable_emoji),
        callback = function()
            if self_ref.ui and self_ref.ui.document then
                self_ref:showMentions()
            else
                self_ref:_showReaderRequired()
            end
        end,
    })

    -- Search
    table.insert(items, {
        text = Constants.getEmojiText("🔍", _("Search X-Ray"), enable_emoji),
        callback = function()
            self_ref:showSearch()
        end,
    })

    -- Full View
    table.insert(items, {
        text = Constants.getEmojiText("📄", _("Full View"), enable_emoji),
        callback = function()
            self_ref:showFullView()
        end,
    })

    -- X-Ray chats (device round 2026-08-15): chats launched from entity
    -- pages save as ordinary book chats and were hard to find again — count
    -- the launch-tagged ones and open the book's chat list narrowed to them
    -- (chats saved before the tag existed stay in the full Chat History).
    -- One sidecar read; live views only, the browsing home: the book's own
    -- X-Ray and a section X-Ray's (a book that has only section X-Rays had no
    -- way to its X-Ray chats; the maintainer, 2026-12-05). The chats are the
    -- book's, whichever X-Ray an entry was opened from.
    if not self.metadata.checkpoint
            and self.metadata.plugin and self.metadata.book_file then
        local xchat_n = 0
        local ok_list, chats = pcall(function()
            local ChatHistoryManager = require("koassistant.chat.chat_history_manager")
            return ChatHistoryManager:new():getChatsUnified(self.ui, self.metadata.book_file)
        end)
        if ok_list and type(chats) == "table" then
            for _idx, c in ipairs(chats) do
                if c.launched_from == "xray_chat" then xchat_n = xchat_n + 1 end
            end
        end
        if xchat_n > 0 then
            table.insert(items, {
                text = Constants.getEmojiText("💬", _("X-Ray chats"), enable_emoji),
                mandatory = tostring(xchat_n),
                callback = function()
                    self_ref.metadata.plugin:showChatHistoryForFile(self_ref.metadata.book_file, {
                        close_on_up = true,
                        filter_launched_from = "xray_chat",
                        list_title = self_ref.metadata.title
                            and T(_("X-Ray chats: %1"), self_ref.metadata.title)
                            or _("X-Ray chats"),
                    })
                end,
            })
        end
    end

    -- Other artifacts for this book (if any)
    local artifacts = self:_getAvailableArtifacts()
    if #artifacts > 0 then
        items[#items].separator = true
        if #artifacts == 1 then
            local art = artifacts[1]
            -- "Recap (6%, today)": the shared label (B490)
            local label = require("koassistant.artifacts.artifact_browser").rowLabel(art)
            table.insert(items, {
                text = Constants.getEmojiText("📋", label, enable_emoji),
                callback = function()
                    -- Fetch fresh in case new artifacts were created while browser is open
                    local fresh = self_ref:_getAvailableArtifacts()
                    if #fresh == 1 then
                        self_ref:_openArtifact(fresh[1])
                    elseif #fresh > 1 then
                        self_ref:_showOtherArtifacts(fresh)
                    end
                end,
            })
        else
            table.insert(items, {
                text = Constants.getEmojiText("📋", _("Other Artifacts") .. "…", enable_emoji),
                mandatory = tostring(#artifacts),
                callback = function()
                    -- Fetch fresh in case new artifacts were created while browser is open
                    local fresh = self_ref:_getAvailableArtifacts()
                    self_ref:_showOtherArtifacts(fresh)
                end,
            })
        end
    end

    return items
end

--- Display order for the carried list: the same reading order the category
--- menu uses (people, places, vocabulary, ideas), then name. Insertion order
--- is write order — seeds, folds and rebuilds each append — which is why a
--- late-linked character surfaced as "a sudden extra cast" at the bottom
--- (device round 27).
local DORMANT_CATEGORY_RANK = {
    characters = 1, key_figures = 1,
    locations = 2,
    lexicon = 3, terminology = 3, technical_terms = 3,
    core_concepts = 4, key_concepts = 4,
    referenced_works = 5,
    -- The analysis categories carry too (round 27 full inclusion) and sit
    -- after the identities: they are reading material, not entries waiting to
    -- wake, so they must not push the cast down the page
    themes = 6, arguments = 6, foundations = 6,
    methodology = 7, findings = 7, figures_data = 7,
}

--- The carried ledger as DISPLAY rows: everything it holds, in category then
--- name order, each keeping its raw ledger index for the edit ops. Nothing is
--- hidden (round 27 full inclusion) — insertion order is WRITE order, which is
--- the only reason this exists: a stub added by a later fold or a rebuild
--- carry landed at the bottom regardless of category ("a sudden extra cast").
--- @return table rows Array of { idx, stub, rank }
function XrayBrowser:_dormantRows()
    local ledger = self.xray_data and self.xray_data[XrayParser.DORMANT_KEY]
    local rows = {}
    if type(ledger) ~= "table" then return rows end
    for i, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            rows[#rows + 1] = { idx = i, stub = stub,
                rank = DORMANT_CATEGORY_RANK[stub.category or ""] or 9 }
        end
    end
    -- Name order ignores case, like the per-category pages (#116): a
    -- lowercase name sorts among the others, not after every capital
    table.sort(rows, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        local an, bn = a.stub.name:lower(), b.stub.name:lower()
        if an ~= bn then return an < bn end
        if a.stub.name ~= b.stub.name then return a.stub.name < b.stub.name end
        return a.idx < b.idx
    end)
    return rows
end

--- What names a carried entry's source book in a row of ONE category
--- (#116, B393): in a series the book's number ("Book 3"), short enough to
--- sit whole beside the role; otherwise the source title.
--- @return function label(stub) -> string text, boolean short
function XrayBrowser:_carriedSourceLabeler()
    return require("koassistant.books.book_groups").carriedSourceLabeler(self.metadata.book_file)
end

--- Menu rows for carried entries: the ONE row grammar every carried list
--- uses (#116, B393). The name on the left; in the grey column, `tagged`
--- lists the category tag and the source title (the mixed lists: all, other),
--- and a page of one category lists the role and the source.
--- Round 28 (#90 device report: "you barely have any space for the main
--- item"): the right column always goes through the measured fitter, so a
--- long (CJK) source title never swallows the carried entity's NAME.
--- @param rows table Array of { idx, stub } in display order
--- @param tagged boolean|nil
--- @return table items
function XrayBrowser:_carriedItems(rows, tagged)
    local self_ref = self
    local items = {}
    local src_label = not tagged and self:_carriedSourceLabeler() or nil
    local described = self:_describedRows()
    local XrayCard = described and require("koassistant.xray.xray_card")
    for i, r in ipairs(rows) do
        local captured_i, captured, display_i = r.idx, r.stub, i
        -- With a line of description under each name the role stands beside
        -- the name, as on this book's own rows, and the row's end keeps where
        -- the entry comes from (and its kind, on a list of several kinds)
        local function sourceWord()
            if tagged then
                local short_cat = CHAPTER_CATEGORY_SHORT[captured.category]
                local source = type(captured.source) == "string" and captured.source or ""
                if short_cat and source ~= "" then return short_cat .. " · " .. source end
                return short_cat or source
            end
            return (src_label(captured))
        end
        local function rightColumn()
            if tagged then
                local short_cat = CHAPTER_CATEGORY_SHORT[captured.category]
                -- The source title is what overflows, so fit THAT and keep the tag whole
                local tag = short_cat and (short_cat .. " · ") or ""
                return tag .. XrayBrowser.fitSourceTitle(captured.name, captured.source, tag)
            end
            local src, short = src_label(captured)
            local role = type(captured.role) == "string" and captured.role or ""
            if role == "" then
                return short and src or XrayBrowser.fitSourceTitle(captured.name, src)
            elseif src == "" then
                return XrayBrowser.fitSourceTitle(captured.name, role)
            elseif short then
                -- The book number stays whole; the role takes what is left
                local tail = " · " .. src
                local fitted = XrayBrowser.fitSourceTitle(captured.name, role, tail)
                return fitted ~= "" and (fitted .. tail) or src
            end
            return XrayBrowser.fitSourceTitle(captured.name, role .. " · " .. src)
        end
        -- The right column is fitted when the row is first SHOWN, not when
        -- the page is built: fitting lays text out three times or more per
        -- row, and a long series carries hundreds of rows into one category
        -- (a category page lists them by default). The Menu asks only for
        -- the rows of the page on screen.
        local row = {
            text = captured.name,
            callback = function()
                -- ◀/▶ walk the DISPLAYED rows (filtered + sorted); the ledger
                -- index rides along for the edit ops, which address the raw
                -- ledger
                self_ref:showDormantDetail(captured_i, captured,
                    { rows = rows, index = display_i })
            end,
        }
        if described then
            -- Worded when the row is drawn, as the right column is: only the
            -- page on screen is paid for
            row.list_row = {
                beside = type(captured.role) == "string" and captured.role or nil,
                right = sourceWord,
                detail = function(lines) return XrayCard.listLine(captured, captured.name, lines) end,
            }
        else
            local fitted
            row.mandatory_func = function()
                if fitted == nil then fitted = rightColumn() end
                return fitted
            end
            row.mandatory_dim = true
        end
        table.insert(items, row)
    end
    return items
end

--- Menu items for the whole carried list, category then name. Round 26
--- (device report: "the popup is very bad design"): the ledger renders as an
--- ordinary paginated browser page like every other entity list.
--- @return table items
function XrayBrowser:_buildDormantItems()
    return self:_carriedItems(self:_dormantRows(), true)
end

--- The carried list's category rows (#116, B393): "All" first, then one row
--- per category of this X-Ray that has carried entries, then "Other" for the
--- entries whose kind this X-Ray's type has no category for. nil when the
--- list holds a single kind (it then opens as one flat page, as before).
--- @return table|nil items, number total
function XrayBrowser:_buildCarriedRootItems()
    local self_ref = self
    local by_key, other, total = XrayParser.ledgerByCategory(self.xray_data)
    local kinds = #other > 0 and 1 or 0
    for _key in pairs(by_key) do kinds = kinds + 1 end
    if kinds < 2 then return nil, total end
    local enable_emoji = self.metadata.enable_emoji
    local items = { {
        text = _("All"),
        mandatory = tostring(total),
        separator = true,
        callback = function() self_ref:showDormantList({ flat = true }) end,
    } }
    for _idx, cat in ipairs(XrayParser.getCategories(self.xray_data)) do
        local rows = by_key[cat.key]
        if rows and #rows > 0 then
            local captured = cat
            table.insert(items, {
                text = Constants.getEmojiText(CATEGORY_EMOJIS[cat.key] or "", cat.label, enable_emoji),
                mandatory = tostring(#rows),
                callback = function() self_ref:showCarriedCategory(captured.key, captured.label) end,
            })
        end
    end
    if #other > 0 then
        table.insert(items, {
            text = _("Other"),
            mandatory = tostring(#other),
            callback = function() self_ref:showCarriedCategory(nil, _("Other")) end,
        })
    end
    return items, total
end

--- One category of the carried list (#116, B393): that kind's carried
--- entries in name order, the role and the source beside each. key nil = the
--- entries with no category in this X-Ray's type.
function XrayBrowser:showCarriedCategory(key, label)
    local self_ref = self
    local function build()
        local by_key, other = XrayParser.ledgerByCategory(self_ref.xray_data)
        local rows = key and by_key[key] or (not key and other) or {}
        if #rows == 0 then return nil end
        return T(_("%1 · %2"), label, carriedSectionTitle(self_ref.metadata.book_file, #rows)),
            self_ref:_carriedItems(rows, not key)
    end
    local title, items = build()
    if not items then return end
    self.location = nil
    self:navigateForward(title, items, nil, self:_displayFor(items))
    self.page = { gen = self._ledger_gen, rebuild = build }
end

--- Carried-entities list (series-identity round; Menu page since round 26):
--- every dormant ledger stub, one tap from the main category menu. Reading is
--- the primary use ("who might return?"); the per-stub detail offers the
--- manual actions. #116 (B393): a list holding several kinds opens on its
--- category rows (Cast, World, ... each with its count) so a reader can
--- filter by kind; opts.flat opens the whole list on one page (the "All" row,
--- and every landing that puts the list under an entry).
--- @param opts table|nil { flat = boolean }
function XrayBrowser:showDormantList(opts)
    local self_ref = self
    local file = self.metadata.book_file
    local function buildFlat()
        local items = self_ref:_buildDormantItems()
        if #items == 0 then return nil end
        return dormantListTitle(file, #items), items
    end
    -- The list's own tools lead its top page (B401), whichever shape it has
    local function buildRoot()
        local items, total = self_ref:_buildCarriedRootItems()
        local title
        if items then
            title = dormantListTitle(file, total)
        else
            title, items = buildFlat()
            if not items then return nil end
        end
        for i, row in ipairs(self_ref:_carriedToolRows()) do table.insert(items, i, row) end
        return title, items
    end
    local build = (opts and opts.flat) and buildFlat or buildRoot
    local title, items = build()
    if not items then return end
    -- A carried stub is not a live entity in THIS book, so there is no honest
    -- "→ Group" target from these pages
    self.location = nil
    self:navigateForward(title, items, nil, self:_displayFor(items))
    self.page = { gen = self._ledger_gen, rebuild = build }
end

--- What a carried entry's page says about it (XrayPage's blocks): the name
--- and role, its other names, the book it comes from, its description there,
--- and the lines earlier books left on it. The page adds its status line; the
--- review of likely matches shows two of these one above the other.
--- @return table blocks
local function carriedBlocks(stub, book_file)
    local role = type(stub.role) == "string" and stub.role ~= "" and stub.role or nil
    local blocks = { { kind = "name", text = stub.name, note = role,
        line = role and (stub.name .. " (" .. role .. ")") or stub.name } }
    local names = XrayParser.namesLine(stub)
    if names then blocks[#blocks + 1] = { kind = "quiet", text = names } end
    if type(stub.source) == "string" and stub.source ~= "" then
        blocks[#blocks + 1] = { kind = "quiet", text = T(_("Carried from: %1"), stub.source) }
    end
    if type(stub.description) == "string" and stub.description ~= "" then
        blocks[#blocks + 1] = { kind = "text", text = stub.description }
    end
    local lines = {}
    for _idx, b in ipairs(type(stub.background) == "table" and stub.background or {}) do
        if type(b) == "table" and type(b.text) == "string" and b.source then
            lines[#lines + 1] = { kind = "book", title = b.source, text = b.text, file = b.file }
        end
    end
    local _own, books = XrayPage.splitBooks(lines, nil,
        carriedFrom(book_file) == "earlier" and _("From earlier books:") or _("In other books:"))
    for _idx, block in ipairs(books) do blocks[#blocks + 1] = block end
    return blocks
end

--- The carried list's likely matches (B314), scanned once per state of the
--- list: the scan indexes every carried name and every entry name, and the
--- list's top page asks for the count each time it is drawn.
--- @return table pairs XrayDedup.findCarriedMatches output
function XrayBrowser:_carriedMatches()
    if not self:_carriedView() then return {} end
    local memo = self._match_memo
    if memo and memo.gen == self._ledger_gen and memo.data == self.xray_data then
        return memo.found
    end
    local never = require("koassistant.artifacts.action_cache").getNeverMergePairs(self.metadata.book_file)
    local found = require("koassistant.xray.xray_dedup").findCarriedMatches(self.xray_data, never)
    self._match_memo = { gen = self._ledger_gen, data = self.xray_data, found = found }
    return found
end

--- The carried list's own tools, above its rows (B401, picture doc 10.5):
--- the free review of likely matches, when the scan finds any, and the AI
--- merges between books. List-level only: linking one entry by hand is one
--- tap on its page, and a request for one entry is not worth sending.
--- @return table items
function XrayBrowser:_carriedToolRows()
    local self_ref = self
    local rows = {}
    local found = self:_carriedMatches()
    if #found > 0 then
        rows[#rows + 1] = {
            text = _("Possible matches"),
            mandatory = tostring(#found),
            callback = function() self_ref:showCarriedMatches() end,
        }
    end
    rows[#rows + 1] = {
        text = _("AI merge…"),
        separator = true,
        callback = function() self_ref:_showCarriedAiMerge() end,
    }
    return rows
end

--- The AI merges between books, from the carried list (B401): the same rows
--- the "Link and merge…" group has, so no second copy of a label or a flow.
function XrayBrowser:_showCarriedAiMerge()
    local dialog
    local rows = self:_mergeGroupRows(function() UIManager:close(dialog) end, true)
    if #rows == 0 then return end
    dialog = ButtonDialog:new{
        title = _("AI merge"),
        buttons = rows,
    }
    UIManager:show(dialog)
end

--- The review of likely matches (B314): the pairs the free carry left
--- unlinked because the names differ, one row each, those with an entry of
--- this book first. A tap opens the pair. Free: nothing is sent.
function XrayBrowser:showCarriedMatches()
    local self_ref = self
    local XrayDedup = require("koassistant.xray.xray_dedup")
    local function build()
        local found = self_ref:_carriedMatches()
        if #found == 0 then return nil end
        local n_entry = 0
        for _idx, pair in ipairs(found) do
            if pair.kind == "entry" then n_entry = n_entry + 1 end
        end
        local items = {}
        local last_kind
        for _idx, pair in ipairs(found) do
            if pair.kind ~= last_kind then
                last_kind = pair.kind
                if #items > 0 then items[#items].separator = true end
                items[#items + 1] = {
                    text = pair.kind == "entry" and T(_("With this book's entries (%1)"), n_entry)
                        or T(_("Between carried entries (%1)"), #found - n_entry),
                    bold = true,
                    callback = function() end,
                }
            end
            local captured = pair
            items[#items + 1] = {
                text = T(_("%1 ↔ %2"), pair.stub.name, pair.item_name or pair.other.name),
                mandatory = XrayDedup.reasonLabel(pair.reason),
                mandatory_dim = true,
                callback = function() self_ref:showCarriedMatch(captured) end,
            }
        end
        return T(_("Possible matches (%1)"), #found), items
    end
    local title, items = build()
    if not items then return end
    self.location = nil
    self:navigateForward(title, items)
    self.page = { gen = self._ledger_gen, rebuild = build }
end

--- One likely match (B314): both sides at a glance, then the reader's answer.
--- "Link" is the free link the carried entry's page offers (a carried row
--- into an entry of this book), or two carried rows becoming one. "Never"
--- goes on the book's never-merge list, the one the duplicate review keeps,
--- so it is undone there and every other matcher honors it; an entry that
--- took the row over in an earlier update gives back what came with it, and
--- the question says so (B580).
--- @param pair table One XrayDedup.findCarriedMatches pair
function XrayBrowser:showCarriedMatch(pair)
    local self_ref = self
    local XrayDedup = require("koassistant.xray.xray_dedup")
    local stub = pair.stub
    local other_name = pair.item_name or pair.other.name
    -- Asked of copies of the two alone: the view is not changed
    local took = false
    if pair.kind == "entry" then
        local function copy(t)
            local out = {}
            for k, v in pairs(t) do out[k] = v end
            return out
        end
        took = XrayParser.giveBack({ type = self.xray_data.type, [pair.cat_key] = { copy(pair.item) },
            [XrayParser.DORMANT_KEY] = { copy(stub) } }, { { stub.name, other_name } }) > 0
    end
    local function who(s)
        return type(s.source) == "string" and s.source ~= ""
            and T(_("carried from %1"), s.source) or _("carried")
    end
    local dialog
    local rows = {}
    -- Deciding needs the whole text: the title's snippets are cut short
    rows[#rows + 1] = {{
        text = _("Full descriptions…"),
        callback = function()
            local second = pair.kind == "entry"
                and XrayParser.formatItemDetail(pair.item, pair.cat_key)
                or XrayPage.text(carriedBlocks(pair.other, self.metadata.book_file))
            local title = T(_("%1 ↔ %2"), stub.name, other_name)
            UIManager:show(TextViewer:new{
                title = title,
                text = XrayPage.text(carriedBlocks(stub, self.metadata.book_file))
                    .. "\n\n――――――――\n\n" .. second,
                -- (the text is of two books: a request about words selected
                -- here takes the words alone)
                _koassistant_window = { kind = "viewer", title = title },
                justified = false,
            })
        end,
    }}
    local function link(label, apply_fn, done_text)
        rows[#rows + 1] = {{
            text = label,
            callback = function()
                UIManager:close(dialog)
                if self_ref:_commitDormantOp(apply_fn, done_text) then
                    self_ref:_refreshDormantPage()
                end
            end,
        }}
    end
    if pair.kind == "entry" then
        link(T(_("Link \"%1\" to \"%2\""), stub.name, other_name),
            function(data)
                return XrayParser.wakeStubInto(data, pair.stub_idx, stub.name, pair.cat_key, other_name,
                    XrayParser.whoIs(data, pair.cat_key, pair.item))
            end,
            T(_("Linked \"%1\" to \"%2\". Its carried history now shows there."), stub.name, other_name))
    else
        link(T(_("Link \"%1\" and \"%2\""), stub.name, other_name),
            function(data)
                return XrayParser.linkStubs(data, pair.stub_idx, stub.name, pair.other_idx, other_name)
            end,
            T(_("Linked \"%1\" and \"%2\". They are one carried entry now."), stub.name, other_name))
    end
    rows[#rows + 1] = {{
        text = _("Never suggest this pair"),
        callback = function()
            -- Over the pair, which stays up: Cancel lands back on it
            local text = T(_("Never suggest \"%1\" and \"%2\" as a match?\n\nThis is remembered for this book. To undo it, open \"%3\" and tap \"Never-merge pairs\"."),
                stub.name, other_name, require("koassistant.xray.xray_rows").dedupLabel())
            if took then
                text = text .. "\n\n" .. T(_("\"%1\" already has names or history from \"%2\". They are taken off again."),
                    other_name, stub.name)
            end
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = text,
                ok_text = _("Never suggest"),
                ok_callback = function()
                    UIManager:close(dialog)
                    local ActionCache = require("koassistant.artifacts.action_cache")
                    local file = self_ref.metadata.book_file
                    ActionCache.addNeverMergePair(file, stub.name, other_name)
                    local done_text = T(_("\"%1\" and \"%2\" will stay separate"), stub.name, other_name)
                    if not (took and self_ref:_commitDormantOp(function(data)
                            return XrayParser.giveBack(data, ActionCache.getNeverMergePairs(file)) > 0
                        end, done_text, true)) then
                        -- The list did not change, what the review shows did
                        self_ref._ledger_gen = (self_ref._ledger_gen or 0) + 1
                        UIManager:show(Notification:new{ text = done_text })
                    end
                    self_ref:_refreshDormantPage()
                end,
            })
        end,
    }}
    local kind_label = pair.cat_label or CHAPTER_CATEGORY_SHORT[stub.category or "characters"]
    local reason = XrayDedup.reasonLabel(pair.reason)
    local second_line = pair.kind == "entry"
        and T(_("%1 (%2): %3"), other_name, _("this book"), XrayDedup.snippet(pair.item))
        or T(_("%1 (%2): %3"), other_name, who(pair.other), XrayDedup.snippet(pair.other))
    dialog = ButtonDialog:new{
        title = (kind_label and T(_("%1: %2"), kind_label, reason) or reason) .. "\n\n"
            .. T(_("%1 (%2): %3"), stub.name, who(stub), XrayDedup.snippet(stub)) .. "\n\n"
            .. second_line,
        buttons = rows,
    }
    UIManager:show(dialog)
end

--- Repaint the page on screen after a carried-list edit (the root-only
--- refresh in _commitDormantOp cannot see it): the carried list, one of its
--- category pages, or a category page listing carried entries. Pops back out
--- when nothing is left on it, so the reader never stares at an empty list.
function XrayBrowser:_refreshDormantPage()
    if not self.menu then return end
    local page = self.page
    if not (page and page.rebuild) or page.gen == self._ledger_gen then return end
    local title, items = page.rebuild()
    if not items or #items == 0 then
        self:navigateBack()
        return
    end
    page.gen = self._ledger_gen
    self.current_title = title
    self.menu:switchItemTable(title, items, -1)
end

--- Repaint the page on screen after the carried-entries dial changed (#116):
--- the root's counts, or a category page gaining or losing its carried rows.
function XrayBrowser:_repaintCarried()
    if not self.menu then return end
    self._ledger_gen = (self._ledger_gen or 0) + 1
    if #self.nav_stack == 0 then
        self.menu:switchItemTable(self:buildMainTitle(), self:buildCategoryItems(), -1)
    else
        self:_refreshDormantPage()
    end
end

-- What a page's ← says: where it leads, in short
local function backText(name)
    if type(name) ~= "string" or name == "" then return "←" end
    if #name > 12 then
        name = require("koassistant.request.scope_resolver").utf8Head(name, 10):gsub("%s+$", "") .. "…"
    end
    return "← " .. name
end
XrayBrowser.backText = backText

--- One carried entity: its full history, and the manual actions — link to an
--- existing entry (reader-asserted identity, the zero-token fix for naming
--- drift the model missed), promote to a visible entry, or remove. A page as
--- an entry's own (showItemDetail).
--- @param nav_context table|nil { rows, index } for ◀/▶ within the list; source
---   = the page whose text named it, which ← leads back to (showItemDetail's)
--- @param place table|nil as showItemDetail's
function XrayBrowser:showDormantDetail(stub_idx, stub, nav_context, place)
    local self_ref = self
    -- (a way back may hand over the row from before the list was read again)
    local ledger = self.xray_data and self.xray_data[XrayParser.DORMANT_KEY]
    local now = type(ledger) == "table" and ledger[stub_idx]
    if type(now) == "table" and now.name == stub.name then stub = now end
    local blocks = carriedBlocks(stub, self.metadata.book_file)
    -- (what the page says of its place in this book closes it: content first)
    blocks[#blocks + 1] = { kind = "quiet",
        text = _("Not seen in this book yet. It is linked on its own when an update names it.") }

    local viewer
    local function afterClose(fn)
        return function()
            if viewer then viewer:onClose() end
            fn()
        end
    end
    -- S3 parity (maintainer 2026-09-02): the stub knows its source book, so
    -- when that book's X-Ray still holds the entity, open it there — the
    -- "→ Group" jump recipe (retire this browser, _pending_navigate_to,
    -- showCacheViewer). One memoized parse per source book.
    local open_row
    if type(stub.file) == "string" and stub.file ~= "" and self.metadata.plugin then
        local src = require("koassistant.artifacts.action_cache").parsedXrayFor(stub.file)
        if src then
            local names = { stub.name }
            if type(stub.aliases) == "table" then
                for _idx, a in ipairs(stub.aliases) do
                    if type(a) == "string" and a ~= "" then names[#names + 1] = a end
                end
            end
            local item, cat_key = XrayParser.findByIdentity(src.data, names, stub.category)
            if item then
                local src_title = src.title or stub.source
                open_row = { {
                    text = T(_("Open in %1's X-Ray"), src_title),
                    callback = afterClose(function()
                        if self_ref.menu then UIManager:close(self_ref.menu) end
                        XrayBrowser._pending_navigate_to = {
                            category_key = cat_key,
                            item_name = XrayParser.getItemName(item, cat_key),
                            item_aliases = XrayParser.otherNames(item),
                            book_file = stub.file,
                            fallback = true,
                        }
                        -- Q16: the up-arrow at the other X-Ray's root comes
                        -- back to this book's X-Ray
                        XrayBrowser._pending_return_to = {
                            target = stub.file,
                            book_file = self_ref.metadata.book_file,
                            title = self_ref.metadata.title,
                        }
                        self_ref.metadata.plugin:showCacheViewer({ name = _("X-Ray"),
                            key = "_xray_cache", data = src.entry,
                            book_title = src_title, file = stub.file })
                    end),
                } }
            end
        end
    end
    local buttons_rows = {
        {
            {
                text = _("Link to an entry of this book…"),
                callback = afterClose(function()
                    self_ref:showDormantLinkPicker(stub_idx, stub)
                end),
            },
        },
        {
            {
                text = _("Add as a new entry"),
                callback = afterClose(function()
                    -- Round 27 (maintainer: "could easily be done by accident
                    -- and there is no way back"): confirm, and name the way
                    -- back so it is not a one-way door
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = T(_("Add \"%1\" to this book's X-Ray as a new entry?\nIt stops being listed as carried. Its entry page offers \"Move back to carried list\"."), stub.name),
                        ok_text = _("Add"),
                        ok_callback = function()
                            if self_ref:_commitDormantOp(
                                function(data) return XrayParser.promoteStub(data, stub_idx, stub.name) end,
                                T(_("\"%1\" added to the X-Ray."), stub.name)) then
                                -- B400: remembered, so the next checkpoint
                                -- install or rebuild keeps it an entry
                                require("koassistant.artifacts.action_cache").addPromotedStub(
                                    self_ref.metadata.book_file, stub.name)
                                self_ref:_refreshDormantPage()
                            end
                        end,
                    })
                end),
            },
            {
                text = _("Remove"),
                callback = afterClose(function()
                    if self_ref:_commitDormantOp(
                        function(data) return XrayParser.removeStub(data, stub_idx, stub.name) ~= nil end,
                        T(_("\"%1\" removed from the carried list."), stub.name)) then
                        -- S4 tombstone: the automatic seed and checkpoint
                        -- installs must not bring it back
                        require("koassistant.artifacts.action_cache").addRemovedStub(
                            self_ref.metadata.book_file, stub.name)
                        self_ref:_refreshDormantPage()
                    end
                end),
            },
        },
    }
    if open_row then table.insert(buttons_rows, 1, open_row) end
    -- The last row mirrors showItemDetail's: ← first (back to the page whose
    -- text named it, or to the list this page was opened from: the carried
    -- list, one of its category pages, a category page listing carried
    -- entries, the search results; the page is an overlay on that list, so
    -- closing it is the way back), then prev/next within the list
    local back_to = nav_context and nav_context.source
    local nav_row = { {
        text = back_to and backText(back_to.breadcrumb or back_to.title) or "←",
        callback = afterClose(function()
            if back_to then self_ref:_goBack(back_to) end
        end),
    } }
    local rows = nav_context and nav_context.rows
    local go_prev, go_next
    if rows and #rows > 1 then
        local idx = nav_context.index
        local function jump(i)
            return afterClose(function()
                self_ref:showDormantDetail(rows[i].idx, rows[i].stub, { rows = rows, index = i })
            end)
        end
        go_prev, go_next = jump(idx > 1 and idx - 1 or #rows), jump(idx < #rows and idx + 1 or 1)
        table.insert(nav_row, { text = "◀", callback = go_prev })
        table.insert(nav_row, { text = "▶", callback = go_next })
    end
    table.insert(buttons_rows, nav_row)

    self:_showPage{
        title = XrayBrowser.pageTitle(_("Carried entries"), nav_context and nav_context.index, rows and #rows),
        blocks = blocks,
        buttons = buttons_rows,
        prev = go_prev, next = go_next,
        place = place,
        -- The names in its text lead to this book's entries and to the other
        -- carried ones, its own to nobody (who goes by one of them here is
        -- somebody else)
        names = self:_namesIn(stub),
        on_name = function(name, box)
            self_ref:_openName(name, box, function(hit)
                local here = { stub_idx = stub_idx, item = stub, title = stub.name,
                    nav_context = nav_context, place = viewer:capturePlace() }
                viewer:onClose()
                self_ref:_showHit(hit, here)
            end)
        end,
        -- (another book's data: no text of it goes with a chat about words
        -- selected here, as from the card of such an entry)
        describe = function()
            return { kind = "xray", entry = {
                name = stub.name, category = XrayParser.categoryLabel(self_ref.xray_data, stub.category),
                elsewhere = true,
            } }
        end,
        on_open = function(window) viewer = window end,
    }
end

--- Same-category picker for the manual link: "this carried entity IS that
--- existing entry". Round 26: a browser Menu page (a real Cast list runs well
--- past what a button stack can show), with a name filter above 20 entries.
--- @param filter string|nil Case-insensitive substring filter
function XrayBrowser:showDormantLinkPicker(stub_idx, stub, filter)
    local self_ref = self
    local cat_key = stub.category
    local cat_label, cat_items
    for _idx, cat in ipairs(XrayParser.getCategories(self.xray_data)) do
        if cat.key == cat_key then
            cat_label, cat_items = cat.label, cat.items
            break
        end
    end
    if type(cat_items) ~= "table" or #cat_items == 0 then
        UIManager:show(InfoMessage:new{
            text = _("This book's X-Ray has no entries in that category yet."),
            timeout = 4,
        })
        return
    end
    local items = {}
    if #cat_items >= 20 then
        table.insert(items, {
            text = filter and T(_("Filter: \"%1\" (tap to change)"), filter) or _("Find by name…"),
            bold = true,
            separator = true,
            callback = function()
                local input
                input = InputDialog:new{
                    title = _("Find by name"),
                    input = filter or "",
                    buttons = {{
                        { text = _("Cancel"), callback = function() UIManager:close(input) end },
                        {
                            text = _("Filter"),
                            is_enter_default = true,
                            callback = function()
                                local q = input:getInputText()
                                UIManager:close(input)
                                self_ref:navigateBack()
                                self_ref:showDormantLinkPicker(stub_idx, stub,
                                    (q ~= "" and q) or nil)
                            end,
                        },
                    }},
                }
                UIManager:show(input)
                input:onShowKeyboard()
            end,
        })
    end
    local needle = filter and filter:lower() or nil
    local described = self:_describedRows()
    for _idx, item in ipairs(cat_items) do
        local name = XrayParser.getItemName(item, cat_key)
        if type(name) == "string" and name ~= ""
            and (not needle or name:lower():find(needle, 1, true)) then
            local captured = name
            local ActionCache = require("koassistant.artifacts.action_cache")
            local file = self.metadata.book_file
            -- An entry's row as its category lists it, with its first other
            -- name at the row's end: what tells two entries apart
            local first_alias = (type(item.aliases) == "table" and item.aliases[1]) or nil
            local row = XrayBrowser.resultRow({
                name = captured, item = item, category_key = cat_key,
                label = type(first_alias) == "string" and first_alias or nil,
                names_label = first_alias,
            }, described)
            row.callback = function()
                -- The reader's last word: an earlier Never for the two goes
                local kept_apart = ActionCache.neverPairsBetween(file, self_ref.xray_data, { stub.name }, { captured })
                if self_ref:_commitDormantOp(
                    function(data)
                        return XrayParser.wakeStubInto(data, stub_idx, stub.name, cat_key, captured,
                            XrayParser.whoIs(data, cat_key, item))
                    end,
                    T(_("Linked \"%1\" to \"%2\". Its carried history now shows there."),
                        stub.name, captured)) then
                    ActionCache.removeNeverMergePairs(file, kept_apart)
                    -- Pop the picker; the list underneath re-reads the ledger
                    self_ref:navigateBack()
                    self_ref:_refreshDormantPage()
                end
            end
            table.insert(items, row)
        end
    end
    self.location = nil
    self:navigateForward(T(_("%1 is which %2 entry?"), stub.name,
        cat_label or _("existing")), items, nil, self:_displayFor(items))
end

--- Land a group jump as close to the reader's previous position as this book
--- allows (round 25 — "open the other X-Ray where you are now, or one level up
--- if that entry doesn't exist"). Ladder, most specific first:
---   1. the same entity, matched by name OR alias in ANY category (volumes
---      rename and re-classify recurring figures) → its detail, with the
---      owning category pushed underneath so Back lands there;
---   2. the entity carried but not yet appeared here → its carried-entity
---      detail, with the carried list pushed underneath (the ledger IS this
---      book's honest answer, and it says so);
---   3. the same category → its item list;
---   4. neither → the root, untouched.
--- @param navigate_to table { category_key, item_name, item_aliases }
function XrayBrowser:_applyPendingLocation(navigate_to)
    local names = {}
    if navigate_to.item_name then names[#names + 1] = navigate_to.item_name end
    if type(navigate_to.item_aliases) == "table" then
        for _idx, a in ipairs(navigate_to.item_aliases) do names[#names + 1] = a end
    end
    local categories = XrayParser.getCategories(self.xray_data)
    local function categoryByKey(key)
        for _idx, cat in ipairs(categories) do
            if cat.key == key then return cat end
        end
        return nil
    end
    if #names > 0 then
        local item, cat_key, idx = XrayParser.findByIdentity(
            self.xray_data, names, navigate_to.category_key)
        if item then
            local cat = categoryByKey(cat_key)
            if cat then self:showCategoryItems(cat) end
            self:showItemDetail(item, cat_key, XrayParser.getItemName(item, cat_key), nil, {
                items = cat and cat.items,
                index = idx,
                category_key = cat_key,
                category_label = cat and cat.label,
            })
            return
        end
        local stub, stub_idx = XrayParser.findDormantByIdentity(self.xray_data, names)
        if stub then
            -- Push the carried list underneath so Back lands there, exactly as
            -- the live-entity branch above pushes its category (round 26).
            -- The ◀/▶ context is the DISPLAY order, so locate this stub in it.
            self:showDormantList({ flat = true })
            local rows = self:_dormantRows()
            local display_i
            for i, r in ipairs(rows) do
                if r.idx == stub_idx then display_i = i break end
            end
            self:showDormantDetail(stub_idx, stub,
                display_i and { rows = rows, index = display_i } or nil)
            return
        end
    end
    local cat = navigate_to.category_key and categoryByKey(navigate_to.category_key)
    if cat and type(cat.items) == "table" and #cat.items > 0 then
        if cat.key == "current_state" or cat.key == "current_position"
            or cat.key == "reader_engagement" or cat.key == "conclusion" then
            self:showItemDetail(cat.items[1], cat.key, cat.label)
        else
            self:showCategoryItems(cat)
        end
    end
end

--- The book's X-Ray was written (B986): a checkpoint installed, an update or
--- a build that ended behind the page, an edit made in another window. The
--- browser that is open on that book reads it again at the next tick: once
--- for all the writes of one step, and not at all when whoever wrote has read
--- it again by then, as the browser's own edits do (reloadLiveMain,
--- _commitDormantOp). The cache calls this at every write of a book's X-Ray
--- (ActionCache.on_xray_edited, set in main.lua), so no writer has to know
--- that a browser may be open. Safe no-op when no browser is open, another
--- book's is, or the view is a section's or an earlier version's.
--- @param file string the book whose X-Ray changed
function XrayBrowser:liveChanged(file)
    if not (self.menu and self.metadata and self.metadata.book_file == file) then return end
    if self.scope or self.metadata.checkpoint then return end
    local token = {}
    self._reload_token = token
    local self_ref = self
    UIManager:nextTick(function()
        if self_ref._reload_token ~= token then return end
        self_ref:reloadLiveMain(file)
    end)
end

--- Re-read the live main X-Ray from disk into the OPEN browser: whatever
--- rewrites a book's X-Ray (a merge, an update, an edit in another window)
--- does it underneath a view that holds what it read when it was opened. The
--- view is refreshed in place, never closed out from under the reader.
--- Section and archived views never touch live truth. Safe no-op when no
--- browser is open or another book's is.
---
--- The page that is open stays as it is (a list, an entry's page): the first
--- page is built anew where the reader goes back to it (navigateBack), and
--- whatever is opened from then on is read from the new X-Ray (_currentEntry
--- finds an old row's entry in it by its name). What the reader started from
--- the X-Ray itself draws that page anew as well (redrawLive).
--- @param file string Book path whose live X-Ray changed
--- @return boolean refreshed
function XrayBrowser:reloadLiveMain(file)
    require("koassistant.core.logger").dbg("KOAssistant XrayBrowser: reloadLiveMain", file)
    if not (self.menu and self.metadata and self.metadata.book_file == file) then return false end
    if self.scope or self.metadata.checkpoint then return false end
    -- (this read answers a write that liveChanged still waits to read)
    self._reload_token = nil
    local ActionCache = require("koassistant.artifacts.action_cache")
    local entry = ActionCache.getXrayCache(file)
    if not (entry and entry.result and XrayParser.isJSON(entry.result)) then return false end
    local data = XrayParser.parse(entry.result)
    if not data or data.error then return false end
    local user_aliases = ActionCache.matchOverlay(file)
    if next(user_aliases) then
        XrayParser.mergeUserAliases(data, user_aliases)
    end
    self.xray_data = data
    self._ledger_gen = (self._ledger_gen or 0) + 1
    -- The view is THIS entry's from here on (B986): its reach and time (the
    -- title; which version it is; whether it is an imported story guide's
    -- live view, B840), its stamps (what a chat about an entry may send), its
    -- merges and the lines of Info. The plugin words them, as it did when the
    -- view was opened: a fact taken in one of the two places only would stay
    -- the X-Ray's from before
    local plugin = self.metadata.plugin
    if plugin and plugin._xrayBrowserFacts then
        plugin:_xrayBrowserFacts(entry, self.metadata)
    end
    -- The first page says how far the X-Ray reaches and what it holds. With
    -- the reader on it, it is drawn again now. Behind a list or an entry's
    -- page nothing is built here: navigateBack builds the first page anew
    -- where the reader reaches it, from the data and the facts taken above
    -- (of the page kept for the way back only the title is used again)
    if #self.nav_stack == 0 then
        local title = self:buildMainTitle()
        self.current_title = title
        self.menu:switchItemTable(title, self:buildCategoryItems(), -1)
    else
        self.nav_stack[1].title = self:buildMainTitle()
    end
    return true
end

--- The book's X-Ray was rewritten by what the reader started from it (an AI
--- merge, two entries merged): read again, and the page on screen drawn anew
--- with it, where they are: the first page, a list, an entry's page (the list,
--- when the merge took that entry away). A write that comes by itself leaves
--- that page alone (liveChanged).
--- @param file string the book whose X-Ray changed
--- @return boolean false when no browser shows this book's own X-Ray
function XrayBrowser:redrawLive(file)
    if not self:reloadLiveMain(file) then return false end
    -- (closing the page gives the browser its list's place back)
    local shown, at = self:_shownDetail(), self.location
    if shown and at and at.item_name then
        self:_dismissDetail(shown)
        self:_rebuildToDetail(at.category_key, at.item_name, at.item_id)
    else
        self:_refreshDormantPage()
    end
    return true
end

--- One dormant-ledger edit against DISK truth (dedup's commit pattern):
--- Returns true only when the write landed (callers repaint on that).
--- fresh parse → apply → re-encode → commitXray (pre-op version ring-archived
--- once per browser session) → refresh the open root menu.
--- @param nothing_ok boolean|nil True: an edit that finds nothing to change is
---   no failure, and nothing is said about it
function XrayBrowser:_commitDormantOp(apply_fn, success_text, nothing_ok)
    -- S1 (ref #90): the parse/apply/serialize/commit middle now lives in
    -- WriteBack.editLiveXray (shared with the alias-on-stub write from the
    -- lookup surfaces); this wrapper keeps the browser's UI messages and
    -- session state.
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local plugin_ref = self.metadata.plugin
    local ok, err, data = WriteBack.editLiveXray(self.metadata.book_file, apply_fn, {
        limit = self._dormant_archived and 0 or nil,
        features = (self.metadata.configuration and self.metadata.configuration.features) or {},
        refresh_fn = function()
            if plugin_ref then
                plugin_ref._file_dialog_row_cache = { file = nil, rows = nil }
            end
        end,
    })
    if not ok then
        if nothing_ok and err == "stale" then return false end
        local msgs = {
            no_xray = _("No main X-Ray found on disk."),
            parse = _("The stored X-Ray could not be parsed."),
            stale = _("The carried list changed on disk. Reopen it and try again."),
            serialize = _("Failed to serialize the updated X-Ray."),
            commit = _("Could not save the X-Ray."),
        }
        UIManager:show(InfoMessage:new{ text = msgs[err] or msgs.commit, timeout = 4 })
        return false
    end
    self._dormant_archived = true
    -- The view keeps the reader's own aliases (the fresh parse holds none):
    -- entry pages show them, search finds by them, and the review of likely
    -- matches reads them
    local user_aliases = require("koassistant.artifacts.action_cache").matchOverlay(self.metadata.book_file)
    if next(user_aliases) then
        XrayParser.mergeUserAliases(data, user_aliases)
    end
    self.xray_data = data
    -- (the view holds what was just written: nothing is left for liveChanged to read)
    self._reload_token = nil
    -- Pages that list carried entries rebuild when they are next shown
    self._ledger_gen = (self._ledger_gen or 0) + 1
    UIManager:show(Notification:new{ text = success_text })
    -- Root repaint: the carried count changed, possibly a category count too.
    -- Deeper pages (the carried list) repaint via _refreshDormantPage — the
    -- caller does it, since only it knows which page is on screen.
    if self.menu and #self.nav_stack == 0 then
        self.menu:switchItemTable(self:buildMainTitle(), self:buildCategoryItems(), -1)
    end
    return true
end

--- Navigate forward: push current state and switch to new items
--- @param title string New menu title
--- @param items table New menu items
function XrayBrowser:navigateForward(title, items, focus_idx, display)
    if not self.menu then return end

    -- Save current state (incl. display params, so a level that flips the
    -- menu to multiline — the mention list — restores cleanly on back)
    table.insert(self.nav_stack, {
        title = self.current_title,
        items = self.menu.item_table,
        location = self.location,
        -- What the page being left is, when it lists carried entries (#116):
        -- { gen, rebuild, location }. The new page sets its own after this.
        page = self.page,
        -- The page of the list the reader stood on: going back shows it again
        menu_page = self.menu.page,
        display = {
            single_line = self.menu.single_line,
            multilines_forced = self.menu.multilines_forced,
            items_max_lines = self.menu.items_max_lines,
            state_w = self.menu.state_w,
            with_dots = self.menu.with_dots,
            align_baselines = self.menu.align_baselines,
            line_color = self.menu.line_color,
            items_per_page = self.menu.items_per_page,
            items_font_size = self.menu.items_font_size,
            items_mandatory_font_size = self.menu.items_mandatory_font_size,
            lines_page = self._lines_page,
            screen_h = self.menu.screen_h,
        },
    })
    self.current_title = title
    self.page = nil
    if not display then
        -- A page that states no display keeps the look of the page it opens
        -- from, but never the row count of a page of described rows
        self:_plainRows()
    end
    if display then
        -- Protocol: a display-passing level states everything it needs;
        -- unstated fields drop to the Menu class defaults (nil clears the
        -- instance field), so one level's styling never leaks into the next.
        -- Exception: the row METRICS drop to the browser's constructed
        -- values instead — Menu's own fallback for a nil items_per_page is
        -- the user's global setting, not our look. switchItemTable with a
        -- new table always re-runs _recalculateDimen, which re-reads them.
        local base = self._base_metrics or {}
        self.menu.single_line = display.single_line
        self.menu.multilines_forced = display.multilines_forced
        self.menu.items_max_lines = display.items_max_lines
        self.menu.state_w = display.state_w
        self.menu.with_dots = display.with_dots
        self.menu.align_baselines = display.align_baselines
        self.menu.line_color = display.line_color
        self.menu.items_per_page = display.items_per_page or base.items_per_page
        self.menu.items_font_size = display.items_font_size or base.items_font_size
        self.menu.items_mandatory_font_size = display.items_mandatory_font_size
            or base.items_mandatory_font_size
        -- Metrics must be LIVE before switchItemTable computes the focus
        -- page: getPageNumber divides by self.perpage, which only updates
        -- inside updateItems' recalc — AFTER the page pick. With the stale
        -- divisor the result then clamps to the new page count (device
        -- round 8: the appearances tree opened on its LAST page, current
        -- chapter off-screen).
        if self.menu._recalculateDimen then
            self.menu:_recalculateDimen()
        end
        self._lines_page = display.lines_page or nil
    end

    -- Add to paths so back arrow becomes enabled via updatePageInfo
    table.insert(self.menu.paths, true)
    self:_switchMenuItems(title, items, focus_idx)
end

--- switchItemTable with a fresh multiline page map. Menu:switchItemTable
--- computes the focus page from `page_items` BEFORE recalculating them —
--- on a menu born single-line the map is nil (device crash: menu.lua
--- getPageNumber "bad argument #1 to 'ipairs'" entering the appearances
--- tree with a focus index), and on a re-entered multiline level it is the
--- OUTGOING table's stale map. Pre-build it for the new table whenever the
--- items_max_lines machinery is active and a focus target is given.
function XrayBrowser:_switchMenuItems(title, items, focus_idx)
    if focus_idx and self.menu.items_max_lines and self.menu.setupItemHeights then
        self.menu.item_table = items
        self.menu:setupItemHeights()
    end
    self.menu:switchItemTable(title, items, focus_idx)
end

--- Navigate back: pop state and restore, or close if at root
function XrayBrowser:navigateBack()
    if not self.menu then return end

    if #self.nav_stack == 0 then
        -- At root level — up to the book page when seeded (book page round;
        -- live views sit one level below it), else close
        local meta = self.metadata
        local ui = self.ui
        UIManager:close(self.menu)
        if self._return_to and meta and meta.plugin then
            local rt = self._return_to
            local entry = require("koassistant.artifacts.action_cache").getXrayCache(rt.book_file)
            if entry and entry.result then
                if rt.location and (rt.location.category_key or rt.location.item_name) then
                    XrayBrowser._pending_navigate_to = {
                        category_key = rt.location.category_key,
                        item_name = rt.location.item_name,
                        item_aliases = rt.location.item_aliases,
                        book_file = rt.book_file,
                        fallback = true,
                    }
                end
                meta.plugin:showCacheViewer({ name = _("X-Ray"), key = "_xray_cache",
                    data = entry, book_title = rt.title, file = rt.book_file })
                return
            end
        end
        if self._level_up and meta then
            require("koassistant.books.book_page").show({
                file = meta.book_file,
                plugin = meta.plugin,
                ui = ui,
                title = meta.title,
                author = meta.book_author,
                enable_emoji = meta.enable_emoji,
            })
        end
        return
    end

    local prev = table.remove(self.nav_stack)
    self.current_title = prev.title
    -- The group jump follows the reader back out (round 25)
    self.location = prev.location
    self.page = prev.page
    if prev.page and prev.page.location then self.location = prev.page.location end
    -- Restore the display params saved at push time (multiline levels,
    -- the appearances tree's state column / dots / hidden dividers)
    if prev.display then
        self.menu.single_line = prev.display.single_line
        self.menu.multilines_forced = prev.display.multilines_forced
        self.menu.items_max_lines = prev.display.items_max_lines
        self.menu.state_w = prev.display.state_w
        self.menu.with_dots = prev.display.with_dots
        self.menu.align_baselines = prev.display.align_baselines
        self.menu.line_color = prev.display.line_color
        self.menu.items_per_page = prev.display.items_per_page
        self.menu.items_font_size = prev.display.items_font_size
        self.menu.items_mandatory_font_size = prev.display.items_mandatory_font_size
        self._lines_page = prev.display.lines_page
        -- The screen was turned since the page was left: another number of
        -- rows, and another page for the row that topped it
        if self._lines_page and prev.display.screen_h ~= self.menu.screen_h then
            self.menu:_recalculateDimen()
            local rows = self:_linesPerPage()
            if rows and prev.display.items_per_page then
                prev.menu_page = math.ceil((((prev.menu_page or 1) - 1) * prev.display.items_per_page + 1) / rows)
                self.menu.items_per_page = rows
            end
        end
    end
    -- The list comes back on the page it was left on. The number was counted
    -- in that list's own rows (the display above is restored first), -1 makes
    -- KOReader's Menu keep it, and its layout clamps a page past the end (a
    -- carried list rebuilt shorter). With no number the Menu shows page 1.
    self.menu.page = prev.menu_page or 1

    -- Remove from paths so back arrow disables when we reach root
    table.remove(self.menu.paths)
    if #self.nav_stack == 0 then
        self.location = nil
        self.page = nil
        -- Back at root — rebuild to reflect any new artifacts (wiki, pins)
        local fresh_items = self:buildCategoryItems()
        self.menu:switchItemTable(self:buildMainTitle(), fresh_items, -1)
    else
        local title, items = prev.title, prev.items
        -- A page listing carried entries is rebuilt when the carried list
        -- changed while a deeper page was open (#116); with nothing left on
        -- it, keep going back
        if prev.page and prev.page.rebuild and prev.page.gen ~= self._ledger_gen then
            local fresh_title, fresh = prev.page.rebuild()
            if not fresh or #fresh == 0 then
                self.menu:switchItemTable(title, items)
                return self:navigateBack()
            end
            title, items = fresh_title, fresh
            prev.page.gen = self._ledger_gen
            self.current_title = title
        end
        self.menu:switchItemTable(title, items, -1)
    end

    -- Reopen the entry's page when the page being left was opened from one
    -- (Chapter Appearances, the list of an entry's connections)
    if prev.reopen_detail then
        local d = prev.reopen_detail
        local nav_ctx = d.nav_context
        -- Reconstruct nav_context if not provided (e.g. search return flow)
        if not nav_ctx and self.xray_data and self.xray_data[d.category_key] then
            local cat_items = self.xray_data[d.category_key]
            for idx, cat_item in ipairs(cat_items) do
                if cat_item == d.item then
                    nav_ctx = { items = cat_items, index = idx, category_key = d.category_key }
                    break
                end
            end
        end
        self:showItemDetail(d.item, d.category_key, d.title, d.source, nav_ctx, d.place)
    end
end

--- A list row of one of this book's entries, in every list: a tap opens the
--- entry's page, a long press its menu (the list's onMenuHold reads
--- `entry_ref`, XrayBrowser:_showEntryMenu). Both are told the same entry in
--- the same words, so a row never opens one thing and holds another.
--- @param self_ref table the browser
--- @param row table the row so far (its text, its second line), written to
--- @param nav_context table the list the page's arrows walk
--- @return table the row
local function entryRow(self_ref, row, item, category_key, name, nav_context)
    row.entry_ref = { item = item, category_key = category_key, title = name,
        nav_context = nav_context }
    row.callback = function()
        self_ref:showItemDetail(item, category_key, name, nil, nav_context)
    end
    return row
end

--- Title and rows of a category page: this book's own entries in the order
--- the model wrote them and, with the carried-entries dial on (#116, B393),
--- a header row and that category's carried entries in name order.
--- @param category table {key, label, items}
--- @return string title, table items
function XrayBrowser:_categoryPage(category)
    local Font = require("ui/font")
    local Size = require("ui/size")

    local items = {}
    local self_ref = self

    -- Widths + faces for the shared mandatory fitter (measured per candidate,
    -- so no reference-glyph estimate is needed any more)
    local content_width = Screen:getWidth() - 2 * (Size.padding.fullscreen or 0)
    local text_face = Font:getFace("smallinfofont", 18)
    local mandatory_face = Font:getFace("infont", 14)
    local padding = Screen:scaleBySize(10)

    -- Event-based categories: guarantee minimum mandatory (chapter label) width
    local is_event_category = category.key == "timeline" or category.key == "argument_development"
    -- A line of description under each name (B906), or the names alone
    local described = self:_describedRows()
    local XrayCard = described and require("koassistant.xray.xray_card")

    for _idx, item in ipairs(category.items) do
        local name = XrayParser.getItemName(item, category.key)
        local secondary = XrayParser.getItemSecondary(item, category.key)

        -- Section X-Rays: strip scope label prefix from chapter references.
        -- e.g., "Part 1, Chapter 3" → "Chapter 3" (scope label is already in the title)
        -- AI text is free-form, so we try multiple strategies:
        -- 1. Exact scope label prefix ("88. Al-Ghashiyah — سورة الغاشية" → match)
        -- 2. Scope label without leading numbering ("Al-Ghashiyah — سورة الغاشية" → match)
        -- 3. First significant name from scope label ("Al-Ghashiyah" → match)
        if secondary ~= "" and self.scope and self.scope.label then
            local lower_secondary = secondary:lower()
            -- Build candidate prefixes from scope label, most specific first
            local candidates = { self.scope.label }
            -- Strip leading number + punctuation: "88. Al-Ghashiyah..." → "Al-Ghashiyah..."
            local without_number = self.scope.label:gsub("^%d+[%.%)%s:%-–—]+%s*", "")
            if without_number ~= self.scope.label and without_number ~= "" then
                table.insert(candidates, without_number)
            end
            -- First segment before separator (—, -, :): "Al-Ghashiyah — سورة..." → "Al-Ghashiyah"
            for _ci, candidate in ipairs({self.scope.label, without_number}) do
                local first_seg = candidate:match("^(.-)%s*[—–:]+%s")
                if first_seg and first_seg ~= "" and first_seg ~= candidate then
                    table.insert(candidates, first_seg)
                end
            end
            for _ci, candidate in ipairs(candidates) do
                local lower_candidate = candidate:lower()
                if lower_secondary:sub(1, #lower_candidate) == lower_candidate then
                    local rest = secondary:sub(#lower_candidate + 1)
                    rest = rest:gsub("^[%s,;:%-–—>]+%s*", "")
                    if rest ~= "" then
                        secondary = rest
                        break
                    end
                end
            end
        end

        local captured_item = item
        local row = entryRow(self_ref, { text = name }, captured_item, category.key, name, {
            items = category.items,
            index = _idx,
            category_key = category.key,
            category_label = category.label,
        })
        if described then
            -- The name in bold; a person's or a work's role beside it, an
            -- event's chapter at the row's end; under them the start of the
            -- entry's text, worded when the row is drawn
            row.list_row = {
                beside = not is_event_category and secondary ~= "" and secondary or nil,
                right = is_event_category and secondary ~= "" and secondary or nil,
                detail = function(lines) return XrayCard.listLine(captured_item, name, lines) end,
            }
        else
            -- Fit mandatory (role / chapter label) beside the name. Round 28: the
            -- shared measured, UTF-8-safe fitter replaces the byte-counting math
            -- (which mis-sized every non-latin label and could cut mid-glyph).
            -- Event categories keep a higher minimum so chapter labels aren't
            -- squashed to 2-3 chars.
            if secondary ~= "" then
                secondary = fitMandatory(name, secondary, {
                    content_width = content_width,
                    text_face = text_face,
                    mandatory_face = mandatory_face,
                    padding = padding,
                    min_chars = is_event_category and 15 or 5,
                    -- Event rows are ABOUT their chapter label — let it take more
                    max_share = is_event_category and 0.5 or nil,
                })
            end
            row.mandatory = secondary
            row.mandatory_dim = true
        end
        table.insert(items, row)
    end

    local title = category.label .. " (" .. #category.items .. ")"
    -- #116 (B393): the carried entries of this category, after this book's
    -- own. They stay carried entries (their page offers the manual actions
    -- and says they have not appeared in this book yet); only the listing
    -- changes.
    if self:_carriedInCategories() then
        local carried = (XrayParser.ledgerByCategory(self.xray_data))[category.key]
        if carried and #carried > 0 then
            if #items > 0 then items[#items].separator = true end
            table.insert(items, XrayBrowser.headingRow(
                carriedSectionTitle(self.metadata.book_file, #carried), described))
            for _idx, row in ipairs(self:_carriedItems(carried)) do
                table.insert(items, row)
            end
            title = T(_("%1 (%2 + %3)"), category.label, #category.items, #carried)
        end
    end
    return title, items
end

--- Show items within a category (navigates forward)
--- @param category table {key, label, items}
function XrayBrowser:showCategoryItems(category)
    local self_ref = self
    local title, items = self:_categoryPage(category)

    -- Where the reader is now, in machine-readable form (round 25): the group
    -- row carries this to the next book's X-Ray so the jump lands in the same
    -- place instead of at its root
    local location = { category_key = category.key, category_label = category.label }
    self.location = location

    self:navigateForward(title, items, nil, self:_displayFor(items))
    -- A page that can list carried entries rebuilds after a carried-list edit
    -- (the entry moved to this book's own rows, or left)
    if self:_carriedView() then
        local key = category.key
        self.page = {
            gen = self._ledger_gen,
            location = location,
            rebuild = function()
                for _idx, cat in ipairs(XrayParser.getCategories(self_ref.xray_data)) do
                    if cat.key == key then return self_ref:_categoryPage(cat) end
                end
                return nil
            end,
        }
    end
end

--- An entry's connections as a list in a popup: over the entry's page, or
--- over the list its row was held in. What is under it stays as it is, and so
--- does the browser's own stack of pages. A row is the entry it leads to in
--- bold and, under it, what ties the two (how that entry reads, when the
--- X-Ray says no more than its name); a long press shows that line whole.
--- The entry's own links come first; the entries that name it without being
--- named by it follow under a heading, each with the link as THAT entry
--- writes it. A tap opens the entry, the arrows of its page walking the
--- connections: from a page, with that page as its way back; from a list,
--- back to the list.
--- @param conn_entries table The entry's connections (_connectionEntries)
--- @param owner table|nil The page they belong to: { item, category_key,
---   title, source, nav_context, breadcrumb, viewer }; nil from a list
--- @param owner_title string Name of the entity these belong to
--- @param owner_category string|nil Its category (a row of another one says which)
--- @return table the popup's window
function XrayBrowser:_showConnections(conn_entries, owner, owner_title, owner_category)
    local CenterContainer = require("ui/widget/container/centercontainer")
    local self_ref = self
    local features = (self.metadata.configuration or {}).features
    local holder = CenterContainer:new{ dimen = Screen:getSize() }
    local function closePopup() UIManager:close(holder) end
    -- The page the targets go back to, as the name buttons hand it on
    local way_back
    if owner then
        way_back = {
            item = owner.item, category_key = owner.category_key, title = owner.title,
            breadcrumb = owner.breadcrumb, source = owner.source, nav_context = owner.nav_context,
        }
    end
    local labels = {}
    for _idx, cat in ipairs(XrayParser.getCategories(self.xray_data) or {}) do
        labels[cat.key] = cat.label
    end
    local items = {}
    local named_by = false
    for idx, entry in ipairs(conn_entries) do
        local label
        if owner_category and entry.category_key ~= owner_category then label = labels[entry.category_key] end
        -- (a line under every name, whatever the lists' look: what ties the
        -- two is this list's content)
        local row = XrayBrowser.resultRow({ name = entry.name, item = entry.item,
            category_key = entry.category_key, label = label }, true)
        if entry.reverse then
            -- The entries that name this one and that it does not name
            -- itself, under a heading of their own. What ties the two is in
            -- the OTHER entry's words there: shown as that entry writes the
            -- link ("<this entry> (her uncle)"), never bare under the other's
            -- name, where it would read the wrong way round
            if not named_by then
                named_by = true
                if #items > 0 then items[#items].separator = true end
                local heading = XrayBrowser.headingRow(_("Entries that name this one"), true)
                -- (KOReader's list closes a popup after a tap on any row it
                -- can select: the heading is none)
                heading.select_enabled = false
                items[#items + 1] = heading
            end
            if type(entry.their_relationship) == "string" and entry.their_relationship ~= "" and owner_title then
                local as_written = owner_title .. " (" .. entry.their_relationship .. ")"
                row.list_row.detail = as_written
                row.whole_line = as_written
            end
        else
            if type(entry.relationship) == "string" and entry.relationship ~= "" then
                row.list_row.detail = entry.relationship
            end
            if type(entry.raw) == "string" and entry.raw ~= entry.name then row.whole_line = entry.raw end
        end
        row.callback = function()
            closePopup()
            if owner and owner.viewer then
                way_back.place = owner.viewer:capturePlace()
                self_ref:_dismissDetail(owner.viewer)
            end
            self_ref:showItemDetail(entry.item, entry.category_key, entry.name, way_back,
                { entries = conn_entries, index = idx, source = way_back, label = _("Connections") })
        end
        items[#items + 1] = row
    end
    local popup = Menu:new{
        title = T(_("%1: connections (%2)"), owner_title or _("Details"), #conn_entries),
        item_table = items,
        is_borderless = false,
        is_popout = true,
        width = math.floor(Screen:getWidth() * 0.88),
        height = math.floor(Screen:getHeight() * 0.72),
        single_line = true,
        items_font_size = 18,
        show_parent = holder,
        close_callback = closePopup,
        onMenuHold = function(_menu, held)
            if type(held) == "table" and type(held.whole_line) == "string" then
                UIManager:show(TextViewer:new{
                    title = held.text,
                    text = held.whole_line,
                    _koassistant_window = { kind = "viewer", title = held.text, text = held.whole_line,
                        kinds = require("koassistant.request.privacy_gates").stampedList(self_ref.metadata) },
                    width = Screen:getWidth() * 0.9,
                    height = Screen:getHeight() * 0.6,
                })
            end
            return true
        end,
    }
    holder[1] = popup
    require("koassistant.ui.list_rows").fit(popup, XrayBrowser.listLook(features) or "roomy")
    UIManager:show(holder)
    return holder
end

--- An entry as the X-Ray holds it NOW. A change of an entry's names writes
--- the X-Ray and reads it again (_commitDormantOp, reloadLiveMain), while the
--- rows of the lists that are open, the arrows' lists and the ways back were
--- built on the entries from before: handed one of those, the page showed
--- the entry with the names it had (B940). An entry the data holds comes back
--- itself; one from before the change comes back as the entry of its number,
--- of its name (at `index` first: two events may share their words), or as the
--- one that name is now (XrayParser.ownersOf); one the data no longer names
--- comes back as it is.
--- @param item table
--- @param category_key string
--- @param index number|nil where the entry stood in its category's list
--- @return table the entry
function XrayBrowser:_currentEntry(item, category_key, index)
    local list = self.xray_data and self.xray_data[category_key]
    if type(item) ~= "table" or type(list) ~= "table" then return item end
    for _idx, it in ipairs(list) do
        if it == item then return item end
    end
    local name = XrayParser.getItemName(item, category_key)
    -- (an X-Ray built anew behind an open list gives the number to somebody
    -- else: the entry of the number has to go by one of the row's names)
    local place = XrayParser.placeById(self.xray_data, category_key,
        { id = XrayEntry.idOf(item), line = XrayEntry.lineOf(self.xray_data) })
    if place then
        local function goesBy(it)
            local names = XrayParser.otherNames(it)
            names[#names + 1] = XrayParser.getItemName(it, category_key)
            return names
        end
        local its = {}
        for _idx, n in ipairs(goesBy(item)) do its[n:lower()] = true end
        for _idx, n in ipairs(goesBy(list[place])) do
            if its[n:lower()] then return list[place] end
        end
    end
    local at = index and list[index]
    if type(at) == "table" and XrayParser.getItemName(at, category_key) == name then return at end
    for _idx, it in ipairs(list) do
        if type(it) == "table" and XrayParser.getItemName(it, category_key) == name then return it end
    end
    local owners = XrayParser.ownersOf(self.xray_data, { [name] = true })
    for _idx, it in ipairs(list) do
        if owners[it] then return it end
    end
    return item
end

--- The title bar of an entry's page, whose heading is the name itself: the
--- list the entry was opened from and its place there (pure).
--- @param label string the list's name
--- @param index number|nil
--- @param total number|nil
--- @return string
function XrayBrowser.pageTitle(label, index, total)
    if index and total and total > 1 then return T(_("%1 · %2 of %3"), label, index, total) end
    return label
end

--- Shows a page about this browser's X-Ray (XrayPage.show): its book, the
--- reader's settings, and the X-Ray's settings panel in the page's gear.
--- @param opts table XrayPage.show's, and `after_settings` = function: runs
---   when that panel closes
--- @return table the window
function XrayBrowser:_showPage(opts)
    opts.plugin = self.metadata.plugin
    opts.configuration = self.metadata.configuration
    opts.ui = self.ui
    opts.file = self.metadata.book_file or (self.ui and self.ui.document and self.ui.document.file)
    opts.book_title = self.metadata.title
    return XrayPage.show(opts)
end

--- The names in a page's text that lead to entries of this X-Ray, or to names
--- on its carried list (XrayPage.show's `names`).
--- @param own table|nil the entry the page is about: its own names lead nowhere
--- @param connections table|nil the entries it is connected with
---   (_connectionEntries)
--- @return function|nil
function XrayBrowser:_namesIn(own, connections)
    local data = self.xray_data
    return data and function(text)
        local linked = {}
        for _idx, entry in ipairs(connections or {}) do linked[entry.item] = true end
        return XrayParser.nameFinder(data, text, { own = own, linked = linked, carried = true })
    end
end

--- A name tapped in a page's text: the card a tap on a marked name in the
--- book opens, in the reader's own style, for the entry this X-Ray has under
--- it. A tap on the card opens that entry's page (at once for a reader whose
--- names open the full entry).
--- @param name table a row of XrayParser.nameFinder
--- @param box table where it stands on the screen
--- @param open function(hit): opens the entry's page (_showHit)
function XrayBrowser:_openName(name, box, open)
    local XrayCard = require("koassistant.xray.xray_card")
    local plugin, file = self.metadata.plugin, self.metadata.book_file
    -- (which other books of the group have it: not from a section's page or
    -- an earlier version's, as on the pages themselves)
    local whole = not self.scope and not self.metadata.checkpoint
    XrayCard.open(XrayCard.hitOf(name, { query = name.name, entry = self.metadata, file = whole and file or nil,
        data = self.xray_data }), {
        word_boxes = { box }, on_full = open,
        ui = self.ui, plugin = plugin, features = (self.metadata.configuration or {}).features, document_path = file,
    })
end

--- The page of an entry a card was of, or of a carried name.
--- @param to table the card's hit, or a row of _connectionEntries
--- @param source table|nil the page it was reached from: what ← leads back to
--- @param nav table|nil showItemDetail's nav_context
function XrayBrowser:_showHit(to, source, nav)
    if to.stub_idx then
        self:showDormantDetail(to.stub_idx, to.item, { source = source })
    else
        self:showItemDetail(to.item, to.category_key, to.name, source, nav)
    end
end

--- Back to the page another one was reached from (`source`, as that page
--- wrote it down).
function XrayBrowser:_goBack(source)
    if source.stub_idx then
        self:showDormantDetail(source.stub_idx, source.item, source.nav_context, source.place)
    else
        self:showItemDetail(source.item, source.category_key, source.title, source.source,
            source.nav_context, source.place)
    end
end

--- What the group's other books say of an entry (ActionCache.alsoInGroup: as
--- far as the chain reaches, so under protection nothing about later books
--- shows, not even that one exists), for XrayPage.splitBooks. Not on a
--- section's page or an earlier version's.
--- @return table|nil
function XrayBrowser:_alsoSays(item, category_key)
    local file = self.metadata and self.metadata.book_file
    if self.scope or not file or self.metadata.checkpoint then return nil end
    local handles = { XrayParser.getItemName(item, category_key) }
    for _idx, a in ipairs(XrayParser.otherNames(item)) do handles[#handles + 1] = a end
    local ok, also = pcall(require("koassistant.artifacts.action_cache").alsoInGroup, file, handles, category_key)
    if not ok or type(also) ~= "table" then return nil end
    local out = {}
    for _idx, b in ipairs(also) do
        out[#out + 1] = {
            file = b.file, title = b.title,
            label = b.direction == "later"
                and require("koassistant.books.book_groups_ui").laterLabel(b.title) or nil,
            -- the lists' line (the text as it runs on, cut and marked), whole:
            -- the book's title stands before it, not the entry's name
            text = require("koassistant.xray.xray_card").listLine(b.item),
            -- (for a request about words selected on the page: XrayPage.made)
            kinds = require("koassistant.request.privacy_gates").stampedList(b.entry),
        }
    end
    return out
end

--- What an entry's page shows (XrayPage's blocks): the entry's own text less
--- its connections (they are a button), where the book first and last writes
--- its name as far as the reader has read (B748), and one block for each
--- other book of the group that says something of it.
--- @return table blocks
function XrayBrowser:_entryBlocks(item, category_key, title)
    local blocks = {}
    if (category_key == "current_state" or category_key == "current_position") and self.metadata.progress then
        blocks[1] = { kind = "quiet", text = _("As of") .. " " .. self.metadata.progress }
    end
    local _text, pieces = XrayParser.itemDetail(item, category_key, { omit_connections = true })
    -- (a line handed over earlier can outlive the group it came from)
    local plugin, also = self.metadata.plugin, self:_alsoSays(item, category_key)
    local in_group = also and #also > 0
        or plugin and plugin._inBookGroup and plugin:_inBookGroup(self.metadata.book_file)
    local own, books = XrayPage.splitBooks(pieces, also,
        in_group and _("In other books of the group:") or _("In other books:"))
    for _idx, block in ipairs(own) do blocks[#blocks + 1] = block end
    local ok, first_last = pcall(self._firstLastLine, self, item, category_key, title)
    if ok and first_last then
        for line in first_last:gmatch("[^\n]+") do blocks[#blocks + 1] = { kind = "quiet", text = line } end
    end
    for _idx, block in ipairs(books) do blocks[#blocks + 1] = block end
    return blocks
end

--- What of the settings an entry's page shows, read now. The function it
--- returns draws the page on screen again when that has changed since: for a
--- picker, or the settings panel, opened from the page.
--- @return function
function XrayBrowser:_redrawIfChanged(item, category_key, title, source, nav_context)
    local plugin = self.metadata.plugin
    local function state()
        local f = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
        return table.concat(Constants.xrayEntryButtons(f), ",") .. "|"
            .. tostring(Constants.xrayConnectionNames(f)) .. "|" .. tostring(f.xray_connection_buttons)
    end
    local before = state()
    return function()
        if not self:_shownDetail() or state() == before then return end
        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
        local place = self:_closeShownDetail()
        self:showItemDetail(item, category_key, title, source, nav_context, place)
    end
end

--- Close the entity-detail overlay from an INTERNAL flow (back, arrows,
--- connections, group jump, manage ops, wiki, distribution) — never the
--- reader's own exit. Q6: showItemDetail's close_callback treats any onClose
--- OUTSIDE this wrapper as the reader closing the page, which on a direct
--- entry also closes the whole browser. onClose runs synchronously, so the
--- flag window is race-free.
function XrayBrowser:_dismissDetail(viewer)
    self._detail_nav_close = true
    if viewer then viewer:onClose() end
    self._detail_nav_close = nil
end

--- The words of "First appears" and "Last seen" (B748), pure.
--- @param first table { page, chapter } the first page the entry is written on
--- @param last table|nil the last one (nil or the same page: one statement)
--- @param reach_limited boolean the reader's reach ends before the book does
---   (spoiler protection): the last page is the last one SO FAR
--- @return string
function XrayBrowser.firstLastText(first, last, reach_limited)
    local function where(at)
        if type(at.chapter) == "string" and at.chapter:find("%S") then
            return T(_("%1 (p. %2)"), at.chapter, at.page)
        end
        return T(_("p. %1"), at.page)
    end
    if not last or last.page == first.page then
        return T(_("First appears: %1."), where(first))
    end
    if reach_limited then
        return T(_("First appears: %1.\nLast seen: %2."), where(first), where(last))
    end
    return T(_("First appears: %1.\nLast appears: %2."), where(first), where(last))
end

--- That line for an entry of the open book, or nil (B748): the first and the
--- last page its names are written on, up to the reader's reach (the gate
--- Mentions clips at) or inside a section browser's own pages, read from the
--- book's STORED name index. No model, no pass over the book and nothing new
--- stored: nil while the index does not hold the entry's names (the marks
--- keep it up to date; Chapter Appearances and Mentions build it when asked).
--- @return string|nil
function XrayBrowser:_firstLastLine(item, category_key, title)
    local ui = self.ui
    local doc = ui and ui.document
    if not doc or DISTRIBUTION_EXCLUDED[category_key] or XrayParser.TEXT_MATCH_EXCLUDED[category_key] then
        return nil
    end
    local owner = self.metadata and self.metadata.book_file
    if owner and doc.file ~= owner then return nil end
    local XrayIndex = require("koassistant.xray.xray_index")
    if not XrayIndex.supported(doc) then return nil end
    local layout = XrayIndex.layout(doc.file, XrayIndex.stamp(ui))
    local set = layout and XrayParser.matchTermSet(item, title)
    if not set then return nil end
    local gate = self:_spoilerGate()
    local from, to = nil, gate
    if self.scope then from, to = self.scope_start, self.scope_end end
    local lo, hi = XrayIndex.firstLast(layout, set,
        XrayParser.containingMatchHandles(self.xray_data, item), from, to)
    if not lo then return nil end
    local function at(page)
        local chapter
        if ui.toc and ui.toc.getTocTitleByPage then
            local ok, found = pcall(ui.toc.getTocTitleByPage, ui.toc, page)
            chapter = ok and type(found) == "string" and found or nil
        end
        return { page = page, chapter = chapter }
    end
    return XrayBrowser.firstLastText(at(lo), hi and at(hi) or nil, gate ~= nil)
end

--- Every link of the X-Ray on screen, resolved once and kept while the data
--- is the same table (XrayParser.linkIndex: an entry's page, its menu and its
--- arrows ask for one entry's links each; resolved per entry they cost a pass
--- over the whole X-Ray every time). A change of names in place drops it
--- (_redrawDetail): a new name can be the one another entry's link is written with.
function XrayBrowser:_linkIndex()
    local kept = self._link_index
    if not kept or kept.data ~= self.xray_data then
        kept = { data = self.xray_data, index = XrayParser.linkIndex(self.xray_data) }
        self._link_index = kept
    end
    return kept.index
end

--- An entry's connections, resolved, from both sides (XrayParser.connectionsOf):
--- its own links in their order, one row per TARGET and never the entry
--- itself, then the entries that name it among THEIR links and that it does
--- not name itself (`reverse = true`; `their_relationship` = what the OTHER
--- entry says of this one, so a surface that shows it says whose words they
--- are). The page's buttons, its list and the entry's menu read this one list.
--- @return table { { item, category_key, name, button_text, relationship, raw,
---   reverse, their_relationship }, ... }
function XrayBrowser:_connectionEntries(item, category_key)
    if not self.xray_data then return {} end
    return XrayParser.connectionsOf(self.xray_data, item, category_key, self:_linkIndex())
end

--- The reader's highlights that mention an entry: every one of them (shown
--- on the device, never gated), and the block a chat about the entry may
--- carry, with the book's override it was judged under ("Chat about this"
--- records both so every send from that chat re-judges the block for its own
--- provider, B396 d).
--- @return table highlights, table|nil record { block, override }
function XrayBrowser:_entryHighlights(item, category_key)
    local item_highlights, hl_record = {}, nil
    if DISTRIBUTION_EXCLUDED[category_key] or not self.ui then return item_highlights, hl_record end
    local config_features = (self.metadata.configuration or {}).features or {}
    -- The highlights come from the OPEN book's live annotations. Shown on
    -- the page whatever the privacy values say (shown on the device is
    -- never gated); the chat's block is built unless the value is Never:
    -- the book's own value, then trust, then sharing (the gates module), and
    -- on Ask the chat asks before it starts (B395 slice 2). The override is
    -- recorded with the block so every send re-judges it (B396 d).
    local Gates = require("koassistant.request.privacy_gates")
    local book_values = Gates.overridesOf(self.ui.doc_settings)
    local hl_override = book_values and book_values.highlights
    local highlights_usable = Gates.usable("highlights", { features = config_features,
        provider = config_features.provider, book = book_values })
    -- Under spoiler protection the chat carries the highlights up to
    -- what the browser takes as read (its gate: the page on screen or the
    -- X-Ray's reach, whichever is further) and none from later pages; the
    -- page's own button still lists every one (B917)
    local chat_up_to = self:_spoilerGate()
    if chat_up_to then
        chat_up_to = math.max(chat_up_to,
            require("koassistant.request.context_extractor").lastPageOnScreen(self.ui) or 0)
    end
    local chat_highlights
    item_highlights, chat_highlights = findItemHighlights(item, self.ui, chat_up_to)
    if #chat_highlights > 0 and highlights_usable then
        -- The chat context keeps them inline (that is the whole point of
        -- gating them on the sharing settings); the PAGE moves them behind
        -- a button. A well-highlighted character buried its own X-Ray
        -- description under a wall of quotes (device 2026-08-18).
        local block = { "\n\n", _("Your highlights:"), "\n" }
        for _idx, hl in ipairs(chat_highlights) do
            local display_hl = hl
            if #display_hl > 200 then
                display_hl = display_hl:sub(1, 200) .. "..."
            end
            block[#block + 1] = "\n> " .. display_hl
        end
        hl_record = { block = table.concat(block), override = hl_override }
    end
    return item_highlights, hl_record
end

--- What "Chat about this" sends for an entry: its FULL text (the page shows
--- a trimmed one; dropping connections from the display must not quietly
--- shrink what the model is told), the "As of" line of the status entries,
--- then the highlights block when the chat may carry one. With what earlier
--- books gave to it, which the send may have to leave out (chatAboutItem).
--- @return table XrayParser.entryText's
function XrayBrowser:_entryChatText(item, category_key, hl_record)
    return XrayParser.entryText(item, category_key, function(chat_text)
        if (category_key == "current_state" or category_key == "current_position") and self.metadata.progress then
            chat_text = _("As of") .. " " .. self.metadata.progress .. "\n\n" .. chat_text
        end
        if hl_record then chat_text = chat_text .. hl_record.block end
        return chat_text
    end)
end

--- Show an entry's page, over the list (XrayPage: the chat windows' drawing)
--- @param item table The item data
--- @param category_key string The category key
--- @param title string the entry's name (a status page's: its category's)
--- @param source table|nil Back-navigation chain (from connection links and
---   names in a page's text): the page before, { item, category_key, title,
---   breadcrumb, source, nav_context, place }; a carried name's page has
---   stub_idx in it (showDormantDetail)
--- @param nav_context table|nil the list the arrows walk: a category's
---   { items, index, category_key, category_label }, or one of mixed entries
---   { entries, index, source, label = the list's name, for the title bar }
--- @param place table|nil where in the page's text to open it: where the
---   reader left it for the entry they come back from
function XrayBrowser:showItemDetail(item, category_key, title, source, nav_context, place)
    -- (a row, an arrow or a way back may hand over the entry from before a
    -- change of its names)
    item = self:_currentEntry(item, category_key, nav_context and nav_context.items and nav_context.index)
    require("koassistant.core.logger").dbg("KOAssistant XrayBrowser: entity",
        tostring(nav_context and nav_context.index or "?"), "in", tostring(category_key))
    -- Location for the group jump (round 25): the entity's own identity
    -- handles travel, so the next book resolves it even under another name.
    -- Round 26: the detail view is an OVERLAY, not a nav_stack level, so
    -- nothing pops this back when it closes — without the close_callback
    -- below, backing out to the category list left the location naming a
    -- character, and the next group jump opened that character in the other
    -- book ("strange behavior with character windows popping up").
    local restore_location = self.location
    local owner_file = self.metadata and self.metadata.book_file
    self.location = {
        category_key = category_key,
        category_label = nav_context and nav_context.category_label,
        item_name = XrayParser.getItemName(item, category_key),
        item_aliases = XrayParser.otherNames(item),
        item_id = XrayEntry.idOf(item),
    }
    -- Two texts. The page shows a trimmed one (connections are a button);
    -- "Chat about this" sends the FULL one (_entryChatText, built below with
    -- the highlights the chat may carry), and neither the first and last
    -- mention nor what other books say of the entry.
    local blocks = self:_entryBlocks(item, category_key, title)
    -- The highlights that mention the entry (a button on the page; a block in
    -- the chat's text where the chat may carry one) and its connections
    local item_highlights, hl_record = self:_entryHighlights(item, category_key)
    local chat_text = self:_entryChatText(item, category_key, hl_record)
    local conn_entries = self:_connectionEntries(item, category_key)

    local self_ref = self

    -- Build navigation row: ← + nav buttons + [Chat about this]
    -- With category nav: ← ◀ ▶ [Chat]  (prev/next replace scroll buttons)
    -- Without nav:       ← ⇱ ⇲ [Chat]  (scroll top/bottom for long content)
    local row = {}
    local viewer  -- forward declaration for button callbacks
    local has_nav = nav_context and (
        (nav_context.items and #nav_context.items > 1) or
        (nav_context.entries and #nav_context.entries > 1))

    -- Back says where it goes: the entry this one was reached from, or the
    -- list underneath when that is a category's
    local back_name
    if source then
        back_name = source.breadcrumb or source.title
    elseif nav_context then
        back_name = nav_context.category_label
    end
    table.insert(row, {
        text = backText(back_name),
        callback = function()
            self_ref:_dismissDetail(viewer)
            if source then
                self_ref:_goBack(source)
            else
                -- Q6: ← with no source reveals the category list — on a
                -- direct entry that is the reader CHOOSING to browse, so the
                -- one-X exit stands down for this session
                self_ref._direct_entry_exit = nil
            end
        end,
    })

    -- Navigation closures for prev/next (used by buttons and page-turn keys)
    local navigatePrev, navigateNext
    if has_nav then
        local is_mixed = nav_context.entries ~= nil
        local nav_list = is_mixed and nav_context.entries or nav_context.items
        local nav_idx = nav_context.index
        local total = #nav_list
        local prev_idx = nav_idx > 1 and nav_idx - 1 or total
        local next_idx = nav_idx < total and nav_idx + 1 or 1

        navigatePrev = function()
            self_ref:_dismissDetail(viewer)
            if is_mixed then
                local entry = nav_list[prev_idx]
                self_ref:showItemDetail(entry.item, entry.category_key, entry.name, nav_context.source, {
                    entries = nav_list, index = prev_idx,
                    source = nav_context.source, label = nav_context.label,
                })
            else
                local prev_item = nav_list[prev_idx]
                local prev_name = XrayParser.getItemName(prev_item, nav_context.category_key)
                self_ref:showItemDetail(prev_item, nav_context.category_key, prev_name, nil, {
                    items = nav_list, index = prev_idx,
                    category_key = nav_context.category_key, category_label = nav_context.category_label,
                })
            end
        end
        navigateNext = function()
            self_ref:_dismissDetail(viewer)
            if is_mixed then
                local entry = nav_list[next_idx]
                self_ref:showItemDetail(entry.item, entry.category_key, entry.name, nav_context.source, {
                    entries = nav_list, index = next_idx,
                    source = nav_context.source, label = nav_context.label,
                })
            else
                local next_item = nav_list[next_idx]
                local next_name = XrayParser.getItemName(next_item, nav_context.category_key)
                self_ref:showItemDetail(next_item, nav_context.category_key, next_name, nil, {
                    items = nav_list, index = next_idx,
                    category_key = nav_context.category_key, category_label = nav_context.category_label,
                })
            end
        end

        table.insert(row, { text = "◀", callback = navigatePrev })
        table.insert(row, { text = "▶", callback = navigateNext })
    else
        table.insert(row, {
            text = "⇱",
            id = "top",
            callback = function() viewer:scrollToEdge(false) end,
        })
        table.insert(row, {
            text = "⇲",
            id = "bottom",
            callback = function() viewer:scrollToEdge(true) end,
        })
    end

    -- The page's buttons, row by row: the reader's own (rows of the entry's
    -- menu they picked: Settings, X-Ray, Entry Page Buttons), the name
    -- buttons of its connections when the reader asked for those, then the
    -- fixed row: back, the arrows, More….
    local buttons_rows = {}
    local features = (self.metadata.configuration or {}).features or {}
    -- (the name this entry goes by on the way back from one of its connections)
    local breadcrumb_name
    if nav_context and nav_context.entries and nav_context.entries[nav_context.index] then
        breadcrumb_name = nav_context.entries[nav_context.index].button_text
    end
    -- This page as the way back of an entry opened from it
    local here = {
        item = item, category_key = category_key, title = title, breadcrumb = breadcrumb_name,
        source = source,  -- Preserve chain for deep back-navigation
        nav_context = nav_context,  -- Preserve prev/next navigation for back-button
    }
    local function leaveFor(to, nav)
        here.place = viewer:capturePlace()
        self_ref:_dismissDetail(viewer)
        self_ref:_showHit(to, here, nav)
    end
    local picked_ids = Constants.xrayEntryButtons(features)
    local menu_ctx = {
        item = item, category_key = category_key, title = title,
        source = source, nav_context = nav_context,
        can_edit_terms = self.metadata.book_file ~= nil and not DISTRIBUTION_EXCLUDED[category_key],
        connections = conn_entries, highlights = item_highlights,
        chat_text = chat_text, hl_record = hl_record, breadcrumb = breadcrumb_name,
        on_page = true,
        leave_for = leaveFor,
        only = {},
        close = function() end,
    }
    for _idx, id in ipairs(picked_ids) do menu_ctx.only[id] = true end
    -- The ids the page shows as buttons: its More… leaves their rows out
    local shown = {}
    do
        local by_id = {}
        for _idx, menu_row in ipairs(self:_entryMenuRows(menu_ctx)) do
            for _idx2, button in ipairs(menu_row) do
                if button.entry_button then by_id[button.entry_button] = button end
            end
        end
        -- A button with nothing for this entry keeps its place, greyed out:
        -- the arrows walk entries, and the row under the finger stays as it is
        -- (where things stand is no entry and can never have these: no place)
        local empty = { connections = _("Connections"), highlights = _("Highlights"), pictures = _("Pictures") }
        local picked = {}
        for _idx, id in ipairs(picked_ids) do
            local button = by_id[id]
            if button then
                picked[#picked + 1] = { text = button.short or button.text, callback = button.callback }
                shown[id] = true
            elseif empty[id] and not isStatus(category_key) then
                picked[#picked + 1] = { text = empty[id], enabled = false }
            end
        end
        -- Even rows of at most ENTRY_BUTTONS_PER_ROW
        local lines = math.ceil(#picked / ENTRY_BUTTONS_PER_ROW)
        local per_line = lines > 0 and math.ceil(#picked / lines) or 0
        local line = {}
        for _idx, button in ipairs(picked) do
            line[#line + 1] = button
            if #line == per_line then
                table.insert(buttons_rows, line)
                line = {}
            end
        end
        if #line > 0 then table.insert(buttons_rows, line) end
    end

    -- The connections as name buttons too, for a reader who asked for them
    -- (Entry Page Connections): cross-category navigation, the page a button
    -- opens walking every connection with its arrows
    if self.xray_data and #conn_entries > 0 and Constants.xrayConnectionNames(features) then
        -- Only the first `cap` are DRAWN; the nav_context keeps every
        -- distinct connection, so the arrows still reach them all.
        local cap = tonumber(features.xray_connection_buttons) or CONNECTION_BUTTONS_DEFAULT
        -- `cap` is the number of BOXES the row block may hold. Past it the
        -- last box becomes the overflow row, so a long list still costs
        -- exactly cap boxes; at or under it every connection is drawn.
        local overflowing = #conn_entries > cap
        local drawn = overflowing and math.max(cap - 1, 0) or #conn_entries
        local conn_row = {}
        for conn_idx = 1, drawn do
            local entry = conn_entries[conn_idx]
            local captured_idx = conn_idx
            table.insert(conn_row, {
                text = entry.button_text,
                koa_own_fit = true,  -- (a long name is drawn small alone)
                callback = function()
                    leaveFor(entry, {
                        entries = conn_entries, index = captured_idx,
                        source = here, label = _("Connections"),
                    })
                end,
            })
            -- Start a new row every 3 buttons
            if #conn_row == 3 then
                table.insert(buttons_rows, conn_row)
                conn_row = {}
            end
        end
        if overflowing then
            local list_button = {
                text = T(_("All connections (%1)…"), #conn_entries),
                callback = function()
                    self_ref:_showConnections(conn_entries, {
                        item = item, category_key = category_key, title = title,
                        source = source, nav_context = nav_context,
                        breadcrumb = breadcrumb_name, viewer = viewer,
                    }, title, category_key)
                end,
            }
            if #conn_row < 3 then
                table.insert(conn_row, list_button)
                table.insert(buttons_rows, conn_row)
            else
                table.insert(buttons_rows, conn_row)
                table.insert(buttons_rows, { list_button })
            end
        elseif #conn_row > 0 then
            table.insert(buttons_rows, conn_row)
        end
    end

    -- More…: the rows of the entry's menu the page does not show as buttons.
    -- (Which buttons the page shows is a setting: a row of its gear.) An
    -- entry always has a row there, its names; what has none to change is
    -- asked.
    local function hasMenuRows()
        if menu_ctx.can_edit_terms then return true end
        local ctx = {}
        for key, value in pairs(menu_ctx) do ctx[key] = value end
        ctx.only, ctx.shown = nil, shown
        return #self:_entryMenuRows(ctx) > 0
    end
    if (self.metadata.plugin or self.metadata.book_file) and hasMenuRows() then
        table.insert(row, {
            text = _("More…"),
            id = "more",
            callback = function()
                self_ref:_showEntityManagePopup(item, category_key, title, source, nav_context, viewer,
                    menu_ctx.can_edit_terms, {
                        connections = conn_entries, highlights = item_highlights,
                        chat_text = chat_text, hl_record = hl_record,
                        breadcrumb = breadcrumb_name, shown = shown, leave_for = leaveFor,
                    })
            end,
        })
    end
    -- The fixed row, last
    table.insert(buttons_rows, row)

    -- Which buttons the page shows and how it offers its connections: rows of
    -- its gear, as a window's own list of buttons is. The page is drawn again
    -- when one of them, or the X-Ray's settings, changed what it shows.
    local redraw = self:_redrawIfChanged(item, category_key, title, source, nav_context)
    local function gearRows(close)
        local plugin = self_ref.metadata.plugin
        local rows = { { {
            text = _("Entry Page Buttons…"),
            callback = function()
                close()
                require("koassistant.ui.prompts_manager"):new(plugin):showEntryButtonsManager(redraw)
            end,
        } } }
        -- (where things stand has no connections)
        local dial = not isStatus(category_key)
            and require("koassistant.ui.quick_panel").row(plugin, "xray_entry_connections")
        if dial then
            rows[2] = { {
                text = dial.text,
                callback = function()
                    close()
                    dial.pick(redraw, require("koassistant.ui.window_buttons").gearAnchor(viewer))
                end,
            } }
        end
        return rows
    end

    local list = nav_context and (nav_context.entries or nav_context.items)
    self:_showPage{
        title = XrayBrowser.pageTitle(nav_context and (nav_context.label or nav_context.category_label)
            or XrayParser.categoryLabel(self.xray_data, category_key),
            nav_context and nav_context.index, list and #list),
        blocks = blocks,
        buttons = buttons_rows,
        prev = navigatePrev, next = navigateNext,
        place = place,
        -- The names of other entries in the page's text lead to them
        names = self:_namesIn(item, conn_entries),
        on_name = function(name, box)
            self_ref:_openName(name, box, leaveFor)
        end,
        after_settings = redraw,
        gear_rows = gearRows,
        -- the entry this page shows: a chat about words selected here is a
        -- chat about this entry (its text, built from what the X-Ray was
        -- built from)
        describe = function()
            local made = XrayPage.made(blocks)
            return {
                kind = "xray",
                text = made.text, made = made,
                entry = {
                    name = pageName(item, category_key, title),
                    category = (nav_context and nav_context.category_label) or category_key,
                    status = isStatus(category_key) or nil,
                },
                kinds = require("koassistant.request.privacy_gates").stampedList(self_ref.metadata or {}),
            }
        end,
        -- Pop the entity location when this overlay closes (round 26). The
        -- book guard keeps a late close from rewriting another book's
        -- location; the ◀/▶ and connection paths close THEN re-open, so the
        -- restore always lands before the next assignment.
        close_callback = function()
            if self_ref.metadata and self_ref.metadata.book_file == owner_file then
                self_ref.location = restore_location
            end
            -- Q6 (consolidation round, 2026-08-16): a DIRECTLY-entered entity
            -- page (mark tap, dict/highlight intercepts, lookup exact-match,
            -- card tap-through — the opener sets _direct_entry_exit) exits the
            -- WHOLE browser in one X: the reader came to read one entry, not
            -- to browse, and the category list underneath is chrome they
            -- never opened. Internal close-then-reopen flows (back, arrows,
            -- connections, group jump, manage ops, distribution) go through
            -- _dismissDetail, which suppresses this; browsing entries never
            -- set the flag, so their X keeps the parent-reveal.
            if self_ref._direct_entry_exit and not self_ref._detail_nav_close then
                self_ref._direct_entry_exit = nil
                if self_ref.menu then UIManager:close(self_ref.menu) end
            end
        end,
        -- Each time the window is built (a turned screen builds it again):
        -- its own buttons read it when tapped, and a flow that changes the
        -- entry (an AI Wiki, a rename) closes it and opens the page again
        on_open = function(window)
            viewer = window
            menu_ctx.viewer = window
            self_ref._detail_viewer = window
        end,
    }
end

--- Show dialog to add a custom search term for an item
--- Unified edit dialog for search terms: add, remove user terms, ignore/restore AI terms
--- @param item table The item data
--- @param category_key string The category key
--- @param item_title string Display title for refreshing detail view
--- @param source table|nil Navigation source for back-button chain
--- @param nav_context table|nil Category navigation context (preserved for detail view)

--- An entry's history, with no AI in it: what each checkpoint of the book
--- added to it, on one page, and how it read at each, one at a time. Four
--- parts: the steps (pure), the page of what each added (pure), the page of
--- one step (pure), and the window that shows them.

local function historyPercent(cov)
    return string.format("%d%%", math.floor(cov * 100 + 0.5))
end

-- A step in a word or two, for the button that leads to it
local function historyShort(step)
    if step.intro then return _("Introduction") end
    return historyPercent(step.complete and 1 or step.cov)
end

-- A step's heading: how far into the book the entry read so
local function historyHead(step)
    if step.intro then return _("Introduction") end
    if step.complete then return _("The whole book") end
    if step.chapter then
        return T(_("Up to %1, end of %2"), historyPercent(step.cov), step.chapter)
    end
    return T(_("Up to %1"), historyPercent(step.cov))
end

--- The steps of an entry's history (pure). `rows` are the versions that carry
--- the entry: { cov = how far that version reaches (0 to 1), ts, text = the
--- entry's words (two versions with the same ones are one step), pieces = the
--- same as a page shows them (XrayParser.itemDetail), says = the same apart
--- (saysOf), installed = it is the X-Ray the reader has now, intro = the
--- introduction, complete, chapter = the chapter it ends with }.
--- A step is a stretch of versions through which the text stayed the same,
--- named by the last of them; `since` is where the text first read so. The
--- X-Ray the reader has stands for the checkpoint it was copied from (it is
--- that checkpoint with the reader's own changes). Under spoiler protection
--- `gate` is how far the reader may see: no step reaches across it, so
--- "unchanged" never says anything about what lies ahead, and the steps past
--- it are `ahead`.
--- @param rows table
--- @param gate number|nil
--- @return table steps
--- @return number start the step to open on: the reader's own, else the last
---   one before the gate; 0 when every step is ahead
function XrayBrowser.historySteps(rows, gate)
    local sorted = {}
    for _idx, r in ipairs(rows or {}) do sorted[#sorted + 1] = r end
    table.sort(sorted, function(a, b)
        if a.cov ~= b.cov then return a.cov < b.cov end
        local a_live, b_live = a.installed and 1 or 0, b.installed and 1 or 0
        if a_live ~= b_live then return a_live < b_live end
        return (a.ts or 0) < (b.ts or 0)
    end)
    local versions = {}
    for _idx, r in ipairs(sorted) do
        local prev = versions[#versions]
        local live, rung
        if prev and math.abs(prev.cov - r.cov) < 0.001 then
            if r.installed and not prev.installed then
                live, rung = r, prev
            elseif prev.installed and not r.installed then
                live, rung = prev, r
            end
        end
        if live then
            versions[#versions] = {
                cov = live.cov, text = live.text, pieces = live.pieces, says = live.says, installed = true,
                intro = live.intro or rung.intro, complete = live.complete or rung.complete,
                chapter = live.chapter or rung.chapter,
            }
        else
            versions[#versions + 1] = r
        end
    end
    local steps = {}
    for _idx, v in ipairs(versions) do
        local ahead = gate ~= nil and v.cov > gate + 0.001
        local step = steps[#steps]
        if step and step.text == v.text and step.ahead == ahead then
            step.cov, step.intro, step.complete, step.chapter = v.cov, v.intro, v.complete, v.chapter
            step.installed = step.installed or v.installed
        else
            steps[#steps + 1] = {
                cov = v.cov, intro = v.intro, complete = v.complete, chapter = v.chapter,
                text = v.text, pieces = v.pieces, says = v.says, ahead = ahead, installed = v.installed,
                since = (step and step.text == v.text and step.since) or { cov = v.cov, intro = v.intro },
            }
        end
    end
    local start = 0
    for i, step in ipairs(steps) do
        if step.installed then
            start = i
            break
        end
        if not step.ahead then start = i end
    end
    return steps, start
end

-- What an entry of one version says, apart: its name, its label (a role, an
-- event's chapter), its other names, the sentence of who this is, the dated
-- news, and all of its running text (the fields with a label of their own
-- among it). Lists are left out (where things stand has three of them).
local function saysOf(item, category_key, pieces)
    local own = XrayEntry.parts(item, category_key)
    local says = { opening = own.opening, lines = own.lines, at = own.at, others = XrayParser.otherNames(item) }
    local text = {}
    for _idx, piece in ipairs(pieces) do
        if piece.kind == "name" then
            says.name, says.label = piece.text, piece.note
        elseif piece.kind == "text" then
            text[#text + 1] = piece.text
        elseif piece.kind == "labelled" and not piece.at then
            text[#text + 1] = piece.label .. " " .. piece.text
        end
    end
    says.text = table.concat(text, "\n")
    return says
end

--- What an entry's history says first (pure): on one page, what each step
--- added to it. The first step is told whole; of a later one what the step
--- before did not say: another label or another sentence of who this is, the
--- dated news, what a text written again says for the first time
--- (XrayEntry.newSentences), a new name. A step that brought nothing is not
--- named. Steps past the reader's place are left out until they said yes.
--- @param steps table from historySteps
--- @param revealed boolean the reader has said yes to the steps ahead
--- @param status boolean|nil the entry is where things stand
--- @return table { blocks, asks = steps are left out, later = the number of
---   the first block that tells of what lies past the reader's place (nil: none) }
function XrayBrowser.historyNews(steps, revealed, status)
    local blocks, asks, later = {}, nil, nil
    local function add(kind, text, label)
        blocks[#blocks + 1] = { kind = kind, text = text, label = label }
    end
    local before, news_at, upto
    for _idx, step in ipairs(steps) do
        if step.ahead and not revealed then
            asks = true
            break
        end
        local says, since = step.says, step.since
        local percent = math.floor(since.cov * 100 + 0.5)
        -- The step's paragraphs, each under its place in the book: the news
        -- of an update that has no version of its own any more stands under
        -- its own place, all else under the step's
        local places, at_place = {}, {}
        local function tell(place, text)
            if text == "" then return end
            if not at_place[place] then
                at_place[place] = {}
                places[#places + 1] = place
            end
            table.insert(at_place[place], text)
        end
        local label = XrayEntry.withStop(XrayEntry.oneLine(says.label))
        if not before then
            local first = says.at > 0 and says.at < percent and #says.lines > 0 and says.at or percent
            tell(first, label)
            tell(first, says.text)
            for _idx2, line in ipairs(says.lines) do tell(line.at, line.text) end
        elseif step.text ~= before.text then
            local was, now = before.says, {}
            if label ~= "" and says.label ~= was.label then now[1] = label end
            if says.opening ~= "" and says.opening ~= was.opening then now[#now + 1] = says.opening end
            local had = XrayEntry.oneLine(before.text)
            for _idx2, line in ipairs(says.lines) do
                if not had:find(XrayEntry.oneLine(line.text), 1, true) then tell(line.at, line.text) end
            end
            if says.name ~= was.name and not status then tell(percent, T(_("Now called: %1"), XrayEntry.withStop(says.name))) end
            if #now > 0 then tell(percent, T(_("Now described as: %1"), table.concat(now, " "))) end
            local names = { says.name }
            for _idx2, name in ipairs(says.others) do names[#names + 1] = name end
            for _idx2, sentence in ipairs(XrayEntry.newSentences(says.text, had .. " " .. says.opening, names)) do
                tell(percent, sentence)
            end
            local known, new = { [was.name or ""] = true, [says.name or ""] = true }, {}
            for _idx2, name in ipairs(was.others) do known[name] = true end
            for _idx2, name in ipairs(says.others) do
                if not known[name] then new[#new + 1] = name end
            end
            if #new > 0 then
                tell(percent, _("Also known as:") .. " " .. XrayEntry.withStop(table.concat(new, ", ")))
            end
        end
        if #places > 0 then
            if step.ahead and not later then
                add("quiet", "\u{26A0} " .. _("Beyond your reading position, may contain spoilers."))
                later = #blocks + 2 -- (after this line, and the one on top)
            end
            for _idx2, place in ipairs(places) do
                add("labelled", table.concat(at_place[place], " "),
                    (place == percent and since.intro and _("Introduction") or place .. "%") .. ":")
            end
            news_at = since.cov
        end
        before, upto = step, step.cov
    end
    if #blocks == 0 then
        add("text", _("Every version carrying this entry is beyond your reading position."))
        return { blocks = blocks, asks = asks }
    end
    table.insert(blocks, 1, { kind = "quiet", text = status
        and _("Where things stood at each checkpoint, by its place in the book.")
        or _("What each checkpoint added to this entry, by its place in the book.") })
    if news_at < upto - 0.001 then
        add("quiet", T(_("Nothing new since then, up to %1."), historyPercent(upto)))
    end
    return { blocks = blocks, asks = asks, later = later }
end

--- What one step's page says (pure): its blocks (XrayPage), and the two
--- buttons that lead away from it. A button with nothing that way has no `to`.
--- @param steps table from historySteps
--- @param index number the step (0: the page that says every step is ahead)
--- @param revealed boolean the reader has said yes to the steps ahead
--- @return table { blocks, earlier = { text, to }, later = { text, to, asks } }
function XrayBrowser.historyPage(steps, index, revealed)
    local step = steps[index]
    local blocks = {}
    local function quiet(text) blocks[#blocks + 1] = { kind = "quiet", text = text } end
    if step then
        blocks[1] = { kind = "title", text = historyHead(step) }
        if step.ahead then
            quiet("\u{26A0} " .. _("Beyond your reading position, may contain spoilers."))
        elseif step.installed then
            quiet(_("Your X-Ray shows this now."))
        end
        local since = step.since
        if since.intro and not step.intro then
            quiet(_("Unchanged since the introduction."))
        elseif not since.intro and since.cov < step.cov - 0.001 then
            quiet(T(_("Unchanged since %1."), historyPercent(since.cov)))
        end
        for _idx, piece in ipairs(step.pieces or { { kind = "text", text = step.text } }) do
            blocks[#blocks + 1] = piece
        end
    else
        blocks[1] = { kind = "text", text = _("Every version carrying this entry is beyond your reading position.") }
    end
    local before, after = steps[index - 1], steps[index + 1]
    local page = { blocks = blocks }
    if before then
        page.earlier = { to = index - 1, text = "◀ " .. T(_("Earlier (%1)"), historyShort(before)) }
    else
        page.earlier = { text = "◀" }
    end
    if after and after.ahead and not revealed then
        page.later = { to = index + 1, asks = true, text = _("Later (asks first)") .. " ▶" }
    elseif after then
        page.later = { to = index + 1, text = T(_("Later (%1)"), historyShort(after)) .. " ▶" }
    else
        page.later = { text = "▶" }
    end
    return page
end

--- The versions of this book's X-Ray that carry an entry: its checkpoints and
--- the X-Ray the reader has now. The current lineage only: archived versions
--- are superseded lineages and snapshots from before an operation, and stay
--- under All versions. The entry is found by its name and its other names,
--- so a version that knew it under another one still counts; where things
--- stand is each version's own block of that kind.
--- @return table rows for historySteps
--- @return table|nil the X-Ray the reader has now
function XrayBrowser:_historyRows(item, category_key)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local file = self.metadata.book_file
    local names = { XrayParser.getItemName(item, category_key) }
    for _idx, a in ipairs(XrayParser.otherNames(item)) do names[#names + 1] = a end
    -- (a version from before the entry was there can hold another who shares a
    -- name with it: that one is not it)
    local find = ActionCache.sameEntryFinder(file, names, self.xray_data, true)
    item = self:_currentEntry(item, category_key)
    local id = XrayEntry.idOf(item)
    local rows = {}
    local function add(src, installed)
        if type(src.result) ~= "string" then return end
        local data = XrayParser.parse(src.result)
        if not data then return end
        local found, found_key, other_kind
        if isStatus(category_key) then
            for _i, cat in ipairs(XrayParser.getCategories(data)) do
                if isStatus(cat.key) and type(cat.items) == "table" and type(cat.items[1]) == "table" then
                    found, found_key = cat.items[1], cat.key
                    -- (the last version has the conclusion in this place: say so)
                    if cat.key ~= category_key then other_kind = cat.label end
                    break
                end
            end
        else
            -- An entry with a number: the one it is there, which another of its
            -- name is not. Where the number says nothing, by the names
            local other
            if id then found, other = XrayParser.counterpart(self.xray_data, data, category_key, item) end
            if found then
                found_key = category_key
            elseif not other and not XrayEntry.numberIn(id, XrayEntry.lineOf(self.xray_data), XrayEntry.lineOf(data)) then
                found, found_key = find(data, category_key)
            end
        end
        if not found then return end
        local cov = tonumber(src.progress_decimal) or 0
        if src.full_document then cov = 1 end
        local chapter = src.chapter_label
        if type(chapter) ~= "string" or chapter == "" then chapter = nil end
        -- The entry as its page words it, less what earlier books say of it:
        -- those lines are put in when a version is installed, so they would
        -- read as a change between a checkpoint and the reader's own X-Ray
        local shown = {}
        for k, v in pairs(found) do shown[k] = v end
        shown.background = nil
        local text, pieces = XrayParser.itemDetail(shown, found_key or category_key, { omit_connections = true })
        text = text:gsub("%s+$", "")
        local says = saysOf(shown, found_key or category_key, pieces)
        if other_kind then
            text = other_kind .. "\n\n" .. text
            table.insert(pieces, 1, { kind = "heading", text = other_kind })
        end
        rows[#rows + 1] = {
            cov = cov,
            ts = tonumber(src.timestamp) or 0,
            installed = installed or nil,
            intro = src.intro and true or nil,
            complete = (src.full_document or cov >= 0.995) and true or nil,
            chapter = chapter,
            text = text, pieces = pieces, says = says,
            kinds = require("koassistant.request.privacy_gates").stampedList(src),
        }
    end
    for _idx, rung in ipairs(ActionCache.getXrayLadder(file)) do add(rung) end
    local live = ActionCache.getXrayCache(file)
    if live and live.result then add(live, true) end
    return rows, live
end

--- How far into the book this X-Ray's versions may be shown without asking (a
--- fraction), or nil when nothing is held back: XrayRows.versionGate, the rule
--- the versions list asks before it opens one.
--- @param live table|false|nil the X-Ray the reader has (nil: read from disk)
function XrayBrowser:_historyGate(live)
    local features = self.metadata.configuration and self.metadata.configuration.features
    return (require("koassistant.xray.xray_rows").versionGate(self.metadata.book_file, self.ui, features, live))
end

--- An entry's history: the window. It opens on what each step added
--- (historyNews); Version by version shows the entry as it read at each, from
--- the one the reader's X-Ray shows now, and Earlier and Later walk them. What
--- lies past the reader's place asks, once for the window.
--- @param item table The entity (from the hosting view)
--- @param category_key string Its category
--- @param opts table|nil { name = what the window is titled with (an entry's
---   name by default; where things stand has none: its page's title), back =
---   the name on the button that closes the window (the entry's own page
---   under it); without one it says Close; connections = the entry's
---   (_connectionEntries); open = function(hit): the page of whom a step
---   names, once the window is closed (_showHit) }
function XrayBrowser:showEntityHistory(item, category_key, opts)
    if not (self.metadata and self.metadata.book_file) then return end
    local rows, live = self:_historyRows(item, category_key)
    if #rows == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No stored versions carry this entry."),
        })
        return
    end
    local steps, start = XrayBrowser.historySteps(rows, self:_historyGate(live or false))
    local name = tostring((opts and opts.name) or XrayParser.getItemName(item, category_key))
    local title = T(_("History: %1"), name)
    -- What any of these versions was built from, for a chat about words
    -- selected on a step's page
    local kinds, seen = {}, {}
    for _idx, r in ipairs(rows) do
        for _idx2, kind in ipairs(r.kinds) do
            if not seen[kind] then
                seen[kind] = true
                kinds[#kinds + 1] = kind
            end
        end
    end
    local back_text = _("Close")
    if opts and type(opts.back) == "string" and opts.back ~= "" then
        back_text = "← " .. require("koassistant.books.book_groups").shortName(opts.back)
    end
    -- The names a step mentions lead to their entries as the X-Ray has them
    -- now, whatever step that is: whom it does not know yet is no link
    local viewer
    local names = self:_namesIn(item, opts and opts.connections)
    local function onName(tapped, box)
        self:_openName(tapped, box, function(hit)
            UIManager:close(viewer)
            if opts and opts.open then return opts.open(hit) end
            self:_showHit(hit)
        end)
    end
    local revealed = false
    local function askFirst(on_yes)
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = _("The later versions are beyond your reading position and may contain spoilers.\n\nShow them?"),
            ok_text = _("Show them"),
            ok_callback = function()
                revealed = true
                on_yes()
            end,
        })
    end
    local function show(blocks, rows_of_buttons, place)
        if viewer then UIManager:close(viewer) end
        self:_showPage{
            title = title,
            blocks = blocks,
            buttons = rows_of_buttons,
            names = names, on_name = onName,
            place = place,
            describe = function()
                return { kind = "xray", text = XrayPage.text(blocks), kinds = kinds,
                    entry = { name = name, category = category_key } }
            end,
            on_open = function(window) viewer = window end,
        }
    end
    local back = { text = back_text, callback = function() UIManager:close(viewer) end }
    -- Where in the text a block begins, for the window to open there
    local function placeOf(blocks, index)
        local above = {}
        for i = 1, index - 1 do above[i] = blocks[i] end
        return { ratio = #XrayPage.text(above) / #XrayPage.text(blocks),
            words = require("koassistant.ui.viewer_place").anchor(XrayPage.text({ blocks[index] })) }
    end
    local showNews
    local function showStep(index)
        local page = XrayBrowser.historyPage(steps, index, revealed)
        local function stepButton(side)
            return {
                text = side.text,
                enabled = side.to ~= nil,
                callback = function()
                    if side.asks then return askFirst(function() showStep(side.to) end) end
                    showStep(side.to)
                end,
            }
        end
        show(page.blocks, {
            { stepButton(page.earlier), stepButton(page.later) },
            { { text = _("What changed"), callback = function() showNews() end }, back },
        })
    end
    showNews = function(at_later)
        local page = XrayBrowser.historyNews(steps, revealed, isStatus(category_key))
        local first = { {
            text = _("Version by version"),
            enabled = #steps > 1,
            callback = function() showStep(start) end,
        } }
        if page.asks then
            first[2] = {
                text = _("Later (asks first)") .. " ▶",
                callback = function() askFirst(function() showNews(true) end) end,
            }
        end
        show(page.blocks, { first, { back } }, at_later and placeOf(page.blocks, page.later or #page.blocks) or nil)
    end
    showNews()
end

--- Whether an entry can be illustrated (image round S8, D16): an entry of this
--- book's own installed X-Ray (the live main view: not a section, not a
--- checkpoint or other version; a carried row and another book's entry open
--- in their own views). Whether anybody can draw it yet is asked at the tap
--- (ImageGenerator.providerFirst), never here (B1045).
function XrayBrowser:_canIllustrate(item, category_key)
    -- (where things stand is no entry to draw: no name, no description)
    if isStatus(category_key) then return false end
    if self.scope or self.metadata.checkpoint or not self.metadata.book_file then return false end
    local plugin = self.metadata.plugin
    if type(item) ~= "table" or not (plugin and plugin.settings and self.metadata.configuration) then return false end
    local name = XrayParser.getItemName(item, category_key)
    return type(name) == "string" and name ~= ""
end

--- The pictures that show an entry of this book (B486), for its More… row:
--- { count, entry = the gallery's entry set }, nil when the X-Ray is not at
--- hand. Matched by the entry's names (ImageGenerator.picturesOf).
function XrayBrowser:_entryPictures(item, category_key)
    local file = self.metadata.book_file
    if not (file and type(item) == "table" and self.xray_data) then return nil end
    local ImageGenerator = require("koassistant.images.image_generator")
    local names, others, main, named = ImageGenerator.entryNames(self.xray_data, item, category_key)
    return {
        count = ImageGenerator.stackCount(ImageGenerator.picturesOf(file, names, others, main, nil, named)),
        entry = { book_file = file, names = names, others = others, main = main, named = named,
            title = XrayParser.getItemName(item, category_key) },
    }
end

--- "Move back to carried list" (B534): the way back out of "Add as a new
--- entry", so only for an entry on the hand-added record (B400). Background
--- lines prove nothing: every entry of this book that matches a carried name
--- gains them. The move itself needs a history to file the entry under.
--- @return table|nil the names it is on that record under (an update may have
---   named it anew since: XrayParser.ownersOf); nil when it is not offered
function XrayBrowser:_offersMoveBack(item, category_key)
    if self.scope or self.metadata.checkpoint or not self.metadata.book_file then return nil end
    if type(item) ~= "table" or type(item.background) ~= "table" or #item.background == 0 then return nil end
    local name = XrayParser.getItemName(item, category_key)
    if type(name) ~= "string" or name == "" then return nil end
    local by_hand = require("koassistant.artifacts.action_cache").getPromotedStubs(self.metadata.book_file)
    if by_hand[name:lower()] then return { name } end
    return XrayParser.ownersOf(self.xray_data, by_hand)[item]
end

--- Illustrate… (S8): the picture popup (B535, B537: a note for this picture,
--- the settings it is drawn with, as a tap of Generate Image shows them), then
--- the picture, drawn from the entry's description (the entry is the subject;
--- the book's identity per the Book info level, its Background and spoiler
--- posture as for a passage), with the note when the reader adds one.
function XrayBrowser:_illustrate(item, category_key)
    local plugin = self.metadata.plugin
    local configuration = self.metadata.configuration
    local file = self.metadata.book_file
    local ui = self.ui
    local BookSettings = require("koassistant.books.book_settings")
    local ImageGenerator = require("koassistant.images.image_generator")
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local ds = SafeDocSettings.resolve(file, ui)
    local features = (configuration and configuration.features) or {}
    -- A page opened from a lookup or a card carries the title alone: the
    -- author comes from the book's own properties then
    local title, author = self.metadata.title, self.metadata.book_author
    if not (type(author) == "string" and author ~= "") or not (type(title) == "string" and title ~= "") then
        local props = SafeDocSettings.overlayCustomProps(ds and ds:readSetting("doc_props"), file) or {}
        if not (type(title) == "string" and title ~= "") then title = props.title end
        if not (type(author) == "string" and author ~= "") and type(props.authors) == "string" then
            author = props.authors:gsub("\n", ", ")
        end
    end
    local gen_opts = {
        entry = require("koassistant.images.prompt_writer").entryMaterial(item, category_key),
        book_metadata = BookSettings.applyMetadataOverride({ title = title, author = author or "" }, ds),
        book_info_level = BookSettings.resolveBookInfoLevel(ds, features),
        book_privacy = require("koassistant.request.privacy_gates").overridesOf(ds),
        spoiler = BookSettings.resolveSpoilerFree(ds, features) or false,
        background = BookSettings.getBackground(ds),
        ui = ui,
        plugin = plugin,
    }
    local book_info = { file = file, title = title }
    local state = {}
    local function popup()
        require("koassistant.images.image_options").show(plugin, {
            title = T(_("Illustrate \"%1\""), XrayParser.getItemName(item, category_key)),
            writer = true,
            note = true,
            book = file,
            ui = ui,
            -- the entry drawn: its kept look is said in the popup (B883)
            subject = { data = self.xray_data, item = item, category_key = category_key },
            state = state,
            actions = {
                { text = _("Illustrate"), background_text = _("Illustrate in background"), callback = function(in_background)
                    gen_opts.note, gen_opts.start_away = state.note, in_background
                    require("ui/network/manager"):runWhenConnected(function()
                        if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
                        ImageGenerator.generate(nil, configuration, plugin.settings, book_info, gen_opts)
                    end)
                end },
            },
        })
    end
    -- (the same again, with its note, after a Cancel of the question that
    -- comes with Illustrate)
    gen_opts.back = popup
    -- the provider question first, when nobody can draw as the settings stand
    ImageGenerator.providerFirst(plugin, popup)
end

--- One popup for per-entry management (2026-08-09 unified entry-management
--- direction, "Manage…"): search terms + rename + move-back-to-carried;
--- merge-with-another-entry is the queued addition (needs an entity picker —
--- the dedup scan covers duplicate merges today). Replaces the per-op
--- detail-page buttons.
--- @param can_edit_terms boolean Search-terms row (searchable categories only)
--- @param view_payload table|nil { connections = resolved+deduped entries,
---   highlights = the reader's matching annotations } — the READ rows. The
---   popup is built before the connection block fills its list, so these are
---   closures over locals that are populated by the time a callback runs.
--- The rows of an entry's menu, built ONCE for the places that show it. The
--- entry's page: its own buttons are rows of this menu (a reading row says
--- which with `entry_button`, an id of Constants.XRAY_ENTRY_BUTTON_IDS, and
--- carries the page's shorter words as `short`), and More… on the page is the
--- menu without the rows the page shows (`ctx.shown`). A long press on the
--- entry's row in a list (`_showEntryMenu`): all of them, and what a row
--- starts comes back to the list.
--- @param ctx table { item, category_key, title, source, nav_context, viewer
---   (the entry's page when one is open: a reading row reads it when tapped,
---   so the page may set it after its buttons are built), can_edit_terms,
---   connections, highlights, chat_text and hl_record (the page's own text
---   for a chat, built with the page), breadcrumb, on_page, leave_for =
---   function(hit): from the entry's page to the page of whom a card shows,
---   with the way back; shown = the ids the page shows as buttons,
---   only = the ids to build and nothing else (the page asking for its
---   buttons), close = function that closes the menu }
--- @return table rows for a ButtonDialog
function XrayBrowser:_entryMenuRows(ctx)
    local self_ref = self
    local item, category_key, title = ctx.item, ctx.category_key, ctx.title
    local source, nav_context, viewer = ctx.source, ctx.nav_context, ctx.viewer
    local close = ctx.close
    local from_list = not ctx.on_page
    local left_out, only = ctx.shown or {}, ctx.only
    local function wanted(id)
        return not left_out[id] and (only == nil or only[id] == true)
    end
    local buttons = {}
    -- Shared gates (hoisted 2026-08-17 for the History row): live main views
    -- only for WRITE ops; History is a read view, offered from checkpoint
    -- views too (same walk), sections excluded (main-lineage versions would
    -- mislead about a section entity)
    local live_main = self:_editableMain()
    -- What can be done with it follows what it is: where things stand has no
    -- name to change, join or look for in another book, an event has a title
    local kind = XrayParser.kindOf(category_key)
    local entry_name = pageName(item, category_key, title)
    local named = kind ~= "status" and type(entry_name) == "string" and entry_name ~= ""
    local searchable = not DISTRIBUTION_EXCLUDED[category_key]
    -- Reading rows, in one order everywhere. From the page a row keeps the
    -- page's way back and its arrows; from a list it comes back to the list.
    if searchable and wanted("appearances") then
        table.insert(buttons, {{
            text = _("Chapter Appearances"),
            entry_button = "appearances",
            short = _("Appearances"),
            callback = function()
                close()
                if self_ref.ui and self_ref.ui.document then
                    local opts
                    if from_list then
                        opts = { nav_context = nav_context, from_list = true }
                    else
                        -- (the page stays visible as a loading screen while the
                        -- distribution computes, then closes in _buildDistributionView)
                        opts = { source = source, nav_context = nav_context, dismiss_viewer = ctx.viewer }
                    end
                    self_ref:showItemDistribution(item, category_key, entry_name, opts)
                else
                    self_ref:_showReaderRequired({
                        category_key = category_key,
                        item_name = entry_name,
                        item_id = XrayEntry.idOf(item),
                    })
                end
            end,
        }})
    end
    if searchable and wanted("wiki")
            and self.metadata.plugin and self.metadata.configuration and self.metadata.book_file then
        local wiki_cached, kept_as = self:_entryWiki(category_key, item.name or item.term or "", item)
        table.insert(buttons, {{
            text = wiki_cached and _("View AI Wiki") or _("AI Wiki"),
            entry_button = "wiki",
            callback = function()
                close()
                local from, back
                if from_list then back = { from_list = true } else from = source end
                if wiki_cached then
                    self_ref:showWikiViewer(item, category_key, wiki_cached, title, from, nav_context, back, kept_as)
                else
                    self_ref:runWikiForItem(item, category_key, title, from, nav_context, back)
                end
            end,
        }})
    end
    if wanted("chat") and self.metadata.plugin and self.metadata.configuration then
        table.insert(buttons, {{
            text = _("Chat about this"),
            entry_button = "chat",
            callback = function()
                close()
                -- (a page worked its text out when it was built)
                local chat_text, hl_record = ctx.chat_text, ctx.hl_record
                if not chat_text then
                    local _all
                    _all, hl_record = self_ref:_entryHighlights(item, category_key)
                    chat_text = self_ref:_entryChatText(item, category_key, hl_record)
                end
                self_ref:chatAboutItem(chat_text, {
                    name = entry_name,
                    category = (nav_context and nav_context.category_label) or category_key,
                    highlights = hl_record,
                    status = kind == "status" or nil,
                })
            end,
        }})
    end
    -- History through checkpoints (maintainer request 2026-08-17): mechanical
    -- per-entity walk across the current lineage (ladder rungs + installed);
    -- only offered when rungs exist (O(1) header count): ring archives are
    -- out of the walk, so a ring-only book has no history to show
    if wanted("history") and not self.scope and (named or kind == "status") and self.metadata.book_file then
        local ActionCache = require("koassistant.artifacts.action_cache")
        local vcount = ActionCache.getXrayLadderCount(self.metadata.book_file) or 0
        if vcount > 0 then
            table.insert(buttons, {{
                text = _("History through checkpoints…"),
                entry_button = "history",
                short = _("History"),
                callback = function()
                    close()
                    -- (from the entry's page the window closes onto that page)
                    self_ref:showEntityHistory(item, category_key, {
                        name = entry_name, back = not from_list and entry_name or nil,
                        connections = ctx.connections, open = ctx.leave_for,
                    })
                end,
            }})
        end
    end
    -- The entry's connections, each with what ties the two, in a popup: over
    -- the page, or over the list the row was held in. Highlights are a row
    -- for the same reason: worth reading, not worth spending the page on.
    if wanted("connections") and type(ctx.connections) == "table" and #ctx.connections > 0 then
        table.insert(buttons, {{
            text = T(_("List connections (%1)…"), #ctx.connections),
            entry_button = "connections",
            short = T(_("Connections (%1)"), #ctx.connections),
            callback = function()
                close()
                local owner
                if not from_list then
                    owner = {
                        item = item, category_key = category_key, title = title,
                        source = source, nav_context = nav_context,
                        breadcrumb = ctx.breadcrumb, viewer = ctx.viewer,
                    }
                end
                self_ref:_showConnections(ctx.connections, owner, title, category_key)
            end,
        }})
    end
    if wanted("highlights") and type(ctx.highlights) == "table" and #ctx.highlights > 0 then
        table.insert(buttons, {{
            text = T(_("Your highlights (%1)…"), #ctx.highlights),
            entry_button = "highlights",
            short = T(_("Highlights (%1)"), #ctx.highlights),
            callback = function()
                close()
                local body = {}
                for _idx, hl in ipairs(ctx.highlights) do
                    body[#body + 1] = "> " .. hl
                end
                local shown = title or _("Your highlights")
                local text = table.concat(body, "\n\n")
                UIManager:show(TextViewer:new{
                    title = shown,
                    text = text,
                    -- (words selected here take them along only as allowed)
                    _koassistant_window = { kind = "viewer", title = shown, text = text, kinds = { "highlights" } },
                    width = Screen:getWidth() * 0.9,
                    height = Screen:getHeight() * 0.8,
                })
            end,
        }})
    end
    -- Illustrate… (image round S8): a picture of this entry, drawn from its
    -- description through the prompt writer (image_generator.lua); beside it
    -- the pictures that show this entry (B486: drawn from it, or from a
    -- passage that names it), in the gallery's grid
    local picture_row = {}
    local pictures = wanted("pictures") and named and self.metadata.book_file
        and self:_entryPictures(item, category_key)
    if pictures and pictures.count > 0 then
        picture_row[#picture_row + 1] = {
            text = T(_("Pictures (%1)…"), pictures.count),
            entry_button = "pictures",
            callback = function()
                close()
                require("koassistant.images.image_browser").show({ entry = pictures.entry })
            end,
        }
    end
    if wanted("illustrate") and self:_canIllustrate(item, category_key) then
        picture_row[#picture_row + 1] = {
            text = _("Illustrate…"),
            entry_button = "illustrate",
            callback = function()
                close()
                self_ref:_illustrate(item, category_key)
            end,
        }
    end
    if #picture_row > 0 then table.insert(buttons, picture_row) end
    -- "→ Group": this entry in the group's other books. On the page only: the
    -- jump carries the page's own location, the entry's identity, so the
    -- next book resolves it even under another name. An event, or where things
    -- stand, is this book's alone.
    if ctx.on_page and wanted("group") and kind == "entry"
        and not self.scope and not self.metadata.checkpoint
        and self.metadata.plugin and self.metadata.book_file
        and self.metadata.plugin._inBookGroup
        and self.metadata.plugin:_inBookGroup(self.metadata.book_file) then
        local plugin_ref = self.metadata.plugin
        local group_file = self.metadata.book_file
        table.insert(buttons, {{
            text = "→ " .. _("Group"),
            entry_button = "group",
            callback = function()
                close()
                local jump_location = self_ref.location
                plugin_ref:_showGroupMembersPopup(group_file, "xray", {
                    location = jump_location,
                    -- G2 round 2: rows open the member's entry as the
                    -- read-only entry view over this page; the switch lives
                    -- inside it (before_open + return_to serve that switch)
                    entry_view = true,
                    -- Q16: the other X-Ray's up-arrow at root returns here
                    return_to = { book_file = group_file, title = self_ref.metadata.title,
                        location = jump_location },
                    before_open = function()
                        self_ref:_dismissDetail(ctx.viewer)
                        if self_ref.menu then UIManager:close(self_ref.menu) end
                    end,
                })
            end,
        }})
    end
    -- (the page asking for its own buttons: no more than those)
    if only then return buttons end
    -- Split the reading rows above from the ops below (maintainer 2026-08-18).
    -- ButtonTable already rules between every row, so a disabled row reads as
    -- the double line asked for, and labelling it says WHY the split is there.
    local ops_start = #buttons
    -- B533: the entry's names, what each matches, Rename… and Reset in one
    -- screen (Rename is on live main views only: its commit writes the MAIN
    -- artifact; the screen offers what the view allows). An event or an
    -- argument is not looked for in the text: it has a title to change, and
    -- the screen only once it has another to go back to.
    if ctx.can_edit_terms or (live_main and named) then
        local rename_only = false
        if not searchable then
            local rec = XrayParser.recordOf(require("koassistant.artifacts.action_cache").getUserAliases(
                self.metadata.book_file), item, entry_name)
            rename_only = #XrayBrowser.nameRows(item, category_key, rec) < 2
        end
        table.insert(buttons, {{
            text = searchable and _("Names and matching…") or rename_only and _("Rename…") or _("Names…"),
            callback = function()
                close()
                if rename_only then
                    self_ref:_renameEntity(item, category_key, self_ref:_shownDetail())
                else
                    self_ref:editSearchTerms(item, category_key, title, source, nav_context)
                end
            end,
        }})
    end
    -- Look in pictures… (B883): how this person looks in every picture of
    -- the book, in the reader's own words (typed, or drafted on a tap and
    -- changed), kept with the book and never touched by an X-Ray update. For
    -- a person where Illustrate… is offered; with a kept look the row says
    -- where it was kept.
    if named and require("koassistant.images.prompt_writer").isPerson(category_key)
            and self:_canIllustrate(item, category_key) then
        local ImageOptions = require("koassistant.images.image_options")
        local book_file = self.metadata.book_file
        table.insert(buttons, {{
            text = ImageOptions.lookLabel(require("koassistant.images.image_generator").lookOf(
                book_file, self.ui, self.xray_data, item, category_key)),
            callback = function()
                close()
                ImageOptions.showLook(self_ref.metadata.plugin, {
                    file = book_file, ui = self_ref.ui, data = self_ref.xray_data,
                    item = item, category_key = category_key,
                })
            end,
        }})
    end
    -- Merge with another entry (2026-08-09 round): the dedup flow's manual
    -- picker, seeded with THIS entry: same keep/AI-merge options and the
    -- same commit (+ ring archive). The entry page stays under the pick, so
    -- Cancel and Back land on it; only a merge that lands rebuilds the
    -- browser (it rewrote the data the stacked pages hold), onto the kept
    -- entry, as rename and link do. (Of the kinds that flow takes: two events
    -- are never one.)
    if kind == "entry" and live_main and named and self.metadata.plugin then
        table.insert(buttons, {{
            text = _("Merge with another entry…"),
            callback = function()
                close()
                local book_file = self_ref.metadata.book_file
                require("koassistant.xray.xray_dedup").startFlow({
                    file = book_file,
                    ui = self_ref.ui,
                    plugin = self_ref.metadata.plugin,
                    configuration = self_ref.metadata.configuration,
                    title = self_ref.metadata.title,
                    author = self_ref.metadata.book_author,
                    manual_seed = { cat_key = category_key, name = entry_name, id = XrayEntry.idOf(item) },
                    on_merged = function(keep_name)
                        -- Only while this browser still shows this book's
                        -- live X-Ray (an AI merge lands seconds later); the
                        -- reload reads the names the commit moved over
                        if not self_ref:reloadLiveMain(book_file) then return end
                        local shown = self_ref._detail_viewer
                        if shown and UIManager:isWidgetShown(shown) then
                            self_ref:_dismissDetail(shown)
                        end
                        self_ref:_rebuildToDetail(category_key, keep_name)
                    end,
                })
            end,
        }})
    end
    -- Link with a group member's entry (2026-08-09 round, cross-book
    -- identity): each side gains the other's names as aliases, so group
    -- navigation, carry/wake matching and future folds treat them as one
    -- entity. Aliases only: no content copied, no request made.
    if kind == "entry" and live_main and named and self.metadata.plugin
        and self.metadata.plugin._inBookGroup
        and self.metadata.plugin:_inBookGroup(self.metadata.book_file) then
        table.insert(buttons, {{
            text = _("Link with a group member's entry…"),
            callback = function()
                close()
                self_ref:_linkEntityFlow(item, category_key, entry_name, viewer)
            end,
        }})
    end
    -- "Move back to carried list": the way back out of "Add as its own entry"
    -- (round 27 maintainer: "it could easily be done by accident and there is
    -- no way back"). Offered only for entries added by hand (_offersMoveBack).
    -- A native entry of THIS book would be mislabeled there; removing one of
    -- those is the separate "edit/delete X-Ray entries" question. Undo is
    -- LOCAL: a fold that already copied this forward is not rewritten, exactly
    -- like any other later edit.
    local by_hand = self:_offersMoveBack(item, category_key)
    if by_hand then
        local demote_name = XrayParser.getItemName(item, category_key)
        if type(demote_name) == "string" and demote_name ~= "" then
            table.insert(buttons, {{
                text = _("Move back to carried list"),
                callback = function()
                    close()
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = T(_("Move \"%1\" out of this book's X-Ray and back to the carried list?\nIts history from earlier books is kept, and its entry page can add it back."), demote_name),
                        ok_text = _("Move"),
                        ok_callback = function()
                            self_ref:_dismissDetail(viewer)
                            if self_ref:_commitDormantOp(
                                function(data)
                                    return XrayParser.demoteToStub(data, category_key, demote_name,
                                        XrayParser.whoIs(data, category_key, item))
                                end,
                                T(_("\"%1\" moved back to the carried list."), demote_name)) then
                                -- B400: the way back out of "Add as a new
                                -- entry" forgets that it was added by hand
                                for _idx, kept_as in ipairs(by_hand) do
                                    require("koassistant.artifacts.action_cache").clearPromotedStub(
                                        self_ref.metadata.book_file, kept_as)
                                end
                                -- Back to root: the entry this page rendered no
                                -- longer exists, and the pages under it hold
                                -- item tables that still list it
                                while #self_ref.nav_stack > 0 do self_ref:navigateBack() end
                            end
                        end,
                    })
                end,
            }})
        end
    -- "Not the same as in another book…" (B1026): the way back out of a join,
    -- offered where the entry's text has a line from another book. (An entry
    -- added by hand IS that book's: the row above is its way back.)
    elseif kind == "entry" and live_main and named
            and #XrayParser.rowsOfLines(item, category_key, function() end) > 0 then
        table.insert(buttons, {{
            text = _("Not the same as in another book…"),
            callback = function()
                close()
                self_ref:_partFlow(item, category_key, entry_name)
            end,
        }})
    end
    if ops_start > 0 and #buttons > ops_start then
        table.insert(buttons, ops_start + 1,
            {{ text = _("Edit this entry:"), enabled = false }})
    end
    return buttons
end

--- "Not the same as in another book…" (B1026): the carry, an AI merge or a
--- link took the entry for somebody of another book, and the reader knows
--- better. One of them there: the question at once; several: which one first.
--- Kept apart as by "Never suggest this pair": what came with that one goes
--- off the entry and onto the carried list, and a link by hand takes the word
--- back. Free, nothing is sent.
function XrayBrowser:_partFlow(item, category_key, entry_name)
    local self_ref = self
    local ActionCache = require("koassistant.artifacts.action_cache")
    local file = self.metadata.book_file
    local rows = XrayParser.rowsOfLines(item, category_key, function(book)
        local px = ActionCache.parsedXrayFor(book)
        return px and px.data
    end)
    local function ask(row)
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = T(_("Keep \"%1\" apart from \"%2\" in %3?\n\nWhat %3 says is taken off this entry, with the names that came with it, and goes back to the carried list. The two stay separate until you link them there."),
                entry_name, row.name, row.source),
            ok_text = _("Keep apart"),
            ok_callback = function()
                ActionCache.addNeverMergePair(file, row.name, entry_name)
                -- (one the reader took off the list before is wanted there now)
                ActionCache.clearRemovedStub(file, row.name)
                if self_ref:_commitDormantOp(function(data)
                        return XrayParser.partFrom(data, row, ActionCache.getNeverMergePairs(file))
                    end, T(_("\"%1\" and \"%2\" will stay separate"), entry_name, row.name)) then
                    local shown = self_ref:_shownDetail()
                    if shown then self_ref:_dismissDetail(shown) end
                    self_ref:_rebuildToDetail(category_key, entry_name, XrayEntry.idOf(item))
                end
            end,
        })
    end
    if #rows == 1 then return ask(rows[1]) end
    local dialog
    local buttons = {}
    for _idx, row in ipairs(rows) do
        buttons[#buttons + 1] = {{
            text = T(_("%1 (%2)"), row.name, row.source),
            align = "left",
            callback = function()
                UIManager:close(dialog)
                ask(row)
            end,
        }}
    end
    dialog = ButtonDialog:new{
        title = T(_("\"%1\" is not the same as:"), entry_name),
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--- More… on an entry's page, hanging from its button: the rows of the
--- entry's menu the page does not show as buttons (`view_payload.shown`).
--- Which buttons the page shows and how it offers its connections are rows of
--- the page's gear. A tap outside closes it. (The menu of a long press on a
--- list row stays in the middle: _showEntryMenu.)
function XrayBrowser:_showEntityManagePopup(item, category_key, title, source, nav_context, viewer, can_edit_terms, view_payload)
    local ButtonDialog = require("ui/widget/buttondialog")
    local self_ref = self
    local dialog
    local payload = view_payload or {}
    local function close() UIManager:close(dialog) end
    local buttons = self:_entryMenuRows({
        item = item, category_key = category_key, title = title,
        source = source, nav_context = nav_context, viewer = viewer,
        can_edit_terms = can_edit_terms,
        connections = payload.connections, highlights = payload.highlights,
        chat_text = payload.chat_text, hl_record = payload.hl_record,
        breadcrumb = payload.breadcrumb, shown = payload.shown,
        leave_for = payload.leave_for,
        on_page = true,
        close = close,
    })
    if #buttons == 0 then return end
    for _idx, button_row in ipairs(buttons) do
        for _idx2, button in ipairs(button_row) do button.align = "left" end
    end
    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        -- (no title: the page it hangs in names the entry)
        anchor = function()
            local button = viewer and viewer.button_table and viewer.button_table:getButtonById("more")
            if button then return button.dimen, true end
        end,
    }
    UIManager:show(dialog)
end

--- The entry's menu for a row held in a list: what the entry's page offers,
--- without opening the page. It stands in the middle of the screen under the
--- entry's name, and whatever a row of it opens comes back to the list.
--- @param row table the held row (its `entry_ref`: entryRow)
function XrayBrowser:_showEntryMenu(row)
    local ref = row and row.entry_ref
    if not ref or not self.menu then return end
    -- (the row may be from before a change of the entry's names: B940)
    local held = self:_currentEntry(ref.item, ref.category_key,
        ref.nav_context and ref.nav_context.items and ref.nav_context.index)
    if held ~= ref.item then
        ref = { item = held, category_key = ref.category_key, title = ref.title, nav_context = ref.nav_context }
    end
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function close() UIManager:close(dialog) end
    local name = XrayParser.getItemName(ref.item, ref.category_key) or ref.title
    local buttons = self:_entryMenuRows({
        item = ref.item, category_key = ref.category_key, title = ref.title,
        nav_context = ref.nav_context,
        can_edit_terms = self.metadata.book_file ~= nil and not DISTRIBUTION_EXCLUDED[ref.category_key],
        connections = self:_connectionEntries(ref.item, ref.category_key),
        highlights = (self:_entryHighlights(ref.item, ref.category_key)),
        close = close,
    })
    if #buttons == 0 then return end
    for _idx, button_row in ipairs(buttons) do
        for _idx2, button in ipairs(button_row) do button.align = "left" end
    end
    dialog = ButtonDialog:new{
        -- (a dialog's title wraps and this one is as narrow as its rows: an
        -- event's name can be a sentence)
        title = require("koassistant.books.book_groups").shortName(name),
        title_align = "center",
        buttons = buttons,
        shrink_unneeded_width = true,
    }
    UIManager:show(dialog)
    return dialog
end

--- Manage ▸ Link, step 1: pick a group member (X-Ray'd members enabled).
--- The flow: member → their entry (same category family) → confirm → alias
--- bridge written BOTH ways, remote book first.
function XrayBrowser:_linkEntityFlow(item, category_key, link_name, viewer)
    local BookGroups = require("koassistant.books.book_groups")
    local ActionCache = require("koassistant.artifacts.action_cache")
    local ButtonDialog = require("ui/widget/buttondialog")
    local book_file = self.metadata.book_file
    local self_ref = self
    -- This entry's identity handles (name + aliases) — what the member gains
    local our_names = { link_name }
    for _idx, a in ipairs(type(item.aliases) == "table" and item.aliases or {}) do
        if type(a) == "string" and a ~= "" then our_names[#our_names + 1] = a end
    end
    local seen_paths, mates = { [book_file] = true }, {}
    for _g, group in ipairs(BookGroups.groupsFor(book_file)) do
        for _i, path in ipairs(group.books) do
            if not seen_paths[path] then
                seen_paths[path] = true
                mates[#mates + 1] = path
            end
        end
    end
    if #mates == 0 then return end
    local family = XrayParser.CATEGORY_FAMILY[category_key] or category_key
    -- A later volume the series holds back says so and asks first, as in the
    -- group's member list: step 2 lists its names, and marks which of them
    -- this entry already is (B1020)
    local GroupsUI = require("koassistant.books.book_groups_ui")
    local held = ActionCache.heldBackLaterFiles(book_file)
    local mate_dialog
    local rows = {}
    for _idx, path in ipairs(mates) do
        local captured = path
        local mate_title = BookGroups.displayTitle(captured, self.ui)
        local ok, entry = pcall(ActionCache.getXrayCache, captured)
        if ok and entry and entry.result then
            local function pick()
                self_ref:_linkPickRemote(captured, mate_title, entry, family,
                    category_key, link_name, our_names, viewer,
                    XrayParser.whoIs(self_ref.xray_data, category_key, item))
            end
            rows[#rows + 1] = {{ text = held[captured] and GroupsUI.laterLabel(mate_title) or mate_title,
                align = "left",
                callback = function()
                    UIManager:close(mate_dialog)
                    if held[captured] then GroupsUI.confirmLaterVolume(mate_title, pick) else pick() end
                end }}
        else
            rows[#rows + 1] = {{ text = mate_title .. " " .. _("(no X-Ray)"),
                align = "left", enabled = false }}
        end
    end
    rows[#rows + 1] = {{ text = _("Cancel"),
        callback = function() UIManager:close(mate_dialog) end }}
    mate_dialog = ButtonDialog:new{
        title = T(_("Link \"%1\" with an entry in…"), link_name),
        buttons = rows,
    }
    UIManager:show(mate_dialog)
end

--- Manage ▸ Link, step 2: pick the member's entry — same category FAMILY
--- (people never link to glossary terms, the wake-pass scoping), the entry
--- already matching our identity marked "(already linked)".
function XrayBrowser:_linkPickRemote(member_file, member_title, entry, family,
        category_key, link_name, our_names, viewer, link_who)
    local ButtonDialog = require("ui/widget/buttondialog")
    local parsed = XrayParser.parse(entry.result)
    if not parsed or parsed.error then
        UIManager:show(InfoMessage:new{
            text = _("That book's X-Ray could not be parsed."), timeout = 3 })
        return
    end
    local self_ref = self
    local existing, _key, _at, unsure = require("koassistant.artifacts.action_cache").sameEntryFinder(
        self.metadata.book_file, our_names, self.xray_data)(parsed, category_key)
    -- (one that merely shares a nickname with it, B1026: the link is what says so)
    if unsure then existing = nil end
    local dialog
    local rows = {}
    for _idx, cat in ipairs(XrayParser.getCategories(parsed)) do
        if (XrayParser.CATEGORY_FAMILY[cat.key] or cat.key) == family
            and type(cat.items) == "table" then
            for _i, it in ipairs(cat.items) do
                local nm = XrayParser.getItemName(it, cat.key)
                if type(nm) == "string" and nm ~= "" then
                    if existing and it == existing then
                        rows[#rows + 1] = {{ text = nm .. " " .. _("(already linked)"),
                            align = "left", enabled = false }}
                    else
                        local c_it, c_key, c_nm = it, cat.key, nm
                        rows[#rows + 1] = {{ text = nm, align = "left",
                            callback = function()
                                UIManager:close(dialog)
                                self_ref:_confirmLink(member_file, member_title,
                                    entry, parsed, c_it, c_key, c_nm,
                                    category_key, link_name, our_names, viewer, link_who)
                            end }}
                    end
                end
            end
        end
    end
    if #rows == 0 then
        UIManager:show(InfoMessage:new{
            text = T(_("\"%1\" has no named entries in this category family."), member_title),
            timeout = 3 })
        return
    end
    rows[#rows + 1] = {{ text = _("Cancel"),
        callback = function() UIManager:close(dialog) end }}
    dialog = ButtonDialog:new{
        title = T(_("Link \"%1\" with which entry of \"%2\"?"), link_name, member_title),
        buttons = rows,
    }
    UIManager:show(dialog)
end

--- Manage ▸ Link, step 3: confirm, then commit — REMOTE side first (its
--- failure leaves this book untouched), then the local side via the
--- dormant-op commit. Both sides ring-archive their pre-link version.
function XrayBrowser:_confirmLink(member_file, member_title, entry, parsed,
        r_item, r_cat, r_name, category_key, link_name, our_names, viewer, link_who)
    local ConfirmBox = require("ui/widget/confirmbox")
    local self_ref = self
    UIManager:show(ConfirmBox:new{
        text = T(_("Link \"%1\" (this book) with \"%2\" (%3)?\nEach book's entry gains the other's names as aliases, so group navigation and future AI merges treat them as the same. No content is copied."),
            link_name, r_name, member_title),
        ok_text = _("Link"),
        ok_callback = function()
            self_ref:_commitLink(member_file, member_title, entry, parsed,
                r_item, r_cat, r_name, category_key, link_name, our_names, viewer, link_who)
        end,
    })
end

function XrayBrowser:_commitLink(member_file, member_title, entry, parsed,
        r_item, r_cat, r_name, category_key, link_name, our_names, viewer, link_who)
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local json = require("json")
    local their_names = { r_name }
    for _idx, a in ipairs(type(r_item.aliases) == "table" and r_item.aliases or {}) do
        if type(a) == "string" and a ~= "" then their_names[#their_names + 1] = a end
    end
    -- The reader's last word, in either book: an earlier Never for the two goes
    local ActionCache = require("koassistant.artifacts.action_cache")
    local book_file = self.metadata.book_file
    local apart_there = ActionCache.neverPairsBetween(member_file, parsed, { r_name }, our_names)
    local apart_here = ActionCache.neverPairsBetween(book_file, self.xray_data, { link_name }, their_names)
    local r_who = XrayParser.whoIs(parsed, r_cat, r_item)
    if not XrayParser.addItemAliases(parsed, r_cat, r_name, our_names, r_who) then
        UIManager:show(InfoMessage:new{
            text = _("That entry changed on disk. Reopen and retry."), timeout = 3 })
        return
    end
    local okj, member_json = pcall(json.encode, parsed, { pretty = true, indent = true })
    if not okj or type(member_json) ~= "string" then
        UIManager:show(InfoMessage:new{
            text = _("Failed to serialize the member's X-Ray."), timeout = 3 })
        return
    end
    -- Continuity meta, the dedup commit's convention: the fresh timestamp
    -- marks the modification, everything else rides through
    local meta = {}
    for k, v in pairs(entry) do meta[k] = v end
    meta.result, meta.timestamp, meta.progress_decimal = nil, nil, nil
    local ok_remote = WriteBack.commitXray(member_file, member_json,
        entry.progress_decimal or 0, meta, {
            prev = entry,
            features = (self.metadata.configuration and self.metadata.configuration.features) or {},
            refresh_fn = function()
                -- No-op unless that book's browser is somehow live
                require("koassistant.xray.xray_browser"):reloadLiveMain(member_file)
            end,
        })
    if not ok_remote then
        UIManager:show(InfoMessage:new{
            text = _("Could not write the member book's X-Ray. Nothing was linked."),
            timeout = 4 })
        return
    end
    -- B267 (B394 slice 6): the member's built checkpoints take the link too,
    -- or its next install would drop these names again
    WriteBack.replayIntoRungs(member_file, WriteBack.aliasEdit(r_cat, r_name, our_names, r_who))
    ActionCache.removeNeverMergePairs(member_file, apart_there)
    self:_dismissDetail(viewer)
    if self:_commitDormantOp(
        function(data)
            return XrayParser.addItemAliases(data, category_key, link_name, their_names, link_who)
        end,
        T(_("Linked \"%1\" with \"%2\" (%3)."), link_name, r_name, member_title)) then
        ActionCache.removeNeverMergePairs(book_file, apart_here)
        WriteBack.replayIntoRungs(book_file,
            WriteBack.aliasEdit(category_key, link_name, their_names, link_who))
        self:_rebuildToDetail(category_key, link_name, link_who and link_who.id)
    else
        -- The remote write landed; only this book's side is missing
        UIManager:show(InfoMessage:new{
            text = _("The member book was linked, but this book's write failed. Run the link again to finish this side."),
            timeout = 5 })
    end
end

--- Reset navigation to a freshly built root in ONE switchItemTable — after a
--- commit rewrote the data, every stacked page holds stale item tables.
function XrayBrowser:_unwindToRoot()
    if not self.menu then return end
    self.nav_stack = {}
    self.location = nil
    self.page = nil
    self:_plainRows()
    local base_paths = self._level_up and 1 or 0
    while #self.menu.paths > base_paths do table.remove(self.menu.paths) end
    self.menu:switchItemTable(self:buildMainTitle(), self:buildCategoryItems(), -1)
end

--- Rebuild root → category → detail for a named entry synchronously — the
--- switchItemTable calls batch into one repaint (the search-return pattern).
--- Shared by rename and link, which change an entry and stay on it.
--- @param id number|nil The entry's id: another entry may bear the name
function XrayBrowser:_rebuildToDetail(category_key, name, id)
    if not self.menu then return end
    self:_unwindToRoot()
    local category
    for _idx, cat in ipairs(XrayParser.getCategories(self.xray_data) or {}) do
        if cat.key == category_key then
            category = cat
            self:showCategoryItems(cat)
            break
        end
    end
    for i, it in ipairs(category and category.items or {}) do
        if XrayParser.getItemName(it, category_key) == name and (not id or XrayEntry.idOf(it) == id) then
            -- (as from a tap on its row: with its neighbours for the arrows)
            self:showItemDetail(it, category_key, name, nil, { items = category.items, index = i,
                category_key = category_key, category_label = category.label })
            break
        end
    end
end

--- Rename input (Manage ▸ Rename…): pre-filled with the current name.
function XrayBrowser:_renameEntity(item, category_key, viewer)
    local old_name = XrayParser.getItemName(item, category_key)
    if type(old_name) ~= "string" or old_name == "" then return end
    local self_ref = self
    local input
    input = InputDialog:new{
        title = T(_("Rename \"%1\""), old_name),
        input = old_name,
        description = XrayParser.kindOf(category_key) == "event"
            and _("The old title is kept with it, so you can go back to it.")
            or _("The old name is kept as an alias, so the AI still knows who this is in updates and merges."),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function()
                UIManager:close(input)
            end },
            { text = _("Rename"), is_enter_default = true, callback = function()
                local new_name = input:getInputText()
                new_name = new_name and new_name:match("^%s*(.-)%s*$") or ""
                UIManager:close(input)
                if new_name == "" or new_name == old_name then return end
                self_ref:_commitRename(category_key, old_name, new_name, viewer,
                    XrayParser.whoIs(self_ref.xray_data, category_key, item))
            end },
        }},
    }
    UIManager:show(input)
    input:onShowKeyboard()
end

--- Commit a rename: artifact via the dedup commit pattern (ring-archive =
--- built-in undo), then re-key the name-keyed side stores (wiki, search
--- terms, never-merge), then the rename record (B533): the AI's name, which
--- Reset restores and a rebuild renames again, and the names the reader
--- typed, which stay theirs to delete. The old name stays an alias the model
--- sees and keeps matching; the names screen shows it as a row, where the
--- reader can stop matching it (the "Andy" case: a nickname that would match
--- strangers in the running text). Whatever is still kept under a name the
--- entry had before comes along. Then the names screen of the renamed entry.
--- @param who table|nil XrayParser.whoIs': when another entry bears the old name
---   it keeps it, and the records kept under it
function XrayBrowser:_commitRename(category_key, old_name, new_name, viewer, who)
    local book_file = self.metadata.book_file
    local ActionCache = require("koassistant.artifacts.action_cache")
    local shared = who ~= nil and who.shared == true
    local place = XrayParser.placeOf(self.xray_data, category_key, old_name, who)
    local item = place and self.xray_data[category_key][place]
    -- Read before the record moves: the AI's name (the first rename's old
    -- name) and the names the reader typed so far
    local all = ActionCache.getUserAliases(book_file)
    local before = XrayParser.recordOf(all, item, old_name) or {}
    local typed_before = {}
    for _idx, t in ipairs(type(before.typed) == "table" and before.typed or {}) do
        if type(t) == "string" then typed_before[t:lower()] = true end
    end
    -- (a record two entries share says nothing of who renamed this one)
    local ai_name = not shared and type(all[old_name]) == "table" and all[old_name].ai_name
    ai_name = type(ai_name) == "string" and ai_name ~= "" and ai_name or old_name
    -- One of the AI's names: an alias in the artifact the reader did not type
    local new_is_ai, entry_id = false, nil
    local lists = {}
    if not self:_commitDormantOp(
        function(data)
            local at = XrayParser.placeOf(data, category_key, old_name, who)
            local it = at and data[category_key][at] or {}
            entry_id = XrayEntry.idOf(it)
            for _j, a in ipairs(type(it.aliases) == "table" and it.aliases or {}) do
                if type(a) == "string" then
                    lists[a:lower()] = true
                    if a:lower() == new_name:lower() then new_is_ai = not typed_before[a:lower()] end
                end
            end
            return XrayParser.renameItem(data, category_key, old_name, new_name, who)
        end,
        T(_("\"%1\" renamed to \"%2\"."), old_name, new_name)) then
        return
    end
    for _idx, kept_as in ipairs(item and item._records or {}) do
        if kept_as ~= old_name then
            ActionCache.renameEntityKeys(book_file, category_key, kept_as, new_name,
                shared and kept_as:lower() == old_name:lower())
        end
    end
    ActionCache.renameEntityKeys(book_file, category_key, old_name, new_name, shared)
    -- B267 (B394 slice 6): checkpoints built before the rename take it too.
    -- Without this the next install brought the old name back (the duplicate
    -- review's merge has replayed since round 18; rename and link did not).
    local WriteBack = require("koassistant.xray.artifact_writeback")
    WriteBack.replayIntoRungs(book_file, WriteBack.renameEdit(category_key, old_name, new_name, who))
    all = ActionCache.getUserAliases(book_file)
    local rec = type(all[new_name]) == "table" and all[new_name] or {}
    rec.ai_name = ai_name ~= new_name and ai_name or nil
    -- The AI's name is another entry's too (keepRenames)
    if shared then rec.ai_shared = true end
    if not rec.ai_name then rec.ai_shared = nil end
    local typed, have = {}, false
    for _idx, t in ipairs(type(rec.typed) == "table" and rec.typed or {}) do
        -- (the other one's typed names stay with it)
        if type(t) == "string" and (not shared or lists[t:lower()]) then
            typed[#typed + 1] = t
            if t:lower() == new_name:lower() then have = true end
        end
    end
    if not new_is_ai and new_name ~= ai_name and not have then typed[#typed + 1] = new_name end
    rec.typed = #typed > 0 and typed or nil
    -- The main name is matched and is nobody's added name
    rec.add, rec.ignore = rec.add or {}, rec.ignore or {}
    XrayBrowser.applyNameAction(rec, new_name, { "remove", "restore" })
    all[new_name] = rec
    ActionCache.setUserAliases(book_file, all)
    -- The commit's view merged the record under the old name; read it again
    self:reloadLiveMain(book_file)
    -- STAY IN PLACE (maintainer 2026-08-09, replacing the unwind-to-root):
    -- rebuild the path to the renamed detail synchronously, so no page in the
    -- fresh stack holds pre-rename item tables
    self:_dismissDetail(viewer)
    self:_rebuildToDetail(category_key, new_name, entry_id)
    for _idx, it in ipairs((self.xray_data and self.xray_data[category_key]) or {}) do
        if XrayParser.getItemName(it, category_key) == new_name
                and (not entry_id or XrayEntry.idOf(it) == entry_id) then
            self:editSearchTerms(it, category_key, new_name)
            break
        end
    end
end

-- The names screen's words (B533): what a name is, and what it matches
local NAME_KINDS = {
    main = _("main name"),
    ai = _("from the AI"),
    ai_name = _("the AI's name"),
    typed = _("your name"),
    added = _("added by you"),
}

--- A row of the names screen as its button reads (B533), pure: the name,
--- what it is, how it is matched. `matchable` = the entry's category is
--- matched in the text. opts.no_kind leaves out what the name is (the
--- reveal box's list, B590: "alias" would say the tapped word is somebody
--- else's name).
function XrayBrowser.nameRowLabel(row, matchable, opts)
    -- capitals: the reader's pick, or the book's usage (S3), named either
    -- way for a name with a capital to require (the name's options say
    -- the same)
    local cased = matchable and row.matched and XrayParser.capsExample(row.name)
    local state = not row.matched and _("not matched")
        or not cased and _("matched")
        or row.case == "capitals" and _("capitals only")
        or row.case == "any" and _("any case")
        or row.auto and _("capitals only (automatic)")
        or _("any case (automatic)")
    if opts and opts.no_kind then
        return T(_("%1 · %2"), row.name, state)
    end
    return T(_("%1 · %2 · %3"), row.name, NAME_KINDS[row.kind], state)
end

--- The row of the names screen a tapped text belongs to (B590), pure: the
--- name whose exact keys the text matches (the rule the marks and the
--- lookups share, so the underlined words find their name), else the text
--- itself as a name of the AI's.
--- @param rows table XrayBrowser.nameRows
--- @param query string the tapped text
--- @return table one row
function XrayBrowser.tappedNameRow(rows, query)
    local keys = {}
    for _idx, k in ipairs(XrayParser.exactQueryKeys(query)) do keys[k] = true end
    for _idx, row in ipairs(rows) do
        for _j, k in ipairs(XrayParser.exactKeys(row.name)) do
            if keys[k] then return row end
        end
    end
    return { name = query, kind = "ai", matched = true }
end

--- A name's matching choices (B533 S1 to S3), pure: { { how, label }, ... }
--- with how "auto" | "capitals" | "any" | "off"; empty when there is nothing
--- to choose (a category not matched in the text). Capitals automatic until
--- the reader picks, each choice a state; a name with no capital has none
--- to choose, and a name the reader added is deleted rather than set aside.
function XrayBrowser.nameChoices(row, matchable)
    if not matchable then return {} end
    local shown, lower = XrayParser.capsExample(row.name)
    local choices = {}
    if shown then
        choices = {
            { "auto", row.rule and _("Automatic (now capitals only)") or _("Automatic (now any case)") },
            { "capitals", T(_("Capitals only (\"%1\", not \"%2\")"), shown, lower) },
            { "any", T(_("Any case (\"%1\" and \"%2\")"), shown, lower) },
        }
    elseif row.kind ~= "added" then
        choices = { { "auto", _("Matched") } }
    end
    if row.kind ~= "added" then
        choices[#choices + 1] = { "off", _("Not matched (no underline, count or lookup)") }
    end
    return choices
end

--- What Automatic decides from, for the line under a name's choices (#120:
--- the reporter could not tell why a name stayed any case): the rule's own
--- counts once the index has the book, else when they come.
function XrayBrowser.automaticLine(book_file, data, item, category_key, name)
    local p, l = require("koassistant.artifacts.action_cache").capsCounts(book_file, name, data, item)
    if p then
        return T(_("Automatic decides from how the book writes the name: its capitals in %1 of %2 counted uses."), p, p + l)
    end
    return _("Automatic decides from how the book writes the name, once the book's names are indexed.")
end

--- One change of the reader's about a name of an entry (B533), on the
--- entry's record (add, ignore, case), pure: `action` = one of "remove" (a
--- name they added) | "ignore" | "restore" | "capitals" | "anycase" |
--- "autocase", or a list of them. How a name is matched is set for the word it
--- stands for (XrayParser.nameWord): "Lady" and "Lady (direwolf)" are looked
--- for in the same places, so what is said of one holds for the other.
--- `unlisted`: the X-Ray lists the name no more, so matched again it is one
--- the reader adds. changeName saves it.
function XrayBrowser.applyNameAction(rec, alias, action, unlisted)
    local word, low = XrayParser.nameWord(alias), alias:lower()
    local function sameWord(name) return XrayParser.nameWord(name) == word end
    local function drop(list, is)
        for i = #list, 1, -1 do
            if is(list[i]) then table.remove(list, i) end
        end
    end
    for _step, act in ipairs(type(action) == "table" and action or { action }) do
        if act == "remove" then
            drop(rec.add, function(name) return name:lower() == low end)
        elseif act == "ignore" or act == "restore" then
            -- (B533: the main name too; the entry keeps it, it only stops
            -- matching)
            drop(rec.ignore, sameWord)
            if act == "ignore" then
                table.insert(rec.ignore, alias)
            elseif unlisted then
                table.insert(rec.add, alias)
            end
        elseif act == "capitals" or act == "anycase" or act == "autocase" then
            -- B533 S2/S3: by the name as written, lowered ("any" keeps the
            -- automatic rule off the name; no pick = automatic)
            local case = type(rec.case) == "table" and rec.case or {}
            for name in pairs(case) do
                if sameWord(name) then case[name] = nil end
            end
            case[low] = (act == "capitals" and "capitals") or (act == "anycase" and "any") or nil
            rec.case = next(case) and case or nil
        end
    end
end

-- An entry in hand after a change of what the reader set about its names: as
-- every view shows it from now on
local function namesChanged(book_file, item, item_name)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local auto = ActionCache.autoCaps(book_file)
    XrayParser.overlayEntry(item, item_name,
        XrayParser.recordOf(ActionCache.getUserAliases(book_file), item, item_name) or {}, auto)
end

-- One change of the reader's about a name of an entry in hand (applyNameAction),
-- in the book's file and on the entry
local function changeName(book_file, item, item_name, alias, action)
    local listed = alias:lower() == item_name:lower()
    for _idx, name in ipairs(XrayParser.otherNames(item)) do
        listed = listed or name:lower() == alias:lower()
    end
    require("koassistant.artifacts.action_cache").editNameRecords(book_file, item, item_name, function(rec)
        XrayBrowser.applyNameAction(rec, alias, action, not listed)
    end)
    namesChanged(book_file, item, item_name)
end

--- The names of an UPCOMING entity and how each is matched (#120: "my lady"
--- underlined for a "Lady" known from the next checkpoint, with nothing to
--- set). The entry lives in the next checkpoint, not in the browser, so its
--- full entry offers this list instead of the names screen: the same rows,
--- choices and record (the record is by the entry's name, so it holds when
--- the checkpoint installs), and nothing that edits the X-Ray itself (no
--- rename, add or delete). A choice applies at once and the list stays open.
--- From the reveal box, before Reveal (opts.tapped, B590), the list holds
--- the tapped name alone, under its own words and without what it is, so
--- it gives away neither the entry's name nor its other names; the full
--- list once the entry is revealed.
--- @param hit table XrayCard.resolve's hit (item, category_key, query)
--- @param book_file string
--- @param opts table|nil { tapped = true }
function XrayBrowser.showUpcomingNames(hit, book_file, opts)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local item, category_key = hit.item or {}, hit.category_key
    local item_name = XrayParser.getItemName(item, category_key)
    local matchable = not DISTRIBUTION_EXCLUDED[category_key]
    local tapped = opts and opts.tapped and type(hit.query) == "string" and hit.query ~= "" and hit.query or nil
    local label_opts = tapped and { no_kind = true } or nil
    local function rows()
        local all = XrayBrowser.nameRows(item, category_key,
            XrayParser.recordOf(ActionCache.getUserAliases(book_file), item, item_name), ActionCache.autoCaps(book_file))
        if not tapped then return all end
        return { XrayBrowser.tappedNameRow(all, tapped) }
    end
    local list, options
    local showOptions
    local function showList()
        local buttons = {}
        for _idx, row in ipairs(rows()) do
            local captured = row
            buttons[#buttons + 1] = {{ text = XrayBrowser.nameRowLabel(row, matchable, label_opts), callback = function()
                UIManager:close(list)
                showOptions(captured)
            end }}
        end
        buttons[#buttons + 1] = {{ text = _("Close"), id = "close", callback = function()
            UIManager:close(list)
        end }}
        list = ButtonDialog:new{
            title = tapped and T(_("Matching of \"%1\" (from the next checkpoint)"), tapped)
                or T(_("Names of \"%1\" (from the next checkpoint)"), item_name),
            buttons = buttons,
        }
        UIManager:show(list)
    end
    showOptions = function(row)
        -- the row as it is now: a pick changes it
        for _idx, r in ipairs(rows()) do
            if r.name:lower() == row.name:lower() then
                row = r
                break
            end
        end
        local buttons = {}
        local choices = XrayBrowser.nameChoices(row, matchable)
        local current = not row.matched and "off" or row.case or "auto"
        for _idx, c in ipairs(choices) do
            local how = c[1]
            buttons[#buttons + 1] = {{ text = (how == current and "● " or "○ ") .. c[2], callback = function()
                UIManager:close(options)
                if how ~= current then
                    local actions
                    if how == "off" then
                        actions = { "ignore" }
                    else
                        actions = { (how == "capitals" and "capitals") or (how == "any" and "anycase") or "autocase" }
                        if not row.matched then table.insert(actions, 1, "restore") end
                    end
                    changeName(book_file, item, item_name, row.name, actions)
                end
                showOptions(row)
            end }}
        end
        buttons[#buttons + 1] = {{ text = _("Back"), id = "close", callback = function()
            UIManager:close(options)
            showList()
        end }}
        local title = tapped and row.name or T(_("%1 · %2"), row.name, NAME_KINDS[row.kind])
        if XrayParser.capsExample(row.name) and #choices > 1 then
            title = title .. "\n" .. XrayBrowser.automaticLine(book_file, nil, item, category_key, row.name)
        end
        options = ButtonDialog:new{
            title = title,
            buttons = buttons,
            tap_close_callback = showList,
        }
        UIManager:show(options)
    end
    showList()
end

--- The rows of an entry's names screen (B533), pure: the main name, the
--- aliases it matches (the AI's, the AI's own name after a rename, the names
--- the reader typed or added), then the names set to not matched. Capitals:
--- `case` = the reader's pick ("capitals" | "any", S2/S3), `caps` = the name
--- matches capitals only (the pick, or the automatic rule: `auto`, S3),
--- `rule` = what the automatic rule sets, whatever the pick.
--- @param item table The entry as the browser holds it (the overlay merged)
--- @param category_key string
--- @param rec table|nil The entry's record (XrayParser.recordOf)
--- @param auto table|nil the names the book's usage sets to capitals only
---   (ActionCache.autoCaps), lowered
--- @return table rows { { name, kind = "main"|"ai"|"ai_name"|"typed"|"added", matched, case, caps, auto, rule } }
function XrayBrowser.nameRows(item, category_key, rec, auto)
    rec = type(rec) == "table" and rec or {}
    local function set(list)
        local s = {}
        for _idx, v in ipairs(type(list) == "table" and list or {}) do
            if type(v) == "string" then s[v:lower()] = true end
        end
        return s
    end
    local added, typed = set(rec.add), set(rec.typed)
    local ai_name = type(rec.ai_name) == "string" and rec.ai_name:lower() or nil
    local function kindOf(n)
        local k = n:lower()
        if added[k] then return "added" end
        if typed[k] then return "typed" end
        if k == ai_name then return "ai_name" end
        return "ai"
    end
    local pick = XrayParser.casePick(rec.case)
    auto = type(auto) == "table" and auto or {}
    local function row(n, kind, matched)
        local low = n:lower()
        local how = pick and pick(n) or nil
        local by_rule = not how and auto[low] == true
        return { name = n, kind = kind, matched = matched, case = how,
            caps = how == "capitals" or by_rule or nil, auto = by_rule or nil, rule = auto[low] == true or nil }
    end
    local main = XrayParser.getItemName(item, category_key)
    local rows = { row(main, "main", not item._name_off) }
    local seen = { [main:lower()] = true }
    local function add(list, matched)
        for _idx, n in ipairs(type(list) == "table" and list or {}) do
            if type(n) == "string" and n ~= "" and not seen[n:lower()] then
                seen[n:lower()] = true
                rows[#rows + 1] = row(n, kindOf(n), matched)
            end
        end
    end
    add(type(item.aliases) == "table" and item.aliases or { item.aliases }, true)
    add(item._aside, false)
    add(rec.ignore, false)
    return rows
end

--- Whether anything differs from the AI's names: a rename, the reader's own
--- names, a name set to not matched or to capitals only (Reset's row). Pure.
function XrayBrowser.namesDiffer(item, rec)
    rec = type(rec) == "table" and rec or {}
    local function count(list) return type(list) == "table" and #list or 0 end
    return (type(rec.ai_name) == "string" and rec.ai_name ~= "") or count(rec.typed) > 0
        or count(rec.add) > 0 or count(rec.ignore) > 0 or item._name_off == true
        or (type(rec.case) == "table" and next(rec.case) ~= nil)
end

--- The names screen (B533; docs/xray_names_matching_plan.md section 4.1):
--- every name the entry goes by, each with what it is and whether it is
--- matched in the book text; a tap opens that name's options. Replaces Edit
--- search terms and Rename… (More… → Names and matching…); the add, ignore
--- and restore helpers below reopen it.
function XrayBrowser:editSearchTerms(item, category_key, item_title, source, nav_context)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local item_name = XrayParser.getItemName(item, category_key)
    local self_ref = self
    local rec = XrayParser.recordOf(ActionCache.getUserAliases(self.metadata.book_file), item, item_name)
    local live_main = self:_editableMain()
    -- Search terms belong to the categories matched in the text
    local matchable = not DISTRIBUTION_EXCLUDED[category_key]
    local buttons = {}
    local auto = ActionCache.autoCaps(self.metadata.book_file)
    for _idx, row in ipairs(XrayBrowser.nameRows(item, category_key, rec, auto)) do
        local captured = row
        table.insert(buttons, {{
            text = XrayBrowser.nameRowLabel(row, matchable),
            callback = function()
                UIManager:close(self_ref._edit_dialog)
                self_ref._edit_dialog = nil
                self_ref:_showNameOptions(item, category_key, item_title, source, nav_context, captured)
            end,
        }})
    end
    buttons[#buttons][1].separator = true
    if matchable then
        table.insert(buttons, {{
            text = _("Add a name…"),
            callback = function()
                UIManager:close(self_ref._edit_dialog)
                self_ref._edit_dialog = nil
                self_ref:_addSearchTermInput(item, category_key, item_title, source, item_name, nav_context)
            end,
        }})
    end
    -- Reset may rename: on the live X-Ray only, unless nothing was renamed
    local renamed = type(rec) == "table" and ((type(rec.ai_name) == "string" and rec.ai_name ~= "")
        or (type(rec.typed) == "table" and #rec.typed > 0))
    if XrayBrowser.namesDiffer(item, rec) and (live_main or not renamed) then
        table.insert(buttons, {{
            text = _("Reset to the AI's names"),
            callback = function()
                UIManager:close(self_ref._edit_dialog)
                self_ref._edit_dialog = nil
                self_ref:_confirmResetNames(item, category_key, item_title, source, nav_context)
            end,
        }})
    end
    table.insert(buttons, {{
        text = _("Close"),
        id = "close",
        callback = function()
            UIManager:close(self_ref._edit_dialog)
            self_ref._edit_dialog = nil
        end,
    }})
    self._edit_dialog = ButtonDialog:new{
        title = T(_("Names of \"%1\""), item_name),
        buttons = buttons,
    }
    UIManager:show(self._edit_dialog)
end

--- One name's options on the names screen (B533): how it is matched, one
--- choice with the one in force marked (a pick applies at once and the list
--- stays, the mark moved), then what else the name allows. Nothing the AI
--- wrote is deleted (R4): its names are renamed away or set to not matched,
--- and Reset brings them back; the reader's own names delete.
function XrayBrowser:_showNameOptions(item, category_key, item_title, source, nav_context, row)
    local item_name = XrayParser.getItemName(item, category_key)
    local self_ref = self
    local live_main = self:_editableMain()
    local matchable = not DISTRIBUTION_EXCLUDED[category_key]
    local dialog
    local buttons = {}
    local function add(text, fn)
        table.insert(buttons, {{ text = text, callback = function()
            UIManager:close(dialog)
            fn()
        end }})
    end
    local function back()
        self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
    end
    -- The row as it is now: a pick, or the name index landing, changes it
    local ActionCache = require("koassistant.artifacts.action_cache")
    local book_file = self.metadata.book_file
    local low = row.name:lower()
    for _idx, r in ipairs(XrayBrowser.nameRows(item, category_key,
            XrayParser.recordOf(ActionCache.getUserAliases(book_file), item, item_name), ActionCache.autoCaps(book_file))) do
        if r.name:lower() == low then
            row = r
            break
        end
    end
    -- How it is matched (S1 to S3): one choice, the one in force marked
    local shown = XrayParser.capsExample(row.name)
    local choices = XrayBrowser.nameChoices(row, matchable)
    if #choices > 1 then
        local current = not row.matched and "off" or row.case or "auto"
        for _idx, c in ipairs(choices) do
            local how = c[1]
            add((how == current and "● " or "○ ") .. c[2], function()
                if how == current then
                    self_ref:_showNameOptions(item, category_key, item_title, source, nav_context, row)
                else
                    self_ref:_setNameMatching(item, category_key, item_title, source, nav_context, row, how)
                end
            end)
        end
        table.insert(buttons, {})
    end
    if row.kind == "main" then
        if live_main then
            add(_("Rename…"), function() self_ref:_renameEntity(item, category_key, self_ref:_shownDetail()) end)
        end
    elseif live_main then
        add(_("Make it the main name"), function()
            self_ref:_commitRename(category_key, item_name, row.name, self_ref:_shownDetail(),
                XrayParser.whoIs(self_ref.xray_data, category_key, item))
        end)
    end
    if row.kind == "added" and matchable then
        add(_("Delete"), function()
            self_ref:_editSearchTermAction(item, category_key, item_title, source, item_name,
                row.name, "remove", nav_context)
        end)
    elseif row.kind == "typed" and live_main then
        add(_("Delete"), function()
            self_ref:_deleteTypedName(item, category_key, item_title, source, nav_context, row.name)
        end)
    end
    table.insert(buttons, {{ text = _("Back"), id = "close", callback = function()
        UIManager:close(dialog)
        back()
    end }})
    local title = T(_("%1 · %2"), row.name, NAME_KINDS[row.kind])
    if shown and #choices > 1 then
        title = title .. "\n" .. XrayBrowser.automaticLine(book_file, self.xray_data, item, category_key, row.name)
    end
    dialog = ButtonDialog:new{
        title = title,
        buttons = buttons,
        tap_close_callback = back,
    }
    UIManager:show(dialog)
end

--- A name's matching picked (B533): "auto" | "capitals" | "any" | "off".
--- The record and the view change, then the name's options show again with
--- the new choice marked.
function XrayBrowser:_setNameMatching(item, category_key, item_title, source, nav_context, row, how)
    local item_name = XrayParser.getItemName(item, category_key)
    local actions
    if how == "off" then
        actions = { "ignore" }
    else
        actions = { (how == "capitals" and "capitals") or (how == "any" and "anycase") or "autocase" }
        if not row.matched then table.insert(actions, 1, "restore") end
    end
    local self_ref = self
    self:_editSearchTermAction(item, category_key, item_title, source, item_name, row.name, actions, nav_context,
        function()
            self_ref:_showNameOptions(item, category_key, item_title, source, nav_context, row)
        end)
end

--- Delete a name the reader typed (B533): out of the live X-Ray's aliases and
--- the built checkpoints', out of the record.
function XrayBrowser:_deleteTypedName(item, category_key, item_title, source, nav_context, name)
    local book_file = self.metadata.book_file
    local item_name = XrayParser.getItemName(item, category_key)
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local ActionCache = require("koassistant.artifacts.action_cache")
    local edit = WriteBack.dropAliasesEdit(category_key, item_name, { name },
        XrayParser.whoIs(self.xray_data, category_key, item))
    if not self:_commitDormantOp(edit, T(_("\"%1\" deleted."), name)) then return end
    WriteBack.replayIntoRungs(book_file, edit)
    ActionCache.editNameRecords(book_file, item, item_name, function(rec)
        for _idx, key in ipairs({ "typed", "ignore" }) do
            local list = type(rec[key]) == "table" and rec[key] or {}
            for i = #list, 1, -1 do
                if type(list[i]) == "string" and list[i]:lower() == name:lower() then table.remove(list, i) end
            end
            rec[key] = list
        end
    end)
    self:_refreshNames(item, category_key, item_title, source, nav_context)
end

--- The entry's page, when one is on screen. `_detail_viewer` outlives its
--- window, and the names screen also opens from a list's row with no page
--- under it (_showEntryMenu): the names flow asks here, never the field.
function XrayBrowser:_shownDetail()
    local shown = self._detail_viewer
    if shown and UIManager:isWidgetShown(shown) then return shown end
    return nil
end

--- The entry's page closed by a flow that draws it again: through the page's
--- own close, so the browser's place is the list's again before the new page
--- takes it as the place to go back to (B944: closed past its close, the page
--- left the entry as the browser's place, and the page drawn in its stead
--- kept that for good). With no page on screen, nothing.
--- @return table|nil where the reader was in its text (showItemDetail's place)
function XrayBrowser:_closeShownDetail()
    local shown = self:_shownDetail()
    local place
    if shown then
        place = shown:capturePlace()
        self:_dismissDetail(shown)
    end
    self._detail_viewer = nil
    return place
end

--- The entry's page drawn again under the names screen after a change to the
--- entry's names. With no page on screen (the names screen was opened from a
--- list's row) none is opened: the reader stays on the list.
function XrayBrowser:_redrawDetail(item, category_key, item_title, source, nav_context)
    self._link_index = nil
    if not self:_shownDetail() then return end
    local place = self:_closeShownDetail()
    self:showItemDetail(item, category_key, item_title, source, nav_context, place)
end

--- After an edit that rewrote the X-Ray: the view read again, the entry page
--- (when it is on screen) and the names screen shown for the entry as it is now.
function XrayBrowser:_refreshNames(item, category_key, item_title, source, nav_context)
    self:reloadLiveMain(self.metadata.book_file)
    local fresh = self:_currentEntry(item, category_key)
    if self._dist_cache then self._dist_cache[tostring(item)] = nil end
    self:_redrawDetail(fresh, category_key, item_title, source, nav_context)
    self:editSearchTerms(fresh, category_key, item_title, source, nav_context)
end

function XrayBrowser:_confirmResetNames(item, category_key, item_title, source, nav_context)
    local self_ref = self
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = T(_("Give \"%1\" the AI's names again?\nThe names you typed or added are deleted, and every name the AI gave it is matched again, with capitals decided automatically."),
            XrayParser.getItemName(item, category_key)),
        ok_text = _("Reset"),
        ok_callback = function()
            self_ref:_resetNames(item, category_key, item_title, source, nav_context)
        end,
        cancel_callback = function()
            self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
        end,
    })
end

--- Reset to the AI's names (B533 R4): the AI's main name back (the rename
--- undone, in the built checkpoints too), the names the reader typed out of
--- the aliases, the record cleared (added names, names not matched), those
--- kept under names it had before too.
function XrayBrowser:_resetNames(item, category_key, item_title, source, nav_context)
    local book_file = self.metadata.book_file
    local ActionCache = require("koassistant.artifacts.action_cache")
    local WriteBack = require("koassistant.xray.artifact_writeback")
    local name = XrayParser.getItemName(item, category_key)
    local all = ActionCache.getUserAliases(book_file)
    local rec = XrayParser.recordOf(all, item, name) or {}
    local ai_name = type(all[name]) == "table" and all[name].ai_name
    ai_name = type(ai_name) == "string" and ai_name ~= "" and ai_name or name
    -- (a record two entries share may name one the other has)
    local typed, has = {}, { [name:lower()] = true }
    for _idx, n in ipairs(XrayParser.otherNames(item)) do has[n:lower()] = true end
    for _idx, n in ipairs(type(rec.typed) == "table" and rec.typed or {}) do
        if type(n) == "string" and has[n:lower()] then typed[#typed + 1] = n end
    end
    local who = XrayParser.whoIs(self.xray_data, category_key, item)
    local ai_who = XrayParser.whoIs(self.xray_data, category_key, item, ai_name)
    -- Another entry bears the AI's name: what is kept under it is that one's
    local taken = ai_name ~= name and ai_who ~= nil and ai_who.shared == true
    if ai_name ~= name or #typed > 0 then
        local function edit(data)
            local changed = false
            if ai_name ~= name then
                changed = WriteBack.renameEdit(category_key, name, ai_name, who)(data)
            end
            return WriteBack.dropAliasesEdit(category_key, ai_name, typed, ai_who)(data) or changed
        end
        if not self:_commitDormantOp(edit, T(_("\"%1\" has the AI's names again."), ai_name)) then return end
        if ai_name ~= name and not taken then
            ActionCache.renameEntityKeys(book_file, category_key, name, ai_name)
        end
        WriteBack.replayIntoRungs(book_file, edit)
    end
    all = ActionCache.getUserAliases(book_file)
    all[taken and name or ai_name] = nil
    for _idx, kept_as in ipairs(item._records or {}) do all[kept_as] = nil end
    ActionCache.setUserAliases(book_file, all)
    self:reloadLiveMain(book_file)
    if ai_name ~= name then
        self:_dismissDetail(self:_shownDetail())
        self:_rebuildToDetail(category_key, ai_name, who and who.id)
        return
    end
    namesChanged(book_file, item, name)
    self:_refreshNames(item, category_key, item_title, source, nav_context)
end

--- Handle add/remove/ignore/restore actions on search terms
--- @param item table The item data
--- @param category_key string The category key
--- @param item_title string Display title
--- @param source table|nil Navigation source
--- @param item_name string The item display name (storage key)
--- @param alias string The alias being acted on
--- @param action string|table "remove"|"ignore"|"restore"|"capitals"|"anycase"|"autocase", or a list of them
--- @param nav_context table|nil Category navigation context
--- @param after function|nil what shows next (default: the names screen)
function XrayBrowser:_editSearchTermAction(item, category_key, item_title, source, item_name, alias, action, nav_context, after)
    changeName(self.metadata.book_file, item, item_name, alias, action)

    -- Clear distribution cache (forces recount)
    if self._dist_cache then
        self._dist_cache[tostring(item)] = nil
    end

    -- Refresh item detail underneath to reflect updated search terms
    self:_redrawDetail(item, category_key, item_title, source, nav_context)

    if after then
        after()
        return
    end
    -- Re-open edit dialog to reflect changes
    self:editSearchTerms(item, category_key, item_title, source, nav_context)
end

--- Show input dialog to add a new search term
--- @param item table The item data
--- @param category_key string The category key
--- @param item_title string Display title
--- @param source table|nil Navigation source
--- @param item_name string The item display name (storage key)
--- @param nav_context table|nil Category navigation context
function XrayBrowser:_addSearchTermInput(item, category_key, item_title, source, item_name, nav_context)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local self_ref = self

    local input_dialog
    input_dialog = InputDialog:new{
        title = T(_("Add a name for \"%1\""), item_name),
        input = "",
        input_hint = _("Enter alternate name or spelling"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                        -- Re-open edit dialog
                        self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
                    end,
                },
                {
                    text = _("Add"),
                    is_enter_default = true,
                    callback = function()
                        local new_alias = input_dialog:getInputText()
                        UIManager:close(input_dialog)
                        if not new_alias or new_alias:match("^%s*$") then
                            self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
                            return
                        end
                        new_alias = new_alias:match("^%s*(.-)%s*$")  -- trim
                        local new_lower = new_alias:lower()

                        -- Check existing names (the main name, the AI's and the reader's aliases)
                        local current = { item_name }
                        for _idx, alias in ipairs(type(item.aliases) == "table" and item.aliases or {}) do
                            current[#current + 1] = alias
                        end
                        for _idx, alias in ipairs(current) do
                            if alias:lower() == new_lower then
                                UIManager:show(InfoMessage:new{
                                    text = _("This name is already there."),
                                    timeout = 2,
                                })
                                self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
                                return
                            end
                        end

                        if self_ref:_editableMain() and require("koassistant.xray.artifact_writeback").addNameToOne(
                                self_ref.metadata.book_file, self_ref.xray_data, category_key, item, new_alias,
                                function(edit)
                                    return self_ref:_commitDormantOp(edit, T(_("Added \"%1\""), new_alias), true)
                                end) then
                            self_ref:_refreshNames(item, category_key, item_title, source, nav_context)
                            return
                        end
                        ActionCache.addUserAlias(self_ref.metadata.book_file, item_name, new_alias, item)
                        namesChanged(self_ref.metadata.book_file, item, item_name)

                        -- Clear distribution cache
                        if self_ref._dist_cache then
                            self_ref._dist_cache[tostring(item)] = nil
                        end

                        -- Refresh item detail underneath to reflect new search term
                        self_ref:_redrawDetail(item, category_key, item_title, source, nav_context)

                        UIManager:show(Notification:new{
                            text = T(_("Added \"%1\""), new_alias),
                        })
                        -- Re-open edit dialog
                        self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
                    end,
                },
            },
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

--- Build a FRESH book_metadata table for this artifact's book. Never mutate the
--- inherited table in place: the 2-level config copy shares it BY REFERENCE with
--- the module-level configuration, so writing through it permanently pairs this
--- book's file with another book's title/author (injection_gating_audit).
--- Existing fields are inherited only when the metadata already refers to THIS
--- book (it may carry the per-book AI metadata override and reading progress).
local function freshBookMetadata(existing, file, fallback_title, fallback_author)
    local meta = {}
    if existing and require("koassistant.storage.doc_settings").samePath(existing.file, file) then
        for k, v in pairs(existing) do meta[k] = v end
    end
    meta.file = file
    meta.title = meta.title or fallback_title
    meta.author = meta.author or fallback_author or ""
    meta.author_clause = (meta.author ~= "") and (" by " .. meta.author) or ""
    return meta
end

--- Launch a highlight-context book chat with the given text
--- @param detail table The X-Ray detail text to discuss (_entryChatText's)
function XrayBrowser:chatAboutItem(detail, entity)
    local Dialogs = require("koassistant.ui.dialogs")  -- Lazy to avoid circular dep
    -- Refresh config from settings so provider/model changes since browser opened take effect
    if self.metadata.plugin and self.metadata.plugin.updateConfigFromSettings then
        self.metadata.plugin:updateConfigFromSettings()
    end
    -- Shallow-copy config and features to avoid mutating shared metadata
    local orig_config = self.metadata.configuration
    local config = {}
    for k, v in pairs(orig_config) do config[k] = v end
    config.features = {}
    for k, v in pairs(orig_config.features or {}) do config.features[k] = v end
    -- Clear context flags for highlight context (matches main.lua highlight pattern)
    config.features.is_general_context = nil
    config.features.is_book_context = nil
    config.features.is_library_context = nil
    -- Ensure book_metadata has the correct file for this artifact's book
    -- (may be stale if config was from a different book or file browser context)
    if self.metadata.book_file then
        config.features.book_metadata = freshBookMetadata(config.features.book_metadata,
            self.metadata.book_file, self.metadata.title, self.metadata.book_author)
    end
    -- The entry's book, for the request's per-book settings: this X-Ray need
    -- not be the open book's (set or cleared on every open, as the block below)
    config.features._xray_entry_book = self.metadata.book_file or nil
    -- Clear stale selection data - the "highlight" is AI-generated, not a real book selection,
    -- so "Save to Note" must be disabled (prevents saving to a random prior highlight position)
    config.features.selection_data = nil
    -- Set X-Ray chat pseudo-context flag (consumed once by showChatGPTDialog)
    -- Action filtering is now handled by the xray_chat input context sorting
    config.features._xray_chat_context = true
    config.features._hide_artifacts = true
    -- The highlights block inside detail_text, re-judged at every send from
    -- this chat for the provider it goes to (Attachments.xrayChatTextFor,
    -- B396 d). Set or cleared on every open: this config is the chat's own copy,
    -- so a copy taken from an earlier X-Ray chat never names a stale block.
    config.features._xray_chat_highlights = entity and entity.highlights or nil
    -- What earlier books of the group added to the entry goes by their own
    -- Never, asked at the same sends (B1027)
    config.features._xray_chat_made = detail
    -- the kinds this X-Ray was built from, for the chat's record (a resume
    -- checks them; the Send writes the record, 2026-10-20)
    config.features._xray_chat_kinds = require("koassistant.request.privacy_gates").stampedList(self.metadata or {})
    -- When no book is open, exclude actions that need document data (text extraction, annotations)
    if not self.ui or not self.ui.document then
        config.features._exclude_action_flags = {"use_book_text", "use_annotations"}
    end

    -- Pass X-Ray source framing as context prefix (injected before action prompt,
    -- not into text). Recon 2e (2026-08-16): name what the model is looking at —
    -- the old generic "analysis of the work" line never said this is an X-Ray
    -- ENTRY for a named entity, so replies treated the entry text as book prose.
    -- Model-facing string, deliberately untranslated (like its predecessor).
    local subject
    if entity and entity.name and entity.status then
        subject = string.format('the "%s" section', entity.name)
    elseif entity and entity.name then
        subject = string.format('the X-Ray entry for "%s" (%s)',
            entity.name, entity.category or "entry")
    else
        subject = "an entry from the X-Ray"
    end
    -- The book is named by the chat's own book line, which follows Book info
    -- (B500); the framing never names it
    local book_name = " of this work"
    -- How the note ends, one copy with the note of text selected in a window:
    -- what an X-Ray is (the name alone was read as another product's feature
    -- and answered about), and that the note is background, never the
    -- answer's subject (the maintainer's report of 2026-12-05)
    local WindowChat = require("koassistant.ui.window_chat")
    local closing = " " .. WindowChat.XRAY_IS .. " " .. WindowChat.NOTE_RULE .. ")"
    local framing
    if self.scope then
        framing = "(Note: The following is " .. subject .. " from a Section X-Ray" .. book_name
            .. ' covering "' .. (self.scope.label or "") .. '" (' .. (self.scope.page_summary or "")
            .. ")." .. closing
    elseif not self.metadata.full_document and self.metadata.progress then
        framing = "(Note: The following is " .. subject .. " from the X-Ray" .. book_name
            .. ", built at " .. self.metadata.progress .. " reading progress." .. closing
    else
        framing = "(Note: The following is " .. subject .. " from the X-Ray" .. book_name .. "." .. closing
    end
    config.features._xray_context_prefix = framing

    -- The entry's text follows the X-Ray's stamps and the highlights block
    -- rides along (B395 slices 2 and 5). NOTHING is asked here: opening the
    -- input window sends nothing (B839; the maintainer of the same question
    -- at Continue Chat, 2026-12-03: "we are being forced to agree to
    -- something ... just to open a chat"). The kinds recorded above
    -- (_xray_chat_kinds, and the highlights block) are asked for where the
    -- entry is sent: the input window's Send and the dispatch of an action
    -- run from it (DataAccess.xrayChatKinds), for the provider it goes to; a
    -- Never on a kind the X-Ray was built from refuses there with the door.
    Dialogs.showChatGPTDialog(self.ui, detail.text, config, nil, self.metadata.plugin)
end

--- Whether this view shows a version that reaches past what the reader may be
--- shown without a question (they said yes to it when it opened).
function XrayBrowser:_viewsVersionAhead()
    local version = self.metadata.checkpoint and self.metadata.checkpoint_data
    if not version then return false end
    local gate = self:_historyGate()
    return gate ~= nil and require("koassistant.xray.xray_rows").reachesPast(version, gate)
end

--- The AI Wiki an entry has: one made in this view of a version ahead, else
--- the one saved with the book, and the name that one is kept under (an older
--- one of the entry's, when an update has named it anew since).
function XrayBrowser:_entryWiki(category_key, item_name, item)
    local here = self.metadata.version_wikis
    here = here and here[category_key .. ":" .. item_name]
    if here then return here end
    return require("koassistant.artifacts.action_cache").getWikiEntry(self.metadata.book_file, category_key,
        item_name, self.xray_data, item)
end

--- Generate an AI Wiki entry for an X-Ray item. It is saved with the book,
--- under the entry's name; one made in the view of a version ahead of the
--- reader stays with that view (B592): saved, it would be what the entry of
--- their own X-Ray shows, written from pages they have not read, and it would
--- take the place of the one they have. One that was cut off is shown and
--- kept nowhere (B1029).
--- @param item table The X-Ray item
--- @param category_key string The X-Ray category
--- @param title string Display title for re-opening detail view
--- @param source string|nil Source context for navigation
--- @param nav_context table|nil Navigation context for back/forward
--- @param opts table|nil { from_list = true }: started from a list's long
---   press, so no entry page is opened under the result
--- @param on_failed function|nil shows the window that closed for this run
---   again (an AI Wiki's own, at its Regenerate): nothing came, or the
---   question before the request was cancelled
function XrayBrowser:runWikiForItem(item, category_key, title, source, nav_context, opts, on_failed)
    local from_list = opts and opts.from_list
    local Dialogs = require("koassistant.ui.dialogs")
    local Actions = require("koassistant.prompts.actions")
    local ActionCache = require("koassistant.artifacts.action_cache")

    local wiki_action = Actions.highlight.wiki
    if not wiki_action then return end

    local item_name = item.name or item.term or ""
    local file = self.metadata.book_file
    if not file then return end
    local ahead_view = self:_viewsVersionAhead() and self.metadata or nil

    -- Refresh config from settings (same pattern as chatAboutItem)
    if self.metadata.plugin and self.metadata.plugin.updateConfigFromSettings then
        self.metadata.plugin:updateConfigFromSettings()
    end
    local orig_config = self.metadata.configuration
    local config = {}
    for k, v in pairs(orig_config) do config[k] = v end
    config.features = {}
    for k, v in pairs(orig_config.features or {}) do config.features[k] = v end
    -- Clear context flags for highlight context (wiki uses item name as highlighted_text)
    config.features.is_general_context = nil
    config.features.is_book_context = nil
    config.features.is_library_context = nil

    -- Ensure book_metadata has the correct file for this artifact's book
    if file then
        config.features.book_metadata = freshBookMetadata(config.features.book_metadata,
            file, self.metadata.title, self.metadata.book_author)
    end
    -- and the request reads that book's own settings (see chatAboutItem)
    config.features._xray_entry_book = file

    local Gates = require("koassistant.request.privacy_gates")
    local provider = Dialogs.runTarget(wiki_action, config, { ui = self.ui }).provider

    -- Set item description as disambiguation context (consumed by _forced_surrounding_context),
    -- without what a book on Never gave to it (B1027)
    local made = XrayParser.entryText(item, category_key)
    config.features._forced_surrounding_context = Gates.sendable(made.text, made, config.features, provider,
        { path = file, ui = self.ui })

    local book_metadata = config.features.book_metadata
    local self_ref = self

    -- The entry's text follows the X-Ray's stamps (B395 slice 5): a Never
    -- refuses with the door, Ask asks once (the allowance on this run's
    -- config), and the wiki entry inherits the stamps it was built from
    local xray_stamps = Gates.stampedKinds(self.metadata)
    require("koassistant.ui.data_access").withAccess(self.metadata.plugin, nil, {
        features = config.features, provider = provider,
        path = file, ui = self.ui,
        kinds = Gates.stampedList(self.metadata), action_name = _("AI Wiki"),
        amounts = { book_text = _("this X-Ray entry, built from the book's text"),
            highlights = _("this X-Ray entry, built with your highlights"),
            annotations = _("this X-Ray entry, built with your notes") },
        on_cancel = on_failed,
    }, function()
    Dialogs.executeActionForResult(wiki_action, item_name, self.ui, config, self.metadata.plugin, book_metadata,
        function(result, metadata)
            if not result then
                -- Nothing came: the page it was started from is as it was
                if on_failed then on_failed() end
                Dialogs.showRequestError(_("Error: ") .. (metadata or "Unknown error"))
                return
            end
            -- Close stale item detail viewer (buttons reflect pre-generation state)
            local place = self_ref:_closeShownDetail()
            metadata = metadata or {}
            metadata.used_book_text = xray_stamps.book_text
            metadata.used_highlights = xray_stamps.highlights
            metadata.used_annotations = xray_stamps.annotations
            local cached
            if ahead_view or metadata.cut then
                cached = { result = result, timestamp = os.time(), not_saved = true }
                for k, v in pairs(metadata) do cached[k] = v end
                if ahead_view and not metadata.cut then
                    ahead_view.version_wikis = ahead_view.version_wikis or {}
                    ahead_view.version_wikis[category_key .. ":" .. item_name] = cached
                end
            else
                -- (it takes the place of one kept under an older name)
                local _old, kept_as = self_ref:_entryWiki(category_key, item_name, item)
                if ActionCache.setWikiEntry(file, category_key, item_name, result, metadata)
                        and kept_as and kept_as ~= item_name then
                    ActionCache.clearWikiEntry(file, category_key, kept_as)
                end
                cached = ActionCache.getWikiEntry(file, category_key, item_name)
            end
            -- Re-open item detail (fresh "View AI Wiki" button) with wiki on top
            if not from_list then
                self_ref:showItemDetail(item, category_key, title, source, nav_context, place)
            end
            self_ref:showWikiViewer(item, category_key, cached, title, source, nav_context, opts)
        end
    )
    end)
end

--- Show a cached wiki entry in a simple viewer with Delete/Regenerate
--- @param item table The X-Ray item
--- @param category_key string The X-Ray category
--- @param cached table The wiki entry from ActionCache, or one that is not saved
---   (`not_saved`, runWikiForItem): its title says so where the age of a saved
---   one stands, and there is nothing to delete; `cut` = why it is not whole
--- @param title string Display title for re-opening detail view
--- @param source string|nil Source context for navigation
--- @param nav_context table|nil Navigation context for back/forward
--- @param opts table|nil { from_list = true }: opened from a list's long
---   press, so Regenerate and Delete leave the list showing
--- @param kept_as string|nil the name it is kept under, when that is not the
---   entry's own (_entryWiki)
--- @param again boolean|nil shown again after a Regenerate that brought
---   nothing: why it is not saved was said the first time
function XrayBrowser:showWikiViewer(item, category_key, cached, title, source, nav_context, opts, kept_as, again)
    local from_list = opts and opts.from_list
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local ActionCache = require("koassistant.artifacts.action_cache")
    local item_name = item.name or item.term or ""
    local file = self.metadata.book_file
    local self_ref = self

    kept_as = kept_as or item_name
    local wiki_key = ActionCache.WIKI_PREFIX .. category_key .. ":" .. kept_as
    local wiki_title = T(_("AI Wiki: %1"), item_name)
    if cached.not_saved then
        wiki_title = wiki_title .. " · " .. _("not saved")
    elseif cached.timestamp then
        local rel = Constants.formatRelativeTime(cached.timestamp)
        if rel ~= "" then
            wiki_title = wiki_title .. " · " .. rel
        end
    end
    local wiki_viewer = ChatGPTViewer:new{
        title = wiki_title,
        text = cached.result,
        simple_view = true,
        -- the reader's text size and Markdown choice, as Full View has them
        -- (B968)
        configuration = self.metadata.configuration,
        cache_type_name = _("AI Wiki"),
        -- Export and About this result…, as every saved result has them
        cache_metadata = ChatGPTViewer.wikiExport(item_name, self.metadata.title, self.metadata.book_author, cached),
        _info_text = ChatGPTViewer.wikiInfo(self.metadata.plugin, cached),
        on_regenerate = function()
            -- (this window closed at the tap)
            self_ref:runWikiForItem(item, category_key, title, source, nav_context, opts, function()
                self_ref:showWikiViewer(item, category_key, cached, title, source, nav_context, opts, kept_as, true)
            end)
        end,
        regenerate_label = _("Regenerate"),
        on_delete = not cached.not_saved and function()
            ActionCache.clearWikiEntry(file, category_key, kept_as)
            if not from_list then
                -- Close stale item detail viewer before re-opening with fresh button state
                local place = self_ref:_closeShownDetail()
                self_ref:showItemDetail(item, category_key, title, source, nav_context, place)
            end
            UIManager:show(Notification:new{
                text = _("AI Wiki deleted"),
                timeout = 2,
            })
        end or nil,
        _book_open = self.ui and self.ui.document ~= nil,
        _plugin = self.metadata.plugin,
        _artifact_file = file,
        _artifact_key = wiki_key,
        _artifact_book_title = self.metadata.title,
        _artifact_book_author = self.metadata.book_author,
        on_launch_chat = self.metadata.plugin and self.metadata.plugin._buildLaunchChatCallback
            and self.metadata.plugin:_buildLaunchChatCallback(file, self.metadata.title, self.metadata.book_author, cached.result, _("AI Wiki"), { stamps = cached }) or nil,
    }
    UIManager:show(wiki_viewer)
    if cached.not_saved and not again then
        UIManager:show(Notification:new{
            text = cached.cut and T(_("Nothing was saved: %1."), cached.cut)
                or _("Not saved: made from a version ahead of your place."),
            timeout = 4,
        })
    end
end


--- Build an inline bar string for chapter distribution display
--- @param count number Mention count for this chapter
--- @param max_count number Maximum count across all chapters
--- @param bar_width number|nil Number of bar characters (default 8)
--- @return string e.g., "████░░░░  24"
local function buildDistributionBar(count, max_count, bar_width, count_width)
    bar_width = bar_width or 8
    count_width = count_width or #tostring(max_count)
    local count_str = string.format("%" .. count_width .. "d", count)
    if max_count == 0 or count == 0 then
        return string.rep("\u{2591}", bar_width) .. "  " .. count_str
    end
    -- Log-scaled fill: mention counts are heavy-tailed, and the linear ratio
    -- collapsed every count under max/width into the same one-block bar
    -- (device 2026-08-17: 75 and 5 rendered identically next to a dominant
    -- max). Log keeps the fill monotone in count, so parent roll-ups still
    -- dominate in the appearances tree.
    local filled = math.max(1, math.floor(
        bar_width * math.log(count + 1) / math.log(max_count + 1) + 0.5))
    if filled > bar_width then filled = bar_width end
    local empty = bar_width - filled
    return string.rep("\u{2588}", filled)
        .. string.rep("\u{2591}", empty)
        .. "  " .. count_str
end

--- Show chapter picker for Mentions navigation.
--- Opens a KOReader-style hierarchical TOC as a full-screen modal with
--- expand/collapse, indentation, and spoiler gating.
--- @param current_chapter table|string|nil Current selection ("all" or chapter table)
function XrayBrowser:showChapterPicker(current_chapter)
    local BD = require("ui/bidi")
    local Blitbuffer = require("ffi/blitbuffer")
    local Button = require("ui/widget/button")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local Size = require("ui/size")
    local TextWidget = require("ui/widget/textwidget")

    local self_ref = self

    -- Get hierarchical TOC (all depths), gated by the posture-routed spoiler gate (F2)
    local picker_gate = self:_spoilerGate()
    local entries, max_depth = getHierarchicalChapters(self.ui, picker_gate, self.scope)
    if not entries or #entries == 0 then
        -- Fallback: page-range chunks (flat, no hierarchy)
        local chunks = getAllPageRangeChapters(self.ui, picker_gate, self.scope)
        if not chunks or #chunks == 0 then return end
        self:_showFlatChapterPicker(chunks, current_chapter)
        return
    end

    -- Calculate indentation unit: width of 4 spaces (same as KOReader TOC)
    local items_font_size = 18
    local tmp = TextWidget:new{
        text = "    ",
        face = Font:getFace("smallinfofont", items_font_size),
    }
    local toc_indent = tmp:getSize().w
    tmp:free()

    -- Build full TOC array with indent, depth, page range fields
    local full_toc = {}
    for i, entry in ipairs(entries) do
        local d = entry.depth or 1
        local title = entry.title
        if not title or title == "" then title = T(_("Page %1"), entry.start_page) end
        -- Dim: unread (spoiler) or out_of_scope (section boundary)
        local is_dim = false
        if self.scope then
            is_dim = entry.out_of_scope and not self._scope_reveal_warned
        else
            is_dim = entry.unread and not self._mentions_spoiler_warned
        end
        table.insert(full_toc, {
            text = title,
            mandatory = entry.start_page,
            indent = toc_indent * (d - 1),
            depth = d,
            index = i,
            start_page = entry.start_page,
            end_page = entry.end_page,
            is_current = entry.is_current,
            unread = entry.unread,
            out_of_scope = entry.out_of_scope,
            dim = is_dim,
        })
    end

    -- Expand/collapse button sizing (same calculation as KOReader TOC)
    local items_per_page = 14
    local icon_size = math.floor(Screen:getHeight() / items_per_page * 2 / 5)
    local button_width = icon_size * 2

    -- Detect parent nodes (reverse pass: if depth < next entry's depth, it's a parent)
    local can_collapse = max_depth > 1
    if can_collapse then
        local depth = 0
        for i = #full_toc, 1, -1 do
            local v = full_toc[i]
            if v.depth < depth then
                v._is_parent = true
            end
            depth = v.depth
        end
    end

    -- State: expanded_nodes tracks which full_toc indices are expanded
    local expanded_nodes = {}

    -- Build initial collapsed view (only top-level entries if multi-depth)
    local collapse_depth = 2
    local collapsed_toc = {}
    if can_collapse then
        for _idx, v in ipairs(full_toc) do
            if v.depth < collapse_depth then
                table.insert(collapsed_toc, v)
            end
        end
    else
        for _idx, v in ipairs(full_toc) do
            table.insert(collapsed_toc, v)
        end
    end

    -- Prepend scope/document options
    if self.scope then
        -- Section X-Ray: "Entire section" is the primary scope, plus "Entire document" reveal
        table.insert(collapsed_toc, 1, {
            text = T(_("Entire section (%1)"), self.scope.page_summary or ""),
            bold = current_chapter == "all",
            _is_all_chapters = true,
        })
        table.insert(collapsed_toc, 2, {
            text = _("Entire document"),
            bold = current_chapter == "all_reveal",
            dim = not self._scope_reveal_warned,
            separator = true,
            _is_all_reveal = true,
        })
    elseif not picker_gate then
        -- No spoiler gate (protection off, incl. finished/research) — one option
        table.insert(collapsed_toc, 1, {
            text = _("Entire document"),
            bold = current_chapter == "all" or current_chapter == "all_reveal",
            separator = true,
            _is_all_chapters = true,
        })
    else
        -- Two options: scoped (spoiler-safe, to reading position) and reveal-all
        table.insert(collapsed_toc, 1, {
            text = T(_("Entire document (to p. %1)"), picker_gate),
            bold = current_chapter == "all",
            _is_all_chapters = true,
        })
        table.insert(collapsed_toc, 2, {
            text = _("Entire document"),
            bold = current_chapter == "all_reveal",
            dim = not self._mentions_spoiler_warned,
            separator = true,
            _is_all_reveal = true,
        })
    end

    -- Create the TOC menu (separate full-screen widget, not part of browser nav stack)
    local toc_menu = Menu:new{
        title = _("Table of Contents"),
        state_w = can_collapse and button_width or 0,
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        single_line = true,
        align_baselines = true,
        with_dots = true,
        items_per_page = items_per_page,
        items_font_size = items_font_size,
        items_mandatory_font_size = items_font_size - 4,
        items_padding = can_collapse and math.floor(Size.padding.fullscreen / 2) or nil,
        line_color = Blitbuffer.COLOR_WHITE,
    }

    local menu_container = CenterContainer:new{
        dimen = Screen:getSize(),
        covers_fullscreen = true,
        toc_menu,
    }

    -- Create expand/collapse buttons (after menu, for show_parent)
    local expand_button = Button:new{
        icon = "control.expand",
        icon_rotation_angle = BD.mirroredUILayout() and 180 or 0,
        width = button_width,
        icon_width = icon_size,
        icon_height = icon_size,
        bordersize = 0,
        show_parent = menu_container,
        callback = function() end, -- replaced below
        onTapSelectButton = function() end, -- pass through to onMenuSelect
    }
    local collapse_button = Button:new{
        icon = "control.collapse",
        width = button_width,
        icon_width = icon_size,
        icon_height = icon_size,
        bordersize = 0,
        show_parent = menu_container,
        callback = function() end,
        onTapSelectButton = function() end,
    }

    -- Assign expand/collapse state to parent nodes
    if can_collapse then
        for _idx, v in ipairs(full_toc) do
            if v._is_parent then
                v.state = expand_button:new{}
            end
        end
    end

    -- Determine which entry to auto-expand and bold:
    -- If a specific chapter was previously selected, target that; otherwise reading position
    local target_ft_idx
    if can_collapse then
        if type(current_chapter) == "table" and current_chapter.start_page then
            -- Previously selected chapter — find it in full_toc
            for i, v in ipairs(full_toc) do
                if v.start_page == current_chapter.start_page
                        and v.depth == (current_chapter.depth or v.depth) then
                    target_ft_idx = i
                    break
                end
            end
        end
        if not target_ft_idx then
            -- Default: deepest is_current entry (reading position)
            for i, v in ipairs(full_toc) do
                if v.is_current then
                    target_ft_idx = i  -- keep overwriting → deepest wins
                end
            end
        end
    end

    -- Auto-expand ancestor chain so the target entry is visible
    if target_ft_idx and can_collapse and full_toc[target_ft_idx].depth >= collapse_depth then
        -- Collect ancestors that need expanding (walk backward for each parent depth)
        local ancestors = {}
        local need_depth = full_toc[target_ft_idx].depth - 1
        for i = target_ft_idx - 1, 1, -1 do
            if full_toc[i].depth == need_depth then
                table.insert(ancestors, 1, i)  -- prepend to maintain order
                need_depth = need_depth - 1
                if need_depth < 1 then break end  -- depth 1 already visible
            end
        end
        -- Expand each ancestor: insert its immediate children into collapsed_toc
        for _idx, anc_idx in ipairs(ancestors) do
            expanded_nodes[anc_idx] = true
            local anc = full_toc[anc_idx]
            -- Find position in collapsed_toc
            local ci
            for j, cv in ipairs(collapsed_toc) do
                if cv.start_page == anc.start_page and cv.depth == anc.depth
                        and cv.text == anc.text then
                    ci = j
                    break
                end
            end
            if ci then
                for j = anc_idx + 1, #full_toc do
                    local v = full_toc[j]
                    if v.depth == anc.depth + 1 then
                        ci = ci + 1
                        table.insert(collapsed_toc, ci, v)
                    elseif v.depth <= anc.depth then
                        break
                    end
                end
                -- Switch to collapse icon
                if anc.state then anc.state:free() end
                anc.state = collapse_button:new{}
            end
        end
    end

    -- Bold highlighting: target the selected chapter, or deepest is_current (reading position)
    if target_ft_idx then
        local target = full_toc[target_ft_idx]
        for i, v in ipairs(collapsed_toc) do
            if not v._is_all_chapters and not v._is_all_reveal
                    and v.start_page == target.start_page and v.depth == target.depth then
                collapsed_toc.current = i
                break
            end
        end
    end
    if not collapsed_toc.current then
        -- Fallback: deepest is_current in collapsed view
        for i = #collapsed_toc, 1, -1 do
            local v = collapsed_toc[i]
            if not v._is_all_chapters and not v._is_all_reveal and v.is_current then
                collapsed_toc.current = i
                break
            end
        end
    end

    -- Expand: insert immediate children into collapsed_toc
    local function expandTocNode(index)
        if expanded_nodes[index] then return end
        expanded_nodes[index] = true
        local cur_node = full_toc[index]
        local cur_depth = cur_node.depth
        -- Find position in collapsed_toc
        local collapsed_index
        for i, v in ipairs(collapsed_toc) do
            if v.start_page == cur_node.start_page and v.depth == cur_depth
                    and v.text == cur_node.text then
                collapsed_index = i
                break
            end
        end
        if not collapsed_index then return end
        for i = index + 1, #full_toc do
            local v = full_toc[i]
            if v.depth == cur_depth + 1 then
                collapsed_index = collapsed_index + 1
                table.insert(collapsed_toc, collapsed_index, v)
            elseif v.depth <= cur_depth then
                break
            end
        end
        if cur_node.state then cur_node.state:free() end
        cur_node.state = collapse_button:new{}
        toc_menu:switchItemTable(nil, collapsed_toc, -1)
    end

    -- Collapse: remove all descendants from collapsed_toc
    local function collapseTocNode(index)
        if not expanded_nodes[index] then return end
        expanded_nodes[index] = nil
        local cur_node = full_toc[index]
        local cur_depth = cur_node.depth
        local i = 1
        local is_child_node = false
        while i <= #collapsed_toc do
            local v = collapsed_toc[i]
            if is_child_node then
                if v.depth and v.depth <= cur_depth then
                    is_child_node = false
                    i = i + 1
                else
                    -- Descendant: collapse and remove
                    if v.state then
                        v.state:free()
                        if v._is_parent then
                            v.state = expand_button:new{}
                        end
                        if v.index and expanded_nodes[v.index] then
                            expanded_nodes[v.index] = nil
                        end
                    end
                    table.remove(collapsed_toc, i)
                end
            else
                if v.start_page == cur_node.start_page and v.depth == cur_depth
                        and v.text == cur_node.text then
                    is_child_node = true
                end
                i = i + 1
            end
        end
        cur_node.state:free()
        cur_node.state = expand_button:new{}
        toc_menu:switchItemTable(nil, collapsed_toc, -1)
    end

    -- Wire button callbacks
    expand_button.callback = function(index) expandTocNode(index) end
    collapse_button.callback = function(index) collapseTocNode(index) end

    -- Helper: select a chapter and show mentions
    local function selectChapter(chapter_data)
        UIManager:close(menu_container)
        -- Pop the current Mentions results (modal doesn't use nav stack)
        self_ref:navigateBack()
        self_ref:showMentions(chapter_data)
    end

    -- Override onMenuSelect: left-zone tap toggles expand/collapse, rest selects chapter
    function toc_menu:onMenuSelect(item, pos)
        -- Expand/collapse zone check (same as KOReader TOC)
        if item.state and require("koassistant.ui.list_rows").onBranchSign(pos) then
            item.state.callback(item.index)
            return true
        end
        if item._is_all_chapters then
            selectChapter("all")
        elseif item._is_all_reveal then
            local warned = self_ref.scope and self_ref._scope_reveal_warned or self_ref._mentions_spoiler_warned
            if not warned then
                local warn_text = self_ref.scope
                    and _("This will scan beyond this Section X-Ray's scope.\n\nReveal all mentions?")
                    or _("This will scan beyond your X-Ray coverage.\n\nReveal all mentions?")
                self_ref._spoiler_dialog = ButtonDialog:new{
                    text = warn_text,
                    buttons = {
                        {{
                            text = _("Cancel"),
                            callback = function()
                                UIManager:close(self_ref._spoiler_dialog)
                            end,
                        }},
                        {{
                            text = _("Reveal"),
                            callback = function()
                                UIManager:close(self_ref._spoiler_dialog)
                                if self_ref.scope then
                                    self_ref._scope_reveal_warned = true
                                else
                                    self_ref._mentions_spoiler_warned = true
                                end
                                selectChapter("all_reveal")
                            end,
                        }},
                    },
                }
                UIManager:show(self_ref._spoiler_dialog)
            else
                selectChapter("all_reveal")
            end
        elseif item.out_of_scope then
            if not self_ref._scope_reveal_warned then
                self_ref._spoiler_dialog = ButtonDialog:new{
                    text = _("This chapter is outside this Section X-Ray's scope.\n\nReveal mentions?"),
                    buttons = {
                        {{
                            text = _("Cancel"),
                            callback = function()
                                UIManager:close(self_ref._spoiler_dialog)
                            end,
                        }},
                        {{
                            text = _("Reveal"),
                            callback = function()
                                UIManager:close(self_ref._spoiler_dialog)
                                self_ref._scope_reveal_warned = true
                                selectChapter({
                                    title = item.text,
                                    start_page = item.start_page,
                                    end_page = item.end_page,
                                    depth = item.depth,
                                })
                            end,
                        }},
                    },
                }
                UIManager:show(self_ref._spoiler_dialog)
            else
                selectChapter({
                    title = item.text,
                    start_page = item.start_page,
                    end_page = item.end_page,
                    depth = item.depth,
                })
            end
        elseif item.unread then
            if not self_ref._mentions_spoiler_warned then
                self_ref._spoiler_dialog = ButtonDialog:new{
                    text = _("This chapter is beyond your X-Ray coverage.\n\nReveal mentions?"),
                    buttons = {
                        {{
                            text = _("Cancel"),
                            callback = function()
                                UIManager:close(self_ref._spoiler_dialog)
                            end,
                        }},
                        {{
                            text = _("Reveal"),
                            callback = function()
                                UIManager:close(self_ref._spoiler_dialog)
                                self_ref._mentions_spoiler_warned = true
                                selectChapter({
                                    title = item.text,
                                    start_page = item.start_page,
                                    end_page = item.end_page,
                                    depth = item.depth,
                                })
                            end,
                        }},
                    },
                }
                UIManager:show(self_ref._spoiler_dialog)
            else
                selectChapter({
                    title = item.text,
                    start_page = item.start_page,
                    end_page = item.end_page,
                    depth = item.depth,
                })
            end
        else
            selectChapter({
                title = item.text,
                start_page = item.start_page,
                end_page = item.end_page,
                depth = item.depth,
            })
        end
        return true
    end

    -- Long-press: show full title (same as KOReader TOC)
    function toc_menu:onMenuHold(item)
        if not Device:isTouchDevice() and item.state then
            item.state.callback(item.index)
        else
            UIManager:show(InfoMessage:new{
                show_icon = false,
                text = item.text or "",
            })
        end
        return true
    end

    toc_menu.close_callback = function()
        UIManager:close(menu_container)
    end
    toc_menu.show_parent = menu_container

    toc_menu:switchItemTable(nil, collapsed_toc, collapsed_toc.current or -1)
    UIManager:show(menu_container)
end

--- Flat chapter picker fallback for books without usable TOC.
--- Shows page-range chunks in a modal Menu.
--- @param chunks table Array from getAllPageRangeChapters
--- @param current_chapter table|string|nil Current selection
function XrayBrowser:_showFlatChapterPicker(chunks, current_chapter)
    local Blitbuffer = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")

    local self_ref = self
    local items = {}

    -- "Entire document/section" at top
    if self.scope then
        table.insert(items, {
            text = T(_("Entire section (%1)"), self.scope.page_summary or ""),
            bold = current_chapter == "all",
            _is_all_chapters = true,
        })
        table.insert(items, {
            text = _("Entire document"),
            bold = current_chapter == "all_reveal",
            dim = not self._scope_reveal_warned,
            separator = true,
            _is_all_reveal = true,
        })
    else
        local flat_gate = self:_spoilerGate()
        if not flat_gate then
            -- No spoiler gate (protection off, incl. finished/research)
            table.insert(items, {
                text = _("Entire document"),
                bold = current_chapter == "all" or current_chapter == "all_reveal",
                separator = true,
                _is_all_chapters = true,
            })
        else
            table.insert(items, {
                text = T(_("Entire document (to p. %1)"), flat_gate),
                bold = current_chapter == "all",
                _is_all_chapters = true,
            })
            table.insert(items, {
                text = _("Entire document"),
                bold = current_chapter == "all_reveal",
                dim = not self._mentions_spoiler_warned,
                separator = true,
                _is_all_reveal = true,
            })
        end
    end

    -- Page-range chunks
    for _idx, ch in ipairs(chunks) do
        local is_dim = false
        if self.scope then
            is_dim = ch.out_of_scope and not self._scope_reveal_warned
        else
            is_dim = ch.unread and not self._mentions_spoiler_warned
        end
        table.insert(items, {
            text = ch.title or "",
            mandatory = ch.start_page,
            mandatory_dim = true,
            dim = is_dim,
            _chapter = ch,
        })
        if ch.is_current then
            items.current = #items
        end
    end

    local toc_menu = Menu:new{
        title = _("Pages"),
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        single_line = true,
        align_baselines = true,
        with_dots = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        line_color = Blitbuffer.COLOR_WHITE,
    }

    local menu_container = CenterContainer:new{
        dimen = Screen:getSize(),
        covers_fullscreen = true,
        toc_menu,
    }

    function toc_menu:onMenuSelect(item)
        if item._is_all_chapters then
            UIManager:close(menu_container)
            self_ref:navigateBack()
            self_ref:showMentions("all")
        elseif item._is_all_reveal then
            local warned = self_ref.scope and self_ref._scope_reveal_warned or self_ref._mentions_spoiler_warned
            if not warned then
                local warn_text = self_ref.scope
                    and _("This will scan beyond this Section X-Ray's scope.\n\nReveal all mentions?")
                    or _("This will scan beyond your X-Ray coverage.\n\nReveal all mentions?")
                self_ref._spoiler_dialog = ButtonDialog:new{
                    text = warn_text,
                    buttons = {
                        {{
                            text = _("Cancel"),
                            callback = function()
                                UIManager:close(self_ref._spoiler_dialog)
                            end,
                        }},
                        {{
                            text = _("Reveal"),
                            callback = function()
                                UIManager:close(self_ref._spoiler_dialog)
                                if self_ref.scope then
                                    self_ref._scope_reveal_warned = true
                                else
                                    self_ref._mentions_spoiler_warned = true
                                end
                                UIManager:close(menu_container)
                                self_ref:navigateBack()
                                self_ref:showMentions("all_reveal")
                            end,
                        }},
                    },
                }
                UIManager:show(self_ref._spoiler_dialog)
            else
                UIManager:close(menu_container)
                self_ref:navigateBack()
                self_ref:showMentions("all_reveal")
            end
        elseif item._chapter then
            local ch = item._chapter
            if ch.out_of_scope then
                if not self_ref._scope_reveal_warned then
                    self_ref._spoiler_dialog = ButtonDialog:new{
                        text = _("This chapter is outside this Section X-Ray's scope.\n\nReveal mentions?"),
                        buttons = {
                            {{
                                text = _("Cancel"),
                                callback = function()
                                    UIManager:close(self_ref._spoiler_dialog)
                                end,
                            }},
                            {{
                                text = _("Reveal"),
                                callback = function()
                                    UIManager:close(self_ref._spoiler_dialog)
                                    self_ref._scope_reveal_warned = true
                                    UIManager:close(menu_container)
                                    self_ref:navigateBack()
                                    self_ref:showMentions(ch)
                                end,
                            }},
                        },
                    }
                    UIManager:show(self_ref._spoiler_dialog)
                else
                    UIManager:close(menu_container)
                    self_ref:navigateBack()
                    self_ref:showMentions(ch)
                end
            elseif ch.unread then
                if not self_ref._mentions_spoiler_warned then
                    self_ref._spoiler_dialog = ButtonDialog:new{
                        text = _("This chapter is beyond your X-Ray coverage.\n\nReveal mentions?"),
                        buttons = {
                            {{
                                text = _("Cancel"),
                                callback = function()
                                    UIManager:close(self_ref._spoiler_dialog)
                                end,
                            }},
                            {{
                                text = _("Reveal"),
                                callback = function()
                                    UIManager:close(self_ref._spoiler_dialog)
                                    self_ref._mentions_spoiler_warned = true
                                    UIManager:close(menu_container)
                                    self_ref:navigateBack()
                                    self_ref:showMentions(ch)
                                end,
                            }},
                        },
                    }
                    UIManager:show(self_ref._spoiler_dialog)
                else
                    UIManager:close(menu_container)
                    self_ref:navigateBack()
                    self_ref:showMentions(ch)
                end
            else
                UIManager:close(menu_container)
                self_ref:navigateBack()
                self_ref:showMentions(ch)
            end
        end
        return true
    end

    function toc_menu:onMenuHold(item)
        UIManager:show(InfoMessage:new{
            show_icon = false,
            text = item.text or "",
        })
        return true
    end

    toc_menu.close_callback = function()
        UIManager:close(menu_container)
    end
    toc_menu.show_parent = menu_container

    toc_menu:switchItemTable(nil, items, items.current or -1)
    UIManager:show(menu_container)
end

--- What reads the book's text or its name index, run so that it can wait for a
--- child process: the pages of a long PDF (B956), a whole-book index pass.
function XrayBrowser:_whileReading(fn)
    if not require("koassistant.ui.waiting").overPages(self.ui, fn) then
        require("ui/trapper"):wrap(fn)
    end
end

--- Unified Mentions: show X-Ray items in a chapter, all chapters, or specific chapter.
--- @param chapter table|string|nil nil=current chapter, "all"=aggregate, table=specific chapter
function XrayBrowser:showMentions(chapter)
    if not self.ui or not self.ui.document then
        UIManager:show(InfoMessage:new{
            text = _("No book open."),
            timeout = 3,
        })
        return
    end

    -- Section X-Rays: default to entire scope instead of current chapter.
    -- A book marked Finished likewise defaults to the whole book (B030):
    -- the gate already stands down for it, so the chapter default would
    -- only hide the rest behind one more tap.
    if chapter == nil and self.scope then
        chapter = "all"
    elseif chapter == nil then
        local BookSettings = require("koassistant.books.book_settings")
        local SafeDocSettings = require("koassistant.storage.doc_settings")
        local ds = SafeDocSettings.resolve(self.metadata and self.metadata.book_file, self.ui)
        local features = self.metadata and self.metadata.configuration
            and self.metadata.configuration.features
        if BookSettings.resolveSpoilerPosture(ds, features).reason == "finished" then
            chapter = "all"
        end
    end

    -- Determine notification text
    local is_all = (chapter == "all" or chapter == "all_reveal")
    local notif_text = is_all and _("Analyzing book…") or _("Analyzing chapter…")
    UIManager:show(Notification:new{ text = notif_text })

    local self_ref = self
    UIManager:scheduleIn(0.2, function() self_ref:_whileReading(function()
        local XrayIndex = require("koassistant.xray.xray_index")
        local by_index = XrayIndex.supported(self_ref.ui.document)
        local text, chapter_title
        local display_chapter = chapter  -- track what we're showing for the picker
        local mentions_gate = self_ref:_spoilerGate()  -- F2: posture-routed, position-strict

        -- Gate-crossing chapter clip (device round 2026-08-15): the chapter
        -- the reader is INSIDE crosses the gate — this surface used to
        -- extract its WHOLE span (the tree and the per-entity mention pages
        -- already clipped), so just entering chapter N revealed every entity
        -- in its unread tail. Clip the range at the gate page; the
        -- session-level reveal flag (_mentions_spoiler_warned, same one the
        -- picker's beyond-gate confirm sets) lifts the clip.
        local clipped_to
        local function gatedChapter(ch)
            if mentions_gate and not self_ref._mentions_spoiler_warned
                    and ch.start_page and ch.start_page <= mentions_gate
                    and (ch.end_page or 0) > mentions_gate then
                clipped_to = mentions_gate
                return {
                    title = ch.title,
                    start_page = ch.start_page,
                    end_page = mentions_gate,
                    depth = ch.depth,
                }
            end
            return ch
        end

        local range -- { start_page, end_page } of what the list counts
        local span  -- a section's own span: read in a moment when not stored
        if is_all then
            -- Aggregate: page range depends on context
            -- Section X-Ray "all" = scope bounds; main X-Ray "all" = the
            -- spoiler gate (reading position; whole book when protection off)
            -- "all_reveal" = entire book
            local total_pages = self_ref.ui.document.info.number_of_pages or 0
            if total_pages == 0 then
                UIManager:show(InfoMessage:new{
                    text = _("Could not determine book length."),
                    timeout = 3,
                })
                return
            end
            local start_page = 1
            local end_page
            if self_ref.scope and chapter ~= "all_reveal" then
                -- Section X-Ray: scope bounds
                start_page = self_ref.scope_start or 1
                end_page = self_ref.scope_end or total_pages
                span = { first = start_page, last = end_page }
            elseif chapter == "all_reveal" then
                end_page = total_pages
            else
                end_page = mentions_gate or total_pages
            end
            range = { start_page = start_page, end_page = end_page }
            chapter_title = ""
        elseif type(chapter) == "table" then
            -- Specific chapter from picker
            range = gatedChapter(chapter)
            chapter_title = chapter.title or ""
        else
            -- Current chapter (default — deepest TOC match; flat page chunk
            -- when there is no TOC)
            local cur = getChapterBoundaries(self_ref.ui, nil)
                or getPageRangeChapter(self_ref.ui)
            if cur then
                range = gatedChapter(cur)
                chapter_title = cur.title or ""
            else
                text, chapter_title = getCurrentChapterText(self_ref.ui, nil, self_ref)
            end
        end

        -- Counts from the per-book name index: the same numbers as Chapter
        -- Appearances, whole book or section read once and stored (the
        -- whole-book text used to be cut at 5 MB, a quarter of a very large
        -- book). A single chapter uses it when it is ready and reads its own
        -- text otherwise (a chapter is quick either way).
        local found, carried_found
        if by_index and range then
            local layout
            if is_all then
                layout = self_ref:_nameLayout(span)
                if not layout then return end
            else
                layout = XrayIndex.ready(self_ref.ui, self_ref:_indexForms())
            end
            if layout then
                found = self_ref:_mentionsFromIndex(layout, range.start_page, range.end_page)
                -- #116 (B393): the carried names the same pages mention.
                -- Names the index does not hold yet are fetched in the
                -- background and show the next time (never a wait here).
                if self_ref:_carriedInCategories() and not layout.span then
                    local carried_forms = self_ref:_carriedIndexForms()
                    if #XrayIndex.missing(layout, carried_forms) > 0 then
                        XrayIndex.request(self_ref.ui, carried_forms)
                    end
                    carried_found = self_ref:_carriedMentionsFromIndex(layout,
                        range.start_page, range.end_page)
                end
            end
        end
        if not found then
            if range and not text then text = self_ref:_getChapterText(range) end
            if not text or text == "" then
                local msg
                if is_all then
                    msg = self_ref.ui.document.info.has_pages
                        and _("Could not extract book text. PDF text extraction may not be available for this document.")
                        or _("Could not extract book text.")
                else
                    msg = self_ref.ui.document.info.has_pages
                        and _("Could not extract chapter text. PDF text extraction may not be available for this document.")
                        or _("Could not extract chapter text.")
                end
                UIManager:show(InfoMessage:new{
                    text = msg,
                    timeout = 5,
                })
                return
            end
            found = XrayParser.findItemsInChapter(self_ref.xray_data, text)
        end

        -- Build menu items
        local items = {}

        -- Chapter picker button at top
        local picker_label
        local chapter_depth = type(chapter) == "table" and chapter.depth or nil
        if is_all then
            if self_ref.scope and chapter ~= "all_reveal" then
                picker_label = T(_("Entire section (%1) ▾"), self_ref.scope.page_summary or "")
            elseif chapter == "all_reveal" or not mentions_gate then
                picker_label = _("Entire document ▾")
            else
                picker_label = T(_("To p. %1 ▾"), mentions_gate)
            end
        elseif chapter_title and chapter_title ~= "" then
            picker_label = clipped_to
                and T(_("%1 (up to p. %2) ▾"), chapter_title, clipped_to)
                or (chapter_title .. " ▾")
        else
            picker_label = clipped_to
                and T(_("This Chapter (up to p. %1) ▾"), clipped_to)
                or _("This Chapter ▾")
        end

        table.insert(items, {
            text = picker_label,
            mandatory = chapter_depth and chapter_depth > 1 and ("Lv." .. chapter_depth) or nil,
            mandatory_dim = true,
            bold = true,
            callback = function()
                self_ref:showChapterPicker(display_chapter)
            end,
            separator = true,
        })

        -- Reveal row while the span is clipped: one confirm, then this
        -- session's Mentions views show unclipped (same flag the picker's
        -- beyond-gate confirm sets)
        if clipped_to then
            table.insert(items, {
                text = _("Show the whole chapter…"),
                mandatory = _("may contain spoilers"),
                mandatory_dim = true,
                callback = function()
                    self_ref._spoiler_dialog = ButtonDialog:new{
                        text = _("The rest of this chapter is beyond your reading position.\n\nReveal mentions?"),
                        buttons = {
                            {{
                                text = _("Cancel"),
                                callback = function()
                                    UIManager:close(self_ref._spoiler_dialog)
                                end,
                            }},
                            {{
                                text = _("Reveal"),
                                callback = function()
                                    UIManager:close(self_ref._spoiler_dialog)
                                    self_ref._mentions_spoiler_warned = true
                                    self_ref:navigateBack()
                                    self_ref:showMentions(chapter)
                                end,
                            }},
                        },
                    }
                    UIManager:show(self_ref._spoiler_dialog)
                end,
            })
        end

        local carried_n = carried_found and #carried_found or 0
        if #found == 0 and carried_n == 0 then
            -- No results: show picker with empty-state message so user can try other chapters
            table.insert(items, {
                text = _("No X-Ray items found in this text."),
                dim = true,
            })
        end

        -- Build nav entries for prev/next navigation in detail view
        local nav_entries = {}
        for _idx, entry in ipairs(found) do
            table.insert(nav_entries, {
                item = entry.item,
                category_key = entry.category_key,
                name = XrayParser.getItemName(entry.item, entry.category_key),
            })
        end

        -- Item list — with comparison bars (round 5): counts normalized to
        -- the list max, so relative presence in this scope reads at a glance
        local max_count = 0
        for _idx, entry in ipairs(found) do
            if entry.count > max_count then max_count = entry.count end
        end
        for _idx, entry in ipairs(carried_found or {}) do
            if entry.count > max_count then max_count = entry.count end
        end
        local count_width = #tostring(max_count)
        for _idx, entry in ipairs(found) do
            local nav_entry = nav_entries[_idx]
            local short_cat = CHAPTER_CATEGORY_SHORT[entry.category_key] or entry.category_label
            local captured_idx = _idx
            table.insert(items, entryRow(self_ref, {
                text = nav_entry.name,
                -- No mandatory_dim here (round 10): this column carries the
                -- comparison HISTOGRAM, and graying it out grayed the bars —
                -- normal ink for this view, unlike the plain-info columns of
                -- the other lists
                mandatory = string.format("[%s] %s", short_cat,
                    buildDistributionBar(entry.count, max_count, 6, count_width)),
            }, nav_entry.item, nav_entry.category_key, nav_entry.name,
                { entries = nav_entries, index = captured_idx, label = _("Mentions") }))
        end

        -- #116 (B393): carried names these pages mention, under their own
        -- header (the marks already underline them). A row opens the carried
        -- entry's page.
        if carried_n > 0 then
            if #items > 0 then items[#items].separator = true end
            table.insert(items, {
                text = carriedSectionTitle(self_ref.metadata.book_file, carried_n),
                bold = true,
                callback = function() end,
            })
            local carried_rows = {}
            for i, entry in ipairs(carried_found) do
                carried_rows[i] = { idx = entry.idx, stub = entry.stub }
            end
            for i, entry in ipairs(carried_found) do
                local captured_i = i
                local short_cat = CHAPTER_CATEGORY_SHORT[entry.stub.category]
                table.insert(items, {
                    text = entry.stub.name,
                    mandatory = (short_cat and ("[" .. short_cat .. "] ") or "")
                        .. buildDistributionBar(entry.count, max_count, 6, count_width),
                    callback = function()
                        self_ref:showDormantDetail(entry.idx, entry.stub,
                            { rows = carried_rows, index = captured_i })
                    end,
                })
            end
        end

        -- Title: just "Mentions (N)" — the scope already lives in the picker
        -- row right below, naming it twice cramped the title bar (round 5).
        -- Two-line rows: a long chapter name in the picker row wraps instead
        -- of truncating its "▾" away (device round 2026-08-13)
        self_ref:navigateForward(carried_n > 0
                and T(_("Mentions (%1 + %2)"), #found, carried_n)
                or T(_("Mentions (%1)"), #found), items, nil, {
            single_line = false,
            multilines_forced = true,
            items_max_lines = 2,
        })
    end) end)
end

--- Per-entry counts over [first, last] from a name-index layout (the Mentions
--- view's rows), sorted by count: the one matcher, with cross-entity
--- containment, exactly as Chapter Appearances counts.
function XrayBrowser:_mentionsFromIndex(layout, first, last)
    local XrayIndex = require("koassistant.xray.xray_index")
    -- Pages in hidden flows stay out, as the text path's flow-aware read did
    local doc = self.ui and self.ui.document
    local hidden = doc and doc.hasHiddenFlows and doc:hasHiddenFlows()
    local results = {}
    for _idx, cat in ipairs(XrayParser.getCategories(self.xray_data) or {}) do
        if not XrayParser.TEXT_MATCH_EXCLUDED[cat.key] then
            for _idx2, item in ipairs(cat.items) do
                local set = XrayParser.matchTermSet(item)
                if set then
                    -- the containing handles (the costly part) only for a
                    -- name the index holds at all: they only remove spans,
                    -- as _carriedMentionsFromIndex counts (the sweep of 2026-11-06)
                    local counts, total = XrayIndex.entityPages(layout, set, nil, first, last)
                    if total and total > 0 then
                        local handles = XrayParser.containingMatchHandles(self.xray_data, item)
                        if handles then
                            counts, total = XrayIndex.entityPages(layout, set, handles, first, last)
                        end
                    end
                    if hidden and counts then
                        total = 0
                        for p, c in pairs(counts) do
                            if doc:getPageFlow(p) == 0 then total = total + c end
                        end
                    end
                    if total and total > 0 then
                        results[#results + 1] = {
                            item = item,
                            category_key = cat.key,
                            category_label = cat.label,
                            count = total,
                        }
                    end
                end
            end
        end
    end
    table.sort(results, function(a, b) return a.count > b.count end)
    return results
end

--- Carried entries mentioned on pages [first, last] (#116, B393), sorted by
--- count: the Mentions view's second section, shown with the carried-entries
--- dial on. Counted from the name index like this book's own entries; a
--- carried entry whose forms the index does not hold yet is left out until
--- the index catches up (the caller asks for them in the background).
--- @return table Array of { idx, stub, count }
function XrayBrowser:_carriedMentionsFromIndex(layout, first, last)
    local results = {}
    local ledger = self.xray_data and self.xray_data[XrayParser.DORMANT_KEY]
    if type(ledger) ~= "table" then return results end
    local XrayIndex = require("koassistant.xray.xray_index")
    local doc = self.ui and self.ui.document
    local hidden = doc and doc.hasHiddenFlows and doc:hasHiddenFlows()
    local function visibleTotal(counts, total)
        if not (hidden and counts) then return total end
        local n = 0
        for p, c in pairs(counts) do
            if doc:getPageFlow(p) == 0 then n = n + c end
        end
        return n
    end
    for i, stub in ipairs(ledger) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= "" then
            local cat_key = type(stub.category) == "string" and stub.category or "characters"
            local set = not XrayParser.TEXT_MATCH_EXCLUDED[cat_key] and XrayParser.matchTermSet(stub)
            if set then
                local counts, total = XrayIndex.entityPages(layout, set, nil, first, last)
                if total and total > 0 then
                    -- Only a name that occurs pays for the containment rule:
                    -- an occurrence inside one of this book's longer names
                    -- ("Kubrick" in "Vivian Kubrick") is that entry's mention
                    local handles = XrayParser.containingMatchHandles(self.xray_data, stub)
                    if handles then
                        counts, total = XrayIndex.entityPages(layout, set, handles, first, last)
                    end
                    total = visibleTotal(counts, total or 0)
                    if total > 0 then
                        results[#results + 1] = { idx = i, stub = stub, count = total }
                    end
                end
            end
        end
    end
    table.sort(results, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.stub.name < b.stub.name
    end)
    return results
end

--- A count of mentions with its scope, as one sentence. A count of one reads "1 mention".
--- Pure but for the translation.
--- @param scope string|nil a chapter's title; nil = the whole book
--- @param boundary number|nil the page the list stops at (the spoiler limit); nil = none
--- @param n number
function XrayBrowser.mentionsLine(scope, boundary, n)
    local one = n == 1
    if scope and boundary then
        return T(one and _("%1 (up to p. %2): %3 mention") or _("%1 (up to p. %2): %3 mentions"), scope, boundary, n)
    elseif scope then
        return T(one and _("%1: %2 mention") or _("%1: %2 mentions"), scope, n)
    elseif boundary then
        return T(one and _("Whole book (up to p. %1): %2 mention") or _("Whole book (up to p. %1): %2 mentions"), boundary, n)
    end
    return T(one and _("Whole book: %1 mention") or _("Whole book: %1 mentions"), n)
end

--- Show all X-Ray items in a specific chapter (given boundaries)
--- Called from distribution view when tapping a chapter.
--- Unlike showMentions(), takes arbitrary chapter boundaries
--- and does not include a TOC depth picker.
--- @param chapter table {title, start_page, end_page}
function XrayBrowser:showChapterItemsAt(chapter)
    if not self.ui or not self.ui.document then
        UIManager:show(InfoMessage:new{
            text = _("No book open."),
            timeout = 3,
        })
        return
    end

    UIManager:show(Notification:new{
        text = _("Analyzing chapter…"),
    })

    local self_ref = self
    UIManager:scheduleIn(0.2, function() self_ref:_whileReading(function()
        local text = self_ref:_getChapterText(chapter)

        if not text or text == "" then
            local msg = self_ref.ui.document.info.has_pages
                and _("Could not extract chapter text. PDF text extraction may not be available for this document.")
                or _("Could not extract chapter text.")
            UIManager:show(InfoMessage:new{
                text = msg,
                timeout = 5,
            })
            return
        end

        local found = XrayParser.findItemsInChapter(self_ref.xray_data, text)

        if #found == 0 then
            local msg = chapter.title and chapter.title ~= ""
                and T(_("No X-Ray items found in \"%1\"."), chapter.title)
                or _("No X-Ray items found in this chapter.")
            UIManager:show(InfoMessage:new{
                text = msg,
                timeout = 4,
            })
            return
        end

        -- Build nav entries for prev/next navigation in detail view
        local nav_entries = {}
        for _idx, entry in ipairs(found) do
            table.insert(nav_entries, {
                item = entry.item,
                category_key = entry.category_key,
                name = XrayParser.getItemName(entry.item, entry.category_key),
            })
        end

        local items = {}
        for _idx, entry in ipairs(found) do
            local nav_entry = nav_entries[_idx]
            local short_cat = CHAPTER_CATEGORY_SHORT[entry.category_key] or entry.category_label
            local captured_idx = _idx
            table.insert(items, entryRow(self_ref, {
                text = nav_entry.name,
                mandatory = string.format("[%s] %s", short_cat, T(_("%1x"), entry.count)),
                mandatory_dim = true,
            }, nav_entry.item, nav_entry.category_key, nav_entry.name,
                { entries = nav_entries, index = captured_idx, label = _("Mentions") }))
        end

        local title
        if chapter.title and chapter.title ~= "" then
            title = XrayBrowser.mentionsLine(chapter.title, nil, #found)
        else
            title = T(#found == 1 and _("Chapter: %1 mention") or _("Chapter: %1 mentions"), #found)
        end

        self_ref:navigateForward(title, items)
    end) end)
end

--- Build the Chapter Appearances tree and display it (slice 4 + TOC-mimic
--- round, ref #78): the full TOC hierarchy in KOReader's OWN TOC shape —
--- expand/collapse arrows on parent rows (left-zone tap toggles, readertoc
--- idiom via the shared menu's onMenuSelect wrap), no arrows on terminal
--- nodes, top level collapsed on entry with the reader's current chain
--- auto-expanded, the current node BOLD — with a mention count + histogram
--- bar at the end of every row, powered by the one gatherMentionHits pass
--- (counts and mention lists consistent by construction). Stock-TOC row
--- styling: single truncated lines, dotted leaders to the histogram, no
--- divider lines (round 9). Bars normalize GLOBALLY (monotone: a bigger
--- count is never a shorter bar; parents are roll-ups so theirs dominate).
--- Spoiler gating is DISPLAY-only: all hits are in memory; concealed rows
--- show "···" until revealed (instant flip, one-time confirm; revealing a
--- parent reveals its subtree), a node whose span crosses the gate shows
--- its count clipped at the gate.
--- @param item table The X-Ray item
--- @param category_key string Category key
--- @param item_title string Display name for the item
--- @param data table Mutable distribution state {nodes, hits, gate, revealed, expanded, ...}
--- @param is_refresh boolean If true, update menu in-place; if false, navigateForward
function XrayBrowser:_buildDistributionView(item, category_key, item_title, data, is_refresh, detail_context)
    local self_ref = self
    local nodes = data.nodes
    local gate = data.gate

    -- Tree row metrics (round 8): our compact 20-row default, or the
    -- reader's own KOReader ToC settings when opted in — screens vary too
    -- much for one number to be right everywhere, but most users never
    -- touch KOReader's ToC density, so following it by default would undo
    -- the compact look
    local br_features = (self.metadata and self.metadata.configuration
        and self.metadata.configuration.features) or {}
    local tree_perpage = TREE_PERPAGE
    local tree_font
    if br_features.xray_appearances_rows == "follow_toc" then
        tree_perpage = G_reader_settings:readSetting("toc_items_per_page") or 14
        tree_font = G_reader_settings:readSetting("toc_items_font_size")
            or Menu.getItemFontSize(tree_perpage)
    else
        tree_font = Menu.getItemFontSize(tree_perpage)
    end

    -- Anything still concealed? (unrevealed beyond-gate/out-of-scope rows,
    -- or an unrevealed node whose span CROSSES the gate — its tail is hidden)
    local concealed = false
    for i, n in ipairs(nodes) do
        if not data.revealed[i] then
            if n.unread or n.out_of_scope then
                concealed = true
                break
            end
            if gate and n.start_page <= gate and n.end_page > gate then
                concealed = true
                break
            end
        end
    end

    local items = {}

    -- "All appearances" (rounds 4–5): door to the whole-book mention list —
    -- count on the right, the spoiler clip in parentheses. Complete (no
    -- gate, or everything revealed) → unclipped. Not on section browsers
    -- (their scope is the boundary; the rows already cover it).
    if not self.scope then
        local fully = (not gate) or not concealed
        table.insert(items, {
            text = fully and _("All appearances")
                or T(_("All appearances (up to p. %1)"), gate),
            bold = true,
            mandatory = tostring((fully and data.total_full or data.total_gated) or 0),
            mandatory_dim = true,
            callback = function()
                self_ref:_showChapterMentions(item, category_key, item_title, nil,
                    { hits = data.hits, dist = data.layout and data or nil, no_clip = fully or nil })
            end,
        })
    end

    -- Reveal-all row while anything is concealed (counts are already in
    -- memory — this is a display flip, not a scan)
    if concealed then
        table.insert(items, {
            text = self.scope and _("Reveal beyond scope") or _("Reveal all chapters"),
            mandatory = self.scope and _("outside section scope") or _("may contain spoilers"),
            mandatory_dim = true,
            bold = true,
            callback = function()
                -- A section's span-only first view completes the rest first
                self_ref:_completeDistribution(data, function()
                    for j = 1, #nodes do
                        data.revealed[j] = true
                    end
                    data.spoiler_warned = true
                    data._focus_idx = nil
                    self_ref:_buildDistributionView(item, category_key, item_title, data, true)
                end)
            end,
        })
    end
    if #items > 0 then items[#items].separator = true end

    -- Expand/collapse machinery (only when the TOC actually has parents) —
    -- the readertoc prototypes: one expand + one collapse button, items get
    -- an instance as their state widget; the shared menu's onMenuSelect wrap
    -- routes left-zone taps to state.callback(index)
    local has_parents = false
    for i, n in ipairs(nodes) do
        if n._is_parent then
            has_parents = true
            break
        end
    end
    local expand_proto, collapse_proto
    local button_width = 0
    if has_parents then
        local Button = require("ui/widget/button")
        local BD = require("ui/bidi")
        local icon_size = math.floor(Screen:getHeight() / tree_perpage * 2 / 5)
        button_width = icon_size * 2
        local function toggleNode(idx)
            if not idx then return end
            if data.expanded[idx] then
                data.expanded[idx] = nil
            else
                data.expanded[idx] = true
            end
            data._focus_idx = idx
            self_ref:_buildDistributionView(item, category_key, item_title, data, true)
        end
        expand_proto = Button:new{
            icon = "control.expand",
            icon_rotation_angle = BD.mirroredUILayout() and 180 or 0,
            width = button_width,
            icon_width = icon_size,
            icon_height = icon_size,
            bordersize = 0,
            show_parent = self.menu,
            callback = toggleNode,
            onTapSelectButton = function() end, -- pass through to onMenuSelect
        }
        collapse_proto = Button:new{
            icon = "control.collapse",
            width = button_width,
            icon_width = icon_size,
            icon_height = icon_size,
            bordersize = 0,
            show_parent = self.menu,
            callback = toggleNode,
            onTapSelectButton = function() end, -- pass through to onMenuSelect
        }
    end

    -- Visible set under the expand/collapse state (a node shows only while
    -- every ancestor is expanded)
    local visible = {}
    do
        local skip_deeper_than
        for i, n in ipairs(nodes) do
            local d = n.depth or 1
            if skip_deeper_than and d > skip_deeper_than then
                -- inside a collapsed subtree
            else
                skip_deeper_than = nil
                table.insert(visible, i)
                if n._is_parent and not data.expanded[i] then
                    skip_deeper_than = d
                end
            end
        end
    end

    -- Display counts + GLOBAL bar maximum over ALL nodes (visible or not, so
    -- bars keep their meaning across expand/collapse; reveals can raise it,
    -- like the old scan did)
    local shown_counts = {}
    local hidden_flags = {}
    local overall_max = 0
    for i, n in ipairs(nodes) do
        local hidden = (n.unread or n.out_of_scope) and not data.revealed[i]
        hidden_flags[i] = hidden
        if not hidden then
            local shown = data.revealed[i] and n.count or n.gated_count or n.count
            shown_counts[i] = shown
            if shown > overall_max then overall_max = shown end
        end
    end
    local count_width = overall_max > 0 and #tostring(overall_max) or 1

    -- Bold = the deepest VISIBLE node containing the reading position (the
    -- KOReader TOC current-entry idiom; collapsed deeper levels bold their
    -- visible ancestor)
    local bold_idx
    local best_depth = -1
    for _v, i in ipairs(visible) do
        local n = nodes[i]
        if n.is_current and (n.depth or 1) >= best_depth then
            best_depth = n.depth or 1
            bold_idx = i
        end
    end

    -- Indent unit: width of 4 spaces (the hierarchical picker idiom),
    -- measured at the tree's own row font
    local indent_unit = 0
    if (data.max_depth or 0) > 1 then
        local Font = require("ui/font")
        local TextWidget = require("ui/widget/textwidget")
        local tmp = TextWidget:new{
            text = "    ",
            face = Font:getFace("smallinfofont", tree_font),
        }
        indent_unit = tmp:getSize().w
        tmp:free()
    end

    local node_to_item = {}
    for _v, i in ipairs(visible) do
        local n = nodes[i]
        local captured_i = i
        local node_title = n.title
        if not node_title or node_title == "" then
            node_title = T(_("Page %1"), n.start_page)
        end
        local st
        if n._is_parent and expand_proto then
            st = (data.expanded[i] and collapse_proto or expand_proto):new{}
        end
        node_to_item[i] = #items + 1
        if hidden_flags[i] then
            -- Concealed: dimmed, tap to reveal (one-time confirm); revealing
            -- a parent reveals its subtree — the consent covers the span.
            -- The arrow still expands without revealing (titles are TOC
            -- data, never gated — only counts are)
            table.insert(items, {
                text = node_title,
                indent = indent_unit * ((n.depth or 1) - 1),
                state = st,
                index = i,
                mandatory = "···",
                mandatory_dim = true,
                dim = true,
                callback = function()
                    local function do_reveal()
                        self_ref:_completeDistribution(data, function()
                            data.revealed[captured_i] = true
                            for j = captured_i + 1, #nodes do
                                if (nodes[j].depth or 1) <= (n.depth or 1) then break end
                                data.revealed[j] = true
                            end
                            data._focus_idx = captured_i
                            self_ref:_buildDistributionView(item, category_key, item_title, data, true)
                        end)
                    end
                    if not data.spoiler_warned then
                        local warn_text = self_ref.scope
                            and _("This chapter is outside this Section X-Ray's scope.\n\nReveal mentions?")
                            or _("This chapter is beyond your reading position and may contain spoilers.\n\nReveal mentions?")
                        local confirm_dialog
                        confirm_dialog = ButtonDialog:new{
                            text = warn_text,
                            buttons = {{
                                {
                                    text = _("Cancel"),
                                    callback = function()
                                        UIManager:close(confirm_dialog)
                                    end,
                                },
                                {
                                    text = _("Reveal"),
                                    callback = function()
                                        UIManager:close(confirm_dialog)
                                        data.spoiler_warned = true
                                        do_reveal()
                                    end,
                                },
                            }},
                        }
                        UIManager:show(confirm_dialog)
                    else
                        do_reveal()
                    end
                end,
            })
        else
            local shown = shown_counts[i] or 0
            table.insert(items, {
                text = node_title,
                bold = (i == bold_idx) or nil,
                indent = indent_unit * ((n.depth or 1) - 1),
                state = st,
                index = i,
                mandatory = buildDistributionBar(shown, overall_max, nil, count_width),
                mandatory_dim = (shown == 0),
                callback = function()
                    if shown > 0 then
                        -- Mention list scoped to this node's span; a node the
                        -- user revealed opens unclipped
                        self_ref:_showChapterMentions(item, category_key, item_title, n,
                            { hits = data.hits, dist = data.layout and data or nil,
                              no_clip = data.revealed[captured_i] or nil })
                    else
                        UIManager:show(Notification:new{
                            text = T(_("No X-Ray items in \"%1\"."),
                                n.title or _("this chapter")),
                        })
                    end
                end,
            })
        end
    end
    -- Convert focus from node index to row index (accounts for header rows;
    -- a toggled-collapsed target still maps — it stays visible itself)
    if data._focus_idx and node_to_item[data._focus_idx] then
        data._focus_idx = node_to_item[data._focus_idx]
    end

    -- Name-only title (the round-5 truncation rule); the All row carries the
    -- total
    local title = item_title

    if is_refresh then
        -- Update menu in-place, preserving scroll position
        self.current_title = title
        self:_switchMenuItems(title, items, data._focus_idx)
    else
        -- The stock-TOC look (maintainer round 9): single truncated lines,
        -- dotted leaders running to the histogram, no divider lines; denser
        -- rows than the rest of the browser (round 10), font from KOReader's
        -- own perpage→size mapping
        self:navigateForward(title, items, data._focus_idx, {
            single_line = true,
            with_dots = true,
            align_baselines = true,
            line_color = require("ffi/blitbuffer").COLOR_WHITE,
            state_w = has_parents and button_width or nil,
            items_per_page = tree_perpage,
            items_font_size = tree_font,
            items_mandatory_font_size = tree_font - 4,
        })
        -- Stash item detail info so back from distribution reopens the TextViewer
        -- (opened from a list's long press, back shows that list instead)
        local top = self.nav_stack[#self.nav_stack]
        if top and not (detail_context and detail_context.from_list) then
            local left = detail_context and detail_context.dismiss_viewer
            top.reopen_detail = {
                item = item,
                category_key = category_key,
                title = item_title,
                source = detail_context and detail_context.source,
                nav_context = detail_context and detail_context.nav_context,
                place = left and left:capturePlace() or nil,
            }
        end
        -- Close the item detail TextViewer now that distribution is ready underneath
        if detail_context and detail_context.dismiss_viewer then
            self:_dismissDetail(detail_context.dismiss_viewer)
        end
    end

    -- Search-return chain (round 4): reopen the mention page the user came
    -- from, one stack level above the freshly built distribution
    if not is_refresh and XrayBrowser._pending_mentions then
        local pm = XrayBrowser._pending_mentions
        XrayBrowser._pending_mentions = nil
        if not pm.book_file or pm.book_file == self.metadata.book_file then
            local target_chapter
            if not pm.whole_book and pm.chapter_start_page then
                for _idx, n in ipairs(nodes) do
                    if n.start_page == pm.chapter_start_page
                        and (not pm.chapter_title or n.title == pm.chapter_title)
                        and (not pm.chapter_depth or (n.depth or 1) == pm.chapter_depth) then
                        target_chapter = n
                        break
                    end
                end
                -- Chapter no longer found (rebuilt data): stay on distribution
                if not target_chapter then pm = nil end
            end
            if pm then
                self:_showChapterMentions(item, category_key, item_title, target_chapter,
                    { hits = data.hits, dist = data.layout and data or nil,
                      no_clip = pm.no_clip or nil })
            end
        end
    end
end

--- Return-info shape for the floating "Back to X-Ray" button (reopens the
--- browser at this entity's distribution view).
function XrayBrowser:_mentionReturnInfo(category_key, item_title)
    local return_info = {
        ui = self.ui,
        plugin_ref = self.metadata and self.metadata.plugin,
        category_key = category_key,
        item_name = item_title,
    }
    if self.scope then return_info.scope = self.scope end
    return return_info
end

--- Every form this browser's X-Ray matches (all text-matched entries): what
--- the per-book name index must hold for Chapter Appearances and Mentions.
function XrayBrowser:_indexForms()
    local forms, seen = {}, {}
    for _idx, cat in ipairs(XrayParser.getCategories(self.xray_data) or {}) do
        if not XrayParser.TEXT_MATCH_EXCLUDED[cat.key] then
            for _idx2, item in ipairs(cat.items) do
                local set = XrayParser.matchTermSet(item)
                for _idx3, f in ipairs(set and set.all or {}) do
                    if not seen[f] then
                        seen[f] = true
                        forms[#forms + 1] = f
                    end
                end
            end
        end
    end
    return forms
end

--- The forms of the carried entries (#116, B393): what Mentions' carried
--- section reads from the name index. Never REQUIRED of the index (this
--- book's own views must not wait on up to thousands of carried names); the
--- marks keep them there, and Mentions asks for them in the background.
function XrayBrowser:_carriedIndexForms()
    local forms, seen = {}, {}
    for _idx, stub in ipairs(self.xray_data[XrayParser.DORMANT_KEY] or {}) do
        if type(stub) == "table" and type(stub.name) == "string" and stub.name ~= ""
                and not XrayParser.TEXT_MATCH_EXCLUDED[
                    type(stub.category) == "string" and stub.category or "characters"] then
            local set = XrayParser.matchTermSet(stub)
            for _idx2, f in ipairs(set and set.all or {}) do
                if not seen[f] then
                    seen[f] = true
                    forms[#forms + 1] = f
                end
            end
        end
    end
    return forms
end

--- The name index for this browser's X-Ray (docs/xray_marks_freeze_plan.md
--- round 4): the stored layout when it holds every form; else a section's
--- own span, read now in a moment (the whole book follows in the
--- background); else one whole-book pass now, in a subprocess with a
--- tap-to-cancel message. Must run inside Trapper:wrap.
--- @param span table|nil { first, last }
--- @return table|nil layout (layout.span set when it covers only the span),
---   nil when cancelled or while KOReader re-lays the book out
function XrayBrowser:_nameLayout(span)
    local XrayIndex = require("koassistant.xray.xray_index")
    local ui = self.ui
    local forms = self:_indexForms()
    local layout = XrayIndex.ready(ui, forms)
    if layout then return layout end
    if not XrayIndex.stamp(ui) then
        UIManager:show(InfoMessage:new{
            text = _("KOReader is still laying out the book after a settings change. Try again in a moment."),
            timeout = 4,
        })
        return nil
    end
    return XrayIndex.buildNow(ui, forms, span)
end

--- Distribution counts from a name-index layout: per-page counts, every
--- node's count (clipped at the gate too), the totals. A span-only layout
--- (a section browser's first view) leaves `partial` set: counts outside it
--- are unknown until the first reveal completes them.
function XrayBrowser:_fillDistributionCounts(data, layout)
    local XrayIndex = require("koassistant.xray.xray_index")
    local total_pages = self.ui.document.info.number_of_pages or 0
    local sp = layout.span
    local page_counts = XrayIndex.entityPages(layout, data.set, data.handles,
        sp and sp[1], sp and sp[2]) or {}
    local prefix = { [0] = 0 }
    for p = 1, total_pages do
        prefix[p] = prefix[p - 1] + (page_counts[p] or 0)
    end
    local function spanCount(a, b)
        if b > total_pages then b = total_pages end
        if a < 1 then a = 1 end
        if b < a then return 0 end
        return prefix[b] - prefix[a - 1]
    end
    local gate = data.gate
    for _idx, n in ipairs(data.nodes) do
        n.count = spanCount(n.start_page, n.end_page)
        n.gated_count = (gate and n.start_page <= gate)
            and spanCount(n.start_page, math.min(n.end_page, gate)) or nil
    end
    data.layout = layout
    data.page_counts = page_counts
    data.partial = sp
    data.total_full = total_pages > 0 and prefix[total_pages] or 0
    data.total_gated = gate and spanCount(1, gate) or nil
end

--- Run `after` once the distribution holds the whole book: a section
--- browser's span-only first view completes on the first reveal beyond it
--- (stored index, or one pass now with a tap-to-cancel message).
function XrayBrowser:_completeDistribution(data, after)
    if not data.partial then return after() end
    local self_ref = self
    require("ui/trapper"):wrap(function()
        local layout = self_ref:_nameLayout(nil)
        if not layout then return end
        self_ref:_fillDistributionCounts(data, layout)
        after()
    end)
end

--- Mention rows for pages of the name index: every occurrence on those
--- pages with a bold-match snippet (the PTF shape KOReader's own search list
--- renders), the page, and its place on the page (the jump walks to it).
--- Pure against the document, so a long list builds in a subprocess.
local function indexMentionRows(document, pages, set, handles)
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local ContextExtractor = require("koassistant.request.context_extractor")
    local rows = {}
    for _idx, p in ipairs(pages) do
        local text = ContextExtractor.rangeText(document, p, p)
        if text ~= "" then
            local pieces = XrayParser.textPieces(text)
            local norm, ranges = XrayParser.normalizePieces(pieces)
            -- A name set to capitals only reads the capitals (B533 S2)
            local keep = set.caps and XrayParser.normalizePieces(pieces, true) or nil
            for k, o in ipairs(XrayParser.occurrencesIn(norm, set, handles, keep)) do
                local f, l = XrayParser.piecesForSpan(ranges, o[1], o[2])
                if f then
                    local before, match, after = XrayParser.snippetFromPieces(pieces, f, l)
                    rows[#rows + 1] = {
                        page = p,
                        display_page = p,
                        k = k,
                        row_text = table.concat({ TextBoxWidget.PTF_HEADER, "… ", before,
                            TextBoxWidget.PTF_BOLD_START, match, TextBoxWidget.PTF_BOLD_END,
                            after, " …" }),
                    }
                end
            end
        end
    end
    return rows
end

-- A mention list over more pages than this builds in a subprocess
-- (tap to cancel); fewer build in place
local MENTION_ROWS_IN_PROCESS_PAGES = 20

--- Where the k-th occurrence of a mention row sits: the page's words walked
--- for their xpointers, the same matcher as the row. nil when it cannot be
--- found (the page then opens at its top).
function XrayBrowser:_mentionXPointer(mention)
    local XrayIndex = require("koassistant.xray.xray_index")
    local doc = self.ui and self.ui.document
    if not (doc and mention.set) then return nil end
    local ok, pieces, norm = pcall(XrayIndex.pageWords, doc, mention.page, mention.page, 0)
    if not ok or not pieces then return nil end
    local ranges = {}
    for i, pc in ipairs(pieces) do ranges[i] = pc.range or false end
    -- Counted as the row was (capitals only, B533 S2)
    local keep
    if mention.set.caps then
        local kb = XrayParser.newPieceNormalizer(true)
        for _q, pc in ipairs(pieces) do kb.add(pc.text) end
        keep = kb.result()
    end
    local n = 0
    for _idx, o in ipairs(XrayParser.occurrencesIn(norm, mention.set, mention.handles, keep)) do
        local f, l = XrayParser.piecesForSpan(ranges, o[1], o[2])
        if f then
            for q = f, l do
                if pieces[q].inside then
                    n = n + 1
                    if n == mention.k then return pieces[f].ws end
                    break
                end
            end
        end
    end
    return nil
end

--- THE text-matching spoiler gate (F2, slice 4): routed through the posture
--- resolver, so research mode, a finished book, and the global/book spoiler
--- settings all govern it — protection off means NO gating anywhere in the
--- distribution/mention surfaces. Under protection the gate is
--- max(INSTALLED X-Ray coverage, reading position) — the installed
--- artifact's content already reveals through its coverage (maintainer
--- 2026-08-13: an entry can say "dies in chapter 12", so gating the
--- appearance surfaces below the version the reader chose to install
--- protects nothing), and a reader flipping BACK to re-read must not lose
--- spans they have already read. A complete install reveals everything.
--- nil = no gating. Section browsers return nil — scope replaces spoiler
--- gating (picking the section was the consent).
function XrayBrowser:_spoilerGate()
    local ui = self.ui
    if not (ui and ui.document) then return nil end
    if self.scope then return nil end
    local BookSettings = require("koassistant.books.book_settings")
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local ds = SafeDocSettings.resolve(self.metadata and self.metadata.book_file, ui)
    local features = self.metadata and self.metadata.configuration
        and self.metadata.configuration.features
    if not BookSettings.resolveSpoilerFree(ds, features) then return nil end
    local md = self.metadata
    if md and md.full_document then return nil end
    local total = ui.document.info and ui.document.info.number_of_pages
    local gate = getCurrentPage(ui) or 0
    if total and md and md.progress_decimal then
        -- The coverage is a flow position; the gate is a raw page (B335)
        local coverage = require("koassistant.request.context_extractor")
            .rawPageAt(ui.document, tonumber(md.progress_decimal) or 0, true) or 0
        if coverage > gate then gate = coverage end
    end
    if gate == 0 or (total and gate >= total) then return nil end
    return gate
end

--- Mention list (xray_marking_plan.md slices 1+4, ref #78): one row per
--- occurrence — page + bold-match context snippet (the exact PTF shape
--- KOReader's own search all-results list renders, ellipsized), readable IN
--- PLACE without touching the book position. Lives IN the browser stack:
--- lower-left up-arrow returns to Chapter Appearances, the hamburger stays
--- the browser's own. Tap = jump to THAT hit and enter the native search
--- session there (built-in highlighting + prev/next — no custom overlay,
--- maintainer verdict). chapter = nil → whole book. Spans are clipped by
--- the posture-routed spoiler gate (_spoilerGate) unless opts.no_clip (the
--- user revealed this span, or protection is off). opts.dist = the
--- distribution's name-index data (EPUB: rows read from the pages it points
--- at, the same matcher as its counts); opts.hits = its gathered hit list
--- (PDF); neither → gather here (PDF).
function XrayBrowser:_showChapterMentions(item, category_key, item_title, chapter, opts)
    local self_ref = self
    local ui = self.ui
    if not (ui and ui.document) then return end
    local dist = opts and opts.dist
    local terms = collectSearchTerms(item, item_title)
    if dist and dist.set then
        -- The index path also matches a name's bracketed and alef-optional
        -- forms: the search session a tap opens looks for the name or alias
        -- each came from too, or it would jump away from the tapped hit
        local seen, extra = {}, {}
        for _idx, t in ipairs(terms) do seen[t.text:lower()] = true end
        for _form, src in pairs(dist.set.source) do
            if not seen[src:lower()] then
                seen[src:lower()] = true
                extra[#extra + 1] = src
            end
        end
        table.sort(extra)
        for _idx, src in ipairs(extra) do
            terms[#terms + 1] = { text = src, regex = XrayParser.buildArabicSearchRegex(src) }
        end
    end
    if #terms == 0 then return end
    local pre_hits = opts and opts.hits
    if not dist and not pre_hits and not ui.document.findAllText then return end
    local no_clip = opts and opts.no_clip

    -- Span bounds: the chapter's page range, or the whole book — either
    -- way clipped at the spoiler gate unless no_clip
    local boundary = (not no_clip) and self_ref:_spoilerGate() or nil
    local first_page, last_page
    if chapter then
        first_page = chapter.start_page
        last_page = chapter.end_page
        if boundary and boundary < last_page then
            -- Crossing span: show up to the gate (an entirely-beyond
            -- span yields an empty list — reveal is the way in)
            last_page = math.max(boundary, first_page - 1)
        else
            boundary = nil  -- no visible clip on this span
        end
    else
        first_page = 1
        last_page = boundary
            or (ui.document.info and ui.document.info.number_of_pages)
    end
    if not (first_page and last_page) then return end

    local function render(mentions)
        -- Return descriptor: the search-return button relaunches THIS page
        local mentions_state = {
            whole_book = (not chapter) or nil,
            chapter_start_page = chapter and chapter.start_page or nil,
            chapter_title = chapter and chapter.title or nil,
            chapter_depth = chapter and chapter.depth or nil,
            no_clip = no_clip or nil,
            item_id = XrayEntry.idOf(item),
        }
        local list_items = {}
        for _i, m in ipairs(mentions) do
            local captured = m
            table.insert(list_items, {
                text = m.row_text,
                mandatory = T(_("p. %1"), m.display_page),
                mandatory_dim = true,
                callback = function()
                    self_ref:_gotoMentionAndSearch(category_key, item_title,
                        captured, terms, mentions_state)
                end,
            })
        end
        if #mentions == 0 then
            table.insert(list_items, {
                text = _("No exact text matches in this scope."),
                dim = true,
                callback = function() end,
            })
        end

        -- Scope + count as a header LINE above the entries (round 5: the
        -- menu title truncates — it carries only the entity name now)
        local scope_line = XrayBrowser.mentionsLine(
            chapter and (chapter.title or _("Chapter")) or nil, boundary, #mentions)
        table.insert(list_items, 1, {
            text = scope_line,
            bold = true,
            dim = true,
            separator = true,
            callback = function() end,
        })

        -- In the browser stack (round 4): lower-left up-arrow returns to
        -- Chapter Appearances, the hamburger stays the browser's own; the
        -- menu flips to multiline for the PTF bold-match snippets and flips
        -- back on navigate-back
        self_ref:navigateForward(item_title, list_items, nil, {
            single_line = false,
            multilines_forced = true,
            items_max_lines = 3,
        })
    end

    local function inSpan(all_hits)
        local mentions = {}
        for _idx, m in ipairs(all_hits) do
            if m.display_page and m.display_page >= first_page
                and m.display_page <= last_page then
                table.insert(mentions, m)
            end
        end
        return mentions
    end

    if dist then
        -- The pages the name index points at, read and matched here: a long
        -- list builds in a subprocess (tap to cancel)
        local pages = {}
        for p, c in pairs(dist.page_counts or {}) do
            if c > 0 and p >= first_page and p <= last_page then pages[#pages + 1] = p end
        end
        table.sort(pages)
        local doc = ui.document
        local function show(rows)
            for _idx, r in ipairs(rows) do
                r.set = dist.set
                r.handles = dist.handles
            end
            render(rows)
        end
        if #pages <= MENTION_ROWS_IN_PROCESS_PAGES then
            show(indexMentionRows(doc, pages, dist.set, dist.handles))
        else
            require("ui/trapper"):wrap(function()
                local completed, rows = require("koassistant.ui.waiting").runInSubprocess(
                    _("Collecting the mentions… (tap to cancel)"),
                    function() return indexMentionRows(doc, pages, dist.set, dist.handles) end)
                if not completed then return end
                show(type(rows) == "table" and rows or {})
            end)
        end
    elseif pre_hits then
        render(inSpan(pre_hits))
    else
        require("ui/trapper"):wrap(function()
            local hits = gatherMentionHitsInSubprocess(ui, terms,
                XrayParser.containingHandles(self_ref.xray_data, item))
            if hits then render(inSpan(hits)) end
        end)
    end
end

--- Jump to one mention and enter KOReader's native search session there —
--- the built-in search owns hit highlighting and prev/next navigation; the
--- floating "Back to X-Ray" button restores the ORIGIN reading position and
--- leads back to the mention page (round 4 points 5+6); reading on instead
--- keeps the new place deliberately. Location-stack snapshot too, so the
--- native back gesture also undoes the jump (A8, ref #78).
function XrayBrowser:_gotoMentionAndSearch(category_key, item_title, mention, terms, mentions_state)
    local ui = self.ui
    if not (ui and ui.document and ui.search) then return end
    -- Origin BEFORE anything moves: the return button jumps back here
    local origin = {}
    if not (ui.document.info and ui.document.info.has_pages) then
        origin.xp = (ui.rolling and ui.rolling.getLastProgress
            and ui.rolling:getLastProgress()) or ui.document:getXPointer()
    end
    -- (a page with nothing on it has no position to come back to, B878)
    if not origin.xp or origin.xp == "" then origin = { page = getCurrentPage(ui) } end
    -- A name-index row knows its page and its place there: walk the page
    -- for that occurrence's xpointer before anything moves
    local target_xp = (not mention.xp and mention.k) and self:_mentionXPointer(mention) or nil
    -- Reveal the page: covering widgets, then the browser
    if self._cleanup_widgets then
        for _cw, widget in ipairs(self._cleanup_widgets) do
            UIManager:close(widget)
        end
    end
    if self.menu then UIManager:close(self.menu) end
    if ui.link and ui.link.addCurrentLocationToStack then
        ui.link:addCurrentLocationToStack()
    end
    if mention.xp then
        ui:handleEvent(Event:new("GotoXPointer", mention.xp, mention.xp))
    elseif target_xp then
        ui:handleEvent(Event:new("GotoXPointer", target_xp, target_xp))
    elseif mention.page then
        ui:handleEvent(Event:new("GotoPage", mention.page))
    end
    local return_info = self:_mentionReturnInfo(category_key, item_title)
    return_info.origin = origin
    return_info.mentions_state = mentions_state
    if ui.document.info and ui.document.info.has_pages then
        -- PDF: no regex support — search the term that produced this hit
        launchSearchSession(ui, mention.term.text, false, return_info)
    else
        -- EPUB: regex-OR of every term so prev/next walks aliases too
        local pattern, cased = buildSearchPattern(terms)
        if pattern then
            launchSearchSession(ui, pattern, true, return_info, cased, terms[1] and terms[1].text)
        else
            launchSearchSession(ui, terms[1].text, false, return_info)
        end
    end
end

--- Show where a single entity appears across the book (Chapter Appearances,
--- slice 4 shape): the full TOC hierarchy with a count at EVERY level. On
--- EPUB the counts come from the per-book name index (koassistant_xray_index:
--- stored, or one pass now with a tap-to-cancel message; a section browser
--- reads its own span first and completes the rest on the first reveal
--- beyond it) and the mention lists read the pages it points at; PDFs keep
--- ONE gatherMentionHits pass. Either way counts and lists agree. Spoiler
--- gating is display-only (see _buildDistributionView).
--- Entry point: "Chapter Appearances" button in item detail view
--- @param item table The X-Ray item
--- @param category_key string Category key
--- @param item_title string Display name for the item
function XrayBrowser:showItemDistribution(item, category_key, item_title, detail_context)
    if not self.ui or not self.ui.document then
        UIManager:show(InfoMessage:new{
            text = _("No book open."),
            timeout = 3,
        })
        return
    end

    -- Check per-session cache (keyed by item table reference)
    self._dist_cache = self._dist_cache or {}
    local cache_key = tostring(item)
    local cached = self._dist_cache[cache_key]
    if cached then
        self:_buildDistributionView(item, category_key, item_title, cached, false, detail_context)
        return
    end

    local by_index = require("koassistant.xray.xray_index").supported(self.ui.document)
    if not by_index and not self.ui.document.findAllText then
        UIManager:show(InfoMessage:new{
            text = _("Text search is not supported for this document."),
            timeout = 3,
        })
        return
    end
    local terms, set
    if by_index then
        set = XrayParser.matchTermSet(item, item_title)
    else
        terms = collectSearchTerms(item, item_title)
    end
    if (by_index and not set) or (not by_index and #terms == 0) then
        UIManager:show(InfoMessage:new{
            text = T(_("No searchable name for \"%1\"."), item_title),
            timeout = 3,
        })
        return
    end

    local self_ref = self
    -- Trapper:wrap: a whole-book pass runs in a subprocess and this
    -- coroutine resumes when it lands (or ends when the reader cancels)
    UIManager:scheduleIn(0.2, function() require("ui/trapper"):wrap(function()
        local ui = self_ref.ui
        local gate = self_ref:_spoilerGate()

        -- Structure: the full TOC tree, or flat page-range chunks without a
        -- usable TOC. Ghost entries (markers sharing a page with a real
        -- chapter, e.g. Quran Juz pointers — end_page < start_page) carry no
        -- content and would only render dead 0-rows here (the picker keeps
        -- them: there they are jump targets).
        local raw_nodes, max_depth = getHierarchicalChapters(ui, gate, self_ref.scope)
        if not raw_nodes or #raw_nodes == 0 then
            raw_nodes = getAllPageRangeChapters(ui, gate, self_ref.scope)
            max_depth = 0
        end
        local nodes = {}
        for _idx, n in ipairs(raw_nodes or {}) do
            if n.end_page >= n.start_page then table.insert(nodes, n) end
        end
        if #nodes == 0 then
            UIManager:show(InfoMessage:new{
                text = _("Could not determine chapter structure."),
                timeout = 3,
            })
            return
        end

        local data = {
            nodes = nodes,
            max_depth = max_depth,
            gate = gate,
            revealed = {},
            spoiler_warned = false,
        }
        if by_index then
            data.set = set
            data.handles = XrayParser.containingMatchHandles(self_ref.xray_data, item)
            local span = self_ref.scope
                and { first = self_ref.scope_start, last = self_ref.scope_end } or nil
            local layout = self_ref:_nameLayout(span)
            if not layout then return end
            self_ref:_fillDistributionCounts(data, layout)
        else
            -- ONE native pass: every hit, whole book (display gating comes later)
            local hits = gatherMentionHitsInSubprocess(ui, terms,
                XrayParser.containingHandles(self_ref.xray_data, item))
            if not hits then return end
            -- Per-page prefix sums → a node's count is one subtraction, at any depth
            local total_pages = ui.document.info.number_of_pages or 0
            local page_counts = {}
            for _idx, h in ipairs(hits) do
                local p = h.display_page
                if p and p >= 1 and p <= total_pages then
                    page_counts[p] = (page_counts[p] or 0) + 1
                end
            end
            local prefix = { [0] = 0 }
            for p = 1, total_pages do
                prefix[p] = prefix[p - 1] + (page_counts[p] or 0)
            end
            local function spanCount(a, b)
                if b > total_pages then b = total_pages end
                if a < 1 then a = 1 end
                if b < a then return 0 end
                return prefix[b] - prefix[a - 1]
            end
            for _idx, n in ipairs(nodes) do
                n.count = spanCount(n.start_page, n.end_page)
                -- Clipped count for spans the gate cuts through (nil elsewhere)
                n.gated_count = (gate and n.start_page <= gate)
                    and spanCount(n.start_page, math.min(n.end_page, gate)) or nil
            end
            data.hits = hits
            data.total_full = total_pages > 0 and prefix[total_pages] or #hits
            data.total_gated = gate and spanCount(1, gate) or nil
        end

        -- Nothing anywhere (a section's span-only view still opens: the rest
        -- of the book is one reveal away)
        if data.total_full == 0 and not data.partial then
            local msg = ui.document.info.has_pages
                and T(_("No mentions of \"%1\" found. PDF text extraction may not be available for this document."), item_title)
                or T(_("No mentions of \"%1\" found in book text."), item_title)
            UIManager:show(InfoMessage:new{
                text = msg,
                timeout = 5,
            })
            return
        end

        -- Parent flags for the expand/collapse arrows (reverse pass — a node
        -- followed by a deeper node is a parent; the picker's idiom)
        do
            local depth = 0
            for i = #nodes, 1, -1 do
                if (nodes[i].depth or 1) < depth then
                    nodes[i]._is_parent = true
                end
                depth = nodes[i].depth or 1
            end
        end

        -- TOC-style initial view (maintainer round 2026-08-13): top level
        -- collapsed, the reader's current chain auto-expanded and focused
        local expanded = {}
        local cur_i, cur_depth = nil, -1
        for i, n in ipairs(nodes) do
            if n.is_current and (n.depth or 1) >= cur_depth then
                cur_depth = n.depth or 1
                cur_i = i
            end
        end
        -- Section browser with the reader outside the section: land on the
        -- first in-scope node instead
        if not cur_i and self_ref.scope then
            for i, n in ipairs(nodes) do
                if not n.out_of_scope then
                    cur_i = i
                    break
                end
            end
        end
        if cur_i then
            local d = nodes[cur_i].depth or 1
            for i = cur_i, 1, -1 do
                local nd = nodes[i].depth or 1
                if nd < d then
                    expanded[i] = true
                    d = nd
                end
            end
        end
        data.expanded = expanded
        data._focus_idx = cur_i
        self_ref._dist_cache[cache_key] = data
        self_ref:_buildDistributionView(item, category_key, item_title, data, false, detail_context)
    end) end)
end

--- Show search dialog (overlays as InputDialog)
function XrayBrowser:showSearch()
    local self_ref = self

    local input_dialog
    input_dialog = InputDialog:new{
        title = _("Search X-Ray"),
        input = "",
        input_hint = _("Name, term, description..."),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local query = input_dialog:getInputText()
                        UIManager:close(input_dialog)
                        if query and query ~= "" then
                            self_ref:showSearchResults(query)
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

--- Count other X-Rays available for cross-search (excludes current browser's X-Ray).
--- @return number count Number of other X-Rays
function XrayBrowser:_countOtherXrays()
    local book_file = self.metadata.book_file
    if not book_file then return 0 end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local sections = ActionCache.getSectionXrays(book_file)
    local main = ActionCache.getXrayCache(book_file)
    local total = #sections + (main and main.result and 1 or 0)
    return total > 1 and (total - 1) or 0
end

--- Open another X-Ray's browser from cross-section search results.
--- @param group table A result group from searchAllXrays()
--- @param result table A search result item to navigate to
function XrayBrowser:_openOtherXrayAtItem(group, result)
    local data = XrayParser.parse(group.cache_entry.result)
    if not data then return end
    local ActionCache = require("koassistant.artifacts.action_cache")

    -- Merge user aliases
    if self.metadata.book_file then
        local user_aliases = ActionCache.matchOverlay(self.metadata.book_file)
        if next(user_aliases) then
            XrayParser.mergeUserAliases(data, user_aliases)
        end
    end

    -- Build scope for section X-Rays
    local scope = nil
    if group.is_section then
        scope = {
            label = group.label,
            -- As the search found it in this layout (B503), else as stored
            start_page = group.scope_start or group.cache_entry.scope_start_page,
            end_page = group.scope_end or group.cache_entry.scope_end_page,
            page_summary = group.scope_summary or group.cache_entry.scope_page_summary,
            cache_key = group.key,
        }
    end

    local ce = group.cache_entry
    local browser_metadata = {
        title = self.metadata.title,
        progress = ce.progress_decimal and (math.floor(ce.progress_decimal * 100 + 0.5) .. "%"),
        model = ce.model,
        timestamp = ce.timestamp,
        book_file = self.metadata.book_file,
        used_book_text = ce.used_book_text,
        used_highlights = ce.used_highlights,
        used_annotations = ce.used_annotations,
        enable_emoji = self.metadata.enable_emoji,
        configuration = self.metadata.configuration,
        plugin = self.metadata.plugin,
        progress_decimal = ce.progress_decimal,
        full_document = ce.full_document,
        merged_from_books = ce.merged_from_books,
        merged_from = ce.merged_from,
        xray_categories = ce.xray_categories,
        scope = scope,
        _cleanup_widgets = self._cleanup_widgets,  -- preserve across X-Ray swaps
    }

    -- XrayBrowser is a singleton — close current browser before opening the new one.
    -- User returns to the book when they close the new browser.
    if self.menu then
        UIManager:close(self.menu)
    end
    self:show(data, browser_metadata, self.ui)
    local item_name = XrayParser.getItemName(result.item, result.category_key)
    self:showItemDetail(result.item, result.category_key, item_name)
end

--- Show cross-section search results (searches all OTHER X-Rays, navigates forward).
--- @param query string The search query
function XrayBrowser:_showCrossXrayResults(query)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local book_file = self.metadata.book_file
    if not book_file then return end

    UIManager:show(Notification:new{
        text = _("Searching other X-Rays…"),
    })
    local self_ref = self
    UIManager:scheduleIn(0.1, function()
        -- The open document places sections only when it IS this book
        local doc = self_ref.ui and self_ref.ui.document
        if doc and not require("koassistant.storage.doc_settings").samePath(doc.file, book_file) then
            doc = nil
        end
        local grouped = ActionCache.searchAllXrays(book_file, query, doc)

        -- Exclude current X-Ray from results
        local my_key = (self_ref.scope and self_ref.scope.cache_key) or "_xray_cache"
        local filtered = {}
        for _idx, group in ipairs(grouped) do
            if group.key ~= my_key then
                filtered[#filtered + 1] = group
            end
        end

        if #filtered == 0 then
            UIManager:show(InfoMessage:new{
                text = T(_("No results for \"%1\" in other X-Rays."), query),
                timeout = 3,
            })
            return
        end

        -- Build grouped results view
        local items = {}
        local total_results = 0
        local described = self_ref:_describedRows()
        local holds = described and type(query) == "string" and query ~= ""
            and XrayParser.searchMatcher(query) or nil
        for _idx, group in ipairs(filtered) do
            total_results = total_results + #group.results

            -- Section header
            local header_label
            if not group.is_section then
                header_label = _("Main X-Ray")
            else
                header_label = group.label or ""
                if group.scope_summary and group.scope_summary ~= "" then
                    header_label = header_label .. " (" .. group.scope_summary .. ")"
                end
            end
            if group.in_range then
                header_label = "▸ " .. header_label
            end
            table.insert(items, XrayBrowser.headingRow(header_label, described))

            -- Result items
            for _idx2, result in ipairs(group.results) do
                local item_name = XrayParser.getItemName(result.item, result.category_key)
                local match_label = result.category_label
                if result.match_field == "alias" then
                    match_label = match_label .. " (" .. _("alias") .. ")"
                elseif result.match_field == "description" then
                    match_label = match_label .. " (" .. _("desc.") .. ")"
                end
                local captured_group = group
                local captured_result = result
                local row = XrayBrowser.resultRow({
                    name = item_name, item = result.item, category_key = result.category_key,
                    label = match_label, match_field = result.match_field, holds = holds,
                    indent = true,
                }, described)
                row.callback = function()
                    self_ref:_openOtherXrayAtItem(captured_group, captured_result)
                end
                table.insert(items, row)
            end
        end

        local title = T(_("Other X-Rays: \"%1\" (%2 across %3)"),
            query, total_results, #filtered)
        self_ref:navigateForward(title, items, nil, self_ref:_displayFor(items))
    end)
end

--- Title and rows of a search results page.
--- @param query string The search query
--- @param skip_cross_search boolean|nil Skip "Search other X-Rays" button (already searched)
--- @return string title, table items
function XrayBrowser:_searchResultsPage(query, skip_cross_search)
    local results = XrayParser.searchAll(self.xray_data, query)

    local items = {}
    local self_ref = self
    local other_count = self:_countOtherXrays()
    -- A line of description under each name (B906): for an entry found by
    -- its text, the sentence that holds the match, by the search's own rule
    local described = self:_describedRows()
    local holds = described and type(query) == "string" and query ~= ""
        and XrayParser.searchMatcher(query) or nil

    -- "Add as alias…" (ref #63): the no-hits dialog covers zero-hit
    -- lookups, but a handle worth adding usually DOES substring-hit other
    -- entries (a bare given name against the full-name entry) and lands on
    -- this list instead — the shared picker rides as the FIRST row (top
    -- placement per device round; above the identity header, since it acts
    -- on the query, not on any result group).
    local q_trim = query and query:match("^%s*(.-)%s*$") or ""
    if self.metadata and self.metadata.book_file and #q_trim > 2 and #q_trim <= 120 then
        local captured_query = query
        table.insert(items, {
            text = T(_("Add \"%1\" as an alias…"), query),
            bold = true,
            separator = true,
            callback = function()
                local Dialogs = require("koassistant.ui.dialogs")
                Dialogs.showAliasTargetPicker{
                    data = self_ref.xray_data,
                    query = captured_query,
                    document_path = self_ref.metadata.book_file,
                    on_stub_committed = function(stub)
                        -- Alias landed on a carried stub (S1): reload the
                        -- artifact from disk, land on the stub's page
                        self_ref:reloadLiveMain(self_ref.metadata.book_file)
                        local d_rows = self_ref:_dormantRows()
                        for ri, r in ipairs(d_rows) do
                            if r.stub.name == stub.name then
                                self_ref:showDormantDetail(r.idx, r.stub,
                                    { rows = d_rows, index = ri })
                                return
                            end
                        end
                    end,
                    on_committed = function(target_item, target_cat_key, target_name)
                        self_ref:showItemDetail(target_item, target_cat_key, target_name)
                    end,
                }
            end,
        })
    end

    -- Show X-Ray identity header when launched from external lookup
    -- (user needs to know which X-Ray these results are from) — but only
    -- when OTHER X-Rays exist for the book; the book's sole X-Ray needs no
    -- identity line (device round 2026-08-14)
    if skip_cross_search and other_count > 0 then
        local header
        if self.scope then
            header = self.scope.label or ""
            if self.scope.page_summary and self.scope.page_summary ~= "" then
                header = header .. " (" .. self.scope.page_summary .. ")"
            end
        else
            header = _("Main X-Ray")
        end
        table.insert(items, XrayBrowser.headingRow(header, described))
    end

    if #results == 0 then
        -- Dimmed "no results" message
        table.insert(items, {
            text = _("No results in this X-Ray"),
            dim = true,
            callback = function() end,
        })
    else
        -- Build nav entries for prev/next navigation in detail view
        local nav_entries = {}
        for _idx, result in ipairs(results) do
            table.insert(nav_entries, {
                item = result.item,
                category_key = result.category_key,
                name = XrayParser.getItemName(result.item, result.category_key),
            })
        end

        for _idx, result in ipairs(results) do
            local nav_entry = nav_entries[_idx]
            local match_label = result.category_label
            if result.match_field == "alias" then
                match_label = match_label .. " (" .. _("alias") .. ")"
            elseif result.match_field == "description" then
                match_label = match_label .. " (" .. _("desc.") .. ")"
            end

            local captured_idx = _idx
            local row = XrayBrowser.resultRow({
                name = nav_entry.name, item = nav_entry.item, category_key = nav_entry.category_key,
                label = match_label, match_field = result.match_field, holds = holds,
            }, described)
            entryRow(self_ref, row, nav_entry.item, nav_entry.category_key, nav_entry.name,
                { entries = nav_entries, index = captured_idx, label = _("Search results") })
            table.insert(items, row)
        end
    end

    -- Carried tier (S1, ref #90): ledger stubs matching the query join the
    -- results as their own group; a row opens the stub's carried-detail page.
    -- Section-scoped browsers hold no ledger, so the group appears only on
    -- the main artifact's list — by construction, not by gate.
    local stub_hits = XrayParser.searchLedger(self.xray_data, query)
    if #stub_hits > 0 then
        -- The kind's own wording: only a series has "earlier" books
        table.insert(items, XrayBrowser.headingRow(dormantListTitle(self.metadata.book_file), described))
        local dormant_rows = self:_dormantRows()
        -- With a line of description the row's end names the source as the
        -- carried lists do ("Book 2" in a series, the title otherwise)
        local src_label = described and self:_carriedSourceLabeler() or nil
        for _idx, sh in ipairs(stub_hits) do
            local captured = sh
            local alias_tag = captured.match_field == "alias" and ("(" .. _("alias") .. ")") or ""
            local label, mand
            if described then
                label = (src_label(captured.stub)) or ""
                if alias_tag ~= "" then
                    label = label ~= "" and (label .. " " .. alias_tag) or alias_tag
                end
            else
                mand = XrayBrowser.fitSourceTitle(captured.stub.name, captured.source_title,
                    alias_tag ~= "" and (" " .. alias_tag) or nil)
                if alias_tag ~= "" then
                    mand = mand ~= "" and (mand .. " " .. alias_tag) or alias_tag
                end
            end
            local row = XrayBrowser.resultRow({
                name = captured.stub.name, item = captured.stub, category_key = captured.category_key,
                label = label, names_label = mand, match_field = captured.match_field, holds = holds,
            }, described)
            row.callback = function()
                local display_i
                for ri, r in ipairs(dormant_rows) do
                    if r.idx == captured.stub_idx then
                        display_i = ri
                        break
                    end
                end
                self_ref:showDormantDetail(captured.stub_idx, captured.stub,
                    display_i and { rows = dormant_rows, index = display_i } or nil)
            end
            table.insert(items, row)
        end
    end

    -- Other books in the group (S2, ref #90; FOLDED IN 2026-09-04, maintainer:
    -- one list, no second tap): every X-Rayed group book the direction rule
    -- allows (earlier books; later ones only while this book is unprotected;
    -- every member of a project) contributes its hits right here, one
    -- "From <title>" group per book with hits — the same rows the lookup's
    -- grouped list shows, a tap opening the read-only entry. A held-back
    -- later book contributes nothing: it stays behind the confirm row below.
    local sweep_file = self.metadata and self.metadata.book_file
    local sweep_list = sweep_file and not self.scope
        and require("koassistant.artifacts.action_cache").groupXrays(sweep_file) or {}
    if #sweep_list > 0 then
        local Dialogs = require("koassistant.ui.dialogs")
        local groups = Dialogs.collectPredGroups(sweep_list, query, false)
        if #groups == 0 and #results == 0 and #stub_hits == 0 then
            -- S4 wording follows the direction rule
            local wide = false
            for _idx, g in ipairs(sweep_list) do
                if g.direction ~= "earlier" then wide = true end
            end
            local none
            if wide then
                none = _("Nothing in the other books of the group either")
            elseif #sweep_list == 1 then
                none = _("Nothing in the earlier book either")
            else
                none = _("Nothing in the earlier books either")
            end
            table.insert(items, { text = none, dim = true, callback = function() end })
        end
        for _g, g in ipairs(groups) do
            table.insert(items, XrayBrowser.headingRow(
                g.direction == "later" and T(_("From %1 (later in the series)"), g.title)
                    or T(_("From %1"), g.title), described))
            for _r, ghit in ipairs(g.rows) do
                local captured = ghit
                local match_label = captured.category_label or ""
                if captured.match_field == "alias" then
                    match_label = match_label .. " (" .. _("alias") .. ")"
                end
                local row = XrayBrowser.resultRow({
                    name = captured.name, item = captured.item, category_key = captured.category_key,
                    label = match_label, match_field = captured.match_field, holds = holds,
                    indent = true,
                }, described)
                row.callback = function()
                    Dialogs.showPredecessorEntity{
                        ui = self_ref.metadata.plugin and self_ref.metadata.plugin.ui,
                        config = self_ref.metadata.configuration,
                        plugin = self_ref.metadata.plugin,
                        book_metadata = { title = self_ref.metadata.title },
                        document_path = sweep_file,
                        hit = captured,
                    }
                end
                table.insert(items, row)
            end
        end
    end
    -- S5 (ref #90): later books the chain holds back are one confirm away,
    -- ONE book per confirm since S7 (the row names it) — offered regardless
    -- of hits (so the row itself reveals nothing); the reveal page lists the
    -- revealed book only, everything the chain reaches is folded in above
    local next_later = sweep_file and not self.scope
        and require("koassistant.artifacts.action_cache").nextHeldBackLaterXray(sweep_file, 0) or nil
    if next_later then
        table.insert(items, {
            text = T(_("Search %1 too (may contain spoilers)…"),
                next_later.title or (next_later.file and next_later.file:match("([^/]+)$")) or "?"),
            bold = true,
            separator = true,
            callback = function()
                require("koassistant.ui.dialogs").confirmLaterBooksSweep{
                    ui = self_ref.metadata.plugin and self_ref.metadata.plugin.ui,
                    config = self_ref.metadata.configuration,
                    plugin = self_ref.metadata.plugin,
                    book_metadata = { title = self_ref.metadata.title },
                    document_path = sweep_file,
                    query = query,
                }
            end,
        })
    end

    -- "Search other X-Rays" button when others exist
    -- Skip when caller already performed cross-section search (e.g., "Look up in X-Ray")
    if not skip_cross_search and other_count > 0 then
        local captured_query = query
        table.insert(items, {
            -- Q15 (device round 4): name what this searches — this book's
            -- OTHER X-Rays: the section X-Rays from the main view, the main
            -- one (plus other sections) from inside a section
            text = self_ref.scope
                and (other_count == 1 and _("Search the main X-Ray")
                    or T(_("Search the main X-Ray and other sections (%1)"), other_count))
                or T(_("Search this book's section X-Rays (%1)"), other_count),
            bold = true,
            separator = true,
            callback = function()
                self_ref:_showCrossXrayResults(captured_query)
            end,
        })
    end

    return T(_("Results for \"%1\" (%2)"), query, #results + #stub_hits), items
end

--- Show search results (navigates forward)
--- @param query string The search query
--- @param skip_cross_search boolean|nil Skip "Search other X-Rays" button (already searched)
function XrayBrowser:showSearchResults(query, skip_cross_search)
    local self_ref = self
    local title, items = self:_searchResultsPage(query, skip_cross_search)
    self:navigateForward(title, items, nil, self:_displayFor(items))
    -- The list can hold carried entries: an edit made from one of its rows
    -- (remove, add as an entry, merge into an entry) repaints it in place
    if self:_carriedView() then
        self.page = {
            gen = self._ledger_gen,
            rebuild = function()
                return self_ref:_searchResultsPage(query, skip_cross_search)
            end,
        }
    end
end

--- Show full rendered markdown view in ChatGPTViewer (overlays on menu)
function XrayBrowser:showFullView()
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")

    -- Section X-Rays: use scope label instead of book title in markdown header
    local render_title = self.metadata.title or ""
    local render_progress = self.metadata.progress or ""
    if self.scope then
        render_title = self.scope.label or render_title
        if self.scope.page_summary and self.scope.page_summary ~= "" then
            render_title = render_title .. " (" .. self.scope.page_summary .. ")"
        end
        render_progress = ""  -- no progress percentage for section X-Rays
    end
    local made = XrayParser.fullText(self.xray_data, render_title, render_progress)
    local markdown = made.text

    -- Build title bar: section X-Rays use scope, full X-Rays use book title
    local title
    if self.scope then
        title = T(_("X-Ray § %1"), self.scope.label)
        if self.metadata.title then
            title = title .. " - " .. self.metadata.title
        end
    else
        title = "X-Ray"
        if self.metadata.progress then
            title = title .. " (" .. self.metadata.progress .. ")"
        end
        if self.metadata.title then
            title = title .. " - " .. self.metadata.title
        end
    end

    -- Wrap on_delete to also close the browser since the cache is gone. A main
    -- X-Ray with earlier versions asks whether they are kept, as the ☰ menu's
    -- Delete does: the same choice (XrayRows.deleteChoice) in the shape the
    -- window takes, and the reader's pick goes on to on_delete (B967: this
    -- Delete took the versions without a word)
    local on_delete_fullview, delete_choice
    if self.on_delete then
        local self_ref = self
        on_delete_fullview = function(keep_versions)
            self_ref.on_delete(keep_versions)
            if self_ref.menu then
                UIManager:close(self_ref.menu)
            end
        end
        delete_choice = (not self.scope and self.metadata.book_file)
            and require("koassistant.xray.xray_rows").deleteChoice(self.metadata.book_file) or nil
    end

    -- Nothing stands above a saved result's heading (B927): that reasoning or
    -- a web search was used is said by About this result… (the facts' Info
    -- text), no longer by a line above the X-Ray

    -- Overlay on top of the menu — closing the viewer returns to the browser
    UIManager:show(ChatGPTViewer:new{
        title = title,
        text = markdown,
        -- (what earlier books gave to it, for a request that takes its text)
        text_made = made,
        _cache_content = markdown,
        simple_view = true,
        cache_metadata = self.metadata.cache_metadata,
        cache_type_name = "X-Ray",
        on_delete = on_delete_fullview,
        delete_options = (delete_choice and delete_choice.two_way) and {
            { text = delete_choice.keep_text, arg = true },
            { text = delete_choice.drop_text, arg = false },
        } or nil,
        delete_title = delete_choice and delete_choice.title or nil,
        configuration = self.metadata.configuration,
        _info_text = self.metadata.info_popup_text,
        _artifact_file = self.metadata.book_file,
        _artifact_key = "_xray_cache",
        _artifact_book_title = self.metadata.title,
        _artifact_book_author = self.metadata.book_author,
        _book_open = (self.ui and self.ui.document ~= nil),
        _plugin = self.metadata.plugin,
        group_open = (self.metadata.plugin and self.metadata.plugin._inBookGroup
            and self.metadata.plugin:_inBookGroup(self.metadata.book_file))
            and function()
                self.metadata.plugin:openGroupHubFor(self.metadata.book_file)
            end or nil,
        on_launch_chat = self.metadata.plugin and self.metadata.plugin._buildLaunchChatCallback
            and self.metadata.plugin:_buildLaunchChatCallback(self.metadata.book_file, self.metadata.title, self.metadata.book_author, markdown, _("X-Ray"), { stamps = self.metadata, made = made }) or nil,
    })
end

--- The shared "Link and merge…" rows as this browser starts them (B401), from
--- the one builder (koassistant/xray/xray_rows.lua): the ☰ menu's group, or with
--- `between_books` only the AI merges between books, for the carried list's
--- own row. One place hands the builder its handlers, so both use the same
--- flows.
--- @param pre function Closes the dialog the rows sit in
--- @param between_books boolean|nil
--- @return table rows ButtonDialog rows
function XrayBrowser:_mergeGroupRows(pre, between_books)
    local self_ref = self
    local ActionCache = require("koassistant.artifacts.action_cache")
    -- The X-Ray stays open under every question, request and message of these
    -- flows, whatever comes of them; one that changed it draws the page on
    -- screen anew (redrawLive)
    local function flowOpts()
        return {
            file = self_ref.metadata.book_file,
            ui = self_ref.ui,
            plugin = self_ref.metadata.plugin,
            configuration = self_ref.metadata.configuration,
            title = self_ref.metadata.title,
            author = self_ref.metadata.book_author,
        }
    end
    local ctx = {
        plugin = self.metadata.plugin,
        file = self.metadata.book_file,
        carried_count = #self:_dormantRows(),
        section_count = ActionCache.getSectionCount(self.metadata.book_file,
            ActionCache.SECTION_PREFIXES.xray),
        pre = pre,
        align = "left",
        on_carried = function() self_ref:showDormantList() end,
        on_cross_book = function()
            require("koassistant.xray.xray_merge").startCrossBookFlow(flowOpts())
        end,
        on_group_merge = function(kind)
            local XrayMerge = require("koassistant.xray.xray_merge")
            local start = kind == "project" and XrayMerge.startFanInFlow
                or XrayMerge.startSeriesChainFlow
            start(flowOpts())
        end,
        on_sections = function()
            require("koassistant.xray.xray_merge").startFlow(flowOpts())
        end,
        on_dedup = function()
            require("koassistant.xray.xray_dedup").startFlow(flowOpts())
        end,
    }
    if between_books then
        -- A missing handler drops its row: the two merges between books stay
        ctx.on_carried, ctx.on_sections, ctx.on_dedup = nil, nil, nil
        ctx.align = nil
    end
    return require("koassistant.xray.xray_rows").linkMergeRows(ctx)
end

--- Show options menu (hamburger button)
function XrayBrowser:showOptions()
    local self_ref = self
    local buttons = {}
    -- the settings of the page on screen: they stand under the menu's double
    -- line (_openOptionsDialog)
    local page_rows = {}

    local function closeOptions()
        if self_ref.options_dialog then
            UIManager:close(self_ref.options_dialog)
            self_ref.options_dialog = nil
        end
    end

    -- Rows behind ONE row: the same dropdown in the menu's place, with Back
    -- (the rows' own closeOptions() closes it; a tap outside closes it and
    -- leaves the browser, like the menu itself)
    local function addGroup(group_rows, label)
        if #group_rows == 0 then return end
        table.insert(buttons, {{
            text = label, align = "left",
            callback = function()
                closeOptions()
                local rows = {}
                for _idx, r in ipairs(group_rows) do rows[#rows + 1] = r end
                rows[#rows + 1] = {{
                    text = _("Back"), align = "left",
                    callback = function()
                        closeOptions()
                        self_ref:showOptions()
                    end,
                }}
                self_ref.options_dialog = ButtonDialog:new{
                    buttons = rows,
                    shrink_unneeded_width = true,
                    anchor = function()
                        return self_ref.menu.title_bar.left_button.image.dimen, true
                    end,
                }
                UIManager:show(self_ref.options_dialog)
            end,
        }})
    end

    -- An imported story guide's view (B840) has its own few rows, the ones
    -- the X-Ray button's popup has: no update, rebuild, version, merge or
    -- delete row is for a guide (no model built it, none may write over it),
    -- and "About" says whose guide it is where Info would name a model
    if self:_storyGuide() then
        local plugin = self.metadata.plugin
        local file = self.metadata.book_file
        local rows = require("koassistant.xray.story_guide_ui").rows({
            plugin = plugin, file = file, pre = closeOptions, align = "left",
            after_change = function()
                -- the view changed: this page shows the one before
                if self_ref.menu then UIManager:close(self_ref.menu) end
                if plugin and plugin._showLiveXray then plugin:_showLiveXray(file) end
            end,
            after_remove = function()
                if self_ref.menu then UIManager:close(self_ref.menu) end
            end,
        })
        if rows.follow then table.insert(buttons, rows.follow) end
        -- (a pick in its list brings the guide along, and this page with it:
        -- reloadLiveMain)
        if rows.protection then table.insert(buttons, rows.protection) end
        if rows.about then table.insert(buttons, rows.about) end
        if rows.remove then table.insert(buttons, rows.remove) end
        return self:_openOptionsDialog(buttons, closeOptions)
    end

    -- A2: the update / instant-install / switch rows come from the SHARED
    -- builder (koassistant/xray/xray_rows.lua — one set of gates, labels and
    -- confirms with the X-Ray action popup; this hamburger previously lacked
    -- the free instant-install row and offered switch-back under the FULL
    -- posture). Live main views only, like every version surface here.
    local vr
    -- The rows of a build that runs or waits (B758) come from the shared
    -- module too (buildRows): the running build's cancel row and the way back
    -- to its window, the single background update's cancel row, the paused
    -- automatic build's way back and Resume, as the X-Ray popup places them
    local br = {}
    -- The Section X-Rays group (sectionRows), and the popup's lines on where
    -- the reader is and what comes next (stateLines), for Info
    local sec_rows, sec_label = {}, nil
    local state_lines = {}
    local vr_browser_closed = false
    -- This browser closed once, by a list that opens another X-Ray over it
    local function closeBrowser()
        if not vr_browser_closed and self_ref.menu then
            vr_browser_closed = true
            UIManager:close(self_ref.menu)
        end
    end
    if not self.scope and not self.metadata.checkpoint
        and self.metadata.plugin and self.metadata.book_file then
        local VrCache = require("koassistant.artifacts.action_cache")
        local live = VrCache.getXrayCache(self.metadata.book_file)
        br = require("koassistant.xray.xray_rows").buildRows({
            plugin = self.metadata.plugin,
            file = self.metadata.book_file,
            installed = (live and live.result) and true or false,
            align = "left",
            pre = closeOptions,
            -- A build started from here writes the X-Ray this browser
            -- shows: it goes, as it does for the form rows below
            retire = function()
                if self_ref.menu then UIManager:close(self_ref.menu) end
            end,
        })
        if live and live.result then
            local cur
            if self.ui and self.ui.document
                and self.ui.document.file == self.metadata.book_file then
                local ContextExtractor = require("koassistant.request.context_extractor")
                cur = ContextExtractor:new(self.ui):getReadingProgress()
            end
            vr = require("koassistant.xray.xray_rows").versionRows({
                plugin = self.metadata.plugin,
                file = self.metadata.book_file,
                entry = live,
                current_progress = cur,
                on_update = self.on_update,
                align = "left",
                list_opts = { file = self.metadata.book_file,
                    book_title = self.metadata.title,
                    book_author = self.metadata.book_author,
                    -- Round 12: switches launched from an OPEN X-Ray land in
                    -- the switched-to one; popup-launched switches don't
                    -- (the switch helpers gate their reopen on this)
                    reopen_live = true },
                -- DEFERRED close for version browsing (device round 2): the
                -- list retires this browser only when a version is actually
                -- Viewed, Restored or Switched — Delete/Back leave it standing
                checkpoint_list_opts = { file = self.metadata.book_file,
                    book_title = self.metadata.title,
                    book_author = self.metadata.book_author,
                    reopen_live = true,
                    close_browser = closeBrowser },
                pre = closeOptions,
                retire = function()
                    -- The operation replaces the data this browser renders
                    if self_ref.menu then UIManager:close(self_ref.menu) end
                end,
            })
            state_lines = require("koassistant.xray.xray_rows").stateLines({
                plugin = self.metadata.plugin, file = self.metadata.book_file,
                entry = live, current_progress = cur, rows = vr,
            })
        end
        local book = { file = self.metadata.book_file,
            book_title = self.metadata.title, book_author = self.metadata.book_author }
        sec_rows, sec_label = require("koassistant.xray.xray_rows").sectionRows({
            plugin = self.metadata.plugin,
            file = self.metadata.book_file,
            opts = book,
            -- (the list leaves this browser standing until a section opens)
            list_opts = { file = book.file, book_title = book.book_title,
                book_author = book.book_author, close_browser = closeBrowser },
            align = "left",
            pre = closeOptions,
            retire = function()
                if self_ref.menu then UIManager:close(self_ref.menu) end
            end,
            back = function()
                self_ref.metadata.plugin:_showLiveXray(book.file, book)
            end,
        })
    end
    -- What runs now stands first, in the Update row's place (the shared
    -- builder gives no Update row beside a build or an update on its way)
    if br.running then table.insert(buttons, br.running) end
    if br.window then table.insert(buttons, br.window) end
    if br.updating then table.insert(buttons, br.updating) end
    if vr and self.on_update then
        if vr.update then table.insert(buttons, vr.update) end
        if vr.instant then table.insert(buttons, vr.instant) end
    end
    -- The switch to a finished whole-book version is free and local: it needs
    -- no open book, so it is offered for a closed one too, as the X-Ray
    -- button's popup offers it from the file browser (B758)
    if vr and vr.switch_complete then table.insert(buttons, vr.switch_complete) end
    -- A build that waits: the paused automatic build's way back, else Resume
    -- (the open book's alone: the builder gives neither for another book).
    -- A cancel above leaves this browser open; these two close it
    if br.paused then
        table.insert(buttons, br.paused)
    elseif br.resume then
        table.insert(buttons, br.resume)
    end
    -- No form row beside a running build, as in the popup: its start would
    -- only answer "An X-Ray task is already running."
    if self.on_update and not br.building then
        -- The authoring form (extend / rebuild-from-scratch / checkpoints /
        -- background delivery) — mirrors the popup's entry for this state.
        -- Spacing slice: extend-mode books get the SPLIT row ([Extend…]
        -- [Rebuild…], build-shapes decision) — before it, a mid-book
        -- incremental book had no whole-book from-scratch path at all
        -- (whole-book in extend mode is an update)
        if self.on_extend_rebuild then
            local a_mode, a_base
            local am_plugin = self.metadata.plugin
            if am_plugin and am_plugin._xrayAuthoringMode and self.metadata.book_file then
                a_mode, a_base = am_plugin:_xrayAuthoringMode(self.metadata.book_file)
            end
            if a_mode == "extend" and (a_base or 0) < 0.995 then
                table.insert(buttons, {
                    { text = _("Extend…"), align = "left",
                        callback = function()
                            closeOptions()
                            if self_ref.menu then UIManager:close(self_ref.menu) end
                            self_ref.on_extend_rebuild()
                        end },
                    { text = _("Rebuild…"), align = "left",
                        callback = function()
                            closeOptions()
                            if self_ref.menu then UIManager:close(self_ref.menu) end
                            self_ref.on_extend_rebuild(true)
                        end },
                })
            else
                local er_label
                if a_mode == "rebuild" or a_mode == "extend" then
                    er_label = _("Rebuild X-Ray…")
                else
                    er_label = _("Create X-Ray…")
                end
                table.insert(buttons, {{
                    text = er_label, align = "left",
                    callback = function()
                        closeOptions()
                        if self_ref.menu then UIManager:close(self_ref.menu) end
                        self_ref.on_extend_rebuild()
                    end,
                }})
            end
        end
    end

    -- Section X-Rays: the ones the reader is in, their list, new ones (the
    -- group the popup has, after the same rows; one row stands by itself)
    if #sec_rows == 1 then
        table.insert(buttons, sec_rows[1])
    else
        addGroup(sec_rows, sec_label)
    end

    -- The version at the reader's place, for an X-Ray that reaches past it
    if vr and vr.earlier then
        table.insert(buttons, vr.earlier)
    end
    -- Free exit from ahead-mode (round 8 popup parity; A2: the shared builder
    -- also brings the 50(f) posture gate this row previously lacked here)
    if vr and vr.switch_back then
        table.insert(buttons, vr.switch_back)
    end
    -- One-tap built-ahead install (spacing slice; shared builder gates it)
    if vr and vr.install_ahead then
        table.insert(buttons, vr.install_ahead)
    end

    -- Delete option
    if self.on_delete then
        local delete_text = self.scope and _("Delete Section X-Ray") or _("Delete X-Ray")
        -- Round 13: deleting the main X-Ray clears the whole lineage — ring
        -- AND prepared versions (resurrection guard) — so the confirm says so.
        -- Round 28: archived versions are no longer collateral — the reader
        -- picks. A2: the choice content is SHARED with the cache viewer's
        -- delete (koassistant_xray_rows.deleteChoice), read at tap time.
        local function runDelete(keep_versions)
            self_ref.on_delete(keep_versions)
            if self_ref.menu then UIManager:close(self_ref.menu) end
        end
        table.insert(buttons, {{
            text = delete_text, align = "left",
            callback = function()
                closeOptions()
                local choice = (not self_ref.scope and self_ref.metadata
                    and self_ref.metadata.book_file)
                    and require("koassistant.xray.xray_rows").deleteChoice(self_ref.metadata.book_file)
                    or nil
                if choice and choice.two_way then
                    local del_dialog
                    del_dialog = ButtonDialog:new{
                        title = choice.title,
                        buttons = {
                            {{ text = choice.keep_text,
                               callback = function()
                                   UIManager:close(del_dialog)
                                   runDelete(true)
                               end }},
                            {{ text = choice.drop_text,
                               callback = function()
                                   UIManager:close(del_dialog)
                                   runDelete(false)
                               end }},
                            {{ text = _("Cancel"),
                               callback = function() UIManager:close(del_dialog) end }},
                        },
                    }
                    UIManager:show(del_dialog)
                    return
                end
                local delete_confirm
                if self_ref.scope then
                    delete_confirm = T(_("Delete Section X-Ray \"%1\"? This cannot be undone."), self_ref.scope.label or "")
                elseif choice then
                    delete_confirm = choice.title
                else
                    delete_confirm = _("Delete this X-Ray? This cannot be undone.")
                end
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = delete_confirm,
                    ok_text = _("Delete"),
                    ok_callback = function() runDelete(false) end,
                })
            end,
        }})
    end

    -- Archived versions (#73): main X-Ray only — sections have no ring, and an
    -- archived view offering its own history would recurse. Ring + ladder
    -- rungs, from the shared builder (deferred close rides its
    -- checkpoint_list_opts above).
    if vr and vr.all_versions then
        table.insert(buttons, vr.all_versions)
    end

    -- "Link and merge…" (B401): the carried list, the AI merges (another
    -- book, the series or the project, section X-Rays) and the duplicate
    -- review behind ONE row, the same group the X-Ray popup has, from the
    -- shared builder (koassistant/xray/xray_rows.lua linkMergeRows). Main X-Ray
    -- views only (a section view merging its own peers would confuse the
    -- landing surface); archived views stay read-only. These rows sat flat
    -- in this menu, in another order, with the duplicate review four rows
    -- further down.
    if not self.scope and not self.metadata.checkpoint
        and self.metadata.plugin and self.metadata.book_file then
        addGroup(self:_mergeGroupRows(closeOptions),
            require("koassistant.xray.xray_rows").linkMergeLabel())
        -- Book group row (item 46): one popup of the group's members — tap a
        -- volume to switch to ITS live X-Ray (grayed when it has none).
        -- Checked LAZILY here (not threaded through browser metadata): every
        -- show path gets it — incl. the fresh-generation display — and a
        -- group created while the browser is open appears on the next tap.
        if self.metadata.plugin and self.metadata.plugin._inBookGroup
            and self.metadata.plugin:_inBookGroup(self.metadata.book_file) then
            local plugin_ref = self.metadata.plugin
            local group_file = self.metadata.book_file
            table.insert(buttons, {{
                text = "→ " .. _("Group"),
                align = "left",
                callback = function()
                    closeOptions()
                    plugin_ref:_showGroupMembersPopup(group_file, "xray", {
                        -- Round 25: carry where the reader is, so the other
                        -- volume opens at the same entity/category when it has
                        -- one (see _applyPendingLocation's fallback ladder)
                        location = self_ref.location,
                        -- Q16: the other X-Ray's up-arrow at root returns here
                        return_to = { book_file = group_file, title = self_ref.metadata.title,
                            location = self_ref.location },
                        before_open = function()
                            if self_ref.menu then UIManager:close(self_ref.menu) end
                        end,
                    })
                end,
            }})
        end
    end

    -- Round 24 (maintainer: version viewers dead-ended at Info): an archived-
    -- version view gets its version's own actions — restore/delete via the
    -- same options dialogs the All-versions list uses, plus the list itself.
    if not self.scope and self.metadata.checkpoint
        and self.metadata.plugin and self.metadata.book_file
        and self.metadata.checkpoint_data then
        local v_opts = {
            file = self.metadata.book_file,
            book_title = self.metadata.title,
            book_author = self.metadata.book_author,
            -- Round 27 device follow-up: installing from an OPEN version view
            -- ("View" then the hamburger's Install) left the reader on nothing
            -- — this view is retired by the install, so land on the live X-Ray
            -- exactly as the direct install from the list does
            reopen_live = true,
            -- (View on that card: this version is being read already)
            viewed = self.metadata.checkpoint_data,
        }
        -- Rung cards install (slice 2, 35 E3(ii)) or delete; intro rungs have
        -- no install (premise-only) so their row keeps the narrower promise
        local viewed_is_rung = self.metadata.plugin:_xrayVersionIsRung(
            self.metadata.checkpoint_data, self.metadata.book_file)
        table.insert(buttons, {{
            text = viewed_is_rung and (self.metadata.checkpoint_data.intro
                    and _("Delete this checkpoint…")
                    or _("Install or delete this checkpoint…"))
                or _("Install or delete this version…"), align = "left",
            callback = function()
                closeOptions()
                -- Restore/delete replace or remove what this view renders —
                -- retire the browser first
                if self_ref.menu then UIManager:close(self_ref.menu) end
                self_ref.metadata.plugin:_showXrayVersionOptions(
                    self_ref.metadata.checkpoint_data, self_ref.metadata.book_file, v_opts)
            end,
        }})
        table.insert(buttons, {{
            text = _("Other versions…"), align = "left",
            callback = function()
                closeOptions()
                local browser_closed = false
                self_ref.metadata.plugin:_showXrayCheckpointList({
                    file = self_ref.metadata.book_file,
                    book_title = self_ref.metadata.title,
                    book_author = self_ref.metadata.book_author,
                    reopen_live = true,
                    close_browser = function()
                        if not browser_closed and self_ref.menu then
                            browser_closed = true
                            UIManager:close(self_ref.menu)
                        end
                    end,
                })
            end,
        }})
    end

    if not self.scope and not self.metadata.checkpoint
        and self.metadata.plugin and self.metadata.book_file then
        -- #116 (B393): where this book's carried entries are listed. Shown
        -- only when there are any; the picker's book tab also offers the
        -- group's value when the group sets one.
        if #self:_dormantRows() > 0 then
            local BookSettings = require("koassistant.books.book_settings")
            table.insert(page_rows, {{
                text = T(_("Carried entries: %1…"), BookSettings.xrayCarriedLabel(
                    self:_carriedInCategories() and "categories" or "list")),
                align = "left",
                callback = function()
                    closeOptions()
                    BookSettings.showXrayCarriedPicker({
                        plugin = self_ref.metadata.plugin, ui = self_ref.ui,
                        document_path = self_ref.metadata.book_file,
                        target_override = "book",
                        on_close = function() self_ref:_repaintCarried() end,
                    })
                end,
            }})
        end
    end

    -- Info
    local info_parts = {}
    if self.scope then
        table.insert(info_parts, _("Section:") .. " " .. (self.scope.label or ""))
        table.insert(info_parts, _("Pages:") .. " " .. (self.scope.page_summary or ""))
    end
    if self.metadata.model then
        table.insert(info_parts, _("Model:") .. " " .. self.metadata.model)
    end
    if not self.scope and self.metadata.progress then
        local progress_label = self.metadata.progress
        if self.metadata.previous_progress then
            progress_label = progress_label .. " (" .. _("updated from") .. " " .. self.metadata.previous_progress .. ")"
        end
        table.insert(info_parts, _("Progress:") .. " " .. progress_label)
    end
    if self.metadata.formatted_date then
        table.insert(info_parts, _("Date:") .. " " .. self.metadata.formatted_date)
    elseif self.metadata.timestamp then
        table.insert(info_parts, _("Date:") .. " " .. os.date("%Y-%m-%d %H:%M", self.metadata.timestamp))
    end
    local type_label = XrayParser.isAcademic(self.xray_data) and _("Academic")
        or XrayParser.isFiction(self.xray_data) and _("Fiction")
        or _("Non-Fiction")
    table.insert(info_parts, _("Type:") .. " " .. type_label)
    -- What it was built with (B568), from the saved entry itself, read at the
    -- tap like the checkpoints line below: the shown version's own entry, a
    -- section's, or the live X-Ray's
    do
        local built_entry = self.metadata.checkpoint and self.metadata.checkpoint_data or nil
        if not self.metadata.checkpoint and self.metadata.book_file then
            built_entry = require("koassistant.artifacts.action_cache").get(self.metadata.book_file,
                (self.scope and self.scope.cache_key) or "_xray_cache")
        end
        for _idx, line in ipairs(XrayBrowser.buildLines(built_entry, XrayParser.isAcademic(self.xray_data))) do
            table.insert(info_parts, line)
        end
    end
    if self.metadata.source_label then
        table.insert(info_parts, _("Source:") .. " " .. self.metadata.source_label)
    end
    if self.metadata.used_reasoning then
        table.insert(info_parts, _("Reasoning:") .. " " .. _("Yes"))
    end
    if self.metadata.web_search_used then
        table.insert(info_parts, _("Web search:") .. " " .. _("Yes"))
    end
    -- Merge provenance (T12): the field records the LAST merge's input count
    if tonumber(self.metadata.merged_from_sections) then
        table.insert(info_parts, _("Merged from:") .. " "
            .. T(_("%1 section X-Rays"), self.metadata.merged_from_sections))
    end
    -- Cross-book provenance (item 43 → round 31 ledger): one line per source,
    -- and every source that recorded a version is checked against its book's
    -- CURRENT X-Ray — one cache read per file-keyed source, only at Info-tap
    -- time — so "folded" and "folded but changed since" read differently here
    -- too, not just in the fold confirms. Title-only records (legacy or
    -- transitively carried) make no claim.
    local prov_ledger = require("koassistant.xray.xray_merge").ledgerOf(self.metadata)
    if #prov_ledger > 0 then
        local ProvActionCache = require("koassistant.artifacts.action_cache")
        table.insert(info_parts, _("Includes background from:"))
        for _idx, rec in ipairs(prov_ledger) do
            local line = "  • " .. rec.title
            if rec.file and rec.source_ts then
                local src = ProvActionCache.getXrayCache(rec.file)
                local src_ts = src and tonumber(src.timestamp)
                if src_ts then
                    line = line .. " (" .. (src_ts > tonumber(rec.source_ts)
                        and _("changed since the AI merge") or _("up to date")) .. ")"
                end
            end
            table.insert(info_parts, line)
        end
    end
    -- Ladder provenance (device round 2): derived from disk truth at tap time —
    -- no cache fields involved, so it stays honest across ladder deletion and
    -- later API updates. Live main only (not section/checkpoint views).
    if not self.scope and not self.metadata.checkpoint and self.metadata.book_file then
        local InfoActionCache = require("koassistant.artifacts.action_cache")
        local info_ladder = InfoActionCache.getXrayLadder(self.metadata.book_file)
        if #info_ladder > 0 then
            local highest = InfoActionCache.highestXrayLadderProgress(info_ladder) or 0
            table.insert(info_parts, T(_("Checkpoints: %1 (up to %2%)"),
                #info_ladder, math.floor(highest * 100 + 0.5)))
            for _idx, rung in ipairs(info_ladder) do
                if rung.timestamp == self.metadata.timestamp
                    and math.abs((tonumber(rung.progress_decimal) or -1)
                        - (tonumber(self.metadata.progress_decimal) or -2)) < 1e-6 then
                    table.insert(info_parts, rung.chapter_label
                        and T(_("Installed from checkpoint (end of %1)"), rung.chapter_label)
                        or _("Installed from checkpoint"))
                    break
                end
            end
        end
    end

    -- Where the reader is, what comes next, and a background update that failed
    if #state_lines > 0 then table.insert(info_parts, "") end
    for _idx, line in ipairs(state_lines) do table.insert(info_parts, line) end

    if #info_parts > 0 then
        table.insert(buttons, {{
            text = _("Info"), align = "left",
            callback = function()
                closeOptions()
                UIManager:show(InfoMessage:new{
                    text = table.concat(info_parts, "\n"),
                })
            end,
        }})
    end

    return self:_openOptionsDialog(buttons, closeOptions, page_rows)
end

--- Whether the page on screen is a category's own list (Cast, World, ...):
--- the one page a change of the lists' look is drawn on at once.
function XrayBrowser:_onCategoryPage()
    local loc = self.location
    return #self.nav_stack == 1 and type(loc) == "table"
        and loc.category_key ~= nil and loc.item_name == nil
end

--- How the lists show their entries, as the settings hold it now.
function XrayBrowser:_listsSetting()
    local plugin = self.metadata and self.metadata.plugin
    local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    return features.xray_entry_lists or "roomy"
end

--- After a setting was changed from this browser's menu (the page's own row,
--- the X-Ray's settings panel). A changed look of the lists shows at once on
--- a category's page: it is opened again from the first page, since every
--- stacked page holds rows built for the look before. Any other page shows
--- the look from the next list opened, as a pick in Settings does.
--- @param look_before string _listsSetting() when the menu was opened
function XrayBrowser:_afterSettings(look_before)
    if not self.menu or self:_listsSetting() == look_before then return end
    local plugin = self.metadata.plugin
    if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    if not self:_onCategoryPage() then return end
    local key = self.location.category_key
    self:_unwindToRoot()
    for _idx, cat in ipairs(XrayParser.getCategories(self.xray_data) or {}) do
        if cat.key == key then
            self:showCategoryItems(cat)
            break
        end
    end
end

--- The menu's rows that every page has under its double line, after the
--- caller's own: on a category's page how the lists show their entries (the
--- Settings row itself, QuickPanel.row), then the way to the X-Ray's
--- settings, the same panel from every door (AskGPT:showFeaturePanel).
function XrayBrowser:_settingsRows(closeOptions)
    local self_ref = self
    local plugin = self.metadata.plugin
    local rows = {}
    if not (plugin and plugin.settings) then return rows end
    local look_before = self:_listsSetting()
    if self:_onCategoryPage() then
        local dial = require("koassistant.ui.quick_panel").row(plugin, "xray_entry_lists")
        if dial then
            rows[#rows + 1] = {{
                text = dial.text, align = "left",
                callback = function()
                    closeOptions()
                    dial.pick(function() self_ref:_afterSettings(look_before) end)
                end,
            }}
        end
    end
    if plugin.showFeaturePanel then
        rows[#rows + 1] = {{
            text = _("X-Ray Settings…"), align = "left",
            callback = function()
                closeOptions()
                plugin:showFeaturePanel("xray_settings_menu", {
                    file = self_ref.metadata.book_file,
                    on_close = function() self_ref:_afterSettings(look_before) end,
                })
            end,
        }}
    end
    return rows
end

--- The menu's last rows and its dialog, under the title bar's icon: Open Book
--- for a view of a book that is not open, then under the double line the
--- settings of the page on screen (`page_rows`, the caller's; _settingsRows)
--- and Quick Settings. One copy for an X-Ray's rows and a story guide's.
function XrayBrowser:_openOptionsDialog(buttons, closeOptions, page_rows)
    local self_ref = self
    -- Open Book (when viewing from file browser without the book open)
    if (not self.ui or not self.ui.document) and self.metadata.book_file then
        table.insert(buttons, {{
            text = _("Open Book"), align = "left",
            callback = function()
                closeOptions()
                self_ref:_openBookFile()
            end,
        }})
    end

    if self.options_dialog then
        UIManager:close(self.options_dialog)
    end
    -- every full page's menu ends with the way to the settings (IconMenu);
    -- the page's own settings stand over it, under the same double line (in
    -- a menu with no such row, at its end)
    local own = {}
    for _idx, row in ipairs(page_rows or {}) do own[#own + 1] = row end
    for _idx, row in ipairs(self:_settingsRows(closeOptions)) do own[#own + 1] = row end
    local before = #buttons
    require("koassistant.ui.icon_menu").withSettings(buttons, self.metadata.plugin, closeOptions)
    local at = #buttons > before and #buttons or #buttons + 1
    for idx, row in ipairs(own) do table.insert(buttons, at + idx - 1, row) end
    self.options_dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
        anchor = function()
            return self_ref.menu.title_bar.left_button.image.dimen, true
        end,
    }
    UIManager:show(self.options_dialog)
    -- The shared version rows hide while a build or update runs: the menu
    -- redraws when that changes (main.lua _trackLiveWindow)
    local plugin = self.metadata.plugin
    if plugin and plugin._trackLiveWindow then
        plugin:_trackLiveWindow(self.options_dialog, function()
            if self_ref.menu and UIManager:isWidgetShown(self_ref.menu) then
                self_ref:showOptions()
            end
        end)
    end
end

-- Get available non-xray artifacts for this book
function XrayBrowser:_getAvailableArtifacts()
    local book_file = self.metadata.book_file
    if not book_file then return {} end
    local ActionCache = require("koassistant.artifacts.action_cache")
    -- Exclude current cache key: main _xray_cache or section key
    local exclude_key = "_xray_cache"
    if self.scope and self.scope.cache_key then
        exclude_key = self.scope.cache_key
    end
    local doc = self.ui and self.ui.document
    return ActionCache.getAvailableArtifactsWithPinned(book_file, exclude_key, doc)
end

-- Open one of this book's other artifacts through the shared opener (B490):
-- the "Other Artifacts" popup closes when an artifact opens (a group's popup
-- stacks on it until a pick), and this browser closes before another X-Ray
-- browser and before the versions list (both reuse the module-level browser
-- state); everything else opens on top of it
function XrayBrowser:_openArtifact(art)
    local plugin = self.metadata.plugin
    if not plugin then return end
    local self_ref = self
    require("koassistant.artifacts.artifact_browser").openRow(art, {
        plugin = plugin, file = self.metadata.book_file,
        title = self.metadata.title, author = self.metadata.book_author,
        before_open = function(dest)
            if self_ref._artifacts_dialog then
                UIManager:close(self_ref._artifacts_dialog)
                self_ref._artifacts_dialog = nil
            end
            if (dest == "xray" or dest == "versions") and self_ref.menu then
                UIManager:close(self_ref.menu)
            end
        end,
    })
end

-- Show popup listing other cached artifacts (for 2+ artifacts)
function XrayBrowser:_showOtherArtifacts(available)
    if not available or #available == 0 then return end

    local self_ref = self
    local buttons = {}
    for _idx, art in ipairs(available) do
        local captured = art
        local label = require("koassistant.artifacts.artifact_browser").rowLabel(captured)
        table.insert(buttons, {{
            text = label,
            callback = function()
                self_ref:_openArtifact(captured)
            end,
        }})
    end

    self._artifacts_dialog = ButtonDialog:new{
        title = _("Other Artifacts"),
        buttons = buttons,
    }
    UIManager:show(self._artifacts_dialog)
end

--- Open the book file in Reader mode (closing the browser)
--- Saves pending reopen state so onReaderReady can auto-reopen the X-Ray browser
--- @param navigate_to table|nil Optional {category_key, item_name} to restore position
function XrayBrowser:_openBookFile(navigate_to)
    local book_file = self.metadata and self.metadata.book_file
    if not book_file then return end
    -- Save pending reopen state on the module table (survives plugin re-instantiation)
    XrayBrowser._pending_reopen = {
        book_file = book_file,
        navigate_to = navigate_to,
    }
    if self.menu then
        UIManager:close(self.menu)
    end
    local ReaderUI = require("apps/reader/readerui")
    ReaderUI:showReader(book_file)
end

--- Show popup explaining a feature requires the book to be open in Reader mode
--- @param navigate_to table|nil Optional {category_key, item_name} to restore position on reopen
function XrayBrowser:_showReaderRequired(navigate_to)
    local self_ref = self
    if self.metadata and self.metadata.book_file then
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = _("This feature requires the book to be open in Reader mode.\n\nOpen the book now?"),
            ok_text = _("Open Book"),
            ok_callback = function()
                self_ref:_openBookFile(navigate_to)
            end,
        })
    else
        UIManager:show(InfoMessage:new{
            text = _("This feature requires the book to be open in Reader mode."),
        })
    end
end

-- Test seam: the headless scenarios run the pattern KOReader's search gets
XrayBrowser._buildSearchPattern = buildSearchPattern

return XrayBrowser
