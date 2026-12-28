--[[
Backups in the cloud folder, and the automatic one (B1126, B1128;
koassistant/storage/cloud_backup.lua, cloud_sync.lua, koassistant/ui/backup_windows.lua):
two devices and one cloud folder (cloud_lib.lua). Each SITTING is a KOReader of its own,
as in s75 and s76. The cloud is asked both ways: in the app, as on a Mac, and in a child
process, as everywhere else.

A1  no folder yet: the switch asks for one, for backups alone. A backup is uploaded; with
    API keys only after a question; a tap stops an upload; what cannot be uploaded waits
B1  another device: nothing here, the cloud's list, a download, the restore; one deleted
A2  the automatic backup by itself after a start: the last three stay, here and there
B2  the same folder for the sync, and off again: the backups go on
]]
local SITTING = os.getenv("KOA_SITTING")

-- ── The driver ──────────────────────────────────────────────────────────────
if not SITTING then
    local RUN, PLUGIN, FILE = os.getenv("KOA_RUN"), os.getenv("KOA_PLUGIN"), arg[0]
    local function sh(command)
        local ok = os.execute(command)
        return ok == true or ok == 0
    end
    local B = RUN .. "/B"
    assert(sh(string.format("mkdir -p %q/home/plugins %q/home/settings %q", B, B, B .. "/Books/On the Kobo")))
    assert(sh(string.format("ln -s %q %q", PLUGIN, B .. "/home/plugins/koassistant.koplugin")))
    assert(sh(string.format("cp %q/Books/Mock\\ Series/*.epub %q", RUN, B .. "/Books/On the Kobo/")))
    for _idx, step in ipairs({ "A1", "B1", "A2", "B2" }) do
        local on_a = step:sub(1, 1) == "A"
        local home = on_a and RUN or B
        print("    -- device " .. step:sub(1, 1) .. ", sitting " .. step)
        io.stdout:flush()
        if not on_a then assert(os.rename(RUN .. "/Books", RUN .. "/Books_of_A")) end
        local ok = sh(string.format("KO_HOME=%q KOA_RUN=%q KOA_CLOUD=%q KOA_SITTING=%s ./luajit %q 2>&1", home .. "/home", home,
            RUN .. "/cloud", step, FILE))
        if not on_a then assert(os.rename(RUN .. "/Books_of_A", RUN .. "/Books")) end
        if not ok then os.exit(1) end
    end
    os.exit(0)
end

-- ── One sitting ─────────────────────────────────────────────────────────────
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
S.NAME = S.NAME .. "_" .. SITTING
S.allowForks()
local C = dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, os.getenv("KOA_CLOUD"))
local lfs = require("libs/libkoreader-lfs")
local BACKUPS, THERE = S.HOME .. "/koassistant_backups", "koassistant_backups/"

local CloudBackup = require("koassistant.storage.cloud_backup")
local CloudSync = require("koassistant.storage.cloud_sync")
local BackupManager = require("koassistant.storage.backup_manager")
local BookSync = require("koassistant.storage.book_sync")
local Manager = require("koassistant.chat.chat_history_manager")
local MessageHistory = require("koassistant.request.message_history")
local FERRY = "The Ferry"

