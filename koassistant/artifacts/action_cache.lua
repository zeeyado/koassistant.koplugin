--[[--
Action Cache module for KOAssistant - Per-book response caching for X-Ray/Recap

Enables incremental updates: when user runs X-Ray at 30%, then again at 50%,
the second request sends only the new content (30%-50%) plus the cached response.

Cache is stored in sidecar directory (auto-moves with books).
Caches results regardless of text extraction. Tracks used_book_text metadata
for dynamic permission gating (caches built without text don't require
text extraction permission to read).

@module koassistant.artifacts.action_cache
]]

local DocSettings = require("docsettings")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local ActionCache = {}

--- Attempt to migrate a sidecar file from an alternate storage mode location
--- (the shared registry recipe; storage sweep 2026-09-03)
--- @param document_path string The document file path
--- @param current_path string The expected path in current storage mode
--- @param filename string The sidecar filename
--- @return boolean migrated Whether a file was migrated to current_path
local function migrateSidecarIfNeeded(document_path, current_path, filename)
    return require("koassistant.storage.storage_registry").migrateSidecarFile(document_path, current_path, filename)
end

-- Cache format version (increment if structure changes)
-- v2: Added used_annotations and used_book_text fields to track permission state when cache was built
local CACHE_VERSION = 2

-- Artifact keys tracked in the browsing index
local ARTIFACT_KEYS = { "_xray_cache", "_summary_cache", "_analyze_cache", "recap", "xray_simple", "book_info", "analyze_highlights", "main_points", "key_arguments", "counterarguments", "discussion_questions", "quiz", "extract_insights", "reading_guide" }

-- A file the sync between devices carries was written
local function noteWritten(document_path)
    require("koassistant.storage.book_sync").touched(document_path, "results")
end

--- Update the artifact index in g_reader_settings after any cache mutation.
--- Scans the in-memory cache table for known artifact keys and updates the index entry.
--- @param document_path string The document file path
--- @param cache table|nil The current cache table (nil = removed)
--- @param opts table|nil { no_flush = true } to skip G_reader_settings:flush()
local function updateArtifactIndex(document_path, cache, opts)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__LIBRARY_CHATS__" then
        return
    end

    local index = G_reader_settings:readSetting("koassistant_artifact_index", {})

    if not cache then
        -- Cache file deleted
        if index[document_path] then
            index[document_path] = nil
            G_reader_settings:saveSetting("koassistant_artifact_index", index)
            if not (opts and opts.no_flush) then
                G_reader_settings:flush()
            end
        end
        return
    end

    -- Count valid artifact entries and find most recent timestamp
    local count = 0
    local latest = 0
    for _idx, key in ipairs(ARTIFACT_KEYS) do
        local entry = cache[key]
        if entry and type(entry) == "table" and entry.version == CACHE_VERSION and entry.result then
            count = count + 1
            if (entry.timestamp or 0) > latest then
                latest = entry.timestamp or 0
            end
        end
    end
    -- Also count section artifacts (all types) and wiki entries (prefix scan)
    local wiki_prefix = ActionCache.WIKI_PREFIX
    local wiki_prefix_len = #wiki_prefix
    for key, entry in pairs(cache) do
        if type(key) == "string" and type(entry) == "table"
           and entry.version == CACHE_VERSION and entry.result then
            local is_section = false
            for _sp_type, sp in pairs(ActionCache.SECTION_PREFIXES) do
                if key:sub(1, #sp) == sp then
                    is_section = true
                    break
                end
            end
            if is_section or key:sub(1, wiki_prefix_len) == wiki_prefix then
                count = count + 1
                if (entry.timestamp or 0) > latest then
                    latest = entry.timestamp or 0
                end
            end
        end
    end

    -- How far the book's X-Ray goes (0..1; true = it does not say, false =
    -- none), for a list that names many books and opens none of their files
    -- (the Group Hub). An entry without it was written before this was kept.
    local xray, main = false, cache[ActionCache.XRAY_CACHE_KEY]
    if type(main) == "table" and main.version == CACHE_VERSION and main.result then
        xray = main.full_document and 1 or tonumber(main.progress_decimal) or true
    end

    local changed = false
    if count > 0 then
        local prev = index[document_path]
        if not prev or prev.count ~= count or prev.modified ~= latest or prev.xray ~= xray then
            index[document_path] = { modified = latest, count = count, xray = xray }
            changed = true
        end
    elseif index[document_path] then
        index[document_path] = nil
        changed = true
    end

    if changed then
        G_reader_settings:saveSetting("koassistant_artifact_index", index)
        if not (opts and opts.no_flush) then
            G_reader_settings:flush()
        end
    end
end

--- Find a safe long string delimiter for content that won't appear in the text
--- Returns number of = signs needed (0 means use [[]], 1 means [=[]=], etc.)
--- @param content string The content to wrap
--- @return number equals Number of = signs needed for safe delimiter
local function findSafeDelimiter(content)
    if not content then return 2 end
    -- Start with 2 equals (standard), check if ]]==] appears
    -- If so, try 3, 4, etc. until safe
    for equals = 2, 10 do
        local closing = "]" .. string.rep("=", equals) .. "]"
        if not content:find(closing, 1, true) then
            return equals
        end
    end
    return 10 -- Fallback (extremely unlikely to need more)
end

--- Serialize the cross-book fold ledger (groups round (D)): an ARRAY of
--- { file, title, at, source_ts } records, so the field-by-field serializer
--- needs its own writer (CLAUDE.md Cache Field Parity). Shared by the entry
--- serializer and the checkpoint ring. Writes nothing for an empty ledger, so
--- an absent field stays absent on disk.
--- @param file table Open file handle
--- @param ledger table|nil
--- @param indent string Leading whitespace for the field line
local function writeMergedFrom(file, ledger, indent)
    if type(ledger) ~= "table" or #ledger == 0 then return end
    file:write(indent .. "merged_from = {\n")
    for _idx, rec in ipairs(ledger) do
        if type(rec) == "table" and type(rec.title) == "string" then
            file:write(indent .. "    { title = " .. string.format("%q", rec.title))
            if type(rec.file) == "string" then
                file:write(", file = " .. string.format("%q", rec.file))
            end
            if tonumber(rec.at) then
                file:write(", at = " .. string.format("%d", tonumber(rec.at)))
            end
            if tonumber(rec.source_ts) then
                file:write(", source_ts = " .. string.format("%d", tonumber(rec.source_ts)))
            end
            file:write(" },\n")
        end
    end
    file:write(indent .. "},\n")
end

--- Get cache file path for a document
--- @param document_path string The document file path
--- @return string|nil cache_path The full path to the cache file
function ActionCache.getPath(document_path)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__LIBRARY_CHATS__" then
        return nil
    end
    local sidecar_dir = DocSettings:getSidecarDir(document_path)
    return sidecar_dir .. "/koassistant_cache.lua"
end

--- Load cache from file
--- @param document_path string The document file path
--- @param copy string|nil read this copy of the file instead (BookSync.takeCopies)
--- @return table cache The cache table (empty if not found)
local function loadCache(document_path, copy)
    local path = copy or ActionCache.getPath(document_path)
    if not path then return {} end

    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        -- Try alternate storage mode locations (lazy migration on mode switch)
        if not migrateSidecarIfNeeded(document_path, path, "koassistant_cache.lua") then
            return {}
        end
    end

    local ok, cache = pcall(dofile, path)
    if ok and type(cache) == "table" then
        -- saveCache writes a guard "\n" before the long-string closer (so content
        -- ending in "]==" can't fuse with it). Lua's long-string rule strips the
        -- leading newline but keeps the guard, so strip exactly one trailing
        -- newline to make the save/load round-trip lossless.
        for _key, entry in pairs(cache) do
            if type(entry) == "table" and type(entry.result) == "string"
                and entry.result:sub(-1) == "\n" then
                entry.result = entry.result:sub(1, -2)
            end
            -- A section saved while it began or ended at a page with nothing on it
            -- got an empty position, which the engine reads as page 1 (B878): such
            -- a section keeps its saved pages, as one saved before positions were
            if type(entry) == "table"
                and (entry.scope_start_xpointer == "" or entry.scope_end_xpointer == "") then
                entry.scope_start_xpointer, entry.scope_end_xpointer = nil, nil
            end
        end
        return cache
    else
        logger.warn("KOAssistant ActionCache: Failed to load cache:", path)
        return {}
    end
end

--- Save cache to file
--- @param document_path string The document file path
--- @param cache table The cache table to save
--- @return boolean success Whether save succeeded
local function saveCache(document_path, cache)
    local path = ActionCache.getPath(document_path)
    if not path then return false end

    -- Ensure sidecar directory exists
    local util = require("util")
    local dir = path:match("(.*/)")
    if dir then
        util.makePath(dir)
    end

    -- Written beside the file, then moved over it: a write cut off (power
    -- loss, a full card) leaves the old cache whole, never a torn one (the
    -- move sweep rewrites caches unattended, B504)
    local tmp = path .. ".tmp"
    local file, err = io.open(tmp, "w")
    if not file then
        logger.err("KOAssistant ActionCache: Failed to open file for writing:", err)
        return false
    end

    -- Write as Lua table
    file:write("return {\n")
    for action_id, entry in pairs(cache) do
        if type(entry) == "table" then
            file:write(string.format("    [%q] = {\n", action_id))
            file:write(string.format("        progress_decimal = %s,\n", tostring(entry.progress_decimal or 0)))
            file:write(string.format("        timestamp = %s,\n", tostring(entry.timestamp or 0)))
            file:write(string.format("        model = %q,\n", entry.model or ""))
            file:write(string.format("        version = %s,\n", tostring(entry.version or CACHE_VERSION)))
            -- Track permission state when cache was built
            if entry.used_highlights ~= nil then
                file:write(string.format("        used_highlights = %s,\n", tostring(entry.used_highlights)))
            end
            if entry.used_annotations ~= nil then
                file:write(string.format("        used_annotations = %s,\n", tostring(entry.used_annotations)))
            end
            if entry.used_book_text ~= nil then
                file:write(string.format("        used_book_text = %s,\n", tostring(entry.used_book_text)))
            end
            if entry.used_notebook ~= nil then
                file:write(string.format("        used_notebook = %s,\n", tostring(entry.used_notebook)))
            end
            if type(entry.provider) == "string" and entry.provider ~= "" then
                file:write(string.format("        provider = %q,\n", entry.provider))
            end
            if entry.previous_progress_decimal then
                file:write(string.format("        previous_progress_decimal = %s,\n", tostring(entry.previous_progress_decimal)))
            end
            if entry.flow_visible_pages then
                file:write(string.format("        flow_visible_pages = %s,\n", tostring(entry.flow_visible_pages)))
            end
            if entry.progress_page then
                file:write(string.format("        progress_page = %s,\n", tostring(entry.progress_page)))
            end
            if type(entry.progress_xpointer) == "string" then
                file:write(string.format("        progress_xpointer = %q,\n", entry.progress_xpointer))
            end
            if entry.full_document then
                file:write(string.format("        full_document = %s,\n", tostring(entry.full_document)))
            end
            if entry.used_reasoning then
                file:write(string.format("        used_reasoning = %s,\n", tostring(entry.used_reasoning)))
            end
            if entry.web_search_used then
                file:write(string.format("        web_search_used = %s,\n", tostring(entry.web_search_used)))
            end
            for _idx, tk in ipairs({ "tokens_in", "tokens_out", "tokens_reasoning" }) do
                if type(entry[tk]) == "number" then
                    file:write(string.format("        %s = %d,\n", tk, entry[tk]))
                end
            end
            if entry.used_research_mode then
                file:write(string.format("        used_research_mode = %s,\n", tostring(entry.used_research_mode)))
            end
            if entry.updated_by_auto then
                file:write(string.format("        updated_by_auto = %s,\n", tostring(entry.updated_by_auto)))
            end
            if entry.posture_promoted then
                file:write(string.format("        posture_promoted = %s,\n", tostring(entry.posture_promoted)))
            end
            for _idx, mark in ipairs({ "passed_over", "passed_at" }) do
                if type(entry[mark]) == "number" then
                    file:write(string.format("        %s = %s,\n", mark, tostring(entry[mark])))
                end
            end
            if entry.source_mode then
                file:write(string.format("        source_mode = %q,\n", entry.source_mode))
            end
            if entry.merged_from_sections then
                file:write(string.format("        merged_from_sections = %s,\n", tostring(entry.merged_from_sections)))
            end
            if entry.merged_to_main then
                file:write(string.format("        merged_to_main = %s,\n", tostring(entry.merged_to_main)))
            end
            if entry.unavailable_data_text then
                file:write(string.format("        unavailable_data_text = %q,\n", entry.unavailable_data_text))
            end
            if entry.intro then
                file:write(string.format("        intro = %s,\n", tostring(entry.intro)))
            end
            -- Section X-Ray scope metadata
            if entry.scope_label then
                file:write(string.format("        scope_label = %q,\n", entry.scope_label))
            end
            if entry.scope_start_page then
                file:write(string.format("        scope_start_page = %s,\n", tostring(entry.scope_start_page)))
            end
            if entry.scope_end_page then
                file:write(string.format("        scope_end_page = %s,\n", tostring(entry.scope_end_page)))
            end
            if entry.scope_start_xpointer then
                file:write(string.format("        scope_start_xpointer = %q,\n", entry.scope_start_xpointer))
            end
            if entry.scope_end_xpointer then
                file:write(string.format("        scope_end_xpointer = %q,\n", entry.scope_end_xpointer))
            end
            if entry.scope_heading then
                file:write(string.format("        scope_heading = %q,\n", entry.scope_heading))
            end
            if entry.scope_next_heading then
                file:write(string.format("        scope_next_heading = %q,\n", entry.scope_next_heading))
            end
            if entry.scope_page_summary then
                file:write(string.format("        scope_page_summary = %q,\n", entry.scope_page_summary))
            end
            if entry.coverage_spans then
                file:write(string.format("        coverage_spans = %q,\n", entry.coverage_spans))
            end
            if entry.producer then
                file:write(string.format("        producer = %q,\n", entry.producer))
            end
            if entry.base_timestamp then
                file:write(string.format("        base_timestamp = %s,\n", tostring(entry.base_timestamp)))
            end
            if entry.merged_from_books then
                file:write(string.format("        merged_from_books = %q,\n", entry.merged_from_books))
            end
            if entry.xray_categories then
                file:write(string.format("        xray_categories = %q,\n", entry.xray_categories))
            end
            if entry.xray_depth then
                file:write(string.format("        xray_depth = %q,\n", entry.xray_depth))
            end
            if entry.xray_status then
                file:write(string.format("        xray_status = %q,\n", entry.xray_status))
            end
            if entry.xray_instructions then
                file:write(string.format("        xray_instructions = %q,\n", entry.xray_instructions))
            end
            if entry.edited_at then
                file:write(string.format("        edited_at = %s,\n", tostring(entry.edited_at)))
            end
            writeMergedFrom(file, entry.merged_from, "        ")
            -- Quiz state (answers, correct, revealed) — nested table serialization
            if entry.quiz_state and type(entry.quiz_state) == "table" then
                file:write("        quiz_state = {\n")
                -- answers: sparse table {[1] = "B", [3] = "A"}
                if entry.quiz_state.answers then
                    file:write("            answers = {")
                    for k, v in pairs(entry.quiz_state.answers) do
                        if type(k) == "number" and type(v) == "string" then
                            file:write(string.format(" [%d] = %q,", k, v))
                        end
                    end
                    file:write(" },\n")
                end
                -- revealed: sparse table {[1] = true, [2] = true}
                if entry.quiz_state.revealed then
                    file:write("            revealed = {")
                    for k, v in pairs(entry.quiz_state.revealed) do
                        if type(k) == "number" and v == true then
                            file:write(string.format(" [%d] = true,", k))
                        end
                    end
                    file:write(" },\n")
                end
                -- correct: sparse table {[1] = true, [2] = false}
                if entry.quiz_state.correct then
                    file:write("            correct = {")
                    for k, v in pairs(entry.quiz_state.correct) do
                        if type(k) == "number" and type(v) == "boolean" then
                            file:write(string.format(" [%d] = %s,", k, tostring(v)))
                        end
                    end
                    file:write(" },\n")
                end
                if entry.quiz_state.current_index then
                    file:write(string.format("            current_index = %d,\n", entry.quiz_state.current_index))
                end
                if entry.quiz_state.phase then
                    file:write(string.format("            phase = %q,\n", entry.quiz_state.phase))
                end
                file:write("        },\n")
            end
            -- Result may contain special characters, use long string with safe delimiter
            local result_text = entry.result or ""
            local eq_count = findSafeDelimiter(result_text)
            local eq_str = string.rep("=", eq_count)
            file:write(string.format("        result = [%s[\n", eq_str))
            file:write(result_text)
            file:write(string.format("\n]%s],\n", eq_str))
            file:write("    },\n")
        end
    end
    file:write("}\n")
    local closed, close_err = file:close()
    local moved, move_err
    if closed then moved, move_err = os.rename(tmp, path) end
    if not moved then
        os.remove(tmp)
        logger.warn("KOAssistant ActionCache: cache not saved for", document_path, ":", tostring(close_err or move_err))
        return false
    end

    logger.dbg("KOAssistant ActionCache: Saved cache for", document_path)
    updateArtifactIndex(document_path, cache)
    noteWritten(document_path)
    return true
end

--- Get cached entry for an action
--- @param document_path string The document file path
--- @param action_id string The action ID (e.g., "xray", "recap")
--- @param loaded table|nil the book's cache already loaded (a listing parses it once, B491)
--- @return table|nil entry The cached entry, or nil if not found
function ActionCache.get(document_path, action_id, loaded)
    local cache = loaded or loadCache(document_path)
    local entry = cache[action_id]
    if entry and entry.version == CACHE_VERSION then
        return entry
    end
    -- Ignore entries with old version
    return nil
end

--- Save an entry to cache
--- @param document_path string The document file path
--- @param action_id string The action ID (e.g., "xray", "recap")
--- @param result string The AI response text
--- @param progress_decimal number Progress as decimal (0.0-1.0)
--- @param metadata table Optional metadata: { model = "model-name", used_highlights = true/false, used_annotations = true/false, used_book_text = true/false, previous_progress_decimal = number }
--- @return boolean success Whether save succeeded
function ActionCache.set(document_path, action_id, result, progress_decimal, metadata)
    if not document_path or not action_id or not result then
        return false
    end

    local cache = loadCache(document_path)
    -- An imported story guide's view (B840) is replaced by the import alone,
    -- and taken out by Remove (deleteXray): no update, rebuild, merge,
    -- restored version or installed checkpoint is written over it. The menus
    -- offer none of those for a guide; this is the net under them.
    if (action_id == ActionCache.XRAY_CACHE_KEY or action_id == "xray")
            and ActionCache.isStoryGuide(cache[action_id])
            and not (metadata and metadata.producer == ActionCache.STORY_GUIDE) then
        logger.warn("KOAssistant ActionCache: this book shows an imported story guide; X-Ray not written for", document_path)
        return false
    end
    cache[action_id] = {
        progress_decimal = progress_decimal or 0,
        -- metadata.timestamp preserves the original generation time when a
        -- checkpoint is restored; every normal save stamps now
        timestamp = (metadata and metadata.timestamp) or os.time(),
        model = metadata and metadata.model or "",
        result = result,
        version = CACHE_VERSION,
        -- Track permission state when cache was built
        used_highlights = metadata and metadata.used_highlights,
        used_annotations = metadata and metadata.used_annotations,
        used_book_text = metadata and metadata.used_book_text,
        -- The notebook, stamped since B395 slice 5 (nil = never read)
        used_notebook = metadata and metadata.used_notebook,
        -- The provider the request went to (recorded, gates nothing yet)
        provider = metadata and metadata.provider,
        -- Track incremental update origin
        previous_progress_decimal = metadata and metadata.previous_progress_decimal,
        -- Track hidden flow state when cache was built (nil = no hidden flows)
        flow_visible_pages = metadata and metadata.flow_visible_pages,
        -- Raw page number for extraction math (flow-aware progress can't be used for page calculations)
        progress_page = metadata and metadata.progress_page,
        -- Where that page starts in the text (B503): the page number holds for
        -- one layout, the position for any (ContextExtractor.savedPageNow)
        progress_xpointer = metadata and metadata.progress_xpointer,
        -- Full-document X-Ray (entire document, not spoiler-free)
        full_document = metadata and metadata.full_document,
        -- Track reasoning and web search usage
        used_reasoning = metadata and metadata.used_reasoning,
        web_search_used = metadata and metadata.web_search_used,
        -- Token usage of the request that wrote this entry (build-cost comparisons)
        tokens_in = metadata and metadata.tokens_in,
        tokens_out = metadata and metadata.tokens_out,
        tokens_reasoning = metadata and metadata.tokens_reasoning,
        -- Track research mode at generation time (for update prompt track consistency)
        used_research_mode = metadata and metadata.used_research_mode,
        -- True when the last write came from a background auto-update (scope-popup trace)
        updated_by_auto = metadata and metadata.updated_by_auto,
        -- 50(f): the FULL spoiler posture installed this entry AHEAD of the
        -- reading position — re-enabling spoiler protection reverts exactly
        -- these installs (deliberate manual switches are never stamped)
        posture_promoted = metadata and metadata.posture_promoted,
        -- B1078: a version the reader installed by hand though they had read
        -- further: how far (a share of the book), and when. The checkpoints up
        -- to there do not come back by themselves (XrayAuto.passedOver)
        passed_over = metadata and metadata.passed_over,
        passed_at = metadata and metadata.passed_at,
        -- Track source mode at generation time (for source indication in viewers)
        source_mode = metadata and metadata.source_mode,
        -- Merge-engine provenance: how many section X-Rays were folded in
        -- (xray_ecosystem_plan.md §6 slice 3; nil = not a merged artifact)
        merged_from_sections = metadata and metadata.merged_from_sections,
        -- Section entries: os.time() when an into-main merge folded this section
        -- in (§7.4 T15; informational — a main redo makes it historical).
        -- Regeneration clears it naturally: a fresh set() carries no value.
        merged_to_main = metadata and metadata.merged_to_main,
        -- Track unavailable data at generation time (pre-formatted string for artifact viewer)
        unavailable_data_text = metadata and metadata.unavailable_data_text,
        -- Introductory X-Ray (round 20): premise-only version at progress 0,
        -- openable at any position (spoiler-free by construction)
        intro = metadata and metadata.intro,
        -- Section X-Ray scope metadata
        scope_label = metadata and metadata.scope_label,
        scope_start_page = metadata and metadata.scope_start_page,
        scope_end_page = metadata and metadata.scope_end_page,
        scope_start_xpointer = metadata and metadata.scope_start_xpointer,
        scope_end_xpointer = metadata and metadata.scope_end_xpointer,
        -- The headings the section's text stands between, as the contents word them (nil = picked
        -- by its pages, and before the first or after the last): several can stand on one page
        scope_heading = metadata and metadata.scope_heading,
        scope_next_heading = metadata and metadata.scope_next_heading,
        scope_page_summary = metadata and metadata.scope_page_summary,
        -- Timeline slice 1 (xray_ecosystem_plan.md item 37): honest coverage
        -- as a span set ("a-b,c-d", internal pages — WriteBack span helpers;
        -- whole-book claims stay flag-based) + provenance-per-point
        coverage_spans = metadata and metadata.coverage_spans,
        producer = metadata and metadata.producer,
        base_timestamp = metadata and metadata.base_timestamp,
        -- Cross-book merge provenance (item 43): accumulated source titles,
        -- kept as the display form of the structured fold ledger below
        merged_from_books = metadata and metadata.merged_from_books,
        -- Groups round (D): file-keyed, dated fold ledger
        -- ({ file, title, at, source_ts }) — tells "folded" from "folded, but
        -- that book's X-Ray has changed since". XrayMerge owns its shape.
        merged_from = metadata and metadata.merged_from,
        -- Category selection this artifact was built with (presets v0.21):
        -- csv of group ids; nil = full. The LINEAGE truth — updates and rung
        -- builds follow this stamp, never the sidecar preference.
        xray_categories = metadata and metadata.xray_categories,
        -- Depth rung the lineage was built at (light/deep; nil = standard) — the
        -- same lineage-truth role as xray_categories (docs/xray_depth_axis_plan.md)
        xray_depth = metadata and metadata.xray_depth,
        -- The status block switch the lineage was built with (B271): "off",
        -- nil = on. Lineage truth like the two stamps above.
        xray_status = metadata and metadata.xray_status,
        -- The reader's own instructions (B979) as the last request that wrote
        -- this X-Ray read them; nil = it read none. No lineage truth: an update
        -- reads what the book's settings say at that moment.
        xray_instructions = metadata and metadata.xray_instructions,
        -- Reader-modified marker (entity dedup); rides into the ring via
        -- CHECKPOINT_COPY_FIELDS so an archived version stays honest too
        edited_at = metadata and metadata.edited_at,
    }

    return saveCache(document_path, cache)
end

--- Rewrite a book's entries in place and save once when any changed (B504,
--- the move sweep): fn(key, entry) returns true when it changed the entry.
--- Every other entry and field is written back as it was read.
--- @param document_path string The document file path
--- @param fn function(key, entry) -> boolean changed
--- @return boolean saved
function ActionCache.rewriteEntries(document_path, fn)
    local cache = loadCache(document_path)
    local changed = false
    for key, entry in pairs(cache) do
        if type(entry) == "table" and fn(key, entry) then changed = true end
    end
    if not changed then return false end
    return saveCache(document_path, cache)
