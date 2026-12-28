--[[--
Pinned Artifacts module for KOAssistant

Manages user-pinned chat response snapshots. Pinned artifacts are read-only
snapshots stored alongside a book (sidecar) or in settings dir (general/library).
They appear in the artifact browser with a pin indicator, distinct from
AI-generated cached artifacts.

Storage locations:
- Book context: sidecar_dir/koassistant_pinned.lua
- General context: settings_dir/koassistant_pinned_general.lua
- Library context: settings_dir/koassistant_pinned_library.lua

@module koassistant.artifacts.pinned_manager
]]

local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")

local PinnedManager = {}

-- Pinned format version
local PINNED_VERSION = 1

-- File paths for non-book contexts
PinnedManager.GENERAL_PINNED_FILE = DataStorage:getSettingsDir() .. "/koassistant_pinned_general.lua"
PinnedManager.LIBRARY_PINNED_FILE = DataStorage:getSettingsDir() .. "/koassistant_pinned_library.lua"

-- Migration: rename old multi-book pinned file to new library pinned file
do
    local old_file = DataStorage:getSettingsDir() .. "/koassistant_pinned_multi_book.lua"
    local new_file = PinnedManager.LIBRARY_PINNED_FILE
    if lfs.attributes(old_file, "mode") == "file" and not lfs.attributes(new_file, "mode") then
        os.rename(old_file, new_file)
        logger.info("KOAssistant: Migrated multi-book pinned file to library pinned file")
    end
end

-- Special path constants (match chat history convention)
PinnedManager.GENERAL_KEY = "__GENERAL_CHATS__"
PinnedManager.LIBRARY_KEY = "__LIBRARY_CHATS__"

--- Find a safe long string delimiter that won't appear in the text.
--- @param content string The content to wrap
--- @return number equals Number of = signs needed
local function findSafeDelimiter(content)
    if not content then return 2 end
    for equals = 2, 10 do
        local closing = "]" .. string.rep("=", equals) .. "]"
        if not content:find(closing, 1, true) then
            return equals
        end
    end
    return 10
end

--- Write a long string field safely using delimiter escaping.
--- @param file file File handle
--- @param indent string Indentation prefix
--- @param field_name string Field name
--- @param value string The string value
local function writeLongString(file, indent, field_name, value)
    local text = value or ""
    local eq_count = findSafeDelimiter(text)
    local eq_str = string.rep("=", eq_count)
    file:write(string.format("%s%s = [%s[\n", indent, field_name, eq_str))
    file:write(text)
    -- Guard newline before the closer so content ending in "]==" can't fuse into a
    -- premature "]==]" and corrupt the file. Mirrors koassistant/artifacts/action_cache.lua saveCache.
    file:write(string.format("\n]%s],\n", eq_str))
end

--- Get storage file path for a given context.
--- @param document_path string Document path or special key
--- @return string|nil path The file path, or nil if invalid
function PinnedManager.getPath(document_path)
    if not document_path then return nil end
    if document_path == PinnedManager.GENERAL_KEY then
        return PinnedManager.GENERAL_PINNED_FILE
    elseif document_path == PinnedManager.LIBRARY_KEY then
        return PinnedManager.LIBRARY_PINNED_FILE
    else
        local sidecar_dir = DocSettings:getSidecarDir(document_path)
        return sidecar_dir .. "/koassistant_pinned.lua"
    end
end

--- Check alternate storage mode locations for a sidecar file (lazy migration on mode switch)
--- Only applies to book-context paths (not general/library which use settings dir)
--- @param document_path string The document file path
--- @param current_path string The expected path in current storage mode
--- @param filename string The sidecar filename
--- @return boolean migrated Whether a file was migrated to current_path
local function migrateSidecarIfNeeded(document_path, current_path, filename)
    -- Skip for non-book contexts (stored in settings dir, not sidecar)
    if document_path == PinnedManager.GENERAL_KEY
        or document_path == PinnedManager.LIBRARY_KEY then
        return false
    end
    -- the shared registry recipe (storage sweep 2026-09-03)
    return require("koassistant.storage.storage_registry").migrateSidecarFile(document_path, current_path, filename)
