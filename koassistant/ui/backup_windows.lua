--[[--
The windows of the backups (B663, B1127): Create Backup, the list of the backups there
are, and the one window of a backup, which says what is in it and has Replace or Merge,
Restore, Delete and the upload. The backups in the cloud folder (cloud_backup.lua) have a
list of their own: one that is downloaded from there gets the same window.

What goes into a backup and what comes back is picked by the same rows, a tick for each
of Registry.KINDS (their names: BackupManager:labelOf), and a long press on one says what
it holds. All of them are question windows (question_window.lua), one on the screen at a
time: a backup's window leads back to the list.

What can take long and changes nothing runs in a child process behind a message a tap
stops: packing a backup, and for a restore the unpacking and the restore point. The
restore itself runs here, cannot be stopped, and its message moves as it goes on.

@module koassistant.ui.backup_windows
]]

local BookSync = require("koassistant.storage.book_sync")
local Constants = require("koassistant.core.constants")
local Registry = require("koassistant.storage.storage_registry")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local BackupWindows = {}

-- A larger backup is looked into behind a message
local QUICK = 1024 * 1024

-- What a row holds, for a long press on it
local ABOUT = {
    settings = _("The settings in this menu: provider and model, languages, windows and buttons, privacy, and added providers and models.\n\nAlso the files configuration.lua and custom_models.lua, if they exist."),
    actions = _("Custom actions, changes to built-in actions, the action menus and the panels.\n\nAlso the file custom_actions.lua, if it exists."),
    content = _("Custom domains and behaviors, created in the app or as files."),
    books = _("Groups, and the settings of single books, groups and folders."),
    chats = _("All saved chats, with or without a book, and the images in them."),
    results = _("For each book: the X-Ray with its earlier versions and the checkpoints built ahead, other saved results, pinned answers and corrected names."),
    notebooks = _("All KOAssistant notebooks, including those of deleted books."),
    api_keys = _("API keys and the sign-in of an OpenAI subscription, as plain text. Anyone with access to the file can use them."),
}

-- Above the names of what a backup is without
local NOT_INCLUDED = _("Not included, because the file was not found or could not be read:")

-- What the two ways to restore do
local REPLACE = _("Replace: selected items are set back to the state in the backup; later additions are removed. Books without data in the backup are not changed.")
local MERGE = _("Merge: selected items are added to the existing ones. If a setting exists in both, the value from the backup is used.")

local function ask(spec) return require("koassistant.ui.question_window").show(spec) end
local function say(text) UIManager:show(require("ui/widget/infomessage"):new{ text = text }) end
local function confirm(text, ok_text, go)
    UIManager:show(require("ui/widget/confirmbox"):new{ text = text, ok_text = ok_text, ok_callback = go })
end
local function newManager() return require("koassistant.storage.backup_manager"):new() end
local function cloudSync() return require("koassistant.storage.cloud_sync") end
local function cloudBackup() return require("koassistant.storage.cloud_backup") end

-- One from before v0.27: it names no kinds, counts only the domains and behaviors that are
-- files, and knows its books by their folders alone
local function isOld(manifest)
    return type(manifest.contents) ~= "table" or type(manifest.contents.kinds) ~= "table"
end

