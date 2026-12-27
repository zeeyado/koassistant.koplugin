--[[--
The sync between devices through a cloud folder (B506): the folder a reader picked
in KOReader's Cloud storage (WebDAV, Dropbox, FTP), the way to it, one sync over
this device's books, and what the reader is told.

How what two devices have becomes one is sync_join.lua's; what a book's data is and
how it is read and written is book_sync.lua's. Here:

  * The folder is this device's own choice: never in a backup, and without its
    password, which stays in KOReader's list of accounts.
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

--- The cloud folder this device syncs with.
--- @return table|nil { name, type, account, url = as KOReader's Cloud storage has them,
---   epoch, last = { time, books, here } }
function CloudSync.folder()
    return BookSync.device().folder
end

--- No sync on this device from here on. Nothing is deleted, here or in the cloud.
function CloudSync.turnOff()
    if not CloudSync.folder() then return false end
    BookSync.device().folder = nil
    BookSync.saveDevice()
    logger.info("KOAssistant sync: turned off on this device")
    return true
end

--- What this device remembers of its syncs counts for nothing any more: the next
--- one takes both sides together and deletes nothing. After a backup was restored,
--- when what the backup did not have would look deleted.
function CloudSync.startOver()
    local folder = CloudSync.folder()
    if not folder then return false end
    folder.epoch = SyncJoin.newMark()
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
function CloudSync.setFolder(server)
    BookSync.device().folder = {
        name = server.name, type = server.type, account = accountOf(server),
        url = (server.url or ""):gsub("/+$", ""), epoch = SyncJoin.newMark(),
    }
    BookSync.saveDevice()
end

local function pathIn(folder)
    local path = require("util").urlDecode(folder.url) or folder.url
    return path:sub(1, 1) == "/" and path or "/" .. path
end

--- The row in the settings.
function CloudSync.label()
    local folder = CloudSync.folder()
    return T(_("Cloud Folder: %1"), folder and (folder.name or "?") .. " " .. pathIn(folder) or _("None"))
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
-- many at once; tried with Apache, SabreDAV and vsftpd)
local function reasonOf(code, sending)
    if type(code) ~= "number" then return "unreached" end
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
    pause = true }

--- What the reader is told about a reason.
function CloudSync.reason(why)
    local words = {
        no_plugin = _("The sync needs KOReader's Cloud storage plugin. It comes with KOReader 2026.07 and newer. If you have that, turn the plugin on in KOReader's Plugin management."),
        no_account = _("The account of the cloud folder is no longer in KOReader's Cloud storage. Pick the folder again."),
        unreached = _("The cloud folder could not be reached. Check the connection and try again."),
        refused = _("The cloud refused the sign-in. Check its account in KOReader's Cloud storage."),
        no_folder = _("Nothing can be saved in the folder: it is gone, or you may only read there. Pick a folder again."),
        full = _("There is no room left in the cloud."),
        busy = _("The cloud was busy, or another device was syncing. Try again in a moment."),
        pause = _("The cloud wants a pause before it answers again. A wrong password tried several times can be the reason: check the account in KOReader's Cloud storage, and sync again later."),
        too_large = _("The cloud does not take a file that large."),
        broke_off = _("The connection broke off in the middle. Try again."),
        newer = _("Another device has a newer KOAssistant. Update it on this one first."),
        unreadable_here = _("A file on this device cannot be read, so nothing was sent or changed."),
        not_saved = _("What came could not be saved. The device may be full."),
    }
    local code = why:match("^answered (%d+)$")
    if code then return T(_("The cloud answered with error %1."), code) end
    return words[why] or _("An unexpected error occurred. See KOReader's crash.log for details.")
end

