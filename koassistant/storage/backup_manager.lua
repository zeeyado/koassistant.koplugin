--[[--
Backups: one archive (.koa, a tar.gz) each, in koassistant_backups/.

What goes in is picked by kind (Registry.KINDS). In the archive:

  manifest.json     when, by which version and on which device it was made, the kinds in
                    it, and how many of what
  settings/         koassistant_settings.lua with the picked kinds' keys alone
                    (SettingsJoin.pick); what single books hold of settings, as JSON by
                    the book's path; the groups, the folders with settings of their own,
                    the pinned answers that are no book's
  configs/, domains/, behaviors/   the reader's own files in the plugin's folder
  koassistant_chats.json   every chat, by its book, and the number of the file with the
                    pictures its chats keep
  pictures/<n>.lua  these files, as they are
  results/<n>.lua   what one book has of X-Rays with their earlier versions, other saved
                    results, pinned answers and corrected names: the records the sync
                    carries (book_sync.lua)
  notebooks.lua     every notebook, as its file is
  books.json        the code and the size of the file of every book named in it, by the
                    book's path: on another device a book is found by them (BookSync.find)
  names.json        what the ids of own domains, behaviors, actions and groups stand for
                    where the things themselves are not in it (SettingsJoin.namesIn)

A file that cannot be read is left out, and so is what is saved for a book whose file is
not there (a card that is out). The reader is told whose it is (`left_out`). Anything else
that goes wrong fails the backup, and no archive is left.

Bringing one back is restore.lua's. Before anything is changed a RESTORE POINT is made: a
backup of the kinds the restore will change, which stays among the others for a week, and
the latest one until there is another. It says of the books and files the restore brings
something for that there was nothing, where there was nothing: restored with Replace, it is
as it was. (An ordinary backup says so of the stores that are no book's alone: the groups,
the chats without a book and the like.)

A backup's name says when it was made, whether by itself (_auto), whether something had to
be left out (_incomplete) and on which device (`told`): it is all that is known of one that
lies in the cloud folder (cloud_backup.lua).

Backup and restore run under one lock. What they make on the way is named .temp_… and is
gone when the lock is, also after a run the reader stopped. A restore that KOReader was
closed in the middle of is undone at the next start (`finishRestore`), and nothing else is
begun before.

@module koassistant.storage.backup_manager
]]

local BookStore = require("koassistant.storage.book_store")
local BookSync = require("koassistant.storage.book_sync")
local DataStorage = require("datastorage")
local JSON = require("json")
local LuaSettings = require("luasettings")
local Paths = require("koassistant.core.paths")
local Registry = require("koassistant.storage.storage_registry")
local Restore = require("koassistant.storage.restore")
local SetAside = require("koassistant.storage.set_aside")
local SettingsJoin = require("koassistant.storage.settings_join")
local SyncJoin = require("koassistant.storage.sync_join")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local stop = Restore.stop

local BackupManager = {
    BACKUP_DIR = DataStorage:getDataDir() .. "/koassistant_backups",
    BACKUP_VERSION = "1.0",
    PLUGIN_DIR = (Paths.ROOT:gsub("/$", "")),
    SETTINGS_DIR = DataStorage:getSettingsDir(),
    CHAT_DIR = DataStorage:getDataDir() .. "/koassistant_chats",
    RESTORE_POINT_RETENTION_DAYS = 7,
    KEEP_AUTO = 3,  -- of a device's automatic backups the last ones
    LOCK_FILE = DataStorage:getDataDir() .. "/koassistant_backups/.backup_lock",
    LOCK_TIMEOUT = 300,  -- 5 minutes without a sign of life (_touchLock)
}

local SETTINGS_FILE = "koassistant_settings.lua"
local PREFIX, POINT_PREFIX = "koassistant_backup_", "koassistant_restore_point_"

local function exists(path)
    return lfs.attributes(path, "mode") == "file"
end

local function isFolder(path)
    return lfs.attributes(path, "mode") == "directory"
end

