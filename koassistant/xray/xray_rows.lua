--[[--
Shared X-Ray version rows (release_prep A2, 2026-08-11).

The update / instant-install / switch-complete / switch-back / all-versions
rows and the delete-with-versions choice each existed TWICE — main.lua's
X-Ray action popup and the X-Ray browser hamburger — and had drifted: the
hamburger lacked the free instant-install row (its update confirm
cross-referenced "in the X-Ray popup" for a row it didn't have), offered
switch-back under the FULL posture (50(f) hides it there — promotion
re-installs the newest rung on the next turn), never demoted the paid update
beside a free competitor (round 24: free never sits beside paid), and its
delete choice named the prepared-checkpoint cost while the cache viewer's
didn't. ONE builder now owns gates, labels and confirms; the surfaces only
place the rows.

The builder reads disk truth (ladder, ring counts, posture) itself and
re-reads the ladder at confirm time (disk may have moved between drawing a
row and tapping it). Callers pass the live entry their surface renders plus
surface glue: `pre` closes the surface chrome, `retire` retires the host
view before an operation replaces its data (nil when the host closed
already, as in the action popup).

Since then every other row the two surfaces share came here the same way: a
build that runs or waits (buildRows), the Section X-Rays group (sectionRows),
Link and merge… (linkMergeRows), and where the reader is and what comes next
(stateLines). What the popup has the browser's menu has too: a tap on X-Ray
can open the X-Ray itself, and then the menu is the only one of the two a
reader meets.

And the words for a text that gives no X-Ray (noTextWords, refusedWords) and for
an answer that is none (notAnXray), the same wherever it is found out: before a
request, in the AI's answer, at a build's step.
]]

local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local XrayRows = {}

--- How far a version of an X-Ray reaches (0..1): a checkpoint, an archived
--- version or the installed one.
function XrayRows.coverageOf(version)
    if version.full_document then return 1 end
    return tonumber(version.progress_decimal) or 0
end

--- Whether a version reaches past a place in the book. Half a percent is no
--- difference, as for "View earlier version" and an install.
function XrayRows.reachesPast(version, place)
    return XrayRows.coverageOf(version)
        > place + require("koassistant.xray.xray_auto").LADDER_TOLERANCE
end

--- How far the reader has read in a book, and whether spoiler protection holds
--- for it. The page of the open book; of a closed one what KOReader keeps.
--- @param file string
--- @param ui table|nil the reader (whichever book it shows) or the file browser
--- @param features table|nil the settings
--- @return number place 0..1
--- @return boolean protected
function XrayRows.readerReach(file, ui, features)
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local ds = SafeDocSettings.resolve(file, ui)
    local protected = require("koassistant.books.book_settings").resolveSpoilerFree(ds, features)
    local doc = ui and ui.document
    if doc and doc.info and (doc.info.number_of_pages or 0) > 0
            and SafeDocSettings.samePath(doc.file, file) then
        local ContextExtractor = require("koassistant.request.context_extractor")
        -- A flow position, like a version's coverage (B335)
        return ContextExtractor.flowFraction(doc, ContextExtractor.currentPage(ui) or 1), protected
    end
    return ds and tonumber(ds:readSetting("percent_finished")) or 0, protected
end

--- How far a version may reach and be shown without a question: the reader's
--- place or the X-Ray they have, whichever reaches further; nil when nothing
--- is held back. THE one rule (B592): a version's View, an entry's history, an
--- AI Wiki made in a version's view.
--- @param live table|false|nil the X-Ray the reader has (false: none; nil: read here)
--- @return number|nil gate 0..1
--- @return number place the reader's own place
function XrayRows.versionGate(file, ui, features, live)
    local place, protected = XrayRows.readerReach(file, ui, features)
    if not protected then return nil, place end
    if live == nil then
        live = require("koassistant.artifacts.action_cache").getXrayCache(file)
    end
    local gate = math.max(place, live and XrayRows.coverageOf(live) or 0)
    if gate >= 0.995 then return nil, place end
    return gate, place
end

--- Why a text gives no X-Ray, and what does.
--- @param kind string "no_text" (its pages hold none) or "nothing_built" (the
---   AI found nothing in it to make an X-Ray from)
--- @param ui table|nil KOReader's reader, with the book open
--- @return string
function XrayRows.noTextWords(kind, ui)
    if not require("koassistant.books.book_settings").isPageBased(ui) then
        return kind == "no_text" and _("There is no text in this section of the book.")
            or _("The AI found nothing in this text to build an X-Ray from. There may be too little of it (a title page, a table of contents).")
    end
    local tool = require("koassistant.ui.page_picker").NAME
    if kind == "no_text" then
        return T(_("No readable text was found in these pages. They may be scans, or the file's text is damaged even though its pages look fine.\n\nWhat works: an EPUB of the book, or a file with good text. For one page, %1 sends its image instead."), tool)
    end
    return T(_("The AI found nothing in this text to build an X-Ray from. There may be too little of it (a title page, a table of contents), or it is damaged even though the pages look fine.\n\nIf it is damaged, an EPUB of the book or a file with good text works. For one page, %1 sends its image instead."), tool)
end

--- Why an answer cannot be the X-Ray, for "X-Ray not saved: …".
--- @param parsed table|nil what XrayParser.parse made of it
--- @return string|nil nil: it is one
function XrayRows.notAnXray(parsed)
    if not parsed then return _("the response was not valid X-Ray data") end
    if not require("koassistant.xray.xray_parser").hasEntityContent(parsed) then
        return _("the response was missing X-Ray content (no characters or other entries)")
    end
end

--- What stands in place of the AI's answer where it made no X-Ray from what it
--- was sent. Its own words follow where they are not the sentence the prompt
--- gives it for that.
--- @param said string|nil the answer's `error`
--- @param ui table|nil KOReader's reader, with the book open
--- @param updating boolean|nil an X-Ray was to be updated (it stays as it was)
--- @return string
function XrayRows.refusedWords(said, ui, updating)
    local words = (updating and _("The X-Ray was not updated.") or _("No X-Ray was built."))
        .. "\n\n" .. XrayRows.noTextWords("nothing_built", ui)
    said = type(said) == "string" and said:match("^%s*(.-)%s*$") or ""
    if said ~= "" and not said:find(require("koassistant.prompts.actions").XRAY_REFUSAL, 1, true) then
        words = words .. "\n\n" .. T(_("In the AI's own words: %1"), said)
    end
    return words
end

--- What the question before an older version is installed adds where nothing
--- is protected (the "installed" hold of BookSettings.KEY_XRAY_PROMOTION): a
--- checkpoint's card and an archived version's say it alike.
--- @return string
function XrayRows.olderInstallNote()
    return _("From then on the X-Ray follows your position in this book, until you build a new version or switch to the newest one.")
end

--- Version-row bundle for a live main X-Ray surface.
--- ctx:
---   plugin (required)  AskGPT instance — owns every operation fired here
---   file (required)    the book
---   entry (required)   the live main X-Ray entry the surface renders
---   current_progress   {decimal, formatted}; dropped unless `file` is the
---                      plugin's open book (a mismatched position must never
---                      gate another book's rows)
---   on_update          paid-update trigger; the paid row renders only when set
---   action             the xray action for the requirements pre-flight
---                      (fetched from the registry when absent)
---   action_name        paid-row label subject (default "X-Ray")
---   list_opts          opts for the switch/list plugin calls
---                      ({file, book_title, book_author})
---   checkpoint_list_opts  override for the All-versions row (surfaces with a
---                      deferred close_browser hook)
---   pre                fn: close the surface chrome (dialog / options popup)
---   retire             fn|nil: retire the host view before data-replacing ops
---   align              "left" on list-style surfaces
--- @return table { update, instant, earlier, switch_complete, switch_back,
---   install_ahead, all_versions } — each a ButtonDialog row; and the facts
---   stateLines words: promotable, next_ahead, follows (the X-Ray follows the
---   reader's place: spoiler protection, or the book's own pick), held (it does
---   so with nothing protected: "position" = the pick, "installed" = an older
---   version installed by hand)
function XrayRows.versionRows(ctx)
    local out = {}
    local plugin, file, entry = ctx.plugin, ctx.file, ctx.entry
    if not (plugin and file and entry) then return out end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local XrayAuto = require("koassistant.xray.xray_auto")
    local pre = ctx.pre or function() end
    local retire = ctx.retire
    local list_opts = ctx.list_opts
    local cached_dec = tonumber(entry.progress_decimal) or 0

    local open_here = plugin.ui and plugin.ui.document
        and plugin.ui.document.file == file
    local cur = open_here and ctx.current_progress or nil

    local ladder_rungs = ActionCache.getXrayLadder(file)
    local ladder_building = XrayAuto.ladderBuild() ~= nil
    local in_flight_here = XrayAuto.isInFlight() and XrayAuto.inFlightFile() == file

    -- Posture + hold (50(f) / promotion-hold round 5): only ever consulted for
    -- the open book — _xrayPosture reads the open book's settings
    local posture = plugin._xrayPosture and plugin:_xrayPosture() or "track"
    local hold, by_install = false, false
    if posture == "full" and open_here and plugin.ui.doc_settings then
        hold, by_install = require("koassistant.books.book_settings").xrayPromotionHold(plugin.ui.doc_settings)
    end

    -- Ladder awareness (popup round 12, now shared): promotable = a prepared
    -- version installable now; next_ahead = the nearest prepared version past
    -- the reader AND past live coverage (a rung the live X-Ray already covers
    -- is not "waiting to install")
    local promotable
    if not ladder_building and cur and not entry.full_document
        and entry.source_mode ~= "ai_knowledge" then
        promotable = XrayAuto.pickPromotableRung(ladder_rungs, cached_dec, cur.decimal,
            (posture == "full" and not hold) and { ahead_ok = true } or nil)
    end
    local next_ahead
    if cur then
        for _idx, r in ipairs(ladder_rungs) do
            local p = tonumber(r.progress_decimal)
            if p and not r.full_document and p > cur.decimal + 0.005
                and p > cached_dec + 0.005 then
                if not next_ahead or p < next_ahead then next_ahead = p end
            end
        end
    end
    out.promotable, out.next_ahead = promotable, next_ahead
    out.follows = posture ~= "full" or hold
    out.held = hold and (by_install and "installed" or "position") or nil

    local function row(text, callback)
        return {{ text = text, align = ctx.align, callback = callback }}
    end

    -- Paid to-position update (round 14: always confirms; round 24: DROPPED
    -- entirely when a free competitor is ready or lands within a spacing —
    -- the creation chooser's extend mode keeps the paid path reachable)
    local update_case = ctx.on_update and cur and not entry.full_document
        and cur.decimal > cached_dec + 0.01
    local spacing = XrayAuto.LADDER_SPACING
    if open_here then
        -- Spacing slice: the demote window honors the per-book override too
        spacing = plugin._xrayLadderSpacing and plugin:_xrayLadderSpacing()
            or XrayAuto.ladderSpacingFor(plugin.ui.document:getPageCount())
    end
    local demote_paid = update_case and (promotable ~= nil
        or (next_ahead ~= nil and next_ahead - cur.decimal <= spacing + 0.005))
    if update_case and not demote_paid and not ladder_building and not in_flight_here then
        out.update = row(T(_("Update %1 (to %2)"), ctx.action_name or _("X-Ray"), cur.formatted),
            function()
                pre()
                local act = ctx.action
                if not act and plugin.action_service then
                    act = plugin.action_service:getAction("book", "xray")
                end
                -- A run option's model (B345) is the provider the update reaches
                local rv = ctx.list_opts and ctx.list_opts.run_variant
                if act and plugin._checkRequirements
                        and plugin:_checkRequirements(act, nil, rv and rv.provider or nil) then
                    return
                end
                -- Mid-ladder honesty lines, recomputed from disk at tap time
                local confirm_text = T(_("Update the X-Ray to exactly %1 with one API call?"),
                    cur.formatted)
                local rungs_now = ActionCache.getXrayLadder(file)
                if (ActionCache.highestXrayLadderProgress(rungs_now) or 0) > cached_dec + 0.005 then
                    confirm_text = confirm_text .. "\n"
                        .. _("Checkpoints are not touched: the X-Ray still switches to them for free as you read past them.")
                    local c_next, c_avail
                    for _idx, r in ipairs(rungs_now) do
                        local p = tonumber(r.progress_decimal)
                        if p and not r.full_document then
                            if p > cur.decimal + 0.005 then
                                if not c_next or p < c_next then c_next = p end
                            elseif p > cached_dec + 0.005 then
                                if not c_avail or p > c_avail then c_avail = p end
                            end
                        end
                    end
                    if c_avail then
                        confirm_text = confirm_text .. "\n" .. T(_("The checkpoint at %1% is built already, and free to switch to (\"Switch to version at %1%, instant\")."),
                            math.floor(c_avail * 100 + 0.5))
                    elseif c_next then
                        confirm_text = confirm_text .. "\n" .. T(_("The next free checkpoint arrives at %1%."),
                            math.floor(c_next * 100 + 0.5))
                    end
                end
                -- (an update behind the page reads the open book)
                local bg_ok = plugin.ui and plugin.ui.document
                    and plugin.ui.document.file == file
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = confirm_text,
                    ok_text = _("Update"),
                    ok_callback = function()
                        if retire then retire() end
                        ctx.on_update()
                    end,
                    other_buttons = bg_ok and {{{
                        text = _("Update in background (keep reading)"),
                        callback = function()
                            if retire then retire() end
                            -- a run option from the popup (B345) rides along,
                            -- and its chat window's Send book info switch
                            local window = ctx.list_opts and ctx.list_opts.from_window
                            plugin:_fireXrayAutoUpdate({ manual = true,
                                run_variant = ctx.list_opts and ctx.list_opts.run_variant,
                                book_info = window and window.state._session_book_info })
                        end,
                    }}} or nil,
                })
            end)
    end

    -- Free local install from a prepared version (§6 slice 1)
    if promotable then
        out.instant = row(T(_("Switch to version at %1%, instant"),
            math.floor((tonumber(promotable.progress_decimal) or 0) * 100 + 0.5)),
            function()
                pre()
                if plugin:_fireXrayLadderPromotion({ manual = true }) then
                    if retire then retire() end
                    -- Dedup ask fires inside the promotion itself now (filing
                    -- 08-17 §14: every install into live runs the pair-check)
                else
                    -- Disk moved between drawing the row and tapping it
                    UIManager:show(require("ui/widget/infomessage"):new{
                        text = _("Nothing to switch to: the X-Ray has changed in the meantime."),
                        timeout = 3,
                    })
                end
            end)
    end

    -- The version at the reader's place, to look at, where the X-Ray they have
    -- reaches past it (a re-read; xray_ecosystem_plan.md W5): it installs
    -- nothing. The row says how far that version reaches and no more: where
    -- it stands among the others is the versions list's.
    if cur and XrayRows.coverageOf(entry) > cur.decimal + 0.01 then
        local versions = {}
        for _idx, cp in ipairs(ActionCache.getXrayCheckpoints(file)) do versions[#versions + 1] = cp end
        for _idx, rung in ipairs(ladder_rungs) do versions[#versions + 1] = rung end
        local near = versions[ActionCache.nearestCheckpointIndex(versions, cur.decimal) or 0]
        if near then
            local reach = near.intro and _("Introduction")
                or (tonumber(near.progress_decimal)
                    and (math.floor(tonumber(near.progress_decimal) * 100 + 0.5) .. "%"))
                or "…"
            out.earlier = row(T(_("View earlier version (%1)"), reach), function()
                pre()
                if retire then retire() end
                plugin:showCacheViewer({
                    name = _("X-Ray Version"),
                    key = "_xray_cache",
                    data = near,
                    file = file,
                    book_title = list_opts and list_opts.book_title,
                    book_author = list_opts and list_opts.book_author,
                    checkpoint = true,
                })
            end)
        end
    end

    -- Free switch to a finished 1.0 rung — never over a complete cache or a
    -- foreign lineage
    local ladder_highest = ActionCache.highestXrayLadderProgress(ladder_rungs)
    local cache_complete = entry.full_document or cached_dec >= 0.995
    if not cache_complete and (ladder_highest or 0) >= 0.995
        and entry.source_mode ~= "ai_knowledge" then
        out.switch_complete = row(_("Switch to complete version (100%), instant"),
            function()
                pre()
                if retire then retire() end
                plugin:_switchToCompleteXrayRung(list_opts)
            end)
    end

    -- Free exit from ahead-mode. 50(f): hidden under the FULL posture (unless
    -- the promotion hold pins the book) — promotion would re-install the
    -- newest rung on the next turn. COMPLETE installs offer it too since the
    -- 2026-08-13 device round (the old "Item 40: gone once complete" rule
    -- left no one-tap way back to position-following with a complete version
    -- pinned under spoiler protection; the switch sets the promotion hold,
    -- so it sticks — deliberate installs still never auto-revert).
    local cached_eff = entry.full_document and 1.0 or cached_dec
    if cur and (posture ~= "full" or hold)
        and entry.source_mode ~= "ai_knowledge"
        and cached_eff > cur.decimal + 0.01 then
        local back_rung = XrayAuto.pickPromotableRung(ladder_rungs, 0, cur.decimal)
        if back_rung then
            out.switch_back = row(T(_("Switch back to your position (%1%), instant"),
                math.floor((tonumber(back_rung.progress_decimal) or 0) * 100 + 0.5)),
                function()
                    pre()
                    if retire then retire() end
                    plugin:_switchBackToPositionRung(list_opts)
                end)
        end
    end

    -- One-tap install of the built-ahead rung (spacing slice; was All-versions
    -- only). Deliberate spoiler-side pick, so only where promotion would NOT
    -- install it by itself anyway (track posture, or full pinned by the hold);
    -- never during a build/flight (the card blocks that too — race/clobber).
    -- The finished whole-book version is the row above's: one version, one row.
    if next_ahead and not (out.switch_complete and next_ahead >= 0.995)
        and (posture ~= "full" or hold)
        and not ladder_building and not in_flight_here
        and plugin._installAheadXrayRung
        and entry.source_mode ~= "ai_knowledge" then
        out.install_ahead = row(T(_("Switch to version at %1% (ahead), instant"),
            math.floor(next_ahead * 100 + 0.5)),
            function()
                pre()
                if retire then retire() end
                plugin:_installAheadXrayRung(list_opts)
            end)
    end

    -- All versions (ring + ladder; O(1) header counts — a menu row must not
    -- full-parse rings)
    local total = ActionCache.getXrayCheckpointCount(file)
        + ActionCache.getXrayLadderCount(file)
    if total > 0 then
        out.all_versions = row(T(_("All versions (%1)…"), total),
            function()
                pre()
                plugin:_showXrayCheckpointList(ctx.checkpoint_list_opts or list_opts)
            end)
    end

    return out
end

--- Where the reader is and what comes next, in words: the lines under the
--- X-Ray popup's title, and the end of Info in the browser's ☰ menu. The
--- lines describe FINISHED checkpoints waiting on disk, or the one being
--- built (B362), never what would start a build (round 24).
--- ctx: plugin, file, entry, current_progress as for versionRows; rows = what
--- versionRows gave for them
--- @return table lines (none, one or two)
function XrayRows.stateLines(ctx)
    local lines = {}
    local plugin, entry, cur = ctx.plugin, ctx.entry, ctx.current_progress
    local rows = ctx.rows or {}
    local doc = plugin and plugin.ui and plugin.ui.document
    if not (doc and entry and doc.file == ctx.file) then return lines end
    local XrayAuto = require("koassistant.xray.xray_auto")
    local covered = tonumber(entry.progress_decimal) or 0
    if cur and not entry.full_document and covered < 0.995 then
        local function pct(place) return math.floor((tonumber(place) or 0) * 100 + 0.5) end
        local line
        if rows.promotable then
            line = T(_("You're at %1. The checkpoint at %2% is built: you can switch to it now, free."),
                cur.formatted, pct(rows.promotable.progress_decimal))
        elseif rows.next_ahead then
            -- With no following an uninstalled checkpoint ahead is on its way
            -- (promotion installs it on the next turn): it never waits for
            -- the reader
            -- With nothing protected the reader is told why it waits (B1078)
            line = T(not rows.follows
                    and _("You're at %1. The next checkpoint (%2%) is built. The X-Ray switches to it on the next page turn.")
                or rows.held
                    and _("You're at %1. The next checkpoint (%2%) is built. The X-Ray switches to it when you reach it, because it follows your position.")
                or _("You're at %1. The next checkpoint (%2%) is built. The X-Ray switches to it when you reach it."),
                cur.formatted, pct(rows.next_ahead))
        else
            local build = XrayAuto.ladderBuild()
            -- (what the reader has built ends the hold of an older version
            -- they had installed: it shows as soon as it is there)
            local waits = rows.follows and not (rows.held == "installed" and build and not build.silent)
            local step = build and not build.awaiting_network and not build.one_shot
                and waits and XrayAuto.currentLadderStep()
            local target = step and not step.intro and tonumber(step.target)
            line = (target and target > (cur.decimal or 0) + 0.005 and target > covered + 0.005)
                and T(_("You're at %1. The next checkpoint (%2%) is being built. The X-Ray switches to it when you reach it."),
                    cur.formatted, pct(target))
                or T(_("You're at %1."), cur.formatted)
        end
        lines[1] = line
    end
    -- The last background update that failed (this session's), with its reason
    -- in the words a stopped build has
    local failed = XrayAuto.lastFailure(ctx.file)
    if failed then
        local why = plugin:_xrayStopReasonLabel(XrayAuto.classifyStopReason(failed))
        lines[#lines + 1] = why and T(_("The last automatic update failed (%1)"), why)
            or _("The last automatic update failed")
    end
    return lines
end

--- The "Section X-Rays" group (each the X-Ray of one part of the book), for
--- the X-Ray popup, with and without an X-Ray of the whole book, and the X-Ray
--- browser's ☰ menu: ONE copy of the rows, their order, labels and taps (the
--- popup spelled them twice, and the browser's menu had none of them). First
--- the sections the reader is in, then the list of them all, then the two ways
--- to build one, for the open book (a range is picked from a table of contents;
--- without one the pages picked are a range already).
--- ctx:
---   plugin (required)  AskGPT instance
---   file               the book (nil: no rows)
---   action             the X-Ray action (fetched from the registry when absent)
---   opts               { book_title, book_author, run_variant, from_window }:
---                      whose sections these are, and what a build started here
---                      takes along
---   list_opts          opts of the list of all sections (default: opts); its
---                      close_browser closes the host view once a section opens
---   merge              true = the AI merge of two or more sections belongs
---                      here: a book with no X-Ray of its own has no "Link and
---                      merge…" group
---   pre                fn: close the surface chrome
---   retire             fn|nil: the host view goes before another X-Ray opens
---                      over it, and before a build is started from it
---   back               fn|nil: where Back in a picker leads
---   align              "left" on list-style surfaces
--- @return table rows ButtonDialog rows, in display order
--- @return string label the group's own row
--- @return string title the title of the group's dialog
function XrayRows.sectionRows(ctx)
    local rows = {}
    local title = _("Section X-Rays")
    local plugin, file = ctx.plugin, ctx.file
    if not (plugin and file) then return rows, _("Section X-Rays…"), title end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local opts = ctx.opts or {}
    local pre = ctx.pre or function() end
    local function add(text, callback)
        rows[#rows + 1] = {{ text = text, align = ctx.align, callback = function()
            pre()
            callback()
        end }}
    end
    local function retire() if ctx.retire then ctx.retire() end end

    local doc = plugin.ui and plugin.ui.document
    if doc and doc.file ~= file then doc = nil end
    if doc then
        local relative = require("koassistant.core.constants").formatRelativeTime
        for _idx, sec in ipairs(ActionCache.findMatchingSections(file, doc)) do
            local detail = {}
            local pages = ActionCache.reconvertPageSummary(sec.data, doc)
            if pages and pages ~= "" then detail[#detail + 1] = pages end
            local age = relative(sec.data.timestamp)
            if age ~= "" then detail[#detail + 1] = age end
            add(T(_("View \"%1\""), sec.label)
                .. (#detail > 0 and " (" .. table.concat(detail, ", ") .. ")" or ""), function()
                retire()
                plugin:showCacheViewer({
                    name = T(_("Section X-Ray: %1"), sec.label),
                    key = sec.key,
                    data = sec.data,
                    file = file,
                    book_title = opts.book_title,
                    book_author = opts.book_author,
                })
            end)
        end
    end
    local count = ActionCache.getSectionXrayCount(file)
    if count > 0 then
        add(T(_("View Section X-Rays (%1)"), count), function()
            plugin:_showSectionXrayList(ctx.list_opts or ctx.opts)
        end)
    end
    if doc and require("koassistant.request.context_extractor").hasParts(plugin.ui) then
        local function action()
            return ctx.action or (plugin.action_service and plugin.action_service:getAction("book", "xray"))
        end
        -- (both read the book's text: refused here where that is on Never)
        local function refused()
            local act = action()
            local rv = opts.run_variant
            return act and plugin._checkRequirements
                and plugin:_checkRequirements(act, file, rv and rv.provider or nil)
        end
        add(_("Build Section X-Ray…"), function()
            if refused() then return end
            retire()
            plugin:_showSectionPicker(action(), {
                run_variant = opts.run_variant, from_window = opts.from_window, on_cancel = ctx.back,
            })
        end)
        if #require("koassistant.request.context_extractor").contents(plugin.ui) > 0 then
            add(_("Build for several sections…"), function()
                if refused() then return end
                retire()
                plugin:_showSectionRangePicker(action(), opts.run_variant, ctx.back, opts.from_window)
            end)
        end
    end
    if ctx.merge and count >= 2 then
        add(T(_("AI merge section X-Rays (%1)…"), count), function()
            plugin:_startSectionXrayMergeFlow(file, ctx.opts)
        end)
    end
    return rows, count > 0 and T(_("Section X-Rays (%1)…"), count) or _("Section X-Rays…"), title
end

--- The rows of a build that runs or waits, for a surface that shows ONE
--- book's X-Ray: the X-Ray popup (with and without an installed X-Ray) and
--- the browser's ☰ menu (B758). ONE set of gates, labels and taps; the
--- surfaces only place the rows. Every row is this book's own: a build or an
--- update that runs for another book gives no row here (`building` still
--- says so, for the surface's own gates).
--- ctx:
---   plugin (required)  AskGPT instance: it owns every operation fired here
---   file               the book the surface is for
---   installed          the surface shows an installed X-Ray. Resume then
---                      counts the chain's own checkpoints, knows the book's
---                      goal and says how far the build got ("from N%");
---                      without one it says how many checkpoints wait
---                      ("N so far")
---   pre                fn: close the surface chrome (dialog / options popup)
---   retire             fn|nil: retire the host view before a build is started
---                      from it (its checkpoints replace the X-Ray the view
---                      shows); a cancel and the build's window leave it
---   align              "left" on list-style surfaces
--- @return table
---   building  a checkpoint build runs (one at a time, plugin-wide): the
---             surfaces hide what cannot start beside it
---   running   its row, a tap cancels it      window  brings its window back
---   updating  the single background update on its way, a tap cancels it
---   paused    the way back into a paused automatic build
---   resume    Resume for a build stopped by hand (never beside `paused`)
function XrayRows.buildRows(ctx)
    local out = {}
    local plugin, file = ctx.plugin, ctx.file
    if not plugin then return out end
    local XrayAuto = require("koassistant.xray.xray_auto")
    local pre = ctx.pre or function() end
    local retire = ctx.retire
    local function row(text, callback)
        return {{ text = text, align = ctx.align, callback = callback }}
    end

    local build = XrayAuto.ladderBuild()
    out.building = build ~= nil
    if not file then return out end
    if build then
        if build.file ~= file then return out end
        -- The step's target is named: the start's notice may have been missed
        local step = XrayAuto.currentLadderStep()
        local target = step and tonumber(step.target)
            and math.floor(step.target * 100 + 0.5) or nil
        local at = build.step or build.idx
        local text
        if build.awaiting_network then
            -- Parked by a sleep (onSuspend): nothing runs until Wi-Fi is back
            text = _("Waiting for Wi-Fi to continue the X-Ray build… (tap to cancel)")
        elseif build.single_step then
            text = target and T(_("Building X-Ray to %1% in the background… (tap to cancel)"), target)
                or _("Building X-Ray in the background… (tap to cancel)")
        elseif target then
            text = T(_("Building checkpoints: %1 of %2, to %3%… (tap to cancel)"), at, build.total, target)
        else
            text = T(_("Building checkpoints: %1 of %2… (tap to cancel)"), at, build.total)
        end
        out.running = row(text, function()
            pre()
            plugin:_cancelXrayLadderBuild()
        end)
        out.window = plugin:_xrayBuildWindowRow(pre)
        out.window[1].align = ctx.align
        return out
    end

    -- A manual run while a background one is in flight is safe (completion
    -- guard), just wasteful: the state shows in place of the Update row. The
    -- one run this can be is the update the reader sent behind the page
    -- (every unattended run is a build), and the row says so. With no timer
    -- killing a hung flight, the reader is the judge of "too long".
    if XrayAuto.isInFlight() and XrayAuto.inFlightFile() == file then
        out.updating = row(_("Updating X-Ray in the background… (tap to cancel)"), function()
            pre()
            plugin:_cancelXrayBackgroundUpdate()
        end)
    end

    -- A pause and a Resume belong to the open book (a build plans from the
    -- open document)
    local doc = plugin.ui and plugin.ui.document
    if not (doc and doc.file == file) then return out end
    local BookSettings = require("koassistant.books.book_settings")
    local features = plugin.settings and plugin.settings:readSetting("features") or {}
    local auto_on = XrayAuto.automaticOn(doc, plugin.ui.doc_settings, features)
    if auto_on and XrayAuto.isAutoSuppressed(file) then
        -- A cancelled or stopped AUTOMATIC build: the explicit way out of its
        -- pause (it also covers a build cancelled before anything was built)
        out.paused = row(plugin:_xrayAutoPausedLabel(file), function()
            pre()
            if retire then retire() end
            XrayAuto.clearAutoSuppression(file)
            -- A cancelled PRE-SWAP rebuild resumes as a rebuild
            local stop = XrayAuto.lastLadderStop(file)
            plugin:_fireXrayAutoCheckpoints({ notify = true, explicit = true,
                rebuild = (stop and stop.rebuild) or nil })
        end)
        return out
    end
    -- Resume by hand: XrayAuto.manualResumeOffered is the rule (offered at
    -- once after a cancel too, B896; never while automatic building is on,
    -- which builds on as the reader reads, B361)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local ladder = ActionCache.getXrayLadder(file)
    local highest = ActionCache.highestXrayLadderProgress(ladder)
    local stop = XrayAuto.lastLadderStop(file)
    local rungs, goal
    if ctx.installed then
        -- CHAIN checkpoints only: a lone point a manual update left is a kept
        -- version, not a paused build to resume
        rungs = XrayAuto.chainRungCount(ladder)
        goal = plugin.ui.doc_settings
            and tonumber(plugin:_openBookDS():readSetting(BookSettings.KEY_XRAY_GOAL)) or nil
    else
        rungs = #ladder
    end
    if XrayAuto.manualResumeOffered({ auto_on = auto_on, rungs = rungs,
            highest = highest, goal = goal, stop = stop }) then
        local reason = stop and plugin:_xrayStopReasonLabel(stop.kind)
        local text
        if ctx.installed then
            local from = math.floor((highest or 0) * 100 + 0.5)
            text = reason and T(_("Resume building checkpoints (from %1%, stopped: %2)…"), from, reason)
                or T(_("Resume building checkpoints (from %1%)…"), from)
        else
            text = reason and T(_("Resume building checkpoints (%1 so far, stopped: %2)…"), rungs, reason)
                or T(_("Resume building checkpoints (%1 so far)…"), rungs)
        end
        out.resume = row(text, function()
            pre()
            if retire then retire() end
            -- The stopped build again: its goal, a PRE-SWAP rebuild as a
            -- rebuild (B389)
            plugin:_startXrayLadderBuild(XrayAuto.resumeOpts(stop))
        end)
    end
    return out
end

--- Delete-with-versions choice content — ONE source for the browser
--- hamburger's delete and the cache viewer's delete_options/delete_title
--- (the viewer previously omitted the prepared-checkpoints line).
--- @param file string
--- @return table|nil nil = plain confirm (no versions in play);
---   { two_way = true, title, keep_text, drop_text, n_arch, n_prep } when the
---   ring has entries (round 28: the reader picks whether archives survive);
---   { two_way = false, title, n_prep } when only prepared checkpoints exist
---   (they die with the X-Ray either way — resurrection guard). The installed
---   version, kept among the checkpoints too, is none of n_prep: it is the
---   X-Ray the question is about
function XrayRows.deleteChoice(file)
    if not file then return nil end
    local ActionCache = require("koassistant.artifacts.action_cache")
    local n_arch = ActionCache.getXrayCheckpointCount(file)
    local n_prep = ActionCache.getXrayLadderCount(file)
    if n_prep > 0 and ActionCache.isXrayLadderRung(file, ActionCache.getXrayCache(file)) then n_prep = n_prep - 1 end
    -- (as many forms as there are numbers: one, several)
    local function counted(n, one, several) return n == 1 and one or T(several, n) end
    if n_arch > 0 then
        -- P5 (maintainer 2026-08-16): delete-keeping-versions IS archiving, so
        -- name it that. The entry row stays "Delete X-Ray" (it is still the
        -- delete entry); the choice inside offers Archive vs full delete.
        local title = counted(n_arch,
            _("Archive or delete this X-Ray? Archiving removes the live X-Ray but keeps its earlier version reachable under \"Archived X-Ray Versions\" in View Artifacts."),
            _("Archive or delete this X-Ray? Archiving removes the live X-Ray but keeps its %1 earlier versions reachable under \"Archived X-Ray Versions\" in View Artifacts."))
        if n_prep > 0 then
            title = title .. "\n" .. counted(n_prep, _("Its checkpoint is deleted either way."),
                _("Its %1 checkpoints are deleted either way."))
        end
        return { two_way = true, title = title, n_arch = n_arch, n_prep = n_prep,
            keep_text = counted(n_arch, _("Archive X-Ray (keep 1 version)"), _("Archive X-Ray (keep %1 versions)")),
            drop_text = counted(n_arch, _("Delete X-Ray and 1 version"), _("Delete X-Ray and %1 versions")) }
    end
    if n_prep > 0 then
        return { two_way = false, n_arch = 0, n_prep = n_prep,
            title = counted(n_prep, _("Delete this X-Ray? Its checkpoint is deleted with it. This cannot be undone."),
                _("Delete this X-Ray? Its %1 checkpoints are deleted with it. This cannot be undone.")) }
    end
    return nil
end

--- The group's row label and its dialog title (B401).
function XrayRows.linkMergeLabel() return _("Link and merge…") end
function XrayRows.linkMergeTitle() return _("Link and merge") end
--- The duplicate review's row, for a text that sends the reader to it.
function XrayRows.dedupLabel() return _("Find duplicates…") end

--- The "Link and merge…" group of a live main X-Ray (B401), for the X-Ray
--- action popup AND the X-Ray browser's menu: ONE copy of the rows, their
--- order, labels and gates, so the two surfaces cannot drift (the browser's
--- menu listed these rows flat and in another order until 2026-10-03). The
--- carried list leads: it is where a reader links names by hand, free. The
--- paid rows follow, each starting with "AI merge" and, between books, ending
--- with its request count. The duplicate review closes.
--- ctx:
---   plugin (required)  AskGPT instance (the group merge's kind)
---   file (required)    the book
---   carried_count      the carried entries the surface counts itself (the
---                      browser holds the parsed X-Ray); when absent the
---                      count is read from disk, and `raw` (the X-Ray's text,
---                      when the surface holds it) skips that read for a
---                      text without a carried list
---   section_count      this book's section X-Rays
---   pre                fn: close the surface chrome
---   align              "left" on list-style surfaces
---   on_carried, on_cross_book, on_group_merge(kind), on_sections, on_dedup
---                      what each row starts on this surface; a missing
---                      handler drops its row
--- @return table rows ButtonDialog rows, in display order
function XrayRows.linkMergeRows(ctx)
    local rows = {}
    local plugin, file = ctx.plugin, ctx.file
    if not (plugin and file) then return rows end
    local pre = ctx.pre or function() end
    local function add(text, handler, arg)
        if not handler then return end
        rows[#rows + 1] = {{
            text = text, align = ctx.align,
            callback = function()
                pre()
                handler(arg)
            end,
        }}
    end

    local Browser = require("koassistant.xray.xray_browser")
    local carried_label
    if ctx.carried_count then
        carried_label = ctx.carried_count > 0
            and Browser.carriedListTitle(file, ctx.carried_count) or nil
    else
        carried_label = Browser.carriedListLabel(file, ctx.raw)
    end
    if carried_label then add(carried_label .. "…", ctx.on_carried) end

    add(_("AI merge with another book (1 request)…"), ctx.on_cross_book)
    local kind = plugin._groupXrayMergeKind and plugin:_groupXrayMergeKind(file)
    if kind then
        add(kind == "project" and _("AI merge the group into this book (1 request per book)…")
            or _("AI merge the series (1 request per book)…"), ctx.on_group_merge, kind)
    end
    if (tonumber(ctx.section_count) or 0) > 0 then
        add(T(_("AI merge section X-Rays (%1)…"), ctx.section_count), ctx.on_sections)
    end
    add(XrayRows.dedupLabel(), ctx.on_dedup)
    return rows
end

return XrayRows