end

--- The pins of one pin file, by its path (a store's own file, or the copy a
--- backup holds). nil when it cannot be read as a pin list.
--- @param path string
--- @return table|nil Array of pinned entries
function PinnedManager.readFile(path)
    local ok, data = pcall(dofile, path)
    if not (ok and type(data) == "table") then return nil end
    -- writeLongString writes a guard "\n" before each long-string closer. Lua strips the
    -- leading newline after "[==[" but keeps the trailing guard, so strip exactly one
    -- trailing newline from each long-string field to make the round-trip lossless.
    for _idx, entry in ipairs(data) do
        if type(entry) == "table" then
            if type(entry.result) == "string" and entry.result:sub(-1) == "\n" then
                entry.result = entry.result:sub(1, -2)
            end
            if type(entry.user_prompt) == "string" and entry.user_prompt:sub(-1) == "\n" then
                entry.user_prompt = entry.user_prompt:sub(1, -2)
            end
        end
    end
    return data
end

--- Load pinned artifacts from file.
--- @param document_path string Document path or special key
--- @return table Array of pinned entries
local function loadPinned(document_path)
    local path = PinnedManager.getPath(document_path)
    if not path then return {} end

    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        -- Try alternate storage mode locations (lazy migration on mode switch)
        if not migrateSidecarIfNeeded(document_path, path, "koassistant_pinned.lua") then
            return {}
        end
    end

    local data = PinnedManager.readFile(path)
    if data then return data end
    logger.warn("KOAssistant PinnedManager: Failed to load:", path)
    return {}
end

