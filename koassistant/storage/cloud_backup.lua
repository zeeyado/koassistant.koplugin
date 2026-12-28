--[[--
The backups in the cloud folder (B1126), and the one that is made without being asked
for (B1128).

They lie in a folder of their own in the cloud folder (cloud_sync.lua has the way to it),
each under the name it has on its device, which says whose it is and when it was made
(BackupManager:told). One that is downloaded is a backup of this device's list like any
other.

KOReader's Cloud storage keeps the app waiting while a file is on its way, and a backup can
be large. So it is called in a child process: the screen stays alive, and a tap stops it.
On macOS a child process may not look up a server's address (docs/koreader_gotchas.md,
"getaddrinfo"): there it is called in the app itself.

What this device put there, and what it still has to do there, it notes with the folder
(`notes`), so another folder begins with nothing. It is done after a start or a wake-up, or as
soon as there is a connection (`look`). There is one upload at a time, and what is on its way is
known on the disk too (`wayFile`), for KOReader can be closed over it. By itself this device
deletes and writes over only what is its own by these notes. A name is not enough for that:
another device can have this one's KOReader folder. And under a name that a reader gave, what
lies there can be another device's a moment later (`isOurs`).

@module koassistant.storage.cloud_backup
]]

local BookSync = require("koassistant.storage.book_sync")
local CloudSync = require("koassistant.storage.cloud_sync")
local Registry = require("koassistant.storage.storage_registry")
local SyncJoin = require("koassistant.storage.sync_join")
local lfs = require("libs/libkoreader-lfs")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local CloudBackup = {}

--- Whether the cloud is asked in a child process.
CloudBackup.in_child = require("ffi").os ~= "OSX"

local function uiManager() return require("ui/uimanager") end
local function waits() return require("koassistant.ui.waiting") end
local function newManager() return require("koassistant.storage.backup_manager"):new() end

-- ── One errand in the cloud folder ───────────────────────────────────────────

-- How many errands are under way, an automatic backup that is being made among them
local at_work = 0

-- @param text string|nil what is on the screen meanwhile; nil = nobody asked for it: only
--   with a connection that is there, and nothing is on the screen
-- @param work function(door, moved) -> table, with `why` where it failed
-- @param done function(result, how) result.why = CloudSync.reason's. Without a result how =
--   "stopped" (by the reader), or "none": no child process started, which they were told
local function errand(plugin, text, work, done)
    CloudSync.forBackups(plugin, text == nil, function(door)
        local function task(moved)
            local out
            local ok, err = pcall(function()
                local why = door.open()
                out = why and { why = why } or work(door, moved)
            end)
            if ok then return out end
            logger.warn("KOAssistant: a backup's way to the cloud ended by an error:",
                (tostring(err):gsub("%w+://%S+", "<address>")))
            return { why = "failed" }
        end
        at_work = at_work + 1
        local function ended(result, how)
            at_work = at_work - 1
            done(result, how)
        end
        if not CloudBackup.in_child then
            -- (the app stands still: something has to say why)
            local message = waits().message{ text = text or _("Uploading a backup…"), corner = text == nil,
                dismissable = false }
            uiManager():show(message)
            uiManager():forceRePaint()
            local result = task(function() message.move() end)
            uiManager():close(message)
            ended(result)
        elseif text then
            require("ui/trapper"):wrap(function()
                local completed, result, how = waits().runInSubprocess(T(_("%1 (tap to cancel)"), text), task)
                ended(completed and (result or { why = "failed" }) or nil, how)
            end)
        else
            waits().run(function()
                local ran, result = waits().beside("", task)
                ended(ran and (result or { why = "failed" }) or nil, "none")
            end, { quiet = function() end })
        end
    end, function(why) done({ why = why }) end)
end

-- What the cloud says of its files, and what their names do; the newest first
local function told(manager, items)
    local out = {}
    for i, item in ipairs(items) do
        out[i] = manager:told(item.name)
        out[i].size, out[i].url, out[i].time = item.size, item.url, out[i].time or item.time or 0
    end
    table.sort(out, manager.newer)
    return out
end

--- The backups that lie there, of every device, the newest first.
--- @param done function(list|nil, why|nil) neither: the reader stopped it
function CloudBackup.list(plugin, done)
    errand(plugin, _("Retrieving the list of backups…"), function(door)
        local items, why = door.list()
        return { items = items, why = why }
    end, function(result)
        if not (result and result.items) then return done(nil, result and result.why) end
        done(told(newManager(), result.items))
    end)
end

