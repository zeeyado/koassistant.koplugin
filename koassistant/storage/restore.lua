--[[--
Bringing back what a backup holds. backup_manager.lua has the archives, the lock and
the restore point; it hands an unpacked backup over here (Restore.run).

What the reader picked comes back kind by kind (Registry.KINDS). After REPLACE it is as
the backup has it; after MERGE both sides' things are there, and where both have the
same one the backup's counts. The rules for settings, groups, folders and single books
are settings_join.lua's; those for chats and saved results book_sync.lua's, where a
Merge loses nothing of either side. A book the backup has nothing of keeps what it has,
in both modes, and so does a store that is no book's.

A book is found where it lies on this device, by the file itself where its folder is
another one here (BookSync.find). What belongs to a book that is not here is left
out, and the reader is told.

A restore point says of the books and files its restore was about to bring something for
that there was nothing (`places`, `absent`): Replace takes that away again. An ordinary
backup says it of the stores that are no book's (groups, chats without a book, ...).

Every file is kept aside before it is written. Whatever goes wrong, a part of the
backup that cannot be read too, puts all of it back as it was, file by file.

@module koassistant.storage.restore
]]

local JSON = require("json")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")
local BookStore = require("koassistant.storage.book_store")
local BookSync = require("koassistant.storage.book_sync")
local Registry = require("koassistant.storage.storage_registry")
local SettingsJoin = require("koassistant.storage.settings_join")
local SyncJoin = require("koassistant.storage.sync_join")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local Restore = {}

Restore.DAMAGED = _("This backup cannot be read. The file may be damaged.")

local SETTINGS_FILE = "koassistant_settings.lua"

--- Stop with a sentence for the reader. Anything else that is raised is a fault of
--- ours, and goes to the log.
function Restore.stop(sentence)
    error({ say = sentence }, 0)
end
local stop = Restore.stop

-- ── Reading ──────────────────────────────────────────────────────────────────

local function exists(file)
    return file ~= nil and lfs.attributes(file, "mode") == "file"
end

local function isFolder(path)
    return type(path) == "string" and lfs.attributes(path, "mode") == "directory"
end

