local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local logger = require("koassistant.core.logger")
local lfs = require("libs/libkoreader-lfs")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local DocSettings = require("docsettings")
local SafeDocSettings = require("koassistant.storage.doc_settings")
local BookStore = require("koassistant.storage.book_store")
local JSON = require("json")
local StorageRegistry = require("koassistant.storage.storage_registry")

-- Get plugin directory by normalizing the path
local function getPluginDir()
    local data_dir = DataStorage:getDataDir()
    -- data_dir is typically: /path/to/koreader
    -- plugin_dir should be: /path/to/koreader/plugins/koassistant.koplugin
    -- Some KOReader installs use: /path/to/.adds/koreader
    -- In that case plugins are in: /path/to/.adds/koreader/../plugins/koassistant.koplugin

    -- Try direct path first (most common)
    local direct_path = data_dir .. "/plugins/koassistant.koplugin"
    if lfs.attributes(direct_path .. "/main.lua", "mode") == "file" then
        return direct_path
    end

    -- Try parent directory (e-reader installations)
    local parent_path = data_dir:gsub("/[^/]+$", "") .. "/plugins/koassistant.koplugin"
    if lfs.attributes(parent_path .. "/main.lua", "mode") == "file" then
        return parent_path
    end

    -- Fallback to current method (with ..)
    return data_dir .. "/../plugins/koassistant.koplugin"
end

