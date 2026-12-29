--[[--
Settings a folder holds for every book in it (B108, docs/folder_groups_plan.md
section 3). The same per-book settings a group can hold (GroupSettings.keys),
under the same sidecar keys and with the same values. Nothing is written into
the books: a book's store asks here when neither the book itself nor a group it
follows has a value (Store:lookup, koassistant/storage/book_store.lua), so a
value holds for the books that are there, for those that come later and for one
nobody has opened yet. The nearest folder that sets a key decides, then the
folders above it.

A folder inside another one may go back to the value for all books: it holds
the mark BookStore.globalMarker() there, as a book does.

Storage: settings_dir/koassistant_folder_settings.lua, written through a temp
file and a rename (no safety copy of an older state stays beside it):
{ version = 1, folders = { [folder path] = { [sidecar key] = value } },
  asked = { [folder path] = true } }
`asked` = folders that were gone, about which the reader has been told once.
Folders are kept by the path the file system spells (Android has two names for
one folder); a path belongs to this device, and so do these settings. A folder
renamed or moved in KOReader takes them along (StorageRegistry.followFolderMove);
one renamed on a computer is asked about (folder_settings_ui.lua).

Pure-loadable: no UI at load, disk access lazy and fail-safe. The screen is the
group's (GroupSettings.show with `folder`), the list and the questions are
koassistant/books/folder_settings_ui.lua.
]]

local logger = require("koassistant.core.logger")

local FolderSettings = {}

FolderSettings.FILE = "koassistant_folder_settings.lua"

local data          -- { folders, asked }; nil = not read yet
local chains = {}   -- [folder] = it and the folders above it that hold settings, nearest first
local in_memory     -- a test's own table: nothing is read or written

local function store() return require("koassistant.storage.book_store") end

--- nil where there is no settings folder to ask for (a test without KOReader)
function FolderSettings.filePath()
    local ok, DataStorage = pcall(require, "datastorage")
    if not ok or type(DataStorage) ~= "table" or not DataStorage.getSettingsDir then return nil end
    return DataStorage:getSettingsDir() .. "/" .. FolderSettings.FILE
end

--- A file of folder settings as { folders, asked }; nil when there is none or
--- it is not one.
function FolderSettings.readFile(path)
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    local ok_mode, mode = pcall(function() return ok_lfs and lfs.attributes(path, "mode") end)
    if not path or not ok_mode or mode ~= "file" then return nil end
    local ok, read = pcall(dofile, path)
    if not (ok and type(read) == "table" and type(read.folders) == "table") then
        logger.warn("KOAssistant FolderSettings: the file could not be read:", path)
        return nil
    end
    local out = { folders = {}, asked = type(read.asked) == "table" and read.asked or {} }
    for folder, values in pairs(read.folders) do
        if type(folder) == "string" and type(values) == "table" and next(values) ~= nil then
            out.folders[folder] = values
        end
    end
    return out
end

-- A value as Lua source: what a per-book setting can be (a string, a number,
-- true, false, or the mark that skips the folder)
local function literal(v)
    if type(v) == "string" then return string.format("%q", v) end
    if type(v) ~= "table" then return tostring(v) end
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = string.format("[%q] = %s", k, literal(x)) end
    table.sort(parts)
    return "{ " .. table.concat(parts, ", ") .. " }"
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end

