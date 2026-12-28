--[[--
The sync between devices through a cloud folder (B506): the folder a reader picked
in KOReader's Cloud storage (WebDAV, Dropbox, FTP), the way to it, one sync over
this device's books, and what the reader is told. The backups use the same folder
(cloud_backup.lua); a device can have it for them alone (`backups_only`).

How what two devices have becomes one is sync_join.lua's; what a book's data is and
how it is read and written is book_sync.lua's. Here:

  * The folder is this device's own choice: never in a backup, and without its
    password, which stays in KOReader's list of servers.
  * In it lies one file for each part of a book, and a list of the books with the
    mark of each file, so that a sync asks only for what changed. The list is a
    hint: a device that finds it wrong puts it right.
  * A sync goes book by book. KOReader stands still while a file is on its way (its
    Cloud storage works like that), gets a turn between two files, and a tap stops
    the sync there. What is done by then stays done.

@module koassistant.storage.cloud_sync
]]

local BookSync = require("koassistant.storage.book_sync")
local SyncJoin = require("koassistant.storage.sync_join")
local logger = require("koassistant.core.logger")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local CloudSync = {}

local LIST = "koassistant_books.lua"
local function fileOf(code, part) return "koassistant_" .. code .. "_" .. part .. ".lua" end
-- (what lies there and is no book's)
local STORES = { general = true, library = true }

local function show(widget) require("ui/uimanager"):show(widget) end
local function say(text) show(require("ui/widget/infomessage"):new{ text = text }) end
local function notice(text) show(require("ui/widget/notification"):new{ text = text, timeout = 4 }) end

-- ── The folder ───────────────────────────────────────────────────────────────

--- The cloud folder of this device, for the sync or for the backups alone.
--- @return table|nil { name, type, account, url = as KOReader's Cloud storage has them,
---   backups_only, epoch, last = { time, books, here }, whole = every book was looked at once,
---   trouble = why the last sync could not run; backups, failed_at = cloud_backup.lua's }
function CloudSync.anyFolder()
    return BookSync.device().folder
end

--- The cloud folder this device syncs with.
function CloudSync.folder()
    local folder = CloudSync.anyFolder()
    return folder and not folder.backups_only and folder or nil
end

--- No sync on this device from here on. Nothing is deleted, here or in the cloud, and
--- the folder is still there for the backups.
function CloudSync.turnOff()
    if not CloudSync.folder() then return false end
    CloudSync.folder().backups_only = true
    BookSync.saveDevice()
    logger.info("KOAssistant sync: turned off on this device")
    return true
end

--- No cloud folder on this device any more, and no backup that waits to be uploaded there.
--- @return boolean whether this device synced through it
function CloudSync.removeFolder()
    local synced, device = CloudSync.folder() ~= nil, BookSync.device()
    if device.folder then
        device.folder = nil
        BookSync.saveDevice()
    end
    return synced
end

--- What this device remembers of its syncs counts for nothing any more: the next
--- one takes both sides together and deletes nothing. After a backup was restored,
--- when what the backup did not have would look deleted.
function CloudSync.startOver()
    local folder = CloudSync.folder()
    if not folder then return false end
    folder.epoch, folder.whole = SyncJoin.newMark(), nil
    BookSync.saveDevice()
    return true
end

-- KOReader knows no id of an account: it is found again by what signs it in
local function accountOf(server)
    return SyncJoin.fingerprint({ server.type or "", server.address or "",
        type(server.username) == "string" and server.username or "" })
end

--- A folder picked in KOReader's list becomes this device's.
--- @param server table as KOReader's Cloud storage hands a picked folder over
--- @param backups_only boolean|nil true = nothing is synced through it
function CloudSync.setFolder(server, backups_only)
    local was = CloudSync.anyFolder()
    local folder = {
        name = server.name, type = server.type, account = accountOf(server),
        url = (server.url or ""):gsub("/+$", ""), epoch = SyncJoin.newMark(), backups_only = backups_only,
    }
    -- (what waits to be uploaded was meant for one folder, and may hold API keys)
    if was and was.account == folder.account and was.url == folder.url then folder.backups = was.backups end
    BookSync.device().folder = folder
    BookSync.saveDevice()
end

-- "My Cloud /KOAssistant"
local function nameOf(folder)
    local path = require("util").urlDecode(folder.url) or folder.url
    return (folder.name or "?") .. " " .. (path:sub(1, 1) == "/" and path or "/" .. path)
end

--- The row in the settings.
function CloudSync.label()
    local folder = CloudSync.anyFolder()
    if folder and folder.backups_only then return T(_("Cloud Folder: %1 (backups only)"), nameOf(folder)) end
    return T(_("Cloud Folder: %1"), folder and nameOf(folder) or _("None"))
end

--- The cloud folder in words, nil without one.
function CloudSync.folderName()
    return CloudSync.anyFolder() and nameOf(CloudSync.anyFolder())
end

-- KOReader's plugin; its account of the folder and its functions for that cloud
local function serverOf(ui, folder)
    local cloud = ui and ui.cloudstorage
    if type(cloud) ~= "table" or type(cloud.providers) ~= "table" then return nil, "no_plugin" end
    cloud:loadSettings()
    local found
    for _idx, server in ipairs(cloud.servers or {}) do
        if accountOf(server) == folder.account and (not found or server.name == folder.name) then found = server end
    end
    if not (found and cloud.providers[found.type]) then return nil, "no_account" end
    return found, cloud.providers[found.type]
end

-- ── The way to it ────────────────────────────────────────────────────────────

-- What went wrong, by what the cloud answered: HTTP's numbers, or an FTP server's
-- own (530 = the sign-in, 550 and 553 = the folder, 452 and 552 = no room, 421 = too
-- many at once; tried with Apache, SabreDAV, vsftpd and ProFTPD). Dropbox makes a folder
-- that is not there, and has one number for all it does not take
-- @param kind string|nil the kind of cloud, as KOReader calls it
local function reasonOf(code, sending, kind)
    if type(code) ~= "number" then return "unreached" end
    if sending and code == 409 and kind == "dropbox" then return "not_taken" end
    if sending and (code == 403 or code == 404 or code == 409 or code == 550 or code == 553) then return "no_folder" end
    if code == 401 or code == 403 or code == 530 then return "refused" end
    if code == 413 then return "too_large" end
    if code == 507 or code == 452 or code == 552 then return "full" end
    if code == 429 then return "pause" end
    if code == 423 or code == 421 then return "busy" end
    return "answered " .. code
end
CloudSync._reasonOf = reasonOf  -- (the tests)

-- A reason that ends the whole sync: the next book would meet it too
local ENDS = { no_plugin = true, no_account = true, unreached = true, refused = true, no_folder = true, full = true,
    not_taken = true, pause = true }

--- What the reader is told about a reason.
function CloudSync.reason(why)
    local words = {
        no_plugin = _("This requires KOReader's Cloud storage plugin, included in KOReader 2026.07 and newer. If you have that version, enable the plugin in KOReader's Plugin management."),
        no_account = _("The server of the cloud folder is no longer in KOReader's Cloud storage. Choose the folder again."),
        unreached = _("The cloud folder could not be reached. Please check your network connection and try again."),
        refused = _("Login to the cloud server failed. Check the server settings in KOReader's Cloud storage."),
        no_folder = _("The cloud folder cannot be written to: it was deleted, or it is read-only. Choose another folder."),
        full = _("There is no free space left in the cloud."),
        not_taken = _("The cloud server does not accept the file. There may be no free space left, or the folder is read-only."),
        busy = _("The cloud server is busy, or another device is syncing. Please try again later."),
        pause = _("The cloud server refuses further requests for now. Several logins with a wrong password can be the reason: check the server settings in KOReader's Cloud storage, and try again later."),
        too_large = _("The cloud server does not accept a file of this size."),
        broke_off = _("The connection was interrupted. Please try again."),
        damaged = _("The file was damaged on the way to the cloud server, so it was deleted there."),
        name_taken = _("Another backup with this name is already in the cloud folder."),
        not_started = _("It could not be started just now."),
        newer = _("Another device uses a newer version of KOAssistant. Update KOAssistant on this device first."),
        unreadable_here = _("A file on this device cannot be read. Nothing was uploaded or changed."),
        not_saved = _("The downloaded data could not be saved. The storage may be full."),
        gone = _("This file is no longer in the cloud folder."),
    }
    local code = why:match("^answered (%d+)$")
    if code then return T(_("The cloud server returned error %1."), code) end
    return words[why] or _("An unexpected error occurred. See KOReader's crash.log for details.")
end

-- What KOReader's FTP functions leave out, for one call of them. They do not tell the server
-- that a file is no text when they send it or ask for its size. One that takes everything for
-- text until it is told (ProFTPD, so many a NAS) then changes some bytes, and says no size or
-- one that is too large. And why a list failed is lost on the way.
-- @return as pcall; after nil the server's number, where it said one
local function overFtp(run, ...)
    local ftp = require("socket.ftp")
    local put, command, get = ftp.put, ftp.command, ftp.get
    local said
    ftp.put = function(to, ...)
        if type(to) == "table" then to.type = "i" end
        return put(to, ...)
    end
    ftp.command = function(to, ...)
        if type(to) == "table" and to.command == "size" then
            to.command, to.argument, to.check = { "type", "size" }, { "i", to.argument }, { 200, to.check }
        end
        return command(to, ...)
    end
    ftp.get = function(...)
        local ok, why = get(...)
        said = not ok and tonumber(tostring(why):match("^%d%d%d")) or nil
        return ok, why
    end
    local ok, answer, more = pcall(run, ...)
    ftp.put, ftp.command, ftp.get = put, command, get
    if ok and answer == nil then more = said end
    return ok, answer, more
end

-- KOReader's own functions for this kind of cloud. What one of them raises is no answer
local function callerOf(provider, account)
    return function(way, ...)
        provider.base = account
        local ok, code, more = (provider.type == "ftp" and overFtp or pcall)(provider[way], ...)
        if ok then return code, more end
        logger.warn("KOAssistant sync: KOReader's Cloud storage failed in", way,
            (tostring(code):gsub("%w+://%S+", "<address>")))
        return nil
    end
end

local function isDone(code) return type(code) == "number" and code >= 200 and code < 300 end

-- Whether a download's answer says that there is no such file
local function isAbsent(code, provider)
    return code == 404 or (provider.type == "dropbox" and code == 409) or (provider.type == "ftp" and code == 550)
end

-- sync_join's door. The file's name in the cloud is its name here, so each lies in a
-- folder of ours for the moment of its transfer
-- @param place string|nil another folder for that: a backup's errand can run beside a sync
local function newDoor(provider, account, url, place)
    local dir = require("datastorage"):getDataDir() .. "/" .. (place or "koassistant_sync")
    require("util").makePath(dir)
    local call = callerOf(provider, account)
    local door = {}
    function door.get(name)
        local file = dir .. "/" .. name
        os.remove(file)
        local code, etag = call("downloadFile", url .. "/" .. name, file)
        local text
        local f = code == 200 and io.open(file, "rb")
        if f then
            text = f:read("*a")
            f:close()
        end
        os.remove(file)
        if text then return "there", text, etag end
        if isAbsent(code, provider) then return "absent" end
        return nil, reasonOf(code)
    end
    function door.put(name, text, etag)
        local file = dir .. "/" .. name
        local f = io.open(file, "wb")
        local whole = f ~= nil and f:write(text) ~= nil
        if f then whole = f:close() and whole end
        if not whole then
            os.remove(file)
            return nil, "not_saved"
        end
        local code = call("uploadFile", url, file, etag, true)
        os.remove(file)
        if isDone(code) then return "done" end
        if code == 412 then return "changed" end
        return nil, reasonOf(code, true, provider.type)
    end
    function door.close() require("libs/libkoreader-lfs").rmdir(dir) end
    return door
end

local BACKUPS = "koassistant_backups"

-- Whether there is no room on this device for what was to be written into a file: some of
-- KOReader's functions lose that reason
local function isFull(file)
    local f = io.open(file, "ab")
    local ok = f ~= nil and f:write((" "):rep(65536)) ~= nil
    if f then ok = f:close() and ok end
    return not ok
end

-- The way to the backups: they lie in a folder of their own in the cloud folder.
-- `moved(bytes)` is called as a file goes on its way; before an upload with 0, for from then
-- on what is there under its name is no longer what was there
local function backupDoor(provider, account, url)
    local call, dir = callerOf(provider, account), url .. "/" .. BACKUPS
    local function sizeOf(file) return require("libs/libkoreader-lfs").attributes(file, "size") end
    local door, is_missing = {}, false
    -- What KOReader's list of that folder says; where there is none nil, and an FTP server's
    -- number. (It leaves out what KOReader cannot open, and it cannot open a backup)
    local function listed()
        local shown = G_reader_settings:readSetting("show_unsupported")
        G_reader_settings:saveSetting("show_unsupported", true)
        local items, said = call("listFolder", dir, true)
        G_reader_settings:saveSetting("show_unsupported", shown)
        if not items then return nil, said end
        local out = {}
        for _idx, item in ipairs(items) do
            -- (a file whose size an FTP server does not say is a folder to KOReader)
            local name = item.is_file and item.text or provider.type == "ftp" and (item.text:gsub("/$", "")) or ""
            if name:match("^[^.].*%.koa$") then
                out[#out + 1] = { name = name, size = item.filesize, time = item.modification, url = item.url }
            end
        end
        return out
    end
    -- (an FTP server can have an error for a folder without files, as for one that is not there)
    local function hasNone(said) return said == 450 or said == 550 end
    --- @return table|nil { { name, size, time, url } }; string|nil why there is none
    function door.list()
        is_missing = false
        local list, said = listed()
        if list then return list end
        -- (KOReader tells no reason: the folder is not there yet, or the cloud is not)
        local around, said_there = call("listFolder", url, true)
        if not (around or hasNone(said_there)) then
            local files = newDoor(provider, account, url, BACKUPS .. "/.temp_look.read")
            local answered, why = files.get(LIST)
            files.close()
            return nil, answered == "there" and "broke_off" or answered and "no_folder" or why
        end
        for _idx, item in ipairs(around or {}) do
            if item.is_folder and item.text:gsub("/$", "") == BACKUPS then
                if hasNone(said) then return {} end
                return nil, "broke_off"
            end
        end
        is_missing = true
        return {}
    end
    --- @param file string where it goes on this device
    --- @return boolean|nil, string|nil why not
    function door.get(item, file, moved)
        local code = call("downloadFile", item.url, file, moved)
        local size = sizeOf(file)
        if isDone(code) and size and (not item.size or size == item.size) then return true end
        local why = isAbsent(code, provider) and "gone" or isFull(file) and "not_saved"
            or isDone(code) and "broke_off" or reasonOf(code)
        os.remove(file)
        return nil, why
    end
    -- The one of that name
    local function find(list, name)
        for _idx, item in ipairs(list) do
            if item.name == name then return item end
        end
    end
    --- After door.list(), which says what lies there: a large file is not sent for nothing.
    --- @param file string on this device; its name is its name in the cloud
    --- @param there table|nil what has this name there now
    --- @param is_ours boolean whether that is this device's to write over
    --- @return boolean|nil, string|nil why not, boolean|nil whether some of it was on its way
    function door.put(file, there, is_ours, moved)
        local name, size = file:match("[^/]+$"), sizeOf(file)
        if not size then return nil, "unreadable_here" end
        if there and there.size == size then return true end
        if there and not is_ours then return nil, "name_taken" end
        if is_missing and not call("createFolder", url, BACKUPS) then return nil, "no_folder" end
        is_missing = false
        local sent = false
        local function send()
            if moved then moved(0) end
            return call("uploadFile", dir, file, nil, true, function(bytes)
                sent = true
                if moved then moved(bytes) end
            end)
        end
        local code = send()
        local why = not isDone(code) and reasonOf(code, true, provider.type) or nil
        -- (an FTP server can list a folder that is not there as an empty one, and says so only
        -- now, before it takes anything)
        if why == "no_folder" and not sent and call("createFolder", url, BACKUPS) then
            code = send()
            why = not isDone(code) and reasonOf(code, true, provider.type) or nil
        end
        if why and not sent then return nil, why end
        -- (these were told the length, and call done what has all of it)
        if not why and provider.type ~= "ftp" then return true end
        -- What is there now: an answer can come too late, a part stays where it broke off, and
        -- an FTP server knows no length. (Nor does every one of them say the size)
        local list = listed()
        there = list and find(list, name)
        if there and (there.size == size or not (why or there.size)) then return true end
        if there then
            door.delete(there)
            why = why or "damaged"
        end
        if not why then return true end
        return nil, why == "unreached" and list and "broke_off" or why, true
    end
    function door.delete(item) return call("deleteFile", item.url) == true end
    return door
end

-- ── One sync ─────────────────────────────────────────────────────────────────

-- What a sync did, counted by what a reader calls the things
local function newReport()
    return { came = {}, went = {}, gone = {}, removed = {}, failed = {}, changed = {} }
end

local function count(report, part, joined)
    for _idx, what in ipairs({ "came", "went", "gone", "removed" }) do
        for _jdx, id in ipairs(joined[what]) do
            local thing = BookSync.thing(part, id)
            if thing then report[what][thing] = (report[what][thing] or 0) + 1 end
        end
    end
end

-- One file of one place, whatever happens in it
local function bringTogether(job, place, part)
    local store = BookSync.store(place.path, part, place.memory, { ui = job.ui, features = job.features })
    local ok, joined, why = pcall(SyncJoin.exchange, job.door, fileOf(place.code, part), store)
    if not ok then
        logger.warn("KOAssistant sync: a file could not be brought together:", joined)
        return nil, "failed"
    end
    -- The connection may be fine again, or this one file too much for it: a small
    -- answer tells, and the books after this one are not held up by it
    if why == "unreached" and job.door.get(LIST) then why = "broke_off" end
    return joined, why
end

--- One sync over some places.
--- @param job table { door, paths, ui, features, epoch,
---   pause(line, now) = KOReader's turn: `line` says how far it is, `now` gives the
---     turn in any case (else only after some time); false = the reader stopped it }
--- @return table report: came, went, gone, removed = { chat = n, result = n };
---   failed = { { path, why } }; why = what ended it; stopped; books, here = how many
---   books the folder has and how many of them this device; seen, changed =
---   { [path] = true }: looked at, and where something came or went on this device;
---   waits = { [path] = whether something of it is still to be synced }; looked = that is
---   known of every path
function CloudSync.run(job)
    local report = newReport()
    local list
    local ok, why = SyncJoin.write(job.door, LIST, function(file)
        list = type(file.books) == "table" and file.books or {}
    end)
    if not ok then
        report.why = why
        return report
    end
    -- What has something to do: changed here, or by the list in the cloud
    local places = {}
    report.seen, report.waits = {}, {}
    for _idx, path in ipairs(job.paths) do
        if not job.pause() then
            report.stopped = true
            return report
        end
        local looked, err = pcall(function()
            local code = BookSync.codeOf(path, job.ui)
            if not code then return end
            local line = type(list[code]) == "table" and type(list[code].parts) == "table" and list[code] or nil
            report.seen[path] = true
            local memory = BookSync.memoryOf(path, job.epoch)
            local parts = BookSync.pending(path, memory, line and line.parts)
            if #parts > 0 then
                places[#places + 1] = { path = path, code = code, memory = memory, parts = parts, line = line }
            end
            report.waits[path] = #parts > 0
        end)
        if not looked then logger.warn("KOAssistant sync: a book could not be looked at:", err) end
    end
    report.looked = true
    -- One after the other. The list is told what each file is now
    local lines = {}
    for i, place in ipairs(places) do
        local done = 0
        for _jdx, part in ipairs(place.parts) do
            if report.why or report.stopped then break end
            if not job.pause(T(_("%1 of %2"), i, #places), true) then
                report.stopped = true
                break
            end
            local joined, reason = bringTogether(job, place, part)
            if joined then
                done = done + 1
                count(report, part, joined)
                if next(joined.apply) ~= nil then report.changed[place.path] = true end
                if joined.mark ~= (place.line and place.line.parts[part]) then
                    local line = lines[place.code] or { path = place.path, parts = {} }
                    line.parts[part] = joined.mark or false
                    lines[place.code] = line
                end
            elseif ENDS[reason] then
                report.why = reason
            else
                report.failed[#report.failed + 1] = { path = place.path, why = reason }
            end
        end
        BookSync.saveMemory(place.path, place.memory)
        report.waits[place.path] = done < #place.parts or BookSync.isBehind(place.path, place.memory)
        if report.why or report.stopped then break end
    end
    if next(lines) ~= nil and report.why ~= "unreached" then
        ok, why = SyncJoin.write(job.door, LIST, function(file)
            list = type(file.books) == "table" and file.books or {}
            for code, line in pairs(lines) do
                local entry = type(list[code]) == "table" and list[code] or {}
                entry.parts = type(entry.parts) == "table" and entry.parts or {}
                entry.title, entry.author = BookSync.nameOf(line.path, job.ui)
                for part, mark in pairs(line.parts) do entry.parts[part] = mark or nil end
                list[code] = entry
            end
            return { books = list }
        end)
        -- (a list that is behind costs the others a look, nothing else)
        if not ok then report.why = report.why or why end
    end
    local known = {}
    for _path, code in pairs(BookSync.device().codes) do known[code[1]] = true end
    report.books, report.here = 0, 0
    for code in pairs(list) do
        if not STORES[code] then
            report.books = report.books + 1
            if known[code] then report.here = report.here + 1 end
        end
    end
    return report
end

-- ── What the reader is told ──────────────────────────────────────────────────

-- A place's name for the reader
local function placeName(path)
    return path == BookSync.GENERAL and _("General chats")
        or path == BookSync.LIBRARY and _("Library chats")
        or BookSync.nameOf(path) or path:match("[^/]+$")
end

local function counted(things)
    local out = {}
    if things.chat then out[#out + 1] = T(_("• Chats: %1"), things.chat) end
    if things.result then out[#out + 1] = T(_("• Saved results: %1"), things.result) end
    return #out > 0 and table.concat(out, "\n") or nil
end

--- What came, in one line that goes by itself: nobody waited for it.
--- @param came table { chat = n, result = n }
function CloudSync.noticeOf(came)
    local text = counted(came)
    if text then notice(_("Received from your other devices:") .. " " .. text:gsub("• ", ""):gsub("\n", ", ")) end
end

--- A sync's end in words.
--- @param report table CloudSync.run's
--- @return string
function CloudSync.words(report)
    local parts = {}
    if report.why then parts[1] = CloudSync.reason(report.why) end
    if report.stopped then
        parts[#parts + 1] = _("Sync cancelled. The remaining items will be synced next time.")
    end
    for _idx, line in ipairs({
        { report.came, _("Received from your other devices:") },
        { report.went, _("Uploaded to the cloud folder:") },
        { report.gone, _("Deleted on this device (deleted on another one before):") },
        { report.removed, _("Deleted in the cloud folder:") },
    }) do
        local numbers = counted(line[1])
        if numbers then parts[#parts + 1] = line[2] .. "\n" .. numbers end
    end
    if #report.failed > 0 then
        local lines = { _("Not synced:") }
        for i, failed in ipairs(report.failed) do
            if i > 5 then
                lines[#lines + 1] = T(_("• %1 more"), #report.failed - 5)
                break
            end
            lines[#lines + 1] = "• " .. placeName(failed.path) .. ": " .. CloudSync.reason(failed.why)
        end
        parts[#parts + 1] = table.concat(lines, "\n")
    end
    if #parts == 0 then return _("Nothing to sync: there are no changes on this device or in the cloud folder.") end
    return table.concat(parts, "\n\n")
end

--- What a question before many deletions adds: they are deletions everywhere.
function CloudSync.deleteNote()
    if not CloudSync.folder() then return "" end
    return "\n\n" .. _("Sync between devices is on: they are also deleted on your other devices, at the next sync.")
end

--- And the one before this device's chats are all cleared, a reset of this device alone.
function CloudSync.clearNote()
    if not CloudSync.folder() then return "" end
    return "\n\n" .. _("Sync between devices is turned off on this device first. Your other devices keep their chats.")
end

-- ── Running it ───────────────────────────────────────────────────────────────

-- One at a time. `after`: the sync by itself that came while one ran (a book
-- closed for another one), done when that one ends
local running, after = false, nil
-- (a reason is told once in a session where nobody asked for the sync)
local told = {}

function CloudSync.isRunning() return running end

-- What passes by itself: the next sync does it, and nothing is wrong with the folder
local PASSES = { unreached = true, busy = true, pause = true, broke_off = true }

-- How a sync ended for the folder: a reason that needs the reader, or nil
local function noteTrouble(folder, why)
    if PASSES[why or ""] or folder.trouble == why then return end
    folder.trouble = why
    BookSync.saveDevice()
end

--- How things stand between this device and the cloud folder, by what this device knows
--- (what another one uploaded since the last sync it does not).
--- @return string|nil nil = no sync here, or none has looked at every book yet | "running"
---   | "trouble", why | "waits", the places not synced yet (BookSync.waiting) | "done"
function CloudSync.state()
    local folder = CloudSync.folder()
    if running then return "running" end
    if not folder then return nil end
    if folder.trouble then return "trouble", folder.trouble end
    if not folder.whole then return nil end
    local waiting = BookSync.waiting(folder.epoch)
    if #waiting > 0 then return "waits", waiting end
    return "done"
end

--- "Sync Now", with a sign for how things stand: the panels' tile, the row in the settings.
function CloudSync.syncLabel()
    local state, more = CloudSync.state()
    if state == "running" then return _("Syncing…") end
    if state == "waits" then return T(_("Sync Now (%1)"), #more) end
    return _("Sync Now") .. (state == "done" and " ✓" or state == "trouble" and " ⚠" or "")
end

--- The same in words, for a window.
function CloudSync.stateWords()
    local folder = CloudSync.folder()
    if not folder then
        return CloudSync.anyFolder() and _("Used for backups only. This device does not sync.")
            or _("No cloud folder has been chosen yet.")
    end
    local state, more = CloudSync.state()
    local lines = {}
    if state == "running" then
        lines[1] = _("A sync is in progress.")
    elseif folder.last then
        lines[1] = T(_("Last sync: %1"), require("datetime").secondsToDateTime(folder.last.time))
    elseif state ~= "trouble" then
        lines[1] = _("This device has not been synced yet.")
    end
    if state == "trouble" then
        lines[#lines + 1] = T(_("The last attempt failed: %1"), CloudSync.reason(more))
    elseif state == "done" then
        lines[#lines + 1] = _("Everything on this device is synced.")
    elseif state == "waits" then
        local names = {}
        for i = 1, math.min(#more, 2) do names[i] = placeName(more[i]) end
        if #more > 2 then names[3] = T(_("%1 more"), #more - 2) end
        lines[#lines + 1] = T(_("Not synced yet: %1"), table.concat(names, ", "))
    end
    return table.concat(lines, "\n")
end

local function pathsFor(ui, only)
    if only then return { only, BookSync.GENERAL, BookSync.LIBRARY } end
    local open_file = ui and ui.document and ui.document.file
    local paths, had = {}, {}
    local function add(path)
        if path and not had[path] then
            had[path] = true
            paths[#paths + 1] = path
        end
    end
    add(open_file)
    add(BookSync.GENERAL)
    add(BookSync.LIBRARY)
    for _idx, path in ipairs(BookSync.books()) do add(path) end
    return paths
end

-- The coroutine of a sync, a step at each turn of KOReader's loop
local function start(plugin, folder, provider, account, opts)
    local UIManager = require("ui/uimanager")
    local time = require("ui/time")
    local ui = plugin.ui
    local quiet = opts.quiet == true
    local line, stopped, message = _("Checking your books…"), false, nil
    local since = time.now()
    local door = newDoor(provider, account, folder.url)
    local job = {
        door = door, ui = ui, epoch = folder.epoch, paths = pathsFor(ui, opts.path),
        features = plugin.settings:readSetting("features") or {},
        pause = function(now_at, now)
            line = now_at or line
            if now or time.to_ms(time.now() - since) > 200 then
                coroutine.yield()
                since = time.now()
            end
            return not stopped
        end,
    }
    -- The other volumes' codes: an X-Ray of a series names their books
    if opts.path then
        for _idx, group in ipairs(require("koassistant.books.book_groups").groupsFor(opts.path)) do
            for _jdx, path in ipairs(group.books or {}) do pcall(BookSync.codeOf, path, ui) end
        end
    end
    running = true
    if not quiet then
        message = require("koassistant.ui.waiting").message{
            text = _("Syncing with your other devices… (tap to cancel)"),
            line = function() return line end,
            dismiss_callback = function() stopped = true end,
        }
        show(message)
        UIManager:forceRePaint()
    end
    local co = coroutine.create(CloudSync.run)
    local step
    step = function()
        local ok, report = coroutine.resume(co, job)
        if ok and coroutine.status(co) ~= "dead" then return UIManager:scheduleIn(0.05, step) end
        running = false
        door.close()
        if message then
            message.dismiss_callback = nil
            UIManager:close(message)
        end
        if not ok then
            logger.warn("KOAssistant sync: ended by an error:", report)
            report = newReport()
            report.why = "failed"
        end
        if report.books then
            folder.last = { time = os.time(), books = report.books, here = report.here }
        end
        if not opts.path and report.looked then folder.whole = true end
        noteTrouble(folder, report.why)
        local seen = not opts.path and not report.stopped and report.seen or nil
        BookSync.saveWaiting(report.waits or {}, seen)
        BookSync.saveDevice(seen)
        -- (the plugin's instance by now: a book may have been opened or closed)
        local live = require("koassistant.ui.background_tasks").pluginInstance() or plugin
        live:afterSync(report.changed)
        if opts.done then opts.done() end
        if not quiet then
            say(CloudSync.words(report))
        elseif report.why then
            logger.dbg("KOAssistant sync: not synced:", report.why)
            -- (without a connection there is nothing to tell: the next one does it)
            if report.why ~= "unreached" and report.why ~= "busy" and not told[report.why] then
                told[report.why] = true
                say(T(_("Sync between devices\n\n%1"), CloudSync.reason(report.why)))
            end
        else
            CloudSync.noticeOf(report.came)
        end
        local next_one = after
        after = nil
        if next_one then next_one() end
    end
    UIManager:scheduleIn(0.05, step)
end

-- Whether the cloud of a folder can be reached (Dropbox asks for more than a connection)
local function isOnline(folder)
    local NetworkMgr = require("ui/network/manager")
    return NetworkMgr:isConnected() and (folder.type ~= "dropbox" or NetworkMgr:isOnline())
end

-- KOReader's own way in. For most clouds it looks at the connection and no more; Dropbox gives
-- out a key for some hours, and where it does not, KOReader says nothing.
-- @return string|nil why it cannot be asked
local function signIn(folder, provider, account)
    -- The connection was looked at (`through`): from in here, which can be a child process,
    -- KOReader opens no window about it
    local NetworkMgr = require("ui/network/manager")
    local connected, online = NetworkMgr.willRerunWhenConnected, NetworkMgr.willRerunWhenOnline
    local function goOn() return false end
    NetworkMgr.willRerunWhenConnected, NetworkMgr.willRerunWhenOnline = goOn, goOn
    local is_in = false
    callerOf(provider, account)("run", function() is_in = true end)
    NetworkMgr.willRerunWhenConnected, NetworkMgr.willRerunWhenOnline = connected, online
    if is_in then return nil end
    return isOnline(folder) and "refused" or "unreached"
end

-- KOReader's functions for the cloud of a folder, once there is a connection.
-- @param quiet boolean nobody asked for it: only with a connection that is there (never a
--   question about Wi-Fi) and not beside an answer that arrives
-- @param go function(provider, account, open) open() comes before anything else: it signs in,
--   which can take a while, and says why where it could not
-- @param fail function(why) where it cannot be asked. (Neither comes where a reader is
--   asked about Wi-Fi and says no)
local function through(plugin, folder, quiet, go, fail)
    if quiet and not isOnline(folder) then return fail("unreached") end
    if quiet and _G.KOAssistantStreaming then return fail("busy") end
    local server, provider = serverOf(plugin.ui, folder)
    if not server then return fail(provider) end
    -- Without a connection KOReader asks about Wi-Fi, and this comes again by itself
    if not quiet then
        local NetworkMgr = require("ui/network/manager")
        local ask = folder.type == "dropbox" and NetworkMgr.willRerunWhenOnline or NetworkMgr.willRerunWhenConnected
        if ask(NetworkMgr, function() through(plugin, folder, quiet, go, fail) end) then return end
    end
    -- A copy of ours, one for the whole errand: KOReader's Dropbox part signs in with
    -- the stored key and writes what it got into it
    local account = require("util").tableDeepCopy(server)
    go(provider, account, function() return signIn(folder, provider, account) end)
end

--- Whether there is a cloud folder and a connection.
function CloudSync.isOnline() return CloudSync.anyFolder() ~= nil and isOnline(CloudSync.anyFolder()) end

--- The way to the backups in the cloud folder (cloud_backup.lua alone asks for it).
--- @param quiet boolean nobody asked for it: only with a connection that is there
--- @param go function(door) see backupDoor; door.open() first, as for `through`
--- @param fail function(why) as for `through`
function CloudSync.forBackups(plugin, quiet, go, fail)
    local folder = CloudSync.anyFolder()
    if not folder then return fail("no_account") end
    through(plugin, folder, quiet, function(provider, account, open)
        local door = backupDoor(provider, account, folder.url)
        door.open = open
        go(door)
    end, fail)
end

local askToSync

--- Sync Now, or a sync nobody has to wait for.
--- @param plugin table the plugin's instance
--- @param opts table|nil { path = this book (and the chats that are no book's),
---   quiet = true: only with a connection that is there, and no word but what came,
---   done = function() at its end: what shows how things stand is drawn again }
function CloudSync.sync(plugin, opts)
    opts = opts or {}
    local folder = CloudSync.folder()
    if not folder then
        if opts.quiet then return end
        if CloudSync.anyFolder() then return askToSync(plugin, nil, opts.done) end
        return CloudSync.pick(plugin, opts.done)
    end
    if running then
        if opts.quiet then
            after = function() CloudSync.sync(plugin, opts) end
        else
            notice(_("A sync is already in progress."))
        end
        return
    end
    local function fail(why)
        noteTrouble(folder, why)
        if not opts.quiet then say(CloudSync.reason(why)) end
    end
    through(plugin, folder, opts.quiet, function(provider, account, open)
        if running then return end
        local why = open()
        if why then return fail(why) end
        start(plugin, folder, provider, account, opts)
    end, fail)
end

-- ── The windows ──────────────────────────────────────────────────────────────

--- Whether KOReader's Cloud storage is there (its list of servers).
function CloudSync.hasPlugin(plugin)
    local cloud = plugin.ui and plugin.ui.cloudstorage
    -- (KOReader hands a plugin's event functions out wrapped: a table to call)
    return type(cloud) == "table" and cloud.onShowCloudStorageList ~= nil
end

-- What a sync through a folder means, before the first one
-- @param server table as KOReader's list hands a folder over, nil = the one that is set
askToSync = function(plugin, server, done)
    local folder = server and { name = server.name, url = (server.url or ""):gsub("/+$", "") } or CloudSync.anyFolder()
    local function set(backups_only)
        if server then
            CloudSync.setFolder(server, backups_only)
        else
            -- (what was synced before it was turned off counts for nothing)
            folder.backups_only, folder.last = nil, nil
            CloudSync.startOver()
        end
        if done then done() end
    end
    show(require("ui/widget/confirmbox"):new{
        text = T(_("Sync this device using this folder?\n\n%1"), nameOf(folder)) .. "\n\n"
            .. _("Chats, X-Rays, saved results and pinned answers are synced with your other devices. What you delete on one device is deleted on the others too.") .. "\n\n"
            .. _("The files are not encrypted: anyone with access to the folder can read them. Settings, API keys, notebooks, highlights and pictures are not synced."),
        ok_text = _("Sync Now"),
        ok_callback = function()
            set()
            require("ui/uimanager"):nextTick(function() CloudSync.sync(plugin) end)
        end,
        other_buttons = server and { { { text = _("Use for Backups Only"), callback = function() set(true) end } } } or nil,
    })
end

--- Pick the folder in KOReader's own list, then the first sync.
--- @param plugin table
--- @param done function|nil after the folder was set (a settings row to draw again)
--- @param backups_only boolean|nil it is picked for the backups: no question, no sync
function CloudSync.pick(plugin, done, backups_only)
    local UIManager = require("ui/uimanager")
    if not CloudSync.hasPlugin(plugin) then
        say(CloudSync.reason("no_plugin"))
        return
    end
    local cloud = plugin.ui.cloudstorage
    local function picked(server)
        if not backups_only then return askToSync(plugin, server, done) end
        CloudSync.setFolder(server, true)
        if done then done() end
    end
    local function open()
        cloud:onShowCloudStorageList(function(server) UIManager:nextTick(function() picked(server) end) end)
    end
    cloud:loadSettings()
    if next(cloud.servers or {}) == nil then
        show(require("ui/widget/confirmbox"):new{
            text = _("KOReader's Cloud storage has no server yet. Add one with the + at the top left (WebDAV, Dropbox or FTP), open it, and long-press a folder to choose it."),
            ok_text = _("Open Cloud Storage"),
            ok_callback = function() UIManager:nextTick(open) end,
        })
        return
    end
    open()
end

--- The window of the folder that is set.
function CloudSync.showFolder(plugin, done)
    local folder = CloudSync.anyFolder()
    if not folder then return CloudSync.pick(plugin, done) end
    local UIManager = require("ui/uimanager")
    local dialog
    local function row(text, run)
        return { { text = text, callback = function()
            UIManager:close(dialog)
            run()
        end } }
    end
    local lines = { nameOf(folder), CloudSync.stateWords() }
    if folder.last and not folder.backups_only then
        lines[#lines + 1] = T(_("Books in the folder: %1, on this device: %2"), folder.last.books, folder.last.here)
    end
    dialog = require("ui/widget/buttondialog"):new{
        title = table.concat(lines, "\n"),
        buttons = {
            row(_("Sync Now"), function()
                if folder.backups_only then return askToSync(plugin, nil, done) end
                CloudSync.sync(plugin)
            end),
            row(_("Choose Another Folder…"), function() CloudSync.pick(plugin, done, folder.backups_only) end),
            folder.backups_only and row(_("Remove Cloud Folder"), function()
                CloudSync.removeFolder()
                if done then done() end
            end) or row(_("Turn Off Sync"), function()
                CloudSync.turnOff()
                if done then done() end
                say(_("Sync is turned off on this device. Nothing was deleted on this device or in the cloud folder."))
            end),
            row(_("Close"), function() end),
        },
    }
    show(dialog)
end

return CloudSync