end

--- Every entry a book has, as it is stored (the sync between devices reads
--- them all; a list or a run asks for the one it needs).
--- @param copy string|nil the ones in this copy of its file instead
--- @return table { [key] = entry }
function ActionCache.allEntries(document_path, copy)
    return loadCache(document_path, copy)
end

--- Entries another device made (sync), each written as it is and all in one
--- save. A live X-Ray is no matter of this: WriteBack.commitXray archives the
--- one it replaces and tells who shows it.
--- @param document_path string The document file path
--- @param entries table { [key] = entry }
--- @return boolean success
function ActionCache.putEntries(document_path, entries)
    local cache = loadCache(document_path)
    for key, entry in pairs(entries) do cache[key] = entry end
    return saveCache(document_path, cache)
end

--- Update a field on an existing cached entry without rebuilding it.
--- Used for quiz_state persistence (answers, scores) without overwriting the full entry.
--- @param document_path string The document file path
--- @param action_id string The action ID
--- @param field string The field name to update
--- @param value any The value to set
--- @param of table|nil the entry this is about, as it was read: where another result lies there by
---   now (made anew, or on another device), nothing is written
--- @return boolean success
function ActionCache.updateField(document_path, action_id, field, value, of)
    if not document_path or not action_id or not field then return false end
    local cache = loadCache(document_path)
    if not cache[action_id] then return false end
    if of and cache[action_id].result ~= of.result then return false end
    cache[action_id][field] = value
    return saveCache(document_path, cache)
end

--- Stamp section entries as folded into the main X-Ray (§7.4 T15). One
--- load+save for the whole batch — never N file rewrites (e-ink).
--- @param document_path string The document file path
--- @param keys table Array of section cache keys
--- @param timestamp number os.time() of the merge
--- @return boolean success
function ActionCache.markSectionsMerged(document_path, keys, timestamp)
    if not document_path or type(keys) ~= "table" or #keys == 0 then return false end
    local cache = loadCache(document_path)
    local touched = false
    for _idx, key in ipairs(keys) do
        if cache[key] then
            cache[key].merged_to_main = timestamp
            touched = true
        end
    end
    if not touched then return false end
    return saveCache(document_path, cache)
end

--- Clear cached entry for an action
--- @param document_path string The document file path
--- @param action_id string The action ID to clear
--- @return boolean success Whether clear succeeded
function ActionCache.clear(document_path, action_id)
    local cache = loadCache(document_path)
    if cache[action_id] then
        cache[action_id] = nil
        -- A result made in the background that still waited to be opened
        -- under Background tasks goes with it (its row's View would open
        -- nothing)
        local ok_bt, BackgroundTasks = pcall(require, "koassistant.ui.background_tasks")
        if ok_bt and type(BackgroundTasks) == "table" and BackgroundTasks.opened and BackgroundTasks.artifactKey then
            local key = BackgroundTasks.artifactKey(document_path, action_id)
            if key then BackgroundTasks.opened("artifact", key) end
        end
        return saveCache(document_path, cache)
    end
    return true -- Nothing to clear
end

--- The older result a new one takes the place of, under another name: taken
--- out once the new one is saved, never before (B1011). Only the very result
--- the reader was asked about: a run may end long after the question, and what
--- stands under that name by then may be a newer one.
--- @param document_path string The document file path
--- @param scope table|nil The saved section's scope: cache_key = where it was
---   saved, replaces = { key, timestamp } of the older one | nil
--- @return boolean gone Whether an older result was taken out
function ActionCache.clearReplaced(document_path, scope)
    local older = type(scope) == "table" and scope.replaces
    if type(older) ~= "table" or not older.key or older.key == scope.cache_key then return false end
    local entry = ActionCache.get(document_path, older.key)
    if not entry or entry.timestamp ~= older.timestamp then return false end
    return ActionCache.clear(document_path, older.key)
end

--- Clear all cached entries for a document
--- @param document_path string The document file path
--- @return boolean success Whether clear succeeded
function ActionCache.clearAll(document_path)
    local path = ActionCache.getPath(document_path)
    if not path then return false end

    local attr = lfs.attributes(path)
    if attr and attr.mode == "file" then
        os.remove(path)
        noteWritten(document_path)
        logger.info("KOAssistant ActionCache: Cleared all cache for", document_path)
    end
    -- Companion files die with the artifacts: the checkpoint ring would linger as
    -- an orphan, and a surviving LADDER would silently RESURRECT a deleted X-Ray
    -- through promotion (every delete-all surface must clear it — enforced here,
    -- by construction, rather than at each call site)
    ActionCache.clearXrayCheckpoints(document_path)
    ActionCache.clearXrayLadder(document_path)
    updateArtifactIndex(document_path, nil)
    -- the open book's marks redraw without its X-Ray (notifyEdited is
    -- defined further down; the sweep of 2026-11-06)
    if type(ActionCache.on_xray_edited) == "function" then
        pcall(ActionCache.on_xray_edited, document_path)
    end
    return true
end

--- Check if cache exists for an action
--- @param document_path string The document file path
--- @param action_id string The action ID to check
--- @return boolean exists Whether a cache entry exists
function ActionCache.exists(document_path, action_id)
    return ActionCache.get(document_path, action_id) ~= nil
end

--- How far a book's X-Ray goes, as the index has it: nothing is opened.
--- @param document_path string
--- @return number|boolean|nil 0..1; true = it does not say; false = the book
---   has none; nil = not known (an entry from before the index kept it, or
---   results that came with the book from another device: refreshIndex)
function ActionCache.xrayReach(document_path)
    local entry = (G_reader_settings:readSetting("koassistant_artifact_index") or {})[document_path]
    if type(entry) == "table" then return entry.xray end
    local path = ActionCache.getPath(document_path)
    if path and lfs.attributes(path, "mode") == "file" then return nil end
    return false
end

--- Refresh the artifact index for a document by loading its cache.
--- Call this when artifacts are discovered through read-only paths (e.g., viewCache,
--- heal-on-open, index rebuild).
--- @param document_path string The document file path
--- @param opts table|nil { no_flush = true } to skip G_reader_settings:flush()
function ActionCache.refreshIndex(document_path, opts)
    local cache = loadCache(document_path)
    updateArtifactIndex(document_path, next(cache) and cache or nil, opts)
end

-- =============================================================================
-- Document Cache API
-- Reserved cache keys for reusable document caches that other actions can reference
-- =============================================================================

-- Reserved keys for document caches (prefixed with _ to avoid collision with action IDs)
ActionCache.XRAY_CACHE_KEY = "_xray_cache"
ActionCache.ANALYZE_CACHE_KEY = "_analyze_cache"
ActionCache.SUMMARY_CACHE_KEY = "_summary_cache"
ActionCache.ARTIFACT_KEYS = ARTIFACT_KEYS

-- An X-Ray that is a view of an imported story guide (B840): written and
-- replaced by koassistant/xray/story_guide_import.lua alone, as its `producer`.
-- No model built it and none may write over it: every path that updates,
-- rebuilds, merges or archives an X-Ray asks isStoryGuide first.
ActionCache.STORY_GUIDE = "story_guide"

--- Whether a cache entry (the live X-Ray, a checkpoint) is a story guide's view.
--- @param entry table|nil
--- @return boolean
function ActionCache.isStoryGuide(entry)
    return type(entry) == "table" and entry.producer == ActionCache.STORY_GUIDE
end

-- Human-readable names for artifact keys
local ARTIFACT_NAMES = {
    ["_xray_cache"] = "X-Ray",
    ["_summary_cache"] = _("Summary"),
    ["_analyze_cache"] = _("Analysis"),
    ["recap"] = _("Recap"),
    ["xray_simple"] = _("X-Ray (Simple)"),
    ["book_info"] = _("About"),
    ["analyze_highlights"] = _("Notes Analysis"),
    ["main_points"] = _("Main Points"),
    ["key_arguments"] = _("Key Arguments"),
    ["counterarguments"] = _("Counterarguments"),
    ["discussion_questions"] = _("Discussion Questions"),
    ["quiz"] = _("Quiz"),
    ["extract_insights"] = _("Key Insights"),
    ["reading_guide"] = _("Reading Guide"),
}
ActionCache.ARTIFACT_NAMES = ARTIFACT_NAMES

-- Artifact keys that are per-action caches (vs document-level caches)
local PER_ACTION_ARTIFACTS = {
    recap = true, xray_simple = true, book_info = true, analyze_highlights = true,
    main_points = true, key_arguments = true, counterarguments = true, discussion_questions = true, quiz = true,
    extract_insights = true, reading_guide = true,
}
ActionCache.PER_ACTION_ARTIFACTS = PER_ACTION_ARTIFACTS