-- Did an os.execute() call succeed?
-- LuaJIT is Lua 5.1: os.execute returns ONE number (0 = success, 256 = the
-- shell's exit 1). Lua 5.2+ returns (true|nil, "exit"|"signal", code). Checking
-- only the 5.2 shape reads 256 as truthy, so every failed command on device
-- reported success (issue #110).
local function shellOk(a, b, c)
    if type(a) == "number" then
        return a == 0
    end
    if not a then
        return false
    end
    if b == "exit" and c ~= 0 then
        return false
    end
    return true
end

local BackupManager = {
    BACKUP_DIR = DataStorage:getDataDir() .. "/koassistant_backups",
    BACKUP_VERSION = "1.0",
    PLUGIN_DIR = getPluginDir(),
    SETTINGS_DIR = DataStorage:getSettingsDir(),
    CHAT_DIR = DataStorage:getDataDir() .. "/koassistant_chats",
    RESTORE_POINT_RETENTION_DAYS = 7,
    LOCK_FILE = DataStorage:getDataDir() .. "/koassistant_backups/.backup_lock",
    LOCK_TIMEOUT = 300,  -- 5 minutes
}

function BackupManager:new()
    local manager = {}
    setmetatable(manager, self)
    self.__index = self

    -- Ensure backup directory exists
    self:_ensureBackupDirectory()

    -- Clean up stale temp directories and locks
    self:_cleanupStaleTempDirs()
    self:_cleanupStaleLocks()

    -- Log paths for debugging
    logger.dbg("BackupManager: PLUGIN_DIR =", self.PLUGIN_DIR)
    logger.dbg("BackupManager: Domains dir exists:", lfs.attributes(self.PLUGIN_DIR .. "/domains", "mode"))
    logger.dbg("BackupManager: Behaviors dir exists:", lfs.attributes(self.PLUGIN_DIR .. "/behaviors", "mode"))

    return manager
end

-- Ensure backup directory exists
function BackupManager:_ensureBackupDirectory()
    if not lfs.attributes(self.BACKUP_DIR, "mode") then
        logger.info("BackupManager: Creating backup directory: " .. self.BACKUP_DIR)
        lfs.mkdir(self.BACKUP_DIR)
    end
end

-- Sanitize path for shell command usage
-- CRITICAL: Prevents command injection via malicious filenames
function BackupManager:_sanitizePath(path)
    if not path then
        return nil, "Path is nil"
    end

    -- Check for dangerous characters that could enable command injection
    -- Double quotes, backticks, dollar signs, backslashes, semicolons
    if path:match('["`$\\;]') then
        logger.err("BackupManager: Dangerous characters detected in path:", path)
        return nil, "Path contains dangerous characters"
    end

    -- Check for command substitution patterns
    if path:match("$%(") or path:match("%$%{") then
        logger.err("BackupManager: Command substitution detected in path:", path)
        return nil, "Path contains command substitution"
    end

    return path
end

-- Acquire lock for backup/restore operations
function BackupManager:_acquireLock()
    -- Check if lock exists
    local lock_attr = lfs.attributes(self.LOCK_FILE, "mode")
    if lock_attr == "file" then
        -- Check if lock is stale (older than LOCK_TIMEOUT)
        local mtime = lfs.attributes(self.LOCK_FILE, "modification")
        if mtime and (os.time() - mtime < self.LOCK_TIMEOUT) then
            logger.warn("BackupManager: Another backup operation is in progress")
            return false, "Another backup or restore operation is in progress. Please wait."
        else
            logger.info("BackupManager: Removing stale lock file")
            os.remove(self.LOCK_FILE)
        end
    end

    -- Create lock file
    local lock_file = io.open(self.LOCK_FILE, "w")
    if not lock_file then
        logger.err("BackupManager: Failed to create lock file")
        return false, "Failed to acquire lock"
    end
    lock_file:write(tostring(os.time()))
    lock_file:close()

    logger.dbg("BackupManager: Lock acquired")
    return true
end

-- Release lock after backup/restore operation
function BackupManager:_releaseLock()
    if lfs.attributes(self.LOCK_FILE, "mode") == "file" then
        os.remove(self.LOCK_FILE)
        logger.dbg("BackupManager: Lock released")
    end
end

-- Clean up stale lock files (called on init)
function BackupManager:_cleanupStaleLocks()
    local lock_attr = lfs.attributes(self.LOCK_FILE, "mode")
    if lock_attr == "file" then
        local mtime = lfs.attributes(self.LOCK_FILE, "modification")
        if mtime and (os.time() - mtime > self.LOCK_TIMEOUT) then
            logger.info("BackupManager: Cleaning up stale lock file")
            os.remove(self.LOCK_FILE)
        end
    end
end

-- Clean up stale temporary directories (called on init)
function BackupManager:_cleanupStaleTempDirs()
    if not lfs.attributes(self.BACKUP_DIR, "mode") then
        return
    end

    local current_time = os.time()
    local TEMP_MAX_AGE = 3600  -- 1 hour

    for entry in lfs.dir(self.BACKUP_DIR) do
        if entry:match("^%.temp_") then
            local temp_path = self.BACKUP_DIR .. "/" .. entry
            local attr = lfs.attributes(temp_path, "mode")

            if attr == "directory" then
                local mtime = lfs.attributes(temp_path, "modification")
                if mtime and (current_time - mtime > TEMP_MAX_AGE) then
                    logger.info("BackupManager: Cleaning up stale temp directory:", entry)
                    -- Use sanitized path for cleanup
                    local safe_path, err = self:_sanitizePath(temp_path)
                    if safe_path then
                        os.execute(string.format('rm -rf "%s"', safe_path))
                    else
                        logger.err("BackupManager: Cannot clean temp dir - path sanitization failed:", err)
                    end
                end
            end
        end
    end
end

-- Safely remove temporary directory with sanitization
function BackupManager:_removeTempDir(temp_dir)
    local safe_temp, err = self:_sanitizePath(temp_dir)
    if safe_temp then
        os.execute(string.format('rm -rf "%s"', safe_temp))
    else
        logger.err("BackupManager: Cannot remove temp dir - path sanitization failed:", err)
    end
end

-- Generate timestamp string for filenames
function BackupManager:_getTimestamp()
    local now = os.date("*t")
    return string.format("%04d%02d%02d_%02d%02d%02d",
        now.year, now.month, now.day, now.hour, now.min, now.sec)
end

-- Get human-readable date string
function BackupManager:_getDateString(timestamp)
    if timestamp then
        local t = os.date("*t", timestamp)
        return os.date("%Y-%m-%d %H:%M:%S", timestamp)
    end
    return os.date("%Y-%m-%d %H:%M:%S")
end

-- Get directory size recursively
function BackupManager:_getDirectorySize(path)
    local total_size = 0

    if not lfs.attributes(path, "mode") then
        return 0
    end

    for entry in lfs.dir(path) do
        if entry ~= "." and entry ~= ".." then
            local full_path = path .. "/" .. entry
            local attr = lfs.attributes(full_path)

            if attr then
                if attr.mode == "file" then
                    total_size = total_size + attr.size
                elseif attr.mode == "directory" then
                    total_size = total_size + self:_getDirectorySize(full_path)
                end
            end
        end
    end

    return total_size
end

-- Get file size
function BackupManager:_getFileSize(path)
    local attr = lfs.attributes(path)
    if attr and attr.mode == "file" then
        return attr.size
    end
    return 0
end

-- Format size in human-readable format
function BackupManager:_formatSize(bytes)
    if bytes < 1024 then
        return string.format("%d B", bytes)
    elseif bytes < 1024 * 1024 then
        return string.format("%.1f KB", bytes / 1024)
    elseif bytes < 1024 * 1024 * 1024 then
        return string.format("%.1f MB", bytes / (1024 * 1024))
    else
        return string.format("%.1f GB", bytes / (1024 * 1024 * 1024))
    end
end

-- Copy a single file
function BackupManager:_copyFile(src, dest)
    -- Sanitize paths before shell operation
    local safe_src, err_src = self:_sanitizePath(src)
    if not safe_src then
        logger.err("BackupManager: Source path sanitization failed:", err_src)
        return false, "Invalid source path: " .. err_src
    end

    local safe_dest, err_dest = self:_sanitizePath(dest)
    if not safe_dest then
        logger.err("BackupManager: Destination path sanitization failed:", err_dest)
        return false, "Invalid destination path: " .. err_dest
    end

    if not shellOk(os.execute(string.format('cp "%s" "%s"', safe_src, safe_dest))) then
        logger.warn("BackupManager: Failed to copy file: " .. src .. " -> " .. dest)
        return false
    end
    return true
end

-- Copy directory recursively
function BackupManager:_copyDirectory(src, dest, filter)
    -- Create destination directory
    if not lfs.attributes(dest, "mode") then
        local success, err = lfs.mkdir(dest)
        if not success then
            logger.err("BackupManager: Failed to create directory: " .. dest)
            return false, "Failed to create directory: " .. dest
        end
    end

    -- Copy files
    for entry in lfs.dir(src) do
        if entry ~= "." and entry ~= ".." then
            local src_path = src .. "/" .. entry
            local dest_path = dest .. "/" .. entry
            local attr = lfs.attributes(src_path)

            if attr then
                if attr.mode == "file" then
                    -- Apply filter if provided
                    if not filter or filter(entry, src_path) then
                        if not self:_copyFile(src_path, dest_path) then
                            return false, "Failed to copy file: " .. src_path
                        end
                    end
                elseif attr.mode == "directory" then
                    -- Recursively copy subdirectory
                    local success, err_msg = self:_copyDirectory(src_path, dest_path, filter)
                    if not success then
                        return false, err_msg
                    end
                end
            end
        end
    end

    return true
end

-- Create tar.gz archive
function BackupManager:_createArchive(source_dir, archive_path)
    -- Sanitize paths before shell operation
    local safe_source, err_source = self:_sanitizePath(source_dir)
    if not safe_source then
        logger.err("BackupManager: Source directory sanitization failed:", err_source)
        return false, "Invalid source directory: " .. err_source
    end

    local safe_archive, err_archive = self:_sanitizePath(archive_path)
    if not safe_archive then
        logger.err("BackupManager: Archive path sanitization failed:", err_archive)
        return false, "Invalid archive path: " .. err_archive
    end

    -- Use tar to create compressed archive
    -- -czf: create, compress with gzip, file
    -- -C: change to the source directory, so the archive holds its contents
    -- Let tar do the chdir instead of the shell: DataStorage:getDataDir() is the
    -- literal "." on every plain install (Kindle, Kobo, PocketBook, plain Linux),
    -- so a `cd` first would make the relative archive path resolve inside the
    -- source directory and tar could not create it (issue #110).
    local cmd = string.format('tar -czf "%s" -C "%s" .', safe_archive, safe_source)

    if not shellOk(os.execute(cmd)) then
        logger.err("BackupManager: Failed to create archive: " .. archive_path)
        return false, "Failed to create archive (tar command failed)"
    end

    -- The archive must actually be there. Without this an unnoticed tar failure
    -- reports a successful backup of 0 B (_getFileSize returns 0 for a file that
    -- does not exist).
    local attr = lfs.attributes(archive_path)
    if not attr or attr.mode ~= "file" or attr.size == 0 then
        logger.err("BackupManager: Archive missing or empty after tar: " .. archive_path)
        return false, "Failed to create archive (no archive was written)"
    end

    return true
end

-- Extract tar.gz archive (can extract specific files or all files)
function BackupManager:_extractArchive(archive_path, dest_dir, specific_file)
    -- Sanitize paths before shell operation
    local safe_archive, err_archive = self:_sanitizePath(archive_path)
    if not safe_archive then
        logger.err("BackupManager: Archive path sanitization failed:", err_archive)
        return false, "Invalid archive path: " .. err_archive
    end

    local safe_dest, err_dest = self:_sanitizePath(dest_dir)
    if not safe_dest then
        logger.err("BackupManager: Destination directory sanitization failed:", err_dest)
        return false, "Invalid destination directory: " .. err_dest
    end

    -- Ensure destination directory exists
    if not lfs.attributes(dest_dir, "mode") then
        local success, err = lfs.mkdir(dest_dir)
        if not success then
            return false, "Failed to create extraction directory: " .. dest_dir
        end
    end

    -- Use tar to extract
    -- -xzf: extract, uncompress with gzip, file
    -- -C: change to directory
    -- specific_file: optional, extract only this file (e.g., "manifest.json")
    local cmd
    if specific_file then
        -- Archives created with `tar ... .` store entries as `./name` on GNU
        -- tar, while older/platform archives may store `name`. Accept both.
        cmd = string.format(
            'tar -xzf "%s" -C "%s" "%s" 2>/dev/null || tar -xzf "%s" -C "%s" "./%s" 2>&1',
            safe_archive, safe_dest, specific_file,
            safe_archive, safe_dest, specific_file
        )
    else
        cmd = string.format('tar -xzf "%s" -C "%s"', safe_archive, safe_dest)
    end

    if not shellOk(os.execute(cmd)) then
        logger.err("BackupManager: Failed to extract archive: " .. archive_path)
        return false, "Failed to extract archive (tar command failed)"
    end

    return true
end

-- Simple JSON encoder (basic implementation for our needs)
function BackupManager:_encodeJSON(obj, indent)
    indent = indent or 0
    local indent_str = string.rep("  ", indent)
    local next_indent_str = string.rep("  ", indent + 1)

    if type(obj) == "table" then
        local is_array = true
        local count = 0
        for k, v in pairs(obj) do
            count = count + 1
            if type(k) ~= "number" or k ~= count then
                is_array = false
                break
            end
        end

        if is_array then
            -- Array
            local parts = {}
            for i, v in ipairs(obj) do
                table.insert(parts, next_indent_str .. self:_encodeJSON(v, indent + 1))
            end
            if #parts == 0 then
                return "[]"
            end
            return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent_str .. "]"
        else
            -- Object
            local parts = {}
            for k, v in pairs(obj) do
                local key = string.format('"%s"', tostring(k))
                table.insert(parts, next_indent_str .. key .. ": " .. self:_encodeJSON(v, indent + 1))
            end
            if #parts == 0 then
                return "{}"
            end
            return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent_str .. "}"
        end
    elseif type(obj) == "string" then
        -- Escape special characters
        local escaped = obj:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', '\\r'):gsub('\t', '\\t')
        return '"' .. escaped .. '"'
    elseif type(obj) == "number" then
        return tostring(obj)
    elseif type(obj) == "boolean" then
        return obj and "true" or "false"
    elseif obj == nil then
        return "null"
    else
        return '""'
    end
end

-- Simple JSON decoder (basic implementation for our needs)
function BackupManager:_decodeJSON(json_str)
    -- Remove whitespace
    json_str = json_str:gsub("^%s+", ""):gsub("%s+$", "")

    -- Parse value
    local function parse_value(str, pos)
        pos = pos or 1
        -- Skip whitespace
        while pos <= #str and str:sub(pos, pos):match("%s") do
            pos = pos + 1
        end

        if pos > #str then
            return nil, pos
        end

        local char = str:sub(pos, pos)

        -- Object
        if char == "{" then
            local obj = {}
            pos = pos + 1

            -- Skip whitespace
            while pos <= #str and str:sub(pos, pos):match("%s") do
                pos = pos + 1
            end

            if str:sub(pos, pos) == "}" then
                return obj, pos + 1
            end

            while pos <= #str do
                -- Parse key
                local key
                key, pos = parse_value(str, pos)

                -- Skip whitespace and colon
                while pos <= #str and (str:sub(pos, pos):match("%s") or str:sub(pos, pos) == ":") do
                    pos = pos + 1
                end

                -- Parse value
                local value
                value, pos = parse_value(str, pos)

                obj[key] = value

                -- Skip whitespace
                while pos <= #str and str:sub(pos, pos):match("%s") do
                    pos = pos + 1
                end

                -- Check for comma or end
                if str:sub(pos, pos) == "," then
                    pos = pos + 1
                elseif str:sub(pos, pos) == "}" then
                    return obj, pos + 1
                else
                    break
                end
            end

            return obj, pos

        -- Array
        elseif char == "[" then
            local arr = {}
            pos = pos + 1

            -- Skip whitespace
            while pos <= #str and str:sub(pos, pos):match("%s") do
                pos = pos + 1
            end

            if str:sub(pos, pos) == "]" then
                return arr, pos + 1
            end

            while pos <= #str do
                local value
                value, pos = parse_value(str, pos)
                table.insert(arr, value)

                -- Skip whitespace
                while pos <= #str and str:sub(pos, pos):match("%s") do
                    pos = pos + 1
                end

                -- Check for comma or end
                if str:sub(pos, pos) == "," then
                    pos = pos + 1
                elseif str:sub(pos, pos) == "]" then
                    return arr, pos + 1
                else
                    break
                end
            end

            return arr, pos

        -- String
        elseif char == '"' then
            pos = pos + 1
            local start_pos = pos
            local escaped = false

            while pos <= #str do
                char = str:sub(pos, pos)
                if escaped then
                    escaped = false
                elseif char == "\\" then
                    escaped = true
                elseif char == '"' then
                    local value = str:sub(start_pos, pos - 1)
                    -- Unescape
                    value = value:gsub('\\\\', '\\'):gsub('\\"', '"'):gsub('\\n', '\n'):gsub('\\r', '\r'):gsub('\\t', '\t')
                    return value, pos + 1
                end
                pos = pos + 1
            end

            return str:sub(start_pos, pos - 1), pos

        -- Number
        elseif char:match("[%d%-]") then
            local start_pos = pos
            while pos <= #str and str:sub(pos, pos):match("[%d%.eE%+%-]") do
                pos = pos + 1
            end
            local num_str = str:sub(start_pos, pos - 1)
            return tonumber(num_str), pos

        -- Boolean or null
        elseif str:sub(pos, pos + 3) == "true" then
            return true, pos + 4
        elseif str:sub(pos, pos + 4) == "false" then
            return false, pos + 5
        elseif str:sub(pos, pos + 3) == "null" then
            return nil, pos + 4
        end

        return nil, pos
    end

    local value = parse_value(json_str, 1)
    return value
end

-- Create manifest file
function BackupManager:_createManifest(options, counts)
    -- Get plugin version from _meta.lua
    local plugin_version = "unknown"
    local success, meta = pcall(dofile, self.PLUGIN_DIR .. "/_meta.lua")
    if success and meta and meta.version then
        plugin_version = meta.version
    end

    local timestamp = os.time()
    local manifest = {
        version = self.BACKUP_VERSION,
        plugin_version = plugin_version,
        timestamp = timestamp,
        created_date = self:_getDateString(timestamp),
        contents = {
            settings = options.include_settings or false,
            book_settings = options.include_settings or false,
            api_keys = options.include_api_keys or false,
            config_files = options.include_configs or false,
            domains = options.include_content or false,
            behaviors = options.include_content or false,
            chats = options.include_chats or false,
        },
        counts = counts or {},
        settings_schema_version = "2",
        notes = options.notes or "",
    }

    return self:_encodeJSON(manifest)
end

-- Parse manifest file
function BackupManager:_parseManifest(manifest_text)
    local success, manifest = pcall(function()
        return self:_decodeJSON(manifest_text)
    end)

    if not success or not manifest then
        logger.err("BackupManager: Failed to parse manifest")
        return nil, "Invalid or corrupted manifest file"
    end

    return manifest
end

-- Count items for manifest
function BackupManager:_countItems(options)
    local counts = {}

    -- Count domains
    if options.include_content then
        local domains_dir = self.PLUGIN_DIR .. "/domains"
        if lfs.attributes(domains_dir, "mode") == "directory" then
            local count = 0
            -- Dotfiles are not content: a macOS copy leaves a hidden "._name.md"
            -- beside every file, and the loaders skip them (#112)
            for entry in lfs.dir(domains_dir) do
                if entry:sub(1, 1) ~= "." and (entry:match("%.md$") or entry:match("%.txt$")) then
                    count = count + 1
                end
            end
            counts.domains = count
        else
            counts.domains = 0
        end

        -- Count behaviors
        local behaviors_dir = self.PLUGIN_DIR .. "/behaviors"
        if lfs.attributes(behaviors_dir, "mode") == "directory" then
            local count = 0
            for entry in lfs.dir(behaviors_dir) do
                if entry:sub(1, 1) ~= "." and (entry:match("%.md$") or entry:match("%.txt$")) then
                    count = count + 1
                end
            end
            counts.behaviors = count
        else
            counts.behaviors = 0
        end
    end

    -- Count chats
    if options.include_chats then
        local total_chats = 0

        local ChatHistoryManager = require("koassistant.chat.chat_history_manager")
        local chat_manager = ChatHistoryManager:new()

        -- v2: Count from chat index and general chats
        local chat_index = chat_manager:getChatIndex()

        for doc_path, info in pairs(chat_index) do
            total_chats = total_chats + (info.count or 0)
        end

        -- Add general chats
        local general_chats = chat_manager:getGeneralChats()
        total_chats = total_chats + #general_chats

        -- Add library chats
        local library_chats = chat_manager:getLibraryChats()
        total_chats = total_chats + #library_chats

        logger.dbg("BackupManager: Counted", total_chats, "chats (v2 storage)")

        counts.chats = total_chats
    end

    -- Count custom providers, models, behaviors from settings
    if options.include_settings then
        local settings = LuaSettings:open(self.SETTINGS_DIR .. "/koassistant_settings.lua")
        local features = settings:readSetting("features") or {}

        counts.custom_providers = 0
        if features.custom_providers then
            counts.custom_providers = #features.custom_providers
        end

        counts.custom_models = 0
        if features.custom_models then
            for provider, models in pairs(features.custom_models) do
                counts.custom_models = counts.custom_models + #models
            end
        end

        counts.custom_behaviors = 0
        if features.custom_behaviors then
            for _idx in pairs(features.custom_behaviors) do
                counts.custom_behaviors = counts.custom_behaviors + 1
            end
        end
    end

    return counts
end

-- Export every book's per-book settings (Track 37 koassistant_book_settings.lua)
-- as { [doc_path] = { key = value } }. Candidates = the index rebuilder's
-- discovery set; only books whose settings file holds something are listed.
function BackupManager:exportBookSettingsToTable()
    local out = {}
    local ok, IndexRebuilder = pcall(require, "koassistant.artifacts.index_rebuilder")
    if not ok or not IndexRebuilder.collectCandidates then return out end
    local features = LuaSettings:open(self.SETTINGS_DIR .. "/koassistant_settings.lua"):readSetting("features") or {}
    for _idx, doc_path in ipairs(IndexRebuilder.collectCandidates(features)) do
        if lfs.attributes(doc_path, "mode") == "file" then
            local store = BookStore.settings(doc_path)
            if store and not store:isEmpty() then
                local copy = {}
                for k, v in pairs(store.data) do copy[k] = v end
                out[doc_path] = copy
            end
        end
    end
    return out
end

-- Two lists of things the reader made, joined by id (a restore in Merge
-- mode, B660): an item both hold takes the backup's version in the device's
-- place, an item only the device holds stays, an item only the backup holds
-- is added after them. Before, the backup's list replaced the device's, and
-- everything made after the backup was gone.
local function mergeListById(current, backup)
    if type(backup) ~= "table" then return current end
    if type(current) ~= "table" then return backup end
    local from_backup = {}
    for _idx, item in ipairs(backup) do
        if type(item) == "table" and item.id ~= nil then from_backup[item.id] = item end
    end
    local out, placed = {}, {}
    for _idx, item in ipairs(current) do
        local id = type(item) == "table" and item.id or nil
        if id ~= nil and from_backup[id] then
            out[#out + 1] = from_backup[id]
            placed[id] = true
        else
            out[#out + 1] = item
        end
    end
    for _idx, item in ipairs(backup) do
        local id = type(item) == "table" and item.id or nil
        if id == nil or not placed[id] then out[#out + 1] = item end
    end
    return out
end
BackupManager._mergeListById = mergeListById

-- An id counter is never lowered by a restore, in either mode: `target` keeps
-- the larger of its own value and `other`'s for every counter the registry
-- names. A lower counter handed the next new domain the id of one the restore
-- had dropped, which a book's own setting could still point at (B660).
local function keepCounters(target, other)
    for _idx, key in ipairs(StorageRegistry.ID_COUNTERS) do
        local mine, theirs = tonumber(target[key]), tonumber(other[key])
        if theirs and (not mine or theirs > mine) then target[key] = other[key] end
    end
end

-- The API keys and the subscription sign-in of one settings table put into
-- another (B1122). `merge`: a provider only the target has a key for keeps it.
local function credentialsInto(target, from, merge)
    for _idx, name in ipairs(StorageRegistry.SETTINGS_SUBKEYS.credentials) do
        local mine, theirs = target[name], from[name]
        -- (keys and which of several is in use are kept by provider, a sign-in is one)
        if merge and name ~= "openai_codex_oauth" and type(mine) == "table" and type(theirs) == "table" then
            for provider, value in pairs(theirs) do mine[provider] = value end
        elseif theirs ~= nil or not merge then
            target[name] = theirs
        end
    end
    return target
end

--- The book groups file of a backup onto the device's. Replace: the backup's
--- file as it is. Merge: its groups joined with the device's by id (a group
--- made after the backup stays). In both, the id counter is never lowered: a
--- book that followed a group made after the backup keeps that group's
--- marker, and the next new group would take that id and the book would
--- follow it (B660).
function BackupManager:_restoreGroupsFile(src, dest, merge_mode)
    local function groupsOf(path)
        if lfs.attributes(path, "mode") ~= "file" then return nil end
        local ok, data = pcall(function() return LuaSettings:open(path):readSetting("book_groups") end)
        return ok and type(data) == "table" and data or nil
    end
    local had, incoming = groupsOf(dest), groupsOf(src)
    if not had or not incoming then
        -- nothing to join and no counter to keep: the backup's file as it is
        return self:_copyFile(src, dest)
    end
    local data = incoming
    if merge_mode then
        data = had
        data.groups = mergeListById(had.groups, incoming.groups)
        data.version = math.max(tonumber(had.version) or 1, tonumber(incoming.version) or 1)
    else
        local ok, e = self:_copyFile(src, dest)
        if not ok then return false, e end
    end
    local next_id = math.max(tonumber(had.next_id) or 1, tonumber(incoming.next_id) or 1)
    for _idx, group in ipairs(type(data.groups) == "table" and data.groups or {}) do
        local n = type(group) == "table" and type(group.id) == "string" and tonumber(group.id:match("^g(%d+)$"))
        if n and n >= next_id then next_id = n + 1 end
    end
    if not merge_mode and next_id == (tonumber(incoming.next_id) or 1) then return true end
    data.next_id = next_id
    local ok, e = pcall(function()
        local store = LuaSettings:open(dest)
        store:saveSetting("book_groups", data)
        store:flush()
    end)
    if not ok then return false, "Failed to write the book groups: " .. tostring(e) end
    return true
end

--- The folder settings of a backup onto the device's, in Merge mode: a folder
--- both hold takes the backup's settings, one set since keeps its own (B108).
function BackupManager:_mergeFolderFile(src, dest)
    local FolderSettings = require("koassistant.books.folder_settings")
    local incoming, current = FolderSettings.readFile(src), FolderSettings.readFile(dest)
    if not incoming or not current then return self:_copyFile(src, dest) end
    for folder, values in pairs(incoming.folders) do current.folders[folder] = values end
    if not FolderSettings.writeFile(dest, current) then return false, "Failed to write the folder settings" end
    return true
end

--- A pin file of a backup onto the device's, in Merge mode: the pins joined
--- by id, so a pin made after the backup stays (B660). A file that is no pin
--- list on either side is copied as it is.
function BackupManager:_mergePinFile(src, dest)
    local PinnedManager = require("koassistant.artifacts.pinned_manager")
    local incoming = PinnedManager.readFile(src)
    local current = lfs.attributes(dest, "mode") == "file" and PinnedManager.readFile(dest) or nil
    if not incoming or not current or #current == 0 then
        return self:_copyFile(src, dest)
    end
    if not PinnedManager.writeFile(dest, mergeListById(current, incoming)) then
        return false, "Failed to write " .. tostring(dest:match("[^/]+$"))
    end
    return true
end

-- Restore per-book settings from koassistant_book_settings.json.
-- merge_mode: backup values win per key over the current file; otherwise the
-- book's settings are replaced by the backup's. Books missing locally are skipped.
-- @return restored_books, skipped_books
function BackupManager:restoreBookSettingsFromJSON(json_path, merge_mode)
    local file = io.open(json_path, "r")
    if not file then return 0, 0 end
    local content = file:read("*all")
    file:close()
    local ok, all = pcall(JSON.decode, content)
    if not ok or type(all) ~= "table" then
        logger.warn("BackupManager: per-book settings JSON unreadable")
        return 0, 0
    end
    local restored, skipped = 0, 0
    for doc_path, keys in pairs(all) do
        if type(keys) == "table" and lfs.attributes(doc_path, "mode") == "file" then
            local store = BookStore.settings(doc_path)
            if store then
                if not merge_mode then
                    for k in pairs(store.data) do store.data[k] = nil end
                end
                for k, v in pairs(keys) do
                    if BookStore.isPluginKey(k) and type(v) ~= "function" then store.data[k] = v end
                end
                store.dirty = true
                store:flush()
                restored = restored + 1
            end
        else
            skipped = skipped + 1
        end
    end
    logger.info("BackupManager: Restored per-book settings for", restored, "books (skipped", skipped, ")")
    return restored, skipped
end

-- Export all chats to a table structure (for v2 JSON backup)
-- Returns a table mapping document paths to their chats and metadata
function BackupManager:exportAllChatsToTable()
    local ChatHistoryManager = require("koassistant.chat.chat_history_manager")
    local chat_manager = ChatHistoryManager:new()

    local all_chats = {}

    -- Read chat index to find all documents with chats
    local chat_index = chat_manager:getChatIndex()

    -- Export document chats
    for doc_path, index_info in pairs(chat_index) do
        -- Check if document still exists
        if lfs.attributes(doc_path, "mode") then
            -- Track 37: chats come from the book's koassistant_chats.lua; the
            -- labels come from the index (Fix M), so no metadata.lua is opened
            local chats = BookStore.readChats(doc_path)
            if next(chats) then
                all_chats[doc_path] = {
                    chats = chats,
                    book_title = index_info.title or "",
                    book_author = index_info.author or "",
                    chat_count = index_info.count or 0,
                }
                logger.dbg("BackupManager: Exported", index_info.count, "chats from", doc_path)
            end
        else
            logger.dbg("BackupManager: Skipping missing document", doc_path)
        end
    end

    -- Export general chats (chats not tied to a specific document)
    local general_chats = chat_manager:getGeneralChats()
    if #general_chats > 0 then
        -- Convert array to table keyed by ID (matching DocSettings format)
        local general_chats_table = {}
        for _idx, chat in ipairs(general_chats) do
            general_chats_table[chat.id] = chat
        end

        all_chats["__GENERAL_CHATS__"] = {
            chats = general_chats_table,
            book_title = "",
            book_author = "",
            chat_count = #general_chats,
        }

        logger.dbg("BackupManager: Exported", #general_chats, "general chats")
    end

    -- Export library chats (chats comparing multiple books)
    local library_chats = chat_manager:getLibraryChats()
    if #library_chats > 0 then
        -- Convert array to table keyed by ID (matching DocSettings format)
        local library_chats_table = {}
        for _idx, chat in ipairs(library_chats) do
            library_chats_table[chat.id] = chat
        end

        all_chats["__LIBRARY_CHATS__"] = {
            chats = library_chats_table,
            book_title = "",
            book_author = "",
            chat_count = #library_chats,
        }

        logger.dbg("BackupManager: Exported", #library_chats, "library chats")
    end

    return all_chats
end

-- Create backup
function BackupManager:createBackup(options)
    -- Validate options
    options = options or {}
    if not options.include_settings and not options.include_api_keys and not options.include_configs
            and not options.include_content and not options.include_chats then
        return { success = false, error = "No backup options selected" }
    end

    -- Acquire lock to prevent concurrent backups (unless skip_lock is set for internal calls)
    if not options.skip_lock then
        local lock_acquired, lock_err = self:_acquireLock()
        if not lock_acquired then
            return { success = false, error = lock_err }
        end
    end

    -- Create temporary directory for staging (with random suffix to prevent collisions)
    local timestamp = self:_getTimestamp()
    local random_suffix = tostring(math.random(100000, 999999))
    local temp_dir = self.BACKUP_DIR .. "/.temp_" .. timestamp .. "_" .. random_suffix
    local backup_name = "koassistant_backup_" .. timestamp .. ".koa"
    local backup_path = self.BACKUP_DIR .. "/" .. backup_name
    -- Never over an existing archive: the name holds the time to the second,
    -- and a restore point made in the second its backup was made was written
    -- over that backup and renamed away, so the restore then had nothing to
    -- restore from (audit 2026-11-12)
    local nth = 1
    while lfs.attributes(backup_path, "mode") do
        nth = nth + 1
        backup_name = "koassistant_backup_" .. timestamp .. "_" .. nth .. ".koa"
        backup_path = self.BACKUP_DIR .. "/" .. backup_name
    end

    -- Create temp directory
    if not lfs.attributes(temp_dir, "mode") then
        local success, err = lfs.mkdir(temp_dir)
        if not success then
            if not options.skip_lock then
                self:_releaseLock()
            end
            return { success = false, error = "Failed to create temporary directory: " .. (err or "unknown error") }
        end
    end

    -- Count items for manifest
    local counts = self:_countItems(options)

    -- Every copy and write below is checked (audit 2026-11-12). They were
    -- not: on a nearly full card a backup reported success with a file
    -- missing or cut, and a restore's restore point is made here, so a
    -- rollback from such a point said "rolled back" while chats or groups
    -- made since the backup were gone. The first failure fails the backup.
    local failure
    local function copyChecked(src, dest)
        local ok, e = self:_copyFile(src, dest)
        if not ok and not failure then
            failure = e or ("Could not copy " .. (tostring(src):match("[^/]+$") or "a file"))
        end
    end
    local function writeChecked(path, data, what)
        local f = io.open(path, "w")
        local ok = f ~= nil
        if f then
            if not f:write(data) then ok = false end
            if not f:close() then ok = false end
        end
        -- a write the card cut short may report no error: the size on disk says
        if ok and lfs.attributes(path, "size") ~= #data then ok = false end
        if not ok and not failure then failure = "Could not write " .. what end
        return ok
    end

    -- Copy settings (always include, excluding API keys if requested)
    if options.include_settings then
        local settings_dir = temp_dir .. "/settings"
        lfs.mkdir(settings_dir)

        local settings_file = self.SETTINGS_DIR .. "/koassistant_settings.lua"
        if lfs.attributes(settings_file, "mode") == "file" then
            if options.include_api_keys then
                -- Copy settings as-is
                copyChecked(settings_file, settings_dir .. "/koassistant_settings.lua")
            else
                -- Copy settings but remove API keys
                local settings = LuaSettings:open(settings_file)
                local features = settings:readSetting("features") or {}

                -- OAuth subscription tokens are credentials and follow the same
                -- include/exclude switch as API keys.
                features.api_keys = nil
                features.openai_codex_oauth = nil

                -- Save modified settings to temp location
                local temp_settings = LuaSettings:open(settings_dir .. "/koassistant_settings.lua")
                temp_settings:saveSetting("features", features)

                -- Copy other top-level settings
                for key, value in pairs(settings.data) do
                    if key ~= "features" then
                        temp_settings:saveSetting(key, value)
                    end
                end

                temp_settings:flush()
                if not failure and (lfs.attributes(settings_dir .. "/koassistant_settings.lua", "size") or 0) == 0 then
                    failure = "Could not write the settings"
                end

                -- Restore API keys in original settings (don't modify user's settings)
                -- No need to restore since we're just reading
            end
        end

        -- Per-book settings (Track 37): every book's koassistant_book_settings.lua
        -- folded into one JSON file keyed by book path
        local book_settings = self:exportBookSettingsToTable()
        if next(book_settings) then
            local ok_enc, json_string = pcall(JSON.encode, book_settings)
            if ok_enc then
                if writeChecked(settings_dir .. "/koassistant_book_settings.json", json_string,
                        "the per-book settings") then
                    logger.info("BackupManager: Exported per-book settings")
                end
            else
                logger.warn("BackupManager: Failed to encode per-book settings (" .. #tostring(json_string) .. " bytes of error)")
                if not failure then failure = "Could not encode the per-book settings" end
            end
        end

        -- Settings-dir stores copied as-is (registry-driven: pinned general +
        -- library, groups; storage sweep 2026-09-03 — groups were missing)
        for _idx, ref in ipairs(StorageRegistry.backupSettingsFiles()) do
            local src = self.SETTINGS_DIR .. "/" .. ref
            if lfs.attributes(src, "mode") == "file" then
                copyChecked(src, settings_dir .. "/" .. ref)
            end
        end
    end

    -- The keys without the settings (B1122): what of them was typed into Settings, in a
    -- settings file that holds nothing else, so that a restore finds them in one place
    if options.include_api_keys and not options.include_settings then
        local settings_dir = temp_dir .. "/settings"
        lfs.mkdir(settings_dir)
        local features = LuaSettings:open(self.SETTINGS_DIR .. "/koassistant_settings.lua"):readSetting("features") or {}
        local keys = LuaSettings:open(settings_dir .. "/koassistant_settings.lua")
        keys:saveSetting("features", credentialsInto({}, features))
        keys:flush()
        if not failure and (lfs.attributes(settings_dir .. "/koassistant_settings.lua", "size") or 0) == 0 then
            failure = "Could not write the API keys"
        end
    end

    -- Copy config files (registry-driven; the file with the API keys goes with the keys)
    if options.include_configs or options.include_api_keys then
        local configs_dir = temp_dir .. "/configs"
        lfs.mkdir(configs_dir)
        for _idx, entry in ipairs(StorageRegistry.backupPluginFiles()) do
            local wanted = options.include_configs
            if entry.credential then wanted = options.include_api_keys end
            if wanted then
                local src = self.PLUGIN_DIR .. "/" .. entry.ref
                if lfs.attributes(src, "mode") == "file" then
                    copyChecked(src, configs_dir .. "/" .. entry.ref)
                end
            end
        end
    end

    -- Copy user content dirs (registry-driven): domains and behaviors, .md/.txt
    -- only and no dotfiles (a macOS copy leaves a hidden "._name.md" beside every
    -- file; _countItems skips them the same way)
    if options.include_content then
        for _idx, dir_name in ipairs(StorageRegistry.backupPluginDirs()) do
            local src = self.PLUGIN_DIR .. "/" .. dir_name
            if lfs.attributes(src, "mode") == "directory" then
                local success, err_msg = self:_copyDirectory(src, temp_dir .. "/" .. dir_name, function(entry, path)
                    return entry:sub(1, 1) ~= "." and (entry:match("%.md$") or entry:match("%.txt$"))
                end)
                if not success then
                    self:_removeTempDir(temp_dir)
                    if not options.skip_lock then
                        self:_releaseLock()
                    end
                    return { success = false, error = err_msg }
                end
            end
        end
    end

    -- Backup chat history
    if options.include_chats then
        local ChatHistoryManager = require("koassistant.chat.chat_history_manager")
        local chat_manager = ChatHistoryManager:new()

        -- v2: Export chats to JSON
        local all_chats = self:exportAllChatsToTable()

        if next(all_chats) then
            local json_path = temp_dir .. "/koassistant_chats.json"
            local success, json_string = pcall(JSON.encode, all_chats)

            if not success then
                self:_removeTempDir(temp_dir)
                if not options.skip_lock then
                    self:_releaseLock()
                end
                return { success = false, error = "Failed to encode chats to JSON" }
            end

            if writeChecked(json_path, json_string, "the chats") then
                logger.info("BackupManager: Exported chats to JSON (v2 storage)")
            end
        else
            logger.info("BackupManager: No chats to backup (v2 storage)")
        end
    end

    -- Create manifest
    local manifest_json = self:_createManifest(options, counts)
    writeChecked(temp_dir .. "/manifest.json", manifest_json, "the backup's manifest")

    -- Anything above that was not copied or written whole: no backup, and
    -- for a restore no restore point, so the restore stops before it starts
    if failure then
        logger.warn("BackupManager: backup not made: " .. failure)
        self:_removeTempDir(temp_dir)
        if not options.skip_lock then
            self:_releaseLock()
        end
        return { success = false, error = failure }
    end

    -- Create archive
    local success, err_msg = self:_createArchive(temp_dir, backup_path)
    if not success then
        -- Clean up and return error
        self:_removeTempDir(temp_dir)
        if not options.skip_lock then
            self:_releaseLock()
        end
        return { success = false, error = err_msg }
    end

    -- Clean up temp directory
    self:_removeTempDir(temp_dir)

    -- Release lock (only if we acquired it)
    if not options.skip_lock then
        self:_releaseLock()
    end

    -- Get backup size
    local backup_size = self:_getFileSize(backup_path)

    logger.info("BackupManager: Created backup: " .. backup_path .. " (" .. self:_formatSize(backup_size) .. ")")

    return {
        success = true,
        backup_path = backup_path,
        backup_name = backup_name,
        size = backup_size,
        counts = counts,
    }
end

-- Validate backup file (optimized to extract only manifest.json)
function BackupManager:validateBackup(backup_path)
    -- Check if file exists
    if not lfs.attributes(backup_path, "mode") then
        return { valid = false, errors = { "Backup file does not exist" } }
    end

    -- Create temp directory for extraction (with random suffix to avoid collisions)
    local random_suffix = tostring(os.time()) .. "_" .. tostring(math.random(100000, 999999))
    local temp_dir = self.BACKUP_DIR .. "/.temp_validate_" .. random_suffix

    -- OPTIMIZATION: Extract only manifest.json, not entire archive
    local success, err_msg = self:_extractArchive(backup_path, temp_dir, "manifest.json")

    if not success then
        self:_removeTempDir(temp_dir)
        return { valid = false, errors = { err_msg } }
    end

    -- Read and parse manifest
    local manifest_file = io.open(temp_dir .. "/manifest.json", "r")
    if not manifest_file then
        -- Clean up and return error
        local safe_temp = self:_sanitizePath(temp_dir)
        if safe_temp then
            os.execute(string.format('rm -rf "%s"', safe_temp))
        end
        return { valid = false, errors = { "Manifest file not found in backup" } }
    end

    local manifest_text = manifest_file:read("*a")
    manifest_file:close()

    local manifest, parse_err = self:_parseManifest(manifest_text)
    if not manifest then
        -- Clean up and return error
        local safe_temp = self:_sanitizePath(temp_dir)
        if safe_temp then
            os.execute(string.format('rm -rf "%s"', safe_temp))
        end
        return { valid = false, errors = { parse_err } }
    end

    -- Clean up temp directory
    local safe_temp = self:_sanitizePath(temp_dir)
    if safe_temp then
        os.execute(string.format('rm -rf "%s"', safe_temp))
    end

    -- Check version compatibility
    local warnings = {}
    if manifest.plugin_version then
        -- Get current plugin version
        local current_version = "unknown"
        local pcall_ok, meta = pcall(dofile, self.PLUGIN_DIR .. "/_meta.lua")
        if pcall_ok and meta and meta.version then
            current_version = meta.version
        end

        -- Simple version comparison (would need more sophisticated logic for production)
        -- For now, just warn if versions differ
        if manifest.plugin_version ~= current_version then
            table.insert(warnings, T(_("Backup was created with a different plugin version (%1)"), manifest.plugin_version))
        end
    end

    return {
        valid = true,
        manifest = manifest,
        warnings = warnings,
        errors = {},
    }
end

-- Validate action overrides against current actions
function BackupManager:_validateActionOverrides(overrides)
    if not overrides or type(overrides) ~= "table" then
        return {}, {}
    end

    local valid_overrides = {}
    local warnings = {}

    -- Load actions module to check if actions exist
    local success, Actions = pcall(require, "koassistant.prompts.actions")
    if not success then
        logger.warn("BackupManager: Could not load actions module for validation")
        -- If we can't load actions, keep all overrides
        return overrides, {}
    end

    for action_id, override_config in pairs(overrides) do
        -- Action IDs in overrides can have context prefixes like "highlight:action_name"
        -- Strip the context prefix to check if the base action exists
        local base_action_id = action_id:match("^[^:]+:(.+)$") or action_id

        -- Search for the action in nested context tables
        local base_action = nil

        -- Define context tables to search (actions are nested under these)
        local context_tables = {
            Actions.highlight,
            Actions.book,
            Actions.library,
            Actions.general,
            Actions.special,
        }

        -- First try: check by table key in each context
        for _idx, context_table in ipairs(context_tables) do
            if type(context_table) == "table" and context_table[base_action_id] then
                base_action = context_table[base_action_id]
                break
            end
        end

        -- Second try: check by ID field in each context
        if not base_action then
            for _idx, context_table in ipairs(context_tables) do
                if type(context_table) == "table" then
                    for _key, action in pairs(context_table) do
                        if type(action) == "table" and action.id == base_action_id then
                            base_action = action
                            break
                        end
                    end
                    if base_action then
                        break
                    end
                end
            end
        end

        if base_action then
            -- Action exists, keep the override
            valid_overrides[action_id] = override_config
        else
            -- Action no longer exists, skip and warn
            table.insert(warnings, T(_("Skipped override for missing action: %1"), action_id))
            logger.warn("BackupManager: Skipped override for missing action:", action_id)
        end
    end

    return valid_overrides, warnings
end

-- Validate custom actions
function BackupManager:_validateCustomActions(custom_actions)
    if not custom_actions or type(custom_actions) ~= "table" then
        return {}, {}
    end

    local valid_actions = {}
    local warnings = {}

    -- The list in its own order, whatever is in it
    local places = {}
    for place in pairs(custom_actions) do
        if type(place) == "number" then places[#places + 1] = place end
    end
    table.sort(places)

    -- A list from before actions kept their ids (B576): each gets the id its
    -- place gave it BEFORE an invalid one is left out, because that is the id
    -- the backup's own menu lists, on/off states and gestures name it by
    local ActionService = require("koassistant.prompts.action_service")
    local has_ids = false
    for _idx, place in ipairs(places) do
        local action_config = custom_actions[place]
        if type(action_config) == "table" and ActionService.usableId(action_config.id) then
            has_ids = true
            break
        end
    end

    for _idx, place in ipairs(places) do
        local action_config = custom_actions[place]
        -- Basic validation: check required fields
        -- Custom actions can have either:
        -- - text + prompt (standard custom actions)
        -- - text + template (legacy format, if any exist)
        if type(action_config) == "table" and action_config.text and (action_config.prompt or action_config.template) then
            if not has_ids then action_config.id = "ui_" .. place end
            -- no gap is left where an invalid one stood: the list is read up
            -- to its first gap, so every action after it was gone
            valid_actions[#valid_actions + 1] = action_config
        else
            table.insert(warnings, T(_("Skipped invalid custom action: %1"), place))
            logger.warn("BackupManager: Skipped invalid custom action:", place)
        end
    end

    return valid_actions, warnings
end

-- Create restore point before restoring
function BackupManager:createRestorePoint()
    logger.info("BackupManager: Creating restore point")

    -- Create backup of current state
    -- NOTE: skip_lock is true because this is always called from within restoreBackup()
    -- which has already acquired the lock
    local options = {
        include_settings = true,
        include_api_keys = true,
        include_configs = true,
        include_content = true,
        -- Include chats so a failed restore can be rolled back completely. A
        -- restore can modify chats (restore_chats), so the rollback snapshot must
        -- capture them too — otherwise rollback silently loses the user's chats.
        -- (Paired with restore_chats = true in the rollback options below.)
        include_chats = true,
        notes = "Automatic restore point",
        skip_lock = true,  -- Don't try to acquire lock (already held by caller)
    }

    local result = self:createBackup(options)
    if not result.success then
        return result
    end

    -- Rename to indicate it's a restore point
    local restore_point_name = result.backup_name:gsub("^koassistant_backup_", "koassistant_restore_point_")
    local restore_point_path = self.BACKUP_DIR .. "/" .. restore_point_name

    -- Sanitize paths before mv operation
    local safe_src, err_src = self:_sanitizePath(result.backup_path)
    local safe_dest, err_dest = self:_sanitizePath(restore_point_path)

    if safe_src and safe_dest then
        -- a rename that fails leaves no restore point under its name: the
        -- rollback would look for a file that is not there
        if not shellOk(os.execute(string.format('mv "%s" "%s"', safe_src, safe_dest)))
                or not lfs.attributes(restore_point_path, "mode") then
            logger.err("BackupManager: could not rename the backup to a restore point")
            return { success = false, error = "Failed to rename backup to restore point" }
        end
    else
        logger.err("BackupManager: Path sanitization failed for mv:", err_src or err_dest)
        return { success = false, error = "Failed to rename backup to restore point" }
    end

    logger.info("BackupManager: Created restore point: " .. restore_point_name)

    return {
        success = true,
        backup_path = restore_point_path,
        backup_name = restore_point_name,
    }
end

-- Restore chats from JSON backup (v2 storage)
-- @param json_path Path to koassistant_chats.json file
-- @param merge_mode If true, merge with existing chats; if false, replace
-- @return success, error_message
function BackupManager:restoreChatsFromJSON(json_path, merge_mode)
    local ChatHistoryManager = require("koassistant.chat.chat_history_manager")
    local chat_manager = ChatHistoryManager:new()

    -- Read JSON file
    local file = io.open(json_path, "r")
    if not file then
        return false, "Failed to open chat JSON file: " .. json_path
    end

    local content = file:read("*all")
    file:close()

    -- Decode JSON
    local success, all_chats = pcall(JSON.decode, content)
    if not success then
        -- The decoder's message quotes the text it failed on: the reader's
        -- chats. It reaches the log and the restore's warning, so only the
        -- size goes out (audit 2026-11-12)
        return false, "Failed to decode chat JSON (" .. tostring(#content) .. " bytes)"
    end

    local restored_count = 0
    local skipped_count = 0

    -- Restore chats for each document
    for doc_path, data in pairs(all_chats) do
        if doc_path == "__GENERAL_CHATS__" then
            -- Restore general chats
            local settings = LuaSettings:open(chat_manager.GENERAL_CHAT_FILE)
            local existing_chats = merge_mode and settings:readSetting("chats", {}) or {}

            -- Merge or replace
            for chat_id, chat_data in pairs(data.chats) do
                existing_chats[chat_id] = chat_data
                restored_count = restored_count + 1
            end

            settings:saveSetting("chats", existing_chats)
            settings:flush()

            logger.info("BackupManager: Restored", data.chat_count, "general chats")
        elseif doc_path == "__LIBRARY_CHATS__" or doc_path == "__MULTI_BOOK_CHATS__" then
            -- Restore library chats (backward compat: also handles __MULTI_BOOK_CHATS__ key from old backups)
            local settings = LuaSettings:open(chat_manager.LIBRARY_CHAT_FILE)
            local existing_chats = merge_mode and settings:readSetting("chats", {}) or {}

            -- Merge or replace
            for chat_id, chat_data in pairs(data.chats) do
                existing_chats[chat_id] = chat_data
                restored_count = restored_count + 1
            end

            settings:saveSetting("chats", existing_chats)
            settings:flush()

            logger.info("BackupManager: Restored", data.chat_count, "library chats")
        else
            -- Restore document-specific chats
            -- Check if document exists
            if lfs.attributes(doc_path, "mode") then
                -- Track 37: the book's koassistant_chats.lua sidecar file
                local existing_chats = merge_mode and BookStore.readChats(doc_path) or {}

                -- Merge or replace
                for chat_id, chat_data in pairs(data.chats) do
                    existing_chats[chat_id] = chat_data
                    restored_count = restored_count + 1
                end

                local ok_w, err_w = BookStore.writeChats(doc_path, existing_chats)
                if not ok_w then error(err_w or "chats write failed", 0) end

                -- Update chat index (title/author: KOReader's doc_props)
                local doc_settings = SafeDocSettings.resolve(doc_path)
                chat_manager:updateChatIndex(doc_path, "restore", nil, existing_chats,
                    { doc_props = doc_settings:readSetting("doc_props"), has_props = true })

                logger.info("BackupManager: Restored", data.chat_count, "chats to", doc_path)
            else
                -- Document doesn't exist on this device, skip
                logger.warn("BackupManager: Skipping chats for missing document:", doc_path)
                skipped_count = skipped_count + (data.chat_count or 0)
            end
        end
    end

    logger.info("BackupManager: Restored", restored_count, "chats,", skipped_count, "skipped (missing documents)")
    return true, nil
end

-- Restore from backup (with atomic rollback on failure)
function BackupManager:restoreBackup(backup_path, options)
    options = options or {}

    -- Acquire lock to prevent concurrent operations.
    -- options.skip_lock: the caller already holds it. The rollback below is a
    -- restore inside a restore, and the outer lock is seconds old, so without
    -- this it could never acquire one (LOCK_TIMEOUT is 5 minutes) and every
    -- failed restore ended in "Restore failed AND rollback failed". Same
    -- contract as createBackup: whoever acquires the lock releases it.
    local hold_lock = options.skip_lock == true
    if not hold_lock then
        local lock_acquired, lock_err = self:_acquireLock()
        if not lock_acquired then
            return { success = false, error = lock_err }
        end
    end
    local function releaseLock()
        if not hold_lock then
            self:_releaseLock()
        end
    end

    -- Validate backup first
    local validation = self:validateBackup(backup_path)
    if not validation.valid then
        releaseLock()
        return {
            success = false,
            error = "Backup validation failed: " .. table.concat(validation.errors, ", "),
        }
    end

    local manifest = validation.manifest
    local restore_point_path = nil

    -- Create restore point if not disabled
    if not options.skip_restore_point then
        local restore_result = self:createRestorePoint()
        if not restore_result.success then
            logger.warn("BackupManager: Failed to create restore point: " .. (restore_result.error or "unknown error"))
            -- Don't continue without restore point - too risky
            releaseLock()
            return {
                success = false,
                error = "Failed to create restore point. Aborting restore for safety.",
            }
        end
        restore_point_path = restore_result.backup_path
    end

    -- Extract backup to temp directory (with random suffix)
    local random_suffix = tostring(os.time()) .. "_" .. tostring(math.random(100000, 999999))
    local temp_dir = self.BACKUP_DIR .. "/.temp_restore_" .. random_suffix
    local success, err_msg = self:_extractArchive(backup_path, temp_dir)

    if not success then
        self:_removeTempDir(temp_dir)
        releaseLock()
        return {
            success = false,
            error = err_msg,
        }
    end

    local conflicts = {}
    local warnings = {}
    local v1_chats_restored = false  -- backup predates chat storage v2
    local restore_success = false
    local restore_error = nil

    -- Wrap restore operations in pcall for atomic rollback
    local pcall_success, pcall_err = pcall(function()

    -- What this device remembers of its syncs is about what it had until now: with
    -- it, whatever the backup does not hold would look deleted by the reader (B506)
    require("koassistant.storage.cloud_sync").startOver()

    -- Restore settings
    if options.restore_settings ~= false and manifest.contents.book_settings then
        local bs_json = temp_dir .. "/settings/koassistant_book_settings.json"
        if lfs.attributes(bs_json, "mode") == "file" then
            self:restoreBookSettingsFromJSON(bs_json, options.merge_mode)
        end
    end

    if options.restore_settings ~= false and manifest.contents.settings then
        local backup_settings_file = temp_dir .. "/settings/koassistant_settings.lua"
        if lfs.attributes(backup_settings_file, "mode") == "file" then
            local current_settings_file = self.SETTINGS_DIR .. "/koassistant_settings.lua"

            if options.merge_mode then
                -- Merge mode: intelligently merge settings
                local current_settings = LuaSettings:open(current_settings_file)
                local backup_settings = LuaSettings:open(backup_settings_file)

                -- Merge features
                local current_features = current_settings:readSetting("features") or {}
                local backup_features = backup_settings:readSetting("features") or {}

                -- A backup from before each panel had one list (B501): made into
                -- that here, since this device moved its own old lists long ago
                if not backup_features._panels_migrated then
                    require("koassistant.ui.panel_store").adoptOldLists(backup_settings, backup_features)
                end
                -- And one from before a dictionary action had a mark of its own (B687)
                if not backup_features._dictionary_action_migrated then
                    require("koassistant.prompts.action_service").adoptDictionaryActions(backup_settings)
                end
                -- And what one from an older release kept of the built-ins' shipped values (B571)
                if not backup_features._builtin_edits_tidied then
                    require("koassistant.prompts.action_service").tidyBuiltinEdits(backup_settings)
                end

                -- The API keys and the subscription sign-in, if requested: added to
                -- the ones here, never by the loop over the other features below
                if options.restore_api_keys and manifest.contents.api_keys then
                    credentialsInto(current_features, backup_features, true)
                end
                local credential = {}
                for _idx, key in ipairs(StorageRegistry.SETTINGS_SUBKEYS.credentials) do credential[key] = true end

                -- Merge other features (backup takes precedence). The lists of
                -- things the reader made are joined by id, and no id counter
                -- is lowered (B660)
                local had = {}
                for _idx, key in ipairs(StorageRegistry.MERGE_BY_ID) do had[key] = current_features[key] end
                for _idx, key in ipairs(StorageRegistry.ID_COUNTERS) do had[key] = current_features[key] end
                for key, value in pairs(backup_features) do
                    if not credential[key] then current_features[key] = value end
                end
                for _idx, key in ipairs(StorageRegistry.MERGE_BY_ID) do
                    current_features[key] = mergeListById(had[key], backup_features[key])
                end
                keepCounters(current_features, had)

                -- Validate and clean custom actions from features
                if current_features.custom_actions then
                    local valid_actions, action_warnings = self:_validateCustomActions(current_features.custom_actions)
                    current_features.custom_actions = valid_actions
                    for _idx, warning in ipairs(action_warnings) do
                        table.insert(warnings, warning)
                    end
                end

                -- Save merged features
                current_settings:saveSetting("features", current_features)

                -- Merge other top-level settings with validation
                for key, value in pairs(backup_settings.data) do
                    if key ~= "features" then
                        -- Validate action overrides
                        if key == "builtin_action_overrides" then
                            local valid_overrides, override_warnings = self:_validateActionOverrides(value)
                            current_settings:saveSetting(key, valid_overrides)
                            for _idx, warning in ipairs(override_warnings) do
                                table.insert(warnings, warning)
                            end
                        -- Validate top-level custom actions
                        elseif key == "custom_actions" then
                            local valid_actions, action_warnings = self:_validateCustomActions(value)
                            current_settings:saveSetting(key, valid_actions)
                            for _idx, warning in ipairs(action_warnings) do
                                table.insert(warnings, warning)
                            end
                        else
                            current_settings:saveSetting(key, value)
                        end
                    end
                end

                current_settings:flush()
            else
                -- Replace mode: replace entire settings file with validation
                local backup_settings = LuaSettings:open(backup_settings_file)
                local backup_features = backup_settings:readSetting("features") or {}

                -- Never restore credentials unless the user explicitly requested it.
                if not options.restore_api_keys or not manifest.contents.api_keys then
                    backup_features.api_keys = nil
                    backup_features.openai_codex_oauth = nil
                end

                -- Validate custom actions in features
                if backup_features.custom_actions then
                    local valid_actions, action_warnings = self:_validateCustomActions(backup_features.custom_actions)
                    backup_features.custom_actions = valid_actions
                    for _idx, warning in ipairs(action_warnings) do
                        table.insert(warnings, warning)
                    end
                end

                -- Create new settings file with validated data
                local new_settings = LuaSettings:open(current_settings_file)
                local current_features = new_settings:readSetting("features") or {}
                -- no id counter is lowered, in this mode either (B660)
                keepCounters(backup_features, current_features)
                if not options.restore_api_keys or not manifest.contents.api_keys then
                    -- The keys entered in Settings, the subscription sign-in and
                    -- the key selection stay as they are: a Replace restore from
                    -- a backup without keys (the default backup) wiped them (B471)
                    backup_features.api_keys = current_features.api_keys
                    backup_features.openai_codex_oauth = current_features.openai_codex_oauth
                    backup_features.api_key_selected = current_features.api_key_selected
                end
                new_settings:saveSetting("features", backup_features)

                -- Copy other top-level settings with validation
                for key, value in pairs(backup_settings.data) do
                    if key ~= "features" then
                        -- Validate action overrides
                        if key == "builtin_action_overrides" then
                            local valid_overrides, override_warnings = self:_validateActionOverrides(value)
                            new_settings:saveSetting(key, valid_overrides)
                            for _idx, warning in ipairs(override_warnings) do
                                table.insert(warnings, warning)
                            end
                        -- Validate top-level custom actions
                        elseif key == "custom_actions" then
                            local valid_actions, action_warnings = self:_validateCustomActions(value)
                            new_settings:saveSetting(key, valid_actions)
                            for _idx, warning in ipairs(action_warnings) do
                                table.insert(warnings, warning)
                            end
                        else
                            new_settings:saveSetting(key, value)
                        end
                    end
                end

                new_settings:flush()

                if not options.restore_api_keys or not manifest.contents.api_keys then
                    table.insert(warnings, _("API keys were not included in the backup; the keys you had are kept."))
                end
            end
        end

        -- Settings-dir stores (same registry list as the backup side): copied
        -- back as they are, except where the registry names a way to join
        -- them (Merge mode keeps the pins, groups and folders set after the backup,
        -- and the groups' id counter is never lowered, B660)
        -- (a copy that fails is the restore failing: the error reaches the
        -- rollback below and the reader, the sweep of 2026-11-06)
        for _idx, ref in ipairs(StorageRegistry.backupSettingsFiles()) do
            local src = temp_dir .. "/settings/" .. ref
            if lfs.attributes(src, "mode") == "file" then
                local dest = self.SETTINGS_DIR .. "/" .. ref
                local kind = StorageRegistry.mergeKind(ref)
                local ok, e
                if kind == "groups" then
                    ok, e = self:_restoreGroupsFile(src, dest, options.merge_mode)
                elseif kind == "pins" and options.merge_mode then
                    ok, e = self:_mergePinFile(src, dest)
                elseif kind == "folders" and options.merge_mode then
                    ok, e = self:_mergeFolderFile(src, dest)
                else
                    ok, e = self:_copyFile(src, dest)
                end
                if not ok then error(e or ("Failed to restore " .. ref), 0) end
            end
        end
        -- The groups file is among them: the book groups module holds one
        -- handle on it for the session and would write the groups from
        -- before the restore back at the next group change (audit
        -- 2026-11-12). It opens the file again at its next read. The folder
        -- settings are held the same way.
        pcall(function() require("koassistant.books.book_groups").reload() end)
        pcall(function() require("koassistant.books.folder_settings").reload() end)
        -- Old backups carry the library pinned store under its pre-rename name
        local backup_pinned_multi_old = temp_dir .. "/settings/koassistant_pinned_multi_book.lua"
        if lfs.attributes(temp_dir .. "/settings/koassistant_pinned_library.lua", "mode") ~= "file"
                and lfs.attributes(backup_pinned_multi_old, "mode") == "file" then
            local ok, e = self:_copyFile(backup_pinned_multi_old, self.SETTINGS_DIR .. "/koassistant_pinned_library.lua")
            if not ok then error(e or "Failed to restore koassistant_pinned_library.lua", 0) end
        end
    end

    -- The keys without the settings (B1122): beside the settings that are here
    local restore_creds = options.restore_api_keys and manifest.contents.api_keys
    if restore_creds and not (options.restore_settings ~= false and manifest.contents.settings) then
        local backup_settings_file = temp_dir .. "/settings/koassistant_settings.lua"
        if lfs.attributes(backup_settings_file, "mode") == "file" then
            local from = LuaSettings:open(backup_settings_file):readSetting("features") or {}
            local settings = LuaSettings:open(self.SETTINGS_DIR .. "/koassistant_settings.lua")
            settings:saveSetting("features",
                credentialsInto(settings:readSetting("features") or {}, from, options.merge_mode))
            settings:flush()
        end
    end

    -- Restore config files (registry-driven; the file with the API keys goes with the keys)
    local restore_files = options.restore_configs ~= false and manifest.contents.config_files
    if restore_files or restore_creds then
        for _idx, entry in ipairs(StorageRegistry.backupPluginFiles()) do
            local wanted = restore_files
            if entry.credential then wanted = restore_creds end
            if wanted then
                local src = temp_dir .. "/configs/" .. entry.ref
                if lfs.attributes(src, "mode") == "file" then
                    local ok, e = self:_copyFile(src, self.PLUGIN_DIR .. "/" .. entry.ref)
                    if not ok then error(e or ("Failed to restore " .. entry.ref), 0) end
                end
            end
        end
    end

    -- Restore user content dirs (registry-driven; replace mode clears first)
    if options.restore_content ~= false and (manifest.contents.domains or manifest.contents.behaviors) then
        for _idx, dir_name in ipairs(StorageRegistry.backupPluginDirs()) do
            local src = temp_dir .. "/" .. dir_name
            if lfs.attributes(src, "mode") == "directory" then
                local dest = self.PLUGIN_DIR .. "/" .. dir_name
                if not options.merge_mode and lfs.attributes(dest, "mode") == "directory" then
                    local safe_path = self:_sanitizePath(dest)
                    if safe_path then
                        os.execute(string.format('rm -rf "%s"', safe_path))
                    end
                end
                local ok, e = self:_copyDirectory(src, dest)
                if not ok then error(e or ("Failed to restore " .. dir_name), 0) end
            end
        end
    end

    -- Restore chat history
    if options.restore_chats and manifest.contents.chats then
        -- Detect backup format: JSON (v2) or directory (v1)
        local json_path = temp_dir .. "/koassistant_chats.json"
        local backup_chats_dir = temp_dir .. "/chats"

        if lfs.attributes(json_path, "mode") == "file" then
            -- v2: JSON backup - restore to DocSettings
            logger.info("BackupManager: Restoring chats from JSON (v2 format)")

            local json_success, json_err = self:restoreChatsFromJSON(json_path, options.merge_mode)
            if not json_success then
                logger.err("BackupManager: Failed to restore chats from JSON:", json_err)
                table.insert(warnings, T(_("Failed to restore some chats: %1"), json_err or _("Unknown error")))
            end
        elseif lfs.attributes(backup_chats_dir, "mode") == "directory" then
            -- v1: Legacy directory backup - restore to CHAT_DIR
            logger.info("BackupManager: Restoring chats from directory (v1 format)")

            if not options.merge_mode then
                -- Replace mode: clear existing chats first
                if lfs.attributes(self.CHAT_DIR, "mode") == "directory" then
                    local safe_path = self:_sanitizePath(self.CHAT_DIR)
                    if safe_path then
                        os.execute(string.format('rm -rf "%s"', safe_path))
                    end
                end
            end

            local ok, e = self:_copyDirectory(backup_chats_dir, self.CHAT_DIR)
            if not ok then error(e or "Failed to restore the chats folder", 0) end
            -- Nothing reads that layout any more: the caller runs the v1
            -- importer (AskGPT:migrateChatsToDocSettings) when this is set
            v1_chats_restored = true
        else
            logger.warn("BackupManager: No chat backup found in archive (neither JSON nor directory)")
        end
    end

        -- Mark restore as successful
        restore_success = true
    end)  -- End of pcall

    -- Clean up temp directory
    self:_removeTempDir(temp_dir)

    -- Handle restore result
    if pcall_success and restore_success then
        -- Restore succeeded
        releaseLock()
        logger.info("BackupManager: Successfully restored backup: " .. backup_path)

        return {
            success = true,
            conflicts = conflicts,
            warnings = warnings,
            v1_chats_restored = v1_chats_restored,
        }
    else
        -- Restore failed - rollback if we have a restore point
        logger.err("BackupManager: Restore failed:", pcall_err or "unknown error")
        restore_error = pcall_err or "Restore operation failed"

        if restore_point_path and not options.skip_restore_point then
            logger.warn("BackupManager: Attempting rollback to restore point...")

            -- Attempt rollback
            local rollback_options = {
                skip_lock = true,  -- we still hold the lock; the inner call must not wait on it
                skip_restore_point = true,  -- Don't create another restore point
                restore_settings = true,
                restore_api_keys = true,
                restore_configs = true,
                restore_content = true,
                restore_chats = true,  -- restore point now snapshots chats; roll them back too
                merge_mode = false,  -- Full replace for rollback
            }

            local rollback_result = self:restoreBackup(restore_point_path, rollback_options)

            if rollback_result.success then
                logger.info("BackupManager: Successfully rolled back to restore point")
                releaseLock()
                return {
                    success = false,
                    error = "Restore failed and was rolled back: " .. restore_error,
                    rolled_back = true,
                }
            else
                logger.err("BackupManager: Rollback also failed:", rollback_result.error)
                releaseLock()
                return {
                    success = false,
                    error = "Restore failed AND rollback failed. Manual recovery may be needed. Original error: " .. restore_error,
                    rolled_back = false,
                    rollback_error = rollback_result.error,
                }
            end
        else
            -- No restore point, just return error
            releaseLock()
            return {
                success = false,
                error = restore_error,
            }
        end
    end
end

-- List all backups
function BackupManager:listBackups()
    local backups = {}

    if not lfs.attributes(self.BACKUP_DIR, "mode") then
        return backups
    end

    for entry in lfs.dir(self.BACKUP_DIR) do
        if entry:match("%.koa$") then
            local backup_path = self.BACKUP_DIR .. "/" .. entry
            local attr = lfs.attributes(backup_path)

            if attr and attr.mode == "file" then
                -- Try to read manifest
                local validation = self:validateBackup(backup_path)
                local manifest = validation.valid and validation.manifest or nil

                local is_restore_point = entry:match("^koassistant_restore_point_")

                table.insert(backups, {
                    path = backup_path,
                    name = entry,
                    size = attr.size,
                    modified = attr.modification,
                    manifest = manifest,
                    is_restore_point = is_restore_point or false,
                })
            end
        end
    end

    -- Sort by modification time (newest first)
    table.sort(backups, function(a, b)
        return a.modified > b.modified
    end)

    return backups
end

-- Delete backup
function BackupManager:deleteBackup(backup_path)
    if not lfs.attributes(backup_path, "mode") then
        return { success = false, error = "Backup file does not exist" }
    end

    local success, err = os.remove(backup_path)
    if not success then
        logger.err("BackupManager: Failed to delete backup: " .. backup_path)
        return { success = false, error = "Failed to delete backup: " .. (err or "unknown error") }
    end

    logger.info("BackupManager: Deleted backup: " .. backup_path)

    return { success = true }
end

-- Clean up old restore points (older than RESTORE_POINT_RETENTION_DAYS)
function BackupManager:cleanupOldRestorePoints()
    local backups = self:listBackups()
    local current_time = os.time()
    local retention_seconds = self.RESTORE_POINT_RETENTION_DAYS * 24 * 60 * 60

    local deleted_count = 0

    for _idx, backup in ipairs(backups) do
        if backup.is_restore_point then
            local age = current_time - backup.modified
            if age > retention_seconds then
                local result = self:deleteBackup(backup.path)
                if result.success then
                    deleted_count = deleted_count + 1
                end
            end
        end
    end

    if deleted_count > 0 then
        logger.info("BackupManager: Cleaned up " .. deleted_count .. " old restore points")
    end

    return { success = true, deleted_count = deleted_count }
end

return BackupManager
