--[[--
The windows of the backups (B663, B1127): Create Backup, the list of the backups there
are, and the one window of a backup, which says what is in it and has Replace or Merge,
Restore and Delete.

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
    chats = _("All saved chats, with or without a book, and the pictures in them."),
    results = _("For each book: the X-Ray with its earlier versions and the checkpoints built ahead, other saved results, pinned answers and corrected names."),
    notebooks = _("All KOAssistant notebooks, including those of deleted books."),
    api_keys = _("API keys and the sign-in of an OpenAI subscription, as plain text. Anyone with access to the file can use them."),
}

-- What the two ways to restore do
local REPLACE = _("Replace: selected items are set back to the state in the backup; later additions are removed. Books without data in the backup are not changed.")
local MERGE = _("Merge: selected items are added to the existing ones. If a setting exists in both, the value from the backup is used.")

local function ask(spec) return require("koassistant.ui.question_window").show(spec) end
local function say(text) UIManager:show(require("ui/widget/infomessage"):new{ text = text }) end
local function newManager() return require("koassistant.storage.backup_manager"):new() end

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

-- A tick for each kind, one to a row.
-- @param ticked table { [kind] = true }, changed in place
-- @param words function(kind) -> what the row says after its tick
local function tickRows(rows, kinds, ticked, words)
    for _idx, kind in ipairs(kinds) do
        local row = { id = kind, align = "left", stays = true, hold = function() say(ABOUT[kind]) end }
        local function relabel() row.text = (ticked[kind] and "☑ " or "☐ ") .. words(kind) end
        relabel()
        row.run = function(dialog)
            ticked[kind] = not ticked[kind] or nil
            relabel()
            require("koassistant.ui.window_buttons").relabel(dialog, kind, row.text)
        end
        rows[#rows + 1] = { row }
    end
    return rows
end

-- The button that goes on with what is ticked
local function goOn(text, ticked, run)
    return { text = text, stays = true, run = function(dialog)
        if next(ticked) == nil then return say(_("Nothing selected.")) end
        run(dialog)
    end }
end

-- ── Create Backup ────────────────────────────────────────────────────────────

local function make(plugin, manager, kinds)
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
        if #result.left_out > 0 then
            parts[3] = _("Not included, because the file was not found or could not be read:")
                .. "\n" .. listed(result.left_out)
        end
        say(table.concat(parts, "\n\n"))
    end)
end

--- Create Backup: what goes into it.
function BackupWindows.create(plugin)
    local manager, ticked = newManager(), {}
    for _idx, kind in ipairs(Registry.KINDS) do ticked[kind] = kind ~= "api_keys" or nil end
    local rows = tickRows({}, Registry.KINDS, ticked, function(kind)
        local name = manager:labelOf(kind)
        return kind == "api_keys" and T(_("%1 (as plain text)"), name) or name
    end)
    rows[#rows + 1] = {}
    rows[#rows + 1] = { { text = _("Cancel"), quiet = true }, goOn(_("Create Backup"), ticked, function(dialog)
        UIManager:close(dialog)
        make(plugin, manager, ticked)
    end) }
    return ask({ title = _("Create Backup"), text = _("Select what to include. Long-press a row for details."),
        rows = rows })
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
    if require("koassistant.storage.cloud_sync").folder() then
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
    if require("koassistant.storage.cloud_sync").isRunning() then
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

local function dateOf(backup) return os.date("%Y-%m-%d %H:%M", backup.time) end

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
    end
    if require("koassistant.storage.update_checker").compareVersions(version,
            require("koassistant.core.paths").meta().version) > 0 then
        lines[#lines + 1] = _("⚠ Created with a newer version. Update KOAssistant before restoring.")
    end
    return lines
end

local function deleteRow(manager, backup, back)
    return { text = _("Delete"), quiet = true, stays = true, run = function(dialog)
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = T(_("Delete this backup?\n\n%1\n\nThis cannot be undone."), titleOf(backup)),
            ok_text = _("Delete"),
            ok_callback = function()
                if not manager:deleteBackup(backup.path) then return say(_("Failed to delete the backup.")) end
                UIManager:close(dialog)
                back()
            end,
        })
    end }
end

-- @param back function the list again
local function showBackup(plugin, manager, backup, back)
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
        foot[3] = goOn(_("Restore"), ticked, function(dialog)
            local why = busy()
            if why then return say(why) end
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = _("Restore the selected items?\n\nA restore point is created first, so that this can be undone."),
                ok_text = _("Restore"),
                ok_callback = function()
                    UIManager:close(dialog)
                    bring(plugin, manager, backup, { kinds = ticked, merge = merge, old = isOld(manifest) })
                end,
            })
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
            rows[#rows + 1] = {}
            rows[#rows + 1] = foot
            ask({ title = titleOf(backup), text = madeBy(manager, backup, manifest), note = merge and MERGE or REPLACE,
                rows = rows, outside = back })
        end
        show()
    end)
end

-- ── The list ─────────────────────────────────────────────────────────────────

--- Restore from Backup and View Backups: the backups on this device, the newest first.
--- @param again boolean|nil after one was deleted: nothing where that was the last
function BackupWindows.list(plugin, again)
    local manager = newManager()
    manager:cleanupOldRestorePoints()
    local backups, total, points = manager:listBackups(), 0, false
    if #backups == 0 then
        if not again then
            say(T(_("No backups found.\n\nTo restore a backup from another device, copy it to this folder:\n%1"), manager.BACKUP_DIR))
        end
        return
    end
    local features = plugin.settings:readSetting("features") or {}
    local rows = {}
    for i, backup in ipairs(backups) do
        total = total + backup.size
        local text = T(_("%1 (%2)"), dateOf(backup), manager:_formatSize(backup.size))
        if backup.is_restore_point then
            points = true
            text = Constants.getEmojiText(Constants.SIGNS.restore_point, T(_("%1, restore point"), text),
                features.enable_emoji_icons == true)
        end
        rows[i] = { { text = text, align = "left", run = function()
            showBackup(plugin, manager, backup, function() BackupWindows.list(plugin, true) end)
        end } }
    end
    rows[#rows + 1] = { { text = _("Close"), quiet = true } }
    return ask({
        title = T(_("Backups: %1 (%2)"), #backups, manager:_formatSize(total)),
        text = _("Tap a backup to view, restore or delete it."),
        note = points and _("A restore point is created before each restore. All but the latest are deleted after a week.") or nil,
        rows = rows,
    })
end

return BackupWindows