--- Get available artifacts for a document file.
--- Central source of truth for discovering cached artifacts.
--- Every row carries type_name = its kind's name without a count (a group
--- row's name carries one); a list that groups rows by kind (Browse by type)
--- groups by key and names the kind by type_name.
--- @param document_path string The document file path
--- @param exclude_key string|nil Optional artifact key to exclude (e.g. "_xray_cache" when viewing X-Ray)
--- @param doc table|nil Document object — when provided, section X-Rays covering the current page are promoted to top-level entries
--- @return table Array of { name, type_name, key, data, is_per_action } entries
function ActionCache.getAvailableArtifacts(document_path, exclude_key, doc)
    if not document_path then return {} end
    -- ONE parse of the book's cache for the whole listing (B491: it was 23,
    -- about 0.4 s on an e-reader for a large cache, on every file-browser
    -- long-press and View Artifacts popup)
    local loaded = loadCache(document_path)
    local available = {}
    for _idx, key in ipairs(ARTIFACT_KEYS) do
        if key ~= exclude_key then
            local entry = ActionCache.get(document_path, key, loaded)
            if entry and entry.result then
                local name = ARTIFACT_NAMES[key] or key
                -- an imported story guide's view is listed as what it is (B840);
                -- its kind stays the X-Ray's, where a list groups by kind
                if key == ActionCache.XRAY_CACHE_KEY and ActionCache.isStoryGuide(entry) then
                    name = _("Story guide")
                end
                table.insert(available, {
                    name = name,
                    type_name = ARTIFACT_NAMES[key] or key,
                    key = key,
                    data = entry,
                    is_per_action = PER_ACTION_ARTIFACTS[key] or false,
                })
            end
        end
    end
    -- Archived X-Ray versions (#73): listed right under the X-Ray row. The
    -- X-Ray browser's own "other artifacts" list (exclude_key = _xray_cache)
    -- keeps its hamburger entry instead. Callers handle is_xray_versions_group
    -- by opening the checkpoint list (no data payload).
    -- ORPHAN SAFETY NET (2026-08-06, device report): the ring CAN outlive the
    -- live X-Ray — a rebuild archives and clears up front, so a cancelled or
    -- never-answered rebuild leaves archives with no X-Ray row to hang under,
    -- and they were unreachable from every surface until a new X-Ray existed.
    -- Archived work must never be strandable: with no live X-Ray the group is
    -- listed standalone (first, since nothing else X-Ray-ish is there).
    if exclude_key ~= "_xray_cache" then
        local xray_idx
        for i, art in ipairs(available) do
            if art.key == "_xray_cache" then
                xray_idx = i
                break
            end
        end
        -- Ring + ladder: the checkpoint list aggregates both, so the count does too
        local cp_count = ActionCache.getXrayCheckpointCount(document_path)
            + ActionCache.getXrayLadderCount(document_path)
        if cp_count > 0 then
            table.insert(available, xray_idx and (xray_idx + 1) or 1, {
                name = xray_idx and T(_("X-Ray Versions (%1)"), cp_count)
                    or T(_("Archived X-Ray Versions (%1)"), cp_count),
                type_name = xray_idx and _("X-Ray Versions") or _("Archived X-Ray Versions"),
                key = "_xray_versions",
                is_xray_versions_group = true,
                is_orphan = not xray_idx or nil,
            })
        end
    end
    -- Add section X-Ray entries as a group (no position-based promotion here;
    -- surfacing is done in the action popups themselves)
    local sections = ActionCache.getSectionXrays(document_path, loaded)
    if #sections > 0 then
        local count = #sections
        if exclude_key then
            for _idx, sec in ipairs(sections) do
                if sec.key == exclude_key then
                    count = count - 1
                    break
                end
            end
        end
        if count > 0 then
            table.insert(available, {
                name = string.format(_("View Section X-Rays (%d)"), count),
                type_name = ActionCache.SECTION_KIND_NAMES.xray,
                key = "_xray_sections",
                data = sections,
                is_section_xray_group = true,
                is_section_group = true,
                section_type = "xray",
                _excluded_section_key = exclude_key,
            })
        end
    end
    -- Add non-X-Ray section groups
    for _idx, sec_type in ipairs(ActionCache.SECTION_GROUP_ORDER) do
        local prefix = ActionCache.SECTION_PREFIXES[sec_type]
        if prefix then
            local type_sections = ActionCache.getSections(document_path, prefix, loaded)
            if #type_sections > 0 then
                local type_count = #type_sections
                if exclude_key then
                    for _idx2, sec in ipairs(type_sections) do
                        if sec.key == exclude_key then
                            type_count = type_count - 1
                            break
                        end
                    end
                end
                if type_count > 0 then
                    table.insert(available, {
                        name = string.format("%s (%d)", ActionCache.SECTION_GROUP_NAMES[sec_type] or sec_type, type_count),
                        type_name = ActionCache.SECTION_KIND_NAMES[sec_type] or sec_type,
                        key = "_" .. sec_type .. "_sections",
                        data = type_sections,
                        is_section_group = true,
                        section_type = sec_type,
                        _excluded_section_key = exclude_key,
                    })
                end
            end
        end
    end
    -- Add wiki entries group if any exist
    local wikis = ActionCache.getWikiEntries(document_path, loaded)
    if #wikis > 0 then
        table.insert(available, {
            name = string.format(_("AI Wiki Entries (%d)"), #wikis),
            type_name = _("AI Wiki Entries"),
            key = "_wiki_entries",
            data = wikis,
            is_wiki_group = true,
        })
    end
    return available
end

--- Get available artifacts + pinned artifacts for a document.
--- Combines cached artifacts from getAvailableArtifacts() with pinned artifacts from PinnedManager.
--- Pinned entries have is_pinned=true flag for caller to handle differently.
--- @param document_path string The document file path
--- @param exclude_key string|nil Optional artifact key to exclude
--- @param doc table|nil Document object — passed through to getAvailableArtifacts for section promotion
--- @param opts table|nil { image_books = ImageGenerator.booksWithImages() } read once by a caller
---   that walks many books (each call otherwise reads the images index again)
--- @return table Array of entries (cached + pinned)
function ActionCache.getAvailableArtifactsWithPinned(document_path, exclude_key, doc, opts)
    local artifacts = ActionCache.getAvailableArtifacts(document_path, exclude_key, doc)
    if not document_path then return artifacts end

    local ok, PinnedManager = pcall(require, "koassistant.artifacts.pinned_manager")
    if not ok or not PinnedManager then return artifacts end

    local pinned = PinnedManager.getPinnedForDocument(document_path)
    if #pinned > 0 then
        table.insert(artifacts, {
            name = string.format(_("Pinned Artifacts (%d)"), #pinned),
            type_name = _("Pinned Artifacts"),
            key = "_pinned_artifacts",
            data = pinned,
            is_pinned_group = true,
        })
    end

    -- Generated images for this book: every "View Artifacts" surface consumes
    -- this aggregation, so the row appears everywhere. Callers handle
    -- is_image_group by opening the gallery filtered (no data payload).
    local image_books = opts and opts.image_books
    if not image_books then
        local img_ok, ImageGenerator = pcall(require, "koassistant.images.image_generator")
        image_books = img_ok and ImageGenerator and ImageGenerator.booksWithImages() or {}
    end
    local img_info = image_books[document_path]
    if img_info and img_info.count > 0 then
        table.insert(artifacts, {
            name = T(_("Generated Images (%1)"), img_info.count),
            type_name = _("Generated Images"),
            key = "_generated_images",
            is_image_group = true,
            image_count = img_info.count,
        })
    end

    return artifacts
end

--- Get cached X-Ray (partial document analysis to reading position)
--- @param document_path string The document file path
--- @return table|nil entry { result, progress_decimal, timestamp, model, used_annotations, used_book_text } or nil
---   used_annotations: Whether annotations were included when building this cache.
---   used_book_text: Whether book text extraction was used. false = AI training data only.
---   Use these to determine what permissions are required to read the cache.
function ActionCache.getXrayCache(document_path)
    return ActionCache.get(document_path, ActionCache.XRAY_CACHE_KEY)
end

-- What a book's X-Ray matches changed (its live X-Ray written or deleted, a
-- name the reader added, renamed, set to capitals or left unmatched): main.lua
-- sets ActionCache.on_xray_edited, which redraws the open page's underlines
-- now instead of at the next page turn
local function notifyEdited(document_path)
    if type(ActionCache.on_xray_edited) == "function" then
        pcall(ActionCache.on_xray_edited, document_path)
    end
end

--- Save X-Ray to reusable cache
--- @param document_path string The document file path
--- @param result string The X-Ray text
--- @param progress_decimal number Progress as decimal (0.0-1.0)
--- @param metadata table Optional: { model = "model-name", used_highlights = true/false, used_annotations = true/false, used_book_text = true/false }
---   used_highlights: Track whether highlights were included when building this cache.
---   used_annotations: Track whether annotation notes were included when building this cache.
---   used_book_text: Track whether book text extraction was used. false = AI training data only.
---   When reading the cache, permissions are only required for data that was actually used.
--- @return boolean success
function ActionCache.setXrayCache(document_path, result, progress_decimal, metadata)
    local ok = ActionCache.set(document_path, ActionCache.XRAY_CACHE_KEY, result, progress_decimal, metadata)
    -- S4 (ref #90): every live X-Ray write reaches the group seeding hook —
    -- main.lua registers it; the seed run suppresses it for its own writes
    if ok and type(ActionCache.on_live_xray_written) == "function"
            and not ActionCache.suppress_write_hook then
        pcall(ActionCache.on_live_xray_written, document_path)
    end
    if ok then notifyEdited(document_path) end
    return ok
end

--- Get cached document analysis (full document deep analysis)
--- @param document_path string The document file path
--- @return table|nil entry { result, progress_decimal, timestamp, model, used_book_text } or nil
---   used_book_text: Whether book text extraction was used. false = AI training data only.
function ActionCache.getAnalyzeCache(document_path)
    return ActionCache.get(document_path, ActionCache.ANALYZE_CACHE_KEY)
end

--- Save document analysis to reusable cache
--- @param document_path string The document file path
--- @param result string The analysis text
--- @param progress_decimal number Progress (typically 1.0 for full document)
--- @param metadata table Optional: { model = "model-name", used_book_text = true/false }
--- @return boolean success
function ActionCache.setAnalyzeCache(document_path, result, progress_decimal, metadata)
    return ActionCache.set(document_path, ActionCache.ANALYZE_CACHE_KEY, result, progress_decimal, metadata)
end

--- Get cached document summary (full document summary)
--- @param document_path string The document file path
--- @return table|nil entry { result, progress_decimal, timestamp, model, used_book_text } or nil
---   used_book_text: Whether book text extraction was used. false = AI training data only.
function ActionCache.getSummaryCache(document_path)
    return ActionCache.get(document_path, ActionCache.SUMMARY_CACHE_KEY)
end

--- Save document summary to reusable cache
--- @param document_path string The document file path
--- @param result string The summary text
--- @param progress_decimal number Progress (typically 1.0 for full document)
--- @param metadata table Optional: { model = "model-name", used_book_text = true/false }
--- @return boolean success
function ActionCache.setSummaryCache(document_path, result, progress_decimal, metadata)
    return ActionCache.set(document_path, ActionCache.SUMMARY_CACHE_KEY, result, progress_decimal, metadata)
end

--- Clear X-Ray cache
--- @param document_path string The document file path
--- @return boolean success
function ActionCache.clearXrayCache(document_path)
    return ActionCache.clear(document_path, ActionCache.XRAY_CACHE_KEY)
end

--- Delete an X-Ray and everything derived from it — ONE place, so the three
--- delete surfaces (X-Ray browser, artifact viewer, cache popups) can never
--- drift apart on what "delete" means. Round 28 (maintainer decision after the
--- #90 round: "if you delete the currently promoted X-Ray, everything goes?"):
--- the archived VERSIONS are now the reader's choice — they are independent
--- work, they survive standalone in the artifact list ("Archived X-Ray
--- Versions (N)", the orphan safety net), and losing five of them to one tap
--- was the asymmetry the versions list itself never had.
--- The LADDER is never optional: a surviving prepared rung silently
--- RESURRECTS a deleted X-Ray through promotion.
--- @param document_path string The document file path
--- @param opts table|nil { keep_versions = true → the checkpoint ring survives,
---   keep_ladder = true → a restore, whose backup says itself which rungs there are }
--- @return boolean success
function ActionCache.deleteXray(document_path, opts)
    if not document_path then return false end
    opts = opts or {}
    ActionCache.clearXrayCache(document_path)
    -- X-Ray writes BOTH the doc-level key and the per-action entry; a
    -- doc-key-only clear leaves an entry background auto-update resurrects from
    ActionCache.clear(document_path, "xray")
    ActionCache.clearWikiEntries(document_path)
    if not opts.keep_ladder then ActionCache.clearXrayLadder(document_path) end
    if not opts.keep_versions then
        ActionCache.clearXrayCheckpoints(document_path)
    end
    notifyEdited(document_path)
    -- A build's X-Ray that still waited to be opened under Background tasks
    -- goes with it (its row's View would open nothing)
    local ok_bt, BackgroundTasks = pcall(require, "koassistant.ui.background_tasks")
    if ok_bt and type(BackgroundTasks) == "table" and BackgroundTasks.opened then
        BackgroundTasks.opened("xray", document_path)
    end
    return true
end

--- Clear document analysis cache
--- @param document_path string The document file path
--- @return boolean success
function ActionCache.clearAnalyzeCache(document_path)
    return ActionCache.clear(document_path, ActionCache.ANALYZE_CACHE_KEY)
end

--- Clear document summary cache
--- @param document_path string The document file path
--- @return boolean success
function ActionCache.clearSummaryCache(document_path)
    return ActionCache.clear(document_path, ActionCache.SUMMARY_CACHE_KEY)
end

-- Section X-Ray prefix for per-section X-Ray entries (stored in same cache file)
ActionCache.SECTION_XRAY_PREFIX = "_xray_section:"

-- Section prefixes for all section-capable action types
-- Maps action_id (or document cache type) to its section prefix
ActionCache.SECTION_PREFIXES = {
    xray = "_xray_section:",
    summary = "_summary_section:",
    analyze = "_analyze_section:",
    main_points = "main_points_section:",
    key_arguments = "key_arguments_section:",
    counterarguments = "counterarguments_section:",
    discussion_questions = "discussion_questions_section:",
    quiz = "quiz_section:",
    extract_insights = "extract_insights_section:",
    reading_guide = "reading_guide_section:",
}

-- The non-X-Ray section groups View Artifacts lists, in this order (every
-- SECTION_PREFIXES key but xray; tests/unit/test_artifact_keys.lua keeps them equal)
ActionCache.SECTION_GROUP_ORDER = { "summary", "analyze", "main_points", "key_arguments", "counterarguments",
    "discussion_questions", "quiz", "extract_insights", "reading_guide" }

-- Human-readable names for section group display (plural for group titles)
ActionCache.SECTION_GROUP_NAMES = {
    xray = _("View Section X-Rays"),
    summary = _("View Section Summaries"),
    analyze = _("View Section Analyses"),
    main_points = _("View Section Main Points"),
    key_arguments = _("View Section Key Arguments"),
    counterarguments = _("View Section Counterarguments"),
    discussion_questions = _("View Section Discussion Questions"),
    quiz = _("View Section Quizzes"),
    extract_insights = _("View Section Key Insights"),
    reading_guide = _("View Section Reading Guides"),
}

-- The section kinds' names without a count: the type_name of the section
-- group rows (Browse by type names a kind by it)
ActionCache.SECTION_KIND_NAMES = {
    xray = _("Section X-Rays"),
    summary = _("Section Summaries"),
    analyze = _("Section Analyses"),
    main_points = _("Section Main Points"),
    key_arguments = _("Section Key Arguments"),
    counterarguments = _("Section Counterarguments"),
    discussion_questions = _("Section Discussion Questions"),
    quiz = _("Section Quizzes"),
    extract_insights = _("Section Key Insights"),
    reading_guide = _("Section Reading Guides"),
}

-- Singular type labels for individual section viewer titles
ActionCache.SECTION_TYPE_LABELS = {
    xray = _("X-Ray"),
    summary = _("Summary"),
    analyze = _("Analysis"),
    main_points = _("Main Points"),
    key_arguments = _("Key Arguments"),
    counterarguments = _("Counterarguments"),
    discussion_questions = _("Discussion Questions"),
    quiz = _("Quiz"),
    extract_insights = _("Key Insights"),
    reading_guide = _("Reading Guide"),
}

-- Wiki entry prefix for per-item encyclopedia entries (stored in same cache file)
ActionCache.WIKI_PREFIX = "_wiki:"

--- Clear all wiki entries for a document
--- @param document_path string The document file path
--- @return boolean success
function ActionCache.clearWikiEntries(document_path)
    local cache = loadCache(document_path)
    local found = false
    local prefix_len = #ActionCache.WIKI_PREFIX
    for key, _v in pairs(cache) do
        if type(key) == "string" and key:sub(1, prefix_len) == ActionCache.WIKI_PREFIX then
            cache[key] = nil
            found = true
        end
    end
    if found then
        return saveCache(document_path, cache)
    end
    return true
end

--- Get a wiki entry for a specific item
--- @param document_path string The document file path
--- @param category_key string The X-Ray category (e.g., "characters")
--- @param item_name string The item name
--- @param data table|nil The X-Ray the item is an entry of, and
--- @param item table|nil the entry: with none under its name, the newest one made
---   under a main name it had before (XrayParser.ownersOf, B579)
--- @return table|nil cached entry, string|nil the name it is kept under
function ActionCache.getWikiEntry(document_path, category_key, item_name, data, item)
    local cache = loadCache(document_path)
    local function under(name)
        return ActionCache.get(document_path, ActionCache.WIKI_PREFIX .. category_key .. ":" .. name, cache)
    end
    local wiki = under(item_name)
    if wiki then return wiki, item_name end
    if not (data and item) then return nil end
    local kept = {}
    for _idx, w in ipairs(ActionCache.getWikiEntries(document_path, cache)) do
        if w.category_key == category_key then kept[w.item_name] = true end
    end
    local kept_as
    for _idx, name in ipairs(require("koassistant.xray.xray_parser").ownersOf(data, kept)[item] or {}) do
        local w = under(name)
        if not wiki or (w.timestamp or 0) > (wiki.timestamp or 0) then wiki, kept_as = w, name end
    end
    return wiki, kept_as
end

--- Save a wiki entry for a specific item
--- @param document_path string The document file path
--- @param category_key string The X-Ray category
--- @param item_name string The item name
--- @param result string The wiki text
--- @param metadata table Optional: { model, used_reasoning, web_search_used }
--- @return boolean success
function ActionCache.setWikiEntry(document_path, category_key, item_name, result, metadata)
    return ActionCache.set(document_path, ActionCache.WIKI_PREFIX .. category_key .. ":" .. item_name, result, nil, metadata)
end

--- Clear a single wiki entry
--- @param document_path string The document file path
--- @param category_key string The X-Ray category
--- @param item_name string The item name
--- @return boolean success
function ActionCache.clearWikiEntry(document_path, category_key, item_name)
    return ActionCache.clear(document_path, ActionCache.WIKI_PREFIX .. category_key .. ":" .. item_name)
end

--- Get all wiki entries for a document, sorted alphabetically by item name.
--- @param document_path string The document file path
--- @param loaded table|nil the book's cache already loaded (a listing parses it once, B491)
--- @return table Array of { key, label, category_key, item_name, data }
function ActionCache.getWikiEntries(document_path, loaded)
    if not document_path then return {} end
    local cache = loaded or loadCache(document_path)
    local entries = {}
    local prefix = ActionCache.WIKI_PREFIX
    local prefix_len = #prefix
    for key, entry in pairs(cache) do
        if type(key) == "string" and key:sub(1, prefix_len) == prefix
           and type(entry) == "table" and entry.version == CACHE_VERSION and entry.result then
            -- Key format: _wiki:category_key:item_name
            local rest = key:sub(prefix_len + 1)
            local cat_key, item_name = rest:match("^([^:]+):(.+)$")
            table.insert(entries, {
                key = key,
                label = item_name or rest,
                category_key = cat_key or "",
                item_name = item_name or rest,
                data = entry,
            })
        end
    end
    table.sort(entries, function(a, b)
        return (a.label or "") < (b.label or "")
    end)
    return entries
end

-- Reserved key inside koassistant_user_aliases.lua holding the entity
-- never-merge pair list (xray_ecosystem_plan.md §6 slice 4):
-- { { "Name A", "Name B" }, ... }. Same "user curation survives regeneration"
-- contract as the alias entries — consulted by the duplicate scan and injected
-- into the section-merge prompts. get/setUserAliases carry it through the
-- normal get→modify→set round-trips untouched.
ActionCache.NEVER_MERGE_KEY = "__never_merge"
-- Reserved key holding pairs the post-update dedup ask has ALREADY offered
-- (round 18): same array-of-pairs shape as never-merge. One ask per pair,
-- ever — dismissing the ask is an answer; the manual scan stays available.
ActionCache.DEDUP_OFFERED_KEY = "__dedup_offered"
-- Reserved key holding carried entries the reader REMOVED from the carried
-- list (S4, ref #90): a plain array of names. A removed entry must not come
-- back through the automatic seed or a checkpoint install; adding it by hand
-- again clears the record. Same sidecar as the alias edits, so it survives
-- installs and rebuilds.
ActionCache.REMOVED_STUBS_KEY = "__dormant_removed"
-- Reserved key holding carried entries the reader ADDED to this book's X-Ray
-- by hand ("Add as a new entry", B400): a plain array of names. A checkpoint
-- install or a rebuild replaces the entries with what the model built from
-- the text, which parks a hand-added entry on the carried list again; this
-- record puts it back (XrayParser.keepPromoted). "Move back to carried list"
-- clears it.
ActionCache.PROMOTED_STUBS_KEY = "__dormant_promoted"

--- Get path to user aliases file for a document
--- @param document_path string The document file path
--- @return string|nil path Full path, or nil if not applicable
function ActionCache.getUserAliasesPath(document_path)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__LIBRARY_CHATS__" then
        return nil
    end
    local sidecar_dir = DocSettings:getSidecarDir(document_path)
    return sidecar_dir .. "/koassistant_user_aliases.lua"
end

--- Load user-defined search term edits for X-Ray items
--- Format: { [item_name] = { add = { ... }, ignore = { ... } } }
--- Backward compatible with old format { [item_name] = { "alias1", "alias2" } }
--- @param document_path string The document file path
--- @param copy string|nil read this copy of the file instead
--- @return table aliases Mapping of item name → { add = {...}, ignore = {...} }
function ActionCache.getUserAliases(document_path, copy)
    local path = copy or ActionCache.getUserAliasesPath(document_path)
    if not path then return {} end

    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        -- Try alternate storage mode locations (lazy migration on mode switch)
        if not migrateSidecarIfNeeded(document_path, path, "koassistant_user_aliases.lua") then
            return {}
        end
    end

    local ok, data = pcall(dofile, path)
    if not ok or type(data) ~= "table" then
        logger.warn("KOAssistant ActionCache: Failed to load user aliases:", path)
        return {}
    end

    -- Normalize: old format { [name] = { "a", "b" } } → { [name] = { add = { "a", "b" } } }
    -- (never the reserved pair-list keys — their values are arrays of PAIRS,
    -- and wrapping them as add-tables would crash the serializer on save)
    for name, entry in pairs(data) do
        if name ~= ActionCache.NEVER_MERGE_KEY
            and name ~= ActionCache.DEDUP_OFFERED_KEY
            and name ~= ActionCache.REMOVED_STUBS_KEY
            and name ~= ActionCache.PROMOTED_STUBS_KEY
            and type(entry) == "table" and not entry.add and not entry.ignore
            and not entry.ai_name and not entry.typed and not entry.case then
            -- Old format: plain array of strings
            data[name] = { add = entry }
        end
    end
    return data
end

--- Save user-defined search term edits for X-Ray items
--- @param document_path string The document file path
--- @param aliases_table table Mapping of item name → { add = {...}, ignore = {...} }
--- @return boolean success Whether save succeeded
function ActionCache.setUserAliases(document_path, aliases_table)
    local path = ActionCache.getUserAliasesPath(document_path)
    if not path then return false end
    -- the automatic capitals ride the matchers' copy only (matchOverlay)
    aliases_table[require("koassistant.xray.xray_parser").AUTO_CAPS_KEY] = nil

    -- Remove entries with no content (the reserved pair-list keys hold
    -- arrays of pairs, not add/ignore lists — judged on their own emptiness)
    for name, entry in pairs(aliases_table) do
        if type(entry) ~= "table" then
            aliases_table[name] = nil
        elseif name == ActionCache.NEVER_MERGE_KEY
            or name == ActionCache.DEDUP_OFFERED_KEY
            or name == ActionCache.REMOVED_STUBS_KEY
            or name == ActionCache.PROMOTED_STUBS_KEY then
            if #entry == 0 then
                aliases_table[name] = nil
            end
        else
            local add = entry.add or {}
            local ignore = entry.ignore or {}
            local typed = entry.typed or {}
            local renamed = type(entry.ai_name) == "string" and entry.ai_name ~= ""
            local cased = type(entry.case) == "table" and next(entry.case) ~= nil
            if #add == 0 and #ignore == 0 and #typed == 0 and not renamed and not cased then
                aliases_table[name] = nil
            end
        end
    end

    -- If nothing left, remove the file
    if not next(aliases_table) then
        os.remove(path)
        noteWritten(document_path)
        notifyEdited(document_path)
        return true
    end

    -- Ensure sidecar directory exists
    local util = require("util")
    local dir = path:match("(.*/)")
    if dir then
        util.makePath(dir)
    end

    -- a temp file renamed over the old one, as saveCache does: a write a
    -- full card cuts short never tears the reader's names (the sweep of 2026-11-06)
    local tmp = path .. ".tmp"
    local file, err = io.open(tmp, "w")
    if not file then
        logger.err("KOAssistant ActionCache: Failed to open user aliases file for writing:", err)
        return false
    end

    local function write_array(f, arr)
        if not arr or #arr == 0 then
            f:write("{}")
            return
        end
        f:write("{ ")
        for i, val in ipairs(arr) do
            f:write(string.format("%q", val))
            if i < #arr then f:write(", ") end
        end
        f:write(" }")
    end

    file:write("return {\n")
    for _ri, rkey in ipairs({ ActionCache.NEVER_MERGE_KEY, ActionCache.DEDUP_OFFERED_KEY }) do
        local pair_list = aliases_table[rkey]
        if type(pair_list) == "table" and #pair_list > 0 then
            file:write(string.format("    [%q] = {", rkey))
            for _idx, pair in ipairs(pair_list) do
                if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string" then
                    file:write(string.format(" { %q, %q%s },", pair[1], pair[2],
                        pair.entries == true and ", entries = true" or ""))
                end
            end
            file:write(" },\n")
        end
    end
    for _ri, rkey in ipairs({ ActionCache.REMOVED_STUBS_KEY, ActionCache.PROMOTED_STUBS_KEY }) do
        local names = aliases_table[rkey]
        if type(names) == "table" and #names > 0 then
            file:write(string.format("    [%q] = ", rkey))
            write_array(file, names)
            file:write(",\n")
        end
    end
    for item_name, entry in pairs(aliases_table) do
        if item_name ~= ActionCache.NEVER_MERGE_KEY
            and item_name ~= ActionCache.DEDUP_OFFERED_KEY
            and item_name ~= ActionCache.REMOVED_STUBS_KEY
            and item_name ~= ActionCache.PROMOTED_STUBS_KEY then
            file:write(string.format("    [%q] = { add = ", item_name))
            write_array(file, entry.add)
            if entry.ignore and #entry.ignore > 0 then
                file:write(", ignore = ")
                write_array(file, entry.ignore)
            end
            -- B533's rename record: the AI's name, the reader's typed names
            if type(entry.ai_name) == "string" and entry.ai_name ~= "" then
                file:write(string.format(", ai_name = %q", entry.ai_name))
                -- (another entry has that name too)
                if entry.ai_shared then file:write(", ai_shared = true") end
            end
            if type(entry.typed) == "table" and #entry.typed > 0 then
                file:write(", typed = ")
                write_array(file, entry.typed)
            end
            -- B533 S2/S3: the reader's capitals per name ("capitals", or
            -- "any", which keeps the automatic rule off the name)
            if type(entry.case) == "table" and next(entry.case) then
                local terms = {}
                for term, how in pairs(entry.case) do
                    if type(term) == "string" and (how == "capitals" or how == "any") then
                        terms[#terms + 1] = term
                    end
                end
                table.sort(terms)
                if #terms > 0 then
                    file:write(", case = {")
                    for _ti, term in ipairs(terms) do
                        file:write(string.format(" [%q] = %q,", term, entry.case[term]))
                    end
                    file:write(" }")
                end
            end
            file:write(" },\n")
        end
    end
    file:write("}\n")
    local closed, close_err = file:close()
    local moved, move_err
    if closed then moved, move_err = os.rename(tmp, path) end
    if not moved then
        os.remove(tmp)
        logger.warn("KOAssistant ActionCache: user aliases not saved for", document_path, ":",
            tostring(close_err or move_err))
        return false
    end

    logger.dbg("KOAssistant ActionCache: Saved user aliases for", document_path)
    noteWritten(document_path)
    notifyEdited(document_path)
    return true
end

-- path -> { key, set, sig }: the automatic capitals, per the files they read
local auto_caps_memo = {}

local function fileKey(path)
    local attr = path and lfs.attributes(path)
    return attr and (tostring(attr.modification) .. ":" .. tostring(attr.size)) or "-"
end

--- The stored layouts of the name index this book is judged on: those of
--- the book file as it is now (XrayIndex.currentLayouts, which read the same
--- text), newest first; each name is judged on the first holding all its
--- forms (XrayIndex.layoutHolding), since new forms are stored in the layout
--- in use only (B597: the layout with the most forms could lack a name
--- indexed after a font change). Empty until the index has the book.
local function judgedLayouts(document_path)
    return require("koassistant.xray.xray_index").currentLayouts(document_path)
end

--- The book's live X-Ray parsed with the reader's overlay merged, or nil
--- (none, prose, an error).
local function parsedLive(document_path)
    local entry = ActionCache.getXrayCache(document_path)
    if not (entry and type(entry.result) == "string" and entry.source_mode ~= "ai_knowledge") then return nil end
    local XrayParser = require("koassistant.xray.xray_parser")
    local data = XrayParser.isJSON(entry.result) and XrayParser.parse(entry.result)
    if type(data) ~= "table" or data.error then return nil end
    XrayParser.mergeUserAliases(data, ActionCache.getUserAliases(document_path))
    return data, entry
end

--- The names this book's own usage sets to capitals only (B533 S3, the
--- automatic default; XrayIndex.autoCaps over the stored layouts of the book
--- file as it is now, which read the same text, each name on the first
--- holding its forms: judgedLayouts), memoized on the name index, the X-Ray, the ladder, the
--- reader's overlay and the book file. Empty until the index has the
--- book: every name then matches any case, as before. The upcoming entities
--- are judged too (#120: an entry known from the next checkpoint only, marked
--- and matched while the install waits, "Lady" matching "my lady"): the
--- newest built checkpoint ahead of the live X-Ray, which holds every earlier
--- checkpoint's names, parsed once, the names judged already skipped.
--- @param document_path string
--- @param parsed table|nil the book's X-Ray already parsed with the reader's
---   overlay merged (parsedXrayFor's), read instead of parsing it again
--- @return table { [name lowered] = true }, string sig (the names, for memo keys)
function ActionCache.autoCaps(document_path, parsed)
    if not document_path then return {}, "" end
    local XrayIndex = require("koassistant.xray.xray_index")
    local key = fileKey(XrayIndex.path(document_path)) .. "|" .. fileKey(ActionCache.getPath(document_path))
        .. "|" .. fileKey(ActionCache.getUserAliasesPath(document_path)) .. "|" .. fileKey(document_path)
        .. "|" .. fileKey(ActionCache.getXrayLadderPath(document_path))
    local memo = auto_caps_memo[document_path]
    if memo and memo.key == key then return memo.set, memo.sig end
    local set = {}
    local layouts = judgedLayouts(document_path)
    if #layouts > 0 then
        local judged = {}
        local function judge(data)
            for n in pairs(XrayIndex.autoCaps(layouts, data, judged)) do set[n] = true end
        end
        local live_p = 0
        if type(parsed) == "table" then
            judge(parsed)
            local entry = ActionCache.getXrayCache(document_path)
            live_p = entry and (entry.full_document and 1.0 or tonumber(entry.progress_decimal)) or 0
        else
            local data, entry = parsedLive(document_path)
            if data then
                judge(data)
                live_p = entry.full_document and 1.0 or tonumber(entry.progress_decimal) or 0
            end
        end
        -- the newest built checkpoint past the live X-Ray (the one the peek
        -- reads lies between them and its names are in it)
        local XrayAuto = require("koassistant.xray.xray_auto")
        local newest, newest_p
        for _idx, rung in ipairs(ActionCache.getXrayLadder(document_path)) do
            local p = rung.full_document and 1.0 or tonumber(rung.progress_decimal)
            if p and type(rung.result) == "string" and not rung.intro
                    and p > live_p + XrayAuto.LADDER_TOLERANCE and (not newest_p or p > newest_p) then
                newest, newest_p = rung, p
            end
        end
        if newest then
            local XrayParser = require("koassistant.xray.xray_parser")
            local data = XrayParser.isJSON(newest.result) and XrayParser.parse(newest.result)
            if type(data) == "table" and not data.error then
                XrayParser.mergeUserAliases(data, ActionCache.getUserAliases(document_path))
                judge(data)
            end
        end
    end
    local names = {}
    for n in pairs(set) do names[#names + 1] = n end
    table.sort(names)
    local sig = table.concat(names, "\0")
    auto_caps_memo[document_path] = { key = key, set = set, sig = sig }
    return set, sig
end

--- How the book writes one name, for the names screen (#120): P, the
--- occurrences mid-sentence with every capital the name requires, and L,
--- those with none of them (XrayIndex.capsEvidence, the automatic rule's
--- own counts). nil until the index has the book and this name's forms.
--- @param document_path string
--- @param name string the name as written
--- @param data table|nil the parsed X-Ray the entry belongs to (its other
---   entries' longer names leave the count, as the rule does)
--- @param entry table|nil the entry
--- @return number|nil P, number L
function ActionCache.capsCounts(document_path, name, data, entry)
    if not (document_path and type(name) == "string" and name ~= "") then return nil end
    local XrayIndex = require("koassistant.xray.xray_index")
    local XrayParser = require("koassistant.xray.xray_parser")
    local set = XrayParser.matchTermSet({ name = name, _caps = { [name:lower()] = true } })
    if not (set and set.caps) then return nil end
    local layout = XrayIndex.layoutHolding(judgedLayouts(document_path), set.all)
    if not layout then return nil end
    local handles = type(data) == "table" and entry and XrayParser.containingMatchHandles(data, entry) or nil
    return XrayIndex.capsEvidence(layout, set, handles)
end

--- The reader's overlay as the matchers read it (B533 S3): the stored records
--- (getUserAliases) and, under XrayParser.AUTO_CAPS_KEY, the automatic
--- capitals, for XrayParser.mergeUserAliases. A copy for reading: what the
--- names screen edits and saves is getUserAliases'.
--- @param document_path string
--- @return table overlay, string sig (autoCaps' names)
function ActionCache.matchOverlay(document_path)
    local out = {}
    for k, v in pairs(ActionCache.getUserAliases(document_path)) do out[k] = v end
    local auto, sig = ActionCache.autoCaps(document_path)
    if next(auto) then out[require("koassistant.xray.xray_parser").AUTO_CAPS_KEY] = auto end
    return out, sig
end

--- A reserved name list of the aliases sidecar as a lowercased-name set; the
--- value is the stored spelling.
local function nameListSet(document_path, key)
    local set = {}
    local raw = ActionCache.getUserAliases(document_path)[key]
    if type(raw) == "table" then
        -- Names stored before the separator repair keep matching (#90)
        local repair = require("koassistant.xray.xray_parser").repairName
        for _idx, n in ipairs(raw) do
            if type(n) == "string" and n ~= "" then
                local fixed = repair(n)
                set[fixed:lower()] = fixed
            end
        end
    end
    return set
end

local function nameListAdd(document_path, key, name)
    if type(name) ~= "string" or name == "" then return false end
    local all = ActionCache.getUserAliases(document_path)
    local list = all[key]
    if type(list) ~= "table" then list = {} end
    for _idx, n in ipairs(list) do
        if type(n) == "string" and n:lower() == name:lower() then return true end
    end
    list[#list + 1] = name
    all[key] = list
    return ActionCache.setUserAliases(document_path, all)
end

local function nameListClear(document_path, key, name)
    if type(name) ~= "string" or name == "" then return false end
    local all = ActionCache.getUserAliases(document_path)
    local list = all[key]
    if type(list) ~= "table" then return true end
    local kept, changed = {}, false
    for _idx, n in ipairs(list) do
        if type(n) == "string" and n:lower() == name:lower() then
            changed = true
        else
            kept[#kept + 1] = n
        end
    end
    if not changed then return true end
    all[key] = kept
    return ActionCache.setUserAliases(document_path, all)
end

--- Carried entries the reader removed (S4 tombstones): lowercased-name set.
--- @param document_path string
--- @return table set
function ActionCache.getRemovedStubs(document_path)
    return nameListSet(document_path, ActionCache.REMOVED_STUBS_KEY)
end

--- Remember a removed carried entry (the browser's Remove).
function ActionCache.addRemovedStub(document_path, name)
    return nameListAdd(document_path, ActionCache.REMOVED_STUBS_KEY, name)
end

--- Forget a removal (the reader added the entry by hand again).
function ActionCache.clearRemovedStub(document_path, name)
    return nameListClear(document_path, ActionCache.REMOVED_STUBS_KEY, name)
end

--- Carried entries the reader added to this book's X-Ray by hand (B400):
--- lowercased name -> the stored spelling.
--- @param document_path string
--- @return table set
function ActionCache.getPromotedStubs(document_path)
    return nameListSet(document_path, ActionCache.PROMOTED_STUBS_KEY)
end

--- Remember a hand-added entry (the carried page's "Add as a new entry").
function ActionCache.addPromotedStub(document_path, name)
    return nameListAdd(document_path, ActionCache.PROMOTED_STUBS_KEY, name)
end

--- Forget it (the entry page's "Move back to carried list").
function ActionCache.clearPromotedStub(document_path, name)
    return nameListClear(document_path, ActionCache.PROMOTED_STUBS_KEY, name)
end

--- Validated pair list from a reserved pair-list key. Pure.
local function pairListFrom(aliases_table, key)
    local raw = type(aliases_table) == "table" and aliases_table[key]
    local list = {}
    if type(raw) == "table" then
        for _idx, pair in ipairs(raw) do
            if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string" then
                list[#list + 1] = { pair[1], pair[2], entries = pair.entries == true or nil }
            end
        end
    end
    return list
end

--- Validated never-merge pair list from an already-loaded aliases table
--- (callers holding a getUserAliases result skip a second file read). Pure.
--- @param aliases_table table getUserAliases output
--- @return table pairs Array of { name_a, name_b, entries = true: said of two
---   entries of this book (addNeverMergePair) }
function ActionCache.neverMergePairsFrom(aliases_table)
    return pairListFrom(aliases_table, ActionCache.NEVER_MERGE_KEY)
end

--- The names the READER gave each entry, by the main name it had then (both
--- lowercased; whose they are now: XrayParser.ownersOf): the names they added
--- (the duplicate review's folded-in names land there too), the names they
--- typed, and the AI's name an entry was renamed away from. The update's merge
--- folds an incoming entry that carries one of these into that entry; a name
--- only the model listed as an alias folds nothing (B732). Pure.
--- @param aliases_table table getUserAliases output
--- @return table names { [main_name_lower] = { [name_lower] = true } }
function ActionCache.readerNamesFrom(aliases_table)
    local names = {}
    for main, rec in pairs(type(aliases_table) == "table" and aliases_table or {}) do
        if type(main) == "string" and main:sub(1, 2) ~= "__" and type(rec) == "table" then
            local set, any = {}, false
            for _idx, list_key in ipairs({ "add", "typed" }) do
                for _i, name in ipairs(type(rec[list_key]) == "table" and rec[list_key] or {}) do
                    if type(name) == "string" and name ~= "" then
                        set[name:lower()] = true
                        any = true
                    end
                end
            end
            if type(rec.ai_name) == "string" and rec.ai_name ~= "" then
                set[rec.ai_name:lower()] = true
                any = true
            end
            if any then names[main:lower()] = set end
        end
    end
    return names
end

--- The entries the READER renamed, by the name they gave (lowercased): an
--- update never renames one of them, and of two entries that turn out to be one
--- it is the one that stays. Pure.
--- @param aliases_table table getUserAliases output
--- @return table names { [main_name_lower] = true }
function ActionCache.readerNamedFrom(aliases_table)
    local names = {}
    for main, rec in pairs(type(aliases_table) == "table" and aliases_table or {}) do
        if type(main) == "string" and main:sub(1, 2) ~= "__" and type(rec) == "table"
                and type(rec.ai_name) == "string" and rec.ai_name ~= "" then
            names[main:lower()] = true
        end
    end
    return names
end

--- What the reading-along update's merge takes from the reader's own file:
--- the pairs never to merge, and the rule that an alias-only match needs the
--- update's own bridge or the reader's name (B732); and the file itself, for
--- the titles that hold after it (XrayParser.keepRenames). One read of the file.
--- @param document_path string
--- @return table opts for XrayParser.merge, and for XrayUpdate.merge (`reader`)
function ActionCache.updateMergeOptions(document_path)
    local all = ActionCache.getUserAliases(document_path)
    return {
        never_pairs = ActionCache.neverMergePairsFrom(all),
        alias_needs_bridge = true,
        reader_names = ActionCache.readerNamesFrom(all),
        reader_named = ActionCache.readerNamedFrom(all),
        records = all,
    }
end

--- Already-offered dedup-ask pairs (round 18). Pure.
--- @param aliases_table table getUserAliases output
--- @return table pairs Array of { name_a, name_b }
function ActionCache.dedupOfferedPairsFrom(aliases_table)
    return pairListFrom(aliases_table, ActionCache.DEDUP_OFFERED_KEY)
end

--- Record dedup-ask pairs as offered (batch; order/case-insensitive dedupe).
--- @param document_path string
--- @param new_pairs table Array of { name_a, name_b }
--- @return boolean success
function ActionCache.addDedupOfferedPairs(document_path, new_pairs)
    if type(new_pairs) ~= "table" or #new_pairs == 0 then return false end
    local all = ActionCache.getUserAliases(document_path)
    local list = all[ActionCache.DEDUP_OFFERED_KEY]
    if type(list) ~= "table" then
        list = {}
        all[ActionCache.DEDUP_OFFERED_KEY] = list
    end
    local seen = {}
    for _idx, pair in ipairs(list) do
        if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string" then
            local a, b = pair[1]:lower(), pair[2]:lower()
            if a > b then a, b = b, a end
            seen[a .. "\0" .. b] = true
        end
    end
    local added = false
    for _idx, pair in ipairs(new_pairs) do
        if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string"
            and pair[1] ~= "" and pair[2] ~= "" then
            local a, b = pair[1]:lower(), pair[2]:lower()
            if a > b then a, b = b, a end
            local key = a .. "\0" .. b
            if not seen[key] then
                seen[key] = true
                list[#list + 1] = { pair[1], pair[2] }
                added = true
            end
        end
    end
    if not added then return true end
    return ActionCache.setUserAliases(document_path, all)
end

--- Change what the reader set about an entry's names, and save it. THE writer
--- of these records. An entry may have more than one, under the main names it
--- had (B579); each is changed alike, so nothing taken back in one holds on in
--- another. A first one is made under its main name.
--- @param document_path string
--- @param item table|nil The entry as a view holds it (`_records`: under which
---   names its records are kept, XrayParser.mergeUserAliases; a first one is
---   noted there too)
--- @param item_name string its main name
--- @param edit function(rec) changes one record (its `add` and `ignore` are lists)
--- @return boolean success
function ActionCache.editNameRecords(document_path, item, item_name, edit)
    local all = ActionCache.getUserAliases(document_path)
    local kept_as = item and item._records
    if not kept_as then
        kept_as = { item_name }
        for name in pairs(all) do
            if type(name) == "string" and name:sub(1, 2) ~= "__" and name:lower() == item_name:lower() then
                kept_as[1] = name
                break
            end
        end
    end
    for _idx, name in ipairs(kept_as) do
        local rec = type(all[name]) == "table" and all[name] or {}
        rec.add, rec.ignore = rec.add or {}, rec.ignore or {}
        edit(rec)
        all[name] = rec
    end
    if item then item._records = kept_as end
    return ActionCache.setUserAliases(document_path, all)
end

--- Add one name of the reader's to an entry ("Add a name…", "Add as alias
--- of…", ref #63). One that was set to not matched is matched again: an
--- explicit add outranks an old ignore.
--- @param document_path string The document file path
--- @param item_name string The entry's main name
--- @param alias string The alias to add
--- @param item table|nil The entry as a view holds it (editNameRecords)
--- @return boolean success
function ActionCache.addUserAlias(document_path, item_name, alias, item)
    if type(item_name) ~= "string" or item_name == ""
        or type(alias) ~= "string" or alias == "" then
        return false
    end
    local alias_lower = alias:lower()
    return ActionCache.editNameRecords(document_path, item, item_name, function(rec)
        for i = #rec.ignore, 1, -1 do
            if rec.ignore[i]:lower() == alias_lower then table.remove(rec.ignore, i) end
        end
        for _idx, a in ipairs(rec.add) do
            if a:lower() == alias_lower then return end
        end
        table.insert(rec.add, alias)
    end)
end

--- Load the entity never-merge pair list (validated copy).
--- @param document_path string The document file path
--- @return table pairs Array of { name_a, name_b }
function ActionCache.getNeverMergePairs(document_path)
    return ActionCache.neverMergePairsFrom(ActionCache.getUserAliases(document_path))
end

--- Re-key the name-keyed side stores after an entry rename (Manage ▸ Rename,
--- 2026-08-09): the AI Wiki entry, the user search-terms record, and
--- never-merge pairs. The artifact itself is renamed by XrayParser.renameItem;
--- this moves everything keyed by the old main-name string so nothing orphans.
--- @param document_path string The document file path
--- @param category_key string The entry's X-Ray category
--- @param old_name string Previous main name
--- @param new_name string New main name
--- @param shared boolean|nil Another entry still bears the old name: what is
---   kept under it stays with that one, and the new name gets a copy
function ActionCache.renameEntityKeys(document_path, category_key, old_name, new_name, shared)
    if type(old_name) ~= "string" or type(new_name) ~= "string"
        or old_name == "" or new_name == "" or old_name == new_name then
        return
    end
    -- Wiki entry rides to the new key (a re-key is a rewrite; timestamp moves)
    local wiki = ActionCache.getWikiEntry(document_path, category_key, old_name)
    if wiki and wiki.result then
        ActionCache.setWikiEntry(document_path, category_key, new_name, wiki.result, wiki)
        if not shared then ActionCache.clearWikiEntry(document_path, category_key, old_name) end
    end
    local all = ActionCache.getUserAliases(document_path)
    local dirty = false
    -- Search-terms record moves under the new name (merged if one exists)
    local old_rec = all[old_name]
    if type(old_rec) == "table" then
        local new_rec = all[new_name]
        if type(new_rec) == "table" then
            if not new_rec.ai_name then
                new_rec.ai_name, new_rec.ai_shared = old_rec.ai_name, old_rec.ai_shared
            end
            require("koassistant.xray.xray_parser").foldRecord(new_rec, old_rec)
        else
            all[new_name] = old_rec
        end
        if not shared then all[old_name] = nil end
        dirty = true
    end
    -- Never-merge pairs follow the rename, save one of this name twice: it is
    -- the name the two had (XrayParser.neverPairsNow)
    local pairs_list = all[ActionCache.NEVER_MERGE_KEY]
    if type(pairs_list) == "table" then
        local lk = old_name:lower()
        local copies = {}
        for _idx, pair in ipairs(pairs_list) do
            if type(pair) == "table" and not (type(pair[1]) == "string" and pair[1]:lower() == lk
                    and type(pair[2]) == "string" and pair[2]:lower() == lk) then
                local to = shared and { pair[1], pair[2], entries = pair.entries } or pair
                local hit = false
                for side = 1, 2 do
                    if type(to[side]) == "string" and to[side]:lower() == lk then
                        to[side] = new_name
                        hit = true
                    end
                end
                if hit then
                    dirty = true
                    if shared then copies[#copies + 1] = to end
                end
            end
        end
        for _idx, pair in ipairs(copies) do pairs_list[#pairs_list + 1] = pair end
    end
    -- A hand-added entry keeps its mark under the new name (B400)
    local kept_names = all[ActionCache.PROMOTED_STUBS_KEY]
    if type(kept_names) == "table" then
        local lk = old_name:lower()
        for i = 1, #kept_names do
            local n = kept_names[i]
            if type(n) == "string" and n:lower() == lk then
                kept_names[shared and #kept_names + 1 or i] = new_name
                dirty = true
            end
        end
    end
    if dirty then
        ActionCache.setUserAliases(document_path, all)
    end
end

--- Record a pair of entity names as never-merge (order/case-insensitive dedup).
--- @param of_entries boolean|nil Said of two entries of this book (the duplicate
---   review), not of a carried row: when the two have one name, a carried row
---   of the name still comes back to its entry
--- @return boolean success
function ActionCache.addNeverMergePair(document_path, name_a, name_b, of_entries)
    if type(name_a) ~= "string" or type(name_b) ~= "string"
        or name_a == "" or name_b == "" then
        return false
    end
    local all = ActionCache.getUserAliases(document_path)
    local list = all[ActionCache.NEVER_MERGE_KEY]
    if type(list) ~= "table" then
        list = {}
        all[ActionCache.NEVER_MERGE_KEY] = list
    end
    local ka, kb = name_a:lower(), name_b:lower()
    for _idx, pair in ipairs(list) do
        if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string" then
            local pa, pb = pair[1]:lower(), pair[2]:lower()
            if (pa == ka and pb == kb) or (pa == kb and pb == ka) then
                if of_entries or not pair.entries then return true end
                pair.entries = nil
                return ActionCache.setUserAliases(document_path, all)
            end
        end
    end
    list[#list + 1] = { name_a, name_b, entries = of_entries or nil }
    return ActionCache.setUserAliases(document_path, all)
end

--- Remove a never-merge pair (order/case-insensitive match).
--- @return boolean success
function ActionCache.removeNeverMergePair(document_path, name_a, name_b)
    if type(name_a) ~= "string" or type(name_b) ~= "string" then return false end
    local all = ActionCache.getUserAliases(document_path)
    local list = all[ActionCache.NEVER_MERGE_KEY]
    if type(list) ~= "table" then return true end
    local ka, kb = name_a:lower(), name_b:lower()
    local removed = false
    for i = #list, 1, -1 do
        local pair = list[i]
        if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string" then
            local pa, pb = pair[1]:lower(), pair[2]:lower()
            if (pa == ka and pb == kb) or (pa == kb and pb == ka) then
                table.remove(list, i)
                removed = true
            end
        end
    end
    if not removed then return true end
    return ActionCache.setUserAliases(document_path, all)
end

--- The stored pairs that keep two things of an X-Ray apart, whatever the two
--- were called when the reader said Never (B580): read before the reader
--- joins them by hand after all (a link, a merge of two entries), and taken
--- off once that is on disk, or the next write would part them again.
--- @param data table The parsed X-Ray, both still in it
--- @param names_a table What the one goes by (a main name is enough)
--- @param names_b table What the other goes by
--- @return table stored Pairs for removeNeverMergePairs
function ActionCache.neverPairsBetween(document_path, data, names_a, names_b)
    local a, b, stored = {}, {}, {}
    for _idx, n in ipairs(names_a) do a[n:lower()] = true end
    for _idx, n in ipairs(names_b) do b[n:lower()] = true end
    local never_pairs = ActionCache.getNeverMergePairs(document_path)
    for _idx, pair in ipairs(require("koassistant.xray.xray_parser").neverPairsNow(data, never_pairs)) do
        local one, two = pair[1]:lower(), pair[2]:lower()
        if (a[one] and b[two]) or (a[two] and b[one]) then stored[#stored + 1] = pair.stored end
    end
    return stored
end

--- What the reader keeps apart from one entry of a book, by name: the `apart`
--- of XrayParser.findByIdentity, for every search of that entry in another
--- X-Ray (sameEntryFinder; B580).
--- @param document_path string The book whose Never pairs hold
--- @param names table The entry's names, its main name first
--- @return table|nil set nil: nothing is kept apart from it
--- @return table|nil mains Their main names (XrayParser.namesKeptApart)
function ActionCache.namesKeptApart(document_path, names)
    local never_pairs = ActionCache.getNeverMergePairs(document_path)
    if type(never_pairs) ~= "table" or #never_pairs == 0 then return nil end
    local px = ActionCache.parsedXrayFor(document_path)
    return require("koassistant.xray.xray_parser").namesKeptApart(px and px.data, never_pairs, names)
end

--- Finds one entry of a book in other X-Rays (another book's, another
--- version's) by its names, with what this book knows of it: who the reader
--- keeps apart from it (B580), and who else here has the stronger claim on the
--- one found there (B1033: the only "the Captain" of an earlier book is its
--- Tobias Voss, not every captain of this one).
--- @param document_path string The book the entry is in
--- @param names table The entry's names, its main name first
--- @param own table|nil That book's X-Ray, parsed, where the caller has it
--- @param same_book boolean|nil The X-Rays asked are versions of that book's
---   own: one the reader keeps apart though it has the entry's name is another
---   book's (B1026), here it is the entry
--- @return function(data, category_key): XrayParser.findByIdentity's answer
function ActionCache.sameEntryFinder(document_path, names, own, same_book)
    local XrayParser = require("koassistant.xray.xray_parser")
    local apart, mains = ActionCache.namesKeptApart(document_path, names)
    if same_book then mains = nil end
    local function home()
        if own == nil then
            local px = ActionCache.parsedXrayFor(document_path)
            own = px and px.data or false
        end
        return own
    end
    return function(data, category_key)
        return XrayParser.findByIdentity(data, names, category_key, apart, home, mains)
    end
end

--- Take such pairs off the book's list.
function ActionCache.removeNeverMergePairs(document_path, stored)
    for _idx, pair in ipairs(stored) do
        ActionCache.removeNeverMergePair(document_path, pair[1], pair[2])
    end
end

-- =============================================================================
-- X-Ray checkpoints (snapshot ring)
-- Every X-Ray save that overwrites a different existing result (incremental
-- update, redo, complete regeneration — manual or background) archives the
-- pre-overwrite entry here (xray_ecosystem_plan.md §5 decision 2) — browsable
-- via "Previous versions" in the X-Ray popup (view/restore/delete) and the
-- input for future series merge. Newest first, trimmed to the ring limit.
-- =============================================================================

ActionCache.XRAY_CHECKPOINTS_FILE = "koassistant_xray_checkpoints.lua"
ActionCache.XRAY_CHECKPOINT_LIMIT = 5

--- Resolve the ring depth from settings. Fallback MUST equal the
--- koassistant/ui/settings_schema.lua default for xray_versions_kept (5).
--- 0 = stop archiving new versions (existing archives stay until deleted).
--- The number is for what an update or a redo leaves behind: a version the
--- reader installs by hand never costs one, whatever it says (B1005).
--- @param features table|nil The features settings table
--- @return number limit 0..20
function ActionCache.checkpointLimitFromFeatures(features)
    local n = tonumber(features and features.xray_versions_kept)
    if n == nil then return ActionCache.XRAY_CHECKPOINT_LIMIT end
    n = math.floor(n)
    if n < 0 then n = 0 end
    if n > 20 then n = 20 end
    return n
end

-- Fields copied from a cache entry into its archived checkpoint (and back on
-- restore). Permission flags ride along so a restored version keeps honest
-- read-gating metadata; pre-metadata checkpoints fall back to the outgoing
-- live entry's flags (its sticky-true superset — never looser).
local CHECKPOINT_COPY_FIELDS = {
    "progress_decimal", "progress_page", "progress_xpointer", "timestamp", "result",
    "used_highlights", "used_annotations", "used_book_text",
    "model", "full_document", "flow_visible_pages", "source_mode",
    "chapter_label", "intro",
    "coverage_spans", "producer", "base_timestamp", "merged_from_books",
    "merged_from", "xray_categories", "xray_depth", "xray_status", "xray_instructions", "edited_at",
    "tokens_in", "tokens_out", "tokens_reasoning",
}

local function buildCheckpointEntry(source)
    local cp = { archived_at = os.time() }
    for _idx, field in ipairs(CHECKPOINT_COPY_FIELDS) do
        cp[field] = source[field]
    end
    return cp
end

--- Serialize the ring to disk (shared by push/remove/restore).
local function writeCheckpointRing(path, ring)
    local util = require("util")
    local dir = path:match("(.*/)")
    if dir then
        util.makePath(dir)
    end
    -- Beside the file, then moved over it, as saveCache: a cut-off write never
    -- tears the versions
    local tmp = path .. ".tmp"
    local file, err = io.open(tmp, "w")
    if not file then
        logger.err("KOAssistant ActionCache: Failed to open X-Ray checkpoints file for writing:", err)
        return false
    end
    -- Count header: lets hot paths (artifact aggregation) read the ring size
    -- from one line instead of parsing every archived JSON
    file:write("-- count: " .. #ring .. "\n")
    file:write("return {\n")
    for _idx, cp in ipairs(ring) do
        file:write("    {\n")
        file:write(string.format("        progress_decimal = %s,\n", tostring(cp.progress_decimal or 0)))
        if cp.progress_page then
            file:write(string.format("        progress_page = %s,\n", tostring(cp.progress_page)))
        end
        if type(cp.progress_xpointer) == "string" then
            file:write(string.format("        progress_xpointer = %q,\n", cp.progress_xpointer))
        end
        file:write(string.format("        timestamp = %s,\n", tostring(cp.timestamp or 0)))
        file:write(string.format("        archived_at = %s,\n", tostring(cp.archived_at or 0)))
        if cp.used_highlights ~= nil then
            file:write(string.format("        used_highlights = %s,\n", tostring(cp.used_highlights)))
        end
        if cp.used_annotations ~= nil then
            file:write(string.format("        used_annotations = %s,\n", tostring(cp.used_annotations)))
        end
        if cp.used_book_text ~= nil then
            file:write(string.format("        used_book_text = %s,\n", tostring(cp.used_book_text)))
        end
        if cp.model then
            file:write(string.format("        model = %q,\n", cp.model))
        end
        if cp.full_document then
            file:write(string.format("        full_document = %s,\n", tostring(cp.full_document)))
        end
        if cp.flow_visible_pages then
            file:write(string.format("        flow_visible_pages = %s,\n", tostring(cp.flow_visible_pages)))
        end
        if cp.source_mode then
            file:write(string.format("        source_mode = %q,\n", cp.source_mode))
        end
        if cp.chapter_label then
            file:write(string.format("        chapter_label = %q,\n", cp.chapter_label))
        end
        if cp.intro then
            file:write(string.format("        intro = %s,\n", tostring(cp.intro)))
        end
        if cp.coverage_spans then
            file:write(string.format("        coverage_spans = %q,\n", cp.coverage_spans))
        end
        if cp.producer then
            file:write(string.format("        producer = %q,\n", cp.producer))
        end
        if cp.base_timestamp then
            file:write(string.format("        base_timestamp = %s,\n", tostring(cp.base_timestamp)))
        end
        if cp.merged_from_books then
            file:write(string.format("        merged_from_books = %q,\n", cp.merged_from_books))
        end
        if cp.xray_categories then
            file:write(string.format("        xray_categories = %q,\n", cp.xray_categories))
        end
        if cp.xray_depth then
            file:write(string.format("        xray_depth = %q,\n", cp.xray_depth))
        end
        if cp.xray_status then
            file:write(string.format("        xray_status = %q,\n", cp.xray_status))
        end
        if cp.xray_instructions then
            file:write(string.format("        xray_instructions = %q,\n", cp.xray_instructions))
        end
        -- A stored version the reader has since altered (entity dedup sweeps
        -- built-but-uninstalled rungs so a later install cannot resurrect a
        -- merged split). Without this the rewrite was invisible: a rung still
        -- read as a pristine build of its checkpoint.
        if cp.edited_at then
            file:write(string.format("        edited_at = %s,\n", tostring(cp.edited_at)))
        end
        for _tk, tk in ipairs({ "tokens_in", "tokens_out", "tokens_reasoning" }) do
            if type(cp[tk]) == "number" then
                file:write(string.format("        %s = %d,\n", tk, cp[tk]))
            end
        end
        writeMergedFrom(file, cp.merged_from, "        ")
        local result_text = cp.result or ""
        local eq_str = string.rep("=", findSafeDelimiter(result_text))
        file:write(string.format("        result = [%s[\n", eq_str))
        file:write(result_text)
        file:write(string.format("\n]%s],\n", eq_str))
        file:write("    },\n")
    end
    file:write("}\n")
    local closed, close_err = file:close()
    local moved, move_err
    if closed then moved, move_err = os.rename(tmp, path) end
    if not moved then
        os.remove(tmp)
        logger.warn("KOAssistant ActionCache: X-Ray versions not saved:", path, tostring(close_err or move_err))
        return false
    end
    return true
end

--- Get path to the X-Ray checkpoints sidecar file
--- @param document_path string The document file path
--- @return string|nil path Full path, or nil if not applicable
function ActionCache.getXrayCheckpointsPath(document_path)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__LIBRARY_CHATS__" then
        return nil
    end
    local sidecar_dir = DocSettings:getSidecarDir(document_path)
    return sidecar_dir .. "/" .. ActionCache.XRAY_CHECKPOINTS_FILE
end

--- How much of the book an archived version covers. A whole-document build is
--- worth 1 even when its progress stamp says otherwise (a complete install is
--- not always stamped 1.0 -- see the posture notes on full_document).
local function checkpointCoverage(entry)
    if type(entry) ~= "table" then return 0 end
    if entry.full_document then return 1 end
    return tonumber(entry.progress_decimal) or 0
end

--- Trim a newest-first checkpoint list to the ring limit (pure helper, unit-tested).
--- The first entry is the version that was replaced just now, and it always
--- stays (B1010): every question before a replacement promises that it is
--- archived. Of the others, eviction is by VALUE, not by age (2026-08-18): the
--- entries dropped are the ones covering the least of the book, oldest first
--- among equal coverage. The ring used to truncate its tail, which spent its
--- five slots on whatever happened to overwrite something most recently -- one
--- real ring held 40.9%, 9.7%, 17.8%, 80.8% and 49.7%, where four were
--- abandoned experiments and the one worth keeping was a single rebuild from
--- eviction. (A run of small versions costs a list of whole ones one place:
--- they take turns in it.) Surviving entries keep their newest-first order, so
--- display and index semantics are unchanged.
--- @param list table Array of checkpoint entries, newest first
--- @param limit number|nil Max entries, 1 or more (default XRAY_CHECKPOINT_LIMIT)
--- @return table The same list, trimmed in place
function ActionCache.trimCheckpoints(list, limit)
    limit = limit or ActionCache.XRAY_CHECKPOINT_LIMIT
    if #list <= limit then return list end
    local others = {}
    for i = 2, #list do others[#others + 1] = i end
    table.sort(others, function(a, b)
        local ca, cb = checkpointCoverage(list[a]), checkpointCoverage(list[b])
        if ca ~= cb then return ca > cb end
        return a < b
    end)
    local keep = { [1] = true }
    for i = 1, limit - 1 do keep[others[i]] = true end
    for i = #list, 1, -1 do
        if not keep[i] then table.remove(list, i) end
    end
    return list
end

--- Load the checkpoint ring for a book (newest first).
--- @param document_path string The document file path
--- @param copy string|nil read this copy of the file instead
--- @return table Array of { progress_decimal, progress_page, timestamp, archived_at, result }
function ActionCache.getXrayCheckpoints(document_path, copy)
    local path = copy or ActionCache.getXrayCheckpointsPath(document_path)
    if not path then return {} end

    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        -- Try alternate storage mode locations (lazy migration on mode switch)
        if not migrateSidecarIfNeeded(document_path, path, ActionCache.XRAY_CHECKPOINTS_FILE) then
            return {}
        end
    end

    local ok, data = pcall(dofile, path)
    if not ok or type(data) ~= "table" then
        logger.warn("KOAssistant ActionCache: Failed to load X-Ray checkpoints:", path)
        return {}
    end
    -- Strip the save-time guard newline (same round-trip rule as loadCache)
    for _idx, cp in ipairs(data) do
        if type(cp) == "table" and type(cp.result) == "string"
            and cp.result:sub(-1) == "\n" then
            cp.result = cp.result:sub(1, -2)
        end
    end
    return data
end

--- Cheap ring count for hot paths — the artifact aggregation runs on
--- file-browser long-press, so never parse up to 20 archived JSONs just to
--- count them. Reads the writeCheckpointRing count header; pre-header files
--- (v1 rings) fall back to a full parse (the next write adds the header).
--- @param document_path string The document file path
--- @return number count
function ActionCache.getXrayCheckpointCount(document_path)
    local path = ActionCache.getXrayCheckpointsPath(document_path)
    if not path then return 0 end
    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        if not migrateSidecarIfNeeded(document_path, path, ActionCache.XRAY_CHECKPOINTS_FILE) then
            return 0
        end
    end
    local file = io.open(path, "r")
    if not file then return 0 end
    local first = file:read("*l")
    file:close()
    local n = first and first:match("^%-%- count: (%d+)$")
    if n then return tonumber(n) end
    return #ActionCache.getXrayCheckpoints(document_path)
end

--- Archive a pre-overwrite X-Ray snapshot at the head of the ring.
--- @param document_path string The document file path
--- @param checkpoint table Cache-entry-shaped source (see CHECKPOINT_COPY_FIELDS)
--- @param limit number|nil Ring depth override (checkpointLimitFromFeatures; 0 = no archiving)
--- @return boolean success
function ActionCache.pushXrayCheckpoint(document_path, checkpoint, limit)
    if limit == 0 then return false end
    if not document_path or not checkpoint or not checkpoint.result then return false end
    local path = ActionCache.getXrayCheckpointsPath(document_path)
    if not path then return false end

    local ring = ActionCache.getXrayCheckpoints(document_path)
    table.insert(ring, 1, buildCheckpointEntry(checkpoint))
    ActionCache.trimCheckpoints(ring, limit)

    if not writeCheckpointRing(path, ring) then return false end
    logger.info("KOAssistant ActionCache: Archived X-Ray checkpoint at",
        tostring(checkpoint.progress_decimal), "for", document_path)
    return true
end

--- Whether the X-Ray a book has now is still among its versions after a run
--- that replaces it several times (a project's AI merge: every step archives the
--- result of the step before). Asked by the run's confirm, by the real rule.
--- @param document_path string The document file path
--- @param live table The X-Ray before the run
--- @param limit number Ring depth (checkpointLimitFromFeatures)
--- @param steps number How many times the run replaces it
--- @return boolean
function ActionCache.staysArchived(document_path, live, limit, steps)
    if limit == 0 then return false end
    -- A checkpoint is kept in its own list, which nothing trims
    if ActionCache.isXrayLadderRung(document_path, live) then return true end
    local ring, before = ActionCache.getXrayCheckpoints(document_path), nil
    for _step = 1, steps do
        local version = { progress_decimal = live.progress_decimal, full_document = live.full_document }
        before = before or version
        table.insert(ring, 1, version)
        ActionCache.trimCheckpoints(ring, limit)
    end
    for _idx, version in ipairs(ring) do
        if version == before then return true end
    end
    return false
end

--- Remove one checkpoint from the ring.
--- @param document_path string The document file path
--- @param index number 1-based index into the ring (newest first)
--- @return boolean success
function ActionCache.removeXrayCheckpoint(document_path, index)
    local path = ActionCache.getXrayCheckpointsPath(document_path)
    if not path then return false end
    local ring = ActionCache.getXrayCheckpoints(document_path)
    if not ring[index] then return false end
    table.remove(ring, index)
    if #ring == 0 then
        os.remove(path)
        return true
    end
    return writeCheckpointRing(path, ring)
end

--- Pick the archived version nearest at-or-below a reading position — the
--- spoiler-safe view for a re-reader whose live X-Ray is ahead of them.
--- Half-percent tolerance; ties resolve to the newest entry; full-document
--- versions never qualify (they always contain whole-book spoilers).
--- @param ring table Checkpoint list (newest first)
--- @param current_decimal number Reader position 0..1
--- @return number|nil index into ring, or nil when every version is ahead
function ActionCache.nearestCheckpointIndex(ring, current_decimal)
    if type(ring) ~= "table" or type(current_decimal) ~= "number" then return nil end
    local best_idx, best_progress
    for i, cp in ipairs(ring) do
        local p = tonumber(cp.progress_decimal)
        if p and not cp.full_document and p <= current_decimal + 0.005 then
            if not best_progress or p > best_progress then
                best_idx, best_progress = i, p
            end
        end
    end
    return best_idx
end

--- Restore an archived version as the live X-Ray (move semantics: the outgoing
--- live entry takes a ring slot, the restored entry leaves the ring — a
--- restore round-trip never grows the ring, so nothing is trimmed here: the
--- number of versions to keep is not asked, B1005). Writes BOTH cache keys: the
--- popup reads the per-action "xray" entry, the extractor and the background
--- pre-filter read the document-level key.
--- @param document_path string The document file path
--- @param index number 1-based index into the ring (newest first)
--- @param opts table|nil { passed_over } as for promoteXrayLadderRung
--- @return boolean success
--- @return table|nil entry The restored checkpoint entry (for notifications)
function ActionCache.restoreXrayCheckpoint(document_path, index, opts)
    local path = ActionCache.getXrayCheckpointsPath(document_path)
    if not path then return false end
    local ring = ActionCache.getXrayCheckpoints(document_path)
    local entry = ring[index]
    if not entry or not entry.result then return false end
    table.remove(ring, index)

    local live = ActionCache.getXrayCache(document_path)
    -- Shared archive rule (item 40 — this site MISSED it; promotion, the
    -- write-back primitive, and the response path all had it): a live entry
    -- that IS a ladder rung is already preserved there — archiving it here
    -- duplicated it ("17% today" AND "17% today · checkpoint" on device).
    if live and live.result and not ActionCache.isXrayLadderRung(document_path, live) then
        table.insert(ring, 1, buildCheckpointEntry(live))
    end
    if #ring == 0 then
        os.remove(path)
    elseif not writeCheckpointRing(path, ring) then
        return false
    end

    local function pickFlag(archived, fallback)
        if archived ~= nil then return archived end
        return fallback
    end
    local meta = {
        model = entry.model or (live and live.model),
        timestamp = entry.timestamp,
        progress_page = entry.progress_page,
        progress_xpointer = entry.progress_xpointer,
        full_document = entry.full_document,
        flow_visible_pages = entry.flow_visible_pages,
        source_mode = entry.source_mode or (live and live.source_mode),
        used_highlights = pickFlag(entry.used_highlights, live and live.used_highlights),
        used_annotations = pickFlag(entry.used_annotations, live and live.used_annotations),
        used_book_text = pickFlag(entry.used_book_text, live and live.used_book_text),
        -- A restore moves the pointer; the point keeps its own provenance
        coverage_spans = entry.coverage_spans,
        producer = entry.producer,
        base_timestamp = entry.base_timestamp,
        merged_from_books = entry.merged_from_books,
        merged_from = entry.merged_from,
        xray_categories = entry.xray_categories,
        xray_depth = entry.xray_depth,
        xray_status = entry.xray_status,
        xray_instructions = entry.xray_instructions,
        passed_over = opts and opts.passed_over,
        passed_at = opts and opts.passed_over and os.time() or nil,
    }
    local ok_doc = ActionCache.setXrayCache(document_path, entry.result, entry.progress_decimal or 0, meta)
    local ok_action = ActionCache.set(document_path, "xray", entry.result, entry.progress_decimal or 0, meta)
    logger.info("KOAssistant ActionCache: Restored X-Ray checkpoint at",
        tostring(entry.progress_decimal), "for", document_path)
    return (ok_doc and ok_action) == true, entry
end

--- Remove the checkpoint ring file (called when the X-Ray itself is deleted —
--- the ring is update-overwrite insurance, not delete insurance).
--- @param document_path string The document file path
--- @return boolean success
function ActionCache.clearXrayCheckpoints(document_path)
    local path = ActionCache.getXrayCheckpointsPath(document_path)
    if path then os.remove(path) end
    return true
end

-- =============================================================================
-- X-Ray version ladder (create-ahead prefix versions — xray_ecosystem_plan.md
-- §5 decisions 10/11 + §6 slice 1, ref #73 #90). SEPARATE file from the
-- checkpoint ring above, deliberately: the ring trims to xray_versions_kept on
-- EVERY push (one update after a 10-rung build would destroy rungs), and its
-- restore is move-out. The ladder is an immutable, position-indexed rung SET —
-- ascending by progress, copy-out semantics: viewing or promoting a rung never
-- removes it. Same entry shape and serializer as the ring (count header
-- included, so getXrayLadderCount stays O(1) on aggregation hot paths).
-- =============================================================================

ActionCache.XRAY_LADDER_FILE = "koassistant_xray_ladder.lua"

local function writeLadder(document_path, path, ladder)
    if not writeCheckpointRing(path, ladder) then return false end
    noteWritten(document_path)
    return true
end

-- Rungs within half a percent are the same rung (a resume/re-run replaces it)
ActionCache.LADDER_TOLERANCE = 0.005

--- Get path to the X-Ray ladder sidecar file
--- @param document_path string The document file path
--- @return string|nil path Full path, or nil if not applicable
function ActionCache.getXrayLadderPath(document_path)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__LIBRARY_CHATS__" then
        return nil
    end
    local sidecar_dir = DocSettings:getSidecarDir(document_path)
    return sidecar_dir .. "/" .. ActionCache.XRAY_LADDER_FILE
end

--- Load the ladder for a book, ascending by progress.
--- @param document_path string The document file path
--- @param copy string|nil read this copy of the file instead
--- @return table Array of checkpoint-shaped rung entries (CHECKPOINT_COPY_FIELDS)
function ActionCache.getXrayLadder(document_path, copy)
    local path = copy or ActionCache.getXrayLadderPath(document_path)
    if not path then return {} end

    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        if not migrateSidecarIfNeeded(document_path, path, ActionCache.XRAY_LADDER_FILE) then
            return {}
        end
    end

    local ok, data = pcall(dofile, path)
    if not ok or type(data) ~= "table" then
        logger.warn("KOAssistant ActionCache: Failed to load X-Ray ladder:", path)
        return {}
    end
    -- Strip the save-time guard newline (same round-trip rule as loadCache)
    for _idx, rung in ipairs(data) do
        if type(rung) == "table" and type(rung.result) == "string"
            and rung.result:sub(-1) == "\n" then
            rung.result = rung.result:sub(1, -2)
        end
    end
    table.sort(data, function(a, b)
        return (tonumber(a.progress_decimal) or 0) < (tonumber(b.progress_decimal) or 0)
    end)
    return data
end

--- Cheap rung count for hot paths (count header; pre-header files full-parse).
--- @param document_path string The document file path
--- @return number count
function ActionCache.getXrayLadderCount(document_path)
    local path = ActionCache.getXrayLadderPath(document_path)
    if not path then return 0 end
    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        if not migrateSidecarIfNeeded(document_path, path, ActionCache.XRAY_LADDER_FILE) then
            return 0
        end
    end
    local file = io.open(path, "r")
    if not file then return 0 end
    local first = file:read("*l")
    file:close()
    local n = first and first:match("^%-%- count: (%d+)$")
    if n then return tonumber(n) end
    return #ActionCache.getXrayLadder(document_path)
end

--- Highest rung progress in a loaded ladder (resume point for the build chain).
--- Pure — takes the loaded array, not a path. Intro rungs (round 20: premise-only
--- versions at progress 0) are skipped — an intro is not a resume point, and an
--- intro-only ladder must still read as "from nothing".
--- @param ladder table Rung array (any order)
--- @return number|nil progress 0..1, or nil for an empty ladder
function ActionCache.highestXrayLadderProgress(ladder)
    local best
    for _idx, rung in ipairs(ladder or {}) do
        local p = tonumber(rung.progress_decimal)
        if p and not rung.intro and (not best or p > best) then best = p end
    end
    return best
end

--- Save one rung. A rung within LADDER_TOLERANCE of an existing one replaces it
--- (resume re-runs, never duplicates); otherwise inserted in ascending order.
--- @param document_path string The document file path
--- @param rung table Cache-entry-shaped source (see CHECKPOINT_COPY_FIELDS)
--- @return boolean success
function ActionCache.pushXrayLadderRung(document_path, rung)
    if not document_path or not rung or not rung.result then return false end
    local path = ActionCache.getXrayLadderPath(document_path)
    if not path then return false end

    local ladder = ActionCache.getXrayLadder(document_path)
    local entry = buildCheckpointEntry(rung)
    local p = tonumber(entry.progress_decimal) or 0
    local replaced = false
    for i, existing in ipairs(ladder) do
        if math.abs((tonumber(existing.progress_decimal) or 0) - p) <= ActionCache.LADDER_TOLERANCE then
            ladder[i] = entry
            replaced = true
            break
        end
    end
    if not replaced then
        table.insert(ladder, entry)
        table.sort(ladder, function(a, b)
            return (tonumber(a.progress_decimal) or 0) < (tonumber(b.progress_decimal) or 0)
        end)
    end

    if not writeLadder(document_path, path, ladder) then return false end
    logger.dbg("KOAssistant ActionCache: Saved X-Ray ladder rung at", tostring(p), "for", document_path)
    return true
end

--- Persist a loaded-and-modified archived-versions array (the move sweep,
--- B504, rewrites results and fold ledgers in place). Timestamps and progress
--- MUST be preserved by the caller.
--- @param document_path string The document file path
--- @param ring table getXrayCheckpoints output, possibly modified
--- @return boolean success
function ActionCache.saveXrayCheckpoints(document_path, ring)
    if type(ring) ~= "table" or #ring == 0 then return false end
    local path = ActionCache.getXrayCheckpointsPath(document_path)
    if not path then return false end
    return writeCheckpointRing(path, ring)
end

--- Persist a loaded-and-modified ladder array (the dedup ladder sweep edits
--- rung RESULTS in place). Timestamps and progress MUST be preserved by the
--- caller — promotion and rung identity match on them.
--- @param document_path string The document file path
--- @param ladder table getXrayLadder output, possibly modified
--- @return boolean success
function ActionCache.saveXrayLadder(document_path, ladder)
    if type(ladder) ~= "table" or #ladder == 0 then return false end
    local path = ActionCache.getXrayLadderPath(document_path)
    if not path then return false end
    return writeLadder(document_path, path, ladder)
end

--- Remove ONE rung, identity-matched (timestamp + progress). Round 24
--- (maintainer: version viewers must allow deleting specific versions) —
--- safe under the unified engine: the grid re-plans a missing point when it
--- is ever needed again, and promotion simply has one fewer candidate.
--- @param document_path string The document file path
--- @param rung table A rung entry (from getXrayLadder or a viewer)
--- @return boolean success
function ActionCache.removeXrayLadderRung(document_path, rung)
    if not document_path or not rung then return false end
    local path = ActionCache.getXrayLadderPath(document_path)
    if not path then return false end
    local ladder = ActionCache.getXrayLadder(document_path)
    local p = tonumber(rung.progress_decimal)
    for i, existing in ipairs(ladder) do
        if existing.timestamp == rung.timestamp and p
            and math.abs((tonumber(existing.progress_decimal) or -1) - p) < 1e-6 then
            table.remove(ladder, i)
            if #ladder == 0 then return ActionCache.clearXrayLadder(document_path) end
            return writeLadder(document_path, path, ladder)
        end
    end
    return false
end

--- Remove the ladder file (whole-ladder delete; per-rung delete above).
--- @param document_path string The document file path
--- @return boolean success
function ActionCache.clearXrayLadder(document_path)
    local path = ActionCache.getXrayLadderPath(document_path)
    if path and os.remove(path) then noteWritten(document_path) end
    return true
end

--- Is this cache entry one of the book's ladder rungs? (Identity: timestamp +
--- progress.) THE shared archive rule: an entry that lives in the ladder is
--- never ring-archived — the rung already preserves it, and dups would evict
--- real ring history. Used by promotion, the write-back primitive, and the
--- response path's checkpoint push.
--- @param document_path string The document file path
--- @param entry table|nil A cache entry (live or otherwise)
--- @return boolean
function ActionCache.isXrayLadderRung(document_path, entry)
    if not entry or entry.timestamp == nil then return false end
    local p = tonumber(entry.progress_decimal)
    if not p then return false end
    for _idx, rung in ipairs(ActionCache.getXrayLadder(document_path)) do
        if rung.timestamp == entry.timestamp
            and math.abs((tonumber(rung.progress_decimal) or -1) - p) < 1e-6 then
            return true
        end
    end
    return false
end

--- Promote a rung into the live X-Ray (COPY semantics — the rung stays in the
--- ladder). The outgoing live entry is ring-archived ONLY when it is not itself
--- a ladder rung (isXrayLadderRung) — otherwise every promotion would fill the
--- ring with rung duplicates. Writes BOTH cache keys, like
--- restoreXrayCheckpoint.
--- @param document_path string The document file path
--- @param rung table A rung entry from getXrayLadder
--- @param limit number|nil Ring depth (checkpointLimitFromFeatures; 0 = no archiving)
--- @param opts table|nil { manual = true } → the reader's own install: not marked
---   "auto" in the popup trace, and the version it replaces is kept whatever the
---   limit, none dropped for it (the questions before it promise that, B1005);
---   { posture_ahead = true } → 50(f) FULL-posture ahead install (stamps
---   posture_promoted for the spoiler-reenable revert);
---   { passed_over = place } → by hand, though the reader has read further
--- @return boolean success
function ActionCache.promoteXrayLadderRung(document_path, rung, limit, opts)
    if not document_path or not rung or not rung.result then return false end

    local live = ActionCache.getXrayCache(document_path)
    if opts and opts.manual then limit = math.huge end
    if live and live.result and live.result ~= rung.result and limit ~= 0
        and not ActionCache.isXrayLadderRung(document_path, live) then
        ActionCache.pushXrayCheckpoint(document_path, live, limit)
    end

    -- Round-26 principle at the PROMOTION doorway (2026-08-14): a rung
    -- install replaces the live artifact, and knowledge folded onto it
    -- (cross-book background from group folds/links/dedup absorbs) died
    -- with the swap — rebuild got the carry, the silent page-turn doorway
    -- didn't. Re-stub the outgoing artifact's background carriers into the
    -- incoming rung's OWN ledger (union by name — the rung's chain-carried
    -- ledger stays the base; a wholesale copy would clobber it), then wake
    -- whatever matches the rung's entities. The install keeps the rung's
    -- timestamp, so rung identity (isXrayLadderRung) and the ring-dedup
    -- skip are untouched; restoring the rung from "All versions" still
    -- yields the pure rung. pcall-guarded: any failure installs verbatim —
    -- the carry must never block a promotion.
    local install_result = rung.result
    if live and live.result and live.result ~= rung.result then
        local ok_carry, carried_out, carried_n, woken_n, ledger_n = pcall(function()
            local XrayParser = require("koassistant.xray.xray_parser")
            if not XrayParser.isJSON(live.result) or not XrayParser.isJSON(rung.result) then
                return nil
            end
            local prev_parsed = XrayParser.parse(live.result)
            if type(prev_parsed) ~= "table" or prev_parsed.error then return nil end
            local parsed = XrayParser.parse(rung.result)
            if type(parsed) ~= "table" or parsed.error then return nil end
            local XrayMerge = require("koassistant.xray.xray_merge")
            -- F1 (B278, 2026-08-30): the outgoing LEDGER first — stubs only
            -- the live artifact held (a fold made after this rung was built,
            -- an alias edited onto a stub) died with the swap; the rebuild
            -- path has carried the outgoing ledger across since round 25
            -- S4 tombstones: a carried entry the reader removed stays
            -- removed — dropped from the rung's own copy, never re-unioned
            local skip = ActionCache.getRemovedStubs(document_path)
            local dropped = XrayParser.dropStubs(parsed, skip)
            local u_added, u_refreshed = XrayMerge.unionLedger(prev_parsed, parsed, skip)
            local n = XrayMerge.carryActiveBackground(prev_parsed, parsed)
            -- B533: a checkpoint may name an entry the reader renamed as the
            -- AI did; the reader's name comes back, before the wake-pass,
            -- whose Never pairs hold that name (B580)
            local reader_file = ActionCache.getUserAliases(document_path)
            local renamed = XrayParser.keepRenames(parsed, reader_file, prev_parsed)
            local woken = XrayParser.wakeDormant(parsed, {
                never_pairs = ActionCache.neverMergePairsFrom(reader_file) })
            -- B400: an entry the reader added by hand from the carried list
            -- stays an entry (the carry above parked it again, because the
            -- checkpoint was built from the text and does not hold it)
            local kept = XrayParser.keepPromoted(parsed,
                ActionCache.getPromotedStubs(document_path))
            if u_added == 0 and u_refreshed == 0 and n == 0 and #woken == 0
                    and dropped == 0 and kept == 0 and renamed == 0 then
                return nil
            end
            return XrayParser.serialize(parsed), n, #woken, u_added + u_refreshed
        end)
        if ok_carry and type(carried_out) == "string" then
            install_result = carried_out
            logger.dbg("KOAssistant ActionCache: promotion carried background of",
                tostring(carried_n), "entit(y/ies),", tostring(woken_n), "woken,",
                tostring(ledger_n), "ledger stub(s) unioned, from the outgoing X-Ray")
        end
    end

    local function pickFlag(archived, fallback)
        if archived ~= nil then return archived end
        return fallback
    end
    -- B536: the outgoing version's AI merges stay on record beside the
    -- rung's own (the carry above brought their lines and rows across)
    local merged_from, merged_from_books = rung.merged_from, rung.merged_from_books
    if live and (live.merged_from or live.merged_from_books) then
        local XrayMerge = require("koassistant.xray.xray_merge")
        local led = XrayMerge.ledgerOf(rung)
        for _idx, rec in ipairs(XrayMerge.ledgerOf(live)) do XrayMerge.appendMergedFrom(led, rec) end
        if #led > 0 then merged_from, merged_from_books = led, XrayMerge.provenanceString(led) end
    end
    local meta = {
        model = rung.model or (live and live.model),
        timestamp = rung.timestamp,
        progress_page = rung.progress_page,
        progress_xpointer = rung.progress_xpointer,
        full_document = rung.full_document,
        flow_visible_pages = rung.flow_visible_pages,
        source_mode = rung.source_mode or (live and live.source_mode),
        used_highlights = pickFlag(rung.used_highlights, live and live.used_highlights),
        used_annotations = pickFlag(rung.used_annotations, live and live.used_annotations),
        used_book_text = pickFlag(rung.used_book_text, live and live.used_book_text),
        updated_by_auto = not (opts and opts.manual) or nil,
        -- 50(f): stamped by the promotion fire when the FULL posture installs
        -- a rung ahead of the reading position (revert provenance)
        posture_promoted = (opts and opts.posture_ahead) or nil,
        passed_over = opts and opts.passed_over,
        passed_at = opts and opts.passed_over and os.time() or nil,
        intro = rung.intro,
        -- A promotion moves the pointer; the point keeps its own provenance
        coverage_spans = rung.coverage_spans,
        producer = rung.producer,
        base_timestamp = rung.base_timestamp,
        merged_from_books = merged_from_books,
        merged_from = merged_from,
        -- The rung's OWN category stamp (nil = built full) — never the live
        -- entry's: the field describes the artifact it rides with
        xray_categories = rung.xray_categories,
        xray_depth = rung.xray_depth,
        xray_status = rung.xray_status,
        xray_instructions = rung.xray_instructions,
    }
    local ok_doc = ActionCache.setXrayCache(document_path, install_result, rung.progress_decimal or 0, meta)
    local ok_action = ActionCache.set(document_path, "xray", install_result, rung.progress_decimal or 0, meta)
    logger.info("KOAssistant ActionCache: Promoted X-Ray ladder rung at",
        tostring(rung.progress_decimal), "for", document_path)
    return (ok_doc and ok_action) == true
end

-- =============================================================================
-- Section API (generic for all section-capable action types)
-- Each type uses a prefix: "_xray_section:", "_summary_section:", etc.
-- =============================================================================

--- Get all sections for a given prefix, sorted by start page.
--- @param document_path string The document file path
--- @param prefix string The section prefix (e.g., ActionCache.SECTION_XRAY_PREFIX)
--- @param loaded table|nil the book's cache already loaded (a listing parses it once, B491)
--- @return table Array of { key, label, data } sorted by scope_start_page
function ActionCache.getSections(document_path, prefix, loaded)
    if not document_path or not prefix then return {} end
    local cache = loaded or loadCache(document_path)
    local sections = {}
    local prefix_len = #prefix
    for key, entry in pairs(cache) do
        if type(key) == "string" and key:sub(1, prefix_len) == prefix
           and type(entry) == "table" and entry.version == CACHE_VERSION and entry.result then
            table.insert(sections, {
                key = key,
                label = entry.scope_label or key:sub(prefix_len + 1),
                data = entry,
            })
        end
    end
    table.sort(sections, function(a, b)
        return (a.data.scope_start_page or 0) < (b.data.scope_start_page or 0)
    end)
    return sections
end

--- Get count of sections for a given prefix (lightweight, no full data load).
--- @param document_path string The document file path
--- @param prefix string The section prefix
--- @return number count
function ActionCache.getSectionCount(document_path, prefix)
    if not document_path or not prefix then return 0 end
    local cache = loadCache(document_path)
    local count = 0
    local prefix_len = #prefix
    for key, entry in pairs(cache) do
        if type(key) == "string" and key:sub(1, prefix_len) == prefix
           and type(entry) == "table" and entry.version == CACHE_VERSION and entry.result then
            count = count + 1
        end
    end
    return count
end

--- Clear all section entries for a given prefix.
--- @param document_path string The document file path
--- @param prefix string The section prefix
--- @return boolean success
function ActionCache.clearSections(document_path, prefix)
    if not prefix then return true end
    local cache = loadCache(document_path)
    local found = false
    local prefix_len = #prefix
    for key, _v in pairs(cache) do
        if type(key) == "string" and key:sub(1, prefix_len) == prefix then
            cache[key] = nil
            found = true
        end
    end
    if found then
        return saveCache(document_path, cache)
    end
    return true
end

--- Reconvert stored page summary using XPointers for font-size independence.
--- Returns the reconverted summary or the stored one if reconversion not possible.
--- @param data table Cache entry with scope_* fields
--- @param doc table|nil Document object with getPageFromXPointer method
--- @return string page_summary
function ActionCache.reconvertPageSummary(data, doc)
    if not data then return "" end
    if not (doc and doc.getPageFromXPointer and data.scope_start_xpointer) then
        return data.scope_page_summary or ""
    end
    local first, last = ActionCache.getSectionPageRange(data, doc)
    if not (first and last) then return data.scope_page_summary or "" end
    -- Convert to visible page numbers (excludes hidden flow pages like footnotes)
    if doc.getPageNumberInFlow then
        first, last = doc:getPageNumberInFlow(first), doc:getPageNumberInFlow(last)
    end
    return T(_("pp %1–%2"), first, last)
end

--- Get the section prefix for an action, based on its cache key or action ID.
--- @param action_id string The action ID or document cache type
--- @return string|nil prefix The section prefix, or nil if action doesn't support sections
function ActionCache.getSectionPrefix(action_id)
    -- Map document cache keys to their section type
    if action_id == "_xray_cache" or action_id == "xray" then return ActionCache.SECTION_PREFIXES.xray end
    if action_id == "_summary_cache" or action_id == "summarize_full_document" then return ActionCache.SECTION_PREFIXES.summary end
    if action_id == "_analyze_cache" or action_id == "analyze_full_document" then return ActionCache.SECTION_PREFIXES.analyze end
    return ActionCache.SECTION_PREFIXES[action_id]
end

-- Maps action IDs to SECTION_GROUP_NAMES keys (for actions whose ID differs from section type)
local SECTION_TYPE_FOR_ACTION = {
    summarize_full_document = "summary",
    analyze_full_document = "analyze",
}

--- Whether a book has anything saved of an action to look at: its result, one
--- on a part of the book, an earlier version of its X-Ray.
--- @param document_path string|nil
--- @param action table the action's definition
--- @param action_id string
--- @return boolean
function ActionCache.hasSaved(document_path, action, action_id)
    if not (document_path and type(action) == "table" and action.use_response_caching) then return false end
    local function whole(entry) return entry ~= nil and entry.result ~= nil end
    if whole(ActionCache.get(document_path, action_id)) then return true end
    if action.cache_as_summary and whole(ActionCache.getSummaryCache(document_path)) then return true end
    if action.cache_as_analyze and whole(ActionCache.getAnalyzeCache(document_path)) then return true end
    if ActionCache.getSectionCount(document_path, ActionCache.getSectionPrefix(action_id)) > 0 then return true end
    return action.cache_as_xray == true and (ActionCache.getXrayCheckpointCount(document_path)
        + ActionCache.getXrayLadderCount(document_path)) > 0
end

--- Get the section group display name for a section type or action ID.
--- @param key string The section type key (e.g., "xray", "summary") or action ID (e.g., "summarize_full_document")
--- @return string|nil display name, or nil if not found
function ActionCache.getSectionGroupName(key)
    local section_type = SECTION_TYPE_FOR_ACTION[key] or key
    return ActionCache.SECTION_GROUP_NAMES[section_type]
end

-- Backward-compatible wrappers for X-Ray-specific callers

--- Get all section X-Rays for a document, sorted by start page.
--- @param document_path string The document file path
--- @return table Array of { key, label, data } sorted by scope_start_page
function ActionCache.getSectionXrays(document_path, loaded)
    return ActionCache.getSections(document_path, ActionCache.SECTION_XRAY_PREFIX, loaded)
end

--- Get count of section X-Rays for a document.
--- @param document_path string The document file path
--- @return number count
function ActionCache.getSectionXrayCount(document_path)
    return ActionCache.getSectionCount(document_path, ActionCache.SECTION_XRAY_PREFIX)
end

--- Clear all section X-Ray entries for a document.
--- @param document_path string The document file path
--- @return boolean success
function ActionCache.clearSectionXrays(document_path)
    return ActionCache.clearSections(document_path, ActionCache.SECTION_XRAY_PREFIX)
end

--- Check if any X-Ray exists for a document (main or section).
--- Lightweight check for button visibility gating.
--- @param document_path string The document file path
--- @return boolean
function ActionCache.hasAnyXray(document_path)
    if not document_path then return false end
    local cached = ActionCache.getXrayCache(document_path)
    if cached and cached.result then return true end
    return ActionCache.getSectionXrayCount(document_path) > 0
end


--- Get the current page number from a document object.
--- Handles both page-based (PDF) and flowing (EPUB) documents.
--- @param doc table Document object
--- @return number|nil current_page
local function getCurrentPageFromDoc(doc)
    if not doc then return nil end
    -- Guard: document must have pages (protects against unrendered documents)
    if not doc.info or not doc.info.number_of_pages or doc.info.number_of_pages == 0 then
        return nil
    end
    if doc.info.has_pages then
        -- Page-based (PDF/DJVU): the document object is stateless — position
        -- lives on the reader's VIEW. Read it only when this doc IS the live
        -- reader's document (identity guard; artifact_browser precedent).
        -- Before this, the branch was empty and section-in-range never fired
        -- on page-based books.
        local ok, ReaderUI = pcall(require, "apps/reader/readerui")
        local inst = ok and ReaderUI.instance
        if inst and inst.document == doc and inst.view and inst.view.state then
            -- view-page: a book of fixed pages, whose page the view keeps
            return inst.view.state.page
        end
        return nil
    end
    if doc.getXPointer and doc.getPageFromXPointer then
        return require("koassistant.request.context_extractor").readerPage(doc)
    end
    return nil
end

--- Get the page range for a section X-Ray entry, using XPointers for accuracy.
--- Falls back to stored page numbers if XPointers not available.
--- @param data table Section cache entry with scope_* fields
--- @param doc table|nil Document object
--- @return number|nil start_page, number|nil end_page
local function getSectionPageRange(data, doc)
    if not data then return nil, nil end
    local start_page, end_page
    -- Try xpointer-based conversion first (font-size independent); a position
    -- this document does not hold (the file replaced by another edition) reads
    -- as page 1 in crengine, so such a section keeps its stored pages
    local valid = not (doc and doc.isXPointerInDocument and data.scope_start_xpointer)
        or doc:isXPointerInDocument(data.scope_start_xpointer)
    if doc and doc.getPageFromXPointer and valid then
        if data.scope_start_xpointer then
            start_page = doc:getPageFromXPointer(data.scope_start_xpointer)
        end
        if data.scope_end_xpointer then
            end_page = doc:getPageFromXPointer(data.scope_end_xpointer)
            if end_page then end_page = end_page - 1 end  -- end xpointer is exclusive
        elseif data.scope_start_xpointer then
            -- Last section: has start xpointer but no end → use last visible page
            local total = doc.info and doc.info.number_of_pages or 0
            if doc.hasHiddenFlows and doc:hasHiddenFlows() then
                for page = total, 1, -1 do
                    if doc:getPageFlow(page) == 0 then
                        end_page = page
                        break
                    end
                end
            else
                end_page = total
            end
        end
    end
    -- Fall back to stored page numbers
    if not start_page then start_page = data.scope_start_page end
    if not end_page then end_page = data.scope_end_page end
    -- A section shorter than a page of this layout, and one saved when the
    -- heading after it stood on its own page, end where they begin
    if start_page and end_page and end_page < start_page then end_page = start_page end
    return start_page, end_page
end
-- THE one answer to which pages a saved section stands on in this layout, for
-- every surface that shows or compares them
ActionCache.getSectionPageRange = getSectionPageRange

--- Find the best X-Ray for the current reading position.
--- Priority: section in range > main > sole section out of range.
--- If multiple sections exist with none/multiple in range, returns needs_selection.
--- @param document_path string The document file path
--- @param doc table|nil Document object (needed for page position check)
--- @return table|nil result { entry, key, is_section, label } or { needs_selection=true, sections={...} }
function ActionCache.findBestXray(document_path, doc)
    if not document_path then return nil end

    local current_page = getCurrentPageFromDoc(doc)
    local sections = ActionCache.getSectionXrays(document_path)
    local main = ActionCache.getXrayCache(document_path)
    local has_main = main and main.result

    -- 1. Check section X-Rays for one covering current page.
    -- Item 40 (maintainer): a section already MERGED into main is part of the
    -- timeline — main carries its content, so it no longer outranks main
    -- here. Without a main (deleted later) the stamp is historical and the
    -- section still serves in steps below.
    if current_page and #sections > 0 then
        local in_range = {}
        for _idx, sec in ipairs(sections) do
            local sp, ep = getSectionPageRange(sec.data, doc)
            if sp and ep and current_page >= sp and current_page <= ep
                and not (has_main and sec.data.merged_to_main) then
                table.insert(in_range, sec)
            end
        end
        if #in_range == 1 then
            return {
                entry = in_range[1].data,
                key = in_range[1].key,
                is_section = true,
                label = in_range[1].label,
            }
        elseif #in_range > 1 then
            -- Multiple sections in range: let caller show selection popup
            return { needs_selection = true, sections = in_range }
        end
    end

    -- 2. Fall back to main X-Ray
    if has_main then
        return {
            entry = main,
            key = ActionCache.XRAY_CACHE_KEY,
            is_section = false,
        }
    end

    -- 3. Only section X-Rays, none in range
    if #sections == 1 then
        -- Sole section: use it even out of range (better than nothing)
        return {
            entry = sections[1].data,
            key = sections[1].key,
            is_section = true,
            label = sections[1].label,
        }
    elseif #sections > 1 then
        -- Multiple sections, none in range: let caller show selection popup
        return { needs_selection = true, sections = sections }
    end

    return nil
end

--- Search for a query across all X-Rays (main + sections) for a document.
--- Returns results grouped by X-Ray, sorted: main first, then in-range section, then chronological.
--- @param document_path string The document file path
--- @param query string Search query
--- @param doc table|nil Document object (for current page detection)
--- @param opts table|nil Options passed to searchAll (e.g., skip_description)
--- @return table Array of { key, label, is_section, scope_summary, results, cache_entry }
-- Memoized exact-handle route index behind the selection intercept (slice 2,
-- ref #63): one normalized-handle set across the main + every section X-Ray,
-- rebuilt only when the book's cache file or user-aliases sidecar changes on
-- disk (mtime+size key — a stat per lookup instead of a full parse per tap).
-- One book at a time: taps are reader-scoped, a different file swaps the slot.
-- Per-book parsed X-Ray memo for group reads (S3, ref #90): the whole-chain
-- lookup and the carried page's "Open in <title>'s X-Ray" parse each earlier
-- book once per stamp; the steady state is a stat call. Bounded: wiped when
-- it outgrows PARSED_XRAY_MEMO_MAX entries (a rare group edit, not a hot path).
local parsed_xray_memo = {}
local parsed_xray_memo_n = 0
local PARSED_XRAY_MEMO_MAX = 12
-- the files of the walk in progress (groupXrays, heldBackLater): a full memo
-- drops what the walk does not read and never a book of the walk, so a
-- group's books stay parsed between walks (13 group books wiped the memo on
-- every page turn; the sweep of 2026-11-06)
local parsed_xray_memo_walk = nil

--- Nearest earlier X-Rayed book in the current book's ORDERED group (S2,
--- ref #90): its parsed main X-Ray (own user aliases merged) answers
--- lookups/marks/cards when this book — carried list included — does not.
--- READ-ONLY tier, so deliberately NO consent gate (nothing leaves the
--- device at lookup time; the carry-in WRITE checks consent like the
--- create-time seed). ai_knowledge/non-JSON lineages never answer, same
--- rule as every other lookup source.
--- Memoized on the cache-file AND user-aliases stamps of EVERY predecessor
--- (a new X-Ray appearing on a NEARER book must re-pick), so steady state
--- is one in-memory group read + two stats per predecessor.
--- @param document_path string Current book
--- @return table|nil { file, title, data, entry, more, stamp } — `more` =
---   how many FURTHER predecessors have a cache file (the "Search all
---   earlier books" row's visibility); `stamp` keys consumer memos.
--- Parsed live X-Ray of ANY book, memoized on that book's cache + alias
--- stamps (S3, ref #90). nil when the book has no valid text-based JSON
--- X-Ray. The returned tables are SHARED across callers: read, never mutate.
--- @param file string Book path
--- @return table|nil { file, title, data (user aliases merged), entry, stamp }
function ActionCache.parsedXrayFor(file)
    if type(file) ~= "string" or file == "" then return nil end
    local cp = ActionCache.getPath(file)
    local ca = cp and lfs.attributes(cp)
    if not ca then return nil end
    local ap = ActionCache.getUserAliasesPath(file)
    local aa = ap and lfs.attributes(ap)
    -- the name index and the book file join the stamp: the book's automatic
    -- capitals change when the index learns the book, and read only the
    -- book file as it is now (B533 S3)
    local stamp = tostring(ca.modification) .. ":" .. tostring(ca.size) .. "|"
        .. (aa and (tostring(aa.modification) .. ":" .. tostring(aa.size)) or "-") .. "|"
        .. fileKey(require("koassistant.xray.xray_index").path(file)) .. "|" .. fileKey(file)
    local m = parsed_xray_memo[file]
    if m and m.stamp == stamp then return m.res or nil end
    local XrayParser = require("koassistant.xray.xray_parser")
    local res = false
    local entry = ActionCache.getXrayCache(file)
    if entry and entry.result and entry.source_mode ~= "ai_knowledge"
            and XrayParser.isJSON(entry.result) then
        local data = XrayParser.parse(entry.result)
        if data and not data.error then
            local overlay = ActionCache.getUserAliases(file)
            XrayParser.mergeUserAliases(data, overlay)
            -- the automatic capitals from this same parse; merging again with
            -- them is the reader's names unchanged and the capitals settled
            local auto = ActionCache.autoCaps(file, data)
            if next(auto) then
                overlay[XrayParser.AUTO_CAPS_KEY] = auto
                XrayParser.mergeUserAliases(data, overlay)
            end
            local ok_bg, BookGroups = pcall(require, "koassistant.books.book_groups")
            res = {
                file = file,
                title = ok_bg and BookGroups.displayTitle(file) or file,
                data = data,
                entry = entry,
                stamp = stamp,
            }
        end
    end
    if not m then
        if parsed_xray_memo_n >= PARSED_XRAY_MEMO_MAX then
            local keep = parsed_xray_memo_walk
            for f in pairs(parsed_xray_memo) do
                if not (keep and keep[f]) then
                    parsed_xray_memo[f] = nil
                    parsed_xray_memo_n = parsed_xray_memo_n - 1
                end
            end
        end
        parsed_xray_memo_n = parsed_xray_memo_n + 1
    end
    parsed_xray_memo[file] = { stamp = stamp, res = res }
    return res or nil
end

--- Whether a book's X-Ray was read already in this session (a page that is
--- about to read several says so first).
function ActionCache.isXrayParsed(file)
    return parsed_xray_memo[file] ~= nil
end

-- Lookup chain (S6, ref #90, maintainer 2026-09-04: "the access should
-- cascade"): a later volume's entries retell everything before it, so
-- lookups may look PAST a book only once that book is read (Finished, or
-- its last page reached) or its own spoiler protection is off (global off,
-- book override off, research). Applied along the series order: the first
-- book that still has unread pages under protection hides every volume
-- behind it, whatever those volumes' own settings. main.lua injects the
-- per-book predicate (it owns the settings and the live DocSettings);
-- without one, no book clears and only earlier books answer.
local lookup_chain_clears = nil
function ActionCache.setLookupChainResolver(fn)
    lookup_chain_clears = fn
end
local function clears(file)
    if type(lookup_chain_clears) ~= "function" then return false end
    local ok, res = pcall(lookup_chain_clears, file)
    return ok and res == true
end

--- How many of the later books (nearest first, as lookupBooksFor lists
--- them after the earlier ones) the chain reaches from this book: the
--- current book must clear for the first, each reached book for the next.
--- A book without an X-Ray still clears or blocks — it has nothing to show,
--- but reading state is reading state. The rows are ONE series' own; zero
--- without any later row, so the predicate is never consulted for a last
--- volume.
local function laterReach(document_path, rows)
    if #rows == 0 or rows[#rows].direction ~= "later" then return 0 end
    local n = 0
    local past = clears(document_path)
    for _idx, row in ipairs(rows) do
        if row.direction == "later" then
            if not past then break end
            n = n + 1
            past = clears(row.file)
        end
    end
    return n
end

--- THE books held back from this one: those that come later in a series it
--- is in and that the chain does not reach. Every series is asked, whichever
--- of them lookups go by and whatever project holds the book too (B419: a
--- project, or a second series, opened a later volume with no question); a
--- book two series hold is judged by the first of them, as directionOf does.
--- With `in_group` a series, that one alone is asked.
--- @return table held { [file] = true }, table judged (every book of the series asked)
local function heldBack(BookGroups, document_path, in_group)
    local held, judged = {}, {}
    local groups = in_group and BookGroups.isOrdered(in_group) and { in_group }
        or BookGroups.groupsFor(document_path)
    for _idx, group in ipairs(groups) do
        if BookGroups.isOrdered(group) then
            local rows = BookGroups.lookupBooksFor(document_path, true, group)
            local reach = laterReach(document_path, rows)
            for _j, row in ipairs(rows) do
                local later = row.direction == "later"
                if later and reach == 0 and not judged[row.file] then held[row.file] = true end
                if later and reach > 0 then reach = reach - 1 end
            end
            for _j, row in ipairs(rows) do judged[row.file] = true end
        end
    end
    return held, judged
end

--- A group book's X-Ray without what the held-back books gave to it (its
--- carried rows from them, their lines on its entries and rows): what a
--- later volume says comes no nearer through a book both are in a project
--- with. The parse itself when they gave nothing; else a copy, kept beside
--- the parse for as long as the same books are held back.
--- @param px table parsedXrayFor's
--- @param held table heldBack's
--- @param key string names the held-back books
local function withoutHeldBack(px, held, key)
    if next(held) == nil then return px.data end
    local kept = parsed_xray_memo[px.file]
    if kept and kept.view and kept.view.key == key then return kept.view.data end
    local data = require("koassistant.xray.xray_merge").withoutBooks(px.data, held)
    if kept then kept.view = { key = key, data = data } end
    return data
end

--- Every group book whose X-Ray may answer a lookup for this book, in rank
--- order (S4, ref #90; B419): BookGroups.lookupBooksFor's (the earlier books
--- of its series, the other books of all its projects, the later books of the
--- series), without the later ones the chain does not reach (heldBack).
--- Entries are parsedXrayFor's shape plus `direction` ("earlier" | "later" |
--- nil for a project's book); `data` is without what a held-back book gave to
--- it. Each book parses once per stamp; the walk itself is a stat per book
--- plus the chain predicate.
--- @param document_path string
--- @param opts table|nil { reveal = k } — the reader's confirmed reveals
---   (S5; ONE book per confirm since S7, 2026-09-04): past the chain's
---   reach, the first k X-Rayed later books join, flagged `revealed`
---   (books without an X-Ray have nothing to show and cost no confirm);
---   { group = one of the book's groups } = that group's books alone (the
---   series page, series_xray.lua);
---   { include_later = true } = every later book regardless (tests)
--- @return table list (possibly empty), string stamp (the books held back +
---   every listed book's stamp — memo keys carry it, so a status or
---   protection change anywhere in the chain re-indexes)
--- @return table bare The books in reach that have no X-Ray to answer with
function ActionCache.groupXrays(document_path, opts)
    local out, bare = {}, {}
    if not document_path then return out, "-", bare end
    local ok_bg, BookGroups = pcall(require, "koassistant.books.book_groups")
    if not ok_bg or type(BookGroups.lookupBooksFor) ~= "function" then return out, "-", bare end
    local rows = BookGroups.lookupBooksFor(document_path, true, opts and opts.group)
    if #rows == 0 then return out, "-", bare end
    parsed_xray_memo_walk = { [document_path] = true }
    for _idx, row in ipairs(rows) do parsed_xray_memo_walk[row.file] = true end
    local held = opts and opts.include_later and {} or heldBack(BookGroups, document_path, opts and opts.group)
    -- Which of them were confirmed is settled first: what an opened book gave
    -- to the others shows too
    local reveal_left, revealed = (opts and tonumber(opts.reveal)) or 0, {}
    for _idx, row in ipairs(rows) do
        if reveal_left > 0 and held[row.file] and ActionCache.parsedXrayFor(row.file) then
            reveal_left = reveal_left - 1
            held[row.file], revealed[row.file] = nil, true
        end
    end
    local names = {}
    for file in pairs(held) do names[#names + 1] = file end
    table.sort(names)
    local parts = { "held:" .. table.concat(names, ";") }
    for _idx, row in ipairs(rows) do
        if not held[row.file] then
            local px = ActionCache.parsedXrayFor(row.file)
            if px then
                local e = {}
                for k, v in pairs(px) do e[k] = v end
                e.data = withoutHeldBack(px, held, parts[1])
                e.direction = row.direction
                e.revealed = revealed[row.file]
                out[#out + 1] = e
                parts[#parts + 1] = (row.direction or "any") .. ":" .. px.stamp
            else
                bare[#bare + 1] = row.file
                parts[#parts + 1] = "-"
            end
        end
    end
    return out, table.concat(parts, "|"), bare
end

--- The X-Rayed later books held back from this book among those a lookup
--- would read (or the group handed in), nearest first, minus the first
--- `reveal` of them (the confirms already given on this search).
--- parsedXrayFor's shape: the search's offer names the book its next confirm
--- reads. `most` = stop once that many are found (each one is a parse).
local function heldBackLater(document_path, reveal, in_group, most)
    local out = {}
    if not document_path then return out end
    local ok_bg, BookGroups = pcall(require, "koassistant.books.book_groups")
    if not ok_bg or type(BookGroups.lookupBooksFor) ~= "function" then return out end
    local rows = BookGroups.lookupBooksFor(document_path, true, in_group)
    if #rows == 0 or rows[#rows].direction ~= "later" then return out end
    parsed_xray_memo_walk = {}
    for _idx, row in ipairs(rows) do parsed_xray_memo_walk[row.file] = true end
    local held = heldBack(BookGroups, document_path, in_group)
    local skip = tonumber(reveal) or 0
    for _idx, row in ipairs(rows) do
        local px = held[row.file] and ActionCache.parsedXrayFor(row.file)
        if px then
            if skip > 0 then skip = skip - 1 else out[#out + 1] = px end
            if most and #out >= most then break end
        end
    end
    return out
end

--- The X-Rayed later books the chain holds back from this book, as a set
--- { [file] = title } (G2, group hub plan 2026-09-06): the group members
--- popup lists them WITHOUT probing for the entity — knowing that a
--- character returns in a later volume is itself a spoiler — and probes
--- only after the named confirm. Of every series the book is in (heldBack),
--- since those surfaces list every group.
--- @param document_path string
--- @return table set (possibly empty)
function ActionCache.heldBackLaterFiles(document_path)
    local set = {}
    if not document_path then return set end
    local ok_bg, BookGroups = pcall(require, "koassistant.books.book_groups")
    if not ok_bg or type(BookGroups.groupsFor) ~= "function" then return set end
    local held, judged = heldBack(BookGroups, document_path)
    if next(held) == nil then return set end
    parsed_xray_memo_walk = judged
    for file in pairs(held) do
        local px = ActionCache.parsedXrayFor(file)
        if px then set[file] = px.title or file end
    end
    return set
end

--- What the other books of its groups say about ONE entity (G2, group hub
--- plan 2026-09-06): every book `groupXrays` allows — earlier books, later
--- books only as far as the chain reaches, every member of its projects —
--- holding an ACTIVE entry under any of the identity handles. The same walk
--- the lookups run on a miss, run on a hit; under protection nothing about
--- later books comes back, not even that one exists. Read-only, memoized
--- upstream (parsedXrayFor per book). Who is somebody else here is not it,
--- though they share a name (sameEntryFinder), nor is one of whom that is
--- not sure (a nickname they share, two there who fit alike; B1026): his text
--- would stand here as this one's.
--- @param document_path string
--- @param names table identity handles (name + aliases)
--- @param category_key string|nil the entity's own category (searched first)
--- @return table list { { file, title, direction, item, category_key, entry =
---   that book's X-Ray as saved }, ... }
function ActionCache.alsoInGroup(document_path, names, category_key)
    local out = {}
    if type(names) ~= "table" or #names == 0 then return out end
    local find = ActionCache.sameEntryFinder(document_path, names)
    for _idx, px in ipairs(ActionCache.groupXrays(document_path)) do
        local item, cat, _at, unsure = find(px.data, category_key)
        if item and not unsure then
            out[#out + 1] = { file = px.file, title = px.title, direction = px.direction,
                item = item, category_key = cat, entry = px.entry }
        end
    end
    return out
end

--- How many later books in the series have an X-Ray neither the chain nor
--- the `reveal` confirms so far reach from this book (S5/S6/S7, ref #90) —
--- 0 whenever the walk already reaches them all (every book before them
--- read or unprotected, no series) and for the last volume. The offer it
--- drives is shown regardless of hits, so the offer itself reveals nothing
--- about the query.
--- @param document_path string
--- @param reveal number|nil confirms already given on this search
--- @return number
function ActionCache.heldBackLaterXrays(document_path, reveal)
    return #heldBackLater(document_path, reveal)
end

--- The book the next confirm would reveal (S7): the nearest X-Rayed later
--- book past the chain's reach and the `reveal` books already revealed;
--- nil when nothing is held back. parsedXrayFor's shape (file, title, ...),
--- so the offer can name the book.
--- @param document_path string
--- @param reveal number|nil
--- @param in_group table|nil as groupXrays' `group`
--- @return table|nil
function ActionCache.nextHeldBackLaterXray(document_path, reveal, in_group)
    return heldBackLater(document_path, reveal, in_group, 1)[1]
end

--- The first group X-Ray in rank order (the nearest earlier book while
--- protected), with `more` = how many further group X-Rays exist and the
--- combined stamp; nil when none. Thin over groupXrays.
--- @param document_path string
--- @return table|nil { file, title, data, entry, direction, more, stamp }
function ActionCache.nearestGroupXray(document_path)
    local list, stamp = ActionCache.groupXrays(document_path)
    if #list == 0 then return nil end
    local res = {}
    for k, v in pairs(list[1]) do res[k] = v end
    res.more = #list - 1
    res.stamp = stamp
    return res
end

local exact_route_index = nil -- { path, key, set }

--- Would searchAll's EXACT mode match this query in ANY of the book's X-Rays
--- (main + sections, user search terms folded in)? Boolean route decision
--- only — the actual lookup re-parses through handleLocalXrayLookup.
--- @param document_path string
--- @param query string
--- @return boolean, string|nil the spelling that matched (query or opts.also)
--- B269 ladder-meta memo: rung coverages + stamps per ladder file stamp,
--- so the per-tap rung pick is arithmetic (the full ladder loads only when
--- the route index actually rebuilds)
local ladder_meta_memo = nil -- { path, key, rungs = {{p, stamp, intro, has_result}} }

function ActionCache.matchAnyXrayExact(document_path, query, opts)
    if not document_path or type(query) ~= "string" or query == "" then
        return false
    end
    -- P5: opts.include_ahead == false stands the ahead peek down (the
    -- Names from Later Pages setting; default on — callers read it per call).
    -- B269: the peek needs opts.position (0..1); without it there is none.
    local include_ahead = not (opts and opts.include_ahead == false)
        and type(opts and opts.position) == "number"
    local path = ActionCache.getPath(document_path)
    if not path then return false end
    -- S2 (ref #90): a book with NO cache file of its own can still route
    -- through its group's nearest X-Rayed predecessor — the reporter's
    -- "never X-Rayed this volume" case — so the missing-file return only
    -- fires when there is no predecessor either.
    local attr = lfs.attributes(path)
    if attr and attr.mode ~= "file" then return false end
    local group_list, group_stamp = ActionCache.groupXrays(document_path)
    if not attr and #group_list == 0 then return false end
    local key = attr and (tostring(attr.modification) .. "|" .. tostring(attr.size)) or "-"
    local alias_path = ActionCache.getUserAliasesPath(document_path)
    local aattr = alias_path and lfs.attributes(alias_path)
    if aattr then
        key = key .. "|" .. tostring(aattr.modification) .. "|" .. tostring(aattr.size)
    end
    -- Point-4: ONE built checkpoint ahead of the live artifact joins the
    -- route (the card's identification peek must FIRE for ahead-only
    -- entities). B269: the rung covering the reader's stretch, picked per
    -- call from a per-ladder-stamp meta memo; the PICKED rung's stamp joins
    -- the key, so moving into the next checkpoint's stretch re-indexes. The
    -- flag state joins the key either way, so a settings flip invalidates.
    local ahead_stamp
    if include_ahead then
        local ladder_path = ActionCache.getXrayLadderPath(document_path)
        local lattr = ladder_path and lfs.attributes(ladder_path)
        if lattr then
            local lkey = tostring(lattr.modification) .. "|" .. tostring(lattr.size)
            if not (ladder_meta_memo and ladder_meta_memo.path == ladder_path
                    and ladder_meta_memo.key == lkey) then
                local rungs = {}
                for _idx, rg in ipairs(ActionCache.getXrayLadder(document_path)) do
                    rungs[#rungs + 1] = { progress_decimal = rg.progress_decimal,
                        full_document = rg.full_document, intro = rg.intro,
                        result = rg.result and true or nil, stamp = tostring(rg.timestamp) }
                end
                ladder_meta_memo = { path = ladder_path, key = lkey, rungs = rungs }
            end
            local live_e = ActionCache.getXrayCache(document_path)
            local live_p = live_e and (live_e.full_document and 1.0
                or tonumber(live_e.progress_decimal)) or 0
            local pick = require("koassistant.xray.xray_auto").pickAheadRung(
                ladder_meta_memo.rungs, live_p, opts.position)
            ahead_stamp = pick and pick.stamp or nil
        end
    end
    key = key .. (ahead_stamp and ("|ahead:" .. ahead_stamp) or "|noahead")
    -- Predecessor tier (S2 Q4, ref #90): the nearest earlier X-Rayed book's
    -- handles join the route so its entities intercept/tap like local ones.
    -- Rank-free here by design — the SET only routes; the card router owns
    -- the order (live -> sections -> carried -> predecessor -> ahead).
    key = key .. "|group:" .. group_stamp
    -- B533 S3: the names the book's usage sets to capitals only
    local _auto, auto_sig = ActionCache.autoCaps(document_path)
    key = key .. "|caps:" .. auto_sig
    if not (exact_route_index and exact_route_index.path == path
            and exact_route_index.key == key) then
        local XrayParser = require("koassistant.xray.xray_parser")
        local set = {}
        local user_aliases = ActionCache.matchOverlay(document_path)
        local live_p = 0
        local main = ActionCache.getXrayCache(document_path)
        if main and main.result then
            live_p = main.full_document and 1.0
                or tonumber(main.progress_decimal) or 0
            local data = XrayParser.parse(main.result)
            if data then
                XrayParser.mergeUserAliases(data, user_aliases)
                XrayParser.foldExactHandles(data, set)
                -- Carried tier (S1, ref #90): the ledger's stub handles join
                -- the route UNCONDITIONALLY — earlier books are already-read
                -- content, so Names from Later Pages never gates them (Q8).
                -- The ledger lives inside the cache file, so the existing
                -- stamp key already invalidates on every ledger edit.
                XrayParser.foldLedgerHandles(data, set)
            end
        end
        for _idx, sec in ipairs(ActionCache.getSectionXrays(document_path)) do
            local data = sec.data and sec.data.result
                and XrayParser.parse(sec.data.result)
            if data then
                XrayParser.mergeUserAliases(data, user_aliases)
                XrayParser.foldExactHandles(data, set)
            end
        end
        local ahead
        if ahead_stamp then
            for _idx, rg in ipairs(ActionCache.getXrayLadder(document_path)) do
                if tostring(rg.timestamp) == ahead_stamp then ahead = rg end
            end
        end
        if ahead and ahead.result then
            local data = XrayParser.parse(ahead.result)
            if data then
                XrayParser.mergeUserAliases(data, user_aliases)
                XrayParser.foldExactHandles(data, set)
            end
        end
        -- S4: every group book the direction rule allows (earlier first,
        -- later only when unprotected, every member of a project) folds in
        for _idx, g in ipairs(group_list) do
            XrayParser.foldExactHandles(g.data, set)
            XrayParser.foldLedgerHandles(g.data, set)
        end
        exact_route_index = { path = path, key = key, set = set }
    end
    local XrayParser = require("koassistant.xray.xray_parser")
    if XrayParser.matchExactHandle(exact_route_index.set, query) then
        return true, query
    end
    -- opts.also: a second spelling tried against the same index (the
    -- dictionary wrapper's cleaned word), so one tap never pays for the
    -- stats and ladder read above twice
    local also = opts and opts.also
    if type(also) == "string" and also ~= "" and also ~= query
            and XrayParser.matchExactHandle(exact_route_index.set, also) then
        return true, also
    end
    return false
end

function ActionCache.searchAllXrays(document_path, query, doc, opts)
    if not document_path or not query or query == "" then return {} end

    local XrayParser = require("koassistant.xray.xray_parser")
    local sections = ActionCache.getSectionXrays(document_path)
    local main = ActionCache.getXrayCache(document_path)
    local current_page = getCurrentPageFromDoc(doc)
    local all_results = {}
    -- User search terms must match here too, not only in the browser — this is
    -- the matcher behind highlight-menu lookup AND the #63 conditional bypass
    -- (F1, xray_marking_plan.md; one sidecar read serves every parse below),
    -- with the automatic capitals (B533 S3)
    local user_aliases = ActionCache.matchOverlay(document_path)

    -- Search main X-Ray
    if main and main.result then
        local data = XrayParser.parse(main.result)
        if data then
            XrayParser.mergeUserAliases(data, user_aliases)
            local results = XrayParser.searchAll(data, query, opts)
            if #results > 0 then
                table.insert(all_results, {
                    key = ActionCache.XRAY_CACHE_KEY,
                    label = nil, -- signals "Main X-Ray" to caller
                    is_section = false,
                    scope_summary = nil,
                    results = results,
                    cache_entry = main,
                    _sort_page = -1, -- always first
                })
            end
        end
    end

    -- Search each section X-Ray
    for _idx, sec in ipairs(sections) do
        local data = XrayParser.parse(sec.data.result)
        if data then
            XrayParser.mergeUserAliases(data, user_aliases)
            local results = XrayParser.searchAll(data, query, opts)
            if #results > 0 then
                local sp, ep = getSectionPageRange(sec.data, doc)
                local in_range = sp and ep and current_page
                    and current_page >= sp and current_page <= ep
                local page_summary = sec.data.scope_page_summary
                -- Reconvert if doc available
                if doc and doc.getPageFromXPointer and sec.data.scope_start_xpointer then
                    page_summary = ActionCache.reconvertPageSummary(sec.data, doc)
                end
                table.insert(all_results, {
                    key = sec.key,
                    label = sec.label,
                    is_section = true,
                    scope_summary = page_summary,
                    -- The range in this layout (B503), for the browser's scope
                    scope_start = sp,
                    scope_end = ep,
                    in_range = in_range,
                    results = results,
                    cache_entry = sec.data,
                    _sort_page = sp or 0,
                })
            end
        end
    end

    -- Sort: main first (sort_page=-1), in-range sections next, then chronological
    table.sort(all_results, function(a, b)
        -- Main always first
        if not a.is_section then return true end
        if not b.is_section then return false end
        -- In-range sections before out-of-range
        if a.in_range and not b.in_range then return true end
        if not a.in_range and b.in_range then return false end
        -- Chronological by start page
        return a._sort_page < b._sort_page
    end)

    return all_results
end

--- Find sections matching the current reading position for a given prefix.
--- @param document_path string The document file path
--- @param doc table Document object (needed for page position check)
--- @param prefix string|nil Section prefix (defaults to SECTION_XRAY_PREFIX for backward compat)
--- @return table Array of matching section entries from getSections()
function ActionCache.findMatchingSections(document_path, doc, prefix)
    if not document_path or not doc then return {} end
    local current_page = getCurrentPageFromDoc(doc)
    if not current_page then return {} end

    local sections = ActionCache.getSections(document_path, prefix or ActionCache.SECTION_XRAY_PREFIX)
    local matching = {}
    for _idx, sec in ipairs(sections) do
        local sp, ep = getSectionPageRange(sec.data, doc)
        if sp and ep and current_page >= sp and current_page <= ep then
            table.insert(matching, sec)
        end
    end
    return matching
end

--- Find the best section artifact covering a picked part of the book (scope).
--- Used to match an existing section summary/artifact against a user-picked section scope.
--- Priority: exact match > containing match. Most recent wins ties.
--- @param document_path string The document file path
--- @param doc table Document object (needed for xpointer-based page conversion)
--- @param prefix string Section prefix (e.g., SECTION_PREFIXES.summary)
--- @param scope table { start_page, end_page, starts_at, ends_at }, as it was picked
--- @param opts table|nil { exact = true }: only one of exactly this part
---   (would a new result take its place? One inside a longer one does not);
---   contents = the book's table of contents (ContextExtractor.contents), which
---   tells the sections of one page apart (ScopeResolver.holds)
--- @return table|nil Best matching section { key, label, data } or nil
function ActionCache.findBestSectionForScope(document_path, doc, prefix, scope, opts)
    if not document_path or not prefix or not (scope and scope.start_page and scope.end_page) then return nil end
    local sections = ActionCache.getSections(document_path, prefix)
    if #sections == 0 then return nil end

    local holds = require("koassistant.request.scope_resolver").holds
    local best_exact, best_containing
    for _idx, sec in ipairs(sections) do
        local sp, ep = getSectionPageRange(sec.data, doc)
        if sp and ep then
            local how = holds({ start_page = sp, end_page = ep, heading = sec.data.scope_heading,
                next_heading = sec.data.scope_next_heading }, scope, opts and opts.contents)
            if how == "same" then
                -- Exact match: prefer most recent
                if not best_exact or (sec.data.timestamp or 0) > (best_exact.data.timestamp or 0) then
                    best_exact = sec
                end
            elseif how then
                -- Containing match: prefer tightest fit (smallest range), then most recent
                local range = ep - sp
                if not best_containing then
                    best_containing = sec
                    best_containing._range = range
                else
                    local prev_range = best_containing._range
                    if range < prev_range or (range == prev_range and (sec.data.timestamp or 0) > (best_containing.data.timestamp or 0)) then
                        best_containing = sec
                        best_containing._range = range
                    end
                end
            end
        end
    end

    local result = best_exact
    if not result and not (opts and opts.exact) then result = best_containing end
    if result then
        result._range = nil  -- clean up temporary field
    end
    return result
end

return ActionCache
