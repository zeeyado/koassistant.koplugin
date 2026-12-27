-- Wiki shots for the Backups and Updates page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)

S.open(S.shotsBook("standalone") or "Mock Series 3")
W.prose()

-- Some of everything in the run's home, for the numbers in a backup's window
do
    local Manager = require("koassistant.chat.chat_history_manager")
    local MessageHistory = require("koassistant.request.message_history")
    local file = S.ui.document.file
    W.features({ custom_domains = { { id = "custom_1", name = "Sailing", context = "A domain" },
        { id = "custom_2", name = "Law", context = "Another" } },
        custom_behaviors = { { id = "custom_1", name = "Terse", text = "A behavior" } } })
    S.plugin.settings:saveSetting("custom_actions", {
        { id = "ui_1", text = "Weigh it", context = "highlight", prompt = "An action", enabled = true },
        { id = "ui_2", text = "Who speaks?", context = "highlight", prompt = "Another", enabled = true } })
    S.plugin.settings:flush()
    for i = 1, 14 do
        local h = MessageHistory:new(nil, nil)
        h:addUserMessage("A question")
        h:addAssistantMessage("An answer", "a-model")
        h.conversation_id = "shot" .. i
        Manager:new():saveConversation(h, { path = file, ui = S.ui, title = "Chat " .. i,
            config = { provider = "anthropic", features = {} } })
    end
    require("koassistant.chat.notebook").addEntry(file, "A note\n\n")
end
-- (the version the picture is of, not the one that is being written)
local meta = require("koassistant.core.paths").meta()
meta.version = meta.version:gsub("%-.*$", "")

-- Two backups and a restore point in the run's home, made at three moments
-- (the clock stands at each for its call: names and records agree)
local Registry = require("koassistant.storage.storage_registry")
local BackupManager = require("koassistant.storage.backup_manager"):new()
local kinds = {}
for _idx, kind in ipairs(Registry.KINDS) do kinds[kind] = kind ~= "api_keys" or nil end
local function at(stamp, fn)
    local y, mo, d, h, mi, se = stamp:match("^(%d%d%d%d)(%d%d)(%d%d)_(%d%d)(%d%d)(%d%d)$")
    local t = os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d),
        hour = tonumber(h), min = tonumber(mi), sec = tonumber(se) })
    local real_time, real_date = os.time, os.date
    os.time = function(tt) if tt then return real_time(tt) end return t end --luacheck: ignore
    os.date = function(fmt, tt) return real_date(fmt, tt or t) end --luacheck: ignore
    local ok, r = pcall(fn)
    os.time, os.date = real_time, real_date --luacheck: ignore
    assert(ok, r)
    return r
end
local r1 = at("20261211_211502", function() return BackupManager:createBackup({ kinds = kinds }) end)
local r2 = at("20261218_090233", function() return BackupManager:createBackup({ kinds = kinds }) end)
-- (a restore makes its own: this one of the older backup, with nothing to change)
local r3 = at("20261219_183010", function()
    return BackupManager:restoreBackup(r1.backup_path, { kinds = kinds, merge = true })
end)
S.check(r1.success and r2.success and r3.success and r3.restore_point, "two backups and a restore point made")
-- (one older than a week is deleted when the list opens)
BackupManager.RESTORE_POINT_RETENTION_DAYS = 100000
require("koassistant.storage.backup_manager").RESTORE_POINT_RETENTION_DAYS = 100000

-- Settings → Backup, Sync & Reset → View Backups
S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "View Backups" })
S.note("backups:", table.concat(S.texts(), " | "))
S.wiki("backup-list.png")
S.closeAll()

-- Settings → Backup, Sync & Reset → Reset Settings... open
S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Reset Settings..." })
S.wiki("reset-settings-menu.png")
S.closeAll()

-- Create Backup: what goes into it, as the window opens
S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Create Backup" })
S.note("create:", table.concat(S.texts(), " | "))
S.wiki("backup-create.png")
S.closeAll()

-- Restore from Backup: the window of the newer backup
S.menuPath({ "KOAssistant", "Backup, Sync & Reset", "Restore from Backup" })
S.tap({ "^2026%-12%-18" })
S.note("restore:", table.concat(S.texts(), " | "))
S.wiki("backup-window.png")
S.closeAll()

-- The release notes dialog of an install one version behind, a non-English
-- language set (the Translate button), with the published notes of that
-- release when the local docs hold them
local body_path = S.PLUGIN .. "/docs/release_body_v0.24.1.md"
local f = io.open(body_path, "r")
if f then
    local notes = f:read("*a")
    f:close()
    W.features({ interaction_languages = { "English", "German" } })
    local UpdateChecker = require("koassistant.storage.update_checker")
    UpdateChecker.pending_update = {
        current_version = "0.24.0", latest_version = "0.24.1", release_notes = notes,
        download_url = "https://github.com/zeeyado/koassistant.koplugin/releases/tag/v0.24.1",
        zip_url = "https://github.com/zeeyado/koassistant.koplugin/releases/download/v0.24.1/koassistant.koplugin.zip",
    }
    -- an installed copy, not this run's working tree (a git checkout, which
    -- the updater never replaces, so it would leave Update Now out)
    local lfs = require("libs/libkoreader-lfs")
    local real_attributes = lfs.attributes
    lfs.attributes = function(path, ...)
        if type(path) == "string" and path:match("/%.git$") then return nil end
        return real_attributes(path, ...)
    end
    UpdateChecker.showPendingUpdate()
    S.settle()
    lfs.attributes = real_attributes
    S.note("update dialog:", table.concat(S.texts(), " | "))
    S.wiki("update_dialog.png")
else
    S.note("no local release body: the update dialog is not shot")
end
S.finish()