--- Write a pin list to a pin file, by its path, with safe serialization (the
--- store's own writer; a restore in Merge mode writes the merged list with it).
--- @param path string
--- @param pinned table Array of pinned entries
--- @return boolean success
function PinnedManager.writeFile(path, pinned)
    -- Ensure directory exists
    local util = require("util")
    local dir = path:match("(.*/)")
    if dir then
        util.makePath(dir)
    end

    -- Written to a temp file and renamed over the old one, as saveCache does:
    -- a cut-off write never tears the reader's pins (sweep 2026-11-06)
    local tmp_path = path .. ".tmp"
    local file, err = io.open(tmp_path, "w")
    if not file then
        logger.err("KOAssistant PinnedManager: Failed to open for writing:", err)
        return false
    end

    file:write("return {\n")
    for _idx, entry in ipairs(pinned) do
        if type(entry) == "table" then
            file:write("    {\n")
            file:write(string.format("        id = %q,\n", entry.id or ""))
            file:write(string.format("        action_id = %q,\n", entry.action_id or "chat"))
            file:write(string.format("        action_text = %q,\n", entry.action_text or ""))
            if entry.name then
                file:write(string.format("        name = %q,\n", entry.name))
            end
            file:write(string.format("        timestamp = %s,\n", tostring(entry.timestamp or 0)))
            file:write(string.format("        model = %q,\n", entry.model or ""))
            -- The data stamps and the provider (B395 slice 5): the chat about a
            -- pin and the Attach pick judge them; the writer dropped them until
            -- 2026-11-06, so every pin read as text-built from an unknown provider
            if type(entry.provider) == "string" then
                file:write(string.format("        provider = %q,\n", entry.provider))
            end
            -- The chat the answer was pinned from, by the id it is saved under
            -- (the way back to it; nothing opens it yet)
            if type(entry.chat_id) == "string" and entry.chat_id ~= "" then
                file:write(string.format("        chat_id = %q,\n", entry.chat_id))
            end
            for _k, key in ipairs({ "used_book_text", "used_highlights", "used_annotations", "used_notebook" }) do
                if type(entry[key]) == "boolean" then
                    file:write(string.format("        %s = %s,\n", key, tostring(entry[key])))
                end
            end
            file:write(string.format("        context_type = %q,\n", entry.context_type or "book"))
            file:write(string.format("        version = %s,\n", tostring(entry.version or PINNED_VERSION)))
            if entry.book_title then
                file:write(string.format("        book_title = %q,\n", entry.book_title))
            end
            if entry.book_author then
                file:write(string.format("        book_author = %q,\n", entry.book_author))
            end
            if entry.document_path then
                file:write(string.format("        document_path = %q,\n", entry.document_path))
            end
            -- Long string fields (may contain special characters)
            writeLongString(file, "        ", "result", entry.result)
            writeLongString(file, "        ", "user_prompt", entry.user_prompt)
            file:write("    },\n")
        end
    end
    file:write("}\n")
    local closed = file:close()
    if not closed or not os.rename(tmp_path, path) then
        logger.warn("KOAssistant PinnedManager: pinned write failed, the old file is kept:", path)
        os.remove(tmp_path)
        return false
    end
    return true
end

--- Save pinned artifacts to file with safe serialization.
--- @param document_path string Document path or special key
--- @param pinned table Array of pinned entries
--- @return boolean success
local function savePinned(document_path, pinned)
    local path = PinnedManager.getPath(document_path)
    if not path then return false end
    if not PinnedManager.writeFile(path, pinned) then return false end
    require("koassistant.storage.book_sync").touched(document_path, "results")
    logger.dbg("KOAssistant PinnedManager: Saved pinned for", document_path)
    return true
end

--- A moved book's path in pinned items (B504, the move sweep): every entry
--- naming an old path names the new one; nothing else changes.
--- @param document_path string Document path or special key (the store)
--- @param moves table { [old_path] = new_path }
--- @return boolean saved
function PinnedManager.rekeyPaths(document_path, moves)
    local pinned = loadPinned(document_path)
    local changed = false
    for _idx, entry in ipairs(pinned) do
        if type(entry) == "table" and type(entry.document_path) == "string"
                and moves[entry.document_path] then
            entry.document_path = moves[entry.document_path]
            changed = true
        end
    end
    if not changed then return false end
    return savePinned(document_path, pinned)
end

--- Update the pinned index in G_reader_settings.
--- Tracks count and last modified timestamp per document.
--- @param document_path string Document path or special key
--- @param pinned table|nil Array of pinned entries (nil = removed)
--- @param opts table|nil { no_flush = true } to skip G_reader_settings:flush()
local function updatePinnedIndex(document_path, pinned, opts)
    local index = G_reader_settings:readSetting("koassistant_pinned_index", {})

    local changed = false
    if pinned and #pinned > 0 then
        -- Find latest timestamp
        local latest = 0
        for _idx, entry in ipairs(pinned) do
            if (entry.timestamp or 0) > latest then
                latest = entry.timestamp or 0
            end
        end
        local prev = index[document_path]
        if not prev or prev.count ~= #pinned or prev.modified ~= latest then
            index[document_path] = { count = #pinned, modified = latest }
            changed = true
        end
    elseif index[document_path] then
        index[document_path] = nil
        changed = true
    end

    if changed then
        G_reader_settings:saveSetting("koassistant_pinned_index", index)
        if not (opts and opts.no_flush) then
            G_reader_settings:flush()
        end
    end
end

--- Refresh the pinned index entry for one document by loading its pinned file.
--- Read-driven heal (issue #92): used by heal-on-open and the index rebuilder;
--- updatePinnedIndex only writes on change.
--- @param document_path string The document file path
--- @param opts table|nil { no_flush = true } to skip G_reader_settings:flush()
function PinnedManager.refreshIndex(document_path, opts)
    if not document_path then return end
    updatePinnedIndex(document_path, loadPinned(document_path), opts)
end

--- Invalidate file browser dialog row cache so pin changes are reflected.
--- The file browser caches button rows per-file; pin add/remove must clear it.
local function invalidateFileDialogCache()
    local ok1, FileManager = pcall(require, "apps/filemanager/filemanager")
    if ok1 and FileManager.instance and FileManager.instance.koassistant then
        FileManager.instance.koassistant._file_dialog_row_cache = { file = nil, rows = nil }
    end
    local ok2, ReaderUI = pcall(require, "apps/reader/readerui")
    if ok2 and ReaderUI.instance and ReaderUI.instance.koassistant then
        ReaderUI.instance.koassistant._file_dialog_row_cache = { file = nil, rows = nil }
    end
end

--- Add a pinned artifact.
--- @param document_path string Document path or special key
--- @param entry table Pinned entry (must include id, result, action_text, etc.)
--- @return boolean success
function PinnedManager.addPin(document_path, entry)
    if not document_path or not entry or not entry.result then
        return false
    end
    entry.version = PINNED_VERSION
    entry.timestamp = entry.timestamp or os.time()

    local pinned = loadPinned(document_path)
    table.insert(pinned, entry)
    return PinnedManager.saveAll(document_path, pinned)
end

--- Write a store's whole list, with what lists it: an empty one leaves no file.
--- @param document_path string Document path or special key
--- @param pinned table Array of pinned entries
--- @return boolean success
function PinnedManager.saveAll(document_path, pinned)
    local ok
    if #pinned == 0 then
        local path = PinnedManager.getPath(document_path)
        if path then
            os.remove(path)
            require("koassistant.storage.book_sync").touched(document_path, "results")
            ok = true
        end
    else
        ok = savePinned(document_path, pinned)
    end
    if ok then
        updatePinnedIndex(document_path, #pinned > 0 and pinned or nil)
        invalidateFileDialogCache()
    end
    return ok or false
end

--- Remove a pinned artifact by ID.
--- @param document_path string Document path or special key
--- @param pin_id string The pin ID to remove
--- @return boolean success
function PinnedManager.removePin(document_path, pin_id)
    if not document_path or not pin_id then return false end

    local pinned = loadPinned(document_path)
    local found = false
    for i = #pinned, 1, -1 do
        if pinned[i].id == pin_id then
            table.remove(pinned, i)
            found = true
            break
        end
    end

    if not found then return false end
    return PinnedManager.saveAll(document_path, pinned)
end

--- Update fields on an existing pinned artifact.
--- @param document_path string Document path or special key
--- @param pin_id string The pin ID to update
--- @param updates table Key-value pairs to merge into the entry
--- @return boolean success
function PinnedManager.updatePin(document_path, pin_id, updates)
    if not document_path or not pin_id or not updates then return false end

    local pinned = loadPinned(document_path)
    for _idx, entry in ipairs(pinned) do
        if entry.id == pin_id then
            for k, v in pairs(updates) do
                entry[k] = v
            end
            return savePinned(document_path, pinned) or false
        end
    end
    return false
end

--- Get all pinned artifacts for a document.
--- @param document_path string Document path or special key
--- @return table Array of pinned entries (newest first)
function PinnedManager.getPinnedForDocument(document_path)
    local pinned = loadPinned(document_path)
    -- Sort newest first
    table.sort(pinned, function(a, b)
        return (a.timestamp or 0) > (b.timestamp or 0)
    end)
    return pinned
end

--- Get general pinned artifacts.
--- @return table Array of pinned entries
function PinnedManager.getGeneralPinned()
    return PinnedManager.getPinnedForDocument(PinnedManager.GENERAL_KEY)
end

--- Get library pinned artifacts.
--- @return table Array of pinned entries
function PinnedManager.getLibraryPinned()
    return PinnedManager.getPinnedForDocument(PinnedManager.LIBRARY_KEY)
end

--- Get pinned count for a document (from index, no file I/O).
--- @param document_path string Document path or special key
--- @return number count
function PinnedManager.getPinnedCount(document_path)
    local index = G_reader_settings:readSetting("koassistant_pinned_index", {})
    local entry = index[document_path]
    return entry and entry.count or 0
end

--- Check if any pinned artifacts exist for a document.
--- @param document_path string Document path or special key
--- @return boolean
function PinnedManager.hasPinned(document_path)
    return PinnedManager.getPinnedCount(document_path) > 0
end

--- Get full pinned index (all documents with pinned artifacts).
--- @return table { [document_path] = { count, modified } }
function PinnedManager.getPinnedIndex()
    return G_reader_settings:readSetting("koassistant_pinned_index", {})
end

--- Generate a unique pin ID.
--- @return string id Format: "pin_<timestamp>_<random>"
function PinnedManager.generateId()
    return "pin_" .. os.time() .. "_" .. tostring(math.random(100000, 999999))
end

return PinnedManager