--- One of them on this device: it was made here, or downloaded before.
--- @param size number|nil what the cloud says of it (some FTP servers do not)
--- @return table|nil as BackupManager:listBackups has it
function CloudBackup.here(name, size)
    for _idx, backup in ipairs(newManager():listBackups()) do
        if backup.name == name and (not size or backup.size == size) then return backup end
    end
end

--- Bring one to this device.
--- @param done function(backup|nil, why|nil) neither: the reader stopped it
function CloudBackup.fetch(plugin, item, done)
    local manager = newManager()
    local part = manager:_temp(".download")
    errand(plugin, _("Downloading…"), function(door, moved)
        local ok, why = door.get(item, part, moved)
        return { why = not ok and why or nil }
    end, function(result)
        local name = result and not result.why and manager:takeIn(part, item.name)
        if not name then
            os.remove(part)
            return done(nil, result and (result.why or "not_saved"))
        end
        done(CloudBackup.here(name))
    end)
end

-- ── What there is to do ──────────────────────────────────────────────────────

local TRIES = 3             -- so often a backup is on its way before it is given up
local PAUSE = 3600          -- so long nothing goes by itself after the cloud did not take something
local LATE = 600            -- so long after an upload some of it can still arrive there
local FORGET = 30 * 86400   -- so long is tried what the cloud does not delete

-- Whether that much time has gone by. A clock that was set back counts too: a reader that
-- was empty can start in 1970, and its backups are then the oldest by their names
local function isPast(time, every, now) return math.abs(now - time) >= every end

-- What this device notes of its backups in the cloud folder, by name:
--   waits = it is to be uploaded, and was on its way so often in vain
--   part = when it was last on its way, where that did not end well: what lies there of it goes
--   of = the size of all of it: at that size it stays. Without, the reader does not want it there
--   size = an automatic one that is there whole: only so many of these stay
--   was = the size it had here until it was deleted: whether it is there whole is not looked up yet
--   done = an automatic one that does not go by itself (again)
local function notes()
    local folder = CloudSync.anyFolder()
    if folder and type(folder.backups) ~= "table" then folder.backups = {} end
    return folder and folder.backups or {}
end

local function noteOf(name)
    local all = notes()
    all[name] = all[name] or {}
    return all[name]
end

-- The automatic ones that the reader uploaded: by itself this device never deletes them in a
-- cloud folder. (The notes end with their folder, and this must not)
local function byHand()
    local device = BookSync.device()
    device.by_hand = device.by_hand or {}
    return device.by_hand
end

local function sizeHere(manager, name) return lfs.attributes(manager.BACKUP_DIR .. "/" .. name, "size") end

-- Whether what lies there under this name can only be this device's: the name says so, or some
-- of it was on its way until just now
local function isOurs(manager, name)
    local part = (notes()[name] or {}).part
    return manager:told(name).ours or part ~= nil and not isPast(part, LATE, os.time())
end

-- It is not to be uploaded any more
local function settle(manager, name)
    local note = noteOf(name)
    note.waits, note.done = nil, manager:told(name).auto or nil
end

--- Nothing that waits is uploaded any more: uploading was turned off, by hand or by a reset.
function CloudBackup.forgetWaiting()
    if not CloudSync.anyFolder() then return end
    for _name, note in pairs(notes()) do note.waits = nil end
    BookSync.saveDevice()
end

--- Delete one of them there, because the reader wants it.
--- @param done function(whether it is gone)
function CloudBackup.delete(plugin, item, done)
    errand(plugin, _("Deleting…"), function(door)
        if door.delete(item) then return { gone = true } end
        -- (what is not there any more cannot be deleted)
        local list = door.list()
        for _idx, other in ipairs(list or {}) do
            if other.name == item.name then list = nil end
        end
        return { gone = list ~= nil }
    end, function(result)
        local is_gone = result ~= nil and result.gone == true
        if is_gone then
            -- It does not come again: not by itself, nor what of it this device has on its way
            local note = noteOf(item.name)
            if note.waits or note.part then note.part, note.of = os.time(), nil end
            settle(newManager(), item.name)
            BookSync.saveDevice()
        end
        done(is_gone)
    end)
end