-- The first five of a list, and how many more there are
local function listed(names)
    local lines = {}
    for i, name in ipairs(names) do
        if i > 5 then
            lines[i] = T(_("• %1 more"), #names - 5)
            break
        end
        lines[i] = "• " .. name
    end
    return table.concat(lines, "\n")
end

-- What a restore that was undone could not put back, for the message about it.
-- @param result table lost, kept (SetAside:undo)
local function notPutBack(parts, result)
    if #(result.lost or {}) > 0 then
        parts[#parts + 1] = _("These files could not be returned to their previous state:") .. "\n" .. listed(result.lost)
    end
    if result.kept then parts[#parts + 1] = T(_("Their previous content is in this folder:\n%1"), result.kept) end
end

-- A task in a child process behind a message, as BackupManager's `wait` runs one: its
-- result, nil when the reader stopped it (or none started, which Waiting says itself).
-- Inside Trapper:wrap
local function inChild(text, task)
    local completed, result = require("koassistant.ui.waiting").runInSubprocess(text, task)
    if not completed then return nil end
    return result or { success = false, error = _("An unexpected error occurred. See KOReader's crash.log for details.") }
end

-- A row with a tick.
-- @param ticked table { [id] = true }, changed in place
-- @param about function -> what a long press says
-- @param before function(go)|nil what has to be done before it can be ticked
local function tickRow(id, ticked, words, about, before)
    local row = { id = id, align = "left", stays = true, hold = function() say(about()) end }
    local function relabel() row.text = (ticked[id] and "☑ " or "☐ ") .. words end
    relabel()
    row.run = function(dialog)
        local function turn()
            ticked[id] = not ticked[id] or nil
            relabel()
            require("koassistant.ui.window_buttons").relabel(dialog, id, row.text)
        end
        if before and not ticked[id] then return before(turn) end
        turn()
    end
    return row
end

-- One for each kind.
-- @param words function(kind) -> what the row says after its tick
local function tickRows(rows, kinds, ticked, words)
    for _idx, kind in ipairs(kinds) do
        rows[#rows + 1] = { tickRow(kind, ticked, words(kind), function() return ABOUT[kind] end) }
    end
    return rows
end

-- Whether there is a way to a cloud folder: one that is set, or KOReader's list to pick one in
local function hasCloud(plugin)
    return cloudSync().anyFolder() ~= nil or cloudSync().hasPlugin(plugin)
end

-- go() once there is a cloud folder: without one it is picked first, for the backups alone
local function withCloud(plugin, go)
    if cloudSync().anyFolder() then return go() end
    cloudSync().pick(plugin, go, true)
end

-- The button that goes on with what is ticked
local function goOn(text, ticked, run)
    return { text = text, stays = true, run = function(dialog)
        if next(ticked) == nil then return say(_("Nothing selected.")) end
        run(dialog)
    end }
end

-- ── Create Backup ────────────────────────────────────────────────────────────

-- How the upload ended, in words
local function uploaded(why, later)
    if not why then return _("Uploaded to the cloud folder.") end
    if why == "stopped" then return _("The upload was cancelled.") end
    if why == "queued" then
        return _("Not uploaded yet: another backup is being created or uploaded in the background. This one follows automatically.")
    end
    if why == "unreached" then
        return _("Not uploaded: the cloud folder could not be reached. The backup will be uploaded automatically when there is a connection.")
    end
    local words = T(_("Not uploaded. %1"), cloudSync().reason(why))
    if not later then return words end
    -- (what waits, waits for the folder it was meant for: another one begins with nothing)
    return words .. "\n" .. (why == "no_folder" and _("Then upload the backup again, from its window in View Backups.")
        or _("The upload will be tried again automatically."))
end

-- go() once the reader knows that API keys go to a cloud
local function withKeys(has_keys, go)
    if not has_keys then return go() end
    confirm(_("This backup contains your API keys as plain text. Anyone with access to the cloud folder can use them.\n\nUpload it?"),
        _("Upload"), go)
end

local function make(plugin, manager, kinds, upload)
    require("ui/trapper"):wrap(function()
        -- (the backup is made of the settings file)
        plugin.settings:flush()
        local result = manager:createBackup({ kinds = kinds, wait = function(task)
            return inChild(_("Creating backup… (tap to cancel)"), task)
        end })
        if result.cancelled then return end
        if not result.success then return say(T(_("Backup failed. %1"), result.error)) end
        local parts = { T(_("Backup created (%1):\n%2"), manager:_formatSize(result.size), result.backup_name),
            T(_("Folder:\n%1"), manager.BACKUP_DIR) }
        if #result.left_out > 0 then parts[3] = NOT_INCLUDED .. "\n" .. listed(result.left_out) end
        local function tell() say(table.concat(parts, "\n\n")) end
        if not upload then return tell() end
        cloudBackup().send(plugin, result.backup_name, function(why, later)
            parts[#parts + 1] = uploaded(why, later)
            tell()
        end)
    end)
end

--- Create Backup: what goes into it, and whether it is uploaded to the cloud folder.
function BackupWindows.create(plugin)
    local manager, ticked, also = newManager(), {}, {}
    for _idx, kind in ipairs(Registry.KINDS) do ticked[kind] = kind ~= "api_keys" or nil end
    local rows = tickRows({}, Registry.KINDS, ticked, function(kind)
        local name = manager:labelOf(kind)
        return kind == "api_keys" and T(_("%1 (as plain text)"), name) or name
    end)
    if hasCloud(plugin) then
        local features = plugin.settings:readSetting("features") or {}
        also.upload = cloudSync().anyFolder() ~= nil and features.backup_to_cloud == true or nil
        rows[#rows + 1] = {}
        rows[#rows + 1] = { tickRow("upload", also, _("Upload to the cloud folder"), function()
            return T(_("Also saves this backup in the folder koassistant_backups in your cloud folder, where your other devices can restore it. It is not encrypted: anyone with access to the folder can read it.\n\nCloud folder: %1"),
                cloudSync().folderName() or _("None"))
        end, function(go) withCloud(plugin, go) end) }
    end
    rows[#rows + 1] = {}
    rows[#rows + 1] = { { text = _("Cancel"), quiet = true }, goOn(_("Create Backup"), ticked, function(dialog)
        withKeys(also.upload and ticked.api_keys, function()
            UIManager:close(dialog)
            make(plugin, manager, ticked, also.upload)
        end)
    end) }
    return ask({ title = _("Create Backup"), text = _("Select what to include. Long-press a row for details."),
        rows = rows })
end

--- An automatic backup had to leave something out.
--- @param names table BackupManager:createBackup's `left_out`
function BackupWindows.incomplete(names)
    say(_("The automatic backup is incomplete.") .. "\n\n" .. NOT_INCLUDED .. "\n" .. listed(names))
end

-- ── Restore ──────────────────────────────────────────────────────────────────

-- @param old boolean isOld
local function report(result, old)
    local lines = {}
    if #result.notes > 0 then lines[1] = listed(result.notes) end
    if #result.missing > 0 then
        local names = {}
        for i, path in ipairs(result.missing) do names[i] = path:match("[^/]+$") end
        lines[#lines + 1] = T(_("Books not found on this device: %1"), #names) .. "\n" .. listed(names)
            .. "\n" .. (old and _("Backups created before version 0.27 find books only in their original folder. Newer backups find them in any folder.")
                or _("Copy these books to this device, open each of them once, then restore again with Merge."))
    end
    if cloudSync().folder() then
        lines[#lines + 1] = _("Sync between devices is still on. Data that is in the cloud folder but not in this backup returns with the next sync.")
    end
    ask({
        title = _("Backup restored"),
        text = _("Please restart KOReader for all changes to take effect."),
        note = #lines > 0 and table.concat(lines, "\n\n") or nil,
        rows = { { { text = _("Later"), quiet = true },
            { text = _("Restart Now"), run = function() UIManager:restartKOReader() end } } },
    })
end

-- Why nothing can be restored just now, nil when it can. A sync and the runs behind the
-- page write to the same files, and an answer that waits unopened is gone with the restart
local function busy()
    if not cloudSync().makeWay() then
        return _("A sync is in progress. Restore the backup when it has finished.")
    end
    if require("koassistant.ui.background_tasks").any() then
        return _("There are unfinished or unopened background tasks. Open or stop them before restoring a backup.")
    end
    local XrayAuto = require("koassistant.xray.xray_auto")
    if XrayAuto.ladderBuild() or XrayAuto.isInFlight() then
        return _("An X-Ray is being updated in the background. Restore the backup when it has finished, or close the book first.")
    end
end

local function bring(plugin, manager, backup, picks)
    require("ui/trapper"):wrap(function()
        plugin.settings:flush()
        local message
        local result = manager:restoreBackup(backup.path, {
            kinds = picks.kinds, merge = picks.merge, ui = plugin.ui,
            wait = function(task)
                local ready = inChild(_("Preparing to restore… (tap to cancel)"), task)
                if ready and ready.success then
                    message = require("koassistant.ui.waiting").message{ text = _("Restoring…"), dismissable = false }
                    UIManager:show(message)
                    UIManager:forceRePaint()
                end
                return ready
            end,
            step = function() if message then message.move() end end,
            -- The settings object this instance holds is the one from before: its next
            -- flush would write that back over what came. The list of actions too
            reload = function()
                plugin:_reloadSettingsFromDisk()
                if plugin.action_service then plugin.action_service.actions_cache = nil end
            end,
        })
        if message then UIManager:close(message) end
        if result.cancelled then return end
        if result.success then
            require("koassistant.storage.auto_sync").hold()
            -- Chats in the folders they were kept in before v0.10, brought into the
            -- books' own files (joined by their id)
            if result.v1_chats_restored then plugin:migrateChatsToDocSettings() end
            plugin:afterSync(result.books)
            return report(result, picks.old)
        end
        local parts = { T(_("Restore failed. %1"), result.error) }
        if result.rolled_back then parts[2] = _("No data was changed.") end
        notPutBack(parts, result)
        say(table.concat(parts, "\n\n"))
    end)
end

--- KOReader was closed in the middle of a restore, and has undone it at this start.
--- @param result table BackupManager:finishRestore's
function BackupWindows.interrupted(result)
    local parts = {}
    if result.unfinished then
        parts[1] = _("A restore was interrupted, and KOAssistant was used after it. The restore was not undone and may be incomplete.")
        if result.kept then
            parts[2] = T(_("The files as they were before the restore are in this folder:\n%1"), result.kept)
        end
    else
        parts[1] = _("KOReader was closed during a restore. The restore was undone.")
        if #result.lost == 0 then parts[2] = _("No data was changed. To restore the backup, start again.") end
        notPutBack(parts, result)
    end
    say(table.concat(parts, "\n\n"))
end

-- ── A backup ─────────────────────────────────────────────────────────────────

-- (a file in the cloud that somebody renamed may have no date at all)
local function dateOf(backup)
    return backup.time > 0 and os.date("%Y-%m-%d %H:%M", backup.time) or backup.name
end

-- Its row in a list: the date, the size, whose it is where it was made on another device,
-- and what it is
local function lineOf(plugin, manager, backup)
    local text = backup.size and T(_("%1 (%2)"), dateOf(backup), manager:_formatSize(backup.size)) or dateOf(backup)
    if backup.device and not backup.ours then text = T(_("%1, %2"), text, backup.device) end
    if backup.auto then text = T(_("%1, automatic"), text) end
    if backup.incomplete then text = T(_("%1, incomplete"), text) end
    if not backup.is_restore_point then return text end
    local features = plugin.settings:readSetting("features") or {}
    return Constants.getEmojiText(Constants.SIGNS.restore_point, T(_("%1, restore point"), text),
        features.enable_emoji_icons ~= false)
end

local function sizeOf(manager, backups)
    local total = 0
    for _idx, backup in ipairs(backups) do total = total + (backup.size or 0) end
    return manager:_formatSize(total)
end

local function titleOf(backup)
    return T(backup.is_restore_point and _("Restore point of %1") or _("Backup of %1"), dateOf(backup))
end

-- What a kind's row says in a backup's window: its name, and how many of it are in there
local function counted(manager, manifest, kind)
    local counts = type(manifest.counts) == "table" and manifest.counts or {}
    local name = manager:labelOf(kind)
    local n = ({ actions = counts.own_actions, books = counts.groups, chats = counts.chats,
        results = counts.results, notebooks = counts.notebooks })[kind]
    if kind == "content" and not isOld(manifest) then n = (tonumber(counts.domains) or 0) + (tonumber(counts.behaviors) or 0) end
    if not tonumber(n) then return name end
    return T(({ actions = _("%1 (own: %2)"), books = _("%1 (groups: %2)"), results = _("%1 (books: %2)") })[kind]
        or _("%1 (%2)"), name, n)
end

-- Where and by which version it was made
local function madeBy(manager, backup, manifest)
    local size, version = manager:_formatSize(backup.size), tostring(manifest.plugin_version or "?")
    local device = type(manifest.device) == "table" and manifest.device or {}
    local where = device.id == BookSync.thisDevice().id and _("this device") or device.name
    local lines = { where and T(_("%1, created on %2 with KOAssistant %3."), size, where, version)
        or T(_("%1, created with KOAssistant %2."), size, version) }
    if backup.is_restore_point then
        lines[2] = _("Created automatically before a restore.")
    elseif backup.auto then
        lines[2] = _("Created automatically.")
    end
    if require("koassistant.storage.update_checker").compareVersions(version,
            require("koassistant.core.paths").meta().version) > 0 then
        lines[#lines + 1] = _("⚠ Created with a newer version. Update KOAssistant before restoring.")
    end
    return lines
end

local function deleteRow(manager, backup, back)
    return { text = _("Delete"), quiet = true, stays = true, run = function(dialog)
        confirm(T(_("Delete this backup?\n\n%1\n\nThis cannot be undone."), titleOf(backup)), _("Delete"), function()
            if not manager:deleteBackup(backup.path) then return say(_("Failed to delete the backup.")) end
            UIManager:close(dialog)
            back()
        end)
    end }
end

-- @param back function the list again
-- @param from_cloud boolean|nil the reader comes from the list in the cloud folder: it lies there
local function showBackup(plugin, manager, backup, back, from_cloud)
    local foot = { deleteRow(manager, backup, back), { text = _("Close"), quiet = true, run = back } }
    local function look() return manager:validateBackup(backup.path) end
    require("ui/trapper"):wrap(function()
        local held
        if backup.size > QUICK then
            held = inChild(_("Reading backup… (tap to cancel)"), look)
            if not held then return back() end
        else
            held = look()
        end
        if not held.valid then
            return ask({ title = titleOf(backup), text = held.errors and held.errors[1] or held.error,
                rows = { foot }, outside = back })
        end
        local manifest = held.manifest
        local there, kinds, ticked = manager:kindsIn(manifest), {}, {}
        for _idx, kind in ipairs(Registry.KINDS) do
            if there[kind] then kinds[#kinds + 1], ticked[kind] = kind, true end
        end
        -- One of another device is added to what is here, one of this device goes back
        -- to what was. (Older backups do not say whose they are)
        local device = type(manifest.device) == "table" and manifest.device.id
        local merge = device ~= nil and device ~= false and device ~= BookSync.thisDevice().id
        -- (asked again at the reader's yes: a sync can begin by itself behind the question)
        local function isFree()
            local why = busy()
            if why then say(why) end
            return why == nil
        end
        foot[3] = goOn(_("Restore"), ticked, function(dialog)
            if not isFree() then return end
            confirm(_("Restore the selected items?\n\nA restore point is created first, so that this can be undone."), _("Restore"), function()
                if not isFree() then return end
                UIManager:close(dialog)
                bring(plugin, manager, backup, { kinds = ticked, merge = merge, old = isOld(manifest) })
            end)
        end)
        local show
        local function way(text, is_merge)
            return { text = text, on = merge == is_merge, run = function()
                merge = is_merge
                show()
            end }
        end
        show = function()
            local rows = { { way(_("Replace"), false), way(_("Merge"), true) }, {} }
            tickRows(rows, kinds, ticked, function(kind) return counted(manager, manifest, kind) end)
            local left_out = type(manifest.left_out) == "table" and manifest.left_out or {}
            if #left_out > 0 then
                rows[#rows + 1] = { { text = T(_("⚠ Not included: %1…"), #left_out), align = "left", stays = true,
                    run = function() say(NOT_INCLUDED .. "\n" .. listed(left_out)) end } }
            end
            rows[#rows + 1] = {}
            if hasCloud(plugin) and not from_cloud then
                rows[#rows + 1] = { { text = _("Upload to the cloud folder"), align = "left", stays = true, run = function()
                    withCloud(plugin, function()
                        withKeys(there.api_keys, function()
                            cloudBackup().send(plugin, backup.name, function(why, later) say(uploaded(why, later)) end)
                        end)
                    end)
                end } }
                rows[#rows + 1] = {}
            end
            rows[#rows + 1] = foot
            ask({ title = titleOf(backup), text = madeBy(manager, backup, manifest), note = merge and MERGE or REPLACE,
                rows = rows, outside = back })
        end
        show()
    end)
end

-- ── In the cloud folder ──────────────────────────────────────────────────────

-- One of them: where it was made, and Download, after which it is a backup of this
-- device's list
-- @param back function(gone) the list in the cloud again
local function showInCloud(plugin, manager, backup, back)
    local here = cloudBackup().here(backup.name, backup.size)
    local lines = { backup.size and T(_("%1, in the cloud folder."), manager:_formatSize(backup.size)) or _("In the cloud folder.") }
    if backup.ours then
        lines[2] = _("Created on this device.")
    elseif backup.device then
        lines[2] = T(_("Created on %1."), backup.device)
    end
    if here then lines[#lines + 1] = _("It is also stored on this device.") end
    local function open(local_one)
        showBackup(plugin, manager, local_one, function() BackupWindows.list(plugin, true) end, true)
    end
    return ask({
        title = titleOf(backup), text = lines, outside = back,
        rows = { {
            { text = _("Delete"), quiet = true, stays = true, run = function(dialog)
                confirm(T(_("Delete this backup from the cloud folder?\n\n%1\n\nThis cannot be undone."), titleOf(backup))
                    .. (here and "\n" .. _("The copy on this device is kept.") or ""), _("Delete"), function()
                    cloudBackup().delete(plugin, backup, function(gone)
                        if not gone then return say(_("Failed to delete the backup.")) end
                        UIManager:close(dialog)
                        back(true)
                    end)
                end)
            end },
            { text = _("Close"), quiet = true, run = function() back() end },
            { text = here and _("Open") or _("Download"), stays = true, run = function(dialog)
                if here then
                    UIManager:close(dialog)
                    return open(here)
                end
                cloudBackup().fetch(plugin, backup, function(local_one, why)
                    if why then return say(cloudSync().reason(why)) end
                    if not local_one then return end
                    UIManager:close(dialog)
                    open(local_one)
                end)
            end },
        } },
    })
end

-- The backups in the cloud folder, of every device that uses it, the newest first.
-- @param dialog table|nil this device's list, which stays until the other one is there
local function listInCloud(plugin, dialog)
    local manager = newManager()
    local function show(backups)
        if #backups == 0 then
            return ask({ title = _("No backups in the cloud folder"), text = cloudSync().folderName(),
                rows = { { { text = _("Close"), quiet = true } } } })
        end
        local rows = {}
        for i, backup in ipairs(backups) do
            rows[i] = { { text = lineOf(plugin, manager, backup), align = "left", run = function()
                showInCloud(plugin, manager, backup, function(gone)
                    if gone then table.remove(backups, i) end
                    show(backups)
                end)
            end } }
        end
        rows[#rows + 1] = { { text = _("Close"), quiet = true } }
        return ask({ title = T(_("Backups in the cloud folder: %1 (%2)"), #backups, sizeOf(manager, backups)),
            text = cloudSync().folderName(), rows = rows })
    end
    withCloud(plugin, function()
        cloudBackup().list(plugin, function(backups, why)
            if why then return say(cloudSync().reason(why)) end
            if not backups then return end
            if dialog then UIManager:close(dialog) end
            show(backups)
        end)
    end)
end

-- ── The list ─────────────────────────────────────────────────────────────────

--- Restore from Backup and View Backups: the backups on this device, the newest first, and
--- the way to those in the cloud folder.
--- @param again boolean|nil after one was deleted: nothing where that was the last
function BackupWindows.list(plugin, again)
    local manager = newManager()
    manager:cleanupOldRestorePoints()
    local backups, rows, points = manager:listBackups(), {}, false
    if #backups == 0 and again then return end
    for i, backup in ipairs(backups) do
        points = points or backup.is_restore_point
        rows[i] = { { text = lineOf(plugin, manager, backup), align = "left", run = function()
            showBackup(plugin, manager, backup, function() BackupWindows.list(plugin, true) end)
        end } }
    end
    if hasCloud(plugin) then
        if #rows > 0 then rows[#rows + 1] = {} end
        rows[#rows + 1] = { { text = _("Backups in the cloud folder…"), align = "left", stays = true,
            run = function(dialog) listInCloud(plugin, dialog) end } }
        rows[#rows + 1] = {}
    end
    rows[#rows + 1] = { { text = _("Close"), quiet = true } }
    if #backups == 0 then
        return ask({ title = _("No backups on this device"), rows = rows,
            text = T(_("To restore a backup from another device, copy it to this folder:\n%1"), manager.BACKUP_DIR) })
    end
    return ask({
        title = T(_("Backups: %1 (%2)"), #backups, sizeOf(manager, backups)),
        text = _("Tap a backup to view, restore or delete it."),
        note = points and _("A restore point is created before each restore. All but the latest are deleted after a week.") or nil,
        rows = rows,
    })
end

return BackupWindows