-- sync_join's door, through KOReader's own functions for this kind of cloud. The
-- file's name in the cloud is its name here, so each lies in a folder of ours for
-- the moment of its transfer
local function newDoor(provider, account, url)
    local dir = require("datastorage"):getDataDir() .. "/koassistant_sync"
    require("util").makePath(dir)
    local function call(way, ...)
        provider.base = account
        local ok, code, etag = pcall(provider[way], ...)
        if ok then return code, etag end
        logger.warn("KOAssistant sync: KOReader's Cloud storage failed in", way,
            (tostring(code):gsub("%w+://%S+", "<address>")))
        return nil
    end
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
        if code == 404 or (provider.type == "dropbox" and code == 409) or (provider.type == "ftp" and code == 550) then
            return "absent"
        end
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
        if type(code) == "number" and code >= 200 and code < 300 then return "done" end
        if code == 412 then return "changed" end
        return nil, reasonOf(code, true)
    end
    function door.close() require("libs/libkoreader-lfs").rmdir(dir) end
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
---   { [path] = true }: looked at, and where something came or went on this device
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
    report.seen = {}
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
        end)
        if not looked then logger.warn("KOAssistant sync: a book could not be looked at:", err) end
    end
    -- One after the other. The list is told what each file is now
    local lines = {}
    for i, place in ipairs(places) do
        for _jdx, part in ipairs(place.parts) do
            if report.why or report.stopped then break end
            if not job.pause(T(_("%1 of %2"), i, #places), true) then
                report.stopped = true
                break
            end
            local joined, reason = bringTogether(job, place, part)
            if joined then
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

local function counted(things)
    local out = {}
    if things.chat then out[#out + 1] = T(_("• Chats: %1"), things.chat) end
    if things.result then out[#out + 1] = T(_("• Saved results: %1"), things.result) end
    return #out > 0 and table.concat(out, "\n") or nil
end

--- A sync's end in words.
--- @param report table CloudSync.run's
--- @return string
function CloudSync.words(report)
    local parts = {}
    if report.why then parts[1] = CloudSync.reason(report.why) end
    if report.stopped then
        parts[#parts + 1] = _("Stopped. What was synced until then stays, the rest follows next time.")
    end
    for _idx, line in ipairs({
        { report.came, _("From your other devices:") },
        { report.went, _("Sent to the cloud folder:") },
        { report.gone, _("Deleted here, as on another device:") },
        { report.removed, _("Deleted in the cloud folder, as here:") },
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
            local name = failed.path == BookSync.GENERAL and _("General chats")
                or failed.path == BookSync.LIBRARY and _("Library chats")
                or BookSync.nameOf(failed.path) or failed.path:match("[^/]+$")
            lines[#lines + 1] = "• " .. name .. ": " .. CloudSync.reason(failed.why)
        end
        parts[#parts + 1] = table.concat(lines, "\n")
    end
    if #parts == 0 then return _("Nothing new, here or in the cloud folder.") end
    return table.concat(parts, "\n\n")
end

--- What a question before many deletions adds: they are deletions everywhere.
function CloudSync.deleteNote()
    if not CloudSync.folder() then return "" end
    return "\n\n" .. _("Sync between devices is on: your other devices delete them too, at their next sync.")
end

--- And the one before this device's chats are all cleared, a reset of this device alone.
function CloudSync.clearNote()
    if not CloudSync.folder() then return "" end
    return "\n\n" .. _("Sync between devices is turned off here first: your other devices keep their chats.")
end

-- ── Running it ───────────────────────────────────────────────────────────────

-- One at a time. `after`: the sync by itself that came while one ran (a book
-- closed for another one), done when that one ends
local running, after = false, nil
-- (a reason is told once in a session where nobody asked for the sync)
local told = {}

function CloudSync.isRunning() return running end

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
    local line, stopped, message = _("Looking at your books…"), false, nil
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
            text = _("Syncing with your other devices… (tap to stop)"),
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
        BookSync.saveDevice(not opts.path and not report.stopped and report.seen or nil)
        -- (the plugin's instance by now: a book may have been opened or closed)
        local live = require("koassistant.ui.background_tasks").pluginInstance() or plugin
        live:afterSync(report.changed)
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
            local came = counted(report.came)
            if came then notice(_("From your other devices:") .. " " .. came:gsub("• ", ""):gsub("\n", ", ")) end
        end
        local next_one = after
        after = nil
        if next_one then next_one() end
    end
    UIManager:scheduleIn(0.05, step)
end

--- Sync Now, or a sync nobody has to wait for.
--- @param plugin table the plugin's instance
--- @param opts table|nil { path = this book (and the chats that are no book's),
---   quiet = true: only with a connection that is there, and no word but what came }
function CloudSync.sync(plugin, opts)
    opts = opts or {}
    local folder = CloudSync.folder()
    if not folder then
        if not opts.quiet then CloudSync.pick(plugin) end
        return
    end
    if running then
        if opts.quiet then
            after = function() CloudSync.sync(plugin, opts) end
        else
            notice(_("A sync is running already."))
        end
        return
    end
    local NetworkMgr = require("ui/network/manager")
    if opts.quiet then
        -- (never a question about Wi-Fi; Dropbox asks for more than a connection)
        local connected = NetworkMgr:isConnected() and (folder.type ~= "dropbox" or NetworkMgr:isOnline())
        if not connected or _G.KOAssistantStreaming then return end
    end
    local server, provider = serverOf(plugin.ui, folder)
    if not server then
        if not opts.quiet then say(CloudSync.reason(provider)) end
        return
    end
    -- A copy of ours, one for the whole sync: KOReader's Dropbox part signs in with
    -- the stored key and writes what it got into it
    local account = require("util").tableDeepCopy(server)
    provider.base = account
    local began = false
    provider.run(function()
        if running then return end
        began = true
        start(plugin, folder, provider, account, opts)
    end)
    -- Without a connection KOReader asks about Wi-Fi and comes back here by itself.
    -- With one, a Dropbox that never comes back has refused the sign-in
    if not began and folder.type == "dropbox" and not opts.quiet and NetworkMgr:isOnline() then
        say(CloudSync.reason("refused"))
    end
end

-- ── The windows ──────────────────────────────────────────────────────────────

--- Pick the folder in KOReader's own list, then the first sync.
--- @param plugin table
--- @param done function|nil after the folder was set (a settings row to draw again)
function CloudSync.pick(plugin, done)
    local UIManager = require("ui/uimanager")
    local cloud = plugin.ui and plugin.ui.cloudstorage
    -- (KOReader hands a plugin's event functions out wrapped: a table to call)
    if not (type(cloud) == "table" and cloud.onShowCloudStorageList) then
        say(CloudSync.reason("no_plugin"))
        return
    end
    local function picked(server)
        local folder = { url = (server.url or ""):gsub("/+$", "") }
        show(require("ui/widget/confirmbox"):new{
            text = T(_("Sync this device through this folder?\n\n%1"), (server.name or "?") .. " " .. pathIn(folder)) .. "\n\n"
                .. _("Your chats, X-Rays, saved results and pinned answers go there, and what your other devices put there comes here. What you delete on one device goes from the others too.") .. "\n\n"
                .. _("Whoever can open the folder can read them. Settings, API keys, notebooks, highlights and pictures stay on this device."),
            ok_text = _("Sync Now"),
            ok_callback = function()
                CloudSync.setFolder(server)
                if done then done() end
                UIManager:nextTick(function() CloudSync.sync(plugin) end)
            end,
        })
    end
    local function open()
        cloud:onShowCloudStorageList(function(server) UIManager:nextTick(function() picked(server) end) end)
    end
    cloud:loadSettings()
    if next(cloud.servers or {}) == nil then
        show(require("ui/widget/confirmbox"):new{
            text = _("KOReader's Cloud storage has no account yet. Add one there first, with the + at the top left: WebDAV, Dropbox or FTP. Then open it and pick a folder with a long press."),
            ok_text = _("Open Cloud Storage"),
            ok_callback = function() UIManager:nextTick(open) end,
        })
        return
    end
    open()
end

--- The window of the folder that is set.
function CloudSync.showFolder(plugin, done)
    local folder = CloudSync.folder()
    if not folder then return CloudSync.pick(plugin, done) end
    local UIManager = require("ui/uimanager")
    local dialog
    local function row(text, run)
        return { { text = text, callback = function()
            UIManager:close(dialog)
            run()
        end } }
    end
    local lines = { (folder.name or "?") .. " " .. pathIn(folder) }
    if folder.last then
        lines[#lines + 1] = T(_("Last sync: %1"), require("datetime").secondsToDateTime(folder.last.time))
        lines[#lines + 1] = T(_("Books in the folder: %1, on this device: %2"), folder.last.books, folder.last.here)
    end
    dialog = require("ui/widget/buttondialog"):new{
        title = table.concat(lines, "\n"),
        buttons = {
            row(_("Sync Now"), function() CloudSync.sync(plugin) end),
            row(_("Pick Another Folder…"), function() CloudSync.pick(plugin, done) end),
            row(_("Turn Sync Off"), function()
                CloudSync.turnOff()
                if done then done() end
                say(_("This device no longer syncs. Nothing was deleted, here or in the cloud folder."))
            end),
            row(_("Close"), function() end),
        },
    }
    show(dialog)
end

return CloudSync