-- @param on boolean whether the automatic ones are uploaded
-- @return table the names to upload, the newest first; table the names of what goes there
local function due(manager, on)
    local all, here, names, gone, newest = notes(), {}, {}, {}, nil
    for _idx, backup in ipairs(manager:listBackups()) do
        local name = backup.name
        here[name] = true
        if backup.auto and backup.ours and not newest then
            -- (also one that KOReader was closed over while it was made)
            newest = name
            local note = all[name] or {}
            if on and not (note.waits or note.done) then note.waits, all[name] = 0, note end
        end
        if all[name] and all[name].waits then names[#names + 1] = name end
    end
    for name, note in pairs(all) do
        if not here[name] then note.waits, note.done = nil, nil end
        if note.part and not isOurs(manager, name) then note.part, note.of = nil, nil end
        if note.part and not note.waits then gone[#gone + 1] = name end
        if next(note) == nil then all[name] = nil end
    end
    return names, gone
end

-- What is on its way: written before the first byte, taken away when its end is known. A child
-- process that was stopped has no other way to tell how far it was, nor one that KOReader, or
-- the system, was closed over
local function wayFile(manager) return manager.BACKUP_DIR .. "/.backup_upload" end
local function folderMark() return tostring((CloudSync.anyFolder() or {}).epoch) end
local function noteWay(manager, name, size)
    local f = io.open(wayFile(manager), "w")
    if not f then return end
    f:write(table.concat({ folderMark(), os.time(), size, name }, "\n"))
    f:close()
end
-- @return table|nil where one was on its way to this folder: what `work` says of one that
--   broke off, and since = when it began
local function takeWay(manager)
    local f = io.open(wayFile(manager), "r")
    if not f then return nil end
    local mark, since, size, name = (f:read("*a") or ""):match("^(.-)\n(%d+)\n(%d+)\n(.+)$")
    f:close()
    os.remove(wayFile(manager))
    if mark ~= folderMark() then return nil end
    return { name = name, size = tonumber(size), why = "broke_off", sent = true, since = tonumber(since) }
end

-- What is wrong with one file alone: the next one may go through
local ITS_OWN = { broke_off = true, damaged = true, too_large = true, unreadable_here = true, name_taken = true }
-- What the next try would meet again
local NEVER = { too_large = true, name_taken = true }

-- One after the other. Of the automatic ones that went by themselves only the last stay
-- @return table { seen = { [name] = "whole" | "nothing": what is there now of those that go };
--   ways = { { name, size, why = it was not uploaded, sent = some of it was on its way } };
--   whole = { [name] = size } the automatic ones there; why = nothing could be done }
local function work(door, manager, names, gone, moved)
    local all, out, there = notes(), { seen = {}, ways = {}, whole = {} }, {}
    local list, why = door.list()
    if not list then return { why = why } end
    for _idx, item in ipairs(list) do there[item.name] = item end
    local whole = {}
    for _idx, name in ipairs(gone) do
        local item = there[name]
        local of = item and all[name].of
        -- (its answer was too late, or never came. Without a size nobody can tell: then it goes
        -- only while it is here too)
        if of and (item.size == of or not (item.size or sizeHere(manager, name))) then
            out.seen[name], whole[name] = "whole", item.size
        elseif not item or door.delete(item) then
            out.seen[name], there[name] = "nothing", nil
        end
    end
    for _idx, name in ipairs(names) do
        local size = sizeHere(manager, name)
        local ok, why_not, sent = door.put(manager.BACKUP_DIR .. "/" .. name, there[name], isOurs(manager, name), function(bytes)
            if bytes == 0 then noteWay(manager, name, size) end
            if moved then moved(bytes) end
        end)
        out.ways[#out.ways + 1] = { name = name, size = size, why = not ok and why_not or nil, sent = sent }
        if ok then
            whole[name], there[name] = size, { name = name }
        elseif not (ITS_OWN[why_not] or why_not:find("^answered")) then
            break
        end
    end
    local mine = {}
    for name, item in pairs(there) do
        local note, backup = all[name] or {}, manager:told(name)
        -- (one that is or was here, at that size, is known without a note. A part is never of that size)
        local size = whole[name] or note.size or item.size
            and (item.size == note.was or item.size == sizeHere(manager, name)) and item.size
        if backup.auto and backup.ours and size then
            out.whole[name] = size
            if not byHand()[name] then mine[#mine + 1] = { name = name, size = size, url = item.url, time = item.time } end
        end
    end
    -- (what is still on this device stays: where a clock was wrong, the newest can have the oldest date)
    for _idx, old in ipairs(manager:tooMany(told(manager, mine), {})) do
        if not sizeHere(manager, old.name) and door.delete(old) then out.whole[old.name] = nil end
    end
    return out
end

-- Note what came of it.
-- @param all table the notes it began with: a folder that was chosen meanwhile has its own
-- @param quiet boolean nobody waits for it
-- @return table what went wrong: { { why, given_up } }
local function learn(manager, all, result, gone, quiet)
    local folder, now, wrong = CloudSync.anyFolder(), os.time(), {}
    local pause = result.why ~= nil and result.why ~= "unreached"
    if result.why then wrong[1] = { why = result.why } end
    if not folder or notes() ~= all then return wrong end
    for _idx, name in ipairs(gone) do
        local note, seen = noteOf(name), result.seen and result.seen[name]
        -- (a name the reader gave can be another device's from here on)
        local wait = not seen and FORGET or manager:told(name).ours and LATE or 0
        if note.part and (seen == "whole" or isPast(note.part, wait, now)) then
            note.part, note.of = nil, nil
        end
        pause = pause or (result.seen ~= nil and not seen)
    end
    for _idx, way in ipairs(result.ways or {}) do
        local note = noteOf(way.name)
        if not way.why then
            -- (deleted there by the reader meanwhile: then it goes once more)
            if note.of then note.part, note.of = nil, nil end
            settle(manager, way.name)
        else
            if way.sent then
                if note.of or not note.part then note.of = way.size end
                note.part = way.since or now
            end
            -- (it does not wait where uploading was turned off meanwhile)
            if note.waits then
                note.waits = note.waits + (way.sent and 1 or 0)
                local given_up = note.waits >= TRIES or NEVER[way.why] == true
                if given_up then settle(manager, way.name) end
                wrong[#wrong + 1] = { why = way.why, given_up = given_up }
                pause = pause or way.sent or way.why ~= "unreached"
            end
        end
    end
    if result.whole then
        for name in pairs(result.whole) do noteOf(name).done = true end
        for name, note in pairs(all) do note.size, note.was = result.whole[name], nil end
    end
    folder.failed_at = quiet and pause and now or nil
    BookSync.saveDevice()
    return wrong
end

-- (what goes wrong is said once in a run of the app)
local said = {}
local function sayOnce(why, words)
    if said[why] then return end
    said[why] = true
    uiManager():show(require("ui/widget/infomessage"):new{ text = words })
end

-- What the reader hears of an upload nobody waited for
-- @param wrong table `learn`'s
local function tell(wrong)
    said["given up"] = nil  -- (that is said of each, once for those of one errand)
    for _idx, one in ipairs(wrong) do
        local why = one.why
        logger.dbg("KOAssistant: a backup was not uploaded:", why)
        local words = T(_("A backup could not be uploaded to the cloud folder.\n\n%1"), CloudSync.reason(why))
        if one.given_up then
            sayOnce("given up", words .. "\n\n"
                .. _("It will not be tried again automatically. You can upload it from its window in View Backups."))
        elseif why ~= "unreached" and why ~= "busy" and why ~= "broke_off" then
            -- (where the connection was the reason there is nothing to say: it goes later)
            sayOnce(why, words)
        end
    end
end

-- An upload that KOReader was closed over. Its child process can still be at it: for an hour
-- nothing goes by itself, so that no two write into one file there
local function learnOfLast(manager)
    local way = takeWay(manager)
    if way then tell(learn(manager, notes(), { ways = { way } }, {}, true)) end
end

--- Upload a backup of this device, because the reader wants it now.
--- @param name string its file's
--- @param done function(why|nil, later) why = CloudSync.reason's, "stopped" by the reader or
---   "queued" behind one that is on its way; later = it goes by itself as soon as it can
function CloudBackup.send(plugin, name, done)
    local folder = CloudSync.anyFolder()
    if not folder then return done("no_account") end
    local manager, all = newManager(), notes()
    if at_work == 0 then
        learnOfLast(manager)
        folder.failed_at = nil  -- (what waits need not wait longer than this one)
    end
    local note = noteOf(name)
    note.waits, note.done, note.of = 0, nil, note.part and sizeHere(manager, name)
    byHand()[name] = manager:told(name).auto or nil
    BookSync.saveDevice()
    if at_work > 0 then return done("queued", true) end
    if not CloudSync.isOnline() then return done("unreached", true) end
    errand(plugin, _("Uploading…"), function(door, moved)
        return work(door, manager, { name }, {}, moved)
    end, function(result, how)
        local way = takeWay(manager)
        if result then
            -- (the child process ended without an answer)
            if way and not result.ways then result = { ways = { way } } end
            learn(manager, all, result, {})
            return done((result.ways and result.ways[1] or result).why, note.waits ~= nil)
        end
        if how == "none" then return done("not_started", true) end
        settle(manager, name)
        if way and way.name == name then
            -- What of it arrived goes again. Not at once: what was on its way still arrives.
            -- (Before it began nothing did, and the one that was there is a whole one)
            note.part, note.of, note.size = os.time(), nil, nil
            uiManager():scheduleIn(10, function() CloudBackup.look(plugin) end)
        end
        BookSync.saveDevice()
        done("stopped", false)
    end)
end

-- ── Without being asked ──────────────────────────────────────────────────────

-- A little less than the time between two: who reads at eight one day and at half past
-- seven the next has one of each day
local EVERY = { daily = 20 * 3600, weekly = 6.5 * 86400, monthly = 29.5 * 86400 }

-- When the last one was made in this run of the app
local last

--- Whether an automatic backup is due.
--- @param how string features.auto_backup
--- @param list table BackupManager:listBackups
function CloudBackup.isDue(how, list, now)
    if not EVERY[how] or (last and not isPast(last, EVERY[how], now)) then return false end
    for _idx, backup in ipairs(list) do
        if backup.auto and backup.ours and not isPast(backup.time, EVERY[how], now) then return false end
    end
    return true
end

-- An errand under way, an answer that arrives and a sync have the device to themselves
local function isOccupied() return at_work > 0 or _G.KOAssistantStreaming or CloudSync.isRunning() end
local function lookLater(plugin)
    uiManager():scheduleIn(60, function() CloudBackup.look(plugin) end)
end

-- What there is to do in the cloud folder, with nothing on the screen
local function catchUp(plugin, manager, on)
    local folder, all = CloudSync.anyFolder(), notes()
    if not folder then return end
    local names, gone = due(manager, on)
    if #names + #gone == 0 or (folder.failed_at and not isPast(folder.failed_at, PAUSE, os.time()))
            or not CloudSync.isOnline() then
        return
    end
    if isOccupied() then return lookLater(plugin) end
    errand(plugin, nil, function(door, moved)
        return work(door, manager, names, gone, moved)
    end, function(result)
        if not result then return end
        local way = takeWay(manager)
        if way and not result.ways then result = { ways = { way } } end
        local wrong = learn(manager, all, result, gone, true)
        if #names > 0 then tell(wrong) end
        -- What the reader wanted uploaded meanwhile
        if #wrong == 0 and #(due(manager, on)) > 0 then CloudBackup.look(plugin) end
    end)
end

-- An automatic backup without everything: said when it is not the same that was missing last time
local function tellLeftOut(names)
    local device = BookSync.device()
    local mark = #names > 0 and SyncJoin.fingerprint(names) or nil
    if mark == device.left_out then return end
    device.left_out = mark
    BookSync.saveDevice()
    if mark then require("koassistant.ui.backup_windows").incomplete(names) end
end

--- Some time after a start or a wake-up, and once there is a connection: make the automatic
--- backup when it is due, and do what there is to do in the cloud folder. Everything goes
--- into that backup but the API keys. It is made in a child process or not at all, so that
--- nobody has to wait for it.
--- @param plugin table the plugin's instance
function CloudBackup.look(plugin)
    plugin = require("koassistant.ui.background_tasks").pluginInstance() or plugin
    local features = plugin.settings:readSetting("features") or {}
    if not (EVERY[features.auto_backup] or next(notes())) then return end
    if isOccupied() then return lookLater(plugin) end
    local manager, on = newManager(), features.backup_to_cloud == true
    learnOfLast(manager)
    if not CloudBackup.isDue(features.auto_backup, manager:listBackups(), os.time()) then
        return catchUp(plugin, manager, on)
    end
    at_work = at_work + 1
    local kinds = {}
    for _idx, kind in ipairs(Registry.KINDS) do kinds[kind] = kind ~= "api_keys" or nil end
    waits().run(function()
        local result = manager:createBackup({ kinds = kinds, auto = true, wait = function(task)
            local ran, made = waits().beside("", task)
            return ran and (made or { success = false, error = CloudSync.reason("failed") }) or nil
        end })
        at_work = at_work - 1
        if result.success then
            last = os.time()
            local made = { [result.backup_name] = true }
            for _idx, old in ipairs(manager:tooMany(manager:listBackups(), made)) do
                local note = notes()[old.name] or {}
                -- (one the reader wants uploaded is here until it is)
                if not (note.waits and byHand()[old.name]) and manager:deleteBackup(old.path) and on then
                    noteOf(old.name).was = old.size
                end
            end
            if on then
                noteOf(result.backup_name).waits = 0
                BookSync.saveDevice()  -- (it can take days until there is a connection)
            end
            tellLeftOut(result.left_out)
        elseif result.error and not result.busy then
            sayOnce("not made", T(_("The automatic backup could not be created.\n\n%1"), result.error))
        end
        catchUp(plugin, manager, on)
    end, { quiet = function() end })
end

return CloudBackup