local function read(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end
local function chat(id, title)
    local h = MessageHistory:new(nil, nil)
    h:addUserMessage("Who keeps the lamp?")
    h:addAssistantMessage("The ferryman's sister.", "claude-haiku-5-5")
    h.conversation_id = id
    assert(Manager:new():saveConversation(h, { path = S.ui.document.file, ui = S.ui, title = title,
        config = { provider = "anthropic", features = {} } }) == id)
end
local function chats()
    local ids = {}
    for id in pairs(Manager:new():readStore(S.ui.document.file)) do ids[#ids + 1] = id end
    table.sort(ids)
    return table.concat(ids, " ")
end
local function said()
    local w = S.top() or {}
    return tostring(w.title or "") .. "\n" .. tostring(w.text or "")
end
local function untilSaid(words)
    S.waitFor(function() return said():find(words, 1, true) ~= nil end, 60)
    assert(said():find(words, 1, true), "not said: " .. words .. "; on top: " .. said())
    return said()
end
local function rows() return table.concat(S.texts(), "|") end
-- (backups made in one minute have the same words: a row by its place)
local function tapRow(n)
    S.buttons()[n].button:onTapSelectButton()
    S.settle()
end
local function open(...)
    S.closeAll()
    S.menuPath({ "KOAssistant", "Backup, Sync & Reset", ... })
end
-- KOReader's own list: the account, a long press on the folder, Choose
local function choose()
    S.tap("My Cloud")
    local list = assert(S.find("KOAssistant/"), "KOReader's list does not show the folder; on top: " .. said())
    for _idx, item in ipairs(list.item_table) do
        if item.text == "KOAssistant/" then list:onMenuHold(item) end
    end
    S.settle()
    S.tap("Choose")
end
-- The backups in the cloud, by name
local function inCloud()
    local out, dir = {}, os.getenv("KOA_CLOUD") .. "/" .. C.folder .. "/" .. THERE
    if lfs.attributes(dir, "mode") ~= "directory" then return out end
    for entry in lfs.dir(dir) do if entry:sub(1, 1) ~= "." then out[#out + 1] = entry end end
    table.sort(out)
    return out
end
local function here()
    local out = {}
    for i, backup in ipairs(BackupManager:new():listBackups()) do out[i] = backup.name end
    table.sort(out)
    return out
end
local function nothingLeft()
    for entry in lfs.dir(BACKUPS) do
        if entry ~= "." and entry ~= ".." and entry:sub(1, 1) == "." then return false end
    end
    return true
end
-- How many are still to be uploaded
local function waits()
    local n = 0
    for _name, note in pairs((CloudSync.anyFolder() or {}).backups or {}) do
        if note.waits then n = n + 1 end
    end
    return n
end
-- Create Backup with these rows tapped first; to its end
local UPLOAD = "Upload to the cloud folder"
local function make(ends, taps, before_end)
    open("Create Backup")
    for _idx, row in ipairs(taps or {}) do S.tap(row) end
    S.tap("Create Backup")
    if before_end then before_end() end
    return untilSaid(ends)
end

local steps = {}

function steps.A1()
    S.open(FERRY)
    chat("a1", "About the lamp")
    open()
    S.menuTap("Upload Backups to the Cloud Folder")
    S.check(said():find("has no server yet", 1, true) ~= nil, "without a server in KOReader's Cloud storage, that is said")
    S.tap("Cancel")
    S.check(S.menuRows()[5] == "Upload Backups to the Cloud Folder (no folder)", "the row says what is missing: " .. S.menuRows()[5])
    S.closeAll()
    C.account()
    open("Create Backup")
    S.check(rows():find("☐ API Keys (as plain text)|☐ " .. UPLOAD .. "|Cancel|Create Backup", 1, true) ~= nil, "its tick is off while there is no folder")
    S.tap("☐ " .. UPLOAD)
    choose()
    S.check(rows():find("☑ " .. UPLOAD, 1, true) ~= nil and #C.names() == 0 and not S.find("Sync Now"), "a folder for backups: nothing asks, nothing syncs, the tick is on")
    S.shot("create")
    S.hold("☑ " .. UPLOAD)
    S.shot("what_the_tick_does")
    S.check(said():find("Cloud folder: My Cloud /KOAssistant", 1, true) ~= nil, "a long press names the folder")
    S.UIManager:close(S.top())
    C.count()
    S.tap("Create Backup")
    local text = untilSaid("Uploaded to the cloud folder.")
    S.shot("made_and_uploaded")
    local names = inCloud()
    S.check(#names == 1 and text:find(names[1], 1, true) and read(BACKUPS .. "/" .. names[1]) == C.read(THERE .. names[1]),
        "the same file is there and here")
    local asked = C.count()
    S.check(asked.MKCOL == 1 and #C.names() == 1, "in a folder of its own, which was made; no book's files beside it")
    S.check(waits() == 0 and nothingLeft(), "nothing waits, nothing is left behind")
    open("Sync Between Devices")
    S.check(S.menuRows()[1] == "Cloud Folder: My Cloud /KOAssistant (backups only)", "the settings say what the folder is for")
    S.menuTap({ "^Cloud Folder" })
    S.check(rows() == "Sync Now|Choose Another Folder…|Remove Cloud Folder|Close" and said():find("does not sync", 1, true), "and so does its window")
    S.shot("the_folder")

    -- with the keys: a question first
    open("Create Backup")
    S.tap("☐ API Keys (as plain text)")
    S.tap("Create Backup")
    S.check(said():find("contains your API keys as plain text", 1, true) ~= nil and #here() == 1, "keys go to a cloud only after a question")
    S.shot("keys")
    S.tap("Upload")
    untilSaid("Uploaded to the cloud folder.")
    S.check(#inCloud() == 2, "and then they do")

    -- in a child process, as on an e-reader
    CloudBackup.in_child = true
    make("Uploaded to the cloud folder.")
    S.check(#inCloud() == 3 and #here() == 3, "uploaded by a child process")
    C.slow = 30
    text = make("The upload was cancelled.", nil, function()
        untilSaid("Uploading… (tap to cancel)")
        S.shot("uploading")
        S.waitFor(function() return #inCloud() == 4 end, 20)
        S.check(#inCloud() == 4, "half of it is there")
        S.top():onTapClose()
    end)
    C.slow = nil
    S.note("told:", (text:gsub("\n+", " / ")))
    S.waitFor(function() return #inCloud() == 3 end, 20)
    S.check(#inCloud() == 3 and #here() == 4 and waits() == 0, "stopped by a tap: the half of it goes, the backup here stays, nothing waits")

    -- no room, then room
    C.fail = function(method) return method == "PUT" and 507 or nil end
    text = make("The upload will be tried again automatically.")
    S.check(text:find("no free space left", 1, true) and waits() == 1, "no room in the cloud: said, and it waits")
    S.shot("not_uploaded")
    C.fail = nil
    -- no connection, then one
    C.offline = true
    make("uploaded automatically when there is a connection")
    S.check(waits() == 2, "without a connection it waits too")
    S.closeAll()
    S.plugin:_backupByItself()
    S.settle(4)
    S.check(S.top() == S.ui and waits() == 2, "a look without a connection does nothing and says nothing")
    C.offline = false
    S.ui:handleEvent(require("ui/event"):new("NetworkConnected"))
    S.waitFor(function() return waits() == 0 end, 30)
    S.check(waits() == 0 and #inCloud() == 5 and S.top() == S.ui, "a connection: both go, with nothing on the screen")
    for _idx, name in ipairs(inCloud()) do
        S.check(read(BACKUPS .. "/" .. name) == C.read(THERE .. name), "whole: " .. name)
    end

    -- one that is here alone, from its own window
    local list = BackupManager:new():listBackups()
    local oldest = list[#list].name
    os.remove(os.getenv("KOA_CLOUD") .. "/" .. C.folder .. "/" .. THERE .. oldest)
    S.check(#inCloud() == 4, "one of them is not there any more")
    open("View Backups")
    tapRow(#list)
    S.shot("one_backup")
    S.tap(UPLOAD)
    untilSaid("Uploaded to the cloud folder.")
    S.check(#inCloud() == 5 and read(BACKUPS .. "/" .. oldest) == C.read(THERE .. oldest), "uploaded from its own window")
    S.closeAll()
    -- a reset of the settings turns uploading off: what waits is forgotten
    C.offline = true
    make("uploaded automatically when there is a connection")
    C.offline = false
    S.closeAll()
    S.check(waits() == 1, "one waits")
    S.plugin:resetFeatureSettings()
    S.plugin:_backupByItself()
    S.settle(4)
    S.check(waits() == 0 and #inCloud() == 5 and CloudSync.anyFolder() ~= nil, "a reset of the settings: it stays here, and so does the folder")
end

function steps.B1()
    S.open(FERRY)
    chat("b1", "Of this device")
    C.account()
    open("Restore from Backup")
    S.check(rows() == "Backups in the cloud folder…|Close" and said():find("No backups on this device", 1, true) and said():find(BACKUPS, 1, true),
        "with none here: the way to the cloud, and the folder for a copy")
    S.shot("none_here")
    S.tap("Backups in the cloud folder…")
    choose()
    untilSaid("Backups in the cloud folder: 5 (")
    S.shot("in_the_cloud")
    local all = S.texts()
    S.check(#all == 6 and all[1]:find("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d %([%d.]+ %a+%), %S") ~= nil, "each with its date, its size and its device: " .. all[1])
    -- a download that breaks off, in the app
    CloudBackup.in_child = false
    S.tap(all[1])
    S.check(rows() == "Delete|Close|Download", "one of them: Delete, Close, Download")
    S.shot("one_in_the_cloud")
    C.fail = function(method) return method == "GET" and "timeout" or nil end
    S.tap("Download")
    untilSaid("could not be reached")
    S.check(#here() == 0 and nothingLeft(), "a download that breaks off leaves nothing")
    S.UIManager:close(S.top())
    C.fail = nil
    S.tap("Download")
    untilSaid("Merge: selected items are added")
    S.shot("downloaded")
    S.check(#here() == 1 and rows():find("○ Replace|● Merge|", 1, true) == 1, "downloaded: a backup's window, with Merge for one of another device")
    S.tap("Restore")
    S.tap("Restore")
    untilSaid("Please restart KOReader")
    S.closeAll()
    S.check(chats() == "a1 b1", "the restore brings the other device's chat, and this device's stays: " .. chats())
    S.check(CloudSync.folder() == nil and CloudSync.anyFolder() ~= nil and S.plugin.settings:readSetting("features").backup_to_cloud ~= true,
        "what this device uploads by itself is its own choice: the backup does not bring it")
    -- in a child process: another one, then one that is here already, then one deleted
    CloudBackup.in_child = true
    local function toCloud()
        open("View Backups")
        S.tap("Backups in the cloud folder…")
        untilSaid("Backups in the cloud folder: ")
    end
    toCloud()
    tapRow(2)
    S.tap("Download")
    untilSaid("Merge: selected items are added")
    S.check(#here() == 3 and nothingLeft(), "downloaded by a child process (and the restore point is there)")
    toCloud()
    C.count()
    tapRow(2)
    S.check(rows() == "Delete|Close|Open" and said():find("also stored on this device", 1, true) ~= nil, "one that is here is opened, not downloaded")
    S.tap("Delete")
    S.check(said():find("The copy on this device is kept.", 1, true) ~= nil, "its deletion asks, and says what stays")
    S.shot("delete_in_the_cloud")
    S.tap("Delete")
    untilSaid("Backups in the cloud folder: 4 (")
    S.check(#inCloud() == 4 and #here() == 3 and #S.texts() == 5, "deleted there alone")
end

function steps.A2()
    -- three automatic ones of this device's from before, here and in the cloud, one of another device's
    local tag = here()[1]:match("_%d+_%d+_(.*)$")
    local dir = os.getenv("KOA_CLOUD") .. "/" .. C.folder .. "/" .. THERE
    local function old(days, whose)
        return "koassistant_backup_" .. os.date("%Y%m%d_%H%M%S", os.time() - days * 86400) .. "_auto_" .. whose
    end
    local text = read(BACKUPS .. "/" .. here()[1])
    for _idx, name in ipairs({ old(8, tag), old(15, tag), old(22, tag), old(30, "Kindle-0000af.koa") }) do
        for _jdx, folder in ipairs({ BACKUPS .. "/", dir }) do
            local f = assert(io.open(folder .. name, "wb"))
            f:write(text)
            f:close()
        end
    end
    local n_here, n_there = #here(), #inCloud()
    -- as a reader's settings are after they turned both on
    S.features({ auto_backup = "weekly", backup_to_cloud = true, api_keys = { anthropic = "a-key-of-this-device" } })
    CloudBackup.in_child = true
    S.open(FERRY)
    local function auto()
        for _idx, backup in ipairs(BackupManager:new():listBackups()) do
            if backup.auto and backup.ours then return backup end
        end
    end
    S.waitFor(function() return auto() and os.time() - auto().time < 600 end, 60)
    local made = auto()
    S.check(made and os.time() - made.time < 600 and S.top() == S.ui, "some time after a start it is there, and nothing was on the screen")
    S.waitFor(function() return #inCloud() == n_there and waits() == 0 end, 30)
    local gone = 0
    for _idx, list in ipairs({ here(), inCloud() }) do
        local names = " " .. table.concat(list, " ") .. " "
        if not names:find(old(22, ""):sub(1, 27), 1, true) and names:find("Kindle-0000af", 1, true) then gone = gone + 1 end
    end
    S.check(#here() == n_here and #inCloud() == n_there and gone == 2 and C.read(THERE .. made.name) == read(made.path),
        "uploaded; of this device's the oldest went, here and there, and nothing else")
    local manifest = BackupManager:new():validateBackup(made.path).manifest
    S.check(manifest.contents.kinds.api_keys == nil and manifest.contents.kinds.chats == true, "it has everything but the keys")
    S.plugin:_backupByItself()
    S.settle(10)
    S.check(#here() == n_here, "and the next look makes no other")
    open("View Backups")
    S.shot("automatic_in_the_list")
    S.check(S.texts()[1]:find(", automatic$") ~= nil, "the list says that it was made automatically")
    S.tap(S.texts()[1])
    S.check(said():find("Created automatically.", 1, true) ~= nil and rows():find("● Replace|", 1, true) == 1, "and so does its window")
    open()
    S.check(table.concat(S.menuRows(), "|"):find("Automatic Backup: Weekly|Upload Backups to the Cloud Folder|", 1, true) ~= nil, "the menu's two rows")
    S.shot("menu")
    S.check(manifest.contents.kinds.settings == true, "with the settings")
end

function steps.B2()
    S.open(FERRY)
    open("Sync Between Devices")
    S.menuTap("Sync Now")
    S.check(said():find("Sync this device using this folder?\n\nMy Cloud /KOAssistant", 1, true) ~= nil and not S.find("Use for Backups Only"),
        "the sync through the folder of the backups: asked first")
    local n = #inCloud()
    S.tap("Sync Now")
    untilSaid("Uploaded to the cloud folder:")
    S.closeAll()
    S.check(CloudSync.folder() ~= nil and #C.names() > 2 and #inCloud() == n, "then it syncs, beside the backups")
    open("Sync Between Devices")
    S.menuTap({ "^Cloud Folder" })
    S.tap("Turn Off Sync")
    S.check(said():find("Nothing was deleted", 1, true) ~= nil and CloudSync.folder() == nil, "the sync is off")
    CloudBackup.in_child = false
    make("Uploaded to the cloud folder.", { "☐ " .. UPLOAD })
    S.check(#inCloud() == n + 1, "and the backups still go there")
    C.offline = true
    make("uploaded automatically when there is a connection", { "☐ " .. UPLOAD })
    C.offline = false
    S.closeAll()
    S.ui:handleEvent(require("ui/event"):new("Resume"))
    S.waitFor(function() return waits() == 0 end, 30)
    S.check(waits() == 0 and #inCloud() == n + 2, "the device wakes up: one that waited goes")
    open("Sync Between Devices")
    S.menuTap({ "^Cloud Folder" })
    S.tap("Remove Cloud Folder")
    S.check(S.menuRows()[1] == "Cloud Folder: None" and #inCloud() == n + 2, "the folder removed: gone from the settings, nothing deleted")
end

steps[SITTING]()
S.finish()