--- Write one: a temp file, then a rename over the old one.
--- @return boolean
function FolderSettings.writeFile(path, content)
    if not path then return false end
    local lines = { "return {", "    version = 1,", "    folders = {" }
    for _idx, folder in ipairs(sortedKeys(content.folders)) do
        lines[#lines + 1] = string.format("        [%q] = {", folder)
        for _k, key in ipairs(sortedKeys(content.folders[folder])) do
            lines[#lines + 1] = string.format("            [%q] = %s,", key, literal(content.folders[folder][key]))
        end
        lines[#lines + 1] = "        },"
    end
    lines[#lines + 1] = "    },"
    if next(content.asked or {}) then lines[#lines + 1] = "    asked = " .. literal(content.asked) .. "," end
    lines[#lines + 1] = "}\n"
    local tmp = path .. ".tmp"
    local file, err = io.open(tmp, "w")
    if file then
        file:write(table.concat(lines, "\n"))
        if file:close() and os.rename(tmp, path) then return true end
        os.remove(tmp)
    end
    logger.warn("KOAssistant FolderSettings: could not be saved, the old file is kept:", tostring(err or path))
    return false
end

local function load()
    if not data then
        data = in_memory or FolderSettings.readFile(FolderSettings.filePath()) or { folders = {}, asked = {} }
        chains = {}
    end
    return data
end

local function save()
    chains = {}
    if in_memory then return true end
    return FolderSettings.writeFile(FolderSettings.filePath(), data)
end

--- The file was replaced on disk (a restore): the next read opens it again.
function FolderSettings.reload()
    data, chains = nil, {}
end

--- Test seam: a table { folders, asked } in place of the file (nil = the file).
function FolderSettings._setForTests(content)
    in_memory = content and { folders = content.folders or {}, asked = content.asked or {} } or nil
    FolderSettings.reload()
end

--- A folder's path as the file system spells it, without a last slash.
function FolderSettings.realOf(folder)
    if type(folder) ~= "string" then return nil end
    local ok, ffiutil = pcall(require, "ffi/util")
    local real = ok and type(ffiutil) == "table" and type(ffiutil.realpath) == "function" and ffiutil.realpath(folder)
    real = (real or folder):gsub("/+$", "")
    return real ~= "" and real or nil
end

-- ---------------------------------------------------------------- reading
-- A folder and every folder above it that hold settings, nearest first
local function chainOf(folder)
    local chain = chains[folder]
    if not chain then
        chain = {}
        local at = folder
        while at and at ~= "" do
            if data.folders[at] then chain[#chain + 1] = at end
            at = at:match("^(.*)/[^/]*$")
        end
        chains[folder] = chain
    end
    return chain
end

--- What the folders a path lies in say for a key: the nearest one that sets
--- it. Called at every read of a per-book setting, so nothing happens while no
--- folder holds any.
--- @param path string a book, or a folder (then: what the folders ABOVE it say),
---   as the file system spells it
--- @return any value nil = none sets it, or the nearest that does goes back to
---   the value for all books
--- @return string|nil folder the one that decided
function FolderSettings.valueFor(path, key)
    if next(load().folders) == nil or type(path) ~= "string" then return nil end
    local parent = path:match("^(.*)/[^/]*$")
    if not parent then return nil end
    for _idx, folder in ipairs(chainOf(parent)) do
        local v = data.folders[folder][key]
        if v ~= nil then
            if store().isGlobalMarker(v) then return nil end
            return v, folder
        end
    end
    return nil
end

--- The folders with settings of their own that a path lies in, nearest first.
--- @return table paths (read it, do not change it)
function FolderSettings.holding(path)
    if next(load().folders) == nil or type(path) ~= "string" then return {} end
    local parent = path:match("^(.*)/[^/]*$")
    return parent and chainOf(parent) or {}
end

--- What one folder itself holds for a key (the mark included).
function FolderSettings.get(folder, key)
    local values = load().folders[folder]
    return values and values[key]
end

--- How many settings a folder holds itself.
function FolderSettings.count(folder)
    local n = 0
    for _k in pairs(load().folders[folder] or {}) do n = n + 1 end
    return n
end

--- Every folder that holds settings, by name.
--- @return table { { path, name, count, here = is it there now }, ... }
function FolderSettings.list()
    local lfs = require("libs/libkoreader-lfs")
    local out = {}
    for folder in pairs(load().folders) do
        out[#out + 1] = { path = folder, name = FolderSettings.nameOf(folder), count = FolderSettings.count(folder),
            here = lfs.attributes(folder, "mode") == "directory" }
    end
    table.sort(out, function(a, b)
        local x, y = a.name:lower(), b.name:lower()
        if x ~= y then return x < y end
        return a.path < b.path
    end)
    return out
end

--- A folder's name, short enough for one line.
function FolderSettings.nameOf(folder, max_chars)
    return require("koassistant.books.book_groups").shortName(folder:match("([^/]+)/*$") or folder, max_chars or 30)
end

-- ---------------------------------------------------------------- writing
--- Set several values of a folder at once.
--- @param values table { key = value }; FolderSettings.UNSET takes one away
FolderSettings.UNSET = {}
function FolderSettings.set(folder, values)
    local content = load()
    local own = content.folders[folder] or {}
    for key, value in pairs(values) do
        if value == FolderSettings.UNSET then own[key] = nil else own[key] = value end
    end
    content.folders[folder] = next(own) ~= nil and own or nil
    content.asked[folder] = nil
    return save()
end

--- Take every setting of a folder away.
function FolderSettings.clear(folder)
    local content = load()
    if not content.folders[folder] then return false end
    content.folders[folder], content.asked[folder] = nil, nil
    logger.info("KOAssistant FolderSettings: one folder's settings removed")
    return save()
end

--- A folder moved or renamed: its settings go along, those of the folders in
--- it too. Where the new place has settings already, its own values stay.
--- @return integer folders that moved
function FolderSettings.updateForFolderMove(old_dir, new_dir)
    local content = load()
    if next(content.folders) == nil then return 0 end
    local movedPath = require("koassistant.storage.doc_settings").movedPath
    local moves = {}
    for folder in pairs(content.folders) do
        local to = movedPath(folder, old_dir, new_dir)
        if to and to ~= folder then moves[folder] = to end
    end
    local n = 0
    for from, to in pairs(moves) do
        local own = content.folders[to] or {}
        for key, value in pairs(content.folders[from]) do
            if own[key] == nil then own[key] = value end
        end
        content.folders[to] = own
        content.folders[from], content.asked[from] = nil, nil
        n = n + 1
    end
    if n > 0 then save() end
    return n
end

-- ---------------------------------------------------------------- folders that are gone
local function isDirectory(path)
    return require("libs/libkoreader-lfs").attributes(path, "mode") == "directory"
end

-- Something lies in it (an empty one may be the place of a card that is out)
local function hasSomething(dir)
    local ok, found = pcall(function()
        for name in require("libs/libkoreader-lfs").dir(dir) do
            if name ~= "." and name ~= ".." then return true end
        end
        return false
    end)
    return ok and found == true
end

--- Whether what is not at its path may only be on a card that is out: the folder
--- it lay in is not there either, or is empty.
--- @param path string of a book or a folder
function FolderSettings.mayBeOut(path)
    local parent = path:match("^(.+)/[^/]*$")
    return not (parent and isDirectory(parent) and hasSomething(parent))
end

--- A folder with settings that is not there any more while the folder it lay
--- in is (so no card is out): renamed, moved or deleted outside KOReader, and
--- its settings reach nobody. Named once; one that came back may be named again.
--- @return string|nil folder
function FolderSettings.takeGone()
    local content = load()
    if next(content.folders) == nil then return nil end
    local gone, changed
    for _idx, folder in ipairs(sortedKeys(content.folders)) do
        if isDirectory(folder) then
            if content.asked[folder] then content.asked[folder], changed = nil, true end
        elseif not gone and not content.asked[folder] and not FolderSettings.mayBeOut(folder) then
            gone = folder
        end
    end
    if gone then content.asked[gone], changed = true, true end
    if changed then save() end
    return gone
end

-- ---------------------------------------------------------------- the facade
--- The settings object the shared pickers edit for a FOLDER: a book's surface
--- over what this folder holds, with the folders above it where a book has its
--- own folders.
--- @param folder string as the file system spells it
--- @param host table|nil { on_write = function(keys) } called after each write
function FolderSettings.facade(folder, host)
    local f = { _koa_folder_facade = true, place = "folder", folder = folder }
    local function written(keys)
        if host and host.on_write then host.on_write(keys) end
    end
    function f:readRaw(key) return FolderSettings.get(folder, key) end
    function f:has(key) return FolderSettings.get(folder, key) ~= nil end
    --- What the folders above say (Store:folderValue's answer for a book)
    function f:folderValue(key) return FolderSettings.valueFor(folder, key) end
    function f:lookup(key)
        local own = FolderSettings.get(folder, key)
        if own ~= nil then
            if store().isGlobalMarker(own) then return nil end
            return own, "own"
        end
        local v, from = FolderSettings.valueFor(folder, key)
        if v ~= nil then return v, "folder", from end
        return nil
    end
    function f:readSetting(key, default)
        local v = self:lookup(key)
        if v == nil then return default end
        return v
    end
    function f:saveSetting(key, value)
        if value == nil then return self:delSetting(key) end
        FolderSettings.set(folder, { [key] = value })
        logger.dbg("KOAssistant FolderSettings: set", key)
        written({ key })
        return self
    end
    --- Several values set together (an X-Ray preset), or one in place of older
    --- keys (`replaced`: the Type; a group's facade has a use for the label).
    function f:saveSettings(values, _label, replaced)
        local all = {}
        for _idx, key in ipairs(replaced or {}) do all[key] = FolderSettings.UNSET end
        for key, value in pairs(values) do all[key] = value end
        FolderSettings.set(folder, all)
        logger.dbg("KOAssistant FolderSettings: set several keys together")
        written(sortedKeys(values))
        return self
    end
    function f:delSetting(key)
        if FolderSettings.get(folder, key) == nil then return self end
        FolderSettings.set(folder, { [key] = FolderSettings.UNSET })
        written({ key })
        return self
    end
    function f:flush() return self end
    function f:isTrue(key) return self:readSetting(key) == true end
    function f:isFalse(key) return self:readSetting(key) == false end
    function f:nilOrTrue(key) local v = self:readSetting(key); return v == nil or v == true end
    function f:nilOrFalse(key) local v = self:readSetting(key); return v == nil or v == false end
    return f
end

return FolderSettings