local function textOf(file)
    local f = file and io.open(file, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

--- A Lua file's table, read as text alone: it finds nothing of ours to call.
--- @return table|nil
function Restore.tableIn(file)
    local text = textOf(file)
    local chunk = text and load(text, "=backup", "t", {})
    local ok, data = pcall(chunk or error)
    return chunk and ok and type(data) == "table" and data or nil
end
local tableIn = Restore.tableIn

local function sorted(t)
    local keys = {}
    for key in pairs(t) do keys[#keys + 1] = key end
    table.sort(keys)
    local i = 0
    return function()
        i = i + 1
        return keys[i], t[keys[i]]
    end
end

-- ── What was here, kept until the restore is done ────────────────────────────

local INDEXES = { "koassistant_chat_index", "koassistant_artifact_index", "koassistant_pinned_index",
    "koassistant_notebook_index" }

local function deepCopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = deepCopy(x) end
    return out
end

local Run = {}
Run.__index = Run

--- Before a file is written or removed.
function Run:keep(file)
    if not file or self.was[file] ~= nil then return end
    self.was[file] = false
    if not exists(file) then return end
    self.kept = self.kept + 1
    local aside = self.aside .. "/" .. self.kept
    local ok, why = self.manager:_copyFile(file, aside)
    if not ok then stop(why) end
    self.was[file] = aside
end

-- The stores that hold a file in memory read it again
local function forget(run)
    for path in pairs(run.books) do BookStore.invalidate(path) end
    require("koassistant.books.book_groups").reload()
    require("koassistant.books.folder_settings").reload()
    if run.reload then run.reload() end
end

-- @return table the names of files that could not be put back
local function undo(run)
    local lost = {}
    for file, aside in pairs(run.was) do
        if aside then
            -- (a card that is full has room for a move)
            if not os.rename(aside, file) and not run.manager:_copyFile(aside, file) then
                lost[#lost + 1] = file:match("[^/]+$")
            end
        else
            os.remove(file)
        end
    end
    for key, index in pairs(run.indexes) do
        if index then G_reader_settings:saveSetting(key, index) else G_reader_settings:delSetting(key) end
    end
    G_reader_settings:flush()
    forget(run)
    return lost
end

-- ── The steps ────────────────────────────────────────────────────────────────

local function unreadable(run, kind)
    stop(T(_("“%1” cannot be read from this backup. The other items can be restored without it."),
        run.manager:labelOf(kind)))
end

local function notWritten(what)
    stop(T(_("%1 could not be written. The storage may be full."), what))
end

-- (what the decoder says of a text it cannot read quotes it: the reader's chats)
-- @return table, or nil where the file is there and cannot be read
local function decoded(dir, file)
    local text = textOf(dir .. "/" .. file)
    if not text then return {} end
    local ok, data = pcall(JSON.decode, text)
    if ok and type(data) == "table" then return data end
    logger.warn("KOAssistant restore: not readable:", file, #text, "bytes")
    return nil
end

local function jsonIn(run, file, kind)
    return decoded(run.dir, file) or unreadable(run, kind)
end

local BOOKS, BOOK_SETTINGS, CHATS = "books.json", "settings/koassistant_book_settings.json", "koassistant_chats.json"

--- Where a book of the backup is here, for what is left out without it.
function Run:at(path)
    local here = self.find(path)
    if not here then self.missing[path] = true end
    return here
end

-- The backup's settings, brought up to this version. What the plugin's steps at its
-- start ask of a settings object is this
local function theirSettings(run)
    local data = {}
    local there = exists(run.dir .. "/settings/" .. SETTINGS_FILE)
    if there then
        data = tableIn(run.dir .. "/settings/" .. SETTINGS_FILE)
        if not data then unreadable(run, "settings") end
    end
    if type(data.features) ~= "table" then data.features = {} end
    -- What of the settings is in it: an older backup held all of them or the keys alone
    local contents = run.contents
    run.holds_settings = there and (contents.kinds or { settings = contents.settings, actions = contents.settings,
        content = contents.settings, api_keys = contents.api_keys }) or {}
    if run.holds_settings.settings or contents.kinds then
        require("koassistant.storage.migrations").runAll({
            readSetting = function(_self, key) return data[key] end,
            saveSetting = function(_self, key, value) data[key] = value end,
        }, function(provider) return (data.features.api_keys or {})[provider] ~= nil end)
    end
    if run.kinds.actions and run.holds_settings.actions then
        local told
        data.custom_actions, told = run.manager:_validateCustomActions(data.custom_actions)
        for _idx, line in ipairs(told) do run.notes[#run.notes + 1] = line end
        data.builtin_action_overrides, told = run.manager:_validateActionOverrides(data.builtin_action_overrides)
        for _idx, line in ipairs(told) do run.notes[#run.notes + 1] = line end
    end
    return data
end

-- Both devices have a file of their own with API keys: this one's stays, the keys it
-- lacks go with the ones that were typed into Settings
local function keysOfFile(run)
    local mine, theirs = tableIn(run.manager.PLUGIN_DIR .. "/apikeys.lua"), tableIn(run.dir .. "/configs/apikeys.lua")
    if not (run.merge and run.kinds.api_keys and mine and theirs) then return end
    local BaseHandler = require("koassistant.api.base")
    local features = run.theirs.features
    for provider, value in pairs(theirs) do
        local have = {}
        for _idx, entry in ipairs(type(mine[provider]) == "table" and mine[provider] or { mine[provider] }) do
            have[type(entry) == "table" and entry.key or entry] = true
        end
        local new = {}
        for _idx, entry in ipairs(type(value) == "table" and value or { value }) do
            local key = type(entry) == "table" and entry.key or entry
            if type(key) == "string" and not have[key] and not BaseHandler.isPlaceholderKey(key) then new[#new + 1] = entry end
        end
        if #new > 0 then
            features.api_keys = SettingsJoin.keys({ [provider] = new }, features.api_keys or {})
        end
    end
end

local function settings(run)
    local kinds = {}
    for _idx, kind in ipairs({ "settings", "actions", "content", "api_keys" }) do
        kinds[kind] = run.kinds[kind] and run.holds_settings[kind] or nil
    end
    if next(kinds) == nil then return end
    local theirs = SettingsJoin.rename(run.theirs, run.maps)
    local features = theirs.features
    features.custom_domains = SettingsJoin.renameList(features.custom_domains, run.maps.domains)
    features.custom_behaviors = SettingsJoin.renameList(features.custom_behaviors, run.maps.behaviors)
    local file = run.manager.SETTINGS_DIR .. "/" .. SETTINGS_FILE
    local index = G_reader_settings:readSetting("koassistant_notebook_index") or {}
    run:keep(file)
    run.mine.data = SettingsJoin.take(run.mine.data, theirs, {
        kinds = kinds, merge = run.merge, same_device = run.same_device, exists = isFolder,
        has_notebooks = next(index) ~= nil,
        has_key = function(provider) return require("koassistant.api.base").getApiKey(provider, run.mine) ~= nil end,
    })
    run.mine:flush()
    if not tableIn(file) then notWritten(run.manager:labelOf("settings")) end
    if run.reload then run.reload() end
end

local function bringFile(run, from, to)
    if exists(to) and textOf(from) == textOf(to) then return end
    run:keep(to)
    local ok, why = run.manager:_copyFile(from, to)
    if not ok then stop(why) end
end

-- A file the backup says there was none of
local function takeAway(run, entry, file)
    if run.merge or not run.absent[entry.ref] or not exists(file) then return false end
    -- (another device's folders say nothing about the ones that are here)
    if entry.holds == "folders" and not run.same_device then return false end
    run:keep(file)
    os.remove(file)
    return true
end

local function files(run)
    for _idx, entry in ipairs(Registry.backupPluginFiles()) do
        if run.kinds[entry.kind] then
            local from, to = run.dir .. "/configs/" .. entry.ref, run.manager.PLUGIN_DIR .. "/" .. entry.ref
            if not exists(from) then
                if not takeAway(run, entry, to) and not run.merge and exists(to) then
                    run.notes[#run.notes + 1] = T(_("The backup does not contain %1. The existing file was kept."), entry.ref)
                end
            elseif not (run.merge and entry.kind == "api_keys" and tableIn(to)) then
                bringFile(run, from, to)
            end
        end
    end
end

-- The folders with domains and behaviors as files
local function folders(run)
    if not run.kinds.content then return end
    for _idx, name in ipairs(Registry.backupPluginDirs()) do
        local from, to = run.dir .. "/" .. name, run.manager.PLUGIN_DIR .. "/" .. name
        if isFolder(from) then
            local there = run.manager:_textFiles(from)
            if not isFolder(to) then lfs.mkdir(to) end
            for file in pairs(there) do bringFile(run, from .. "/" .. file, to .. "/" .. file) end
            if not run.merge then
                for file in pairs(run.manager:_textFiles(to)) do
                    if not there[file] then
                        run:keep(to .. "/" .. file)
                        os.remove(to .. "/" .. file)
                    end
                end
            end
        end
    end
end

local function singleBooks(run)
    if not run.kinds.books then return end
    for path, values in sorted(jsonIn(run, BOOK_SETTINGS, "books")) do
        local here = type(values) == "table" and run:at(path)
        local store = here and BookStore.settings(here)
        if store then
            local theirs = {}
            for key, value in pairs(SettingsJoin.rename(values, run.maps)) do
                if BookStore.isPluginKey(key) and type(value) ~= "function" then theirs[key] = value end
            end
            run.books[here] = true
            run:keep(store.file)
            store.data = SettingsJoin.book(store.data, theirs, run.merge or run:again(here, "settings"))
            store.dirty = true
            if not store:flush() then notWritten(here:match("[^/]+$")) end
        end
    end
end

-- The files of the settings folder beside the settings (Registry.backupSettingsFiles),
-- by what they hold: how one is read, joined and written
local STORES = {}

STORES.pins = {
    read = function(file) return require("koassistant.artifacts.pinned_manager").readFile(file) end,
    empty = function() return {} end,
    join = function(run, mine, theirs) return run.merge and SettingsJoin.things(mine, theirs) or theirs end,
    write = function(file, pins) return require("koassistant.artifacts.pinned_manager").writeFile(file, pins) end,
}

STORES.folders = {
    read = function(file) return require("koassistant.books.folder_settings").readFile(file) end,
    empty = function() return { folders = {}, asked = {} } end,
    join = function(run, mine, theirs)
        local out, missing = SettingsJoin.folders(mine, SettingsJoin.rename(theirs, run.maps), run)
        if missing > 0 then
            run.notes[#run.notes + 1] = T(_("Folder settings skipped because the folder is not on this device: %1"), missing)
        end
        return out
    end,
    write = function(file, content) return require("koassistant.books.folder_settings").writeFile(file, content) end,
}

STORES.groups = {
    read = function(file)
        local data = tableIn(file)
        if not data then return nil end
        data = type(data.book_groups) == "table" and data.book_groups or {}
        if type(data.groups) ~= "table" then data.groups = {} end
        return data
    end,
    empty = function() return { version = 1, groups = {} } end,
    join = function(run, mine, theirs)
        local groups = SettingsJoin.renameList(SettingsJoin.rename(theirs.groups, run.maps), run.maps.groups)
        mine.groups = SettingsJoin.groups(mine.groups, groups, run)
        -- (an older version of the plugin counts its groups on from it)
        mine.next_id = math.max(tonumber(mine.next_id) or 1, tonumber(theirs.next_id) or 1)
        return mine
    end,
    write = function(file, data)
        local store = LuaSettings:open(file)
        store:saveSetting("book_groups", data)
        store:flush()
        return tableIn(file) ~= nil
    end,
}

local function stores(run)
    for _idx, entry in ipairs(Registry.backupSettingsFiles()) do
        local way = STORES[entry.holds]
        local from, to = run.dir .. "/settings/" .. entry.ref, run.manager.SETTINGS_DIR .. "/" .. entry.ref
        if entry.ref == "koassistant_pinned_library.lua" and not exists(from) then
            from = run.dir .. "/settings/koassistant_pinned_multi_book.lua"  -- (its name in an old backup)
        end
        if run.kinds[entry.kind] and not exists(from) then
            takeAway(run, entry, to)
        elseif run.kinds[entry.kind] then
            local theirs = way.read(from)
            if not theirs then unreadable(run, entry.kind) end
            run:keep(to)
            if not way.write(to, way.join(run, exists(to) and way.read(to) or way.empty(), theirs)) then
                notWritten(entry.ref)
            end
        end
    end
end

-- A second copy of the same book in the backup joins what the first one brought
function Run:again(here, what)
    local key = what .. "\0" .. here
    local again = self.brought[key] == true
    self.brought[key] = true
    return again
end

function Run:part(here, part, records)
    self.books[here] = true
    if not BookSync.restore(here, part, records, { merge = self.merge or self:again(here, part), ui = self.ui,
            features = self.mine.data.features or {},
            before = function(list) for _idx, file in ipairs(list) do self:keep(file) end end }) then
        notWritten(here:match("[^/]+$"))
    end
end

local function chats(run)
    if not run.kinds.chats then return end
    for path, held in sorted(jsonIn(run, CHATS, "chats")) do
        local here = run:at(path == "__MULTI_BOOK_CHATS__" and BookSync.LIBRARY or path)
        if here and type(held) == "table" and type(held.chats) == "table" then
            local records = {}
            for id, chat in pairs(held.chats) do
                if type(chat) == "table" then
                    chat.document_path = nil
                    records[id] = BookSync.fromPaths(SettingsJoin.rename(chat, run.maps), run.find)
                end
            end
            run:part(here, "chats", records)
        end
        run.step()
    end
    -- The folders chats were kept in before v0.10: put where the plugin's own step for
    -- them looks (AskGPT:migrateChatsToDocSettings), which the caller starts
    local old = run.dir .. "/chats"
    if isFolder(old) then
        local ok, why = run.manager:_copyDirectory(old, run.manager.CHAT_DIR)
        if not ok then stop(why) end
        run.v1_chats = true
    end
end

local function results(run)
    if not (run.kinds.results and isFolder(run.dir .. "/results")) then return end
    local names = {}
    for name in lfs.dir(run.dir .. "/results") do
        if name:match("%.lua$") then names[name] = true end
    end
    for name in sorted(names) do
        local held = SyncJoin.decode(textOf(run.dir .. "/results/" .. name))
        if not (held and type(held.parts) == "table") then unreadable(run, "results") end
        local here = run:at(held.path)
        for _idx, part in ipairs(here and { "ahead", "results" } or {}) do
            local records = held.parts[part]
            if records == nil and not run.merge then records = {} end
            -- (false: it could not be read when the backup was made)
            if records then run:part(here, part, records) end
        end
        run.step()
    end
end

local function notebooks(run)
    if not (run.kinds.notebooks and exists(run.dir .. "/notebooks.lua")) then return end
    local Notebook = require("koassistant.chat.notebook")
    local held = SyncJoin.decode(textOf(run.dir .. "/notebooks.lua"))
    if not (held and type(held.books) == "table" and type(held.kept) == "table") then unreadable(run, "notebooks") end
    -- (one that was made now goes again when the restore fails)
    local function aside(file, made)
        if not made then run:keep(file) elseif run.was[file] == nil then run.was[file] = false end
    end
    local function bring(here, text, merge)
        run.books[here] = true
        run:keep(BookStore.pathFor(here, BookStore.SETTINGS_FILE))
        if not Notebook.bring(here, text, merge, aside) then notWritten(here:match("[^/]+$")) end
    end
    for path, text in sorted(held.books) do
        local here = run:at(path)
        if here and not Notebook.getPath(here) then
            -- (kept in a folder of the reader's own, and none is set)
            run.notes[#run.notes + 1] = Notebook.getPathError(here)
            break
        elseif here then
            bring(here, text, run.merge or run:again(here, "notebook"))
        end
    end
    for path in sorted(not run.merge and held.none or {}) do
        local here = run:at(path)
        if here and Notebook.exists(here) then
            run.books[here] = true
            run:keep(BookStore.pathFor(here, BookStore.SETTINGS_FILE))
            run:keep(Notebook.getPath(here))
            Notebook.remove(here)
        end
    end
    for name, text in sorted(held.kept) do
        -- Its book was gone there. Where it is on this device it is that book's again
        local path = Notebook.bookIn(text)
        local here = path and run.find(path)
        if here and Notebook.getPath(here) then
            bring(here, text, true)
        elseif not Notebook.bringKept(name, text, aside) then
            notWritten(name)
        end
    end
end

-- (the books' own settings last: an X-Ray that goes switches its book's automatic one off)
local STEPS = { settings, files, folders, stores, chats, results, notebooks, singleBooks }

-- ── The run ──────────────────────────────────────────────────────────────────

--- The groups a folder's file holds, nil without one.
function Restore.groupsIn(dir)
    local held = STORES.groups.read(dir .. "/koassistant_book_groups.lua")
    return held and held.groups
end

--- The kinds a restore of these changes.
--- @param manifest table
--- @param kinds table what the reader picked
--- @return table
function Restore.changes(manifest, kinds)
    local out = {}
    for kind, picked in pairs(kinds) do out[kind] = picked or nil end
    -- (a backup from before v0.27 has the pinned answers of general chats with the settings)
    if out.settings and not (manifest.contents or {}).kinds then out.results = true end
    return out
end

-- Where the books of an unpacked backup are here. It can take long, so it is looked up
-- once, and what was found lies beside the backup: a child process finds, the app reads
local function found(dir)
    local held = tableIn(dir .. "/.found.lua")
    if held then return held end
    local books = decoded(dir, BOOKS) or stop(Restore.DAMAGED)
    if next(books) == nil then  -- (one from before v0.27 has no list of its books)
        for _idx, name in ipairs({ BOOK_SETTINGS, CHATS }) do
            for path in pairs(decoded(dir, name) or {}) do books[path] = {} end
        end
    end
    held = BookSync.find(books)
    local out = io.open(dir .. "/.found.lua", "w")
    if out then
        out:write("return ", require("dump")(held), "\n")
        out:close()
    end
    return held
end

--- The books and stores a backup says something of, where they are here: of these a
--- restore point says too that there was nothing.
--- @return table { [path] = true }
function Restore.places(dir)
    local out = { [BookSync.GENERAL] = true, [BookSync.LIBRARY] = true }
    for _path, here in pairs(found(dir)) do out[here] = true end
    return out
end

--- @param manager table the BackupManager: its folders, its way to copy a file
--- @param dir string the unpacked backup
--- @param manifest table
--- @param opts table
---   kinds   { [kind] = true } what the reader picked of it
---   merge   true = add to what is here
---   reload  function: the running plugin reads its settings file again
---   step    function called as it goes on, for a sign of life
---   ui      the window in front
--- @return table { success = true, notes = what the reader is told, books = { [path] = true }
---   touched, missing = the books that are not here, sorted, v1_chats_restored }, or
---   { success = false, error, rolled_back, lost = files that could not be put back }
function Restore.run(manager, dir, manifest, opts)
    local device = type(manifest.device) == "table" and manifest.device.id
    local run = setmetatable({
        manager = manager, dir = dir, contents = manifest.contents or {}, merge = opts.merge == true,
        kinds = Restore.changes(manifest, opts.kinds),
        same_device = device ~= nil and device == BookSync.thisDevice().id,
        reload = opts.reload, step = opts.step or function() end, ui = opts.ui,
        aside = dir .. "/.was_here", was = {}, kept = 0, indexes = {}, brought = {},
        books = {}, missing = {}, notes = {}, absent = {},
        -- (what the joins of folders and groups ask: SettingsJoin.folders, groups)
        exists = isFolder,
        holds = function(follow) return not require("koassistant.books.group_sync").isAway(follow) end,
    }, Run)
    for _idx, ref in ipairs(type(manifest.absent) == "table" and manifest.absent or {}) do run.absent[ref] = true end
    for _idx, key in ipairs(INDEXES) do
        run.indexes[key] = deepCopy(G_reader_settings:readSetting(key)) or false
    end

    local ok, why = pcall(function()
        lfs.mkdir(run.aside)
        run.mine = LuaSettings:open(manager.SETTINGS_DIR .. "/" .. SETTINGS_FILE)
        run.theirs = theirSettings(run)
        local mine, theirs = run.mine.data.features or {}, run.theirs.features
        local named = decoded(dir, "names.json") or stop(Restore.DAMAGED)
        run.maps = run.same_device and {} or {
            domains = SettingsJoin.names("domains", mine.custom_domains, theirs.custom_domains or named.domains),
            behaviors = SettingsJoin.names("behaviors", mine.custom_behaviors, theirs.custom_behaviors or named.behaviors),
            actions = SettingsJoin.names("actions", run.mine.data.custom_actions, run.theirs.custom_actions or named.actions),
            groups = SettingsJoin.names("groups", Restore.groupsIn(manager.SETTINGS_DIR),
                Restore.groupsIn(dir .. "/settings") or named.groups),
        }
        keysOfFile(run)
        local books = found(dir)
        run.find = function(path)
            return books[path] or (exists(path) or path == BookSync.GENERAL or path == BookSync.LIBRARY) and path or nil
        end
        run.place = run.find
        -- (a record names a book by its code: it is found by the codes looked up so far)
        for _path, here in pairs(books) do BookSync.codeOf(here, run.ui) end
        BookSync.saveDevice()
        -- What this device remembers of its syncs is about what it had until now: with
        -- it, whatever the backup does not have would look deleted by the reader (B506)
        require("koassistant.storage.cloud_sync").startOver()
        for _idx, step in ipairs(STEPS) do step(run) end
    end)
    if ok then
        G_reader_settings:flush()
        forget(run)
        local missing = {}
        for path in sorted(run.missing) do missing[#missing + 1] = path end
        return { success = true, notes = run.notes, books = run.books, missing = missing,
            v1_chats_restored = run.v1_chats == true }
    end
    local lost = undo(run)
    if type(why) ~= "table" then
        logger.err("KOAssistant restore: stopped by an error:", why)
        why = { say = _("An unexpected error occurred. See KOReader's crash.log for details.") }
    end
    logger.warn("KOAssistant restore: failed, put back, not put back:", #lost)
    return { success = false, error = why.say, rolled_back = #lost == 0, lost = lost }
end

return Restore