local function entriesOf(dir)
    local out = {}
    if isFolder(dir) then
        for entry in lfs.dir(dir) do
            if entry ~= "." and entry ~= ".." then out[#out + 1] = entry end
        end
    end
    return out
end

function BackupManager:new()
    local manager = setmetatable({}, self)
    self.__index = self
    if not lfs.attributes(self.BACKUP_DIR, "mode") then lfs.mkdir(self.BACKUP_DIR) end
    -- What a run left that ended with the app
    self:_removeTemps(3600)
    return manager
end

--- What a kind is called on the screen.
function BackupManager:labelOf(kind)
    return ({
        settings = _("Settings"),
        actions = _("Actions"),
        content = _("Domains & Behaviors"),
        books = _("Groups & Book Settings"),
        chats = _("Chats"),
        results = _("X-Rays & Saved Results"),
        notebooks = _("Notebooks"),
        api_keys = _("API Keys"),
    })[kind]
end

-- ── The shell ────────────────────────────────────────────────────────────────

-- Did an os.execute() call succeed?
-- LuaJIT is Lua 5.1: os.execute returns ONE number (0 = success, 256 = the
-- shell's exit 1). Lua 5.2+ returns (true|nil, "exit"|"signal", code). Checking
-- only the 5.2 shape reads 256 as truthy, so every failed command on device
-- reported success (issue #110).
local function shellOk(a, b, c)
    if type(a) == "number" then return a == 0 end
    return a and not (b == "exit" and c ~= 0) or false
end

-- KOReader's os.execute on Android has Java run the command, and a child process that asks
-- Java for anything is ended on the spot. A backup is made in one, so none could be made
-- there (issue #140): C's own system() gives the same command to the same shell without Java
local function execute(command)
    if not pcall(require, "android") then return os.execute(command) end
    local ffi = require("ffi")
    pcall(ffi.cdef, "int system(const char *command);")
    return ffi.C.system(command)
end

-- A path as it may stand between double quotes in a shell command: nil for one with a
-- character that means something there
function BackupManager:_sanitizePath(path)
    if type(path) ~= "string" or path:match('["`$\\;]') then
        logger.err("BackupManager: a path has a character that means something in a command")
        return nil
    end
    return path
end

function BackupManager:_shell(command, ...)
    local paths = {}
    for i, path in ipairs({ ... }) do
        paths[i] = self:_sanitizePath(path)
        if not paths[i] then return false end
    end
    return shellOk(execute(command:format((table.unpack or unpack)(paths))))
end

--- @return boolean ok, string|nil the sentence for the reader
function BackupManager:_createArchive(source_dir, archive_path)
    -- -C and not a `cd` before it: DataStorage:getDataDir() is the literal "." on
    -- every plain install (Kindle, Kobo, PocketBook, plain Linux), so after a `cd` the
    -- archive's relative path would lie inside the source folder (issue #110).
    -- And the archive must be there: a failure nobody noticed was a backup of 0 B
    if self:_shell('tar -czf "%s" -C "%s" .', archive_path, source_dir)
            and (lfs.attributes(archive_path, "size") or 0) > 0 then
        return true
    end
    logger.err("BackupManager: no archive was written:", archive_path)
    return false, _("The backup could not be written. The storage may be full.")
end

--- @param specific_file string|nil this file of it alone
function BackupManager:_extractArchive(archive_path, dest_dir, specific_file)
    if isFolder(dest_dir) or lfs.mkdir(dest_dir) then
        if not specific_file then
            if self:_shell('tar -xzf "%s" -C "%s"', archive_path, dest_dir) then return true end
        -- (`tar … .` writes the entries as ./name; some archives have them as name)
        elseif self:_shell('tar -xzf "%s" -C "%s" "%s" 2>/dev/null', archive_path, dest_dir, "./" .. specific_file)
                or self:_shell('tar -xzf "%s" -C "%s" "%s" 2>/dev/null', archive_path, dest_dir, specific_file) then
            return true
        end
    end
    logger.err("BackupManager: could not be unpacked:", archive_path)
    return false, Restore.DAMAGED
end

-- ── Files ────────────────────────────────────────────────────────────────────

--- @return boolean ok, string|nil the sentence for the reader
function BackupManager:_copyFile(src, dest)
    if Registry.copyFile(src, dest, true) then return true end
    logger.warn("BackupManager: a file could not be copied")  -- (its path can name a book)
    return false, T(_("%1 could not be copied. The storage may be full."), src:match("[^/]+$"))
end

--- The domains or behaviors a folder holds, as the loaders see them: .md and .txt, and
--- no dotfiles (macOS leaves a hidden "._name.md" beside every file it copies, #112).
--- @return table { [file name] = true }
function BackupManager:_textFiles(dir)
    local out = {}
    for _idx, entry in ipairs(entriesOf(dir)) do
        if entry:sub(1, 1) ~= "." and (entry:match("%.md$") or entry:match("%.txt$")) and exists(dir .. "/" .. entry) then
            out[entry] = true
        end
    end
    return out
end

function BackupManager:_formatSize(bytes)
    if bytes < 1024 then return string.format("%d B", bytes) end
    if bytes < 1024 * 1024 then return string.format("%.1f KB", bytes / 1024) end
    if bytes < 1024 * 1024 * 1024 then return string.format("%.1f MB", bytes / (1024 * 1024)) end
    return string.format("%.1f GB", bytes / (1024 * 1024 * 1024))
end

-- ── One at a time ────────────────────────────────────────────────────────────

-- (the clock may have been set back since: then the time ahead counts)
local function secondsSince(path)
    return math.abs(os.time() - (lfs.attributes(path, "modification") or 0))
end

--- Whether a backup is being made or brought back.
function BackupManager:isLocked()
    return exists(self.LOCK_FILE) and secondsSince(self.LOCK_FILE) < self.LOCK_TIMEOUT
end

function BackupManager:_acquireLock()
    if self:isLocked() then
        return false, _("Another backup or restore is in progress."), true
    end
    local file = io.open(self.LOCK_FILE, "w")
    if not file then return false, _("The backup folder is not writable.") end
    file:write(tostring(os.time()))
    file:close()
    return true
end

function BackupManager:_releaseLock()
    os.remove(self.LOCK_FILE)
end

-- The name of something made on the way
function BackupManager:_temp(suffix)
    return string.format("%s/.temp_%d_%d%s", self.BACKUP_DIR, os.time(), math.random(100000, 999999), suffix or "")
end

-- @param older_than number|nil seconds; nil = all but what goes on beside a run: a download,
--   and a backup that is looked into
function BackupManager:_removeTemps(older_than)
    -- (the files as they were before a restore that is not undone yet lie in one)
    if SetAside.isLeft(self.BACKUP_DIR) then return end
    for _idx, entry in ipairs(entriesOf(self.BACKUP_DIR)) do
        local path = self.BACKUP_DIR .. "/" .. entry
        local beside = entry:match("%.download$") or entry:match("%.read$")
        if entry:match("^%.temp_") and (older_than or not beside) and secondsSince(path) >= (older_than or 0) then
            self:_shell('rm -rf "%s"', path)
        end
    end
end

-- What stops it (Restore.stop's sentence, or a fault of ours) as a result
local function attempt(fn)
    local ok, result = pcall(fn)
    if ok then return result end
    if type(result) ~= "table" then
        logger.err("BackupManager: stopped by an error:", result)
        result = { say = _("An unexpected error occurred. See KOReader's crash.log for details.") }
    end
    return { success = false, error = result.say }
end

function BackupManager:_underLock(work)
    if SetAside.isLeft(self.BACKUP_DIR) then
        return { success = false, error = _("A previous restore was interrupted. Restart KOReader to undo it first.") }
    end
    local locked, why, busy = self:_acquireLock()
    if not locked then return { success = false, error = why, busy = busy } end
    local result = attempt(work)
    self:_removeTemps()
    self:_releaseLock()
    return result
end

-- The part of a run that changes nothing of the reader's and can take long: where the
-- caller can wait (`opts.wait`, a child process), it is done there. The codes it looked up
-- come back with its result: it writes no file that the app holds in memory
local function waited(opts, task)
    if not opts.wait then return attempt(task) end
    BookSync.thisDevice()
    local result = opts.wait(function()
        BookSync.asChild()
        local done = attempt(task)
        done.codes = BookSync.learned()
        return done
    end)
    if not result then return { success = false, cancelled = true } end
    BookSync.learn(result.codes or {})
    result.codes = nil
    return result
end

-- ── What a backup is called ──────────────────────────────────────────────────

-- Six characters that are this device's own. (Not the end of its id: where nobody seeded
-- math.random its first number is the same on every device)
local function markOf(device) return SyncJoin.fingerprint(device.id):sub(1, 6) end

--- This device in a name: its model and its mark.
function BackupManager.deviceTag()
    local device = BookSync.thisDevice()
    local model = (device.name or ""):gsub("[^%w]+", "-"):sub(1, 20):gsub("^%-", ""):gsub("%-$", "")
    return (model ~= "" and model or "device") .. "-" .. markOf(device)
end

-- (a copy of the file has the copy's time: the name says when the backup was made)
local function madeAt(name)
    local year, month, day, hour, min, sec = name:match("_(%d%d%d%d)(%d%d)(%d%d)_(%d%d)(%d%d)(%d%d)")
    return year and os.time({ year = tonumber(year), month = tonumber(month), day = tonumber(day),
        hour = tonumber(hour), min = tonumber(min), sec = tonumber(sec) })
end

--- What the name of a backup says.
--- @return table { name, time, nth = of those made in one second, is_restore_point, auto,
---   incomplete = something could not be taken in, device = the model it was made on (nil in
---   one from before v0.27), ours = it was this device }
function BackupManager:told(name)
    local rest = name:match("_%d%d%d%d%d%d%d%d_%d%d%d%d%d%d(.*)%.koa$") or ""
    local tag = rest:match("_([^_]+%-%x%x%x%x%x%x)$")
    return {
        name = name, time = madeAt(name), nth = tonumber(rest:match("^_(%d+)_") or rest:match("^_(%d+)$")) or 1,
        is_restore_point = name:sub(1, #POINT_PREFIX) == POINT_PREFIX,
        -- (not one the reader gave a name of their own: it is theirs to delete)
        auto = name:sub(1, #PREFIX) == PREFIX and rest:find("_auto_", 1, true) ~= nil,
        incomplete = rest:find("_incomplete_", 1, true) ~= nil,
        device = tag and (tag:sub(1, -8):gsub("%-", " ")),
        -- (the model counts too: a KOReader folder that was copied to another device has this one's mark)
        ours = tag == self.deviceTag(),
    }
end

--- A finished archive becomes one of the backups, never over another one: a restore point
--- can be made in the second its backup was, and one that is downloaded can be here already.
--- @param file string where it is now, in this folder
--- @param name string what it is to be called
--- @return string|nil its name, with a number after the time where another one has it
function BackupManager:takeIn(file, name)
    local free, nth = name, 1
    while lfs.attributes(self.BACKUP_DIR .. "/" .. free, "mode") do
        nth = nth + 1
        local numbered, had_time = name:gsub("_%d%d%d%d%d%d%d%d_%d%d%d%d%d%d", "%0_" .. nth, 1)
        free = had_time > 0 and numbered or name:gsub("%.koa$", "_" .. nth .. "%0")
    end
    return os.rename(file, self.BACKUP_DIR .. "/" .. free) and free or nil
end

--- For a list of backups: the newest first.
function BackupManager.newer(a, b)
    if a.time ~= b.time then return a.time > b.time end
    if a.nth ~= b.nth then return a.nth > b.nth end
    return a.name > b.name
end

--- This device's automatic backups that newer ones have made superfluous: all but the last
--- ones. But while a card with books is out, or broken, new ones have nothing of its books,
--- and must not push out the one that has: the last one with everything in it stays, and the
--- largest of the others where it is clearly larger than all of these.
--- @param list table of backups with their sizes, the newest first
--- @param made table by name: just made, so they stay whatever their date says (a device's
---   clock can be wrong)
function BackupManager:tooMany(list, made)
    local out, n, most, is_whole, largest = {}, 0, 0, false, nil
    for _idx, backup in ipairs(list) do
        if backup.auto and backup.ours then
            n = n + 1
            if n <= self.KEEP_AUTO or made[backup.name] or not (is_whole or backup.incomplete) then
                most, is_whole = math.max(most, backup.size * 1.1), is_whole or not backup.incomplete
            else
                out[#out + 1] = backup
            end
        end
    end
    for i, backup in ipairs(out) do
        if backup.size > most then largest, most = i, backup.size end
    end
    if largest then table.remove(out, largest) end
    return out
end

-- ── Making one ───────────────────────────────────────────────────────────────

local Pack = {}
Pack.__index = Pack

function Pack:folder(name)
    if not isFolder(self.dir .. "/" .. name) then lfs.mkdir(self.dir .. "/" .. name) end
end

function Pack:write(name, text)
    local file = self.dir .. "/" .. name
    local out = io.open(file, "w")
    local ok = out and out:write(text) and true or false
    if out and not out:close() then ok = false end
    -- (a card that is full can cut a file short and report nothing: its size says)
    if not ok or lfs.attributes(file, "size") ~= #text then
        stop(T(_("%1 could not be written. The storage may be full."), name:match("[^/]+$")))
    end
end

function Pack:copy(from, name)
    local ok, why = self.manager:_copyFile(from, self.dir .. "/" .. name)
    if not ok then stop(why) end
end

function Pack:writeJson(name, data)
    local ok, text = pcall(JSON.encode, data)
    -- (what the encoder says of something it cannot write quotes it: the reader's chats)
    if not ok then error("could not be encoded: " .. name, 0) end
    self:write(name, text)
end

-- Every book that may have something of ours, and a restore point's
function Pack:books()
    if not self.all_books then
        local seen, out, asked = {}, {}, {}
        for path in pairs(self.places) do asked[#asked + 1] = path end
        local IndexRebuilder = require("koassistant.artifacts.index_rebuilder")
        for _idx, list in ipairs({ IndexRebuilder.collectCandidates(self.settings.features), BookSync.books(), asked }) do
            for _idx2, path in ipairs(list) do
                if not seen[path] and exists(path) then out[#out + 1] = path end
                seen[path] = true
            end
        end
        self.all_books = out
    end
    return self.all_books
end

-- A book the backup says something of: found again by its file
function Pack:names(path)
    self.named[path] = true
end

-- The books that stand in a record by their path
function Pack:namesIn(value)
    if type(value) == "table" then
        for _key, v in pairs(value) do self:namesIn(v) end
    elseif type(value) == "string" and value:sub(1, 1) == "/" and #value < 1024 and not self.named[value]
            and not value:find("\n", 1, true) and exists(value) then
        self:names(value)
    end
end

function Pack:leaveOut(path)
    self.left_out[path:match("[^/]+$")] = true
end

-- @return table the names of what had to be left out, sorted
function Pack:leftOut()
    local names = {}
    for name in pairs(self.left_out) do names[#names + 1] = name end
    table.sort(names)
    return names
end

-- The books something is saved for, by KOReader's own lists, whose file is not there. (A
-- restore does not touch them: its restore point has nothing to say of them.) One that was
-- deleted with all that was beside it is none.
function Pack:nameAway(...)
    for _idx, index in ipairs(self.is_point and {} or { ... }) do
        for path in pairs(G_reader_settings:readSetting(index) or {}) do
            if type(path) == "string" and path:sub(1, 1) == "/" and not exists(path) then
                local beside = BookStore.pathFor(path, "") or ""
                if isFolder((beside:gsub("/$", ""))) or not isFolder(path:match("^(.*)/")) then self:leaveOut(path) end
            end
        end
    end
end

-- A file of the settings or the plugin's folder, or that there was none: for Replace,
-- which leaves only the reader's own files in the plugin's folder where they are, unless
-- it is a restore point that is restored
function Pack:file(entry, from, name)
    if not self.kinds[entry.kind] then return end
    local held = exists(from) or (entry.holds and exists(from .. ".old"))
    if entry.holds and held and not Restore.tableIn(from) then
        -- KOReader keeps the last whole copy of some of them, and reads that one
        from = from .. ".old"
        if not Restore.tableIn(from) then
            self:leaveOut(entry.ref)
            self.unread[#self.unread + 1] = entry.ref
            return
        end
    end
    if held then
        self:copy(from, name)
    elseif entry.holds or self.is_point then
        self.absent[#self.absent + 1] = entry.ref
    end
end

local function count(list)
    local n = 0
    for _key in pairs(type(list) == "table" and list or {}) do n = n + 1 end
    return n
end

local function settings(pack)
    local kinds, counts = pack.kinds, pack.counts
    if not (kinds.settings or kinds.actions or kinds.content or kinds.api_keys) then return end
    local data = SettingsJoin.pick(pack.settings, kinds)
    pack:folder("settings")
    pack:write("settings/" .. SETTINGS_FILE, "return " .. require("dump")(data) .. "\n")
    if kinds.actions then counts.own_actions = count(data.custom_actions) end
    if kinds.content then
        counts.domains, counts.behaviors = count(data.features.custom_domains), count(data.features.custom_behaviors)
    end
end

local function files(pack)
    local manager = pack.manager
    pack:folder("configs")
    for _idx, entry in ipairs(Registry.backupPluginFiles()) do
        pack:file(entry, manager.PLUGIN_DIR .. "/" .. entry.ref, "configs/" .. entry.ref)
    end
    if not pack.kinds.content then return end
    for _idx, name in ipairs(Registry.backupPluginDirs()) do
        pack:folder(name)  -- (there and empty: none on this device)
        for file in pairs(manager:_textFiles(manager.PLUGIN_DIR .. "/" .. name)) do
            pack:copy(manager.PLUGIN_DIR .. "/" .. name .. "/" .. file, name .. "/" .. file)
            pack.counts[name] = pack.counts[name] + 1
        end
    end
end

-- The settings folder's other files: groups, folders, pins that are no book's
local function stores(pack)
    pack:folder("settings")
    for _idx, entry in ipairs(Registry.backupSettingsFiles()) do
        pack:file(entry, pack.manager.SETTINGS_DIR .. "/" .. entry.ref, "settings/" .. entry.ref)
    end
    if pack.kinds.books then
        local groups = Restore.groupsIn(pack.manager.SETTINGS_DIR) or {}
        pack.counts.groups = #groups
        pack:namesIn(groups)
    end
end

local function singleBooks(pack)
    if not pack.kinds.books then return end
    local out = {}
    for _idx, path in ipairs(pack:books()) do
        local store = BookStore.settings(path)
        if store and store:isEmpty() and exists(store.file) and not Restore.tableIn(store.file)
                and not Restore.tableIn(store.file .. ".old") then
            pack:leaveOut(path)
        elseif store and (pack.places[path] or not store:isEmpty()) then
            out[path] = store.data
            pack:names(path)
        end
        pack.step()
    end
    pack:writeJson("settings/koassistant_book_settings.json", out)
end

local function chats(pack)
    if not pack.kinds.chats then return end
    local manager = require("koassistant.chat.chat_history_manager"):new()
    local ChatPictures = require("koassistant.chat.chat_pictures")
    local out, n, files_of_pictures = {}, 0, 0
    -- The number of the file with a book's pictures: 0 = there are none, false = unreadable
    local function pictures(place)
        local file = ChatPictures.fileOf(place)
        if not file then return 0 end
        if not Restore.tableIn(file) then
            pack:leaveOut(place)
            return false
        end
        files_of_pictures = files_of_pictures + 1
        pack:folder("pictures")
        pack:copy(file, "pictures/" .. files_of_pictures .. ".lua")
        return files_of_pictures
    end
    local function add(place, title, author)
        if not BookSync.readable(place, "chats") then return pack:leaveOut(place) end
        local held = manager:readStore(place)
        -- (of the chats without a book it says that there are none)
        if next(held) == nil and exists(place) and not pack.places[place] then return end
        out[place] = { chats = held, book_title = title or "", book_author = author or "", chat_count = count(held),
            pictures = pictures(place) }
        n = n + count(held)
        pack:namesIn(held)
        if exists(place) then pack:names(place) end
    end
    add(BookSync.GENERAL)
    add(BookSync.LIBRARY)
    for path, info in pairs(manager:getChatIndex()) do
        if exists(path) then add(path, info.title, info.author) end
        pack.step()
    end
    for place in pairs(pack.places) do
        if not out[place] then add(place) end
    end
    pack:nameAway("koassistant_chat_index")
    pack.counts.chats = n
    pack:writeJson("koassistant_chats.json", out)
end

local function results(pack)
    if not pack.kinds.results then return end
    local BookSettings = require("koassistant.books.book_settings")
    pack:folder("results")
    local n = 0
    pack.counts.results = 0
    for _idx, path in ipairs(pack:books()) do
        local parts, any = {}, false
        for _idx2, part in ipairs(BookSync.BACKUP_PARTS) do
            local records = BookSync.records(path, part)
            if not records then pack:leaveOut(path) end
            -- (false: not known, which is not the same as none. Of the earlier versions an
            -- older backup says nothing: that there were none is said)
            if not records or next(records) or part == "versions" then parts[part] = records or false end
            any = any or (records ~= nil and next(records) ~= nil)
        end
        if any or parts.ahead == false or parts.results == false or pack.places[path] then
            n = n + 1
            pack:names(path)
            -- An X-Ray that goes switches its book's updates off, and this brings it back
            local store, updates = pack.is_point and not pack.kinds.books and BookStore.settings(path), nil
            if store then
                updates = {}
                for _idx2, key in ipairs({ BookSettings.KEY_XRAY_AUTO, BookSettings.KEY_XRAY_PROMOTION }) do
                    updates[key] = store:readRaw(key) or false
                end
            end
            pack:write("results/" .. n .. ".lua", SyncJoin.encode({ path = path, parts = parts, updates = updates }))
        end
        if any then pack.counts.results = pack.counts.results + 1 end
        pack.step()
    end
    pack:nameAway("koassistant_artifact_index", "koassistant_pinned_index")
end

local function notebooks(pack)
    if not pack.kinds.notebooks then return end
    local held = require("koassistant.chat.notebook").all(pack.places)
    for path in pairs(held.books) do pack:names(path) end
    held.none = {}
    for path in pairs(pack.places) do
        if not held.books[path] and exists(path) then
            held.none[path] = true
            pack:names(path)
        end
    end
    pack:nameAway("koassistant_notebook_index")
    pack.counts.notebooks = count(held.books) + count(held.kept)
    pack:write("notebooks.lua", SyncJoin.encode(held))
end

-- What the ids in it stand for, where a kind is left out
local function names(pack)
    local kinds = pack.kinds
    if not (kinds.settings or kinds.actions or kinds.books or kinds.chats) then return end
    pack:writeJson("names.json", SettingsJoin.namesIn(pack.settings, Restore.groupsIn(pack.manager.SETTINGS_DIR), kinds))
end

-- The books that are named, and what this backup is
local function manifest(pack)
    local books = {}
    for path in pairs(pack.named) do
        books[path] = { code = BookSync.codeOf(path), size = lfs.attributes(path, "size") }
        pack.step()
    end
    pack:writeJson("books.json", books)
    BookSync.saveDevice()

    local kinds, now = pack.kinds, os.time()
    -- (for a version before v0.27, which knows other parts: what it cannot take whole it
    -- is not offered. Its Replace makes the settings file what the backup has)
    local whole = kinds.settings and kinds.actions and kinds.content or false
    pack:writeJson("manifest.json", {
        version = pack.manager.BACKUP_VERSION,
        plugin_version = Paths.meta().version,
        timestamp = now,
        created_date = os.date("%Y-%m-%d %H:%M:%S", now),
        device = BookSync.thisDevice(),
        contents = {
            kinds = kinds,
            settings = whole, config_files = whole,
            book_settings = kinds.books or false,
            domains = kinds.content or false, behaviors = kinds.content or false,
            chats = kinds.chats or false, api_keys = kinds.api_keys or false,
        },
        counts = pack.counts,
        absent = pack.absent,
        unread = pack.unread,
        left_out = pack:leftOut(),
        settings_schema_version = "2",
        notes = pack.notes,
    })
end

local STEPS = { settings, files, stores, singleBooks, chats, results, notebooks, names, manifest }

--- @param opts table kinds, notes, auto; places = a restore point's (Restore.places)
--- @return table see createBackup
function BackupManager:_pack(prefix, opts)
    local kinds = {}
    for _idx, kind in ipairs(Registry.KINDS) do kinds[kind] = opts.kinds[kind] and true or nil end
    local data = LuaSettings:open(self.SETTINGS_DIR .. "/" .. SETTINGS_FILE).data
    if type(data.features) ~= "table" then data.features = {} end
    local last = os.time()
    local pack = setmetatable({
        manager = self, dir = self:_temp(), kinds = kinds, notes = opts.notes or "", settings = data,
        is_point = opts.places ~= nil, places = opts.places or {}, absent = {}, unread = {}, counts = {}, named = {},
        left_out = {},
        -- (the lock counts as left behind when nothing was heard for some minutes)
        step = function()
            if os.time() - last > 30 then
                last = os.time()
                lfs.touch(self.LOCK_FILE)
            end
        end,
    }, Pack)
    if not lfs.mkdir(pack.dir) then stop(_("The backup folder is not writable.")) end
    for _idx, step in ipairs(STEPS) do step(pack) end

    local archive = self:_temp(".koa")
    local ok, why = self:_createArchive(pack.dir, archive)
    if not ok then stop(why) end
    local left_out = pack:leftOut()
    local name = self:takeIn(archive, prefix .. os.date("%Y%m%d_%H%M%S") .. (opts.auto and "_auto" or "")
        .. (#left_out > 0 and "_incomplete" or "") .. "_" .. self.deviceTag() .. ".koa")
    if not name then stop(_("The backup could not be written. The storage may be full.")) end
    local path = self.BACKUP_DIR .. "/" .. name
    logger.info("BackupManager: made", path:match("[^/]+$"), lfs.attributes(path, "size"),
        "bytes, books left out:", #left_out)
    return { success = true, backup_path = path, backup_name = name, size = lfs.attributes(path, "size"),
        counts = pack.counts, left_out = left_out }
end

--- Make a backup.
--- @param opts table
---   kinds  { [kind] = true } (Registry.KINDS)
---   notes  a line that is kept in it
---   auto   true = nobody asked for it (cloud_backup.lua): its name says so
---   wait   function(task) -> the task's result, nil = the reader stopped it: runs it in a
---          child process (Waiting.runInSubprocess)
--- @return table { success = true, backup_path, backup_name, size, counts, left_out = the
---   names, sorted, of files that could not be read and of books with something saved that
---   is not in it: it cannot be read, or their file is not there }, or
---   { success = false, error | cancelled }
function BackupManager:createBackup(opts)
    if next(opts and opts.kinds or {}) == nil then
        return { success = false, error = _("Nothing selected.") }
    end
    return self:_underLock(function()
        return waited(opts, function() return self:_pack(PREFIX, opts) end)
    end)
end

-- ── Reading one ──────────────────────────────────────────────────────────────

local function manifestIn(dir)
    local file = io.open(dir .. "/manifest.json", "r")
    local text = file and file:read("*a")
    if file then file:close() end
    local ok, data = pcall(JSON.decode, text)
    return text and ok and type(data) == "table" and data or nil
end

--- What a backup is.
--- @return table { valid = true, manifest } or { valid = false, errors }
function BackupManager:validateBackup(backup_path)
    local dir = self:_temp(".read")
    local ok, why = self:_extractArchive(backup_path, dir, "manifest.json")
    local held = ok and manifestIn(dir)
    self:_shell('rm -rf "%s"', dir)
    if held then return { valid = true, manifest = held } end
    return { valid = false, errors = { why or Restore.DAMAGED } }
end

--- The kinds a backup has.
--- @param held table its manifest
--- @return table { [kind] = true }
function BackupManager:kindsIn(held)
    local contents, out = type(held.contents) == "table" and held.contents or {}, {}
    if type(contents.kinds) == "table" then
        for _idx, kind in ipairs(Registry.KINDS) do out[kind] = contents.kinds[kind] == true or nil end
        return out
    end
    -- One from before v0.27: the parts it could be made of
    local PARTS = {
        settings = { "settings", "actions", "content", "books" }, config_files = { "settings", "actions" },
        domains = { "content" }, behaviors = { "content" }, chats = { "chats" }, api_keys = { "api_keys" },
    }
    for part, kinds in pairs(PARTS) do
        if contents[part] == true then
            for _idx, kind in ipairs(kinds) do out[kind] = true end
        end
    end
    return out
end

-- ── Bringing one back ────────────────────────────────────────────────────────

--- The edits of built-in actions a backup holds, without those of an action that is gone.
--- @return table edits, table sentences about what was left out
function BackupManager:_validateActionOverrides(overrides)
    if type(overrides) ~= "table" then return nil, {} end
    local Actions = require("koassistant.prompts.actions")
    local known = {}
    for _idx, list in ipairs({ Actions.highlight or {}, Actions.book or {}, Actions.library or {},
            Actions.general or {}, Actions.special or {} }) do
        for key, action in pairs(list) do
            known[key] = true
            if type(action) == "table" and action.id then known[action.id] = true end
        end
    end
    local kept, told = {}, {}
    for id, edits in pairs(overrides) do
        -- (stored as "highlight:translate")
        if known[id:match("^[^:]+:(.+)$") or id] then
            kept[id] = edits
        else
            told[#told + 1] = T(_("Changes to an action that no longer exists were skipped: %1"), id)
        end
    end
    return kept, told
end

--- The reader's own actions in a backup, without the ones that are none.
--- @return table actions, table sentences about what was left out
function BackupManager:_validateCustomActions(custom_actions)
    if type(custom_actions) ~= "table" then return nil, {} end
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
        local action = custom_actions[place]
        if type(action) == "table" and ActionService.usableId(action.id) then
            has_ids = true
            break
        end
    end

    local valid, told = {}, {}
    for _idx, place in ipairs(places) do
        local action = custom_actions[place]
        -- (a template stood for the prompt in very old ones)
        if type(action) == "table" and action.text and (action.prompt or action.template) then
            if not has_ids then action.id = "ui_" .. place end
            -- no gap is left where an invalid one stood: the list is read up
            -- to its first gap, so every action after it was gone
            valid[#valid + 1] = action
        else
            told[#told + 1] = T(_("Skipped invalid custom action: %1"), place)
        end
    end
    return valid, told
end

--- Bring a backup back.
--- @param opts table
---   kinds   { [kind] = true } what of it
---   merge   true = add to what is here; else what was picked is as the backup has it
---   wait    createBackup's: for the restore point and the unpacking
---   reload, step, ui   Restore.run's
---   skip_restore_point
--- @return table Restore.run's, with `restore_point` = its path; or { success = false,
---   error | cancelled } when nothing was changed yet
function BackupManager:restoreBackup(backup_path, opts)
    if next(opts and opts.kinds or {}) == nil then
        return { success = false, error = _("Nothing selected.") }
    end
    return self:_underLock(function()
        local dir = self:_temp()
        local ready = waited(opts, function()
            local ok, why = self:_extractArchive(backup_path, dir)
            if not ok then stop(why) end
            if not manifestIn(dir) then stop(Restore.DAMAGED) end
            local places = Restore.places(dir)
            if opts.skip_restore_point then return { success = true } end
            local point = attempt(function()
                return self:_pack(POINT_PREFIX, { kinds = Restore.changes(manifestIn(dir), opts.kinds),
                    places = places, notes = "Automatic restore point" })
            end)
            if not point.success then
                stop(T(_("No restore point could be created, so nothing was changed. %1"), point.error))
            end
            return point
        end)
        if not ready.success then return ready end
        local result = Restore.run(self, dir, manifestIn(dir), opts)
        result.restore_point = ready.backup_path
        for _idx, name in ipairs(result.success and ready.left_out or {}) do
            result.notes[#result.notes + 1] =
                T(_("The previous data of %1 could not be read and is not in the restore point."), name)
        end
        return result
    end)
end

--- At the start of KOReader, before anything of the reader's is read: a restore it was
--- closed in the middle of is undone.
--- @return table|nil SetAside:undo's; or { unfinished = true, kept = a folder } where the
---   files were used since, and stay as they are; nil = there was no such restore
function BackupManager:finishRestore()
    local left = SetAside.left(self)
    if not left then return nil end
    local result
    if left:isUsedSince() then
        result = { unfinished = true, lost = {}, kept = left:giveUp() }
    else
        result = left:undo()
    end
    self:_removeTemps()
    self:_releaseLock()
    return result
end

-- ── The backups there are ────────────────────────────────────────────────────

--- @return table the newest first: `told` of each, with path, size, and the file's time where
---   the name says none
function BackupManager:listBackups()
    local out = {}
    for _idx, entry in ipairs(entriesOf(self.BACKUP_DIR)) do
        local attr = entry:match("^[^.].*%.koa$") and lfs.attributes(self.BACKUP_DIR .. "/" .. entry)
        if attr and attr.mode == "file" then
            local backup = self:told(entry)
            backup.path, backup.size, backup.time = self.BACKUP_DIR .. "/" .. entry, attr.size, backup.time or attr.modification
            out[#out + 1] = backup
        end
    end
    table.sort(out, self.newer)
    return out
end

--- @return boolean
function BackupManager:deleteBackup(backup_path)
    local ok = os.remove(backup_path)
    logger.info("BackupManager: a backup was deleted:", ok and true or false)
    return ok and true or false
end

-- No backup is older than the plugin: one with an earlier date was made while the device's
-- clock was wrong, as it is after its battery was empty
local FIRST_DAY = os.time({ year = 2025, month = 1, day = 1 })

--- Restore points go after RESTORE_POINT_RETENTION_DAYS, but never the latest one.
function BackupManager:cleanupOldRestorePoints()
    local latest = true
    for _idx, backup in ipairs(self:listBackups()) do
        if backup.is_restore_point then
            if not latest and backup.time > FIRST_DAY
                    and os.time() - backup.time > self.RESTORE_POINT_RETENTION_DAYS * 24 * 60 * 60 then
                self:deleteBackup(backup.path)
            end
            latest = false
        end
    end
end

return BackupManager
