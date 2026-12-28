--[[--
Files as they were, until a change to many of them is through (a restore: restore.lua).

Before a file is written or removed it is copied into a folder, and a LIST in the folder of
the backups says which copy belongs where. `undo` puts everything back. The list is there
as long as the change is not through: where KOReader was closed in the middle, the next
start finds it (main.lua, before anything of the reader's is read) and undoes what was
done: BackupManager:finishRestore.

A copy and its line in the list are on the disk before the file is touched, since a device
that is switched off by force loses what was written in the last seconds. What cannot be
put back (a card that is full, or was taken out) is never thrown away: its copies stay in
a folder of the backups' folder, and the reader is told.

The list: in its first line the folder with the copies; then for each file, with tabs in
between, the name of its copy, or "-" where there was none, when it was written last, where
it belongs, and "." (a line without it was cut off). The line "=" says that an undo has
already removed the files there were none of. KOReader's own lists of the books with saved
things are kept beside the copies.

@module koassistant.storage.set_aside
]]

local Registry = require("koassistant.storage.storage_registry")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local SetAside = {}
SetAside.__index = SetAside

local LIST, INDEXES = ".restoring", "indexes.lua"
-- A file that was written to so long after the last line of the list was so by something
-- else than what was cut off: seconds
local MARGIN = 600

local function exists(file)
    return lfs.attributes(file, "mode") == "file"
end

local function append(path, text)
    local file = io.open(path, "a")
    local ok = file and file:write(text) and true or false
    if file then ok = file:close() and ok end
    if ok then
        Registry.toDisk(path)
        return true
    end
    return false, T(_("%1 could not be written. The storage may be full."), path:match("[^/]+$"))
end

-- A path in one line and without tabs, and back
local function inLine(path) return (path:gsub("[\\\n\t]", { ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t" })) end
local function outOfLine(text) return (text:gsub("\\(.)", { ["\\"] = "\\", n = "\n", t = "\t" })) end

local function new(manager, dir)
    return setmetatable({ manager = manager, dir = dir, list = manager.BACKUP_DIR .. "/" .. LIST,
        entries = {}, known = {}, copies = 0 }, SetAside)
end

--- Before the first file is touched.
--- @param manager table the BackupManager: its folder, its way to copy a file
--- @param dir string where the copies go
--- @return table|nil, string|nil the sentence for the reader
function SetAside.start(manager, dir)
    local self, lists = new(manager, dir), {}
    lfs.mkdir(dir)
    for _idx, key in ipairs(Registry.indexKeys()) do lists[key] = G_reader_settings:readSetting(key) or false end
    local ok, why = append(dir .. "/" .. INDEXES, "return " .. require("dump")(lists) .. "\n")
    if ok then ok, why = append(self.list, inLine(dir) .. "\n") end
    if ok then return self end
    os.remove(self.list)
    return nil, why
end

--- Whether a change was left in the middle.
--- @param folder string the backups'
function SetAside.isLeft(folder)
    return exists(folder .. "/" .. LIST)
end

--- A change that was left in the middle, to be undone.
--- @return table|nil
function SetAside.left(manager)
    local file = io.open(manager.BACKUP_DIR .. "/" .. LIST, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    local self
    -- (the file of a line that was cut off was not touched yet)
    for line in text:gmatch("([^\n]*)\n") do
        local copy, written, path = line:match("^([^\t]*)\t(%-?%d+)\t([^\t]+)\t%.$")
        if not self then
            self = new(manager, outOfLine(line))
        elseif copy then
            self.entries[#self.entries + 1] = { file = outOfLine(path), copy = copy ~= "-" and copy or nil,
                written = tonumber(written) }
        elseif line == "=" then
            self.cleared = true
        end
    end
    return self or new(manager, "")
end

--- Before files are written or removed. KOReader reads the last whole copy it has of one
--- of its settings files (".old") where the file is gone or torn: the two go together.
--- @param files table paths
--- @param made boolean|nil they were made just now, and go again
--- @return boolean ok, string|nil the sentence for the reader
function SetAside:keep(files, made)
    local lines, entries = {}, {}
    for _idx, file in ipairs(files) do
        for i, path in ipairs(self.known[file] and {} or { file, file .. ".old" }) do
            local copy
            if exists(path) and not (made and i == 1) then
                self.copies = self.copies + 1
                copy = self.copies .. "_" .. path:match("[^/]+$"):gsub("%c", "_")
                local ok, why = self.manager:_copyFile(path, self.dir .. "/" .. copy)
                if not ok then return false, why end
                Registry.toDisk(self.dir .. "/" .. copy)
            end
            lines[#lines + 1] = string.format("%s\t%d\t%s\t.\n", copy or "-",
                lfs.attributes(path, "modification") or 0, inLine(path))
            entries[#entries + 1] = { file = path, copy = copy }
        end
        self.known[file] = true
    end
    if #lines == 0 then return true end
    local ok, why = append(self.list, table.concat(lines))
    -- (nothing is written to a file that is not in the list)
    if not ok then return false, why end
    for _idx, entry in ipairs(entries) do self.entries[#self.entries + 1] = entry end
    return true
end

--- The change is through.
function SetAside:finish()
    for _idx, entry in ipairs(self.entries) do Registry.toDisk(entry.file) end
    os.remove(self.list)
end

--- Whether the files a change that was left in the middle had to do with were used after it:
--- by a version of the plugin that knows no list. What was made with it is not to be undone.
function SetAside:isUsedSince()
    local last = lfs.attributes(self.list, "modification") or 0
    for _idx, entry in ipairs(self.entries) do
        local written = lfs.attributes(entry.file, "modification")
        -- (untouched ones can have any date: the clock may have been set back)
        if written and written ~= entry.written and written > last + MARGIN then return true end
    end
    return false
end

-- The copies of these files, in a folder that stays.
-- @return string|nil the folder, nil where there is no copy
function SetAside:_keepCopies(entries)
    local where = {}
    for _idx, entry in ipairs(entries) do
        if entry.copy then where[#where + 1] = entry.copy .. "\t" .. entry.file .. "\n" end
    end
    if #where > 0 then
        local kept = self.manager.BACKUP_DIR .. "/previous_files_" .. os.date("%Y%m%d_%H%M%S")
        os.remove(self.dir .. "/" .. INDEXES)
        append(self.dir .. "/list.txt", table.concat(where))
        -- (as long as the list is there, the folder it names is not removed)
        if not os.rename(self.dir, kept) then return self.dir end
        os.remove(self.list)
        return kept
    end
    os.remove(self.list)
end

--- Nothing is undone, and the files as they were stay in a folder.
--- @return string|nil the folder
function SetAside:giveUp()
    return self:_keepCopies(self.entries)
end

-- Whether two files have the same in them
local function isSame(a, b)
    if lfs.attributes(a, "size") ~= lfs.attributes(b, "size") then return false end
    local one, other = io.open(a, "rb"), io.open(b, "rb")
    local same = one ~= nil and other ~= nil
    while same do
        local block = one:read(65536)
        same = other:read(65536) == block
        if not block then break end
    end
    if one then one:close() end
    if other then other:close() end
    return same
end

function SetAside:_putBack(entry)
    local copy = self.dir .. "/" .. entry.copy
    -- (put back already, by an undo that was cut off itself)
    if not exists(copy) then return exists(entry.file) end
    if os.rename(copy, entry.file) then return true end
    -- (another card: nothing can be moved there, and a file nothing was written to stays)
    if not isSame(copy, entry.file) then
        if not self.manager:_copyFile(copy, entry.file) then return false end
        Registry.toDisk(entry.file)
    end
    os.remove(copy)
    return true
end

--- Everything as it was.
--- @return table { lost = the names of files that are not as they were, kept = the folder
---   where what was in them is from now on, or nil }
function SetAside:undo()
    local lost, open, before = {}, {}, nil
    local function isLost(entry) lost[#lost + 1] = entry.file:match("[^/]*/?[^/]+$") end
    -- First what was not there. On a card that is full it makes room; and where a card
    -- takes "A.md" and "a.md" for one name, the one that was there comes after it
    for _idx, entry in ipairs(self.entries) do
        if entry.copy then
            open[#open + 1] = entry
        elseif not self.cleared then
            os.remove(entry.file)
            if exists(entry.file) then isLost(entry) end
        end
    end
    append(self.list, "\n=\n")
    -- One may need the room another one gives: again as long as it helps
    repeat
        before = #open
        local left = {}
        for _idx, entry in ipairs(open) do
            if not self:_putBack(entry) then left[#left + 1] = entry end
        end
        open = left
    until #open == 0 or #open == before

    local chunk = loadfile(self.dir .. "/" .. INDEXES, "t", {})
    local ok, lists = pcall(chunk or error)
    for key, index in pairs(chunk and ok and lists or {}) do
        if index then G_reader_settings:saveSetting(key, index) else G_reader_settings:delSetting(key) end
    end
    G_reader_settings:flush()

    for _idx, entry in ipairs(open) do isLost(entry) end
    logger.warn("KOAssistant: a restore was undone, files:", #self.entries, "not as they were:", #lost)
    return { lost = lost, kept = self:_keepCopies(open) }
end

return SetAside
